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
  _StubRepository({
    this.verdict,
    this.fails = false,
    this.revealIndex,
    this.revealAnswer = '',
    this.revealExplanation = '',
  }) : super(supabaseUrl: 'https://offline.invalid', supabaseAnonKey: 'offline');

  /// What the server answers. Null means it answered without a verdict.
  bool? verdict;
  bool fails;

  /// The reveal that travels with the verdict, as the server sends it. Empty
  /// means the check answered with the verdict alone.
  int? revealIndex;
  String revealAnswer;
  String revealExplanation;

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
  Future<QuizAnswerCheck?> checkAnswer({
    required String quizId,
    required int questionIndex,
    required int selectedIndex,
  }) async {
    checks += 1;
    if (fails) throw const MobileSessionException('تعذر التحقق من الإجابة.');
    final answer = verdict;
    if (answer == null) return null;
    return QuizAnswerCheck(
      correct: answer,
      correctIndex: revealIndex,
      correctAnswer: revealAnswer,
      explanation: revealExplanation,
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
    // DIAG only, on a scratch branch.
    final chip = find.text('جرّب تاني');
    debugPrint('DIAG chipRect=${tester.getRect(chip)}');
    debugPrint('DIAG solveRect=${tester.getRect(find.byType(QuizSolveView))}');
    debugPrint('DIAG scrollRect=${tester.getRect(find.byType(Scrollable).first)}');
    debugPrint('DIAG scrollPixels=${tester.state<ScrollableState>(find.byType(Scrollable).first).position.pixels}');
    debugPrint('DIAG scaffoldRect=${tester.getRect(find.byType(Scaffold))}');
    await tester.tap(chip);
    await tester.pumpAndSettle();

    expect(repository.checks, 2);
    expect(find.text('الإجابة صحيحة'), findsOneWidget);
    expect(find.text('تعذر التحقق من الإجابة الآن، اختيارك محفوظ'), findsNothing);
  });

  testWidgets('a wrong answer shows the right one at once, with its explanation',
      (tester) async {
    await _open(
        tester,
        _StubRepository(
          verdict: false,
          revealIndex: 1,
          revealAnswer: 'الإسكندرية',
          revealExplanation: 'القاهرة هي العاصمة، لكن السؤال كان على أقدم عاصمة.',
        ));
    // The learner picks «القاهرة», which the stub's payload marks correct.
    await _pickFirstAnswer(tester);

    expect(find.text('الإجابة خاطئة'), findsOneWidget);
    // The reveal line and its explanation are bidi-isolated, so the assertion
    // matches on the sentence rather than the whole run.
    expect(find.textContaining('الإجابة الصحيحة: الإسكندرية'), findsOneWidget);
    expect(find.textContaining('لكن السؤال كان على أقدم عاصمة'), findsOneWidget);
  });

  testWidgets('a verdict with no reveal never prints the payload key',
      (tester) async {
    // The stub's quiz carries correctIndex 0 in its payload, exactly as an old
    // build would. The check answered with the verdict and nothing else, so
    // there is no honest answer to print and the screen prints none.
    await _open(tester, _StubRepository(verdict: false));
    await _pickFirstAnswer(tester);

    expect(find.text('الإجابة خاطئة'), findsOneWidget);
    expect(find.textContaining('الإجابة الصحيحة:'), findsNothing);
  });

  testWidgets('a correct answer shows no reveal line', (tester) async {
    await _open(
        tester,
        _StubRepository(
          verdict: true,
          revealIndex: 0,
          revealAnswer: 'القاهرة',
          revealExplanation: 'القاهرة هي العاصمة.',
        ));
    await _pickFirstAnswer(tester);

    expect(find.text('الإجابة صحيحة'), findsOneWidget);
    expect(find.textContaining('الإجابة الصحيحة:'), findsNothing,
        reason: 'the right answer needs no second line when it was picked');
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
