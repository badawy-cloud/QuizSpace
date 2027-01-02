// «الكلمة الناقصة» screen flow: fill, return, confirm, mistake, hint,
// reveal, timeout, and the settle-once split payout with a stub repository.

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quizspace_mobile/arcade/missing_letters_engine.dart';
import 'package:quizspace_mobile/arcade/missing_letters_levels.dart';
import 'package:quizspace_mobile/data/quizspace_repository.dart';
import 'package:quizspace_mobile/design/qs_tokens.dart';
import 'package:quizspace_mobile/models/reward_models.dart';
import 'package:quizspace_mobile/screens/missing_letters_screen.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Stub extends QuizSpaceRepository {
  _Stub({this.cleared = 0, this.claimThrows = false})
      : super(supabaseUrl: 'https://offline.invalid', supabaseAnonKey: 'x');

  final int cleared;
  final bool claimThrows;
  int claimCalls = 0;
  int starsCalls = 0;
  int? claimedScore;
  int? starsLevel;
  int? starsAmount;

  @override
  Future<GameProgress?> loadGameProgress(String game) async => GameProgress(
        game: game,
        clearedLevels: cleared,
        stars: cleared * 2,
        totalStars: 40,
      );

  @override
  Future<MiniGamePlay> claimMiniGamePlay({
    required String game,
    required int score,
    GameRunTicket? ticket,
  }) async {
    claimCalls++;
    claimedScore = score;
    if (claimThrows) {
      throw const MobileSessionException('اللعبة غير معروفة.');
    }
    return const MiniGamePlay(
      ok: true,
      reason: null,
      coinsAwarded: 25,
      xpAwarded: 40,
      coins: 125,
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
    starsCalls++;
    starsLevel = level;
    starsAmount = stars;
    return {'stars_awarded': stars, 'total_stars': 43};
  }
}

Widget _harness(_Stub stub, {int? initialLevel}) {
  return MaterialApp(
    theme: QsTheme.light(),
    locale: const Locale('ar'),
    builder: (context, child) =>
        Directionality(textDirection: TextDirection.rtl, child: child!),
    home: Scaffold(
      body: MissingLettersScreen(repository: stub, initialLevel: initialLevel),
    ),
  );
}

Future<void> _start(WidgetTester tester) async {
  await tester.pump(const Duration(milliseconds: 800));
  await tester.tap(find.text('ابدأ اللعب'));
  await tester.pump(const Duration(milliseconds: 400));
}

Future<void> _tapBankLetter(
  WidgetTester tester,
  MissingLettersLevel level,
  int wordIndex,
  String letter,
) async {
  final bank = missingLettersBankFor(level, wordIndex);
  await tester.tap(find.byKey(Key('ml-bank-${bank.indexOf(letter)}')));
  await tester.pump(const Duration(milliseconds: 200));
}

Future<void> _solveWord(
  WidgetTester tester,
  MissingLettersLevel level,
  int wordIndex,
) async {
  for (final answer in level.words[wordIndex].answers) {
    await _tapBankLetter(tester, level, wordIndex, answer);
  }
  await tester.tap(find.byKey(const Key('ml-confirm')));
  await tester.pump(const Duration(milliseconds: 900));
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  testWidgets('fill, return, confirm: correct pop pays first-try points',
      (tester) async {
    final stub = _Stub();
    await tester.pumpWidget(_harness(stub));
    expect(find.text('الكلمة الناقصة'), findsWidgets);
    expect(find.textContaining('محاولات'), findsNothing,
        reason: 'level games never show daily-attempts copy');
    await _start(tester);

    final level = missingLettersLevel(1);
    final word = level.words.first;
    expect(find.text(word.category), findsOneWidget);
    expect(find.text(word.clue), findsNothing,
        reason: 'levels 1-5 show the category only');

    // Fill a wrong letter, return it by tapping the slot, then solve.
    final wrong = missingLettersDistractors(level, word).first;
    await _tapBankLetter(tester, level, 0, wrong);
    await tester.tap(find.byKey(const Key('ml-slot-0')));
    await tester.pump(const Duration(milliseconds: 200));
    await _tapBankLetter(tester, level, 0, word.answers.single);
    await tester.tap(find.byKey(const Key('ml-confirm')));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.textContaining('+100 نقطة'), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 700));
    expect(find.text('كلمة 2 من 5'), findsOneWidget);
  });

  testWidgets('wrong confirm shakes a mistake in, hint fills for -30',
      (tester) async {
    final stub = _Stub();
    await tester.pumpWidget(_harness(stub));
    await _start(tester);

    final level = missingLettersLevel(1);
    final word = level.words.first;
    final wrong = missingLettersDistractors(level, word).first;
    await _tapBankLetter(tester, level, 0, wrong);
    await tester.tap(find.byKey(const Key('ml-confirm')));
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.textContaining('مش صح'), findsOneWidget);

    await tester.tap(find.byKey(const Key('ml-hint')));
    await tester.pump(const Duration(milliseconds: 200));
    // The hint stays available every press (each fills the next slot
    // and costs again); it no longer turns into «استخدمت التلميح».
    expect(find.textContaining('تلميح (خصم'), findsOneWidget);
    await tester.tap(find.byKey(const Key('ml-confirm')));
    await tester.pump(const Duration(milliseconds: 300));
    // 40 + 40, no first-try bonus after the mistake, minus the hint.
    expect(find.textContaining('+50 نقطة'), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 700));
    expect(find.text('كلمة 2 من 5'), findsOneWidget);
  });

  testWidgets('three mistakes reveal the word for zero and move on',
      (tester) async {
    final stub = _Stub();
    await tester.pumpWidget(_harness(stub));
    await _start(tester);

    final level = missingLettersLevel(1);
    final word = level.words.first;
    final wrong = missingLettersDistractors(level, word).first;
    await _tapBankLetter(tester, level, 0, wrong);
    for (var i = 0; i < 3; i++) {
      await tester.tap(find.byKey(const Key('ml-confirm')));
      await tester.pump(const Duration(milliseconds: 400));
    }
    expect(find.text('الكلمة كانت ${word.word}'), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 1400));
    expect(find.text('كلمة 2 من 5'), findsOneWidget);
    expect(stub.claimCalls, 0, reason: 'nothing pays mid-level');
  });

  testWidgets('completing a level settles claim and stars exactly once',
      (tester) async {
    final stub = _Stub();
    await tester.pumpWidget(_harness(stub));
    await _start(tester);

    final level = missingLettersLevel(1);
    for (var i = 0; i < 5; i++) {
      await _solveWord(tester, level, i);
    }
    await tester.pump(const Duration(milliseconds: 600));
    expect(find.text('مستوى كامل'), findsOneWidget);
    expect(stub.claimCalls, 1);
    expect(stub.claimedScore, 500, reason: 'five first-try 4-letter words');
    expect(stub.starsCalls, 1);
    expect(stub.starsLevel, 1);
    expect(stub.starsAmount, 3);
    expect(find.text('+25 عملة'), findsOneWidget);
    expect(find.text('+40 خبرة'), findsOneWidget);
    expect(find.text('+3 نجمة'), findsOneWidget);

    await tester.pump(const Duration(seconds: 2));
    expect(stub.claimCalls, 1, reason: 'settle-once');
    expect(stub.starsCalls, 1, reason: 'settle-once');

    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getInt(missingLettersClearedCacheKey), 1);
  });

  testWidgets('a refusing claim never costs the stars', (tester) async {
    final stub = _Stub(claimThrows: true);
    await tester.pumpWidget(_harness(stub));
    await _start(tester);

    final level = missingLettersLevel(1);
    for (var i = 0; i < 5; i++) {
      await _solveWord(tester, level, i);
    }
    await tester.pump(const Duration(milliseconds: 600));
    expect(stub.claimCalls, 1);
    expect(stub.starsCalls, 1, reason: 'stars settle in their own try block');
    expect(find.textContaining('لسه بتتجهز على السيرفر'), findsOneWidget);
    expect(find.text('+3 نجمة'), findsOneWidget);
  });

  testWidgets('timeout fails the level, pays nothing, retry reopens it',
      (tester) async {
    final stub = _Stub(cleared: 15);
    await tester.pumpWidget(_harness(stub, initialLevel: 16));
    await _start(tester);
    expect(find.text('150 ثانية'), findsOneWidget);

    await tester.pump(const Duration(seconds: 151));
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('انتهى الوقت'), findsOneWidget);
    expect(stub.claimCalls, 0);
    expect(stub.starsCalls, 0);

    await tester.tap(find.text('حاول تاني'));
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('كلمة 1 من 5'), findsOneWidget);
    expect(find.text('150 ثانية'), findsOneWidget);
  });

  testWidgets('locked levels do not select, cleared levels show a check',
      (tester) async {
    final stub = _Stub(cleared: 2);
    // Tall enough for the whole level grid to be on screen.
    tester.view.physicalSize = const Size(800, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final semantics = tester.ensureSemantics();
    await tester.pumpWidget(_harness(stub));
    // Two pumps: the entrance tickers start on the first frame.
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump(const Duration(milliseconds: 600));
    expect(find.text('المستوى 3'), findsOneWidget,
        reason: 'opens on the first uncleared level');
    expect(find.bySemanticsLabel('المستوى 2 مخلص'), findsOneWidget);
    expect(find.bySemanticsLabel('المستوى 4 مقفل'), findsOneWidget);

    await tester.tap(find.bySemanticsLabel('المستوى 4 مقفل'));
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.text('المستوى 3'), findsOneWidget,
        reason: 'a locked chip never selects');

    await tester.tap(find.bySemanticsLabel('المستوى 1 مخلص'));
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.text('المستوى 1'), findsOneWidget,
        reason: 'cleared levels stay open for replay');
    semantics.dispose();
  });
}
