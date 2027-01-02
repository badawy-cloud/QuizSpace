// Games rotation 09:25 part A: عجلة الحظ must never re-ask after an
// uncertain answer or celebrate an already-claimed spin, a refusal that
// does not say "spent" stays retryable, الذاكرة الفضائية settles exactly
// once through broken award payloads and a throwing settle, and the
// arcade lobby never lands one account's reads on another.
import 'dart:async';

import 'package:firebase_auth/firebase_auth.dart' show User;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quizspace_mobile/arcade/arcade_engine.dart';
import 'package:quizspace_mobile/arcade/secret_word_progress.dart';
import 'package:quizspace_mobile/data/quizspace_repository.dart';
import 'package:quizspace_mobile/design/qs_tokens.dart';
import 'package:quizspace_mobile/models/reward_models.dart';
import 'package:quizspace_mobile/screens/arcade_screen.dart';
import 'package:quizspace_mobile/screens/lucky_wheel_screen.dart';
import 'package:quizspace_mobile/screens/memory_game_screen.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FakeUser implements User {
  _FakeUser(this.uid);
  @override
  final String uid;
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Stub extends QuizSpaceRepository {
  _Stub({this.uid = 'uid-a'})
      : super(supabaseUrl: 'https://offline.invalid', supabaseAnonKey: 'x');

  String? uid;
  int settleCalls = 0;
  GameRunSettlement settlement = const GameRunSettlement(
    play: MiniGamePlay(
      ok: true,
      reason: null,
      coinsAwarded: 40,
      xpAwarded: 64,
      coins: 140,
      xp: 964,
      allowance: null,
    ),
    award: {'stars_awarded': 3, 'total_stars': 42},
  );
  Object? settleError;
  Completer<GameProgress?>? progressGate;
  GameProgress? progress;
  Completer<RewardBalance>? balanceGate;
  RewardBalance balance = const RewardBalance(stars: 7, coins: 40);
  Completer<SecretWordProgress?>? secretGate;

  @override
  User? get currentUser => uid == null ? null : _FakeUser(uid!);

  @override
  GameRunTicket startMiniGameSession(String game) => GameRunTicket(
        game: game,
        ownerUid: uid,
        sessionId: Future<String?>.value(null),
      );

  @override
  Future<GameRunSettlement> settleGameRun({
    required String game,
    required int score,
    required int level,
    required int stars,
    GameRunTicket? ticket,
  }) async {
    settleCalls++;
    if (settleError != null) throw settleError!;
    return settlement;
  }

  @override
  Future<GameProgress?> loadGameProgress(String game) =>
      progressGate?.future ?? Future<GameProgress?>.value(progress);

  @override
  Future<RewardBalance> loadRewardBalance() =>
      balanceGate?.future ?? Future<RewardBalance>.value(balance);

  @override
  Future<SecretWordProgress?> loadSecretWordProgress() =>
      secretGate?.future ??
      Future<SecretWordProgress?>.value(
          const SecretWordProgress(cleared: {1: 3, 2: 2}));
}

Widget _app(Widget home, {bool reduced = false}) => MediaQuery(
      data: MediaQueryData(
          size: const Size(430, 932), disableAnimations: reduced),
      child: MaterialApp(
        theme: QsTheme.light(),
        builder: (context, child) =>
            Directionality(textDirection: TextDirection.rtl, child: child!),
        home: Scaffold(body: SafeArea(child: home)),
      ),
    );

void _surface(WidgetTester tester, Size size, {double dpr = 1}) {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = dpr;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
}

const _win = LuckyWheelResult(
  claimed: true,
  alreadyClaimed: false,
  segmentIndex: 2,
  prizeLabel: '+50 عملة',
  coinsAwarded: 50,
  pointsAwarded: 0,
  starsAwarded: 1,
);

Future<void> _pumpWheel(
    WidgetTester tester, Future<LuckyWheelResult> Function() spin,
    {bool reduced = true}) async {
  _surface(tester, const Size(430, 932));
  await tester.pumpWidget(_app(LuckyWheelScreen(spin: spin), reduced: reduced));
  await tester.pump(const Duration(milliseconds: 900));
  await tester.tap(find.text('ابدأ اللعب'));
  await tester.pump(const Duration(milliseconds: 700));
}

Future<void> _winMemoryBoard(WidgetTester tester, _Stub stub) async {
  _surface(tester, const Size(390, 844));
  await tester.pumpWidget(_app(MemoryGameScreen(repository: stub, seed: 4)));
  await tester.pump(const Duration(milliseconds: 900));
  await tester.tap(find.text('ابدأ اللعب'));
  await tester.pump(const Duration(milliseconds: 750));
  final deck = buildMemoryDeck(seed: 4, pairCount: 6);
  final byPair = <String, List<int>>{};
  for (var i = 0; i < deck.length; i++) {
    byPair.putIfAbsent(deck[i].pairId, () => []).add(i);
  }
  for (final pair in byPair.values) {
    for (final index in pair) {
      await tester.tap(find.byKey(Key('memory-card-$index')));
      await tester.pump(const Duration(milliseconds: 50));
      await tester.pump(const Duration(milliseconds: 450));
    }
  }
  await tester.pump(const Duration(milliseconds: 400));
}

Finder _semLabel(String label) => find.byWidgetPredicate(
      (widget) => widget is Semantics && widget.properties.label == label,
    );

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  group('lucky wheel once-only', () {
    testWidgets('ambiguous timeout locks this visit, never re-asks',
        (tester) async {
      var calls = 0;
      await _pumpWheel(tester, () async {
        calls++;
        throw const OfflineNetworkException('timeout', ambiguous: true);
      });
      await tester.tap(find.text('لف العجلة'));
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('راجع رصيدك'), findsOneWidget);
      expect(find.text('اللفة مش مؤكدة'), findsOneWidget);
      await tester.tap(find.text('راجع رصيدك'));
      await tester.pump(const Duration(milliseconds: 300));
      expect(calls, 1, reason: 'the answer may have landed; do not re-claim');
      expect(tester.takeException(), isNull);
    });

    testWidgets('transient 5xx reply locks this visit too', (tester) async {
      var calls = 0;
      await _pumpWheel(tester, () async {
        calls++;
        throw const MobileSessionException('server', transient: true);
      });
      await tester.tap(find.text('لف العجلة'));
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('راجع رصيدك'), findsOneWidget);
      await tester.tap(find.text('راجع رصيدك'));
      await tester.pump(const Duration(milliseconds: 300));
      expect(calls, 1);
    });

    testWidgets('refusal without alreadyClaimed stays retryable',
        (tester) async {
      var calls = 0;
      await _pumpWheel(tester, () async {
        calls++;
        if (calls == 1) {
          return const LuckyWheelResult(
            claimed: false,
            alreadyClaimed: false,
            segmentIndex: 0,
            prizeLabel: null,
            coinsAwarded: 0,
            pointsAwarded: 0,
            starsAwarded: 0,
          );
        }
        return _win;
      });
      await tester.tap(find.text('لف العجلة'));
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('لف العجلة'), findsOneWidget,
          reason: 'not spent, so the door stays open');
      expect(find.text('اتعملت خلاص'), findsNothing);
      await tester.tap(find.text('لف العجلة'));
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.text('جائزتك'), findsOneWidget);
      expect(calls, 2);
    });

    testWidgets('alreadyClaimed never celebrates, whatever claimed says',
        (tester) async {
      var calls = 0;
      await _pumpWheel(tester, () async {
        calls++;
        return const LuckyWheelResult(
          claimed: true,
          alreadyClaimed: true,
          segmentIndex: 2,
          prizeLabel: '+50 عملة',
          coinsAwarded: 50,
          pointsAwarded: 0,
          starsAwarded: 1,
        );
      });
      await tester.tap(find.text('لف العجلة'));
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.text('جائزتك'), findsNothing);
      expect(find.text('العجلة دي اتعملت خلاص، مرة واحدة بس لكل حساب.'),
          findsOneWidget);
      await tester.tap(find.text('اتعملت خلاص'));
      await tester.pump(const Duration(milliseconds: 300));
      expect(calls, 1);
    });

    testWidgets('zero-amount prize is honest and once-ever, no midnight',
        (tester) async {
      await _pumpWheel(
          tester,
          () async => const LuckyWheelResult(
                claimed: true,
                alreadyClaimed: false,
                segmentIndex: 2,
                prizeLabel: '+50 عملة',
                coinsAwarded: 0,
                pointsAwarded: -5,
                starsAwarded: 0,
              ));
      await tester.tap(find.text('لف العجلة'));
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.text('جائزتك'), findsOneWidget);
      expect(find.text('جايزتك اتسجلت في رصيدك.'), findsOneWidget);
      expect(find.text('مرة واحدة بس لكل حساب، واتعملت خلاص.'), findsOneWidget);
      expect(find.textContaining('نص الليل'), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('leaving mid-spin throws nothing', (tester) async {
      final gate = Completer<LuckyWheelResult>();
      await _pumpWheel(tester, () => gate.future, reduced: false);
      await tester.tap(find.text('لف العجلة'));
      await tester.pump(const Duration(milliseconds: 100));
      gate.complete(_win);
      await tester.pump(const Duration(milliseconds: 100));
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 6));
      expect(tester.takeException(), isNull);
    });
  });

  group('memory settle robustness', () {
    testWidgets('string award numbers parse; negative coins print signed',
        (tester) async {
      final stub = _Stub()
        ..settlement = const GameRunSettlement(
          play: MiniGamePlay(
            ok: true,
            reason: null,
            coinsAwarded: -5,
            xpAwarded: 64,
            coins: 140,
            xp: 964,
            allowance: null,
          ),
          award: {'stars_awarded': '3', 'total_stars': '42.0'},
        );
      await _winMemoryBoard(tester, stub);
      expect(find.text('+3 نجوم، رصيدك 42 نجمة'), findsOneWidget);
      expect(find.textContaining('-5'), findsOneWidget);
      expect(find.textContaining('+-'), findsNothing);
      expect(stub.settleCalls, 1);
      expect(tester.takeException(), isNull);
    });

    testWidgets('NaN/Infinity award reads as absent, panel survives',
        (tester) async {
      final stub = _Stub()
        ..settlement = const GameRunSettlement(
          play: MiniGamePlay(
            ok: true,
            reason: null,
            coinsAwarded: 40,
            xpAwarded: 64,
            coins: 140,
            xp: 964,
            allowance: null,
          ),
          award: {'stars_awarded': double.nan, 'total_stars': 'Infinity'},
        );
      await _winMemoryBoard(tester, stub);
      expect(find.text('مفيش نجوم جديدة المرة دي'), findsOneWidget);
      expect(find.byType(CircularProgressIndicator), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('queued_offline as a string still queues honestly',
        (tester) async {
      final stub = _Stub()
        ..settlement = const GameRunSettlement(
          play: MiniGamePlay(
            ok: true,
            reason: null,
            coinsAwarded: 40,
            xpAwarded: 64,
            coins: 140,
            xp: 964,
            allowance: null,
          ),
          award: {
            'queued_offline': 'true',
            'stars_awarded': 3,
            'total_stars': 42,
          },
        );
      await _winMemoryBoard(tester, stub);
      expect(find.text('نجومك محفوظة على الجهاز، وهتتزامن أول ما النت يرجع.'),
          findsOneWidget);
      expect(find.textContaining('+3 نجوم'), findsNothing);
    });

    testWidgets('a throwing settle lands honestly, spinner off',
        (tester) async {
      final stub = _Stub()..settleError = Exception('boom');
      await _winMemoryBoard(tester, stub);
      expect(find.textContaining('تعذر تسجيل مكافأة العملات'), findsOneWidget);
      expect(find.textContaining('تعذر تسجيل النجوم'), findsOneWidget);
      expect(find.byType(CircularProgressIndicator), findsNothing);
      expect(stub.settleCalls, 1);
      expect(tester.takeException(), isNull);
    });

    testWidgets('progress read for the old account does not land',
        (tester) async {
      final stub = _Stub()..progressGate = Completer<GameProgress?>();
      _surface(tester, const Size(390, 844));
      await tester
          .pumpWidget(_app(MemoryGameScreen(repository: stub, seed: 5)));
      await tester.pump(const Duration(milliseconds: 900));
      stub.uid = 'uid-b';
      stub.progressGate!.complete(
          const GameProgress(clearedLevels: 5, stars: 15, totalStars: 42));
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.text('5 من 10'), findsNothing);
      expect(find.textContaining('المستوى 1:'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });

  group('arcade lobby', () {
    testWidgets('negative progress/balance never print as rungs',
        (tester) async {
      _surface(tester, const Size(780, 7200), dpr: 2);
      void noop(BuildContext _) {}
      await tester.pumpWidget(_app(ArcadeView(
        stars: -5,
        coins: -2,
        hunterBest: -9,
        secretCleared: -3,
        missingCleared: -1,
        memoryCleared: -4,
        sequenceCleared: -2,
        onOpenWordHunter: noop,
        onOpenSecretWord: noop,
        onOpenMissingLetters: noop,
        onOpenMemory: noop,
        onOpenSequence: noop,
        onOpenWheel: noop,
        onOpenMysteryBox: noop,
        onOpenLeaderboard: noop,
        onOpenStore: noop,
      )));
      await tester.pump(const Duration(milliseconds: 900));
      expect(find.text('خلصت 0 من 30 مرحلة'), findsOneWidget);
      expect(find.text('وصلت للمستوى 1 من 30'), findsOneWidget);
      expect(find.text('وصلت للمستوى 1 من 10'), findsOneWidget);
      expect(find.text('وصلت للمستوى 1 من 20'), findsOneWidget);
      expect(find.textContaining('-5'), findsNothing);
      expect(find.textContaining('-3'), findsNothing);
      expect(_semLabel('نجوم 0'), findsOneWidget);
      expect(_semLabel('عملات 0'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('reads for the old account do not land after a switch',
        (tester) async {
      final stub = _Stub()
        ..balanceGate = Completer<RewardBalance>()
        ..secretGate = Completer<SecretWordProgress?>()
        ..progressGate = Completer<GameProgress?>();
      _surface(tester, const Size(390, 844));
      await tester.pumpWidget(_app(ArcadeScreen(repository: stub)));
      await tester.pump(const Duration(milliseconds: 200));
      stub.uid = 'uid-b';
      stub.balanceGate!.complete(const RewardBalance(stars: 99, coins: 99));
      stub.secretGate!
          .complete(const SecretWordProgress(cleared: {1: 3, 2: 2}));
      stub.progressGate!.complete(const GameProgress(
          game: 'x', clearedLevels: 2, stars: 5, totalStars: 15));
      await tester.pump(const Duration(milliseconds: 900));
      expect(find.text('نجوم'), findsNothing,
          reason: 'the old account balance is not the new lobby HUD');
      expect(find.textContaining('خلصت 2 من 30'), findsNothing);
      expect(find.textContaining('وصلت للمستوى 3'), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('a swapped repository resets and re-reads the lobby',
        (tester) async {
      final a = _Stub(uid: 'uid-a');
      final b = _Stub(uid: 'uid-b')
        ..balance = const RewardBalance(stars: 21, coins: 3);
      _surface(tester, const Size(390, 844));
      await tester.pumpWidget(_app(ArcadeScreen(repository: a)));
      await tester.pump(const Duration(milliseconds: 900));
      expect(_semLabel('نجوم 7'), findsOneWidget);
      await tester.pumpWidget(_app(ArcadeScreen(repository: b)));
      await tester.pump(const Duration(milliseconds: 900));
      expect(_semLabel('نجوم 21'), findsOneWidget);
      expect(_semLabel('نجوم 7'), findsNothing);
      expect(tester.takeException(), isNull);
    });
  });
}
