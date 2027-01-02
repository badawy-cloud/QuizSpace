// The design file's page in both themes, at 390 wide, with every word found so
// the password phase and the leftover cells are on screen. A capture tool, not
// a test: it asserts nothing beyond the page laying out.
//
// It exists because the dark pass cannot be judged by reading it. The file is a
// light design, so the dark column of [SwPalette] is a set of choices, and the
// way to check them is to look at the page: a card that keeps its white fill, a
// muted line that disappears, or a letter that ends up cream on cream only shows
// up in pixels.
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quizspace_mobile/arcade/secret_word_engine.dart';
import 'package:quizspace_mobile/arcade/secret_word_progress.dart';
import 'package:quizspace_mobile/arcade/secret_word_stages.dart';
import 'package:quizspace_mobile/data/quizspace_repository.dart';
import 'package:quizspace_mobile/design/qs_experiments.dart';
import 'package:quizspace_mobile/design/qs_tokens.dart';
import 'package:quizspace_mobile/models/reward_models.dart';
import 'package:quizspace_mobile/screens/secret_word_screen.dart';

const _boardKey = Key('secret-word-board');
const _shotKey = Key('shot');

class _Stub extends QuizSpaceRepository {
  _Stub()
      : super(
            supabaseUrl: 'https://offline.invalid', supabaseAnonKey: 'offline');

  @override
  Future<SecretWordProgress?> loadSecretWordProgress() async =>
      SecretWordProgress.empty;

  @override
  Future<SecretWordClearResult> clearSecretWordStage(
          {required int stage,
          required int score,
          required int hintsUsed,
          required int wrongAttempts, String? expectedUid}) async =>
      SecretWordClearResult(ok: true, progress: SecretWordProgress.empty.record(stage, 3));

  @override
  Future<MiniGamePlay> claimMiniGamePlay(
          {required String game, required int score, GameRunTicket? ticket}) async =>
      const MiniGamePlay(
          ok: true,
          reason: null,
          coinsAwarded: 12,
          xpAwarded: 30,
          coins: 120,
          xp: 900,
          allowance: null);

  @override
  Future<Map<String, dynamic>> awardGameStars(
          {required String game,
          required int level,
          required int stars, GameRunTicket? ticket}) async =>
      {'stars_awarded': stars, 'total_stars': 42};
}

Offset _centre(WidgetTester tester, SecretWordPuzzle puzzle, (int, int) cell) {
  final rect = tester.getRect(find.byKey(_boardKey));
  final size = rect.width / puzzle.columns;
  final drawnColumn = puzzle.columns - 1 - cell.$2;
  return rect.topLeft +
      Offset(drawnColumn * size + size / 2, cell.$1 * size + size / 2);
}

Future<void> _drag(
    WidgetTester tester, SecretWordPuzzle puzzle, PlacedWord word) async {
  final points = [for (final cell in word.cells) _centre(tester, puzzle, cell)];
  final gesture = await tester.startGesture(points.first);
  await tester.pump(const Duration(milliseconds: 40));
  for (var i = 1; i < points.length; i++) {
    await gesture.moveTo(points[i]);
    await tester.pump(const Duration(milliseconds: 40));
  }
  await gesture.up();
  await tester.pump(const Duration(milliseconds: 120));
}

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
  // The icons the cards draw, so the frame is the page and not its squares.
  // FLUTTER_ROOT first: a hard-coded SDK path paints every icon as an empty
  // square, which reads as an app defect in a frame (main, 2026-12-27).
  final flutterRoot = Platform.environment['FLUTTER_ROOT'];
  for (final path in [
    if (flutterRoot != null)
      '$flutterRoot/bin/cache/artifacts/material_fonts/'
          'MaterialIcons-Regular.otf',
    '/tmp/fsdk/flutter/bin/cache/artifacts/material_fonts/'
        'MaterialIcons-Regular.otf',
    '/tmp/sdk/flutter/bin/cache/artifacts/material_fonts/'
        'MaterialIcons-Regular.otf',
  ]) {
    final icons = File(path);
    if (!icons.existsSync()) continue;
    final loader = FontLoader('MaterialIcons')
      ..addFont(Future.value(ByteData.sublistView(icons.readAsBytesSync())));
    await loader.load();
    break;
  }
}

Future<void> _render(WidgetTester tester, ThemeData theme, String path,
    {Size size = const Size(390, 980)}) async {
  tester.view.physicalSize = size * 2;
  tester.view.devicePixelRatio = 2;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);

  final puzzle = puzzleFromStage(secretWordStages.first);
  await tester.pumpWidget(RepaintBoundary(
    key: _shotKey,
    child: MaterialApp(
      // The red corner ribbon in the earlier frames was the framework's own
      // DEBUG banner from this harness's MaterialApp - the app itself turns
      // it off in main.dart. A frame has to show the app, not the harness.
      debugShowCheckedModeBanner: false,
      theme: theme,
      locale: const Locale('ar'),
      builder: (context, child) =>
          Directionality(textDirection: TextDirection.rtl, child: child!),
      home: Scaffold(
          body: SafeArea(child: SecretWordScreen(repository: _Stub()))),
    ),
  ));
  await tester.pump(const Duration(milliseconds: 300));
  await tester.pump(const Duration(milliseconds: 300));
  // The start envelope covers the board until it is opened.
  await tester.tap(find.text('ابدأ اللعب'));
  await tester.pump(const Duration(milliseconds: 300));
  for (final word in puzzle.words) {
    await _drag(tester, puzzle, word);
  }
  await tester.pump(const Duration(milliseconds: 300));
  expect(find.text(puzzle.answer), findsNothing);

  // Real bytes, so the capture runs outside the fake clock.
  await tester.runAsync(() async {
    final boundary =
        tester.renderObject<RenderRepaintBoundary>(find.byKey(_shotKey));
    final image = await boundary.toImage(pixelRatio: 1.6);
    final data = await image.toByteData(format: ui.ImageByteFormat.png);
    File(path).writeAsBytesSync(data!.buffer.asUint8List());
    image.dispose();
    debugPrint('capture: $path');
  });
}

void main() {
  setUpAll(_loadFonts);
  setUp(() => kSecretWordReferenceLayout = true);
  tearDown(() => kSecretWordReferenceLayout = false);

  testWidgets('light', (tester) async {
    await _render(tester, QsTheme.light(),
        '${Directory.systemTemp.path}/secret-word-light-390.png');
  });
  testWidgets('dark', (tester) async {
    await _render(tester, QsTheme.dark(),
        '${Directory.systemTemp.path}/secret-word-dark-390.png');
  });
  // The smallest phone the app supports: the pieces have to stay big enough
  // to hit and six cubes have to stay on one row (main, 2026-12-27).
  testWidgets('light 320', (tester) async {
    await _render(tester, QsTheme.light(),
        '${Directory.systemTemp.path}/secret-word-light-320.png',
        size: const Size(320, 568));
  });
  testWidgets('dark 320', (tester) async {
    await _render(tester, QsTheme.dark(),
        '${Directory.systemTemp.path}/secret-word-dark-320.png',
        size: const Size(320, 568));
  });
}
