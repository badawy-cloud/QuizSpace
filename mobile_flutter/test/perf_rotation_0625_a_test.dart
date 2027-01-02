// Perf rotation 0625 (agent A): reduced/off mode must actually stop
// the repeating animations that ignored it, the glass chrome must
// drop its live backdrop blur there, and small slots must decode
// images at display size instead of full size.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quizspace_mobile/design/qs_chest_frames.dart';
import 'package:quizspace_mobile/design/qs_motion.dart';
import 'package:quizspace_mobile/design/qs_splash.dart';
import 'package:quizspace_mobile/design/qs_widgets.dart';
import 'package:quizspace_mobile/widgets/mascot/quiz_companion.dart';
import 'package:quizspace_mobile/widgets/profile_share_card.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';

Widget _host(Widget child) {
  return MaterialApp(
    home: MediaQuery(
      data: const MediaQueryData(
        size: Size(400, 800),
        devicePixelRatio: 2,
      ),
      child: Scaffold(body: Center(child: child)),
    ),
  );
}

void main() {
  setUpAll(() {
    // PhotoCache (behind PresetArt) asks path_provider and
    // package_info_plus; unmocked channels never answer in a
    // widget test and the image stream hangs instead of failing.
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      (call) async => Directory.systemTemp.path,
    );
    PackageInfo.setMockInitialValues(
      appName: 'QuizSpace',
      packageName: 'test',
      version: '0.0.0',
      buildNumber: '0',
      buildSignature: '',
    );
  });

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  tearDown(() {
    QsMotionPref.instance.setMode(QsMotionMode.auto).ignore();
  });

  testWidgets('splash ring holds still in off mode', (tester) async {
    QsMotionPref.instance.setMode(QsMotionMode.off).ignore();
    await tester.pumpWidget(_host(const QsSplashView()));
    // A repeating controller would never let this settle.
    await tester.pumpAndSettle();
    expect(find.byType(QsSplashView), findsOneWidget);
  });

  testWidgets(
      'chest stands open at the last frame in off mode, '
      'with no frame timer', (tester) async {
    QsMotionPref.instance.setMode(QsMotionMode.off).ignore();
    await tester.pumpWidget(
      _host(const QsChestFrames(open: true, size: 120)),
    );
    await tester.pumpAndSettle();
    final image = tester.widget<Image>(find.byType(Image));
    expect(
      (image.image as ResizeImage).imageProvider,
      isA<AssetImage>().having(
        (a) => a.assetName,
        'assetName',
        contains('chest-light-12.png'),
      ),
    );
  });

  testWidgets(
      'shimmer enabled toggle does not restart the ticker '
      'in off mode', (tester) async {
    QsMotionPref.instance.setMode(QsMotionMode.off).ignore();
    Widget shimmer(bool enabled) => _host(
          QsShimmer(
            enabled: enabled,
            child: const SizedBox(width: 80, height: 20),
          ),
        );
    await tester.pumpWidget(shimmer(false));
    await tester.pumpWidget(shimmer(true));
    await tester.pumpAndSettle();
  });

  testWidgets('glass pane drops the backdrop blur in off mode only',
      (tester) async {
    Widget pane() => _host(
          Builder(
            builder: (context) => QsGlass.pane(
              context: context,
              borderRadius: BorderRadius.circular(20),
              child: const SizedBox(width: 120, height: 48),
            ),
          ),
        );
    QsMotionPref.instance.setMode(QsMotionMode.off).ignore();
    await tester.pumpWidget(pane());
    expect(find.byType(BackdropFilter), findsNothing);

    QsMotionPref.instance.setMode(QsMotionMode.full).ignore();
    await tester.pumpWidget(pane());
    expect(find.byType(BackdropFilter), findsOneWidget);
  });

  testWidgets('preset art decodes at tile width, not full size',
      (tester) async {
    await tester.pumpWidget(
      _host(
        const SizedBox(
          width: 80,
          height: 80,
          child: PresetArt(
            // A disallowed host fails the fetch at once instead of
            // touching the network through the pinned client.
            url: 'https://example.com/preset.png',
            isSvg: false,
          ),
        ),
      ),
    );
    final image = tester.widget<Image>(find.byType(Image));
    expect(image.image, isA<ResizeImage>());
    // 80dp tile at dpr 2.
    expect((image.image as ResizeImage).width, 160);
    await tester.pump(const Duration(milliseconds: 50));
  });

  testWidgets('quiz companion still decodes at bust width', (tester) async {
    QsMotionPref.instance.setMode(QsMotionMode.off).ignore();
    await tester.pumpWidget(
      _host(
        const QuizCompanion(
          outcome: QuizCompanionOutcome.correct,
          size: 92,
        ),
      ),
    );
    await tester.pump();
    final image = tester.widget<Image>(find.byType(Image).first);
    expect(image.image, isA<ResizeImage>());
    // bust width 92 * 0.92 * 640/800 at dpr 2, rounded up.
    expect((image.image as ResizeImage).width, 136);
  });
}
