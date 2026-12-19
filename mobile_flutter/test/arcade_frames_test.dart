// Arcade lobby captures: light and dark at 390, plus 360, top of the
// sheet and scrolled to the once-only stations. A capture tool, not a
// golden: PNGs land in the system temp directory for a human (or the
// implementing agent) to eyeball — brass on paper, the RTL card row and
// the store mark cannot be judged by reading code.

import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quizspace_mobile/design/qs_tokens.dart';
import 'package:quizspace_mobile/screens/arcade_screen.dart';

const _shotKey = Key('arcade-lobby-shot');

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

Future<void> _pumpLobby(
  WidgetTester tester, {
  required bool dark,
  required double width,
}) async {
  tester.view.physicalSize = Size(width * 2, 844 * 2);
  tester.view.devicePixelRatio = 2;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  void noop(BuildContext context) {}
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
          body: ArcadeView(
            key: ValueKey('$dark-$width'),
            stars: 12,
            coins: 340,
            hunterBest: 120,
            secretCleared: 4,
            missingCleared: 2,
            memoryCleared: 1,
            sequenceCleared: 3,
            onOpenWordHunter: noop,
            onOpenSecretWord: noop,
            onOpenMissingLetters: noop,
            onOpenMemory: noop,
            onOpenSequence: noop,
            onOpenWheel: noop,
            onOpenMysteryBox: noop,
            onOpenLeaderboard: noop,
            onOpenStore: noop,
          ),
        ),
      ),
    ),
  );
  // Two pumps: entrance tickers start on the first frame.
  await tester.pump(const Duration(milliseconds: 400));
  await tester.pump(const Duration(milliseconds: 700));
}

Future<void> _shoot(WidgetTester tester, String name) async {
  await tester.runAsync(() async {
    final boundary =
        tester.renderObject<RenderRepaintBoundary>(find.byKey(_shotKey));
    final image = await boundary.toImage(pixelRatio: 2);
    final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
    final file = File('${Directory.systemTemp.path}/lobby-$name.png');
    await file.writeAsBytes(bytes!.buffer.asUint8List());
    // ignore: avoid_print
    print('SHOT ${file.path}');
  });
}

void main() {
  testWidgets('captures the lobby in both themes at 390 and 360',
      (tester) async {
    await _loadFonts();
    for (final dark in [false, true]) {
      final suffix = dark ? 'dark' : 'light';
      await _pumpLobby(tester, dark: dark, width: 390);
      await _shoot(tester, '$suffix-390');
      // Scroll to the once-only stations and the meta cards.
      await tester.scrollUntilVisible(find.text('المتجر'), 400);
      await tester.pump(const Duration(milliseconds: 500));
      await _shoot(tester, 'stations-$suffix-390');
      await _pumpLobby(tester, dark: dark, width: 360);
      await _shoot(tester, '$suffix-360');
    }
    expect(tester.takeException(), isNull);
  });
}
