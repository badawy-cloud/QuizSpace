// When the review read fails, the phone still knows what it knows: a written
// question is waiting for a person, and nothing is turned into a wrong answer.
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quizspace_mobile/data/quizspace_repository.dart';
import 'package:quizspace_mobile/design/qs_tokens.dart';
import 'package:quizspace_mobile/models/quiz_models.dart';
import 'package:quizspace_mobile/screens/quiz_solve_screen.dart';

class _Stub extends QuizSpaceRepository {
  _Stub({required this.reviewFails})
      : super(supabaseUrl: 'https://offline.invalid', supabaseAnonKey: 'offline');

  final bool reviewFails;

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
  }) async =>
      {'score': 1, 'total_questions': 2};

  @override
  Future<QuizReviewModel> loadQuizReview(String quizId, {String? attemptId}) async {
    if (reviewFails) {
      throw const MobileSessionException('تعذر قراءة تصحيح المحاولة.');
    }
    return QuizReviewModel.fromMap({
      'quiz_id': quizId,
      'questions': [
        {'question_id': 'q1', 'position': 1, 'type': 'mcq', 'correct_index': 0},
        {'question_id': 'q2', 'position': 2, 'type': 'essay', 'correct_index': -1},
      ],
    });
  }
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

/// Answers the objective question, writes the essay, submits, opens the review.
Future<void> _play(WidgetTester tester, _Stub stub) async {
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

  await tester.tap(find.text('٥'));
  await tester.pump(const Duration(milliseconds: 500));
  await tester.tap(find.text('التالي'));
  await tester.pump(const Duration(milliseconds: 500));
  await tester.enterText(find.byType(TextField).last, 'الطرح بيشيل، والجمع بيضيف.');
  await tester.pump(const Duration(milliseconds: 300));
  await tester.tap(find.text('إنهاء وحفظ'));
  await tester.pump(const Duration(milliseconds: 800));

  await tester.tap(find.text('مراجعة الإجابات'));
  await tester.pump(const Duration(milliseconds: 500));
  await tester.drag(find.byType(ListView).first, const Offset(0, -600));
  await tester.pump(const Duration(milliseconds: 300));
}

void main() {
  setUpAll(_loadFonts);

  testWidgets('the review read failing does not turn an essay into an unknown',
      (tester) async {
    await _play(tester, _Stub(reviewFails: true));

    expect(find.text('في انتظار التصحيح', skipOffstage: false), findsOneWidget,
        reason: 'the device knew this was an essay; a failed read must not erase that');
    expect(find.text('مش متأكدين من الإجابة', skipOffstage: false), findsNothing);
    expect(find.text('إجابة غير صحيحة', skipOffstage: false), findsNothing);
  });

  testWidgets('with the review read working, the verdicts are the server\'s',
      (tester) async {
    await _play(tester, _Stub(reviewFails: false));

    expect(find.text('إجابة صحيحة', skipOffstage: false), findsOneWidget);
    expect(find.text('في انتظار التصحيح', skipOffstage: false), findsOneWidget);
    expect(find.text('إجابة غير صحيحة', skipOffstage: false), findsNothing);
  });
}
