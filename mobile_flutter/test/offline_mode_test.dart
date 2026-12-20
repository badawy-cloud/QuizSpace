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

      expect(await queue.flush('u1'), 0);
      expect((await queue.pendingFor('u1')).length, 1);
      expect(await queue.flush('u1'), 1);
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
        await queue.flush('u1');
      }
      expect((await queue.pendingFor('u1')).length, 0);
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
  });

  group('OfflineBanner', () {
    testWidgets('shows the offline notice, folds to a pill, confirms sync',
        (tester) async {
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
      // Nothing shows before the first probe knows.
      expect(find.textContaining('بدون اتصال بالإنترنت'), findsNothing);

      connectivity.reportOffline();
      await tester.pump();
      expect(find.textContaining('أنت تتجول بدون اتصال بالإنترنت'),
          findsOneWidget);
      expect(find.textContaining('لن يُحفظ أي شيء على الموقع'), findsOneWidget);
      expect(find.textContaining('1 نتيجة محفوظة'), findsOneWidget);
      // The page underneath stays reachable: the banner is not a gate.
      expect(find.text('المحتوى'), findsOneWidget);

      await tester.tap(find.byTooltip('تصغير التنبيه'));
      await tester.pumpAndSettle();
      expect(find.text('بدون اتصال'), findsOneWidget);

      connectivity.reportOnline();
      await tester.pump();
      expect(find.textContaining('رجع الاتصال بالإنترنت'), findsOneWidget);
      await tester.pump(const Duration(seconds: 5));
      expect(find.textContaining('رجع الاتصال بالإنترنت'), findsNothing);
    });
  });
}
