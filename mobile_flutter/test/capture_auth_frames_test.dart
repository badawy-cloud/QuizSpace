// Frames of the app's own auth screen, rendered from the real widget tree at a
// phone's size and pixel ratio, with the app's own fonts loaded and the status
// bar inset a phone would give it.
//
// This is a capture tool, not a test: it asserts nothing. It writes four PNGs,
// sign-in and sign-up in both themes, so the screen can be shown without
// waiting for an emulator run.

import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quizspace_mobile/data/quizspace_repository.dart';
import 'package:quizspace_mobile/design/qs_tokens.dart';
import 'package:quizspace_mobile/screens/auth_screen.dart';

Future<void> _loadFonts() async {
  const families = <String, List<String>>{
    'QsAppFont': ['assets/fonts/QsApp-SemiBold.ttf', 'assets/fonts/QsApp-Heavy.ttf'],
    'QsGameDisplay': ['assets/fonts/BalooBhaijaan2.ttf'],
    'QsGameBody': [
      'assets/fonts/IBMPlexSansArabic-Regular.ttf',
      'assets/fonts/IBMPlexSansArabic-Medium.ttf',
      'assets/fonts/IBMPlexSansArabic-SemiBold.ttf',
      'assets/fonts/IBMPlexSansArabic-Bold.ttf',
    ],
    'Cairo': [
      'assets/fonts/Cairo-400.ttf',
      'assets/fonts/Cairo-600.ttf',
      'assets/fonts/Cairo-700.ttf',
      'assets/fonts/Cairo-800.ttf',
      'assets/fonts/Cairo-900.ttf',
    ],
  };
  // The Material icons the screen draws: without this font every icon renders
  // as an empty box.
  const iconFont = '/tmp/sdk/flutter/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf';
  if (File(iconFont).existsSync()) {
    final icons = FontLoader('MaterialIcons');
    icons.addFont(Future.value(ByteData.view(Uint8List.fromList(File(iconFont).readAsBytesSync()).buffer)));
    await icons.load();
  }

  for (final entry in families.entries) {
    final loader = FontLoader(entry.key);
    for (final path in entry.value) {
      final bytes = File(path).readAsBytesSync();
      loader.addFont(Future.value(ByteData.view(Uint8List.fromList(bytes).buffer)));
    }
    await loader.load();
  }
}

Future<void> _capture(WidgetTester tester, String path) async {
  final boundary = tester.renderObject<RenderRepaintBoundary>(find.byType(RepaintBoundary).first);
  await tester.runAsync(() async {
    final image = await boundary.toImage(pixelRatio: 2.625);
    final data = await image.toByteData(format: ui.ImageByteFormat.png);
    File(path).writeAsBytesSync(data!.buffer.asUint8List());
  });
  debugPrint('capture: $path');
}

/// The page as a phone hands it over: the app's theme, right to left, and the
/// status bar inset the page draws under.
Widget _app(ThemeData theme, Key key, QuizSpaceRepository repository) {
  return RepaintBoundary(
    child: MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: theme,
      locale: const Locale('ar'),
      builder: (context, child) => Directionality(textDirection: TextDirection.rtl, child: child!),
      home: Builder(
        builder: (context) => MediaQuery(
          data: MediaQuery.of(context).copyWith(padding: const EdgeInsets.only(top: 24, bottom: 24)),
          child: AuthScreen(key: key, repository: repository),
        ),
      ),
    ),
  );
}

void main() {
  testWidgets('capture the auth screen, both tabs, both themes', (tester) async {
    await _loadFonts();

    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 2.625;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final repository = QuizSpaceRepository(
      supabaseUrl: 'https://offline.invalid',
      supabaseAnonKey: 'offline',
    );

    for (final (theme, name) in [(QsTheme.light(), 'light'), (QsTheme.dark(), 'dark')]) {
      await tester.pumpWidget(_app(theme, ValueKey('auth-$name'), repository));
      await tester.pump(const Duration(milliseconds: 600));
      // Swapping the theme inside one test process leaves the first frame of
      // the new theme resolving some control colours from the previous one:
      // the password eye came out near-black in dark. One more frame settles
      // it, and a frame that shows a state the app never has is not evidence.
      await tester.pump(const Duration(milliseconds: 400));
      await _capture(tester, '/tmp/n1-signin-$name.png');

      await tester.tap(find.text('حساب جديد'));
      // The tab is an AnimatedContainer: the first pump starts its animation,
      // the second lands it. Without the second the frame shows the pill still
      // on the tab it is leaving.
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 600));
      await _capture(tester, '/tmp/n2-signup-$name.png');
    }
  });
}
