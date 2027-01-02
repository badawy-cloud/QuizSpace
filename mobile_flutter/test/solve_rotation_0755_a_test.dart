// Solve rotation 07:55 audit fixes: malformed result numbers (NaN /
// Infinity / huge), daily papers never per-question checked or primed,
// one effective quiz id for every door, server review rows mapped onto
// local pages/options, sane server positions, pending-essay objective
// denominator, and stale page/card indexes clamped instead of crashing.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quizspace_mobile/data/quizspace_repository.dart';
import 'package:quizspace_mobile/design/qs_tokens.dart';
import 'package:quizspace_mobile/models/quiz_models.dart';
import 'package:quizspace_mobile/screens/quiz_solve_screen.dart';

class _StubRepository extends QuizSpaceRepository {
  _StubRepository({this.reviewItems = const []})
      : super(supabaseUrl: 'https://offline.invalid', supabaseAnonKey: 'x');

  final String payloadId = '';
  final List<Map<String, dynamic>> reviewItems;
  int checks = 0;
  int primes = 0;
  String? submittedQuizId;
  List<String?>? submittedAnswers;

  @override
  Future<QuizDetailModel> loadQuizDetails(String quizId) async =>
      QuizDetailModel.fromMap({
        'id': payloadId,
        'title': 'اختبار تجريبي',
        'description': '',
        'category': 'عام',
        'time_limit': 0,
        'creator_name': 'Quiz Space',
        'questions': [
          // Malformed (no text): filtered locally, keeps server slot 0.
          {
            'question': '',
            'options': ['أ', 'ب'],
          },
          {
            'question': 'كام خمسة؟',
            // Blank first option: compacted locally, key is server
            // option 1 but local option 0.
            'options': ['', 'خمسة', 'ستة'],
            'correctIndex': 1,
            'correctAnswer': 'خمسة',
          },
        ],
      });

  @override
  Future<QuizAnswerCheck?> checkAnswer({
    required String quizId,
    required int questionIndex,
    required int selectedIndex,
  }) async {
    checks += 1;
    // No verdict: the review read alone must settle this question.
    return null;
  }

  @override
  Future<Map<String, dynamic>> submitQuizAttempt({
    required String quizId,
    required List<String?> answers,
    int? rating,
    String feedback = '',
    String? clientAttemptKey,
    Map<int, String> essayAnswers = const {},
  }) async {
    submittedQuizId = quizId;
    submittedAnswers = answers;
    return {'score': 1, 'total_questions': 1};
  }

  @override
  Future<QuizReviewModel> loadQuizReview(String quizId,
          {String? attemptId}) async =>
      QuizReviewModel.fromMap({
        'quiz_id': quizId,
        'questions': reviewItems,
      });

  @override
  Future<Map<String, String>> loadMyQuestionRatings({String? quizId}) async =>
      const {};

  @override
  Future<int?> primeAnswers(String quizId) async {
    primes += 1;
    return null;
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

void _phone(WidgetTester tester) {
  tester.view.physicalSize = const Size(390 * 2, 844 * 2);
  tester.view.devicePixelRatio = 2;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
}

QuizDetailModel _quiz({int questions = 2, bool essay = false}) =>
    QuizDetailModel.fromMap({
      'id': 'quiz-0755',
      'title': 'اختبار',
      'description': '',
      'category': 'عام',
      'time_limit': 5,
      'creator_name': 'Quiz Space',
      'questions': [
        for (var i = 0; i < questions; i++)
          {
            'question': 'سؤال ${i + 1}؟',
            'options': ['صح $i', 'غلط $i'],
            'correctIndex': 0,
            'correctAnswer': 'صح $i',
          },
        if (essay)
          {
            'question': 'اكتب رأيك',
            'type': 'essay',
            'options': <String>[],
          },
      ],
    });

void main() {
  group('malformed payload helpers', () {
    test('quizResultInt survives NaN, Infinity and huge values', () {
      expect(quizResultInt(double.nan), 0);
      expect(quizResultInt(double.infinity), 0);
      expect(quizResultInt('NaN'), 0);
      expect(quizResultInt('Infinity'), 0);
      expect(quizResultInt(1e30), 1000000);
      expect(quizResultInt('-1e30'), -1000000);
      expect(quizResultInt('7.0'), 7);
      expect(quizResultInt(null), 0);
    });

    test('result flags accept non-bool spellings', () {
      expect(quizResultFlag(true), isTrue);
      expect(quizResultFlag(1), isTrue);
      expect(quizResultFlag(' true '), isTrue);
      expect(quizResultFlag('false'), isFalse);
      expect(quizResultFlagIsFalse(false), isTrue);
      expect(quizResultFlagIsFalse(0), isTrue);
      expect(quizResultFlagIsFalse('false'), isTrue);
      expect(quizResultFlagIsFalse(null), isFalse);
    });

    test('time limit is capped and negative means untimed', () {
      expect(quizTimeLimitSeconds(-5), 0);
      expect(quizTimeLimitSeconds(0), 0);
      expect(quizTimeLimitSeconds(30), 1800);
      expect(quizTimeLimitSeconds(1000000000), 7 * 24 * 60 * 60);
    });

    test('effective quiz id keeps daily and fills empty payload ids', () {
      expect(effectiveQuizId('daily-2027-01-02', ''), 'daily-2027-01-02');
      expect(effectiveQuizId('daily-2027-01-02', 'other'), 'daily-2027-01-02');
      expect(effectiveQuizId('q1', ''), 'q1');
      expect(effectiveQuizId('q1', ' canonical '), 'canonical');
      expect(isDailyQuizId(' Daily-X '), isTrue);
      expect(isDailyQuizId('quiz-daily-1'), isFalse);
    });

    test('server positions are unique and sane', () {
      expect(resolvedServerPositions([0, 2, 5]), [0, 2, 5]);
      // Negative, duplicate and absurd claims fall back, never collide.
      final positions = resolvedServerPositions([-1, 0, 0, 999999999]);
      expect(positions.toSet().length, 4);
      expect(positions.every((p) => p >= 0 && p < 100000), isTrue);
      expect(positions[1], 0);
    });

    test('review rows map server positions onto local pages/options', () {
      final quiz = QuizDetailModel.fromMap({
        'id': 'q',
        'title': 't',
        'description': '',
        'category': 'عام',
        'time_limit': 0,
        'creator_name': 'x',
        'questions': [
          {'question': '', 'options': ['أ', 'ب']},
          {
            'question': 'س؟',
            'options': ['', 'صح', 'غلط'],
            'correctIndex': 1,
            'correctAnswer': 'صح',
          },
        ],
      });
      expect(quiz.questions.length, 1);
      expect(reviewLocalQuestionIndex(quiz.questions, 2), 0);
      expect(reviewLocalQuestionIndex(quiz.questions, 1), isNull);
      expect(reviewLocalQuestionIndex(quiz.questions, 0), isNull);
      expect(reviewLocalQuestionIndex(quiz.questions, 99), isNull);
      expect(localOptionIndexForServer(quiz.questions[0], 1), 0);
      expect(localOptionIndexForServer(quiz.questions[0], 0), isNull);
      // No compaction recorded: server and local positions agree.
      const plain = QuizQuestionModel(
        text: 'س؟',
        options: ['أ', 'ب'],
        correctAnswer: 'أ',
      );
      expect(localOptionIndexForServer(plain, 1), 1);
      expect(localOptionIndexForServer(plain, 5), isNull);
      expect(localOptionIndexForServer(plain, -1), isNull);
    });

    test('recorded pick is validated against the options on screen', () {
      expect(resolveSelectedOptionIndex(['أ', 'ب'], 'ب', 1), 1);
      expect(resolveSelectedOptionIndex(['أ', 'ب'], 'ب', 0), 1);
      expect(resolveSelectedOptionIndex(['أ', 'ب'], 'ب', 99), 1);
      expect(resolveSelectedOptionIndex(['أ', 'ب'], 'ج', null), -1);
      expect(resolveSelectedOptionIndex(['أ', 'ب'], null, 0), -1);
      // Duplicate texts keep the tapped twin.
      expect(resolveSelectedOptionIndex(['٥', '٥'], '٥', 1), 1);
    });

    test('page clamp keeps stale indexes inside the paper', () {
      expect(clampSolvePage(99, 3), 2);
      expect(clampSolvePage(-1, 3), 0);
      expect(clampSolvePage(1, 0), 0);
    });

    test('share and printable numbers are sanitized', () {
      final share = resultShareText(
        quizTitle: 'اختبار',
        score: 99,
        total: 4,
        pendingEssay: false,
      );
      expect(share, contains('4 من 4'));
      final html = printableResultHtml(
        quiz: _quiz(),
        answers: const [null, null],
        verdicts: const {},
        correctAnswers: const {},
        essayQuestions: const {},
        score: -3,
        total: -1,
      );
      expect(html, contains('النتيجة: 0 من 0'));
    });
  });

  testWidgets('daily paper is never checked or primed per question',
      (tester) async {
    _phone(tester);
    final repository = _StubRepository();
    await tester.pumpWidget(_app(QuizSolveScreen(
      repository: repository,
      quizId: 'daily-2027-01-02',
    )));
    await tester.pumpAndSettle();
    expect(repository.primes, 0);

    await tester.ensureVisible(find.text('خمسة'));
    await tester.tap(find.text('خمسة'));
    await tester.pumpAndSettle();

    expect(repository.checks, 0);
    expect(find.text('تم تسجيل إجابتك'), findsOneWidget);
    expect(find.text('الإجابة صحيحة'), findsNothing);
  });

  testWidgets(
      'empty payload id submits under the requested id and the review '
      'row lands on the filtered local page', (tester) async {
    final repository = _StubRepository(reviewItems: [
      {
        'position': 2,
        'type': 'mcq',
        'correct_index': 1,
        'correct_answer': 'خمسة',
        'explanation': '',
      },
    ]);
    await tester.pumpWidget(_app(QuizSolveScreen(
      repository: repository,
      quizId: 'q-requested',
    )));
    await tester.pumpAndSettle();
    expect(repository.primes, 1);

    await tester.ensureVisible(find.text('خمسة'));
    await tester.tap(find.text('خمسة'));
    await tester.pumpAndSettle();
    // The per-question check returned no verdict.
    expect(find.textContaining('تعذر التحقق'), findsOneWidget);

    await tester.tap(find.text('إنهاء وحفظ'));
    await tester.pumpAndSettle();

    expect(repository.submittedQuizId, 'q-requested');
    // Server slot 0 (filtered question) stays null; the answer sits in
    // its stored row, slot 1.
    expect(repository.submittedAnswers, [null, 'خمسة']);

    await tester.ensureVisible(find.text('مراجعة الإجابات'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('مراجعة الإجابات'));
    await tester.pumpAndSettle();
    // Review position 2 / server option 1 is this local question's
    // correct pick, not an unknown or a wrong answer.
    expect(find.text('إجابة صحيحة'), findsWidgets);
    expect(find.text('مش متأكدين من الإجابة'), findsNothing);
  });

  testWidgets('result screen survives NaN and huge result numbers',
      (tester) async {
    await tester.pumpWidget(_app(QuizResultView(
      quiz: _quiz(),
      answers: const ['صح 0', 'غلط 1'],
      verdicts: const {0: true, 1: false},
      result: const {'score': 'NaN', 'total_questions': 'Infinity'},
      onExit: () {},
    )));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    // Falls back to the paper's own question count.
    expect(find.textContaining('من أصل 2'), findsWidgets);
  });

  testWidgets('pending essay prints the objective denominator, clamped',
      (tester) async {
    await tester.pumpWidget(_app(QuizResultView(
      quiz: _quiz(questions: 2, essay: true),
      answers: const ['صح 0', 'صح 1', 'رأيي'],
      verdicts: const {0: true, 1: true},
      // A stray essay index must not shrink the denominator either.
      essayQuestions: const {2, 99, -1},
      result: const {'score': 99, 'total_questions': 3},
      onExit: () {},
    )));
    await tester.pumpAndSettle();
    expect(find.textContaining('من أصل 2 صحيح في الجزء الموضوعي'),
        findsOneWidget);
    expect(find.textContaining('من أصل 0'), findsNothing);
  });

  testWidgets('solve view clamps a stale page and survives an empty paper',
      (tester) async {
    await tester.pumpWidget(_app(QuizSolveView(
      quiz: _quiz(),
      page: 99,
      answers: const [null, null],
      verdicts: const {},
      checking: const {},
      remainingSeconds: 240,
      onSelect: (_) {},
      onNext: () async {},
      onPrevious: () {},
      onExit: () {},
    )));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.text('السؤال 2 من 2'), findsOneWidget);

    await tester.pumpWidget(_app(QuizSolveView(
      quiz: _quiz(questions: 0),
      page: 0,
      answers: const [],
      verdicts: const {},
      checking: const {},
      remainingSeconds: 0,
      onSelect: (_) {},
      onNext: () async {},
      onPrevious: () {},
      onExit: () {},
    )));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.text('الاختبار لا يحتوي أسئلة صالحة'), findsOneWidget);
  });
}
