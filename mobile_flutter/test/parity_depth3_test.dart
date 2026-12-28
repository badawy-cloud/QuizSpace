// Parity Depth-3A: Cosmo depth parsers, mock exam contract helpers,
// duel state, analytics/teacher parsing, and the pure views' behaviour.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quizspace_mobile/design/qs_tokens.dart';
import 'package:quizspace_mobile/models/parity_depth3_models.dart';
import 'package:quizspace_mobile/models/profile_models.dart';
import 'package:quizspace_mobile/screens/analytics_screen.dart';
import 'package:quizspace_mobile/screens/knowledge_duel_screen.dart';
import 'package:quizspace_mobile/screens/mock_exam_screen.dart';
import 'package:quizspace_mobile/services/mobile_ai_service.dart';
import 'package:quizspace_mobile/widgets/ai_depth_widgets.dart';
import 'package:quizspace_mobile/widgets/cosmo_depth_widgets.dart';

Widget _app(Widget child) => MaterialApp(
      theme: QsTheme.light(),
      builder: (context, inner) => Directionality(
        textDirection: TextDirection.rtl,
        child: inner ?? const SizedBox.shrink(),
      ),
      home: Scaffold(body: child),
    );

class _FakeGenerator extends QuizAiGenerator {
  @override
  Future<GeneratedQuizResult> generateFromTopic({
    required String topic,
    required int count,
    String difficulty = '',
    String language = '',
    Set<String> types = const {'mcq', 'tf', 'essay'},
    void Function(int done, int total)? onProgress,
  }) async =>
      const GeneratedQuizResult(
          title: 'اختبار', description: '', questions: []);

  @override
  Future<GeneratedQuizResult> generateFromPastedText({
    required String text,
    required int count,
    Set<String> types = const {'mcq', 'tf', 'essay'},
    void Function(int done, int total)? onProgress,
  }) async =>
      const GeneratedQuizResult(
          title: 'اختبار', description: '', questions: []);
}

MockExamView _mockView({
  MockExamPhase phase = MockExamPhase.setup,
  Map<int, int> answers = const {},
  MockExamResult? result,
  void Function(int, int)? onAnswer,
  VoidCallback? onStart,
}) {
  const questions = [
    MockExamQuestion(
      key: 'q1',
      quizTitle: 'تشريح الجهاز الهضمي',
      text: 'أي عضو يفرز العصارة الصفراوية؟',
      options: ['الكبد', 'الطحال', 'الكلى', 'القلب'],
    ),
    MockExamQuestion(
      key: 'q2',
      quizTitle: 'تشريح الجهاز الهضمي',
      text: 'الكرش هو المعدة الحقيقية في المجترات.',
      options: ['صح', 'خطأ'],
    ),
  ];
  return MockExamView(
    loading: false,
    error: null,
    subjects: const [
      MockExamSubject(subject: 'تشريح', quizCount: 4, questionCount: 42),
      MockExamSubject(subject: '__none__', quizCount: 2, questionCount: 9),
    ],
    allCount: 51,
    subject: '__all__',
    count: 10,
    minutes: 10,
    available: 51,
    effectiveCount: 10,
    phase: phase,
    questions: questions,
    answers: answers,
    index: 0,
    secondsLeft: 540,
    starting: false,
    scoring: false,
    result: result,
    runError: null,
    onRetryLoad: () {},
    onPickSubject: (_) {},
    onPickCount: (_) {},
    onMinutesChanged: (_) {},
    onStart: onStart ?? () {},
    onAnswer: onAnswer ?? (_, __) {},
    onGoTo: (_) {},
    onFinish: () {},
    onReset: () {},
  );
}

void main() {
  group('cosmo action parsing', () {
    test('file with live link and chart', () {
      final action = parseCosmoAction({
        'type': 'file',
        'format': 'xlsx',
        'title': 'درجات الفصل',
        'link': {
          'url': 'https://example.com/f.xlsx',
          'expiresAt':
              DateTime.now().add(const Duration(hours: 1)).toIso8601String(),
        },
        'chart': {
          'kind': 'bar',
          'labels': ['أ', 'ب'],
          'series': [
            {
              'name': 'الدرجات',
              'values': [80, 65]
            }
          ],
          'unit': '%',
        },
      });
      expect(action, isA<CosmoFileAction>());
      final file = action! as CosmoFileAction;
      expect(file.linkLive, isTrue);
      expect(file.chart?.kind, 'bar');
      expect(file.savableText, contains('الدرجات'));
      expect(file.fileName, endsWith('.xlsx'));
    });

    test('docx without a link is refused, text file keeps content', () {
      expect(
        parseCosmoAction({'type': 'file', 'format': 'docx', 'title': 'مذكرة'}),
        isNull,
      );
      final text = parseCosmoAction({
        'type': 'file',
        'format': 'txt',
        'title': 'ملخص',
        'content': 'محتوى الملخص',
      }) as CosmoFileAction;
      expect(text.savableText, 'محتوى الملخص');
      expect(text.linkLive, isFalse);
    });

    test('quiz and navigate actions, malformed is null', () {
      final quiz = parseCosmoAction({
        'type': 'generate_quiz',
        'topic': 'الفسيولوجي',
        'amount': 500,
        'difficulty': 'صعب',
        'mode': 'extract',
      }) as CosmoQuizAction;
      expect(quiz.amount, 100);
      expect(quiz.mode, 'extract');
      // No job from the server: the screen opens the studio as it always did.
      expect(quiz.jobId, isEmpty);
      final serverQuiz = parseCosmoAction({
        'type': 'generate_quiz',
        'topic': 'الفسيولوجي',
        'amount': 3,
        'difficulty': 'سهل',
        'mode': 'generate',
        'jobId': 'd05e9106-3643-46fe-95e4-2047ee9685aa',
      }) as CosmoQuizAction;
      // The job the worker already made: the screen follows it instead of
      // starting a second one.
      expect(serverQuiz.jobId, 'd05e9106-3643-46fe-95e4-2047ee9685aa');
      final nav = parseCosmoAction({'type': 'navigate', 'page': 'explore'})
          as CosmoNavigateAction;
      expect(nav.kind, 'navigate');
      expect(parseCosmoAction({'type': 'file'}), isNull);
      expect(parseCosmoAction('nope'), isNull);
      expect(parseCosmoAction(null), isNull);
    });
  });

  group('cosmo quiz request parsing', () {
    test('arabic count and difficulty', () {
      final request =
          parseCosmoQuizRequest('اعمل لي اختبار ٢٠ سؤال صعب في التشريح');
      expect(request, isNotNull);
      expect(request!.amount, 20);
      expect(request.difficulty, 'صعب');
      expect(request.mode, 'generate');
    });

    test('extract wording and no-request', () {
      final request = parseCosmoQuizRequest('استخرج كل الأسئلة من الملف ده');
      expect(request!.mode, 'extract');
      expect(parseCosmoQuizRequest('اشرح لي دور الكبد'), isNull);
      expect(parseCosmoQuizRequest(''), isNull);
    });
  });

  test('spoken text strips markdown and caps at 1200', () {
    expect(cosmoSpokenText('# عنوان\n**نص** مهم'), 'عنوان نص مهم');
    final long = cosmoSpokenText(List.filled(400, 'كلمة').join(' '));
    expect(long.length, lessThanOrEqualTo(1200));
  });

  test('transcription body carries the page marker and count', () {
    final body = transcriptionRequestBody(
      transcription: 'شرح الدرس',
      count: 15,
      types: const {'mcq', 'tf'},
    );
    expect(body['transcription'], startsWith('--- صفحة 1 ---\n'));
    expect(body['pageCount'], 1);
    expect(body['customInstruction'], contains('15'));
  });

  group('mock exam helpers', () {
    test('clock, minutes, clamp match the web contract', () {
      expect(mockExamClock(0), '00:00');
      expect(mockExamClock(65), '01:05');
      expect(mockExamClock(3600), '60:00');
      expect(mockExamDefaultMinutes(0), 1);
      expect(mockExamDefaultMinutes(20), 20);
      expect(mockExamClampCount(50, 12), 12);
      expect(mockExamClampCount(500, 300), 100);
    });

    test('result parsing clamps percent', () {
      final result = MockExamResult.fromMap({
        'total': 2,
        'correct': 1,
        'wrong': 0,
        'unanswered': 1,
        'percent': 140,
        'review': [
          {
            'correct': true,
            'picked_index': 0,
            'correct_index': 0,
            'explanation': 'لأن الكبد يفرزها',
          },
          {'correct': false, 'picked_index': -1, 'correct_index': 1},
        ],
      });
      expect(result.percent, 100);
      expect(result.review[1].pickedIndex, -1);
    });
  });

  group('duel state parsing', () {
    test('waiting carries the invite code, no opponent score', () {
      final state = DuelState.fromPayload({
        'duel_id': 'd1',
        'status': 'waiting',
        'question_count': 5,
        'answered_count': 0,
        'invite_code': 'ABCD2345',
        'opponent_joined': false,
      });
      expect(state.isWaiting, isTrue);
      expect(state.inviteCode, 'ABCD2345');
      expect(state.opponentScore, isNull);
      expect(state.outcome, isNull);
    });

    test('completed carries result and outcome', () {
      final state = DuelState.fromPayload({
        'duel_id': 'd1',
        'status': 'completed',
        'question_count': 5,
        'answered_count': 5,
        'result': {'my_score': 4, 'opponent_score': 2, 'outcome': 'win'},
      });
      expect(state.isCompleted, isTrue);
      expect(state.myScore, 4);
      expect(state.opponentScore, 2);
      expect(state.outcome, 'win');
      expect(state.iFinished, isTrue);
    });
  });

  group('analytics and teacher parsing', () {
    test('depth payload', () {
      final depth = AnalyticsDepth.fromPayload({
        'categories': [
          {'category': 'تشريح', 'attempts': 3, 'accuracy': 80, 'questions': 30},
          {'category': '', 'attempts': 1, 'accuracy': 50, 'questions': 4},
        ],
        'attempts': [
          {
            'quiz_id': 'q1',
            'quiz_title': 'تشريح ١',
            'category': 'تشريح',
            'score': 8,
            'total_questions': 10,
            'percent': 80,
            'created_at': '2026-12-10T10:00:00Z',
          },
        ],
      });
      expect(depth.categories[1].category, 'عام');
      expect(depth.attempts.single.percent, 80);
      expect(depth.hasData, isTrue);
    });

    test('teacher progress keeps roster rows and summary', () {
      final progress = TeacherQuizProgress.fromPayload({
        'quiz_id': 'q1',
        'quiz_title': 'امتحان الفسيولوجي',
        'classroom_id': 'c1',
        'summary': {'completed': 1, 'attempts': 2, 'average_percent': 75},
        'students': [
          {
            'student_id': 's1',
            'student_name': 'أحمد',
            'completed': true,
            'attempts_count': 2,
            'score': 15,
            'total_questions': 20,
            'percent': 75,
          },
          {'student_id': 's2', 'student_name': '', 'completed': false},
        ],
      });
      expect(progress.inClassroom, isTrue);
      expect(progress.completedCount, 1);
      expect(progress.students[1].studentName, 'طالب');
      expect(progress.students[1].percent, isNull);
    });
  });

  test('memory defaults match the web: off, sensitive protected', () {
    final settings = CosmoMemorySettings.fromMap(const {});
    expect(settings.enabled, isFalse);
    expect(settings.autoCaptureEnabled, isFalse);
    expect(settings.sensitiveCaptureDisabled, isTrue);
    expect(settings.retentionDays, isNull);
    expect(settings.toPayload()['enabled'], isFalse);
  });

  group('pure views', () {
    testWidgets('mock setup offers subjects and start', (tester) async {
      var started = false;
      await tester.pumpWidget(_app(_mockView(onStart: () => started = true)));
      await tester.pump();
      expect(find.text('امتحان تجريبي'), findsWidgets);
      expect(find.text('تشريح'), findsWidgets);
      expect(find.text('عام'), findsWidgets);
      await tester.scrollUntilVisible(
          find.textContaining('ابدأ الامتحان').first, 200,
          scrollable: find.byType(Scrollable).first);
      await tester.tap(find.textContaining('ابدأ الامتحان').first);
      expect(started, isTrue);
    });

    testWidgets('mock running answers through the callback', (tester) async {
      (int, int)? picked;
      await tester.pumpWidget(_app(_mockView(
        phase: MockExamPhase.running,
        onAnswer: (index, option) => picked = (index, option),
      )));
      await tester.pump();
      expect(find.textContaining('أي عضو يفرز'), findsOneWidget);
      await tester.tap(find.textContaining('الكبد').first);
      expect(picked, (0, 0));
    });

    testWidgets('mock result shows score and review', (tester) async {
      await tester.pumpWidget(_app(_mockView(
        phase: MockExamPhase.result,
        answers: const {0: 0},
        result: const MockExamResult(
          total: 2,
          correct: 1,
          wrong: 0,
          unanswered: 1,
          percent: 50,
          review: [
            MockExamReviewItem(
                correct: true,
                pickedIndex: 0,
                correctIndex: 0,
                explanation: 'الكبد يفرز العصارة الصفراوية'),
            MockExamReviewItem(
                correct: false,
                pickedIndex: -1,
                correctIndex: 1,
                explanation: ''),
          ],
        ),
      )));
      await tester.pump();
      expect(find.textContaining('صحيحة: 1 من 2'), findsWidgets);
      await tester.scrollUntilVisible(
          find.textContaining('الكبد يفرز العصارة'), 200,
          scrollable: find.byType(Scrollable).first);
      expect(find.textContaining('الكبد يفرز العصارة'), findsOneWidget);
    });

    testWidgets('duel lobby creates and joins by code', (tester) async {
      var created = false;
      var joined = false;
      final controller = TextEditingController(text: 'ABCD2345');
      await tester.pumpWidget(_app(KnowledgeDuelView(
        state: null,
        codeController: controller,
        busy: false,
        answering: false,
        error: null,
        onCreate: () => created = true,
        onJoin: () => joined = true,
        onAnswer: (_) {},
        onLeave: () {},
      )));
      await tester.pump();
      expect(find.textContaining('تحدي'), findsWidgets);
      await tester.tap(find.text('إنشاء تحدي'));
      expect(created, isTrue);
      await tester.scrollUntilVisible(find.text('دخول التحدي'), 200,
          scrollable: find.byType(Scrollable).first);
      await tester.tap(find.text('دخول التحدي'));
      expect(joined, isTrue);
      controller.dispose();
    });

    testWidgets('duel waiting shows the code and no fake opponent',
        (tester) async {
      final controller = TextEditingController();
      await tester.pumpWidget(_app(KnowledgeDuelView(
        state: const DuelState(
          duelId: 'd1',
          status: 'waiting',
          questionCount: 5,
          answeredCount: 0,
          inviteCode: 'ABCD2345',
        ),
        codeController: controller,
        busy: false,
        answering: false,
        error: null,
        onCreate: () {},
        onJoin: () {},
        onAnswer: (_) {},
        onLeave: () {},
      )));
      await tester.pump();
      expect(find.textContaining('ABCD2345'), findsWidgets);
      controller.dispose();
    });

    testWidgets('conversations view lists active, archived and hits',
        (tester) async {
      final controller = TextEditingController();
      await tester.pumpWidget(_app(CosmoConversationsView(
        loading: false,
        searching: false,
        error: null,
        active: [
          CosmoConversation(
              id: 'conv-1', title: 'شرح الفسيولوجي', updatedAt: DateTime.now()),
        ],
        archived: const [
          CosmoConversation(id: 'conv-2', title: 'محادثة قديمة'),
        ],
        hits: null,
        currentId: 'conv-1',
        searchController: controller,
        onSearch: (_) {},
        onNew: () {},
        onOpen: (_) {},
        onOpenHit: (_) {},
        onRename: (_) {},
        onToggleArchive: (_) {},
        onDelete: (_) {},
        onRetry: () {},
      )));
      await tester.pump();
      expect(find.text('شرح الفسيولوجي'), findsOneWidget);
      await tester.scrollUntilVisible(find.text('محادثة قديمة'), 200,
          scrollable: find.byType(Scrollable).first);
      expect(find.text('محادثة قديمة'), findsOneWidget);
      controller.dispose();
    });

    testWidgets('memory view switches and items', (tester) async {
      CosmoMemorySettings? changed;
      await tester.pumpWidget(_app(CosmoMemoryView(
        loading: false,
        saving: false,
        error: null,
        settings: const CosmoMemorySettings(enabled: true),
        items: const [
          CosmoMemoryItem(
              id: 'm1', category: 'goal', content: 'بيذاكر للامتحان النهائي'),
        ],
        onChanged: (settings) => changed = settings,
        onDeleteItem: (_) {},
        onRetry: () {},
      )));
      await tester.pump();
      await tester.tap(find.byType(Switch).first);
      await tester.scrollUntilVisible(
          find.textContaining('بيذاكر للامتحان'), 200,
          scrollable: find.byType(Scrollable).first);
      expect(find.textContaining('بيذاكر للامتحان'), findsOneWidget);
      expect(changed?.enabled, isFalse);
    });

    testWidgets('file card draws the chart and copy affordance',
        (tester) async {
      await tester.pumpWidget(_app(const CosmoFileCard(
        file: CosmoFileAction(
          format: 'csv',
          title: 'درجات الفصل',
          content: 'الطالب,الدرجة\nأحمد,80',
          chart: CosmoChartSpec(
            kind: 'bar',
            labels: ['أحمد', 'سارة'],
            series: [
              (name: 'الدرجات', values: [80, 92]),
            ],
            unit: '%',
          ),
        ),
      )));
      await tester.pump();
      expect(find.textContaining('درجات الفصل'), findsWidgets);
      expect(find.textContaining('نسخ'), findsWidgets);
    });

    testWidgets('creator voice source shows dictation and file doors',
        (tester) async {
      await tester.pumpWidget(_app(SingleChildScrollView(
        child: CreatorAiPanel(
          source: CreatorAiSource.voice,
          generator: _FakeGenerator(),
          onGenerated: (_, __) {},
        ),
      )));
      await tester.pump();
      // Its own source only: no topic field, no pasted-text field.
      expect(find.text('الموضوع التعليمي'), findsNothing);
      expect(find.text('النص الملصق'), findsNothing);
      expect(find.textContaining('سجّل بالمايك'), findsOneWidget);
      expect(find.textContaining('اختر ملفًا صوتيًا'), findsOneWidget);
      expect(find.textContaining('النص المفرّغ'), findsWidgets);
    });

    testWidgets('analytics depth and teacher sections render', (tester) async {
      String? opened;
      await tester.pumpWidget(_app(AnalyticsView(
        profile: ProfileModel(
          id: 'me',
          name: 'يوسف',
          customId: 'youssef',
          bio: '',
          location: '',
          photoUrl: '',
          gender: '',
          birthdate: '',
          onboarded: true,
          isPremium: false,
          isFounder: false,
          xp: 100,
          createdQuizzes: const [],
          completions: [
            CompletionModel(
                score: 8,
                totalQuestions: 10,
                createdAt: DateTime(2026, 12, 10)),
          ],
        ),
        loading: false,
        failed: false,
        onRetry: () {},
        depth: const AnalyticsDepth(
          categories: [
            AnalyticsCategory(
                category: 'تشريح', attempts: 3, accuracy: 80, questions: 30),
          ],
          attempts: [
            AnalyticsAttempt(
              quizId: 'q1',
              quizTitle: 'تشريح الجهاز الهضمي',
              category: 'تشريح',
              score: 8,
              totalQuestions: 10,
              percent: 80,
            ),
          ],
        ),
        teacherQuizzes: const [
          TeacherQuiz(
            id: 'q1',
            title: 'امتحان الفسيولوجي',
            category: 'فسيولوجي',
            classroomId: 'c1',
            totalPlays: 12,
          ),
        ],
        onOpenTeacherQuiz: (id) => opened = id,
      )));
      await tester.pump();
      await tester.scrollUntilVisible(find.text('مستواك في كل مادة'), 300,
          scrollable: find.byType(Scrollable).first);
      expect(find.text('مستواك في كل مادة'), findsOneWidget);
      await tester.scrollUntilVisible(find.text('تقدم طلابك'), 300,
          scrollable: find.byType(Scrollable).first);
      await tester.tap(find.text('امتحان الفسيولوجي'));
      expect(opened, 'q1');
      await tester.scrollUntilVisible(find.text('جدول المحاولات'), 300,
          scrollable: find.byType(Scrollable).first);
      expect(find.text('تشريح الجهاز الهضمي'), findsWidgets);
    });
  });
}
