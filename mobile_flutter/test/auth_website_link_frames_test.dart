// The website-link offer on the auth page, 390, light and dark.
import 'dart:io';
import 'dart:ui' as ui;

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quizspace_mobile/data/quizspace_repository.dart';
import 'package:quizspace_mobile/design/qs_tokens.dart';
import 'package:quizspace_mobile/screens/auth_screen.dart';

const _shot = Key('shot');

class _Stub extends QuizSpaceRepository {
  _Stub() : super(supabaseUrl: 'https://offline.invalid', supabaseAnonKey: 'offline');

  @override
  Future<void> signIn({required String email, required String password}) async {
    throw FirebaseAuthException(code: 'invalid-credential');
  }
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
  final icons =
      '/tmp/sdk/flutter/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf';
  if (File(icons).existsSync()) {
    final loader = FontLoader('MaterialIcons')
      ..addFont(Future.value(ByteData.sublistView(File(icons).readAsBytesSync())));
    await loader.load();
  }
}

Future<void> _render(WidgetTester tester, ThemeData theme, String name) async {
  tester.view.physicalSize = const Size(390 * 2, 900 * 2);
  tester.view.devicePixelRatio = 2;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);

  await tester.pumpWidget(RepaintBoundary(
    key: _shot,
    child: MaterialApp(
      theme: theme,
      locale: const Locale('ar'),
      builder: (context, child) => Directionality(
        textDirection: TextDirection.rtl,
        child: child ?? const SizedBox.shrink(),
      ),
      home: Scaffold(body: AuthScreen(repository: _Stub())),
    ),
  ));
  for (var i = 0; i < 4; i++) {
    await tester.pump(const Duration(milliseconds: 200));
  }
  await tester.enterText(find.byType(TextFormField).at(0), 'member@example.com');
  await tester.pump(const Duration(milliseconds: 200));
  await tester.enterText(find.byType(TextFormField).at(1), 'secret123');
  await tester.pump(const Duration(milliseconds: 200));
  await tester.tap(find.text('تسجيل الدخول').last);
  for (var i = 0; i < 6; i++) {
    await tester.pump(const Duration(milliseconds: 200));
  }

  await tester.runAsync(() async {
    final boundary = tester.renderObject<RenderRepaintBoundary>(find.byKey(_shot));
    final image = await boundary.toImage(pixelRatio: 1.6);
    final data = await image.toByteData(format: ui.ImageByteFormat.png);
    File('${Directory.systemTemp.path}/$name').writeAsBytesSync(data!.buffer.asUint8List());
    image.dispose();
    debugPrint('capture: ${Directory.systemTemp.path}/$name');
  });
}

void main() {
  setUpAll(_loadFonts);
  testWidgets('website link light', (tester) async {
    await _render(tester, QsTheme.light(), 'auth-website-link-light.png');
  });
  testWidgets('website link dark', (tester) async {
    await _render(tester, QsTheme.dark(), 'auth-website-link-dark.png');
  });
}
