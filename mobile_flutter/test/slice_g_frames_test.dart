// Solve / flashcards / result / creator captures (Phase 3, Slice G):
// 390×844 and 360-wide, light and dark, plus solve at textScale 1.3.
//
// PNGs land in `$QS_SHOT_DIR` (default `/tmp/qs_slice_g`). Captures are a
// review harness, not pixel assertions — layout exceptions still fail.
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quizspace_mobile/design/qs_fonts.dart';
import 'package:quizspace_mobile/design/qs_tokens.dart';
import 'package:quizspace_mobile/models/quiz_models.dart';
import 'package:quizspace_mobile/screens/quiz_creator_screen.dart';
import 'package:quizspace_mobile/screens/quiz_solve_screen.dart';

const _shot = Key('shot');

QuizDetailModel _quiz() => QuizDetailModel.fromMap({
      'id': 'quiz-g',
      'title': 'اختبار العواصم العربية والعالمية',
      'description': '',
      'category': 'جغرافيا',
      'time_limit': 5,
      'creator_name': 'Quiz Space',
      'total_plays': 0,
      'avg_rating': 0,
      'questions': [
        {
          'question': 'إيه عاصمة مصر؟',
          'options': ['القاهرة', 'الإسكندرية', 'أسوان', 'بورسعيد'],
          'correctIndex': 0,
          'correctAnswer': 'القاهرة',
          'explanation': 'القاهرة هي العاصمة وأكبر مدينة في مصر.',
        },
        {
          'question': 'إيه عاصمة فرنسا؟',
          'options': ['لندن', 'باريس', 'روما', 'برلين'],
          'correctIndex': 1,
          'correctAnswer': 'باريس',
        },
        {
          'question': 'إيه أطول نهر في العالم؟',
          'options': ['النيل', 'الأمازون', 'الفرات'],
          'correctIndex': 0,
          'correctAnswer': 'النيل',
        },
        {
          'question': 'كام ضلع في المثلث؟',
          'options': ['3', '4', '5'],
          'correctIndex': 0,
          'correctAnswer': '3',
        },
      ],
    });

QuizSolveView _solve() => QuizSolveView(
      quiz: _quiz(),
      page: 0,
      answers: const ['القاهرة', null, null, null],
      verdicts: const {0: true},
      checking: const {},
      remainingSeconds: 187,
      onSelect: (_) {},
      onNext: () async {},
      onPrevious: () {},
      onExit: () {},
    );

Widget _creator() {
  final title = TextEditingController(text: 'اختبار العواصم العربية');
  final description =
      TextEditingController(text: 'أسئلة سريعة عن عواصم العالم.');
  final category = TextEditingController(text: 'جغرافيا');
  final question = QuizQuestionDraft();
  question.question.text = 'إيه عاصمة مصر؟';
  question.options[0].text = 'القاهرة';
  question.options[1].text = 'الإسكندرية';
  question.options[2].text = 'أسوان';
  return Scaffold(
    body: QuizCreatorForm(
      formKey: GlobalKey<FormState>(),
      titleController: title,
      descriptionController: description,
      categoryController: category,
      questions: [question],
      saving: false,
      error: null,
      extractionNote: 'اتقرأ 12 سؤال من «capitals.pdf». راجعهم قبل النشر.',
      onAttach: () async {},
      onAddQuestion: () {},
      onRemoveQuestion: (_) {},
      onSave: () async {},
    ),
  );
}

void main() {
  final outputDir =
      Directory(Platform.environment['QS_SHOT_DIR'] ?? '/tmp/qs_slice_g');

  setUpAll(() async {
    final families = <String, List<String>>{
      QsFont.family: [QsFont.semiBoldAsset, QsFont.heavyAsset],
      QsFont.displayFamily: [QsFont.displayAsset],
      QsFont.bodyFamily: [
        'assets/fonts/IBMPlexSansArabic-Regular.ttf',
        'assets/fonts/IBMPlexSansArabic-Medium.ttf',
        'assets/fonts/IBMPlexSansArabic-SemiBold.ttf',
        'assets/fonts/IBMPlexSansArabic-Bold.ttf',
      ],
    };
    for (final entry in families.entries) {
      final loader = FontLoader(entry.key);
      for (final path in entry.value) {
        loader.addFont(rootBundle.load(path));
      }
      await loader.load();
    }
    final flutterRoot = Platform.environment['FLUTTER_ROOT'];
    if (flutterRoot != null) {
      final iconFile = File(
          '$flutterRoot/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf');
      if (iconFile.existsSync()) {
        final bytes = iconFile.readAsBytesSync();
        final icons = FontLoader('MaterialIcons')
          ..addFont(
              Future.value(ByteData.view(Uint8List.fromList(bytes).buffer)));
        await icons.load();
      }
    }
    if (!outputDir.existsSync()) outputDir.createSync(recursive: true);
  });

  Future<void> render(
    WidgetTester tester, {
    required Widget home,
    required String name,
    required bool dark,
    required double width,
    double textScale = 1,
    Future<void> Function(WidgetTester)? act,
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
        locale: const Locale('ar'),
        builder: (context, child) => Directionality(
          textDirection: TextDirection.rtl,
          child: MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(textScaler: TextScaler.linear(textScale)),
            child: child ?? const SizedBox.shrink(),
          ),
        ),
        home: home,
      ),
    ));
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(milliseconds: 160));
    }
    if (act != null) await act(tester);
    expect(tester.takeException(), isNull,
        reason: '$name threw while rendering');
    await tester.runAsync(() async {
      final boundary =
          tester.renderObject<RenderRepaintBoundary>(find.byKey(_shot));
      final image = await boundary.toImage(pixelRatio: 1.4);
      final data = await image.toByteData(format: ui.ImageByteFormat.png);
      File('${outputDir.path}/$name')
          .writeAsBytesSync(data!.buffer.asUint8List());
      image.dispose();
      debugPrint('capture: ${outputDir.path}/$name');
    });
  }

  for (final dark in [false, true]) {
    for (final width in [390.0, 360.0]) {
      final suffix = '${dark ? 'dark' : 'light'}-${width.toInt()}.png';
      testWidgets('solve $suffix', (tester) async {
        await render(tester,
            home: _solve(), name: 'solve-$suffix', dark: dark, width: width);
      });
      testWidgets('flashcards $suffix', (tester) async {
        await render(
          tester,
          home: _solve(),
          name: 'flashcards-$suffix',
          dark: dark,
          width: width,
          act: (tester) async {
            await tester.tap(find.text('كروت'));
            await tester.pumpAndSettle();
            await tester.tap(find.text('اقلب الإجابة'));
            await tester.pumpAndSettle();
          },
        );
      });
      testWidgets('result $suffix', (tester) async {
        await render(
          tester,
          home: QuizResultView(
            quiz: _quiz(),
            answers: const ['القاهرة', 'باريس', 'النيل', '4'],
            verdicts: const {0: true, 1: true, 2: true, 3: false},
            result: const {'score': 3, 'total_questions': 4},
            onExit: () {},
          ),
          name: 'result-$suffix',
          dark: dark,
          width: width,
        );
      });
      testWidgets('creator $suffix', (tester) async {
        await render(tester,
            home: _creator(),
            name: 'creator-$suffix',
            dark: dark,
            width: width);
      });
    }
    testWidgets('solve textScale 1.3 ${dark ? 'dark' : 'light'}',
        (tester) async {
      await render(
        tester,
        home: _solve(),
        name: 'solve-${dark ? 'dark' : 'light'}-390-textscale13.png',
        dark: dark,
        width: 390,
        textScale: 1.3,
      );
    });
  }
}
