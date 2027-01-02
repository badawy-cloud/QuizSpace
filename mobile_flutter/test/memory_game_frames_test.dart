// «الذاكرة الفضائية» captures: start and gameplay in light and dark at
// 390 wide, and the twelve-pair board at 360. A capture tool, not a
// test: it asserts the page lays out and the PNG lands, and a human
// eyeballs the frames (paper/brass in both themes, medallions readable,
// nothing cream-on-cream).
//
// Frames land in the system temp directory under phase2-memory/; the
// coordinator copies the keepers into shots/phase2/.
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quizspace_mobile/arcade/arcade_engine.dart';
import 'package:quizspace_mobile/data/quizspace_repository.dart';
import 'package:quizspace_mobile/design/qs_tokens.dart';
import 'package:quizspace_mobile/models/reward_models.dart';
import 'package:quizspace_mobile/screens/memory_game_screen.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _shotKey = Key('memory-shot');

class _Stub extends QuizSpaceRepository {
  _Stub({this.cleared = 0})
      : super(
            supabaseUrl: 'https://offline.invalid', supabaseAnonKey: 'offline');

  final int cleared;

  @override
  Future<GameProgress?> loadGameProgress(String game) async =>
      GameProgress(clearedLevels: cleared, stars: cleared * 3, totalStars: 42);

  @override
  Future<MiniGamePlay> claimMiniGamePlay(
          {required String game, required int score, GameRunTicket? ticket}) async =>
      const MiniGamePlay(
          ok: true,
          reason: null,
          coinsAwarded: 40,
          xpAwarded: 64,
          coins: 140,
          xp: 964,
          allowance: null);

  @override
  Future<Map<String, dynamic>> awardGameStars(
          {required String game,
          required int level,
          required int stars, GameRunTicket? ticket}) async =>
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
  // The icons the medallions stamp, so the frame is the page and not
  // squares. FLUTTER_ROOT first: the hard-coded SDK path was one machine's,
  // and a frame full of empty squares reads as an app defect (main,
  // 2026-12-27).
  final flutterRoot = Platform.environment['FLUTTER_ROOT'];
  for (final path in [
    if (flutterRoot != null)
      '$flutterRoot/bin/cache/artifacts/material_fonts/'
          'MaterialIcons-Regular.otf',
    '/tmp/fsdk/flutter/bin/cache/artifacts/material_fonts/'
        'MaterialIcons-Regular.otf',
    '/home/hatch/workspace/quiz-space-work/tools/flutter-3.35.3/bin/cache/'
        'artifacts/material_fonts/MaterialIcons-Regular.otf',
    '/tmp/sdk/flutter/bin/cache/artifacts/material_fonts/'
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

Future<void> _shoot(WidgetTester tester, String name) async {
  await tester.runAsync(() async {
    final boundary =
        tester.renderObject<RenderRepaintBoundary>(find.byKey(_shotKey));
    final image = await boundary.toImage(pixelRatio: 2);
    final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
    final dir = Directory('${Directory.systemTemp.path}/phase2-memory')
      ..createSync(recursive: true);
    final file = File('${dir.path}/$name.png');
    await file.writeAsBytes(bytes!.buffer.asUint8List());
    // ignore: avoid_print
    print('memory frame: ${file.path} (${file.lengthSync()} bytes)');
    expect(file.lengthSync(), greaterThan(10000));
  });
}

Future<void> _pumpScreen(
  WidgetTester tester, {
  required bool dark,
  required Size size,
  required _Stub stub,
  int? initialLevel,
}) async {
  tester.view.physicalSize = Size(size.width * 2, size.height * 2);
  tester.view.devicePixelRatio = 2;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(RepaintBoundary(
    key: _shotKey,
    child: MaterialApp(
      // The red corner ribbon was the framework's DEBUG banner from this
      // harness, not an app mark: the app turns it off in main.dart, so a
      // frame has to as well.
      debugShowCheckedModeBanner: false,
      theme: dark ? QsTheme.dark() : QsTheme.light(),
      locale: const Locale('ar'),
      builder: (context, child) =>
          Directionality(textDirection: TextDirection.rtl, child: child!),
      home: Scaffold(
        body: SafeArea(
          child: MemoryGameScreen(
            repository: stub,
            seed: 11,
            initialLevel: initialLevel,
          ),
        ),
      ),
    ),
  ));
  // Scramble decode and the staggered rises land inside this.
  await tester.pump(const Duration(milliseconds: 900));
}

/// Deals the board and plays a little of it: one pair matched (combo and
/// feedback showing), one more medallion face up.
Future<void> _playALittle(WidgetTester tester, int pairCount) async {
  await tester.tap(find.text('ابدأ اللعب'));
  await tester.pump(const Duration(milliseconds: 750));
  final deck = buildMemoryDeck(seed: 11, pairCount: pairCount);
  final first = deck.indexWhere((c) => c.pairId == deck[0].pairId);
  final mate = deck.lastIndexWhere((c) => c.pairId == deck[0].pairId);
  final other = deck.indexWhere((c) => c.pairId != deck[0].pairId);
  for (final index in [first, mate, other]) {
    await tester.tap(find.byKey(Key('memory-card-$index')));
    await tester.pump(const Duration(milliseconds: 450));
  }
  // The last card is still turning when a capture happens otherwise, and a
  // card caught mid-rotate reads as a card of a different size (main,
  // 2026-12-27).
  await tester.pump(const Duration(milliseconds: 900));
}

void main() {
  setUpAll(_loadFonts);
  setUp(() => SharedPreferences.setMockInitialValues({}));

  for (final dark in [false, true]) {
    final theme = dark ? 'dark' : 'light';

    testWidgets('start frame $theme 390', (tester) async {
      await _pumpScreen(
        tester,
        dark: dark,
        size: const Size(390, 844),
        stub: _Stub(cleared: 3),
      );
      expect(find.text('ابدأ اللعب'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await _shoot(tester, 'memory-start-$theme-390');
    });

    testWidgets('gameplay frame $theme 390', (tester) async {
      await _pumpScreen(
        tester,
        dark: dark,
        size: const Size(390, 844),
        stub: _Stub(),
        initialLevel: 3,
      );
      await _playALittle(tester, 8);
      expect(tester.takeException(), isNull);
      await _shoot(tester, 'memory-gameplay-$theme-390');
    });

    testWidgets('twelve-pair board frame $theme 320', (tester) async {
      await _pumpScreen(
        tester,
        dark: dark,
        size: const Size(320, 568),
        stub: _Stub(),
        initialLevel: 9,
      );
      await _playALittle(tester, 12);
      expect(find.byKey(const Key('memory-card-23')), findsOneWidget);
      expect(tester.takeException(), isNull);
      await _shoot(tester, 'memory-board12-$theme-320');
    });

    testWidgets('twelve-pair board frame $theme 360', (tester) async {
      await _pumpScreen(
        tester,
        dark: dark,
        size: const Size(360, 800),
        stub: _Stub(),
        initialLevel: 9,
      );
      await _playALittle(tester, 12);
      expect(find.byKey(const Key('memory-card-23')), findsOneWidget);
      expect(tester.takeException(), isNull);
      await _shoot(tester, 'memory-board12-$theme-360');
    });
  }
}
