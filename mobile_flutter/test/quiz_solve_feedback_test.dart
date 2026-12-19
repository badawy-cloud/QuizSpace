// The instant-feedback path, on its own, without a device or a network.
//
// The screen asks the server whether the committed answer is right. These tests
// stand in for the server so the three outcomes the learner can meet are all
// exercised: marked correct, marked wrong, and not marked at all - which must
// say so and offer a retry rather than leaving the answer silent.

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quizspace_mobile/data/quizspace_repository.dart';
import 'package:quizspace_mobile/design/qs_tokens.dart';
import 'package:quizspace_mobile/models/quiz_models.dart';
import 'package:quizspace_mobile/screens/quiz_solve_screen.dart';

class _StubRepository extends QuizSpaceRepository {
  _StubRepository({this.verdict, this.fails = false})
      : super(supabaseUrl: 'https://offline.invalid', supabaseAnonKey: 'offline');

  /// What the server answers. Null means it answered without a verdict.
  bool? verdict;
  bool fails;

  int checks = 0;

  @override
  Future<QuizDetailModel> loadQuizDetails(String quizId) async => QuizDetailModel.fromMap({
        'id': quizId,
        'title': 'اختبار تجريبي',
        'description': 'من غير شبكة.',
        'category': 'عام',
        'time_limit': 0,
        'creator_name': 'Quiz Space',
        'total_plays': 0,
        'avg_rating': 0,
        'questions': [
          {
            'question': 'إيه عاصمة مصر؟',
            'options': ['القاهرة', 'الإسكندرية', 'أسوان', 'بورسعيد'],
            'correctIndex': 0,
            'correctAnswer': 'القاهرة',
          },
          {
            'question': 'كام ضلع في المثلث؟',
            'options': ['٣', '٤', '٥'],
            'correctIndex': 0,
            'correctAnswer': '٣',
          },
        ],
      });

  @override
  Future<bool?> checkAnswer({
    required String quizId,
    required int questionIndex,
    required int selectedIndex,
  }) async {
    checks += 1;
    if (fails) throw const MobileSessionException('تعذر التحقق من الإجابة.');
    return verdict;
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
      {'score': 1, 'total_questions': 2};
}

Future<void> _open(WidgetTester tester, QuizSpaceRepository repository) async {
  await tester.pumpWidget(
    MaterialApp(
      theme: QsTheme.light(),
      home: QuizSolveScreen(repository: repository, quizId: 'widget-quiz-1'),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> _pickFirstAnswer(WidgetTester tester) async {
  final option = find.text('القاهرة');
  await tester.ensureVisible(option);
  await tester.pumpAndSettle();
  await tester.tap(option);
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('a verdict of true marks the answer correct', (tester) async {
    await _open(tester, _StubRepository(verdict: true));
    expect(find.text('إيه عاصمة مصر؟'), findsOneWidget);

    await _pickFirstAnswer(tester);

    expect(find.text('الإجابة صحيحة'), findsOneWidget);
    expect(find.text('تعذر التحقق من الإجابة الآن، اختيارك محفوظ'), findsNothing);
  });

  testWidgets('a verdict of false marks the answer wrong', (tester) async {
    await _open(tester, _StubRepository(verdict: false));
    await _pickFirstAnswer(tester);

    expect(find.text('الإجابة خاطئة'), findsOneWidget);
    expect(find.text('الإجابة صحيحة'), findsNothing);
  });

  testWidgets('a check that fails says so and offers a retry that then marks it', (tester) async {
    final repository = _StubRepository(fails: true);
    await _open(tester, repository);
    await _pickFirstAnswer(tester);

    expect(find.text('تعذر التحقق من الإجابة الآن، اختيارك محفوظ'), findsOneWidget);
    expect(find.text('جرّب تاني'), findsOneWidget);
    // Nothing is guessed while the check has not answered.
    expect(find.text('الإجابة صحيحة'), findsNothing);
    expect(find.text('الإجابة خاطئة'), findsNothing);

    repository.fails = false;
    repository.verdict = true;
    await tester.tap(find.text('جرّب تاني'));
    await tester.pumpAndSettle();

    expect(repository.checks, 2);
    expect(find.text('الإجابة صحيحة'), findsOneWidget);
    expect(find.text('تعذر التحقق من الإجابة الآن، اختيارك محفوظ'), findsNothing);
  });

  testWidgets('a server answer without a verdict is reported, not guessed', (tester) async {
    final repository = _StubRepository(verdict: null);
    await _open(tester, repository);
    await _pickFirstAnswer(tester);

    expect(find.text('تعذر التحقق من الإجابة الآن، اختيارك محفوظ'), findsOneWidget);
    expect(find.text('الإجابة صحيحة'), findsNothing);
    expect(find.text('الإجابة خاطئة'), findsNothing);
  });
}
