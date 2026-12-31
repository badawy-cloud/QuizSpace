// Frames of the update gate's three states, rendered from the real widget tree
// at a phone's size and pixel ratio with the app's own fonts. A capture tool,
// not a test: it asserts nothing.
//
// The service is a stub, so what is captured is the gate's own decision, not a
// network answer: the splash while the check is unanswered, the optional banner
// with its way to skip, and the mandatory card that blocks the app.

import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quizspace_mobile/design/qs_tokens.dart';
import 'package:quizspace_mobile/design/theme_pref.dart';
import 'package:quizspace_mobile/services/app_update_service.dart';
import 'package:quizspace_mobile/services/background_download_service.dart';
import 'package:quizspace_mobile/services/native_release_policy.dart';
import 'package:quizspace_mobile/widgets/update_gate.dart';

class _StubService extends AppUpdateService {
  _StubService(this.info, {this.pending});

  final AppUpdateInfo? info;
  final Future<AppUpdateInfo?>? pending;

  @override
  Future<UpdateCheckResult> checkForUpdateDetailed() async {
    final resolved = pending == null ? info : await pending!;
    return resolved == null
        ? const UpdateCheckResult.upToDate()
        : UpdateCheckResult.update(resolved);
  }

  @override
  Future<CachedUpdateDownload?> cachedDownload(AppUpdateInfo update) async => null;
}

AppUpdateInfo _update({required bool mandatory}) => AppUpdateInfo(
      version: '3.2.3',
      tagName: 'flutter-v3.2.3',
      apkUrl: 'https://github.com/badawy-cloud/QuizSpace/releases/download/flutter-v3.2.3/quizspace-flutter.apk',
      checksumUrl: 'https://github.com/badawy-cloud/QuizSpace/releases/download/flutter-v3.2.3/quizspace-flutter.apk.sha256',
      releaseUrl: 'https://github.com/badawy-cloud/QuizSpace/releases/tag/flutter-v3.2.3',
      notes: 'ألعاب أكتر، ولوحة أسرع.',
      buildNumber: 1051,
      mandatory: mandatory,
      channel: ReleaseChannel.flutter,
      versionCode: 3001051,
    );

Future<void> _loadFonts() async {
  const families = <String, List<String>>{
    'QsAppFont': ['assets/fonts/QsApp-SemiBold.ttf', 'assets/fonts/QsApp-Heavy.ttf'],
    'QsGameDisplay': ['assets/fonts/BalooBhaijaan2.ttf'],
    'Cairo': [
      'assets/fonts/Cairo-400.ttf',
      'assets/fonts/Cairo-600.ttf',
      'assets/fonts/Cairo-700.ttf',
      'assets/fonts/Cairo-800.ttf',
      'assets/fonts/Cairo-900.ttf',
    ],
  };
  const iconFont = '/tmp/sdk/flutter/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf';
  if (File(iconFont).existsSync()) {
    final icons = FontLoader('MaterialIcons');
    icons.addFont(Future.value(ByteData.view(Uint8List.fromList(File(iconFont).readAsBytesSync()).buffer)));
    await icons.load();
  }
  for (final entry in families.entries) {
    final loader = FontLoader(entry.key);
    for (final path in entry.value) {
      loader.addFont(Future.value(ByteData.view(Uint8List.fromList(File(path).readAsBytesSync()).buffer)));
    }
    await loader.load();
  }
}

/// The card draws the app's own logo from an asset; without decoding it first
/// the frame shows the empty box where the mark belongs.
Future<void> _loadLogo(WidgetTester tester) async {
  await tester.runAsync(() async {
    await precacheImage(
      const AssetImage('assets/quizspace-logo.webp'),
      tester.element(find.byType(UpdateGate)),
    );
  });
  await tester.pumpAndSettle();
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

Widget _app(Widget home) {
  final theme = QsTheme.light();
  return RepaintBoundary(
    child: ThemeScope(
      notifier: ThemePref.memory(ThemeMode.light),
      child: MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: theme,
        locale: const Locale('ar'),
        builder: (context, child) => Directionality(textDirection: TextDirection.rtl, child: child!),
        home: Builder(
          builder: (context) => MediaQuery(
            data: MediaQuery.of(context).copyWith(padding: const EdgeInsets.only(top: 24, bottom: 24)),
            child: ColoredBox(
              color: theme.scaffoldBackgroundColor,
              child: Material(color: Colors.transparent, child: home),
            ),
          ),
        ),
      ),
    ),
  );
}

/// A stand-in for the app behind the gate: what the gate decides is what the
/// frame is about.
Widget _appBehind() => const Scaffold(
      body: Center(child: Text('APP-CONTENT')),
    );

void main() {
  setUpAll(_loadFonts);

  testWidgets('capture the gate while the check is still unanswered', (tester) async {
    tester.view.physicalSize = const Size(1023.75, 2215.5);
    tester.view.devicePixelRatio = 2.625;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final answer = Completer<AppUpdateInfo?>();
    await tester.pumpWidget(_app(UpdateGate(service: _StubService(null, pending: answer.future), child: _appBehind())));
    await tester.pump(const Duration(milliseconds: 400));
    await _capture(tester, '/tmp/ug-checking.png');
    answer.complete(null);
    await tester.pumpAndSettle();
  });

  testWidgets('capture the optional banner with its way to skip', (tester) async {
    tester.view.physicalSize = const Size(1023.75, 2215.5);
    tester.view.devicePixelRatio = 2.625;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(_app(UpdateGate(service: _StubService(_update(mandatory: false)), child: _appBehind())));
    await tester.pumpAndSettle();
    await _capture(tester, '/tmp/ug-optional.png');
  });

  testWidgets('capture the mandatory card', (tester) async {
    tester.view.physicalSize = const Size(1023.75, 2215.5);
    tester.view.devicePixelRatio = 2.625;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(_app(UpdateGate(service: _StubService(_update(mandatory: true)), child: _appBehind())));
    await tester.pumpAndSettle();
    await _loadLogo(tester);
    await _capture(tester, '/tmp/ug-mandatory.png');
  });
}
