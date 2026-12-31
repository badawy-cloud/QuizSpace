// Half-hour rotation fixes (31 Dec): duplicate option texts check the
// tapped position, leaving mid-attempt asks first, and a failed
// time-expired submit can be retried from the page the clock stopped
// on without answering past the limit.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quizspace_mobile/data/quizspace_repository.dart';
import 'package:quizspace_mobile/design/qs_tokens.dart';
import 'package:quizspace_mobile/models/quiz_models.dart';
import 'package:quizspace_mobile/screens/quiz_solve_screen.dart';

class _StubRepository extends QuizSpaceRepository {
  _StubRepository({this.timeLimit = 0, this.failSubmits = 0})
      : super(supabaseUrl: 'https://offline.invalid', supabaseAnonKey: 'x');

  final int timeLimit;
  int failSubmits;
  int submits = 0;
  int? lastCheckedIndex;

  @override
  Future<QuizDetailModel> loadQuizDetails(String quizId) async =>
      QuizDetailModel.fromMap({
        'id': quizId,
        'title': 'اختبار تجريبي',
        'description': '',
        'category': 'عام',
        'time_limit': timeLimit,
        'creator_name': 'Quiz Space',
        'questions': [
          {
            'question': 'كام خمسة؟',
            // Duplicate texts: the key is the SECOND «٥».
            'options': ['٥', '٥', '٦'],
            'correctIndex': 1,
            'correctAnswer': '٥',
          },
          {
            'question': 'سؤال تاني؟',
            'options': ['أ', 'ب'],
            'correctIndex': 0,
            'correctAnswer': 'أ',
          },
        ],
      });

  @override
  Future<QuizAnswerCheck?> checkAnswer({
    required String quizId,
    required int questionIndex,
    required int selectedIndex,
  }) async {
    lastCheckedIndex = selectedIndex;
    return QuizAnswerCheck(
      correct: selectedIndex == 1,
      correctIndex: 1,
      correctAnswer: '٥',
      explanation: '',
    );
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
    submits += 1;
    if (failSubmits > 0) {
      failSubmits -= 1;
      throw const MobileSessionException('الخادم مش بيرد دلوقتي.');
    }
    return {'score': 0, 'total_questions': 2};
  }

  @override
  Future<QuizReviewModel> loadQuizReview(String quizId,
          {String? attemptId}) async =>
      QuizReviewModel.fromMap({'items': const []});

  @override
  Future<Map<String, String>> loadMyQuestionRatings({String? quizId}) async =>
      const {};

  @override
  Future<int?> primeAnswers(String quizId) async => null;
}

Widget _app(_StubRepository repository) => MaterialApp(
      theme: QsTheme.light(),
      home: QuizSolveScreen(repository: repository, quizId: 'q1'),
    );

void main() {
  testWidgets('duplicate option text checks the tapped position',
      (tester) async {
    final repository = _StubRepository();
    await tester.pumpWidget(_app(repository));
    await tester.pumpAndSettle();

    final second = find.text('٥').last;
    await tester.ensureVisible(second);
    await tester.pumpAndSettle();
    await tester.tap(second);
    await tester.pumpAndSettle();

    expect(repository.lastCheckedIndex, 1);
    expect(find.text('الإجابة صحيحة'), findsOneWidget);
  });

  testWidgets('leaving with answers asks first; staying keeps the attempt',
      (tester) async {
    final repository = _StubRepository();
    await tester.pumpWidget(_app(repository));
    await tester.pumpAndSettle();

    await tester.ensureVisible(find.text('٦'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('٦'));
    await tester.pumpAndSettle();
    expect(find.text('الإجابة خاطئة'), findsOneWidget);
    await tester.tap(find.text('خروج'));
    await tester.pumpAndSettle();

    expect(find.text('تخرج من الاختبار؟'), findsOneWidget);
    await tester.tap(find.text('كمّل الحل'));
    await tester.pumpAndSettle();
    expect(find.text('كام خمسة؟'), findsOneWidget);
  });

  testWidgets(
      'expired clock freezes answers and the button retries the submit',
      (tester) async {
    final repository = _StubRepository(timeLimit: 1, failSubmits: 1);
    await tester.pumpWidget(_app(repository));
    await tester.pumpAndSettle();
    expect(find.text('كام خمسة؟'), findsOneWidget);

    // Run the one-minute clock out on an unanswered first page: the
    // automatic submit fails once.
    await tester.pump(const Duration(seconds: 61));
    await tester.pump();
    expect(repository.submits, 1);
    expect(find.text('إنهاء وحفظ'), findsOneWidget);

    // Answering past the limit is refused.
    await tester.tap(find.text('٦'));
    await tester.pump();
    expect(repository.lastCheckedIndex, isNull);

    // The same button retries the submit from this page.
    await tester.tap(find.text('إنهاء وحفظ'));
    await tester.pumpAndSettle();
    expect(repository.submits, 2);
    expect(find.textContaining('أكملت الاختبار'), findsWidgets);
  });
}
