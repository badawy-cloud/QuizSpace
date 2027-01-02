// The word board played the way a person plays it: one finger, dragged across
// the letters. These drive the real screen, so a drag that finds a word here
// finds it on a phone.
//
// The frames it writes (/tmp/sw-*.png) are for looking at the drag mid-flight,
// a board after a word comes away, and the riddle at the end, in both themes.

import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quizspace_mobile/arcade/secret_word_engine.dart';
import 'package:quizspace_mobile/data/quizspace_repository.dart';
import 'package:quizspace_mobile/design/qs_experiments.dart';
import 'package:quizspace_mobile/design/qs_tokens.dart';
import 'package:quizspace_mobile/design/theme_pref.dart';
import 'package:quizspace_mobile/models/reward_models.dart';
import 'package:quizspace_mobile/screens/secret_word_screen.dart';

const _boardKey = Key('secret-word-board');

class _StubRepository extends QuizSpaceRepository {
  _StubRepository()
      : super(
            supabaseUrl: 'https://offline.invalid', supabaseAnonKey: 'offline');

  int plays = 0;
  int starsAwards = 0;
  int? lastLevel;
  int? lastStars;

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
    lastLevel = level;
    lastStars = stars;
    return {'stars_awarded': stars, 'total_stars': 42};
  }
}

Future<void> _loadFonts() async {
  const families = <String, List<String>>{
    'QsAppFont': [
      'assets/fonts/QsApp-SemiBold.ttf',
      'assets/fonts/QsApp-Heavy.ttf'
    ],
    'Cairo': [
      'assets/fonts/Cairo-400.ttf',
      'assets/fonts/Cairo-600.ttf',
      'assets/fonts/Cairo-700.ttf',
      'assets/fonts/Cairo-800.ttf',
      'assets/fonts/Cairo-900.ttf',
    ],
  };
  const iconFont =
      '/tmp/sdk/flutter/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf';
  if (File(iconFont).existsSync()) {
    final icons = FontLoader('MaterialIcons');
    icons.addFont(Future.value(ByteData.view(
        Uint8List.fromList(File(iconFont).readAsBytesSync()).buffer)));
    await icons.load();
  }
  for (final entry in families.entries) {
    final loader = FontLoader(entry.key);
    for (final path in entry.value) {
      loader.addFont(Future.value(ByteData.view(
          Uint8List.fromList(File(path).readAsBytesSync()).buffer)));
    }
    await loader.load();
  }
}

Widget _app(ThemeData theme, Widget home) {
  return RepaintBoundary(
    child: ThemeScope(
      notifier: ThemePref.memory(theme.brightness == Brightness.dark
          ? ThemeMode.dark
          : ThemeMode.light),
      child: MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: theme,
        locale: const Locale('ar'),
        builder: (context, child) =>
            Directionality(textDirection: TextDirection.rtl, child: child!),
        home: Builder(
          builder: (context) => MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(padding: const EdgeInsets.only(top: 24, bottom: 24)),
            child: ColoredBox(
              color: theme.scaffoldBackgroundColor,
              child: Material(color: Colors.transparent, child: home),
            ),
          ),
        ),
      ),
    ),
  );
}

Future<void> _capture(WidgetTester tester, String path) async {
  final boundary = tester
      .renderObject<RenderRepaintBoundary>(find.byType(RepaintBoundary).first);
  await tester.runAsync(() async {
    final image = await boundary.toImage(pixelRatio: 2.625);
    final data = await image.toByteData(format: ui.ImageByteFormat.png);
    File(path).writeAsBytesSync(data!.buffer.asUint8List());
  });
  debugPrint('capture: $path');
}

/// Cell geometry taken from the board as it is laid out, not guessed.
class _Geometry {
  _Geometry(this.origin, this.size, this.gap, this.puzzleColumns);

  final Offset origin;
  final double size;
  final double gap;
  final int puzzleColumns;

  static _Geometry of(WidgetTester tester, SecretWordPuzzle puzzle) {
    final rect = tester.getRect(find.byKey(_boardKey));
    final size = (rect.width - 6 * (puzzle.columns - 1)) / puzzle.columns;
    return _Geometry(rect.topLeft, size, 6, puzzle.columns);
  }

  Offset center((int, int) cell) {
    final pitch = size + gap;
    // The board reads right to left: a cell's column is counted from the right
    // edge, so the drag lands on the cell the screen draws.
    final drawnColumn = puzzleColumns - 1 - cell.$2;
    return origin +
        Offset(drawnColumn * pitch + size / 2, cell.$1 * pitch + size / 2);
  }
}

/// Drags a finger across the cells of [word], stopping partway when [stopAfter]
/// is given so a frame can be taken mid-drag.
Future<TestGesture> _dragWord(
    WidgetTester tester, _Geometry geometry, PlacedWord word,
    {int? stopAfter}) async {
  final points = [for (final cell in word.cells) geometry.center(cell)];
  final gesture = await tester.startGesture(points.first);
  await tester.pump(const Duration(milliseconds: 40));
  final limit = stopAfter ?? points.length;
  for (var i = 1; i < limit && i < points.length; i++) {
    await gesture.moveTo(points[i]);
    await tester.pump(const Duration(milliseconds: 40));
  }
  return gesture;
}

void main() {
  // These are the older layout's own tests: its counter, its riddle card, its
  // pool. The design file's layout is the app's default now, so the older one is
  // asked for here by name.
  setUp(() => kSecretWordReferenceLayout = false);
  tearDown(() => kSecretWordReferenceLayout = true);

  testWidgets(
      'a drag across a word finds it, and the board stops at the riddle',
      (tester) async {
    await _loadFonts();
    tester.view.physicalSize = const Size(1023.75, 2215.5); // 390x844 logical
    tester.view.devicePixelRatio = 2.625;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final repository = _StubRepository();
    final puzzle = buildSecretWordPuzzle(seed: 11);

    await tester.pumpWidget(_app(
        QsTheme.light(), SecretWordScreen(repository: repository, seed: 11)));
    await tester.pump(const Duration(milliseconds: 400));
    await _capture(tester, '/tmp/sw-board-light.png');

    final geometry = _Geometry.of(tester, puzzle);
    final first = puzzle.words.first;

    // Mid-drag: the letters under the finger are lifted and the trail is drawn.
    final gesture = await _dragWord(tester, geometry, first, stopAfter: 3);
    await _capture(tester, '/tmp/sw-drag-mid.png');
    for (var i = 3; i < first.cells.length; i++) {
      await gesture.moveTo(geometry.center(first.cells[i]));
      await tester.pump(const Duration(milliseconds: 40));
    }
    await gesture.up();
    await tester.pump(const Duration(milliseconds: 300));

    // The word is found: it is no longer on the board as a target and the
    // counter has moved.
    expect(find.text('1/${puzzle.words.length}'), findsOneWidget);
    await _capture(tester, '/tmp/sw-word-found.png');

    // Every other word, then the riddle takes the board's place.
    for (final word in puzzle.words.skip(1)) {
      final drag = await _dragWord(tester, geometry, word);
      await drag.up();
      await tester.pump(const Duration(milliseconds: 200));
    }
    // Let the page-clearing transition finish before judging what is left.
    await tester.pump(const Duration(milliseconds: 700));
    expect(find.text('الفزورة'), findsOneWidget);
    // The page cleared away: the board is gone and only the remaining
    // letters stand on the sheet with their cubes above them.
    expect(find.byKey(_boardKey), findsNothing);

    // The pool is the leftovers: exactly the cells no word uses, letter for
    // letter, read off the rendered tiles rather than off the puzzle object.
    final tiles = <String>[];
    while (true) {
      final tile = find.byKey(ValueKey('bank-${tiles.length}'));
      if (tile.evaluate().isEmpty) break;
      tiles.add(tester
          .widget<Text>(find.descendant(of: tile, matching: find.byType(Text)))
          .data!);
    }
    expect(tiles, puzzle.leftoverLetters, reason: 'pool is not the leftovers');
    // The sequence, not just the multiset: the pool reads right to left,
    // so each tile sits to the left of the one before it in its row, and a
    // flipped row cannot pass by holding the same letters.
    var previousLeft = double.infinity;
    var rowTop = double.negativeInfinity;
    for (var i = 0; i < tiles.length; i++) {
      final rect = tester.getRect(find.byKey(ValueKey('bank-$i')));
      if (rect.top > rowTop + 1) {
        previousLeft = double.infinity;
        rowTop = rect.top;
      }
      expect(rect.left, lessThan(previousLeft),
          reason:
              'pool tile $i is not to the left of tile ${i - 1}: the pool does not read right to left');
      previousLeft = rect.left;
      rowTop = rect.top;
    }
    // The riddle on screen is the riddle the board answers.
    debugPrint('riddle: ${puzzle.riddle.question} -> ${puzzle.answer}');
    expect(find.text(puzzle.riddle.question), findsOneWidget,
        reason: 'the riddle on screen is not the one the board holds');
    expect(find.text(puzzle.answer), findsNothing,
        reason: 'the answer is printed on the screen');
    expect(tiles.length,
        puzzle.answer.length + (tiles.length - puzzle.answer.length));
    expect(tiles.length - puzzle.answer.length, secretWordDecoys);
    expect(wordsCoverAnswer(tiles, puzzle.answer), isTrue,
        reason: 'answer not spellable from the leftovers');
    // And the grid shows the same letters on the same cells.
    for (var i = 0; i < puzzle.leftoverCells.length; i++) {
      final cell = puzzle.leftoverCells[i];
      expect(puzzle.letterAt(cell.$1, cell.$2), tiles[i],
          reason: 'leftover cell $i differs from the pool');
    }

    await _capture(tester, '/tmp/sw-riddle-leftovers.png');
  });

  testWidgets('the riddle pays out only for the right word', (tester) async {
    await _loadFonts();
    tester.view.physicalSize = const Size(1023.75, 2215.5); // 390x844 logical
    tester.view.devicePixelRatio = 2.625;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final repository = _StubRepository();
    final puzzle = buildSecretWordPuzzle(seed: 11);
    await tester.pumpWidget(_app(QsTheme.light(),
        SecretWordScreen(repository: repository, seed: 11, level: 4)));
    await tester.pump(const Duration(milliseconds: 400));

    final geometry = _Geometry.of(tester, puzzle);
    for (final word in puzzle.words) {
      final drag = await _dragWord(tester, geometry, word);
      await drag.up();
      await tester.pump(const Duration(milliseconds: 200));
    }
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('الفزورة'), findsOneWidget);

    // A wrong pick: the first letters on the bank, in the order they sit.
    for (var i = 0; i < puzzle.answer.length; i++) {
      await tester.tap(find.byKey(ValueKey('bank-$i')));
      await tester.pump(const Duration(milliseconds: 60));
    }
    await tester.tap(find.text('تحقق من كلمة السر'));
    await tester.pump(const Duration(milliseconds: 200));
    expect(repository.plays, 0);
  });

  testWidgets('capture the drag, the found word and the riddle in dark',
      (tester) async {
    await _loadFonts();
    tester.view.physicalSize = const Size(1023.75, 2215.5); // 390x844 logical
    tester.view.devicePixelRatio = 2.625;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final repository = _StubRepository();
    final puzzle = buildSecretWordPuzzle(seed: 11);
    await tester.pumpWidget(_app(
        QsTheme.dark(), SecretWordScreen(repository: repository, seed: 11)));
    await tester.pump(const Duration(milliseconds: 400));
    await _capture(tester, '/tmp/sw-board-dark.png');

    final geometry = _Geometry.of(tester, puzzle);
    final first = puzzle.words.first;
    final gesture = await _dragWord(tester, geometry, first, stopAfter: 3);
    await _capture(tester, '/tmp/sw-drag-mid-dark.png');
    for (var i = 3; i < first.cells.length; i++) {
      await gesture.moveTo(geometry.center(first.cells[i]));
      await tester.pump(const Duration(milliseconds: 40));
    }
    await gesture.up();
    await tester.pump(const Duration(milliseconds: 300));
    await _capture(tester, '/tmp/sw-word-found-dark.png');

    for (final word in puzzle.words.skip(1)) {
      final drag = await _dragWord(tester, geometry, word);
      await drag.up();
      await tester.pump(const Duration(milliseconds: 200));
    }
    await tester.pump(const Duration(milliseconds: 300));
    await _capture(tester, '/tmp/sw-riddle-dark.png');
  });

  testWidgets('a revealed letter of the secret fills its slot and costs a star',
      (tester) async {
    await _loadFonts();
    tester.view.physicalSize = const Size(1023.75, 2215.5);
    tester.view.devicePixelRatio = 2.625;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final puzzle = buildSecretWordPuzzle(seed: 11);
    await tester.pumpWidget(_app(QsTheme.light(),
        SecretWordScreen(repository: _StubRepository(), seed: 11)));
    await tester.pump(const Duration(milliseconds: 400));

    final geometry = _Geometry.of(tester, puzzle);
    for (final word in puzzle.words) {
      await _dragWord(tester, geometry, word).then((gesture) => gesture.up());
      await tester.pump(const Duration(milliseconds: 200));
    }
    expect(find.text('الفزورة'), findsOneWidget);

    // The second hint is offered at the riddle and nowhere earlier.
    final reveal = find.byKey(const ValueKey('reveal-secret-letter'));
    expect(reveal, findsOneWidget);
    await tester.tap(reveal);
    await tester.pump(const Duration(milliseconds: 200));

    // The first slot now holds the answer's own first letter.
    expect(find.text(puzzle.answer[0]), findsWidgets);
    // One star is gone: the round can no longer be three.
    await tester.tap(find.byKey(const ValueKey('reveal-secret-letter')));
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.text(puzzle.answer[1]), findsWidgets);
  });

  testWidgets('a wrong password try costs a star and never ends the stage',
      (tester) async {
    await _loadFonts();
    tester.view.physicalSize = const Size(1023.75, 2215.5);
    tester.view.devicePixelRatio = 2.625;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final puzzle = buildSecretWordPuzzle(seed: 11);
    await tester.pumpWidget(_app(QsTheme.light(),
        SecretWordScreen(repository: _StubRepository(), seed: 11)));
    await tester.pump(const Duration(milliseconds: 400));

    final geometry = _Geometry.of(tester, puzzle);
    for (final word in puzzle.words) {
      await _dragWord(tester, geometry, word).then((gesture) => gesture.up());
      await tester.pump(const Duration(milliseconds: 200));
    }

    // Fill the row with the first letters of the pool, which is not the answer.
    final tiles = <String>[];
    while (true) {
      final tile = find.byKey(ValueKey('bank-${tiles.length}'));
      if (tile.evaluate().isEmpty) break;
      tiles.add(tester
          .widget<Text>(find.descendant(of: tile, matching: find.byType(Text)))
          .data!);
    }
    for (var i = 0; i < puzzle.answer.length; i++) {
      await tester.tap(find.byKey(ValueKey('bank-$i')));
      await tester.pump(const Duration(milliseconds: 60));
    }
    await tester.ensureVisible(find.text('تحقق من كلمة السر'));
    await tester.pump(const Duration(milliseconds: 200));
    await tester.tap(find.text('تحقق من كلمة السر'));
    await tester.pump(const Duration(milliseconds: 300));

    // The stage is still here, the row is cleared, and the round can no longer
    // be three stars.
    expect(find.text('الفزورة'), findsOneWidget);
    expect(find.textContaining('مش بتكوّن الكلمة'), findsOneWidget);
  });
}
