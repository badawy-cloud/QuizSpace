// Parity depth-AI captures: creator AI panel, Cosmo mode bar, review
// explanation at phone width, light and dark. Review artifacts written to
// ../../shots/phase3/parity-ai/ (outside the repo), not committed goldens.
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quizspace_mobile/design/qs_tokens.dart';
import 'package:quizspace_mobile/models/quiz_models.dart';
import 'package:quizspace_mobile/screens/cosmo_screen.dart';
import 'package:quizspace_mobile/screens/quiz_creator_screen.dart';
import 'package:quizspace_mobile/screens/quiz_solve_screen.dart';
import 'package:quizspace_mobile/services/mobile_ai_service.dart';
import 'package:quizspace_mobile/widgets/ai_depth_widgets.dart';

const _shot = Key('shot');
const _outDir = '../../shots/phase3/parity-ai';

class _FakeGenerator implements QuizAiGenerator {
  @override
  Future<GeneratedQuizResult> generateFromTopic({
    required String topic,
    required int count,
    String difficulty = '',
    String language = '',
    Set<String> types = const {'mcq', 'tf', 'essay'},
    void Function(int done, int total)? onProgress,
  }) async =>
      const GeneratedQuizResult(title: '', description: '', questions: []);

  @override
  Future<GeneratedQuizResult> generateFromPastedText({
    required String text,
    required int count,
    Set<String> types = const {'mcq', 'tf', 'essay'},
    void Function(int done, int total)? onProgress,
  }) async =>
      const GeneratedQuizResult(title: '', description: '', questions: []);
}

Widget _creatorPanel() => SingleChildScrollView(
      padding: const EdgeInsets.all(16),
      child: CreatorAiPanel(
        generator: _FakeGenerator(),
        onGenerated: (_, __) {},
      ),
    );

Widget _creatorForm() {
  final question = QuizQuestionDraft();
  question.question.text = 'ما وظيفة الميتوكوندريا في الخلية؟';
  question.options[0].text = 'إنتاج الطاقة';
  question.options[1].text = 'تخزين الماء';
  return QuizCreatorForm(
    formKey: GlobalKey<FormState>(),
    titleController: TextEditingController(text: 'الخلية ووظائفها'),
    descriptionController: TextEditingController(),
    categoryController: TextEditingController(text: 'أحياء'),
    questions: [question],
    saving: false,
    error: null,
    aiNote:
        'اتولد 10 سؤال من الموضوع، و1 سؤال محتاج مراجعة الإجابة الصح. راجعهم قبل النشر.',
    aiGenerator: _FakeGenerator(),
    onAiGenerated: (_, __) {},
    onAddQuestion: () {},
    onRemoveQuestion: (_) {},
    onSave: () async {},
  );
}

Widget _cosmo() => CosmoView(
      messages: const [
        CosmoMessage(fromUser: true, text: 'علمني فكرة الجاذبية بمثال بسيط'),
        CosmoMessage(
          fromUser: false,
          text:
              'تخيّل كرة تقيلة على مرتبة: بتعمل حفرة، والكرات الصغيرة بتتدحرج ناحيتها. دي صورة تقريبية للجاذبية.',
        ),
      ],
      sending: false,
      inputController: TextEditingController(),
      onSend: () async {},
      mode: CosmoMode.study,
      webSearch: true,
      onModeChanged: (_) {},
      onWebSearchChanged: (_) {},
    );

Widget _result() => QuizResultView(
      quiz: const QuizDetailModel(
        id: 'q1',
        title: 'عواصم العالم',
        description: '',
        category: 'جغرافيا',
        timeLimit: 0,
        creatorName: 'يوسف بدوي',
        totalPlays: 12,
        averageRating: 4.8,
        questions: [
          QuizQuestionModel(
            text: 'ما عاصمة مصر؟',
            options: ['القاهرة', 'الجيزة', 'الإسكندرية', 'الأقصر'],
            correctAnswer: '',
          ),
        ],
      ),
      answers: const ['الجيزة'],
      verdicts: const {0: false},
      result: const {'score': 0, 'total_questions': 1},
      correctAnswers: const {0: 'القاهرة'},
      explainer: ({
        required questionText,
        required options,
        required correctAnswer,
      }) async =>
          'القاهرة هي العاصمة السياسية والإدارية لمصر ومقر الحكومة، أما الجيزة فهي محافظة مجاورة تشتهر بالأهرامات.',
      onExit: () {},
    );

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
      '${Platform.environment['HOME']}/workspace/quiz-space-work/tools/'
      'flutter-3.35.3/bin/cache/artifacts/material_fonts/'
      'MaterialIcons-Regular.otf';
  if (File(icons).existsSync()) {
    final loader = FontLoader('MaterialIcons')
      ..addFont(
          Future.value(ByteData.sublistView(File(icons).readAsBytesSync())));
    await loader.load();
  }
}

Future<void> _shoot(WidgetTester tester, String name) async {
  await tester.runAsync(() async {
    final boundary =
        tester.renderObject<RenderRepaintBoundary>(find.byKey(_shot));
    final image = await boundary.toImage(pixelRatio: 1.5);
    final data = await image.toByteData(format: ui.ImageByteFormat.png);
    Directory(_outDir).createSync(recursive: true);
    File('$_outDir/$name').writeAsBytesSync(data!.buffer.asUint8List());
    image.dispose();
    debugPrint('capture: $_outDir/$name');
  });
}

Future<void> _render(
  WidgetTester tester,
  Widget screen,
  String name, {
  required ThemeData theme,
  double width = 390,
  Future<void> Function(WidgetTester tester)? drive,
}) async {
  tester.view.physicalSize = Size(width * 2, 844 * 2);
  tester.view.devicePixelRatio = 2;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(RepaintBoundary(
    key: _shot,
    child: MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: theme,
      locale: const Locale('ar'),
      builder: (context, child) => Directionality(
        textDirection: TextDirection.rtl,
        child: child!,
      ),
      home: Scaffold(body: SafeArea(child: screen)),
    ),
  ));
  for (var i = 0; i < 4; i++) {
    await tester.pump(const Duration(milliseconds: 300));
  }
  if (drive != null) await drive(tester);
  await _shoot(tester, name);
}

void main() {
  setUpAll(_loadFonts);
  setUp(clearAiExplanationCache);

  for (final (label, theme) in [
    ('light', QsTheme.light()),
    ('dark', QsTheme.dark()),
  ]) {
    testWidgets('creator ai panel $label 390', (tester) async {
      await _render(tester, _creatorPanel(), 'creator-ai-panel-$label-390.png',
          theme: theme);
    });
    testWidgets('creator form with ai $label 390', (tester) async {
      await _render(tester, _creatorForm(), 'creator-form-ai-$label-390.png',
          theme: theme);
    });
    testWidgets('cosmo modes $label 390', (tester) async {
      await _render(tester, _cosmo(), 'cosmo-modes-$label-390.png',
          theme: theme);
    });
    testWidgets('review explain $label 390', (tester) async {
      await _render(tester, _result(), 'review-explain-$label-390.png',
          theme: theme, drive: (tester) async {
        await tester.tap(find.text('مراجعة الإجابات'));
        await tester.pumpAndSettle();
        await tester.drag(find.byType(ListView), const Offset(0, -420));
        await tester.pumpAndSettle();
        await tester.tap(find.text('اشرح لي الإجابة بالذكاء الاصطناعي'));
        await tester.pumpAndSettle();
      });
    });
    testWidgets('creator ai panel $label 360', (tester) async {
      await _render(tester, _creatorPanel(), 'creator-ai-panel-$label-360.png',
          theme: theme, width: 360);
    });
  }
}
