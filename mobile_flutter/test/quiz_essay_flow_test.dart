// A written question, played and reviewed on the phone.
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quizspace_mobile/data/quizspace_repository.dart';
import 'package:quizspace_mobile/design/qs_tokens.dart';
import 'package:quizspace_mobile/models/quiz_models.dart';
import 'package:quizspace_mobile/screens/quiz_solve_screen.dart';

class _Stub extends QuizSpaceRepository {
  _Stub() : super(supabaseUrl: 'https://offline.invalid', supabaseAnonKey: 'offline');

  Map<String, dynamic>? sentEssays;
  List<String?>? sentAnswers;

  @override
  Future<QuizDetailModel> loadQuizDetails(String quizId) async => QuizDetailModel.fromMap({
        'id': quizId,
        'title': 'اختبار فيه مقالي',
        'questions': [
          {'id': 'q1', 'text': '٢ + ٣ = ؟', 'options': ['٥', '٦']},
          {'id': 'q2', 'text': 'اشرح الفرق في سطرين', 'type': 'essay', 'options': []},
        ],
      });

  @override
  Future<QuizAnswerCheck?> checkAnswer({
    required String quizId,
    required int questionIndex,
    required int selectedIndex,
  }) async =>
      const QuizAnswerCheck(correct: true);

  @override
  Future<Map<String, dynamic>> submitQuizAttempt({
    required String quizId,
    required List<String?> answers,
    int? rating,
    String feedback = '',
    String? clientAttemptKey,
    Map<int, String> essayAnswers = const {},
  }) async {
    sentAnswers = answers;
    sentEssays = {for (final entry in essayAnswers.entries) '${entry.key}': entry.value};
    return {'score': 1, 'total_questions': 2};
  }

  @override
  Future<QuizReviewModel> loadQuizReview(String quizId, {String? attemptId}) async =>
      QuizReviewModel.fromMap({
        'quiz_id': quizId,
        'quiz_title': 'اختبار فيه مقالي',
        'questions': [
          {'question_id': 'q1', 'position': 1, 'type': 'mcq', 'correct_index': 0, 'correct_answer': '٥'},
          {'question_id': 'q2', 'position': 2, 'type': 'essay', 'correct_index': -1, 'correct_answer': null},
        ],
      });
}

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
}

Future<void> _open(WidgetTester tester, _Stub stub) async {
  tester.view.physicalSize = const Size(390 * 3, 1600 * 3);
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(MaterialApp(
    theme: QsTheme.light(),
    home: QuizSolveScreen(repository: stub, quizId: 'quiz-essay'),
  ));
  await tester.pump(const Duration(milliseconds: 400));
  await tester.pump(const Duration(milliseconds: 400));
}

void main() {
  setUpAll(_loadFonts);

  testWidgets('a written question is answered in a field and travels with the attempt',
      (tester) async {
    final stub = _Stub();
    await _open(tester, stub);

    // Question 1 is an option question: answer it.
    await tester.tap(find.text('٥'));
    await tester.pump(const Duration(milliseconds: 500));
    await tester.tap(find.text('التالي'));
    await tester.pump(const Duration(milliseconds: 500));

    // Question 2 is the essay: a field, and a label that says it is manual.
    expect(find.text('سؤال مقالي — بيتصحح يدويًا'), findsOneWidget);
    await tester.enterText(find.byType(TextField).last, 'الطرح بيشيل، والجمع بيضيف.');
    await tester.pump(const Duration(milliseconds: 300));

    await tester.tap(find.text('إنهاء وحفظ'));
    await tester.pump(const Duration(milliseconds: 600));

    expect(stub.sentEssays, isNotNull);
    expect(stub.sentEssays!['1'], 'الطرح بيشيل، والجمع بيضيف.',
        reason: 'the written answer goes with the attempt, keyed by its question');
    expect(stub.sentAnswers?[0], '٥');

    // The review says the essay is waiting for a person, and shows the words.
    await tester.tap(find.text('مراجعة الإجابات'));
    await tester.pump(const Duration(milliseconds: 500));
    await tester.drag(find.byType(ListView).first, const Offset(0, -600));
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.text('في انتظار التصحيح', skipOffstage: false), findsOneWidget);
    expect(find.text('الطرح بيشيل، والجمع بيضيف.', skipOffstage: false), findsOneWidget);
    expect(find.text('إجابة غير صحيحة', skipOffstage: false), findsNothing);
  });
}
