// A wrong answer must stay answered and locked however the learner moves
// around the quiz (Youssef, 31 Dec, on the site): answer a question wrong,
// go to the question before it, press Next back onto the wrong one — it
// returned unanswered and the revealed correct option could be picked.
// The app has no question list; Previous/Next is its way back, so this
// walks that exact sequence on the real screen and then tries to change
// the wrong pick.

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quizspace_mobile/data/quizspace_repository.dart';
import 'package:quizspace_mobile/design/qs_tokens.dart';
import 'package:quizspace_mobile/models/quiz_models.dart';
import 'package:quizspace_mobile/screens/quiz_solve_screen.dart';

class _StubRepository extends QuizSpaceRepository {
  _StubRepository()
      : super(supabaseUrl: 'https://offline.invalid', supabaseAnonKey: 'offline');

  int checks = 0;

  @override
  Future<QuizDetailModel> loadQuizDetails(String quizId) async =>
      QuizDetailModel.fromMap({
        'id': quizId,
        'title': 'اختبار تجريبي',
        'description': 'من غير شبكة.',
        'category': 'عام',
        'time_limit': 0,
        'creator_name': 'Quiz Space',
        'total_plays': 0,
        'avg_rating': 0,
        // Three questions: the wrong one sits in the middle, with a question
        // before it to go back to and one after it so answering it does not
        // finish the attempt. Every key is option 0.
        'questions': [
          {
            'question': 'إيه عاصمة مصر؟',
            'options': ['القاهرة', 'الإسكندرية', 'أسوان'],
            'correctIndex': 0,
            'correctAnswer': 'القاهرة',
          },
          {
            'question': 'كام ضلع في المثلث؟',
            'options': ['٣', '٤', '٥'],
            'correctIndex': 0,
            'correctAnswer': '٣',
          },
          {
            'question': 'كام يوم في الأسبوع؟',
            'options': ['سبعة', 'خمسة', 'ستة'],
            'correctIndex': 0,
            'correctAnswer': 'سبعة',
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
    return QuizAnswerCheck(
      correct: selectedIndex == 0,
      correctIndex: 0,
      correctAnswer: const ['القاهرة', '٣', 'سبعة'][questionIndex],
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
  }) async =>
      {'score': 1, 'total_questions': 3};
}

Future<void> _tap(WidgetTester tester, String label) async {
  final target = find.text(label);
  await tester.ensureVisible(target);
  await tester.pumpAndSettle();
  await tester.tap(target);
  await tester.pumpAndSettle();
}

void main() {
  testWidgets(
      'previous then Next back onto a wrong answer keeps it locked',
      (tester) async {
    final repository = _StubRepository();
    await tester.pumpWidget(
      MaterialApp(
        theme: QsTheme.light(),
        home: QuizSolveScreen(repository: repository, quizId: 'widget-quiz-1'),
      ),
    );
    await tester.pumpAndSettle();

    // Q1 answered right, advance to Q2.
    await _tap(tester, 'القاهرة');
    expect(find.text('الإجابة صحيحة'), findsOneWidget);
    await _tap(tester, 'التالي');
    expect(find.text('كام ضلع في المثلث؟'), findsOneWidget);

    // Q2 answered WRONG: instant wrong verdict with the reveal.
    await _tap(tester, '٤');
    expect(find.text('الإجابة خاطئة'), findsOneWidget);
    expect(find.textContaining('الإجابة الصحيحة: ٣'), findsOneWidget);

    // Back to the question before it, then Next onto the wrong one: it must
    // return answered, with the wrong verdict still showing.
    await _tap(tester, 'السابق');
    expect(find.text('إيه عاصمة مصر؟'), findsOneWidget);
    await _tap(tester, 'التالي');
    expect(find.text('كام ضلع في المثلث؟'), findsOneWidget);
    expect(find.text('الإجابة خاطئة'), findsOneWidget);
    expect(find.text('بانتظار إجابتك'), findsNothing);
    expect(find.textContaining('الإجابة الصحيحة: ٣'), findsOneWidget);

    // Trying to pick the correct option now changes nothing, and no new
    // verdict is even asked for.
    await _tap(tester, '٣');
    expect(find.text('الإجابة خاطئة'), findsOneWidget);
    expect(find.text('الإجابة صحيحة'), findsNothing);
    expect(repository.checks, 2);
  });
}
