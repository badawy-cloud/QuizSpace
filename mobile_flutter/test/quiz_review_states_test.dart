// The review card with no answer key in the payload at all: right, wrong, an
// essay waiting for a person, and a question nothing settled.
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quizspace_mobile/design/qs_tokens.dart';
import 'package:quizspace_mobile/models/quiz_models.dart';
import 'package:quizspace_mobile/screens/quiz_solve_screen.dart';

/// A quiz exactly as the phone will get it after the key leaves the payload:
/// questions and options, no correctIndex and no correctAnswer anywhere.
QuizDetailModel _keylessQuiz() => QuizDetailModel.fromMap({
      'id': 'quiz-1',
      'title': 'اختبار بدون مفاتيح',
      'questions': [
        {'id': 'q1', 'text': 'سؤال واحد', 'options': ['أ', 'ب', 'ج']},
        {'id': 'q2', 'text': 'سؤال اتنين', 'options': ['أ', 'ب', 'ج']},
        {'id': 'q3', 'text': 'اكتب فقرة', 'type': 'essay', 'options': ['أ', 'ب']},
        {'id': 'q4', 'text': 'سؤال أربعة', 'options': ['أ', 'ب']},
      ],
    });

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

/// The review list is long: build it to the end so every card is in the tree.
Future<void> _scrollToEnd(WidgetTester tester) async {
  for (var i = 0; i < 8; i++) {
    await tester.drag(find.byType(ListView).first, const Offset(0, -600));
    await tester.pump(const Duration(milliseconds: 120));
  }
}

void main() {
  setUpAll(_loadFonts);

  test('a written question survives: no options is a question, not a defect', () {
    final quiz = QuizDetailModel.fromMap({
      'id': 'quiz-2',
      'title': 'مقالي',
      'questions': [
        {'id': 'e1', 'text': 'اكتب فقرة', 'type': 'essay', 'options': []},
        {'id': 'm1', 'text': 'اختيار', 'options': ['أ', 'ب']},
      ],
    });
    expect(quiz.questions, hasLength(2),
        reason: 'the essay must reach the player, or he plays a different quiz');
    expect(quiz.questions.first.isEssay, isTrue);
    expect(quiz.questions.first.options, isEmpty);
    expect(quiz.questions.last.isEssay, isFalse);
  });

  test('a keyless question carries no key at all', () {
    final quiz = _keylessQuiz();
    for (final question in quiz.questions) {
      expect(question.correctIndex, isNull);
      expect(question.correctAnswer, isEmpty);
    }
  });

  testWidgets('three states and an honest unknown, with no key in the payload',
      (tester) async {
    tester.view.physicalSize = const Size(390 * 3, 2400 * 3);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(MaterialApp(
      theme: QsTheme.light(),
      home: Directionality(
        textDirection: TextDirection.rtl,
        child: QuizResultView(
          quiz: _keylessQuiz(),
          answers: ['أ', 'ب', null, 'أ'],
          // q1 right, q2 wrong, q4 nothing settled it.
          verdicts: {0: true, 1: false},
          essayQuestions: {2},
          result: const {'score': 1, 'total_questions': 4},
          onExit: () {},
        ),
      ),
    ));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.text('مراجعة الإجابات'));
    await tester.pump(const Duration(milliseconds: 400));
    await _scrollToEnd(tester);

    expect(find.text('إجابة صحيحة', skipOffstage: false), findsOneWidget);
    expect(find.text('إجابة غير صحيحة', skipOffstage: false), findsOneWidget);
    expect(find.text('في انتظار التصحيح', skipOffstage: false), findsOneWidget);
    expect(find.text('مش متأكدين من الإجابة', skipOffstage: false), findsOneWidget);

    // Nothing was turned into a wrong answer that the server never called wrong.
    expect(find.text('إجابة غير صحيحة', skipOffstage: false), findsOneWidget);
  });

  testWidgets('a wrong answer in the report shows the right one it was given',
      (tester) async {
    tester.view.physicalSize = const Size(390 * 3, 2400 * 3);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(MaterialApp(
      theme: QsTheme.light(),
      home: Directionality(
        textDirection: TextDirection.rtl,
        child: QuizResultView(
          quiz: _keylessQuiz(),
          answers: ['أ', 'ب', null, null],
          // q2 was answered wrong; the server sent the right option with it.
          verdicts: {1: false},
          reveals: {
            1: const QuizAnswerCheck(
              correct: false,
              correctIndex: 2,
              correctAnswer: 'ج',
              explanation: 'الشرح اللي رجع مع التحقق.',
            ),
          },
          essayQuestions: {2},
          result: const {'score': 0, 'total_questions': 4},
          onExit: () {},
        ),
      ),
    ));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.text('مراجعة الإجابات'));
    await tester.pump(const Duration(milliseconds: 400));
    await _scrollToEnd(tester);

    expect(find.textContaining('الإجابة الصحيحة: ج'), findsOneWidget);
    expect(find.text('الشرح اللي رجع مع التحقق.'), findsOneWidget);
  });

  testWidgets('an essay never reads as unanswered', (tester) async {
    tester.view.physicalSize = const Size(390 * 3, 2000 * 3);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(MaterialApp(
      theme: QsTheme.light(),
      home: Directionality(
        textDirection: TextDirection.rtl,
        child: QuizResultView(
          quiz: _keylessQuiz(),
          answers: [null, null, 'كتبت فقرة', null],
          verdicts: const {},
          essayQuestions: {2},
          result: const {'score': 0, 'total_questions': 4},
          onExit: () {},
        ),
      ),
    ));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.text('مراجعة الإجابات'));
    await tester.pump(const Duration(milliseconds: 400));
    await _scrollToEnd(tester);

    expect(find.text('في انتظار التصحيح', skipOffstage: false), findsOneWidget);
    expect(find.text('إجابة غير صحيحة', skipOffstage: false), findsNothing);
    expect(find.text('مش متأكدين من الإجابة', skipOffstage: false), findsNWidgets(3));
  });

  test('the review payload reads the site\'s own shape', () {
    final review = QuizReviewModel.fromMap({
      'quiz_id': 'quiz-1',
      'quiz_title': 'اختبار',
      'questions': [
        {'question_id': 'q1', 'position': 1, 'type': 'mcq', 'correct_index': 2, 'correct_answer': 'ج', 'explanation': ''},
        {'question_id': 'q2', 'position': 2, 'type': 'essay', 'correct_index': -1, 'correct_answer': null, 'explanation': ''},
      ],
    });
    expect(review.items, hasLength(2));
    expect(review.items.first.keyIndex, 2);
    expect(review.items.first.isEssay, isFalse);
    expect(review.items.last.isEssay, isTrue);
    expect(review.items.last.keyIndex, isNull,
        reason: 'an essay has no option key, and -1 must not become option 0');
  });
}
