// Parity depth-AI: worker contracts (mode instruction, generate/explain
// bodies, prompts, error mapping), generated-question parsing, and the three
// surfaces driven by stand-ins — creator AI panel, Cosmo mode bar, review
// explanation with its session cache.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quizspace_mobile/data/quizspace_repository.dart';
import 'package:quizspace_mobile/design/qs_tokens.dart';
import 'package:quizspace_mobile/models/quiz_models.dart';
import 'package:quizspace_mobile/screens/quiz_solve_screen.dart';
import 'package:quizspace_mobile/services/mobile_ai_service.dart';
import 'package:quizspace_mobile/services/cosmo_attachments.dart';
import 'package:quizspace_mobile/widgets/ai_depth_widgets.dart';

Widget _app(Widget child) => MaterialApp(
      theme: QsTheme.light(),
      builder: (context, inner) =>
          Directionality(textDirection: TextDirection.rtl, child: inner!),
      home: Scaffold(body: SingleChildScrollView(child: child)),
    );

void _big(WidgetTester tester) {
  tester.view.physicalSize = const Size(780, 3200);
  tester.view.devicePixelRatio = 2;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
}

class _FakeGenerator implements QuizAiGenerator {
  _FakeGenerator({this.fail = false});

  final bool fail;
  String? lastTopic;
  String? lastText;
  int? lastCount;
  Set<String>? lastTypes;

  GeneratedQuizResult _result() => const GeneratedQuizResult(
        title: 'اختبار مولّد',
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
    lastCount = count;
    lastTypes = types;
    onProgress?.call(count, count);
    if (fail) {
      throw const MobileSessionException(
          'وصلت للحد اليومي لإنشاء الاختبارات بالذكاء الاصطناعي.');
    }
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
    lastCount = count;
    if (fail) throw const MobileSessionException('تعذر توليد الأسئلة الآن.');
    return _result();
  }
}

void main() {
  group('cosmo modes', () {
    test('detect matches the web rules', () {
      expect(detectCosmoMode('ابحث بعمق عن التمثيل الضوئي'),
          CosmoMode.deepResearch);
      expect(detectCosmoMode('ابحث عن آخر الأخبار'), CosmoMode.search);
      expect(detectCosmoMode('احسب ناتج 12 + 30'), CosmoMode.problemSolving);
      expect(detectCosmoMode('علمني فكرة الجاذبية'), CosmoMode.study);
      expect(detectCosmoMode('لخص لي الدرس ده'), CosmoMode.creation);
      expect(detectCosmoMode('مرحبا'), CosmoMode.instant);
    });

    test('web search wants: toggle, search modes, or the words', () {
      expect(const CosmoChatOptions().wantsWebSearch('اشرح الخلية'), isFalse);
      expect(const CosmoChatOptions(webSearch: true).wantsWebSearch('اشرح'),
          isTrue);
      expect(
          const CosmoChatOptions(mode: CosmoMode.search).wantsWebSearch('اشرح'),
          isTrue);
      expect(const CosmoChatOptions().wantsWebSearch('ابحث عن مصادر'), isTrue);
    });

    test('chat body carries the mode as instruction, instant adds nothing', () {
      final thinking = cosmoRequestBody(
          prompt: 'سؤال', history: const [], mode: CosmoMode.thinking);
      expect(thinking['systemInstruction'], contains('وضع التفكير المعمق'));
      final instant = cosmoRequestBody(
          prompt: 'سؤال', history: const [], mode: CosmoMode.instant);
      expect(instant.containsKey('systemInstruction'), isFalse);
      expect(CosmoMode.fromId('deep_research'), CosmoMode.deepResearch);
      expect(CosmoMode.fromId('nope'), isNull);
    });
  });

  group('worker contracts', () {
    test('generate body is the web shape', () {
      final body = generateRequestBody(
          topic: 'كيمياء', amount: 10, alreadyGeneratedQuestions: ['أ', 'ب']);
      expect(body, {
        'provider': 'inception',
        'topic': 'كيمياء',
        'amount': 10,
        'alreadyGeneratedQuestions': ['أ', 'ب'],
        'automatic': false,
      });
    });

    test('explain body is the web shape', () {
      expect(
        explainRequestBody(
            questionText: 'س؟', options: ['أ', 'ب'], correctAnswer: 'أ'),
        {
          'questionText': 'س؟',
          'options': ['أ', 'ب'],
          'correctAnswer': 'أ'
        },
      );
    });

    test('topic prompt carries difficulty, language and the type tag', () {
      final prompt = topicGenerationPrompt(
        topic: 'الخلية',
        difficulty: 'صعب',
        language: 'English',
        types: {'mcq', 'tf'},
      );
      expect(prompt, contains('الخلية'));
      expect(prompt, contains('مستوى الصعوبة المطلوب: صعب'));
      expect(prompt, contains('English'));
      expect(prompt, contains('[QUESTION_TYPES_ALLOWED:mcq,tf]'));
    });

    test('paste prompt keeps the source language framing', () {
      final arabic = pastedTextGenerationPrompt(
          text:
              'الخلية هي وحدة البناء والوظيفة في الكائنات الحية، وتحتوي على النواة والسيتوبلازم والغشاء الخلوي الذي ينظم دخول المواد وخروجها من الخلية وإليها.');
      expect(arabic, startsWith('النص المصدر للأسئلة:'));
      final english = pastedTextGenerationPrompt(
          text: 'The cell is the basic unit of life and structure.');
      expect(english, startsWith('Source text for the quiz.'));
      expect(english, contains('[QUESTION_TYPES_ALLOWED:mcq,tf,essay]'));
    });

    test('worker refusals map to honest Arabic', () {
      expect(
        workerErrorMessage(
          status: 403,
          body: {'error': 'Cosmo explanations require an active paid plan.'},
          paidMessage: 'لأعضاء الباقات المدفوعة فقط.',
          failureMessage: 'فشل',
        ),
        'لأعضاء الباقات المدفوعة فقط.',
      );
      expect(
        workerErrorMessage(
          status: 429,
          body: {'error': 'وصلت للحد اليومي (40 طلب في اليوم).'},
          paidMessage: 'مدفوع',
          failureMessage: 'فشل',
        ),
        contains('للحد اليومي'),
      );
      expect(
        workerErrorMessage(
          status: 502,
          body: {'error': 'provider exploded'},
          paidMessage: 'مدفوع',
          failureMessage: 'تعذر الآن. حاول مرة أخرى.',
        ),
        'تعذر الآن. حاول مرة أخرى.',
      );
      // The session refusal the app shows a member whose account it cannot
      // confirm: Arabic, and it says what to do rather than repeating the
      // server's English sentence (Youssef, 22 Dec 12:17).
      expect(
        workerErrorMessage(
          status: 401,
          body: {'error': 'Authentication required'},
          paidMessage: 'مدفوع',
          failureMessage: 'فشل',
        ),
        qsSessionUnconfirmedMessage,
      );
      expect(
        workerErrorMessage(
          status: 401,
          body: {
            'error': 'Sign in to create quizzes or chat with Cosmo.',
            'code': 'account_required',
          },
          paidMessage: 'مدفوع',
          failureMessage: 'فشل',
        ),
        qsSessionUnconfirmedMessage,
      );
      expect(qsSessionUnconfirmedMessage, isNot(contains('Sign in')));
      // A nested error object is never shown as a map literal, and a
      // long Arabic sentence is capped before it reaches the screen.
      expect(
        workerErrorMessage(
          status: 500,
          body: {
            'error': {'message': 'خطأ داخلي مفصل'}
          },
          paidMessage: 'مدفوع',
          failureMessage: 'فشل',
        ),
        'فشل',
      );
      expect(
        workerErrorMessage(
          status: 429,
          body: {'error': 'وصلت للحد. ${'تفاصيل ' * 100}'},
          paidMessage: 'مدفوع',
          failureMessage: 'فشل',
        ).length,
        lessThanOrEqualTo(320),
      );
    });

    test('chart values are finite and capped, image key index is sane', () {
      final chart = CosmoChartSpec.fromJson({
        'kind': 'bar',
        'labels': ['أ', 'ب'],
        'series': [
          {
            'name': 'س',
            'values': ['NaN', 'Infinity', 5]
          }
        ],
      });
      expect(chart!.series.single.values, [0.0, 0.0, 5.0]);
      expect(
        parseCosmoAction({'type': 'image', 'jobId': 'x', 'keyIndex': -1}),
        isNull,
      );
      expect(
        parseCosmoAction({
          'type': 'file',
          'format': 'docx',
          'title': 'مذكرة',
          'link': {
            'url': 'https://user:pass@example.com/f.docx',
            'expiresAt': '2999-01-01T00:00:00Z',
          },
        }),
        isNull,
      );
    });

    test('attachment sets are refused before sending when oversized', () {
      CosmoAttachment fake(int size, String data) => CosmoAttachment(
          name: 'a.pdf',
          mimeType: 'application/pdf',
          sizeBytes: size,
          data: data);
      expect(
        () => CosmoAttachments.validateForMessage(
            [fake(6 * 1024 * 1024, 'AAAA'), fake(6 * 1024 * 1024, 'AAAA')]),
        throwsA(isA<CosmoAttachmentException>()),
      );
      // A payload longer than its claimed size is not that file.
      expect(
        () => CosmoAttachments.validateForMessage([fake(3, 'AAAAAAAA')]),
        throwsA(isA<CosmoAttachmentException>()),
      );
      expect(CosmoAttachments.safeName('../../etc/ملف.pdf'), 'ملف.pdf');
    });
  });

  group('generated parsing', () {
    test('keys resolve by index, by answer text, and tf defaults', () {
      final result = GeneratedQuizResult.fromWorkerJson({
        'title': 'عنوان',
        'description': 'وصف',
        'questions': [
          {
            'text': 'س1',
            'type': 'mcq',
            'options': ['أ', 'ب', 'ج'],
            'correctIndex': 2,
          },
          {
            'text': 'س2',
            'type': 'mcq',
            'options': ['أ', 'ب'],
            'correctAnswer': 'ب',
          },
          {'text': 'س3', 'type': 'tf', 'correctAnswer': 'خطأ'},
          {
            'text': 'س4',
            'type': 'essay',
            'correctAnswer': 'إجابة نموذجية',
          },
          {
            'text': 'س5',
            'type': 'mcq',
            'options': ['أ']
          },
          {
            'text': '',
            'type': 'mcq',
            'options': ['أ', 'ب']
          },
          {
            'text': 'س6',
            'type': 'mcq',
            'options': ['أ', 'ب'],
            'correctIndex': 9,
          },
        ],
      });
      expect(result.questions.length, 5);
      expect(result.questions[0].correctIndex, 2);
      expect(result.questions[1].correctIndex, 1);
      expect(result.questions[2].options, ['صح', 'خطأ']);
      expect(result.questions[2].correctIndex, 1);
      expect(result.questions[3].isEssay, isTrue);
      expect(result.questions[4].hasKey, isFalse);
    });
  });

  group('creator ai panel', () {
    testWidgets('topic generation hands the result to the creator',
        (tester) async {
      _big(tester);
      final generator = _FakeGenerator();
      GeneratedQuizResult? landed;
      String? source;
      await tester.pumpWidget(_app(CreatorAiPanel(
        source: CreatorAiSource.topic,
        generator: generator,
        onGenerated: (result, label) {
          landed = result;
          source = label;
        },
      )));
      expect(find.text('توليد أسئلة من موضوع'), findsOneWidget);
      // One source on this panel: no tab into paste or voice.
      expect(find.text('لصق نص'), findsNothing);
      expect(find.text('من الصوت'), findsNothing);
      expect(find.text('النص الملصق'), findsNothing);
      await tester.enterText(find.byType(TextField).first, 'أساسيات الكيمياء');
      await tester.tap(find.text('توليد الاختبار الآن'));
      await tester.pumpAndSettle();
      expect(generator.lastTopic, 'أساسيات الكيمياء');
      expect(generator.lastCount, 10);
      expect(landed?.questions.single.text, 'ما عاصمة مصر؟');
      expect(source, 'الموضوع');
    });

    testWidgets('empty topic and short paste are refused in words',
        (tester) async {
      _big(tester);
      // The topic source on its own panel.
      await tester.pumpWidget(_app(CreatorAiPanel(
        source: CreatorAiSource.topic,
        generator: _FakeGenerator(),
        onGenerated: (_, __) {},
      )));
      await tester.tap(find.text('توليد الاختبار الآن'));
      await tester.pumpAndSettle();
      expect(find.textContaining('اكتب موضوع الاختبار'), findsOneWidget);
      // The pasted-text source is a different panel, not a tab on this one.
      await tester.pumpWidget(_app(CreatorAiPanel(
        source: CreatorAiSource.pastedText,
        generator: _FakeGenerator(),
        onGenerated: (_, __) {},
      )));
      expect(find.text('توليد أسئلة من نص ملصق'), findsOneWidget);
      expect(find.text('الموضوع التعليمي'), findsNothing);
      await tester.enterText(find.byType(TextField).first, 'نص قصير');
      await tester.tap(find.text('توليد الأسئلة من النص'));
      await tester.pumpAndSettle();
      expect(find.textContaining('الصق نصًا أطول'), findsOneWidget);
    });

    testWidgets('a worker refusal is shown, not swallowed', (tester) async {
      _big(tester);
      _big(tester);
      await tester.pumpWidget(_app(CreatorAiPanel(
        source: CreatorAiSource.topic,
        generator: _FakeGenerator(fail: true),
        onGenerated: (_, __) {},
      )));
      await tester.enterText(find.byType(TextField).first, 'الخلية');
      await tester.tap(find.text('توليد الاختبار الآن'));
      await tester.pumpAndSettle();
      expect(find.textContaining('للحد اليومي'), findsOneWidget);
    });
  });

  group('cosmo mode bar', () {
    testWidgets('mode and web-search choices report back', (tester) async {
      _big(tester);
      _big(tester);
      CosmoMode? mode = CosmoMode.instant;
      var search = false;
      await tester.pumpWidget(_app(CosmoModeBar(
        mode: mode,
        webSearch: search,
        onModeChanged: (value) => mode = value,
        onWebSearchChanged: (value) => search = value,
      )));
      // Wide enough that every chip is built; the scroll itself is the
      // platform's, the callbacks are what this test owns.
      tester.view.physicalSize = const Size(6000, 1200);
      await tester.pumpWidget(_app(CosmoModeBar(
        mode: mode,
        webSearch: search,
        onModeChanged: (value) => mode = value,
        onWebSearchChanged: (value) => search = value,
      )));
      await tester.tap(find.text('تعلم تفاعلي'));
      expect(mode, CosmoMode.study);
      await tester.tap(find.text('بحث الويب'));
      expect(search, isTrue);
    });
  });

  group('review explanation', () {
    setUp(clearAiExplanationCache);

    testWidgets('explains once, then serves the session cache', (tester) async {
      _big(tester);
      var calls = 0;
      Future<String> explainer({
        required String questionText,
        required List<String> options,
        required String correctAnswer,
      }) async {
        calls++;
        return 'لأن القاهرة هي العاصمة.';
      }

      Widget card() => AiExplainCard(
            questionText: 'ما عاصمة مصر؟',
            options: const ['القاهرة', 'الجيزة'],
            correctAnswer: 'القاهرة',
            explainer: explainer,
          );
      await tester.pumpWidget(_app(card()));
      await tester.tap(find.text('اشرح لي الإجابة بالذكاء الاصطناعي'));
      await tester.pumpAndSettle();
      expect(find.textContaining('لأن القاهرة'), findsOneWidget);
      expect(calls, 1);
      // A fresh card for the same question (review reopened) reads the cache.
      await tester.pumpWidget(_app(card()));
      await tester.pumpAndSettle();
      expect(find.textContaining('لأن القاهرة'), findsOneWidget);
      expect(calls, 1);
    });

    testWidgets('a refusal shows the membership message with retry',
        (tester) async {
      _big(tester);
      var calls = 0;
      Future<String> explainer({
        required String questionText,
        required List<String> options,
        required String correctAnswer,
      }) async {
        calls++;
        if (calls == 1) {
          throw const MobileSessionException(
              'شرح الأسئلة بالذكاء الاصطناعي متاح لأعضاء الباقات المدفوعة فقط.');
        }
        return 'الشرح وصل.';
      }

      await tester.pumpWidget(_app(AiExplainCard(
        questionText: 'س؟',
        options: const ['أ', 'ب'],
        correctAnswer: 'أ',
        explainer: explainer,
      )));
      await tester.tap(find.text('اشرح لي الإجابة بالذكاء الاصطناعي'));
      await tester.pumpAndSettle();
      expect(find.textContaining('الباقات المدفوعة'), findsOneWidget);
      await tester.tap(find.text('حاول جلب الشرح تاني'));
      await tester.pumpAndSettle();
      expect(find.textContaining('الشرح وصل'), findsOneWidget);
    });

    testWidgets('result review only offers explain with a known key',
        (tester) async {
      _big(tester);
      const quiz = QuizDetailModel(
        id: 'q1',
        title: 'عواصم',
        description: '',
        category: 'جغرافيا',
        timeLimit: 0,
        creatorName: 'يوسف',
        totalPlays: 1,
        averageRating: 5,
        questions: [
          QuizQuestionModel(
            text: 'ما عاصمة مصر؟',
            options: ['القاهرة', 'الجيزة'],
            correctAnswer: '',
          ),
        ],
      );
      Widget result(Map<int, String> keys) => MaterialApp(
            theme: QsTheme.light(),
            builder: (context, inner) =>
                Directionality(textDirection: TextDirection.rtl, child: inner!),
            home: QuizResultView(
              quiz: quiz,
              answers: const ['الجيزة'],
              verdicts: const {0: false},
              result: const {'score': 0, 'total_questions': 1},
              correctAnswers: keys,
              explainer: ({
                required questionText,
                required options,
                required correctAnswer,
              }) async =>
                  'شرح',
              onExit: () {},
            ),
          );
      await tester.pumpWidget(result(const {}));
      await tester.tap(find.text('مراجعة الإجابات'));
      await tester.pumpAndSettle();
      expect(find.text('اشرح لي الإجابة بالذكاء الاصطناعي'), findsNothing);

      await tester.pumpWidget(result(const {0: 'القاهرة'}));
      await tester.pumpAndSettle();
      await tester.drag(find.byType(ListView), const Offset(0, -500));
      await tester.pumpAndSettle();
      expect(find.text('اشرح لي الإجابة بالذكاء الاصطناعي'), findsOneWidget);
    });
  });
}
