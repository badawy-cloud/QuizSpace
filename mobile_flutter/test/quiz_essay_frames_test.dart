// A written question on the phone: the field while playing, and the review
// showing what the student wrote, waiting for a person.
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
      'id': 'quiz-essay',
      'title': 'الطرح والجمع',
      'questions': [
        {'id': 'q1', 'text': '٢ + ٣ = ؟', 'options': ['٥', '٦']},
        {'id': 'q2', 'text': 'اشرح الفرق بين الطرح والجمع في سطرين', 'type': 'essay', 'options': []},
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

Future<void> _shoot(WidgetTester tester, String name) async {
  await tester.runAsync(() async {
    final boundary = tester.renderObject<RenderRepaintBoundary>(find.byKey(_shot));
    final image = await boundary.toImage(pixelRatio: 1.6);
    final data = await image.toByteData(format: ui.ImageByteFormat.png);
    File('${Directory.systemTemp.path}/$name').writeAsBytesSync(data!.buffer.asUint8List());
    image.dispose();
    debugPrint('capture: ${Directory.systemTemp.path}/$name');
  });
}

Future<void> _pump(WidgetTester tester, Widget child) async {
  tester.view.physicalSize = const Size(390 * 2, 1000 * 2);
  tester.view.devicePixelRatio = 2;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(RepaintBoundary(
    key: _shot,
    child: MaterialApp(
      theme: QsTheme.light(),
      locale: const Locale('ar'),
      builder: (context, c) => Directionality(
        textDirection: TextDirection.rtl,
        child: c ?? const SizedBox.shrink(),
      ),
      home: child,
    ),
  ));
  for (var i = 0; i < 6; i++) {
    await tester.pump(const Duration(milliseconds: 200));
  }
}

void main() {
  setUpAll(_loadFonts);

  testWidgets('essay field while playing', (tester) async {
    await _pump(
      tester,
      QuizSolveView(
        quiz: _quiz(),
        page: 1,
        answers: const ['٥', 'الطرح بيشيل والجمع بيضيف.'],
        verdicts: const {},
        checking: const <int>{},
        remainingSeconds: 0,
        onSelect: (_) {},
        onEssayChanged: (_, __) {},
        onNext: () async {},
        onPrevious: () {},
        onExit: () {},
      ),
    );
    await _shoot(tester, 'essay-play-light.png');
  });

  testWidgets('essay in the review, waiting for a person', (tester) async {
    await _pump(
      tester,
      QuizResultView(
        quiz: _quiz(),
        answers: const ['٥', 'الطرح بيشيل والجمع بيضيف، والفرق هو الناتج.'],
        verdicts: const {0: true},
        essayQuestions: const {1},
        result: const {'score': 1, 'total_questions': 2},
        onExit: () {},
      ),
    );
    await tester.tap(find.text('مراجعة الإجابات'));
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 200));
    }
    await tester.drag(find.byType(ListView).first, const Offset(0, -700));
    for (var i = 0; i < 4; i++) {
      await tester.pump(const Duration(milliseconds: 200));
    }
    await _shoot(tester, 'essay-review-light.png');
  });
}
