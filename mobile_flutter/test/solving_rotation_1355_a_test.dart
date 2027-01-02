// Solving/results rotation 13:55 (2nd pass): blank-essay submit door,
// check_answer speaking the effective quiz id, essay-with-options tiles,
// AI essay-grading copy, zero-denominator score/share/print honesty,
// pending-essay printable denominator, and '1'/'0' result-flag spellings.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quizspace_mobile/data/quizspace_repository.dart';
import 'package:quizspace_mobile/design/qs_tokens.dart';
import 'package:quizspace_mobile/models/quiz_models.dart';
import 'package:quizspace_mobile/screens/quiz_solve_screen.dart';

class _Stub extends QuizSpaceRepository {
  _Stub()
      : super(supabaseUrl: 'https://offline.invalid', supabaseAnonKey: 'x');

  String? checkedQuizId;
  String? submittedQuizId;
  Map<int, String>? sentEssays;

  @override
  Future<QuizDetailModel> loadQuizDetails(String quizId) async =>
      QuizDetailModel.fromMap({
        // Canonical payload id differs from the requested one.
        'id': 'canonical-1',
        'title': 'اختبار ١٣٥٥',
        'time_limit': 0,
        'essay_grading_mode': 'ai',
        'questions': [
          {
            'id': 'q1',
            'text': '٢ + ٣ = ؟',
            'options': ['٥', '٦'],
            'correctIndex': 0,
            'correctAnswer': '٥',
          },
          {
            'id': 'q2',
            'text': 'اشرح الفرق',
            'type': 'essay',
            // Malformed: an essay carrying options must not draw tiles.
            'options': ['خيار شبح'],
          },
        ],
      });

  @override
  Future<QuizAnswerCheck?> checkAnswer({
    required String quizId,
    required int questionIndex,
    required int selectedIndex,
  }) async {
    checkedQuizId = quizId;
    return const QuizAnswerCheck(correct: true);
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
    sentEssays = essayAnswers;
    return {'score': 1, 'total_questions': 2};
  }

  @override
  Future<QuizReviewModel> loadQuizReview(String quizId,
          {String? attemptId}) async =>
      QuizReviewModel.fromMap({'quiz_id': quizId, 'questions': const []});

  @override
  Future<Map<String, String>> loadMyQuestionRatings({String? quizId}) async =>
      const {};

  @override
  Future<int?> primeAnswers(String quizId) async => null;
}

QuizDetailModel _quiz() => QuizDetailModel.fromMap({
      'id': 'q-1355',
      'title': 'اختبار',
      'questions': [
        {
          'text': 'سؤال؟',
          'options': ['أ', 'ب'],
          'correctAnswer': 'أ',
        },
        {'text': 'مقالي', 'type': 'essay', 'options': <String>[]},
      ],
    });

void main() {
  group('pure helpers', () {
    test('blank essay may advance, blank mcq may not', () {
      expect(canAdvancePastQuestion(isEssay: true, answer: null), isTrue);
      expect(canAdvancePastQuestion(isEssay: true, answer: '  '), isTrue);
      expect(canAdvancePastQuestion(isEssay: false, answer: null), isFalse);
      expect(canAdvancePastQuestion(isEssay: false, answer: ' '), isFalse);
      expect(canAdvancePastQuestion(isEssay: false, answer: '٥'), isTrue);
    });

    test('essay grading adverb follows the payload mode', () {
      expect(essayGradingAdverb('ai'), 'بالذكاء الاصطناعي');
      expect(essayGradingAdverb(' AI '), 'بالذكاء الاصطناعي');
      expect(essayGradingAdverb('manual'), 'يدويًا');
      expect(essayGradingAdverb(''), 'يدويًا');
    });

    test("result flags accept '1'/'0' spellings", () {
      expect(quizResultFlag('1'), isTrue);
      expect(quizResultFlag(' 1 '), isTrue);
      expect(quizResultFlag('0'), isFalse);
      expect(quizResultFlagIsFalse('0'), isTrue);
      expect(quizResultFlagIsFalse('1'), isFalse);
    });

    test('share text never quotes a score out of zero', () {
      final pending = resultShareText(
        quizTitle: 'مقالي بس',
        score: 3,
        total: 0,
        pendingEssay: true,
        quizId: ' q1 ',
      );
      expect(pending, isNot(contains('من 0')));
      expect(pending, contains('quiz=q1'));
      final plain = resultShareText(
        quizTitle: 'فاضي',
        score: 5,
        total: 0,
        pendingEssay: false,
      );
      expect(plain, contains('جبت 0 من 0'));
    });

    test('challenge share without a link has no dangling colon', () {
      final text = resultShareText(
        quizTitle: 'تحدي',
        score: 1,
        total: 2,
        pendingEssay: false,
        challenge: true,
      );
      expect(text, endsWith('دورك تجيب أعلى مني.'));
      expect(quizChallengeUrl(' q 1 '),
          'https://quiz-space.live/?quiz=q+1&challenge=true');
    });

    test('printable header is honest while essays are pending', () {
      final html = printableResultHtml(
        quiz: _quiz(),
        answers: const ['أ', 'كلام'],
        verdicts: const {0: true},
        correctAnswers: const {},
        essayQuestions: const {1},
        score: 1,
        total: 1,
      );
      // Default (not pending) keeps the plain header.
      expect(html, contains('النتيجة: 1 من 1'));

      final pending = printableResultHtml(
        quiz: _quiz(),
        answers: const ['أ', 'كلام'],
        verdicts: const {0: true},
        correctAnswers: const {},
        essayQuestions: const {1},
        score: 1,
        total: 1,
        pendingEssay: true,
      );
      expect(pending, contains('النتيجة في الجزء الموضوعي: 1 من 1'));
      expect(pending, contains('بانتظار التصحيح'));

      final allEssay = printableResultHtml(
        quiz: _quiz(),
        answers: const [null, 'كلام'],
        verdicts: const {},
        correctAnswers: const {},
        essayQuestions: const {1},
        score: 4,
        total: 0,
        pendingEssay: true,
      );
      expect(allEssay, isNot(contains('من 0')));
    });
  });

  testWidgets(
      'blank last essay submits, check uses canonical id, '
      'essay options stay hidden, AI grading copy shows', (tester) async {
    tester.view.physicalSize = const Size(390 * 2, 844 * 2);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final stub = _Stub();
    await tester.pumpWidget(MaterialApp(
      theme: QsTheme.light(),
      locale: const Locale('ar'),
      builder: (context, child) => Directionality(
        textDirection: TextDirection.rtl,
        child: child ?? const SizedBox.shrink(),
      ),
      home: QuizSolveScreen(repository: stub, quizId: 'requested-1'),
    ));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump(const Duration(milliseconds: 400));

    await tester.tap(find.text('٥'));
    await tester.pump(const Duration(milliseconds: 500));
    expect(stub.checkedQuizId, 'canonical-1');

    await tester.tap(find.text('التالي'));
    await tester.pump(const Duration(milliseconds: 500));

    // Essay page: no ghost option tile, AI grading named, field present.
    expect(find.text('خيار شبح'), findsNothing);
    expect(find.text('سؤال مقالي — بيتصحح بالذكاء الاصطناعي'), findsOneWidget);
    expect(find.byType(TextField), findsWidgets);

    // Leave it blank and finish: the attempt must still submit.
    await tester.tap(find.text('إنهاء وحفظ'));
    await tester.pump(const Duration(milliseconds: 600));
    await tester.pump(const Duration(milliseconds: 600));

    expect(stub.submittedQuizId, 'canonical-1');
    expect(stub.sentEssays, isEmpty);
    expect(find.text('مراجعة الإجابات'), findsOneWidget);
  });
}
