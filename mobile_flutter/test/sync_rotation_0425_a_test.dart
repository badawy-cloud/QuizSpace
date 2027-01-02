// Sync rotation 04:25 (agent A): cross-isolate storage lock, queue
// eviction ownership, flush circuit breaker, corrupt-backup expiry,
// and offline-pack owner keying / index rebuild / clock / duplicates.
import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:quizspace_mobile/services/offline_queue.dart';
import 'package:quizspace_mobile/services/quiz_offline_pack.dart';
import 'package:shared_preferences/shared_preferences.dart';

Future<SharedPreferences> freshPrefs() async {
  SharedPreferences.setMockInitialValues({});
  return SharedPreferences.getInstance();
}

Future<void> seedQueue(
  SharedPreferences prefs, {
  required String ownerUid,
  required String type,
  required int count,
}) {
  return prefs.setString(
    'qs_offline_queue_v1',
    jsonEncode([
      for (var i = 0; i < count; i++)
        {
          'id': 'seed-$i',
          'type': type,
          'owner_uid': ownerUid,
          'payload': {'n': i},
          'created_at_ms': 1000 + i,
          'attempts': 0,
          'failures': 0,
          'next_attempt_at_ms': 0,
        },
    ]),
  );
}

QuizOfflinePack pack({
  String quizId = 'q1',
  String ownerUid = 'u1',
  int? fetchedAtMs,
  String marker = 'mine',
}) {
  return QuizOfflinePack(
    quizId: quizId,
    ownerUid: ownerUid,
    fetchedAtMs: fetchedAtMs ?? DateTime.now().millisecondsSinceEpoch,
    quiz: {
      'id': quizId,
      'marker': marker,
      'questions': [
        {
          'question': 'Pick',
          'options': ['same', 'same', 'other'],
          'correctIndex': 1,
        },
      ],
    },
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  // Plain tests run on the real event loop, so exercise the real
  // lock file here (widget tests skip it; see QsStorageLock).
  setUpAll(() => QsStorageLock.debugForceEnabled = true);
  tearDownAll(() => QsStorageLock.debugForceEnabled = false);

  group('QsStorageLock', () {
    test('a second holder waits for the first to release', () async {
      final order = <String>[];
      final gate = Completer<void>();
      final first = QsStorageLock.run(() async {
        order.add('first-enter');
        await gate.future;
        order.add('first-exit');
      });
      // Give the first holder time to take the lock.
      await Future<void>.delayed(const Duration(milliseconds: 100));
      final second = QsStorageLock.run(() async {
        order.add('second-enter');
      });
      await Future<void>.delayed(const Duration(milliseconds: 150));
      expect(order, ['first-enter']);
      gate.complete();
      await Future.wait([first, second]);
      expect(order, ['first-enter', 'first-exit', 'second-enter']);
    });

    test('a wedged holder cannot deadlock: timeout proceeds best-effort',
        () async {
      final watch = Stopwatch()..start();
      final result = await QsStorageLock.run(
        () => QsStorageLock.run(
          () async => 'inner-ran',
          timeout: const Duration(milliseconds: 300),
        ),
      );
      expect(result, 'inner-ran');
      expect(watch.elapsedMilliseconds, greaterThanOrEqualTo(250));
    });
  });

  group('OfflineQueue eviction ownership', () {
    test('refuses instead of evicting another account same-priority event',
        () async {
      final prefs = await freshPrefs();
      await seedQueue(prefs,
          ownerUid: 'other', type: 'quiz_attempt', count: 500);
      final queue = OfflineQueue(prefs: prefs);
      final queued = await queue.enqueue(
          type: 'quiz_attempt', ownerUid: 'u1', payload: {'quiz_id': 'q'});
      expect(queued, isNull);
      expect((await queue.pendingFor('other')).length, 500);
      expect((await queue.pendingFor('u1')).length, 0);
    });

    test('evicts own oldest same-priority event', () async {
      final prefs = await freshPrefs();
      await seedQueue(prefs,
          ownerUid: 'u1', type: 'notification_read', count: 500);
      final queue = OfflineQueue(prefs: prefs);
      final queued = await queue.enqueue(
          type: 'notification_read', ownerUid: 'u1', payload: {'n': 'new'});
      expect(queued, isNotNull);
      final pending = await queue.pendingFor('u1');
      expect(pending.length, 500);
      expect(pending.any((e) => e.id == 'seed-0'), isFalse);
    });

    test('may evict another account strictly less important event', () async {
      final prefs = await freshPrefs();
      await seedQueue(prefs,
          ownerUid: 'other', type: 'notification_read', count: 500);
      final queue = OfflineQueue(prefs: prefs);
      final queued = await queue.enqueue(
          type: 'quiz_attempt', ownerUid: 'u1', payload: {'quiz_id': 'q'});
      expect(queued, isNotNull);
      expect((await queue.pendingFor('other')).length, 499);
      expect((await queue.pendingFor('u1')).length, 1);
    });
  });

  group('OfflineQueue circuit breaker', () {
    test('stops the pass after two network failures', () async {
      final prefs = await freshPrefs();
      final queue = OfflineQueue(prefs: prefs);
      var calls = 0;
      queue.registerHandler('mini_game_play', (event) async {
        calls++;
        return OfflineFlushOutcome.retryLater;
      });
      for (var i = 0; i < 5; i++) {
        await queue.enqueue(
            type: 'mini_game_play', ownerUid: 'u1', payload: {'n': i});
      }
      await queue.flush('u1', force: true);
      expect(calls, 2);
      expect((await queue.pendingFor('u1')).length, 5);
    });

    test('a server answer resets the breaker count', () async {
      final prefs = await freshPrefs();
      final queue = OfflineQueue(prefs: prefs);
      final outcomes = [
        OfflineFlushOutcome.retryLater,
        OfflineFlushOutcome.done,
        OfflineFlushOutcome.retryLater,
        OfflineFlushOutcome.retryLater,
        OfflineFlushOutcome.done,
      ];
      var calls = 0;
      queue.registerHandler('mini_game_play', (event) async {
        return outcomes[calls++];
      });
      for (var i = 0; i < 5; i++) {
        await queue.enqueue(
            type: 'mini_game_play', ownerUid: 'u1', payload: {'n': i});
      }
      final judged = await queue.flush('u1', force: true);
      // retry, done (reset), retry, retry -> breaker trips, 5th waits.
      expect(calls, 4);
      expect(judged, 1);
    });
  });

  group('OfflineQueue corrupt backup', () {
    test('backup is capped, stamped, and expires after a week', () async {
      final prefs = await freshPrefs();
      await prefs.setString('qs_offline_queue_v1', 'x' * 200000);
      final queue = OfflineQueue(prefs: prefs);
      await queue.pendingFor('u1');
      final backup = prefs.getString('qs_offline_queue_v1_backup');
      expect(backup, isNotNull);
      expect(backup!.length, lessThanOrEqualTo(128 * 1024));
      expect(prefs.getInt('qs_offline_queue_v1_backup_at_ms'), isNotNull);

      // Young backup survives a clean load.
      await prefs.setString('qs_offline_queue_v1', '[]');
      await queue.pendingFor('u1');
      expect(prefs.getString('qs_offline_queue_v1_backup'), isNotNull);

      // Old backup is retired by the next clean load.
      await prefs.setInt(
        'qs_offline_queue_v1_backup_at_ms',
        DateTime.now()
            .subtract(const Duration(days: 8))
            .millisecondsSinceEpoch,
      );
      await queue.pendingFor('u1');
      expect(prefs.getString('qs_offline_queue_v1_backup'), isNull);
      expect(prefs.getInt('qs_offline_queue_v1_backup_at_ms'), isNull);
    });
  });

  group('QuizOfflinePack verdicts', () {
    test('duplicate option texts: verdict and localScore agree', () {
      final p = pack();
      // Key is index 1; index 0 carries the same text.
      expect(p.verdict(0, 0), isTrue);
      expect(p.verdict(0, 1), isTrue);
      expect(p.verdict(0, 2), isFalse);
      expect(p.localScore(['same']).score, 1);
      expect(p.localScore(['other']).score, 0);
    });

    test('duplicate texts with a text-fallback key agree too', () {
      final p = QuizOfflinePack(
        quizId: 'q1',
        ownerUid: 'u1',
        fetchedAtMs: DateTime.now().millisecondsSinceEpoch,
        quiz: const {
          'id': 'q1',
          'questions': [
            {
              'question': 'Pick',
              'options': ['same', 'same', 'other'],
              'correctAnswer': 'same',
            },
          ],
        },
      );
      expect(p.verdict(0, 1), isTrue);
      expect(p.localScore(['same']).score, 1);
    });
  });

  group('QuizOfflinePackStore', () {
    test('same quiz for two accounts does not overwrite', () async {
      final prefs = await freshPrefs();
      final store = QuizOfflinePackStore(prefs: prefs);
      await store.save(pack(ownerUid: 'u1', marker: 'first'));
      await store.save(pack(ownerUid: 'u2', marker: 'second'));
      expect((await store.load('q1', 'u1'))?.quiz['marker'], 'first');
      expect((await store.load('q1', 'u2'))?.quiz['marker'], 'second');
    });

    test('legacy pack loads for its owner, survives other account save',
        () async {
      final prefs = await freshPrefs();
      final store = QuizOfflinePackStore(prefs: prefs);
      // Plain (pre-obfuscation) legacy row, owner u1.
      await prefs.setString(
          'qs_quiz_pack_v1_q1', jsonEncode(pack(marker: 'legacy').toMap()));
      expect(await store.load('q1', 'u2'), isNull);
      expect(prefs.getString('qs_quiz_pack_v1_q1'), isNotNull);
      expect((await store.load('q1', 'u1'))?.quiz['marker'], 'legacy');

      // Another account saving the same quiz leaves the legacy row.
      await store.save(pack(ownerUid: 'u2', marker: 'second'));
      expect(prefs.getString('qs_quiz_pack_v1_q1'), isNotNull);
      expect((await store.load('q1', 'u1'))?.quiz['marker'], 'legacy');

      // The owner saving migrates and retires the legacy row.
      await store.save(pack(ownerUid: 'u1', marker: 'fresh'));
      expect(prefs.getString('qs_quiz_pack_v1_q1'), isNull);
      expect((await store.load('q1', 'u1'))?.quiz['marker'], 'fresh');
    });

    test('small clock skew is fresh; far-future fetch expires', () async {
      final prefs = await freshPrefs();
      final store = QuizOfflinePackStore(prefs: prefs);
      await store.save(pack(
        fetchedAtMs: DateTime.now()
            .add(const Duration(hours: 2))
            .millisecondsSinceEpoch,
      ));
      expect(await store.load('q1', 'u1'), isNotNull);

      await store.save(pack(
        quizId: 'q2',
        fetchedAtMs: DateTime.now()
            .add(const Duration(days: 2))
            .millisecondsSinceEpoch,
      ));
      expect(await store.load('q2', 'u1'), isNull);
    });

    test('corrupt index rebuilds from stored rows and bound holds',
        () async {
      final prefs = await freshPrefs();
      final store = QuizOfflinePackStore(prefs: prefs);
      for (var i = 0; i < QuizOfflinePackStore.maxPacks; i++) {
        await store.save(pack(quizId: 'q$i'));
      }
      await prefs.setString('qs_quiz_packs_index_v1', 'not-json{{{');
      await store.save(pack(quizId: 'q-new'));
      final packKeys = prefs
          .getKeys()
          .where((k) => k.startsWith('qs_quiz_pack_v'))
          .toList();
      expect(packKeys.length, QuizOfflinePackStore.maxPacks);
      final index =
          jsonDecode(prefs.getString('qs_quiz_packs_index_v1')!) as List;
      expect(index.length, QuizOfflinePackStore.maxPacks);
      expect(await store.load('q-new', 'u1'), isNotNull);
    });

    test('clearAll removes owner-keyed and legacy packs', () async {
      final prefs = await freshPrefs();
      final store = QuizOfflinePackStore(prefs: prefs);
      await store.save(pack(ownerUid: 'u1'));
      await store.save(pack(ownerUid: 'u2'));
      await prefs.setString(
          'qs_quiz_pack_v1_old', jsonEncode(pack(quizId: 'old').toMap()));
      await store.clearAll();
      expect(await store.load('q1', 'u1'), isNull);
      expect(await store.load('q1', 'u2'), isNull);
      expect(
        prefs.getKeys().where((k) => k.startsWith('qs_quiz_pack_v')),
        isEmpty,
      );
    });
  });
}
