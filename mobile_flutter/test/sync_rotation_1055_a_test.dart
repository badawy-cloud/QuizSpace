// Sync rotation 10:55 (agent A), second adversarial pass over the
// offline queue and quiz offline pack: malformed persisted rows
// (NaN/string/negative counters, far-future clocks, non-scalar ids),
// wrong-typed preference values, payload snapshot/refusal, an event
// removed mid-flush, ids repeated across accounts, and pack saves
// that must not evict or overwrite a good pack.
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:quizspace_mobile/services/offline_queue.dart';
import 'package:quizspace_mobile/services/quiz_offline_pack.dart';
import 'package:shared_preferences/shared_preferences.dart';

Future<SharedPreferences> freshPrefs(
    [Map<String, Object> initial = const {}]) async {
  SharedPreferences.setMockInitialValues(initial);
  return SharedPreferences.getInstance();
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
          'options': ['a', 'b'],
          'correctIndex': 1,
        },
      ],
    },
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('OfflineEvent.fromMap malformed rows', () {
    test('NaN/infinity/string counters salvage the row, never throw', () {
      final event = OfflineEvent.fromMap({
        'id': 'e1',
        'type': 'quiz_attempt',
        'owner_uid': 'u1',
        'payload': {'quiz_id': 'q1'},
        'created_at_ms': double.nan,
        'attempts': '12.0',
        'failures': double.infinity,
        'next_attempt_at_ms': 'not-a-number',
      });
      expect(event, isNotNull);
      expect(event!.createdAtMs, 0);
      expect(event.attempts, 12);
      expect(event.failures, 0);
      expect(event.nextAttemptAtMs, 0);
    });

    test('negative counters clamp; drop ceiling is not stretched', () {
      final event = OfflineEvent.fromMap({
        'id': 'e1',
        'type': 'quiz_attempt',
        'owner_uid': 'u1',
        'payload': <String, dynamic>{},
        'attempts': -100,
        'failures': -5,
      });
      expect(event!.attempts, 0);
      expect(event.failures, 0);
    });

    test('far-future clocks clamp instead of parking the event', () {
      final nowMs = DateTime.now().millisecondsSinceEpoch;
      final event = OfflineEvent.fromMap({
        'id': 'e1',
        'type': 'quiz_attempt',
        'owner_uid': 'u1',
        'payload': <String, dynamic>{},
        'created_at_ms': nowMs + const Duration(days: 365).inMilliseconds,
        'next_attempt_at_ms': nowMs + const Duration(days: 3650).inMilliseconds,
      });
      expect(event!.createdAtMs, lessThanOrEqualTo(nowMs + 1000));
      expect(event.nextAttemptAtMs, lessThanOrEqualTo(nowMs + 16 * 60 * 1000));
    });

    test('non-scalar ids reject the row; numeric ids read as integers', () {
      expect(
        OfflineEvent.fromMap({
          'id': 'e1',
          'type': 'quiz_attempt',
          'owner_uid': ['u1'],
          'payload': <String, dynamic>{},
        }),
        isNull,
      );
      final numeric = OfflineEvent.fromMap({
        'id': 123.0,
        'type': ' quiz_attempt ',
        'owner_uid': ' u1 ',
        'payload': <String, dynamic>{},
      });
      expect(numeric!.id, '123');
      expect(numeric.type, 'quiz_attempt');
      expect(numeric.ownerUid, 'u1');
    });
  });

  group('OfflineQueue enqueue hardening', () {
    test('empty owner/type refused; nothing queued', () async {
      final prefs = await freshPrefs();
      final queue = OfflineQueue(prefs: prefs);
      expect(
          await queue.enqueue(type: ' ', ownerUid: 'u1', payload: {}), isNull);
      expect(
          await queue.enqueue(type: 'quiz_attempt', ownerUid: '', payload: {}),
          isNull);
      expect(await queue.pendingFor('u1'), isEmpty);
    });

    test('non-encodable payload refused before dedupe removal', () async {
      final prefs = await freshPrefs();
      final queue = OfflineQueue(prefs: prefs);
      await queue.enqueue(
        type: 'bookmark_add',
        ownerUid: 'u1',
        payload: {'quiz_id': 'q1', 'dedupe_key': 'bookmark_q1'},
      );
      final refused = await queue.enqueue(
        type: 'bookmark_add',
        ownerUid: 'u1',
        payload: {'dedupe_key': 'bookmark_q1', 'score': double.nan},
      );
      expect(refused, isNull);
      // The waiting intent the bad payload would have replaced stands.
      final pending = await queue.pendingFor('u1');
      expect(pending.length, 1);
      expect(pending.single.payload['quiz_id'], 'q1');
    });

    test('queued payload is a snapshot, not the caller map', () async {
      final prefs = await freshPrefs();
      final queue = OfflineQueue(prefs: prefs);
      final payload = <String, dynamic>{
        'quiz_id': 'q1',
        'answers': ['a'],
      };
      await queue.enqueue(
          type: 'quiz_attempt', ownerUid: 'u1', payload: payload);
      payload['quiz_id'] = 'changed';
      (payload['answers'] as List).add('b');
      final pending = await queue.pendingFor('u1');
      expect(pending.single.payload['quiz_id'], 'q1');
      expect(pending.single.payload['answers'], ['a']);
    });

    test('wrong-typed stored queue does not wedge load or enqueue', () async {
      final prefs = await freshPrefs({
        'qs_offline_queue_v1': 123,
        'qs_offline_queue_v1_backup': 456,
        'qs_offline_queue_v1_backup_at_ms': 'soon',
      });
      final queue = OfflineQueue(prefs: prefs);
      expect(await queue.pendingFor('u1'), isEmpty);
      final queued = await queue.enqueue(
          type: 'quiz_attempt', ownerUid: 'u1', payload: {'quiz_id': 'q1'});
      expect(queued, isNotNull);
      expect((await queue.pendingFor('u1')).length, 1);
    });
  });

  group('OfflineQueue flush races', () {
    test('an event removed mid-pass is not sent from the snapshot', () async {
      final prefs = await freshPrefs();
      final queue = OfflineQueue(prefs: prefs);
      final sent = <String>[];
      queue.registerHandler('mini_game_play', (event) async {
        sent.add('game');
        // A newer choice landed online while this pass was running
        // and dropped the stale bookmark intent queued behind it.
        final conflict = await queue.removeByDedupeKey('u1', 'bookmark_q1');
        expect(conflict, isFalse);
        return OfflineFlushOutcome.done;
      });
      queue.registerHandler('bookmark_add', (event) async {
        sent.add('bookmark');
        return OfflineFlushOutcome.done;
      });
      await queue
          .enqueue(type: 'mini_game_play', ownerUid: 'u1', payload: {'n': 1});
      await queue.enqueue(
        type: 'bookmark_add',
        ownerUid: 'u1',
        payload: {'quiz_id': 'q1', 'dedupe_key': 'bookmark_q1'},
      );
      final judged = await queue.flush('u1', force: true);
      expect(judged, 1);
      expect(sent, ['game']);
      expect(await queue.pendingFor('u1'), isEmpty);
    });

    test('same id under two accounts: outcome removes only its owner row',
        () async {
      final prefs = await freshPrefs();
      final queue = OfflineQueue(prefs: prefs);
      queue.registerHandler('game_stars', (event) async {
        return OfflineFlushOutcome.done;
      });
      // The other account's row sits first under the same id.
      await queue.enqueue(
        type: 'game_stars',
        ownerUid: 'u2',
        payload: {'stars': 3},
        id: 'shared-key',
      );
      await queue.enqueue(
        type: 'game_stars',
        ownerUid: 'u1',
        payload: {'stars': 2},
        id: 'shared-key',
      );
      expect(await queue.flush('u1', force: true), 1);
      expect(await queue.pendingFor('u1'), isEmpty);
      final other = await queue.pendingFor('u2');
      expect(other.length, 1);
      expect(other.single.payload['stars'], 3);
    });

    test('far-future retry time is clamped on load, not parked', () async {
      final nowMs = DateTime.now().millisecondsSinceEpoch;
      final prefs = await freshPrefs({
        'qs_offline_queue_v1': jsonEncode([
          {
            'id': 'e1',
            'type': 'quiz_attempt',
            'owner_uid': 'u1',
            'payload': {'quiz_id': 'q1'},
            'created_at_ms': nowMs,
            'attempts': 0,
            'failures': 1,
            'next_attempt_at_ms':
                nowMs + const Duration(days: 3650).inMilliseconds,
          },
        ]),
      });
      final queue = OfflineQueue(prefs: prefs);
      final pending = await queue.pendingFor('u1');
      expect(pending.single.nextAttemptAtMs,
          lessThanOrEqualTo(nowMs + 16 * 60 * 1000));
    });
  });

  group('QuizOfflinePackStore hardening', () {
    test('saving an expired pack keeps the good pack and the shelf', () async {
      final prefs = await freshPrefs();
      final store = QuizOfflinePackStore(prefs: prefs);
      await store.save(pack(marker: 'good'));
      await store.save(pack(
        marker: 'stale',
        fetchedAtMs: DateTime.now()
            .subtract(const Duration(days: 30))
            .millisecondsSinceEpoch,
      ));
      expect((await store.load('q1', 'u1'))?.quiz['marker'], 'good');
    });

    test('non-encodable quiz fails soft and keeps the good pack', () async {
      final prefs = await freshPrefs();
      final store = QuizOfflinePackStore(prefs: prefs);
      await store.save(pack(marker: 'good'));
      await store.save(QuizOfflinePack(
        quizId: 'q1',
        ownerUid: 'u1',
        fetchedAtMs: DateTime.now().millisecondsSinceEpoch,
        quiz: const {'marker': double.nan},
      ));
      expect((await store.load('q1', 'u1'))?.quiz['marker'], 'good');
    });

    test('cached pack is isolated from caller mutation after save', () async {
      final prefs = await freshPrefs();
      final store = QuizOfflinePackStore(prefs: prefs);
      final quiz = <String, dynamic>{
        'marker': 'stored',
        'questions': [
          {
            'question': 'Pick',
            'options': ['a', 'b'],
            'correctIndex': 1,
          },
        ],
      };
      await store.save(QuizOfflinePack(
        quizId: 'q1',
        ownerUid: 'u1',
        fetchedAtMs: DateTime.now().millisecondsSinceEpoch,
        quiz: quiz,
      ));
      quiz['marker'] = 'mutated';
      expect((await store.load('q1', 'u1'))?.quiz['marker'], 'stored');
    });

    test('wrong-typed stored rows do not wedge load, save or clear', () async {
      final prefs = await freshPrefs({
        'qs_quiz_packs_index_v1': 123,
        'qs_quiz_pack_v1_q1': 456,
      });
      final store = QuizOfflinePackStore(prefs: prefs);
      expect(await store.load('q1', 'u1'), isNull);
      await store.save(pack(marker: 'fresh'));
      expect((await store.load('q1', 'u1'))?.quiz['marker'], 'fresh');
      await store.clearAll();
      expect(await store.load('q1', 'u1'), isNull);
      expect(
        prefs.getKeys().where((k) => k.startsWith('qs_quiz_pack_v')),
        isEmpty,
      );
    });

    test('numeric quiz/owner ids in a stored row still match load', () async {
      final prefs = await freshPrefs();
      final store = QuizOfflinePackStore(prefs: prefs);
      await prefs.setString(
        'qs_quiz_pack_v1_123',
        jsonEncode({
          'quiz_id': 123.0,
          'owner_uid': 42.0,
          'fetched_at_ms': DateTime.now().millisecondsSinceEpoch,
          'quiz': {
            'marker': 'numeric',
            'questions': [
              {
                'question': 'Pick',
                'options': ['a', 'b'],
                'correctIndex': 1,
              },
            ],
          },
        }),
      );
      expect((await store.load('123', '42'))?.quiz['marker'], 'numeric');
    });
  });
}
