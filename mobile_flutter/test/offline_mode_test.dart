import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quizspace_mobile/design/qs_tokens.dart';
import 'package:quizspace_mobile/services/connectivity_service.dart';
import 'package:quizspace_mobile/services/offline_queue.dart';
import 'package:quizspace_mobile/services/quiz_offline_pack.dart';
import 'package:quizspace_mobile/widgets/offline_banner.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('OfflineQueue', () {
    late SharedPreferences prefs;
    late OfflineQueue queue;

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      prefs = await SharedPreferences.getInstance();
      queue = OfflineQueue(prefs: prefs);
    });

    test('queues, persists and flushes in order for the owner only', () async {
      final sent = <String>[];
      queue.registerHandler('mini_game_play', (event) async {
        sent.add('${event.payload['game']}:${event.payload['score']}');
        return OfflineFlushOutcome.done;
      });
      await queue.enqueue(
          type: 'mini_game_play',
          ownerUid: 'u1',
          payload: {'game': 'word_hunter', 'score': 120});
      await queue.enqueue(
          type: 'mini_game_play',
          ownerUid: 'u1',
          payload: {'game': 'cosmic_match', 'score': 80});
      await queue.enqueue(
          type: 'mini_game_play',
          ownerUid: 'someone-else',
          payload: {'game': 'word_hunter', 'score': 999});
      expect(queue.pendingCount.value, 3);

      // A fresh queue over the same storage sees the same outbox: the
      // runs survive the app being killed offline.
      final revived = OfflineQueue(prefs: prefs);
      expect((await revived.pendingFor('u1')).length, 2);

      final judged = await queue.flush('u1');
      expect(judged, 2);
      expect(sent, ['word_hunter:120', 'cosmic_match:80']);
      // The other account's run is untouched and uncounted as flushed.
      expect((await queue.pendingFor('someone-else')).length, 1);
      expect(queue.pendingCount.value, 1);
    });

    test('network retry keeps the event; dedupe replaces a re-save', () async {
      var attempts = 0;
      queue.registerHandler('quiz_attempt', (event) async {
        attempts++;
        return attempts < 2
            ? OfflineFlushOutcome.retryLater
            : OfflineFlushOutcome.done;
      });
      await queue.enqueue(type: 'quiz_attempt', ownerUid: 'u1', payload: {
        'quiz_id': 'q1',
        'dedupe_key': 'quiz_attempt_att-1',
      });
      await queue.enqueue(type: 'quiz_attempt', ownerUid: 'u1', payload: {
        'quiz_id': 'q1',
        'dedupe_key': 'quiz_attempt_att-1',
      });
      expect((await queue.pendingFor('u1')).length, 1);

      expect(await queue.flush('u1', force: true), 0);
      expect((await queue.pendingFor('u1')).length, 1);
      // On its backoff clock, a plain timer flush leaves it alone;
      // the reconnect (forced) flush lands it.
      expect(await queue.flush('u1'), 0);
      expect(await queue.flush('u1', force: true), 1);
      expect((await queue.pendingFor('u1')).length, 0);
    });

    test('server refusals eventually drop instead of blocking forever',
        () async {
      queue.registerHandler(
          'game_stars', (_) async => OfflineFlushOutcome.retryLaterCounted);
      await queue.enqueue(
          type: 'game_stars',
          ownerUid: 'u1',
          payload: {'game': 'nope', 'level': 1, 'stars': 3});
      for (var i = 0; i <= OfflineQueue.maxAttempts; i++) {
        await queue.flush('u1', force: true);
      }
      expect((await queue.pendingFor('u1')).length, 0);
    });

    test('one stuck event backs off alone and never blocks the queue',
        () async {
      final sent = <String>[];
      var roadOpen = false;
      queue.registerHandler('game_stars', (event) async {
        sent.add(event.payload['game'] as String);
        return roadOpen || event.payload['game'] == 'b'
            ? OfflineFlushOutcome.done
            : OfflineFlushOutcome.retryLater;
      });
      await queue.enqueue(
          type: 'game_stars',
          ownerUid: 'u1',
          payload: {'game': 'a', 'level': 1, 'stars': 3});
      await queue.enqueue(
          type: 'game_stars',
          ownerUid: 'u1',
          payload: {'game': 'b', 'level': 1, 'stars': 3});

      // b lands even though a, queued first, cannot.
      expect(await queue.flush('u1', force: true), 1);
      expect(sent, ['a', 'b']);
      expect((await queue.pendingFor('u1')).length, 1);

      roadOpen = true;
      expect(await queue.flush('u1', force: true), 1);
      expect((await queue.pendingFor('u1')).length, 0);
    });

    test('quiz results flush before rewards before housekeeping', () async {
      final sent = <String>[];
      for (final type in [
        'notification_read',
        'mini_game_play',
        'quiz_attempt'
      ]) {
        queue.registerHandler(type, (event) async {
          sent.add(event.type);
          return OfflineFlushOutcome.done;
        });
      }
      await queue.enqueue(
          type: 'notification_read',
          ownerUid: 'u1',
          payload: {'notification_id': 'n1'});
      await queue.enqueue(
          type: 'mini_game_play',
          ownerUid: 'u1',
          payload: {'game': 'word_hunter', 'score': 10});
      await queue.enqueue(type: 'quiz_attempt', ownerUid: 'u1', payload: {
        'quiz_id': 'q1',
        'dedupe_key': 'quiz_attempt_att-1',
      });

      expect(await queue.flush('u1', force: true), 3);
      expect(sent, ['quiz_attempt', 'mini_game_play', 'notification_read']);
    });

    test('a queued run keeps its idempotency key across a kill', () async {
      final key = OfflineQueue.newEventId();
      await queue.enqueue(
        type: 'mini_game_play',
        ownerUid: 'u1',
        payload: {
          'game': 'word_hunter',
          'score': 42,
          'client_event_key': key,
          'dedupe_key': key,
        },
        id: key,
      );
      // Fresh queue over the same storage = the app after a kill, or
      // the background isolate: same event, same key, so the replay
      // cannot double-credit.
      final revived = OfflineQueue(prefs: prefs);
      final pending = await revived.pendingFor('u1');
      expect(pending.length, 1);
      expect(pending.single.id, key);
      expect(pending.single.payload['client_event_key'], key);
    });

    test('a flush asked for mid-pass runs for its own owner', () async {
      final sent = <String>[];
      final gate = Completer<void>();
      queue.registerHandler('mini_game_play', (event) async {
        sent.add(event.ownerUid);
        if (event.ownerUid == 'u1') await gate.future;
        return OfflineFlushOutcome.done;
      });
      await queue.enqueue(
          type: 'mini_game_play',
          ownerUid: 'u1',
          payload: {'game': 'word_hunter', 'score': 10});
      await queue.enqueue(
          type: 'mini_game_play',
          ownerUid: 'u2',
          payload: {'game': 'word_hunter', 'score': 20});

      final first = queue.flush('u1', force: true);
      // u2 signs in while u1's pass is still sending: its flush must
      // be remembered, not dropped until the next reconnect.
      expect(await queue.flush('u2', force: true), 0);
      gate.complete();
      expect(await first, 1);
      expect(sent, ['u1', 'u2']);
      expect((await queue.pendingFor('u2')).length, 0);
    });

    test('flush stops untouched when its owner is no longer signed in',
        () async {
      var sent = 0;
      queue.registerHandler('mini_game_play', (event) async {
        sent++;
        return OfflineFlushOutcome.done;
      });
      queue.ownerStillActive = (_) => false;
      await queue.enqueue(
          type: 'mini_game_play',
          ownerUid: 'u1',
          payload: {'game': 'word_hunter', 'score': 10});

      expect(await queue.flush('u1', force: true), 0);
      expect(sent, 0);
      final pending = await queue.pendingFor('u1');
      expect(pending.length, 1);
      // Not counted as a failure: it never reached the server.
      expect(pending.single.failures, 0);
      expect(pending.single.attempts, 0);
    });

    test('enqueue keeps events another isolate queued meanwhile', () async {
      await queue.enqueue(
          type: 'mini_game_play',
          ownerUid: 'u1',
          payload: {'game': 'a', 'score': 1});
      // The background isolate queues over the same storage.
      final background = OfflineQueue(prefs: prefs);
      await background.enqueue(
          type: 'mini_game_play',
          ownerUid: 'u1',
          payload: {'game': 'b', 'score': 2});
      // This isolate's cache predates b; saving it must not erase b.
      await queue.enqueue(
          type: 'mini_game_play',
          ownerUid: 'u1',
          payload: {'game': 'c', 'score': 3});
      final games = (await queue.pendingFor('u1'))
          .map((event) => event.payload['game'])
          .toList();
      expect(games, ['a', 'b', 'c']);
    });

    test('pending badge counts only the signed-in account', () async {
      await queue.enqueue(
          type: 'mini_game_play',
          ownerUid: 'u1',
          payload: {'game': 'a', 'score': 1});
      await queue.enqueue(
          type: 'mini_game_play',
          ownerUid: 'u2',
          payload: {'game': 'b', 'score': 2});
      queue.setActiveOwner('u1');
      expect(queue.pendingCount.value, 1);
      queue.setActiveOwner(null);
      expect(queue.pendingCount.value, 0);
      queue.setActiveOwner('u2');
      expect(queue.pendingCount.value, 1);
    });

    test('removeByDedupeKey drops only the named stale intent', () async {
      await queue.enqueue(type: 'bookmark_add', ownerUid: 'u1', payload: {
        'quiz_id': 'q1',
        'dedupe_key': 'bookmark_q1',
      });
      await queue.enqueue(type: 'bookmark_add', ownerUid: 'u2', payload: {
        'quiz_id': 'q1',
        'dedupe_key': 'bookmark_q1',
      });
      await queue.removeByDedupeKey('u1', 'bookmark_q1');
      expect((await queue.pendingFor('u1')).length, 0);
      expect((await queue.pendingFor('u2')).length, 1);
    });

    test('the cap evicts housekeeping before a quiz result', () async {
      await queue.enqueue(type: 'quiz_attempt', ownerUid: 'u1', payload: {
        'quiz_id': 'q1',
        'dedupe_key': 'quiz_attempt_att-1',
      });
      for (var i = 0; i < OfflineQueue.maxEvents; i++) {
        await queue.enqueue(
            type: 'notification_read',
            ownerUid: 'u1',
            payload: {'notification_id': 'n$i'});
      }
      final pending = await queue.pendingFor('u1');
      expect(pending.length, OfflineQueue.maxEvents);
      expect(pending.where((event) => event.type == 'quiz_attempt').length, 1);
    });

    test('concurrent enqueues both survive', () async {
      await Future.wait([
        queue.enqueue(
            type: 'bookmark_add',
            ownerUid: 'u1',
            payload: {'quiz_id': 'a', 'dedupe_key': 'bookmark_a'}),
        queue.enqueue(
            type: 'bookmark_add',
            ownerUid: 'u1',
            payload: {'quiz_id': 'b', 'dedupe_key': 'bookmark_b'}),
        queue.enqueue(
            type: 'quiz_attempt',
            ownerUid: 'u1',
            payload: {'quiz_id': 'c', 'dedupe_key': 'quiz_attempt_c'}),
      ]);
      expect((await queue.pendingFor('u1')).length, 3);
    });

    test('one malformed row loses only itself, original kept as backup',
        () async {
      await prefs.setString(
          'qs_offline_queue_v1',
          jsonEncode([
            {
              'id': 'ok-1',
              'type': 'quiz_attempt',
              'owner_uid': 'u1',
              'payload': {'quiz_id': 'q1'},
              'created_at_ms': '123',
              'attempts': '2',
            },
            {'id': '', 'type': '', 'owner_uid': '', 'payload': {}},
            'garbage',
          ]));
      final revived = OfflineQueue(prefs: prefs);
      final pending = await revived.pendingFor('u1');
      expect(pending.length, 1);
      expect(pending.single.id, 'ok-1');
      expect(pending.single.attempts, 2);
      expect(prefs.getString('qs_offline_queue_v1_backup'), isNotNull);
    });

    test('removeByDedupeKey spares intents queued after the send began',
        () async {
      await prefs.setString(
          'qs_offline_queue_v1',
          jsonEncode([
            {
              'id': 'old',
              'type': 'bookmark_add',
              'owner_uid': 'u1',
              'payload': {'quiz_id': 'q1', 'dedupe_key': 'bookmark_q1'},
              'created_at_ms': 1000,
            },
            {
              'id': 'new',
              'type': 'bookmark_remove',
              'owner_uid': 'u1',
              'payload': {'quiz_id': 'q1', 'dedupe_key': 'bookmark_q1'},
              'created_at_ms': 3000,
            },
          ]));
      final revived = OfflineQueue(prefs: prefs);
      // The online add began at 2000 and landed: the stale queued add
      // goes, the newer queued remove (the member's latest word)
      // survives.
      await revived.removeByDedupeKey('u1', 'bookmark_q1',
          enqueuedBeforeMs: 2000);
      final pending = await revived.pendingFor('u1');
      expect(pending.map((e) => e.id), ['new']);
    });

    test('an unknown event type backs off instead of pinning the queue',
        () async {
      await queue.enqueue(
          type: 'from_a_newer_build', ownerUid: 'u1', payload: {});
      await queue.flush('u1', force: true);
      var pending = await queue.pendingFor('u1');
      expect(pending.length, 1);
      expect(pending.single.attempts, 1);
      // Force flushes do not burn the unknown type while it backs off.
      await queue.flush('u1', force: true);
      pending = await queue.pendingFor('u1');
      expect(pending.single.attempts, 1);
    });

    test('backoff doubles to a fifteen-minute ceiling', () {
      final random = _FixedRandom();
      expect(OfflineQueue.backoffDelayMs(1, random: random), 5000);
      expect(OfflineQueue.backoffDelayMs(2, random: random), 10000);
      expect(OfflineQueue.backoffDelayMs(30, random: random), 15 * 60 * 1000);
    });
  });

  group('QuizOfflinePack', () {
    QuizOfflinePack pack() => QuizOfflinePack(
          quizId: 'q1',
          ownerUid: 'u1',
          fetchedAtMs: DateTime.now().millisecondsSinceEpoch,
          quiz: {
            'id': 'q1',
            'title': 'اختبار',
            'questions': [
              {
                'question': '٢+٢؟',
                'options': ['٣', '٤'],
                'correctIndex': 1,
              },
              {
                'question': 'عاصمة مصر؟',
                'options': ['القاهرة', 'الجيزة'],
                'correctAnswer': 'القاهرة',
              },
              {'question': 'اشرح', 'type': 'essay', 'options': <String>[]},
            ],
          },
        );

    test('verdicts come from the key; essays are never guessed', () {
      final p = pack();
      expect(p.hasKey, isTrue);
      expect(p.verdict(0, 1), isTrue);
      expect(p.verdict(0, 0), isFalse);
      expect(p.verdict(1, 0), isTrue);
      expect(p.verdict(2, 0), isNull);
      expect(p.verdict(9, 0), isNull);
    });

    test('local score counts objective questions only', () {
      final local = pack().localScore(['٤', 'الجيزة', 'شرح طويل']);
      expect(local.score, 1);
      expect(local.total, 2);
    });

    test('store keeps the pack for its owner and expires it', () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final store = QuizOfflinePackStore(prefs: prefs);
      await store.save(pack());
      expect((await store.load('q1', 'u1'))?.quizId, 'q1');
      expect(await store.load('q1', 'another-account'), isNull);

      await store.save(QuizOfflinePack(
        quizId: 'old',
        ownerUid: 'u1',
        fetchedAtMs: DateTime.now()
            .subtract(const Duration(days: 8))
            .millisecondsSinceEpoch,
        quiz: const {'id': 'old', 'questions': []},
      ));
      expect(await store.load('old', 'u1'), isNull);

      await store.clearAll();
      expect(await store.load('q1', 'u1'), isNull);
    });

    test('clearAll removes packs the index lost; future packs expire',
        () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final store = QuizOfflinePackStore(prefs: prefs);
      await store.save(pack());
      // The index is lost (kill mid-save, corrupted prefs): the pack
      // file is an orphan, but sign-out must still remove its key.
      await prefs.remove('qs_quiz_packs_index_v1');
      await store.clearAll();
      expect(await store.load('q1', 'u1'), isNull);
      expect(prefs.getString('qs_quiz_pack_v1_q1'), isNull);

      await store.save(QuizOfflinePack(
        quizId: 'future',
        ownerUid: 'u1',
        fetchedAtMs:
            DateTime.now().add(const Duration(days: 30)).millisecondsSinceEpoch,
        quiz: const {'id': 'future', 'questions': []},
      ));
      expect(await store.load('future', 'u1'), isNull);
      expect(prefs.getString('qs_quiz_pack_v1_future'), isNull);
    });
  });

  group('ConnectivityService', () {
    test('a stale probe never overwrites a real-traffic report', () async {
      final gate = Completer<bool>();
      var probes = 0;
      final connectivity = ConnectivityService(probe: () {
        probes++;
        return gate.future;
      });
      final first = connectivity.checkNow();
      // Concurrent callers share the one probe instead of being told
      // a stale "offline" while it is still out.
      final second = connectivity.checkNow();
      connectivity.reportOnline();
      gate.complete(false);
      expect(await first, isTrue);
      expect(await second, isTrue);
      expect(probes, 1);
      expect(connectivity.isOnline, isTrue);
    });
  });

  group('OfflineBanner', () {
    testWidgets('icon only at the top, never a bottom banner', (tester) async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final connectivity = ConnectivityService(probe: () async => false);
      final queue = OfflineQueue(prefs: prefs);
      await queue.enqueue(
          type: 'mini_game_play',
          ownerUid: 'u1',
          payload: {'game': 'word_hunter', 'score': 10});

      await tester.pumpWidget(MaterialApp(
        theme: QsTheme.light(),
        home: Directionality(
          textDirection: TextDirection.rtl,
          child: OfflineBanner(
            connectivity: connectivity,
            queue: queue,
            child: const Scaffold(body: Center(child: Text('المحتوى'))),
          ),
        ),
      ));
      expect(find.byIcon(Icons.wifi_off_rounded), findsNothing);

      connectivity.reportOffline();
      await tester.pump();
      // Small wifi-off icon, pending badge, no covering text banner.
      expect(find.byIcon(Icons.wifi_off_rounded), findsOneWidget);
      expect(find.textContaining('أنت تتجول'), findsNothing);
      expect(find.text('1'), findsOneWidget);
      expect(find.text('المحتوى'), findsOneWidget);
      final iconTop = tester.getTopLeft(find.byIcon(Icons.wifi_off_rounded)).dy;
      expect(iconTop, lessThan(80));

      connectivity.reportOnline();
      await tester.pump();
      expect(find.byIcon(Icons.wifi_rounded), findsOneWidget);
      await tester.pump(const Duration(seconds: 5));
      expect(find.byIcon(Icons.wifi_rounded), findsNothing);
    });
  });
}

/// Jitter pinned at the midpoint so backoff assertions are exact.
class _FixedRandom implements math.Random {
  @override
  double nextDouble() => 0.5;

  @override
  int nextInt(int max) => 0;

  @override
  bool nextBool() => false;
}
