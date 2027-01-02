// «تحدي التسلسل» frames at 390 wide, light and dark: the start screen
// with its level grid, the watch phase mid-flash, and the repeat phase
// with one dot filled. A capture tool, not an assertion suite — the dark
// sheet cannot be judged by reading token values.
//
// PNGs land in $QS_SHOTS_DIR when set, else the system temp directory,
// as sequence-{start,watch,repeat}-{light,dark}.png.

import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quizspace_mobile/arcade/sequence_challenge_engine.dart';
import 'package:quizspace_mobile/data/quizspace_repository.dart';
import 'package:quizspace_mobile/design/qs_tokens.dart';
import 'package:quizspace_mobile/models/reward_models.dart';
import 'package:quizspace_mobile/screens/sequence_challenge_screen.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _shotKey = Key('shot');
const _seed = 7;

class _Stub extends QuizSpaceRepository {
  _Stub() : super(supabaseUrl: 'https://offline.invalid', supabaseAnonKey: 'x');

  @override
  Future<GameProgress?> loadGameProgress(String game) async =>
      const GameProgress(clearedLevels: 4, stars: 9, totalStars: 40);

  @override
  Future<MiniGamePlay> claimMiniGamePlay({
    required String game,
    required int score,
    GameRunTicket? ticket,
  }) async =>
      const MiniGamePlay(
        ok: true,
        reason: null,
        coinsAwarded: 41,
        xpAwarded: 66,
        coins: 200,
        xp: 900,
        allowance: null,
      );

  @override
  Future<Map<String, dynamic>> awardGameStars({
    required String game,
    required int level,
    required int stars,
    GameRunTicket? ticket,
  }) async =>
      {'stars_awarded': stars, 'total_stars': 43};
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
  for (final path in [
    if (Platform.environment['FLUTTER_ROOT'] != null)
      '${Platform.environment['FLUTTER_ROOT']}/bin/cache/artifacts/'
          'material_fonts/MaterialIcons-Regular.otf',
    '/tmp/fsdk/flutter/bin/cache/artifacts/material_fonts/'
        'MaterialIcons-Regular.otf',
    '../../tools/flutter-3.35.3/bin/cache/artifacts/material_fonts/'
        'MaterialIcons-Regular.otf',
    '/tmp/sdk/flutter/bin/cache/artifacts/material_fonts/'
        'MaterialIcons-Regular.otf',
  ]) {
    final icons = File(path);
    if (icons.existsSync()) {
      final loader = FontLoader('MaterialIcons')
        ..addFont(
          Future.value(ByteData.sublistView(icons.readAsBytesSync())),
        );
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
    final dir = Directory(
      Platform.environment['QS_SHOTS_DIR'] ??
          '${Directory.systemTemp.path}/sequence_shots',
    );
    await dir.create(recursive: true);
    await File('${dir.path}/$name.png')
        .writeAsBytes(bytes!.buffer.asUint8List());
  });
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  for (final dark in [false, true]) {
    final themeName = dark ? 'dark' : 'light';
    testWidgets('sequence frames, $themeName', (tester) async {
      await _loadFonts();
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        RepaintBoundary(
          key: _shotKey,
          child: MaterialApp(
            debugShowCheckedModeBanner: false,
            theme: dark ? QsTheme.dark() : QsTheme.light(),
            home: Directionality(
              textDirection: TextDirection.rtl,
              child: Scaffold(
                body: SequenceChallengeScreen(
                  repository: _Stub(),
                  seed: _seed,
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 120));
      await tester.pump(const Duration(milliseconds: 950));
      await _shoot(tester, 'sequence-start-$themeName');

      // Level 5 is preselected (four cleared): four pads, five steps.
      await tester.tap(find.text('ابدأ المستوى 5'));
      // Anticipation beat + into the second flash, frozen mid-light.
      final spec = sequenceLevelSpec(5);
      await tester.pump(
        Duration(milliseconds: 450 + spec.flashMs + spec.gapMs + 160),
      );
      expect(find.text('ركز'), findsOneWidget);
      await _shoot(tester, 'sequence-watch-$themeName');

      await tester.pump(
        Duration(milliseconds: spec.watchMs),
      );
      expect(find.text('دورك'), findsOneWidget);
      final sequence = generateLevelSequences(spec, _seed)[0];
      for (final pad in sequence.take(2)) {
        await tester.tap(
          find.bySemanticsLabel('زر ${sequencePads[pad].label}'),
        );
        await tester.pump(const Duration(milliseconds: 120));
      }
      // Let the banner switch, dots and odometer settle for the frame.
      await tester.pump(const Duration(milliseconds: 450));
      await _shoot(tester, 'sequence-repeat-$themeName');

      expect(tester.takeException(), isNull);
      // Drain the feedback timer so the test ends clean.
      await tester.pump(const Duration(milliseconds: 300));
    });
  }

  // The short phone the height pass is about: 667 is an iPhone SE 3 and the
  // smallest screen the app is expected on in numbers. The room must show
  // its start button and as much of the ladder as it can without the player
  // hunting for it.
  testWidgets('sequence start on a 667-tall phone', (tester) async {
    await _loadFonts();
    tester.view.physicalSize = const Size(390, 667);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      RepaintBoundary(
        key: _shotKey,
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: QsTheme.light(),
          home: Directionality(
            textDirection: TextDirection.rtl,
            child: Scaffold(
              body: SequenceChallengeScreen(repository: _Stub(), seed: _seed),
            ),
          ),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 120));
    await tester.pump(const Duration(milliseconds: 950));
    // The mascot rides the start screen; without its art warmed the capture
    // shows an empty ring (harness, not the app).
    await tester.runAsync(() async {
      final ctx = tester.element(find.byType(MaterialApp));
      for (final asset in [
        'assets/mascot/idle.webp',
        'assets/mascot/welcome.webp'
      ]) {
        try {
          await precacheImage(AssetImage(asset), ctx);
        } catch (_) {}
      }
    });
    await tester.pump();
    await _shoot(tester, 'sequence-start-390x667-light');
    expect(tester.takeException(), isNull);
  });
}
