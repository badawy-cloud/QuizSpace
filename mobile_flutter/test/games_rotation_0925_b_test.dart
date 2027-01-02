// Games rotation 09:25 part B: Secret Word + Missing Letters.
//
// Stale loads must not yank a chosen level, a double-tap must not count
// two mistakes, server payload numbers arriving as strings (or negative)
// must land honestly, a reused
// screen state follows its new stage/level instead of the old board.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quizspace_mobile/arcade/missing_letters_engine.dart';
import 'package:quizspace_mobile/arcade/missing_letters_levels.dart';
import 'package:quizspace_mobile/arcade/secret_word_progress.dart';
import 'package:quizspace_mobile/data/quizspace_repository.dart';
import 'package:quizspace_mobile/design/qs_tokens.dart';
import 'package:quizspace_mobile/models/reward_models.dart';
import 'package:quizspace_mobile/screens/missing_letters_screen.dart';
import 'package:quizspace_mobile/screens/secret_word_screen.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Stub extends QuizSpaceRepository {
  _Stub({this.progressGate, this.starsPayload, this.negativeClaim = false})
      : super(supabaseUrl: 'https://offline.invalid', supabaseAnonKey: 'x');

  final Completer<GameProgress?>? progressGate;
  final Map<String, dynamic>? starsPayload;
  final bool negativeClaim;
  int claimCalls = 0;

  @override
  Future<GameProgress?> loadGameProgress(String game) {
    final gate = progressGate;
    if (gate != null) return gate.future;
    return Future.value(
        GameProgress(game: game, clearedLevels: 0, stars: 0, totalStars: 0));
  }

  @override
  Future<MiniGamePlay> claimMiniGamePlay({
    required String game,
    required int score,
    GameRunTicket? ticket,
  }) async {
    claimCalls++;
    return MiniGamePlay(
      ok: true,
      reason: null,
      coinsAwarded: negativeClaim ? -5 : 25,
      xpAwarded: negativeClaim ? -2 : 40,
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
  }) async =>
      starsPayload ?? {'stars_awarded': stars, 'total_stars': 43};

  @override
  Future<SecretWordProgress?> loadSecretWordProgress() async =>
      SecretWordProgress.empty;

  @override
  Future<SecretWordClearResult> clearSecretWordStage({
    required int stage,
    required int score,
    required int hintsUsed,
    required int wrongAttempts,
    String? expectedUid,
  }) async =>
      const SecretWordClearResult(ok: true, coinsAwarded: 1);
}

Widget _ml(_Stub stub, {int? initialLevel}) => MaterialApp(
      theme: QsTheme.light(),
      locale: const Locale('ar'),
      builder: (context, child) =>
          Directionality(textDirection: TextDirection.rtl, child: child!),
      home: Scaffold(
          body: MissingLettersScreen(
              repository: stub, initialLevel: initialLevel)),
    );

Future<void> _startMl(WidgetTester tester) async {
  await tester.pump(const Duration(milliseconds: 800));
  await tester.tap(find.text('ابدأ اللعب'));
  await tester.pump(const Duration(milliseconds: 400));
}

Future<void> _solveMlWord(WidgetTester tester, int wordIndex) async {
  final level = missingLettersLevel(1);
  final bank = missingLettersBankFor(level, wordIndex);
  for (final answer in level.words[wordIndex].answers) {
    await tester.tap(find.byKey(Key('ml-bank-${bank.indexOf(answer)}')));
    await tester.pump(const Duration(milliseconds: 150));
  }
  await tester.tap(find.byKey(const Key('ml-confirm')));
  await tester.pump(const Duration(milliseconds: 900));
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  testWidgets('missing letters: double-tap wrong confirm is one mistake',
      (tester) async {
    final stub = _Stub();
    await tester.pumpWidget(_ml(stub));
    await _startMl(tester);
    final level = missingLettersLevel(1);
    final bank = missingLettersBankFor(level, 0);
    final wrong = missingLettersDistractors(level, level.words.first).first;
    await tester.tap(find.byKey(Key('ml-bank-${bank.indexOf(wrong)}')));
    await tester.pump(const Duration(milliseconds: 150));
    await tester.tap(find.byKey(const Key('ml-confirm')));
    await tester.pump(const Duration(milliseconds: 60));
    await tester.tap(find.byKey(const Key('ml-confirm')));
    await tester.pump(const Duration(milliseconds: 60));
    expect(find.textContaining('غلطة 1 من'), findsOneWidget);
    expect(find.textContaining('غلطة 2 من'), findsNothing);
    // After the beat, a deliberate re-confirm counts again.
    await tester.pump(const Duration(milliseconds: 500));
    await tester.tap(find.byKey(const Key('ml-confirm')));
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.textContaining('غلطة 2 من'), findsOneWidget);
  });

  testWidgets('missing letters: late progress does not yank a started level',
      (tester) async {
    final gate = Completer<GameProgress?>();
    final stub = _Stub(progressGate: gate);
    await tester.pumpWidget(_ml(stub));
    await _startMl(tester);
    expect(find.text('كلمة 1 من 5'), findsOneWidget);
    gate.complete(const GameProgress(
        game: missingLettersGameId,
        clearedLevels: 5,
        stars: 12,
        totalStars: 12));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.text('رجوع'));
    await tester.pump(const Duration(milliseconds: 400));
    // Back on the start screen the played level stays selected; the
    // merged unlocks still show in the stats.
    expect(find.text('المستوى 1'), findsOneWidget);
    expect(find.text('المستوى 6'), findsNothing);
    expect(find.textContaining('5 من'), findsOneWidget);
  });

  testWidgets('missing letters: out-of-range initial level clamps',
      (tester) async {
    tester.view.physicalSize = const Size(800, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(_ml(_Stub(), initialLevel: 999));
    await tester.pump(const Duration(milliseconds: 800));
    expect(find.text('المستوى ${missingLettersLevels.length}'), findsOneWidget);
    await tester.pumpWidget(_ml(_Stub(), initialLevel: 0));
    await tester.pump(const Duration(milliseconds: 800));
    expect(find.text('المستوى 1'), findsOneWidget);
  });

  testWidgets('missing letters: string stars and negative claim land honestly',
      (tester) async {
    final stub = _Stub(
        starsPayload: {'stars_awarded': '3', 'total_stars': '43'},
        negativeClaim: true);
    await tester.pumpWidget(_ml(stub));
    await _startMl(tester);
    for (var i = 0; i < 5; i++) {
      await _solveMlWord(tester, i);
    }
    await tester.pump(const Duration(milliseconds: 600));
    expect(find.text('مستوى كامل'), findsOneWidget);
    expect(find.text('+3 نجمة'), findsOneWidget);
    expect(find.text('+0 عملة'), findsOneWidget);
    expect(find.textContaining('+-'), findsNothing);
    expect(find.text('جاري تسجيل النتيجة'), findsNothing);
    expect(stub.claimCalls, 1);
  });

  testWidgets('missing letters: NaN stars payload is a note, not a crash',
      (tester) async {
    final stub = _Stub(starsPayload: {'stars_awarded': double.nan});
    await tester.pumpWidget(_ml(stub));
    await _startMl(tester);
    for (var i = 0; i < 5; i++) {
      await _solveMlWord(tester, i);
    }
    await tester.pump(const Duration(milliseconds: 600));
    expect(find.text('تعذر تسجيل النجوم دلوقتي.'), findsOneWidget);
    expect(find.text('جاري تسجيل النتيجة'), findsNothing);
  });

  testWidgets('secret word: reused state follows the new stage',
      (tester) async {
    tester.view.physicalSize = const Size(390 * 3, 844 * 3);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final stub = _Stub();
    Widget screen(int stage) => MaterialApp(
          theme: QsTheme.light(),
          locale: const Locale('ar'),
          builder: (context, child) =>
              Directionality(textDirection: TextDirection.rtl, child: child!),
          home: Scaffold(
              body: SecretWordScreen(repository: stub, stageNumber: stage)),
        );
    await tester.pumpWidget(screen(1));
    await tester.pump(const Duration(milliseconds: 600));
    expect(find.textContaining('1 من $secretWordStageCount'), findsWidgets);
    await tester.pumpWidget(screen(2));
    await tester.pump(const Duration(milliseconds: 600));
    expect(find.textContaining('2 من $secretWordStageCount'), findsWidgets);
  });
}
