// A whole stage, played: every word dragged off the board, the password spelled
// from what is left, and the clear recorded once.
//
// This is the flow the emulator drive plays, written as a widget test so it can
// run on every change rather than once a night on a device. It plays stage one
// of the ladder in both layouts, because the page behind the flag is the one
// people will see and the older layout still has to work.
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quizspace_mobile/arcade/secret_word_cards.dart';
import 'package:quizspace_mobile/arcade/secret_word_engine.dart';
import 'package:quizspace_mobile/arcade/secret_word_progress.dart';
import 'package:quizspace_mobile/arcade/secret_word_stages.dart';
import 'package:quizspace_mobile/data/quizspace_repository.dart';
import 'package:quizspace_mobile/design/qs_experiments.dart';
import 'package:quizspace_mobile/design/qs_tokens.dart';
import 'package:quizspace_mobile/models/reward_models.dart';
import 'package:quizspace_mobile/screens/secret_word_screen.dart';

const _boardKey = Key('secret-word-board');

class _RecordingRepository extends QuizSpaceRepository {
  _RecordingRepository()
      : super(
            supabaseUrl: 'https://offline.invalid', supabaseAnonKey: 'offline');

  int plays = 0;
  int starsAwards = 0;

  /// The level each star award was asked to pay for, in order.
  final List<int> awardLevels = [];
  final List<int> clearedStages = [];
  int progressReads = 0;

  @override
  Future<SecretWordProgress?> loadSecretWordProgress() async {
    progressReads += 1;
    return SecretWordProgress.empty;
  }

  @override
  Future<SecretWordClearResult> clearSecretWordStage({
    required int stage,
    required int score,
    required int hintsUsed,
    required int wrongAttempts,
    String? expectedUid,
  }) async {
    clearedStages.add(stage);
    // The one unified payout: coins, XP and stars from the clear itself.
    return SecretWordClearResult(
      ok: true,
      progress: SecretWordProgress.empty.record(stage, 3),
      coinsAwarded: 12,
      xpAwarded: 30,
      starsAwarded: 3,
      totalStars: 42,
    );
  }

  @override
  Future<MiniGamePlay> claimMiniGamePlay(
      {required String game, required int score, GameRunTicket? ticket}) async {
    plays += 1;
    return const MiniGamePlay(
        ok: true,
        reason: null,
        coinsAwarded: 12,
        xpAwarded: 30,
        coins: 120,
        xp: 900,
        allowance: null);
  }

  @override
  Future<Map<String, dynamic>> awardGameStars(
      {required String game, required int level, required int stars, GameRunTicket? ticket}) async {
    starsAwards += 1;
    awardLevels.add(level);
    return {'stars_awarded': stars, 'total_stars': 42};
  }
}

/// The centre of a cell as the board actually draws it: the columns count from
/// the right edge, because the board reads right to left.
Offset _centre(WidgetTester tester, SecretWordPuzzle puzzle, (int, int) cell,
    {required bool gridLines}) {
  final rect = tester.getRect(find.byKey(_boardKey));
  final gap = gridLines ? 0.0 : 6.0;
  final size = (rect.width - gap * (puzzle.columns - 1)) / puzzle.columns;
  final pitch = size + gap;
  final drawnColumn = puzzle.columns - 1 - cell.$2;
  return rect.topLeft +
      Offset(drawnColumn * pitch + size / 2, cell.$1 * pitch + size / 2);
}

Future<void> _dragWord(
    WidgetTester tester, SecretWordPuzzle puzzle, PlacedWord word,
    {required bool gridLines}) async {
  final points = [
    for (final cell in word.cells)
      _centre(tester, puzzle, cell, gridLines: gridLines),
  ];
  final gesture = await tester.startGesture(points.first);
  await tester.pump(const Duration(milliseconds: 40));
  for (var i = 1; i < points.length; i++) {
    await gesture.moveTo(points[i]);
    await tester.pump(const Duration(milliseconds: 40));
  }
  await gesture.up();
  await tester.pump(const Duration(milliseconds: 120));
}

/// Spells the password out of the tray: for each letter of the answer, tap the
/// first letter still in the pool that matches it.
Future<void> _spellPassword(
    WidgetTester tester, SecretWordPuzzle puzzle) async {
  final used = <int>{};
  for (final letter in puzzle.answer.split('')) {
    var tapped = false;
    for (var i = 0; i < puzzle.leftoverLetters.length; i++) {
      if (used.contains(i)) continue;
      if (puzzle.leftoverLetters[i] != letter) continue;
      final tile = find.byKey(ValueKey('bank-$i'));
      if (tile.evaluate().isEmpty) continue;
      // The reveal page does not scroll; the tile is already on screen.
      await tester.ensureVisible(tile);
      await tester.pump(const Duration(milliseconds: 60));
      await tester.tap(tile);
      await tester.pump(const Duration(milliseconds: 60));
      used.add(i);
      tapped = true;
      break;
    }
    expect(tapped, isTrue, reason: 'no tile left for "$letter"');
  }
}

Future<void> _playStageOne(WidgetTester tester, _RecordingRepository repository,
    {required bool reference}) async {
  kSecretWordReferenceLayout = reference;
  addTearDown(() => kSecretWordReferenceLayout = false);

  tester.view.physicalSize = const Size(390 * 3, 844 * 3);
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);

  final puzzle = puzzleFromStage(secretWordStages.first);
  await tester.pumpWidget(MaterialApp(
    theme: QsTheme.light(),
    locale: const Locale('ar'),
    builder: (context, child) =>
        Directionality(textDirection: TextDirection.rtl, child: child!),
    home: Scaffold(
        body: SafeArea(child: SecretWordScreen(repository: repository))),
  ));
  await tester.pump(const Duration(milliseconds: 300));
  await tester.pump(const Duration(milliseconds: 300));
  // The start envelope covers the board until it is opened.
  await tester.tap(find.text('ابدأ اللعب'));
  await tester.pump(const Duration(milliseconds: 300));
  expect(find.byKey(_boardKey), findsOneWidget,
      reason: 'the board never rendered');

  for (final word in puzzle.words) {
    await _dragWord(tester, puzzle, word, gridLines: reference);
  }
  // The page clears away: after the transition the board and the word bank
  // are gone and only the remaining letters stand on the sheet, cubes above.
  await tester.pump(const Duration(milliseconds: 700));
  expect(find.byKey(_boardKey), findsNothing,
      reason: 'the board stayed on screen after the last word');
  expect(find.byType(SwSecretReveal), findsOneWidget);
  expect(find.byType(Scrollable), findsNothing);
  final cube = tester.getRect(find.byKey(const ValueKey('reveal-cube-0')));
  final letter = tester.getRect(find.byKey(const ValueKey('bank-0')));
  expect(cube.bottom, lessThanOrEqualTo(letter.top),
      reason: 'the cubes sit above the remaining letters');
  expect(find.text(puzzle.answer), findsNothing,
      reason: 'the answer was on screen before it was spelled');

  await _spellPassword(tester, puzzle);
  final confirm = find.text('تأكيد').evaluate().isNotEmpty
      ? find.text('تأكيد')
      : find.text('تحقق من كلمة السر');
  expect(confirm, findsOneWidget);
  await tester.ensureVisible(confirm);
  await tester.pump(const Duration(milliseconds: 60));
  await tester.tap(confirm);
  await tester.pump(const Duration(milliseconds: 400));
  await tester.pump(const Duration(milliseconds: 400));
}

/// The arcade's own faces, loaded so the page is measured with the letters it
/// will really draw: the test's stand-in font is wider, and a button that fits
/// on a phone would otherwise be reported as overflowing.
Future<void> _loadFonts() async {
  Future<void> load(String family, List<String> files) async {
    final loader = FontLoader(family);
    for (final file in files) {
      loader.addFont(rootBundle.load(file));
    }
    await loader.load();
  }

  await load('QsGameBody', [
    'assets/fonts/IBMPlexSansArabic-Regular.ttf',
    'assets/fonts/IBMPlexSansArabic-Medium.ttf',
    'assets/fonts/IBMPlexSansArabic-SemiBold.ttf',
    'assets/fonts/IBMPlexSansArabic-Bold.ttf',
  ]);
  await load('QsGameDisplay', ['assets/fonts/BalooBhaijaan2.ttf']);
  await load('QsAppFont', [
    'assets/fonts/QsApp-SemiBold.ttf',
    'assets/fonts/QsApp-Heavy.ttf',
  ]);
}

void main() {
  setUpAll(_loadFonts);

  for (final reference in [true, false]) {
    testWidgets(
        'stage one plays to a clear and pays once (${reference ? 'design file layout' : 'older layout'})',
        (tester) async {
      final repository = _RecordingRepository();
      await _playStageOne(tester, repository, reference: reference);

      // The clear reached the ladder exactly once, for stage one.
      expect(repository.clearedStages, [1],
          reason: 'the stage clear was not recorded once against the ladder');
      // And the payout came from that one clear alone: no separate
      // mini-game claim and no separate star award, so it cannot pay
      // twice.
      expect(repository.plays, 0,
          reason: 'a separate claim would pay the clear a second time');
      expect(repository.starsAwards, 0,
          reason: 'a separate star award would pay the stars twice');
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets(
      'next-stage inside the room clears the stage actually played',
      (tester) async {
    // Entry level is 1. Clearing stage one and moving to stage two from
    // inside the room must clear (and pay) stage two, not stage one again.
    final repository = _RecordingRepository();
    await _playStageOne(tester, repository, reference: false);
    expect(repository.clearedStages, [1]);

    final next = find.text('المرحلة اللي بعدها');
    expect(next, findsOneWidget, reason: 'no next-stage door after the clear');
    await tester.tap(next);
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.byKey(_boardKey), findsOneWidget);

    final puzzle = puzzleFromStage(secretWordStages[1]);
    for (final word in puzzle.words) {
      await _dragWord(tester, puzzle, word, gridLines: false);
    }
    await tester.pump(const Duration(milliseconds: 200));
    await _spellPassword(tester, puzzle);
    final confirm = find.text('تأكيد').evaluate().isNotEmpty
        ? find.text('تأكيد')
        : find.text('تحقق من كلمة السر');
    expect(confirm, findsOneWidget);
    await tester.ensureVisible(confirm);
    await tester.pump(const Duration(milliseconds: 60));
    await tester.tap(confirm);
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump(const Duration(milliseconds: 400));

    expect(repository.clearedStages, [1, 2],
        reason: 'the clear must pay for the stage played, not the entry level');
    expect(repository.plays, 0);
    expect(repository.starsAwards, 0);
    expect(tester.takeException(), isNull);
  });
}
