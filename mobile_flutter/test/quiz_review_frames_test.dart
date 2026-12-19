// The review card's three states and an unknown, at 390, light and dark.
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quizspace_mobile/design/qs_tokens.dart';
import 'package:quizspace_mobile/models/quiz_models.dart';
import 'package:quizspace_mobile/screens/quiz_solve_screen.dart';

const _shot = Key('shot');

QuizDetailModel _quiz() => QuizDetailModel.fromMap({
      'id': 'quiz-1',
      'title': 'الطرح والجمع',
      'questions': [
        {'id': 'q1', 'text': '٥ - ٢ = ؟', 'options': ['٣', '٤', '٧']},
        {'id': 'q2', 'text': '٢ + ٣ = ؟', 'options': ['٥', '٦', '١']},
        {'id': 'q3', 'text': 'اشرح الفرق في سطرين', 'options': ['أ', 'ب']},
        {'id': 'q4', 'text': '١٠ - ٤ = ؟', 'options': ['٦', '٧']},
      ],
    });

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
  tester.view.physicalSize = const Size(390 * 2, 1300 * 2);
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
      home: QuizResultView(
        quiz: _quiz(),
        answers: ['٣', '٦', 'كتبت الفرق', '٦'],
        verdicts: const {0: true, 1: false},
        essayQuestions: const {2},
        result: const {'score': 1, 'total_questions': 4},
        onExit: () {},
      ),
    ),
  ));
  for (var i = 0; i < 6; i++) {
    await tester.pump(const Duration(milliseconds: 200));
  }
  await tester.tap(find.text('مراجعة الإجابات'));
  for (var i = 0; i < 8; i++) {
    await tester.pump(const Duration(milliseconds: 200));
  }
  await tester.drag(find.byType(ListView).first, const Offset(0, -900));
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
  testWidgets('review states light', (tester) async {
    await _render(tester, QsTheme.light(), 'review-states-light.png');
  });
  testWidgets('review states dark', (tester) async {
    await _render(tester, QsTheme.dark(), 'review-states-dark.png');
  });
}
