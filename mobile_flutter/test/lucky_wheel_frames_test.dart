// Capture-as-test for «عجلة الحظ»: start, room and landed prize at 390
// wide, light and dark, with the real bundled faces. Writes PNGs to the
// system temp dir (wheel-*.png) for a human/agent to eyeball — the paper
// wheel, brass rim and stamp cannot be judged from code alone.
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quizspace_mobile/design/qs_tokens.dart';
import 'package:quizspace_mobile/models/reward_models.dart';
import 'package:quizspace_mobile/screens/lucky_wheel_screen.dart';

const _shotKey = Key('shot');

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
    '/tmp/sdk/flutter/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf',
    '../../tools/flutter-3.35.3/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf',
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
    final data = await image.toByteData(format: ui.ImageByteFormat.png);
    final path = '${Directory.systemTemp.path}/$name';
    File(path).writeAsBytesSync(data!.buffer.asUint8List());
    image.dispose();
    debugPrint('capture: $path');
  });
}

Future<void> _render(WidgetTester tester, {required bool dark}) async {
  tester.view.physicalSize = const Size(390 * 2, 844 * 2);
  tester.view.devicePixelRatio = 2;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  final suffix = dark ? 'dark' : 'light';

  await tester.pumpWidget(RepaintBoundary(
    key: _shotKey,
    child: MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: dark ? QsTheme.dark() : QsTheme.light(),
      locale: const Locale('ar'),
      builder: (context, child) =>
          Directionality(textDirection: TextDirection.rtl, child: child!),
      home: Scaffold(
        body: SafeArea(
          child: LuckyWheelScreen(
            spin: () async => const LuckyWheelResult(
              claimed: true,
              alreadyClaimed: false,
              segmentIndex: 2,
              prizeLabel: '+50 عملة',
              coinsAwarded: 50,
              pointsAwarded: 0,
              starsAwarded: 1,
            ),
          ),
        ),
      ),
    ),
  ));
  await tester.pump(const Duration(milliseconds: 900));
  await _shoot(tester, 'wheel-start-$suffix.png');

  await tester.tap(find.text('ابدأ اللعب'));
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 700));
  await _shoot(tester, 'wheel-play-$suffix.png');

  await tester.tap(find.text('لف العجلة'));
  // Stepped pumps: one big pump is one frame, and the panel, odometer
  // and confetti each need real frames after the wheel lands.
  for (var i = 0; i < 58; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
  expect(find.text('جايزة النهاردة'), findsOneWidget);
  await _shoot(tester, 'wheel-end-$suffix.png');
  await tester.pump(const Duration(milliseconds: 1800));
}

void main() {
  setUpAll(_loadFonts);

  testWidgets('wheel light 390', (tester) async {
    await _render(tester, dark: false);
  });
  testWidgets('wheel dark 390', (tester) async {
    await _render(tester, dark: true);
  });
}
