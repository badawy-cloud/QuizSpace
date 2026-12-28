// Separate screen per creation source (Youssef, 2026-12-28: «من ملف و
// من نص و من كذا كل واحد ليه صفحه لواحدها»). The chooser only lists the
// methods; each method opens its own screen carrying only its own
// form — no tabs, no mode switch, no extraction UI on a generation
// screen and no generation UI on the extraction screen. Back preserves
// both the quiz draft and what was typed on a source screen, the file
// name stands first on the file screens, and the AI-name lock rides on
// every source screen.
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quizspace_mobile/data/quizspace_repository.dart';
import 'package:quizspace_mobile/design/qs_tokens.dart';
import 'package:quizspace_mobile/screens/quiz_creation_screens.dart';
import 'package:quizspace_mobile/screens/quiz_creator_screen.dart';
import 'package:quizspace_mobile/screens/quiz_file_process_screen.dart';
import 'package:quizspace_mobile/services/extraction_service.dart';
import 'package:quizspace_mobile/services/mobile_ai_service.dart';
import 'package:quizspace_mobile/widgets/ai_depth_widgets.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FakeGenerator implements QuizAiGenerator {
  String? lastTopic;
  String? lastText;

  GeneratedQuizResult _result() => const GeneratedQuizResult(
        title: 'اختبار العواصم',
        description: 'وصف',
        questions: [
          GeneratedQuestionData(
            text: 'ما عاصمة مصر؟',
            type: 'mcq',
            options: ['القاهرة', 'الجيزة'],
            correctIndex: 0,
          ),
        ],
        requestedCount: 10,
      );

  @override
  Future<GeneratedQuizResult> generateFromTopic({
    required String topic,
    required int count,
    String difficulty = '',
    String language = '',
    Set<String> types = const {'mcq', 'tf', 'essay'},
    void Function(int done, int total)? onProgress,
  }) async {
    lastTopic = topic;
    return _result();
  }

  @override
  Future<GeneratedQuizResult> generateFromPastedText({
    required String text,
    required int count,
    Set<String> types = const {'mcq', 'tf', 'essay'},
    void Function(int done, int total)? onProgress,
  }) async {
    lastText = text;
    return _result();
  }
}

Widget _app(Widget home) => MaterialApp(
      theme: QsTheme.light(),
      locale: const Locale('ar'),
      builder: (context, child) => Directionality(
        textDirection: TextDirection.rtl,
        child: child ?? const SizedBox.shrink(),
      ),
      home: home,
    );

void _tall(WidgetTester tester) {
  tester.view.physicalSize = const Size(780, 3000);
  tester.view.devicePixelRatio = 2;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
}

Future<void> _openCreator(
  WidgetTester tester, {
  _FakeGenerator? generator,
}) async {
  _tall(tester);
  SharedPreferences.setMockInitialValues({});
  await tester.pumpWidget(
    _app(
      Scaffold(
        body: QuizCreatorScreen(
          repository: QuizSpaceRepository(
            supabaseUrl: 'https://offline.invalid',
            supabaseAnonKey: 'offline',
          ),
          aiGenerator: generator ?? _FakeGenerator(),
          titleSuggester: ({required title, required summaries}) async =>
              'اسم مولّد بالذكاء الاصطناعي',
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> _tapMethod(WidgetTester tester, String title) async {
  await tester.scrollUntilVisible(
    find.text(title),
    200,
    scrollable: find.byType(Scrollable).first,
  );
  await tester.tap(find.text(title));
  await tester.pumpAndSettle();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('the method list is exactly the sources the app has', () {
    // No image source exists: the file doors take PDF/Word/text only.
    expect(QuizCreationMethod.values, [
      QuizCreationMethod.fileExtraction,
      QuizCreationMethod.fileGeneration,
      QuizCreationMethod.topic,
      QuizCreationMethod.pastedText,
      QuizCreationMethod.voice,
      QuizCreationMethod.manual,
    ]);
    expect(ExtractionService.allowedExtensions, [
      'pdf',
      'doc',
      'docx',
      'txt',
      'md',
    ]);
  });

  testWidgets('entry is the chooser only: methods listed, no source form', (
    tester,
  ) async {
    await _openCreator(tester);

    expect(find.byType(QuizCreationChooserScreen), findsOneWidget);
    for (final method in QuizCreationMethod.values) {
      expect(find.text(method.title), findsOneWidget, reason: method.name);
    }
    // Nothing of any method's own screen stands here.
    expect(find.byType(QuizCreatorForm), findsNothing);
    expect(find.byType(CreatorAiPanel), findsNothing);
    expect(find.byType(TextField), findsNothing);
    expect(find.byType(TextFormField), findsNothing);
    expect(find.text('التالي'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('manual is its own screen; back to chooser preserves draft', (
    tester,
  ) async {
    await _openCreator(tester);
    await _tapMethod(tester, 'كتابة الأسئلة بنفسي');

    expect(find.byType(QuizManualCreatorScreen), findsOneWidget);
    expect(find.byType(QuizCreationChooserScreen), findsNothing);
    // No other source's form on the manual screen.
    expect(find.byType(CreatorAiPanel), findsNothing);
    expect(find.text('استخراج الأسئلة الموجودة'), findsNothing);
    expect(find.text('توليد أسئلة جديدة من ملف'), findsNothing);
    expect(find.text('الموضوع التعليمي'), findsNothing);
    expect(find.text('النص الملصق'), findsNothing);

    await tester.enterText(find.byType(TextFormField).first, 'اختبار يدوي');
    await tester.pumpAndSettle();
    // Header back arrow: to the chooser, draft intact.
    await tester.tap(find.byIcon(Icons.arrow_forward_rounded).first);
    await tester.pumpAndSettle();
    expect(find.byType(QuizCreationChooserScreen), findsOneWidget);
    expect(find.text('عندك مسودة شغالة'), findsOneWidget);

    await tester.tap(find.text('كمّل المسودة'));
    await tester.pumpAndSettle();
    expect(find.byType(QuizManualCreatorScreen), findsOneWidget);
    expect(find.text('اختبار يدوي'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'topic screen is its own: no paste or voice, back preserves typing, '
    'AI-name lock present, generation lands in the draft',
    (tester) async {
      final generator = _FakeGenerator();
      await _openCreator(tester, generator: generator);
      await _tapMethod(tester, 'توليد أسئلة من موضوع');

      expect(find.byType(QuizTopicGenerationScreen), findsOneWidget);
      expect(find.byType(QuizTextGenerationScreen), findsNothing);
      expect(find.byType(QuizVoiceGenerationScreen), findsNothing);
      expect(find.text('الموضوع التعليمي'), findsOneWidget);
      expect(find.text('النص الملصق'), findsNothing);
      expect(find.text('النص المفرّغ من الصوت'), findsNothing);
      expect(find.text('سجّل بالمايك'), findsNothing);
      expect(find.text('استخراج الأسئلة الموجودة'), findsNothing);
      // The AI-name lock button rides on this screen.
      expect(find.text('ولّد الاسم بالذكاء الاصطناعي'), findsOneWidget);

      await tester.enterText(find.byType(TextField).first, 'عواصم عربية');
      await tester.pumpAndSettle();
      await tester.tap(find.text('رجوع'));
      await tester.pumpAndSettle();
      expect(find.byType(QuizCreationChooserScreen), findsOneWidget);

      // Re-entering finds the topic exactly as it was left.
      await _tapMethod(tester, 'توليد أسئلة من موضوع');
      expect(find.text('عواصم عربية'), findsOneWidget);

      await tester.tap(find.text('ولّد الاسم بالذكاء الاصطناعي'));
      await tester.pumpAndSettle();
      expect(find.text('الاسم مقفول — اضغط للإلغاء'), findsOneWidget);
      expect(find.text('مقفول للذكاء الاصطناعي'), findsOneWidget);

      await tester.scrollUntilVisible(
        find.text('توليد الاختبار الآن'),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.tap(find.text('توليد الاختبار الآن'));
      await tester.pumpAndSettle();

      expect(generator.lastTopic, 'عواصم عربية');
      // Landed in the manual/review screen for review before publish.
      expect(find.byType(QuizManualCreatorScreen), findsOneWidget);
      expect(find.byType(QuizTopicGenerationScreen), findsNothing);
      await tester.scrollUntilVisible(
        find.text('ما عاصمة مصر؟'),
        200,
        scrollable: find
            .byWidgetPredicate(
              (widget) =>
                  widget is Scrollable &&
                  widget.axisDirection == AxisDirection.down,
            )
            .first,
      );
      expect(find.text('ما عاصمة مصر؟'), findsOneWidget);
      expect(
        find.textContaining('اتولّد 1 سؤال جديد من الموضوع'),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('pasted-text screen carries no topic or voice form', (
    tester,
  ) async {
    await _openCreator(tester);
    await _tapMethod(tester, 'توليد أسئلة من نص ملصق');

    expect(find.byType(QuizTextGenerationScreen), findsOneWidget);
    expect(find.text('النص الملصق'), findsOneWidget);
    expect(find.text('الموضوع التعليمي'), findsNothing);
    expect(find.text('مستوى الصعوبة'), findsNothing);
    expect(find.text('سجّل بالمايك'), findsNothing);
    expect(find.text('ولّد الاسم بالذكاء الاصطناعي'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('voice screen carries no topic or pasted-text form', (
    tester,
  ) async {
    await _openCreator(tester);
    await _tapMethod(tester, 'توليد أسئلة من الصوت');

    expect(find.byType(QuizVoiceGenerationScreen), findsOneWidget);
    expect(find.text('سجّل بالمايك'), findsOneWidget);
    expect(find.text('اختر ملفًا صوتيًا'), findsOneWidget);
    expect(find.text('الموضوع التعليمي'), findsNothing);
    expect(find.text('النص الملصق'), findsNothing);
    expect(find.text('ولّد الاسم بالذكاء الاصطناعي'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
      'while a file job runs, other sources wait but manual stays open',
      (tester) async {
    _tall(tester);
    QuizCreationMethod? selected;
    await tester.pumpWidget(_app(Scaffold(
      body: QuizCreationChooserScreen(
        onSelect: (method) => selected = method,
        sourceFileName: 'شرح الأحياء.pdf',
        extracting: true,
        uploadProgress: .5,
      ),
    )));
    await tester.pumpAndSettle();

    expect(find.text('شرح الأحياء.pdf'), findsWidgets);
    await _tapMethod(tester, 'توليد أسئلة من موضوع');
    expect(selected, isNull);
    await _tapMethod(tester, 'كتابة الأسئلة بنفسي');
    expect(selected, QuizCreationMethod.manual);
    expect(tester.takeException(), isNull);
  });

  group('the two file screens are different screens', () {
    Future<void> pumpFileScreen(
      WidgetTester tester, {
      required bool generate,
    }) async {
      _tall(tester);
      Future<ExtractionJob> runJob({
        required String fileName,
        required Uint8List bytes,
        required String mode,
        required int questionCount,
        required void Function(double fraction) onUploadProgress,
        required void Function(ExtractionJob job) onJob,
      }) async =>
          ExtractionJob(
            id: 'job-1',
            status: 'complete',
            progress: 100,
            message: null,
            error: null,
            title: 'الجهاز الهضمي',
            extractionMode: mode,
            questions: const [],
          );
      await tester.pumpWidget(
        _app(
          generate
              ? QuizFileGenerationScreen(
                  initialFileName: 'شرح الأحياء.pdf',
                  onToggleAiTitle: () {},
                  pickFile: () async => null,
                  runJob: runJob,
                )
              : QuizFileExtractionScreen(
                  initialFileName: 'امتحان الأحياء.pdf',
                  onToggleAiTitle: () {},
                  pickFile: () async => null,
                  runJob: runJob,
                ),
        ),
      );
      await tester.pumpAndSettle();
    }

    testWidgets('extraction: file name first, no generation UI', (
      tester,
    ) async {
      await pumpFileScreen(tester, generate: false);

      expect(find.byType(QuizFileExtractionScreen), findsOneWidget);
      expect(find.byType(QuizFileGenerationScreen), findsNothing);
      expect(find.text('امتحان الأحياء.pdf'), findsOneWidget);
      // The file name stands first, over the screen's own title.
      expect(
        tester.getTopLeft(find.text('امتحان الأحياء.pdf')).dy,
        lessThan(tester.getTopLeft(find.text('استخراج الأسئلة الموجودة')).dy),
      );
      expect(find.text('إعدادات الاستخراج'), findsOneWidget);
      expect(find.text('عدد الأسئلة الجديدة'), findsNothing);
      expect(find.text('ابدأ توليد الأسئلة'), findsNothing);
      expect(find.text('ولّد الاسم بالذكاء الاصطناعي'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('generation: file name first, no extraction UI', (
      tester,
    ) async {
      await pumpFileScreen(tester, generate: true);

      expect(find.byType(QuizFileGenerationScreen), findsOneWidget);
      expect(find.byType(QuizFileExtractionScreen), findsNothing);
      expect(find.text('شرح الأحياء.pdf'), findsOneWidget);
      expect(
        tester.getTopLeft(find.text('شرح الأحياء.pdf')).dy,
        lessThan(tester.getTopLeft(find.text('توليد أسئلة جديدة من ملف')).dy),
      );
      expect(find.text('عدد الأسئلة الجديدة'), findsOneWidget);
      expect(find.text('إعدادات الاستخراج'), findsNothing);
      expect(find.text('ابدأ استخراج الأسئلة'), findsNothing);
      expect(find.text('ولّد الاسم بالذكاء الاصطناعي'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });
}
