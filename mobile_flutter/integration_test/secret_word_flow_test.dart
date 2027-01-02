// The word board, played on the device with a real finger: a drag across the
// letters of a word finds it, the leftover cells stay on the board outlined
// once the last word falls, and the pool under the riddle is those cells.
//
// The repository is an in-memory stub, so the real screen, its gesture arena,
// its Arabic layout and its riddle all run on the emulator while nothing is
// written to the live database.

import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:quizspace_mobile/arcade/secret_word_engine.dart';
import 'package:quizspace_mobile/arcade/secret_word_progress.dart';
import 'package:quizspace_mobile/arcade/secret_word_stages.dart';
import 'package:quizspace_mobile/data/quizspace_repository.dart';
import 'package:quizspace_mobile/design/qs_experiments.dart';
import 'package:quizspace_mobile/design/qs_tokens.dart';
import 'package:quizspace_mobile/design/theme_pref.dart';
import 'package:quizspace_mobile/models/reward_models.dart';
import 'package:quizspace_mobile/screens/secret_word_screen.dart';
import 'uat_frames.dart';

const _boardKey = Key('secret-word-board');

/// The surface converts once per test. A second call in the same test asserts
/// "Surface already converted to an image" (_callback_io.dart line 70), which
/// killed run 48987007971; skipping the conversion in a later test makes
/// takeScreenshot throw "Call convertFlutterSurfaceToImage() before taking a
/// screenshot", which killed run 48989871908. Each test therefore resets this
/// flag and converts once itself.
bool _surfaceConverted = false;
Future<void> _convertOnce(IntegrationTestWidgetsFlutterBinding binding) async {
  if (_surfaceConverted) return;
  await uatConvertSurface(binding);
  _surfaceConverted = true;
}

/// The frame capture is evidence, not the test. On the device it waits for a
/// frame, and on a screen that has stopped animating it can wait forever: run
/// 48981118896 showed the marker for this test's first capture never coming
/// back, and the four-minute test timeout was the only thing that ended it.
/// Bound it, keep the picture when it comes, and let the stage play carry on
/// when it does not.
Future<void> _shoot(IntegrationTestWidgetsFlutterBinding binding, String name) async {
  try {
    await uatShot(binding, name);
  } on TimeoutException {
    debugPrint('UAT: screenshot $name did not come back in 15s; continuing without it');
  } catch (error) {
    debugPrint('UAT: screenshot $name failed ($error); continuing without it');
  }
}

/// Names the await about to run, so a hang on the device says which one never
/// returned instead of leaving the log silent for the rest of the job.
Future<void> _mark(String what, Future<void> future) async {
  debugPrint('UAT-MARK start: $what');
  await future;
  debugPrint('UAT-MARK end: $what');
}

class _StubRepository extends QuizSpaceRepository {
  _StubRepository() : super(supabaseUrl: 'https://offline.invalid', supabaseAnonKey: 'offline');

  int plays = 0;
  int starsAwards = 0;
  final List<int> clearedStages = [];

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
  Future<MiniGamePlay> claimMiniGamePlay({required String game, required int score, GameRunTicket? ticket}) async {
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
    return {'stars_awarded': stars, 'total_stars': 42};
  }
}

/// The middle of a cell, measured off the board as it is actually laid out on
/// the device rather than assumed from the grid.
Offset _centre(WidgetTester tester, SecretWordPuzzle puzzle, (int, int) cell,
    {required bool gridLines}) {
  final rect = tester.getRect(find.byKey(_boardKey));
  final gap = gridLines ? 0.0 : 6.0;
  final size = (rect.width - gap * (puzzle.columns - 1)) / puzzle.columns;
  final pitch = size + gap;
  // The board reads right to left, so a cell's column is counted from the right
  // edge: the drag has to land on the same cell the screen draws.
  final drawnColumn = puzzle.columns - 1 - cell.$2;
  return rect.topLeft +
      Offset(drawnColumn * pitch + size / 2, cell.$1 * pitch + size / 2);
}

/// One finger, dragged the way a person drags: down on the first letter, across
/// each next letter, then up.
Future<void> _dragWord(WidgetTester tester, SecretWordPuzzle puzzle, PlacedWord word) async {
  final points = [
    for (final cell in word.cells)
      _centre(tester, puzzle, cell, gridLines: kSecretWordReferenceLayout),
  ];
  final gesture = await tester.startGesture(points.first);
  await tester.pump(const Duration(milliseconds: 60));
  for (var i = 1; i < points.length; i++) {
    await gesture.moveTo(points[i]);
    await tester.pump(const Duration(milliseconds: 60));
  }
  await gesture.up();
  await tester.pump(const Duration(milliseconds: 400));
}

Future<bool> _pumpUntil(WidgetTester tester, Finder finder,
    {Duration timeout = const Duration(seconds: 30)}) async {
  final end = DateTime.now().add(timeout);
  while (DateTime.now().isBefore(end)) {
    await tester.pump(const Duration(milliseconds: 200));
    if (finder.evaluate().isNotEmpty) return true;
  }
  return false;
}

void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  uatIgnoreKnownFrameworkAssertions();

  testWidgets('a dragged word is found, and the riddle pool is the board leftovers',
      (tester) async {
    uatIgnoreKnownFrameworkAssertions();
    _surfaceConverted = false;
    final repository = _StubRepository();
    final puzzle = buildSecretWordPuzzle(seed: 11);

    await tester.pumpWidget(ThemeScope(
      notifier: ThemePref.memory(ThemeMode.light),
      child: MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: QsTheme.light(),
        locale: const Locale('ar'),
        builder: (context, child) =>
            Directionality(textDirection: TextDirection.rtl, child: child!),
        home: Scaffold(
          body: SafeArea(
            child: SecretWordScreen(repository: repository, seed: 11),
          ),
        ),
      ),
    ));
    await tester.pump(const Duration(seconds: 1));
    expect(await _pumpUntil(tester, find.byKey(_boardKey)), isTrue,
        reason: 'the board never rendered on the device');
    // Android cannot read the Flutter surface for a screenshot until it has been
    // converted to an image view, and the conversion needs a pumped frame: the
    // binding throws on the first takeScreenshot without it. This binding has no
    // revert (3.35.3 offers convert only), and the run ends with the test, so the
    // conversion stays for the screenshots that follow.
    await _convertOnce(binding);
    await tester.pump(const Duration(milliseconds: 400));
    await uatShot(binding, '20-secret-word-board');

    // The first word, found by dragging across its cells.
    await _dragWord(tester, puzzle, puzzle.words.first);
    expect(find.text('1/${puzzle.words.length}'), findsOneWidget,
        reason: 'the drag did not find the first word');
    await uatShot(binding, '21-secret-word-first-found');

    // The rest, one drag each, until the board hands over to the riddle.
    for (final word in puzzle.words.skip(1)) {
      if (find.text('الفزورة').evaluate().isNotEmpty) break;
      await _dragWord(tester, puzzle, word);
    }
    expect(await _pumpUntil(tester, find.text('الفزورة')), isTrue,
        reason: 'the riddle never appeared after the last word');

    // The pool on screen is the leftover cells, in the order they read on the
    // board, and the answer can be spelled from it.
    final tiles = <String>[];
    while (true) {
      final tile = find.byKey(ValueKey('bank-${tiles.length}'));
      if (tile.evaluate().isEmpty) break;
      tiles.add(tester.widget<Text>(find.descendant(of: tile, matching: find.byType(Text))).data!);
    }
    expect(tiles, puzzle.leftoverLetters, reason: 'the pool is not the leftovers');
    expect(tiles.length, puzzle.answer.length + secretWordDecoys,
        reason: 'the pool is not the answer plus four decoys');
    expect(wordsCoverAnswer(tiles, puzzle.answer), isTrue,
        reason: 'the answer cannot be spelled from the pool');
    await uatShot(binding, '22-secret-word-riddle');
  });

  testWidgets('a whole stage plays: every word, the password, and the clear',
      timeout: const Timeout(Duration(minutes: 10)),
      (tester) async {
    uatIgnoreKnownFrameworkAssertions();
    _surfaceConverted = false;
    final repository = _StubRepository();
    final puzzle = puzzleFromStage(secretWordStages.first);

    // No seed: the screen opens the ladder, at the stage the member is on.
    await tester.pumpWidget(ThemeScope(
      notifier: ThemePref.memory(ThemeMode.light),
      child: MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: QsTheme.light(),
        locale: const Locale('ar'),
        builder: (context, child) =>
            Directionality(textDirection: TextDirection.rtl, child: child!),
        home: Scaffold(
          body: SafeArea(child: SecretWordScreen(repository: repository)),
        ),
      ),
    ));
    await tester.pump(const Duration(seconds: 1));
    // No seed: the screen opens on the game's start screen, and the board is
    // behind «ابدأ اللعب». The drive used to drag straight away, so its drags
    // landed on the start screen and the stage never played (the frame taken
    // after the last drag shows the start screen with «مراحل خلصتها 0»).
    final start = find.text('ابدأ اللعب');
    if (start.evaluate().isNotEmpty) {
      debugPrint('UAT: the game opens on its start screen; starting stage one');
      await tester.tap(start.first, warnIfMissed: false);
      await tester.pump(const Duration(milliseconds: 800));
    }
    expect(await _pumpUntil(tester, find.byKey(_boardKey)), isTrue,
        reason: 'the board never rendered on the device');
    await tester.pump(const Duration(milliseconds: 400));
    await _mark('convert 24-stage-one', _convertOnce(binding));
    await _shoot(binding, '24-stage-one');

    for (final word in puzzle.words) {
      await _dragWord(tester, puzzle, word);
    }
    // The host photographs the display here: the stage that was played either
    // shows the password tray, or shows where the drags actually left it.
    await uatHoldFrame('stage-one-after-drags');
    expect(await _pumpUntil(tester, find.byKey(const ValueKey('bank-0'))),
        isTrue, reason: 'the password phase never appeared');
    await tester.pump(const Duration(milliseconds: 400));
    await _mark('convert 25-stage-one-password', _convertOnce(binding));
    await _shoot(binding, '25-stage-one-password');

    // Spell the answer out of the tray: for each letter, the first tile still
    // holding it.
    final used = <int>{};
    for (final letter in puzzle.answer.split('')) {
      var tapped = false;
      for (var i = 0; i < puzzle.leftoverLetters.length; i++) {
        if (used.contains(i) || puzzle.leftoverLetters[i] != letter) continue;
        final tile = find.byKey(ValueKey('bank-$i'));
        if (tile.evaluate().isEmpty) continue;
        await _mark('ensureVisible bank-$i', tester.ensureVisible(tile));
        await tester.pump(const Duration(milliseconds: 80));
        await tester.tap(tile);
        await tester.pump(const Duration(milliseconds: 80));
        used.add(i);
        tapped = true;
        break;
      }
      expect(tapped, isTrue, reason: 'no tile left for "$letter"');
    }

    final confirm = find.text('تأكيد').evaluate().isNotEmpty
        ? find.text('تأكيد')
        : find.text('تحقق من كلمة السر');
    await _mark('ensureVisible confirm', tester.ensureVisible(confirm));
    await tester.pump(const Duration(milliseconds: 80));
    await tester.tap(confirm);
    // The clear is the thing being checked, so the wait is on the record rather
    // than on a piece of text that a scroll might not have built yet.
    final cleared = DateTime.now().add(const Duration(seconds: 20));
    while (repository.clearedStages.isEmpty && DateTime.now().isBefore(cleared)) {
      await tester.pump(const Duration(milliseconds: 200));
    }
    await tester.pump(const Duration(milliseconds: 600));
    await _mark('convert 26-stage-one-cleared', _convertOnce(binding));
    await _shoot(binding, '26-stage-one-cleared');

    // The clear reached the ladder once, for stage one, and paid once:
    // no separate claim and no separate star award on top of it.
    expect(repository.clearedStages, [1],
        reason: 'the stage clear was not recorded once against the ladder');
    expect(repository.plays, 0, reason: 'a separate claim would pay twice');
    expect(repository.starsAwards, 0,
        reason: 'a separate star award would pay twice');
  });
}
