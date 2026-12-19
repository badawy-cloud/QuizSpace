// Polish round captures (2026-12-14): snow globe + creator wizard
// steps, 390/360, light and dark. PNGs land in `$QS_SHOT_DIR`
// (default `/tmp/qs_polish`). Review harness, not pixel assertions.
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quizspace_mobile/data/quizspace_repository.dart';
import 'package:quizspace_mobile/design/qs_frames.dart';
import 'package:quizspace_mobile/design/qs_tokens.dart';
import 'package:quizspace_mobile/models/quiz_models.dart';
import 'package:quizspace_mobile/screens/quiz_creator_screen.dart';
import 'package:quizspace_mobile/widgets/profile_snow_globe.dart';

const _shot = Key('shot');

class _Stub extends QuizSpaceRepository {
  _Stub()
      : super(supabaseUrl: 'https://offline.invalid', supabaseAnonKey: 'offline');

  @override
  Future<QuizDetailModel> loadQuizEditDraft(String quizId) async =>
      QuizDetailModel.fromMap({
        'id': quizId,
        'title': 'عواصم العالم',
        'description': 'أسئلة على عواصم الدول اللي بنسمع عنها كل يوم.',
        'category': 'جغرافيا',
        'questions': [
          {
            'id': 'q1',
            'question': 'عاصمة مصر؟',
            'options': ['القاهرة', 'الجيزة', 'الإسكندرية', 'أسوان'],
            'correctIndex': 0,
          },
        ],
      });
}

void main() {
  final outputDir =
      Directory(Platform.environment['QS_SHOT_DIR'] ?? '/tmp/qs_polish');

  setUpAll(() async {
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
    if (!outputDir.existsSync()) outputDir.createSync(recursive: true);
  });

  Future<void> capture(WidgetTester tester, String name) async {
    await tester.runAsync(() async {
      final boundary =
          tester.renderObject(find.byKey(_shot)) as RenderRepaintBoundary;
      final image = await boundary.toImage(pixelRatio: 2);
      final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
      File('${outputDir.path}/$name.png')
          .writeAsBytesSync(bytes!.buffer.asUint8List());
      image.dispose();
    });
  }

  Future<void> pumpApp(
    WidgetTester tester, {
    required bool dark,
    required double width,
    required Widget home,
  }) async {
    tester.view.physicalSize = Size(width * 2, 844 * 2);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(RepaintBoundary(
      key: _shot,
      child: MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: dark ? QsTheme.dark() : QsTheme.light(),
        builder: (context, child) => Directionality(
          textDirection: TextDirection.rtl,
          child: child ?? const SizedBox.shrink(),
        ),
        home: home,
      ),
    ));
    await tester.pump(const Duration(milliseconds: 600));
  }

  for (final dark in [false, true]) {
    final mode = dark ? 'dark' : 'light';
    testWidgets('snow globe 390 $mode', (tester) async {
      await pumpApp(
        tester,
        dark: dark,
        width: 390,
        home: Builder(
          builder: (context) => Scaffold(
            backgroundColor: context.qs.paper,
            body: Center(
              child: QsSnowGlobeAvatarTap(
                name: 'يوسف بدوي',
                frameAsset: QsFrames.assetFor('frame_royal_emerald'),
                child: const CircleAvatar(radius: 44),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.byType(CircleAvatar));
      await tester.pump(const Duration(milliseconds: 500));
      await tester.pump(const Duration(milliseconds: 900));
      await capture(tester, 'snow-globe-390-$mode');
    });

    testWidgets('creator step1 390 $mode', (tester) async {
      await pumpApp(
        tester,
        dark: dark,
        width: 390,
        home: Scaffold(
          body: SafeArea(
            child:
                QuizCreatorScreen(repository: _Stub(), initialQuizId: 'q'),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 600));
      await capture(tester, 'creator-step1-390-$mode');
    });
  }

  testWidgets('creator step2 360 light', (tester) async {
    await pumpApp(
      tester,
      dark: false,
      width: 360,
      home: Scaffold(
        body: SafeArea(
          child: QuizCreatorScreen(repository: _Stub(), initialQuizId: 'q'),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 600));
    await tester.tap(find.text('التالي'));
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    await capture(tester, 'creator-step2-360-light');
  });
}
