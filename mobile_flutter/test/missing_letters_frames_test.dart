// «الكلمة الناقصة» captures: start and gameplay, light and dark, at phone
// width, plus the three-blank band at 360 wide. A capture tool, not a
// golden: it writes PNGs to the system temp directory for a human (or the
// implementing agent) to eyeball, because brass-on-paper and the RTL tile
// row cannot be judged by reading code.

import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quizspace_mobile/arcade/missing_letters_engine.dart';
import 'package:quizspace_mobile/data/quizspace_repository.dart';
import 'package:quizspace_mobile/design/qs_tokens.dart';
import 'package:quizspace_mobile/models/reward_models.dart';
import 'package:quizspace_mobile/screens/missing_letters_screen.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _shotKey = Key('missing-letters-shot');

class _Stub extends QuizSpaceRepository {
  _Stub() : super(supabaseUrl: 'https://offline.invalid', supabaseAnonKey: 'x');

  @override
  Future<GameProgress?> loadGameProgress(String game) async => GameProgress(
        game: game,
        clearedLevels: 5,
        stars: 12,
        totalStars: 40,
      );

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

Future<void> _pumpScreen(
  WidgetTester tester, {
  required bool dark,
  required double width,
  int? initialLevel,
}) async {
  tester.view.physicalSize = Size(width * 2, 844 * 2);
  tester.view.devicePixelRatio = 2;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(
    RepaintBoundary(
      key: _shotKey,
      child: MaterialApp(
        theme: dark ? QsTheme.dark() : QsTheme.light(),
        locale: const Locale('ar'),
        builder: (context, child) =>
            Directionality(textDirection: TextDirection.rtl, child: child!),
        home: Scaffold(
          body: MissingLettersScreen(
            // A fresh state per capture; re-pumping the same type would
            // otherwise keep the previous shot's phase.
            key: ValueKey('$dark-$width-$initialLevel'),
            repository: _Stub(),
            initialLevel: initialLevel,
          ),
        ),
      ),
    ),
  );
  // Two pumps: the entrance tickers start on the first frame, and a single
  // long pump leaves the staggered extra at opacity zero.
  await tester.pump(const Duration(milliseconds: 400));
  await tester.pump(const Duration(milliseconds: 700));
}

Future<void> _shoot(WidgetTester tester, String name) async {
  await tester.runAsync(() async {
    final boundary =
        tester.renderObject<RenderRepaintBoundary>(find.byKey(_shotKey));
    final image = await boundary.toImage(pixelRatio: 2);
    final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
    final file = File('${Directory.systemTemp.path}/missing-letters-$name.png');
    await file.writeAsBytes(bytes!.buffer.asUint8List());
    // ignore: avoid_print
    print('SHOT ${file.path}');
  });
}

Future<void> _playFirstBlank(
  WidgetTester tester,
  int levelNumber,
) async {
  await tester.tap(find.text('ابدأ اللعب'));
  await tester.pump(const Duration(milliseconds: 500));
  final level = missingLettersLevel(levelNumber);
  final bank = missingLettersBankFor(level, 0);
  final answer = level.words.first.answers.first;
  await tester.tap(find.byKey(Key('ml-bank-${bank.indexOf(answer)}')));
  await tester.pump(const Duration(milliseconds: 400));
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  testWidgets('captures start and gameplay in both themes', (tester) async {
    await _loadFonts();
    for (final dark in [false, true]) {
      final suffix = dark ? 'dark' : 'light';
      await _pumpScreen(tester, dark: dark, width: 390);
      await _shoot(tester, 'start-$suffix');
      await _pumpScreen(tester, dark: dark, width: 390, initialLevel: 11);
      await _playFirstBlank(tester, 11);
      await _shoot(tester, 'gameplay-$suffix');
      await _pumpScreen(tester, dark: dark, width: 360, initialLevel: 26);
      await _playFirstBlank(tester, 26);
      await _shoot(tester, 'gameplay-360-$suffix');
    }
    expect(tester.takeException(), isNull);
  });
}
