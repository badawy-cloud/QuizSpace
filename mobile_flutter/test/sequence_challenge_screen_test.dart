// «تحدي التسلسل» on a fake clock: watch locks input, repeat advances,
// a strike replays the sequence once, three strikes fail with no payout,
// and a completed level settles exactly once through two independent
// payout tries. The level grid only opens what progress actually said.

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quizspace_mobile/arcade/sequence_challenge_engine.dart';
import 'package:quizspace_mobile/data/quizspace_repository.dart';
import 'package:quizspace_mobile/design/qs_tokens.dart';
import 'package:quizspace_mobile/models/reward_models.dart';
import 'package:quizspace_mobile/screens/sequence_challenge_screen.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Stub extends QuizSpaceRepository {
  _Stub({this.cleared = 0, this.claimThrows = false})
      : super(supabaseUrl: 'https://offline.invalid', supabaseAnonKey: 'x');

  final int cleared;
  final bool claimThrows;
  int claimCalls = 0;
  int starCalls = 0;
  int? lastScore;
  int? lastStarLevel;
  int? lastStars;

  @override
  Future<GameProgress?> loadGameProgress(String game) async {
    expect(game, sequenceChallengeGameId);
    return GameProgress(
        clearedLevels: cleared, stars: cleared * 2, totalStars: 40);
  }

  @override
  Future<MiniGamePlay> claimMiniGamePlay({
    required String game,
    required int score,
    GameRunTicket? ticket,
  }) async {
    claimCalls++;
    lastScore = score;
    if (claimThrows) {
      throw const MobileSessionException('اللعبة غير معروفة.');
    }
    return const MiniGamePlay(
      ok: true,
      reason: null,
      coinsAwarded: 41,
      xpAwarded: 66,
      coins: 200,
      xp: 900,
      allowance: null,
    );
  }

  @override
  Future<Map<String, dynamic>> awardGameStars({
    required String game,
    required int level,
    required int stars,
    GameRunTicket? ticket,
  }) async {
    starCalls++;
    lastStarLevel = level;
    lastStars = stars;
    return {'stars_awarded': stars, 'total_stars': 40 + stars};
  }
}

Widget _harness(
  _Stub stub, {
  int seed = 7,
  int? initialLevel,
  bool dark = false,
  bool reducedMotion = false,
}) {
  return MaterialApp(
    debugShowCheckedModeBanner: false,
    theme: dark ? QsTheme.dark() : QsTheme.light(),
    builder: (context, child) => MediaQuery(
      data: MediaQuery.of(context).copyWith(disableAnimations: reducedMotion),
      child: child!,
    ),
    home: Directionality(
      textDirection: TextDirection.rtl,
      child: Scaffold(
        body: SequenceChallengeScreen(
          repository: stub,
          seed: seed,
          initialLevel: initialLevel,
        ),
      ),
    ),
  );
}

Future<void> _pumpStart(WidgetTester tester, Widget widget) async {
  tester.view.physicalSize = const Size(390, 844);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(widget);
  // Progress read lands first (it inserts the stats row and re-deals the
  // staggered rises), then scramble + rises settle.
  await tester.pump(const Duration(milliseconds: 120));
  await tester.pump(const Duration(milliseconds: 950));
}

Duration _watchDuration(int level) =>
    Duration(milliseconds: 450 + sequenceLevelSpec(level).watchMs + 30);

Future<void> _tapPad(WidgetTester tester, int pad) async {
  await tester.tap(find.bySemanticsLabel('زر ${sequencePads[pad].label}'));
  await tester.pump(const Duration(milliseconds: 60));
}

Future<void> _repeatSequence(WidgetTester tester, List<int> sequence) async {
  for (final pad in sequence) {
    await _tapPad(tester, pad);
  }
}

void main() {
  testWidgets('the play room stands still on a short phone', (tester) async {
    // The board, the banner and the two rows above it must fit the phone in
    // hand: a room that scrolls under the player's finger while they are
    // repeating a sequence is a lost level (measured 13dp over at 320x568
    // before the height pass, 0 after).
    for (final size in const [Size(320, 568), Size(360, 640), Size(390, 667)]) {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(_harness(_Stub()));
      await tester.pump(const Duration(milliseconds: 120));
      await tester.pump(const Duration(milliseconds: 950));
      await tester.tap(find.textContaining('ابدأ المستوى'));
      await tester.pump(const Duration(milliseconds: 600));
      final scrollable =
          tester.state<ScrollableState>(find.byType(Scrollable).first);
      expect(scrollable.position.maxScrollExtent, 0,
          reason: 'the play room scrolls at $size');
      expect(tester.takeException(), isNull);
      // Let the watch clock finish and drop the room, so the next size
      // starts from the start screen rather than reusing this state.
      await tester.pump(const Duration(seconds: 6));
      await tester.pumpWidget(const SizedBox());
    }
  });

  setUp(() => SharedPreferences.setMockInitialValues({}));

  testWidgets('start screen: honest stats, level grid, no daily copy',
      (tester) async {
    final stub = _Stub(cleared: 2);
    await _pumpStart(tester, _harness(stub));

    expect(find.text('تحدي التسلسل'), findsOneWidget);
    expect(find.text('2 من 20'), findsOneWidget);
    // Next uncleared level preselected.
    expect(find.text('ابدأ المستوى 3'), findsOneWidget);
    // Play and rewards never lock: no daily/limit wording anywhere.
    expect(find.textContaining('يوم'), findsNothing);
    expect(find.textContaining('محاولات اليوم'), findsNothing);

    // A cleared level can be replayed; a locked one cannot be picked.
    await tester.tap(find.bySemanticsLabel('المستوى 2، خلصته'));
    await tester.pump();
    expect(find.text('ابدأ المستوى 2'), findsOneWidget);
    await tester.tap(
      find.bySemanticsLabel('المستوى 5 مقفل، خلص المستوى اللي قبله الأول'),
    );
    await tester.pump();
    expect(find.text('ابدأ المستوى 2'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('watch locks input, repeat completes and pays once',
      (tester) async {
    final stub = _Stub();
    const seed = 7;
    final sequences = generateLevelSequences(sequenceLevelSpec(1), seed);
    await _pumpStart(tester, _harness(stub, seed: seed));

    await tester.tap(find.text('ابدأ المستوى 1'));
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('ركز'), findsOneWidget);

    // Tapping during the watch phase does nothing: no strike, still locked.
    await _tapPad(tester, sequences[0][0]);
    expect(find.text('ركز'), findsOneWidget);
    expect(find.bySemanticsLabel('باقي 3 من 3 محاولات'), findsOneWidget);

    for (var i = 0; i < sequences.length; i++) {
      await tester.pump(_watchDuration(1));
      expect(find.text('دورك'), findsOneWidget, reason: 'sequence $i');
      await _repeatSequence(tester, sequences[i]);
      await tester.pump(const Duration(milliseconds: 700));
    }

    expect(find.text('خلصت المستوى'), findsOneWidget);
    expect(find.bySemanticsLabel('نجوم المستوى 3 من 3'), findsOneWidget);
    expect(find.bySemanticsLabel('النقاط 165'), findsOneWidget);
    expect(stub.claimCalls, 1);
    expect(stub.lastScore, 165);
    expect(stub.starCalls, 1);
    expect(stub.lastStarLevel, 1);
    expect(stub.lastStars, 3);
    expect(find.textContaining('+41 عملة'), findsOneWidget);
    expect(find.text('المستوى التالي'), findsOneWidget);

    // Settle-once: extra pumps and taps on the end panel pay nothing more.
    await tester.tap(find.text('خلصت المستوى'));
    await tester.pump(const Duration(seconds: 2));
    expect(stub.claimCalls, 1);
    expect(stub.starCalls, 1);
    expect(tester.takeException(), isNull);
  });

  testWidgets('strike replays once, three strikes fail with no payout',
      (tester) async {
    final stub = _Stub();
    const seed = 11;
    final sequences = generateLevelSequences(sequenceLevelSpec(1), seed);
    final wrong = (sequences[0][0] + 1) % sequenceLevelSpec(1).pads;
    await _pumpStart(tester, _harness(stub, seed: seed));

    await tester.tap(find.text('ابدأ المستوى 1'));
    await tester.pump(_watchDuration(1));
    expect(find.text('دورك'), findsOneWidget);

    for (var strike = 1; strike <= 3; strike++) {
      await _tapPad(tester, wrong);
      expect(find.text('مش ده الترتيب'), findsOneWidget);
      await tester.pump(const Duration(milliseconds: 700));
      if (strike < 3) {
        // The same sequence replays, then input opens again.
        expect(find.text('ركز تاني'), findsOneWidget);
        expect(
          find.bySemanticsLabel('باقي ${3 - strike} من 3 محاولات'),
          findsOneWidget,
        );
        await tester.pump(_watchDuration(1));
        expect(find.text('دورك'), findsOneWidget);
      }
    }

    expect(find.text('انتهت المحاولات'), findsOneWidget);
    expect(find.text('حاول تاني'), findsOneWidget);
    expect(stub.claimCalls, 0, reason: 'a failed level pays nothing');
    expect(stub.starCalls, 0);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
      'a strike costs the perfect bonus and a star, replay pays '
      'each position once', (tester) async {
    final stub = _Stub();
    const seed = 3;
    final sequences = generateLevelSequences(sequenceLevelSpec(1), seed);
    await _pumpStart(tester, _harness(stub, seed: seed));

    await tester.tap(find.text('ابدأ المستوى 1'));
    await tester.pump(_watchDuration(1));
    // One correct tap (10 pts), then a wrong one.
    await _tapPad(tester, sequences[0][0]);
    final wrong = (sequences[0][1] + 1) % sequenceLevelSpec(1).pads;
    await _tapPad(tester, wrong);
    await tester.pump(const Duration(milliseconds: 700));
    await tester.pump(_watchDuration(1));
    // Replay: first position already scored, the rest pay, no bonus.
    await _repeatSequence(tester, sequences[0]);
    await tester.pump(const Duration(milliseconds: 700));
    for (var i = 1; i < sequences.length; i++) {
      await tester.pump(_watchDuration(1));
      await _repeatSequence(tester, sequences[i]);
      await tester.pump(const Duration(milliseconds: 700));
    }

    // 165 perfect − 25 lost bonus = 140; one strike → 2 stars.
    expect(find.bySemanticsLabel('النقاط 140'), findsOneWidget);
    expect(find.bySemanticsLabel('نجوم المستوى 2 من 3'), findsOneWidget);
    expect(stub.lastScore, 140);
    expect(stub.lastStars, 2);
  });

  testWidgets('claim refusal never eats the stars', (tester) async {
    final stub = _Stub(claimThrows: true);
    const seed = 7;
    final sequences = generateLevelSequences(sequenceLevelSpec(1), seed);
    await _pumpStart(tester, _harness(stub, seed: seed));

    await tester.tap(find.text('ابدأ المستوى 1'));
    for (var i = 0; i < sequences.length; i++) {
      await tester.pump(_watchDuration(1));
      await _repeatSequence(tester, sequences[i]);
      await tester.pump(const Duration(milliseconds: 700));
    }

    expect(stub.claimCalls, 1);
    expect(stub.starCalls, 1, reason: 'stars attempted in their own try');
    expect(find.textContaining('لسه بتتجهز على السيرفر'), findsOneWidget);
    expect(find.textContaining('رصيدك 43'), findsOneWidget);
  });

  testWidgets('reduced motion keeps the same watch totals', (tester) async {
    final stub = _Stub();
    await _pumpStart(
      tester,
      _harness(stub, seed: 5, reducedMotion: true),
    );
    await tester.tap(find.text('ابدأ المستوى 1'));
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('ركز'), findsOneWidget);
    await tester.pump(_watchDuration(1));
    expect(find.text('دورك'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('leaving mid-watch retires the clock', (tester) async {
    final stub = _Stub();
    await _pumpStart(tester, _harness(stub, seed: 5));
    await tester.tap(find.text('ابدأ المستوى 1'));
    await tester.pump(const Duration(milliseconds: 600));
    await tester.tap(find.bySemanticsLabel('الخروج لشاشة البداية'));
    await tester.pump();
    expect(find.text('ابدأ المستوى 1'), findsOneWidget);
    // No stale flash fires into the start screen.
    await tester.pump(const Duration(seconds: 5));
    expect(find.text('دورك'), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
