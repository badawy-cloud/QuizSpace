// Captures of the hunt for fresh eyes: start and gameplay, light and
// dark, at 390 wide, plus gameplay at 360 where tile rows get tight.
// A capture tool, not a golden: it asserts the screen laid out, writes
// PNGs to shots/phase2/ beside the repo, and a human judges the pixels —
// a tile that keeps its light fill in dark mode, a letter cream on cream,
// or a row wrapping mid-word only shows up there.

import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quizspace_mobile/data/quizspace_repository.dart';
import 'package:quizspace_mobile/design/qs_tokens.dart';
import 'package:quizspace_mobile/models/reward_models.dart';
import 'package:quizspace_mobile/screens/word_hunter_screen.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _shotKey = Key('shot');

class _Stub extends QuizSpaceRepository {
  _Stub()
      : super(
            supabaseUrl: 'https://offline.invalid', supabaseAnonKey: 'offline');

  @override
  Future<GameProgress?> loadGameProgress(String game) async =>
      const GameProgress(clearedLevels: 4, stars: 9, totalStars: 30);

  @override
  Future<MiniGamePlay> claimMiniGamePlay({
    required String game,
    required int score,
    GameRunTicket? ticket,
  }) async =>
      const MiniGamePlay(
        ok: true,
        reason: null,
        coinsAwarded: 25,
        xpAwarded: 40,
        coins: 125,
        xp: 940,
        allowance: null,
      );

  @override
  Future<Map<String, dynamic>> awardGameStars({
    required String game,
    required int level,
    required int stars,
    GameRunTicket? ticket,
  }) async =>
      {'stars_awarded': stars, 'total_stars': 42};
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
  // The icons the room draws, so the frame is the page and not its squares.
  // FLUTTER_ROOT first: the SDK in use here is not the one the old
  // hard-coded paths assumed, and a missing icon font paints every icon as
  // an empty square in a frame that then looks like an app defect.
  final flutterRoot = Platform.environment['FLUTTER_ROOT'];
  for (final path in [
    if (flutterRoot != null)
      '$flutterRoot/bin/cache/artifacts/material_fonts/'
          'MaterialIcons-Regular.otf',
    '../../tools/flutter-3.35.3/bin/cache/artifacts/material_fonts/'
        'MaterialIcons-Regular.otf',
    '/tmp/sdk/flutter/bin/cache/artifacts/material_fonts/'
        'MaterialIcons-Regular.otf',
    '/tmp/fsdk/flutter/bin/cache/artifacts/material_fonts/'
        'MaterialIcons-Regular.otf',
  ]) {
    final icons = File(path);
    if (icons.existsSync()) {
      final loader = FontLoader('MaterialIcons')
        ..addFont(Future.value(ByteData.sublistView(icons.readAsBytesSync())));
      await loader.load();
      break;
    }
  }
}

Future<void> _capture(
  WidgetTester tester, {
  required bool dark,
  required double width,
  required bool gameplay,
  bool over = false,
  required String name,
}) async {
  tester.view.physicalSize = Size(width * 2, 844 * 2);
  tester.view.devicePixelRatio = 2;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);

  await tester.pumpWidget(
    RepaintBoundary(
      key: _shotKey,
      child: MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: dark ? QsTheme.dark() : QsTheme.light(),
        locale: const Locale('ar'),
        builder: (context, child) =>
            Directionality(textDirection: TextDirection.rtl, child: child!),
        home: Scaffold(
          body: SafeArea(child: WordHunterScreen(repository: _Stub(), seed: 7)),
        ),
      ),
    ),
  );
  // Stepwise pumps: one long pump gives tickers a single frame at t=0.
  for (var i = 0; i < 4; i++) {
    await tester.pump(const Duration(milliseconds: 250));
  }

  if (over) {
    await tester.tap(find.text('ابدأ اللعب'));
    await tester.pump(const Duration(milliseconds: 200));
    // Three empty bars end the run; the panel, stamp and payout show.
    await tester.pump(const Duration(seconds: 95));
    for (var i = 0; i < 4; i++) {
      await tester.pump(const Duration(milliseconds: 250));
    }
  } else if (gameplay) {
    await tester.tap(find.text('ابدأ اللعب'));
    await tester.pump(const Duration(milliseconds: 200));
    await tester.pump(const Duration(milliseconds: 400));
    // Two tiles placed, so slots, used tiles and the tools all show.
    final tiles = find.byWidgetPredicate(
      (widget) =>
          widget.key is ValueKey<String> &&
          (widget.key! as ValueKey<String>).value.startsWith('wh-tile-'),
    );
    expect(tiles, findsWidgets);
    await tester.tap(tiles.first);
    await tester.pump(const Duration(milliseconds: 150));
    await tester.tap(tiles.at(1));
    await tester.pump(const Duration(milliseconds: 400));
  }

  expect(tester.takeException(), isNull);
  await tester.runAsync(() async {
    final boundary =
        tester.renderObject<RenderRepaintBoundary>(find.byKey(_shotKey));
    final image = await boundary.toImage(pixelRatio: 2);
    final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
    final dir = Directory('../../shots/phase2');
    await dir.create(recursive: true);
    await File('${dir.path}/$name').writeAsBytes(bytes!.buffer.asUint8List());
  });
  await tester.pumpWidget(const SizedBox());
}

void main() {
  setUpAll(_loadFonts);
  setUp(() => SharedPreferences.setMockInitialValues(
        {'qs_word_hunter_best': 850},
      ));

  testWidgets('start light 390', (tester) async {
    await _capture(tester,
        dark: false,
        width: 390,
        gameplay: false,
        name: 'word-hunter-start-light-390.png');
  });

  testWidgets('start dark 390', (tester) async {
    await _capture(tester,
        dark: true,
        width: 390,
        gameplay: false,
        name: 'word-hunter-start-dark-390.png');
  });

  testWidgets('gameplay light 390', (tester) async {
    await _capture(tester,
        dark: false,
        width: 390,
        gameplay: true,
        name: 'word-hunter-play-light-390.png');
  });

  testWidgets('gameplay dark 390', (tester) async {
    await _capture(tester,
        dark: true,
        width: 390,
        gameplay: true,
        name: 'word-hunter-play-dark-390.png');
  });

  testWidgets('gameplay light 360', (tester) async {
    await _capture(tester,
        dark: false,
        width: 360,
        gameplay: true,
        name: 'word-hunter-play-light-360.png');
  });

  testWidgets('over light 390', (tester) async {
    await _capture(tester,
        dark: false,
        width: 390,
        gameplay: false,
        over: true,
        name: 'word-hunter-over-light-390.png');
  });

  testWidgets('gameplay dark 360', (tester) async {
    await _capture(tester,
        dark: true,
        width: 360,
        gameplay: true,
        name: 'word-hunter-play-dark-360.png');
  });
}
