// Capture-as-test for «صندوق الغموض»: start, room and opened chest at
// 390 wide, light and dark, with the real bundled faces. Writes PNGs to
// the system temp dir (mystery-box-*.png) for a human/agent to eyeball.
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quizspace_mobile/data/quizspace_repository.dart';
import 'package:quizspace_mobile/design/qs_tokens.dart';
import 'package:quizspace_mobile/models/reward_models.dart';
import 'package:quizspace_mobile/screens/mystery_box_screen.dart';

const _shotKey = Key('shot');

class _Stub extends QuizSpaceRepository {
  _Stub() : super(supabaseUrl: 'https://offline.invalid', supabaseAnonKey: 'x');

  @override
  Future<DailyGiftResult> claimDailyGift() async => const DailyGiftResult(
        claimed: true,
        dayNumber: 3,
        streak: 3,
        points: 20,
        coins: 35,
      );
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
        body: SafeArea(child: MysteryBoxScreen(repository: _Stub())),
      ),
    ),
  ));
  await tester.pump(const Duration(milliseconds: 900));
  await _shoot(tester, 'mystery-box-start-$suffix.png');

  await tester.tap(find.text('ابدأ اللعب'));
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 700));
  // The chest is a real asset; give it real time to decode, then a frame.
  await tester
      .runAsync(() => Future<void>.delayed(const Duration(milliseconds: 400)));
  await tester.pump();
  await _shoot(tester, 'mystery-box-play-$suffix.png');

  await tester.tap(find.text('افتح الصندوق'));
  // Stepped pumps: chest frames are a periodic timer, and the panel,
  // odometer and confetti each need real frames after the claim lands.
  for (var i = 0; i < 9; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
  // Let the open-chest frame decode in real time, then paint it.
  await tester
      .runAsync(() => Future<void>.delayed(const Duration(milliseconds: 400)));
  await tester.pump();
  expect(find.text('صندوق النهاردة'), findsOneWidget);
  await _shoot(tester, 'mystery-box-end-$suffix.png');
  await tester.pump(const Duration(milliseconds: 1800));
}

void main() {
  setUpAll(_loadFonts);

  testWidgets('mystery box light 390', (tester) async {
    await _render(tester, dark: false);
  });
  testWidgets('mystery box dark 390', (tester) async {
    await _render(tester, dark: true);
  });
}
