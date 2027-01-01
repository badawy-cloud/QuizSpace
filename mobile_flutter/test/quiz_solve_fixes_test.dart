// Solve/results audit fixes (2027-01-01): flashcard key gate, offline
// denominator, blank-essay pending, essays_stored resubmit door, score
// parsing, share percent clamp, essay field after expiry, cards-mode
// expiry trap, unanswered review reveal.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quizspace_mobile/design/qs_tokens.dart';
import 'package:quizspace_mobile/models/quiz_models.dart';
import 'package:quizspace_mobile/screens/quiz_solve_screen.dart';

QuizDetailModel _quiz({
  bool withKey = true,
  bool essay = false,
  int objective = 2,
}) =>
    QuizDetailModel.fromMap({
      'id': 'quiz-fixes',
      'title': 'اختبار الإصلاحات',
      'description': '',
      'category': 'عام',
      'time_limit': 5,
      'creator_name': 'Quiz Space',
      'total_plays': 0,
      'avg_rating': 0,
      'questions': [
        for (var i = 0; i < objective; i++)
          {
            'question': 'سؤال ${i + 1}؟',
            'options': ['صح $i', 'غلط $i'],
            if (withKey) 'correctIndex': 0,
            if (withKey) 'correctAnswer': 'صح $i',
            if (withKey) 'explanation': 'شرح $i',
          },
        if (essay)
          {
            'question': 'اكتب رأيك',
            'type': 'essay',
            'options': <String>[],
          },
      ],
    });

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

Widget _solve({
  required QuizDetailModel quiz,
  List<String?> answers = const [null, null],
  Map<int, bool> verdicts = const {},
  int page = 0,
  bool timeExpired = false,
}) =>
    QuizSolveView(
      quiz: quiz,
      page: page,
      answers: answers,
      verdicts: verdicts,
      checking: const {},
      remainingSeconds: timeExpired ? 0 : 240,
      timeExpired: timeExpired,
      onSelect: (_) {},
      onEssayChanged: (_, __) {},
      onNext: () async {},
      onPrevious: () {},
      onExit: () {},
    );

void main() {
  testWidgets('flashcard does not print the pack key before answering',
      (tester) async {
    _phone(tester);
    await tester.pumpWidget(_app(_solve(quiz: _quiz())));
    await tester.pumpAndSettle();
    await tester.tap(find.text('كروت'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('اقلب الإجابة'));
    await tester.pumpAndSettle();
    expect(find.text('الإجابة بعد التسليم'), findsOneWidget);
    expect(find.text('الإجابة الصحيحة'), findsNothing);
    expect(find.textContaining('شرح 0'), findsNothing);
  });

  testWidgets('flashcard reveals after the question was answered',
      (tester) async {
    _phone(tester);
    await tester.pumpWidget(_app(_solve(
      quiz: _quiz(),
      answers: const ['غلط 0', null],
      verdicts: const {0: false},
    )));
    await tester.pumpAndSettle();
    await tester.tap(find.text('كروت'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('اقلب الإجابة'));
    await tester.pumpAndSettle();
    expect(find.text('الإجابة الصحيحة'), findsOneWidget);
    expect(find.text('صح 0'), findsOneWidget);
  });

  testWidgets('cards mode expiry lands on the submit retry, not a trap',
      (tester) async {
    _phone(tester);
    final quiz = _quiz();
    await tester.pumpWidget(_app(_solve(quiz: quiz)));
    await tester.pumpAndSettle();
    await tester.tap(find.text('كروت'));
    await tester.pumpAndSettle();
    expect(find.text('إنهاء وحفظ'), findsNothing);
    await tester.pumpWidget(_app(_solve(quiz: quiz, timeExpired: true)));
    await tester.pumpAndSettle();
    expect(find.text('إنهاء وحفظ'), findsOneWidget);
  });

  testWidgets('essay field is disabled after expiry', (tester) async {
    _phone(tester);
    final quiz = _quiz(essay: true, objective: 1);
    await tester.pumpWidget(_app(_solve(
      quiz: quiz,
      answers: const ['صح 0', 'كتبت حاجة'],
      page: 1,
      timeExpired: true,
    )));
    await tester.pumpAndSettle();
    final field = tester.widget<TextField>(find.byType(TextField));
    expect(field.enabled, isFalse);
    expect(find.textContaining('الوقت خلص'), findsOneWidget);
  });

  testWidgets('blank essay is not pending grading forever', (tester) async {
    _phone(tester);
    await tester.pumpWidget(_app(QuizResultView(
      quiz: _quiz(essay: true),
      answers: const ['صح 0', 'صح 1', null],
      verdicts: const {0: true, 1: true},
      essayQuestions: const {2},
      result: const {'score': 2, 'total_questions': 3},
      onExit: () {},
    )));
    await tester.pump(const Duration(milliseconds: 700));
    expect(find.text('بانتظار التصحيح'), findsNothing);
    expect(find.text('أكملت الاختبار'), findsOneWidget);
  });

  testWidgets('offline denominator does not subtract essays twice',
      (tester) async {
    _phone(tester);
    // 8 objective + 2 essays; the queued offline result already reports
    // the objective total (8), so the panel must read «8 من أصل 8» in
    // the objective part, never «من أصل 6».
    final quiz = QuizDetailModel.fromMap({
      'id': 'quiz-offline',
      'title': 'أوفلاين',
      'description': '',
      'category': 'عام',
      'time_limit': 0,
      'creator_name': 'Quiz Space',
      'total_plays': 0,
      'avg_rating': 0,
      'questions': [
        for (var i = 0; i < 8; i++)
          {
            'question': 'سؤال $i؟',
            'options': ['صح $i', 'غلط $i'],
            'correctIndex': 0,
            'correctAnswer': 'صح $i',
          },
        {'question': 'مقالي 1', 'type': 'essay', 'options': <String>[]},
        {'question': 'مقالي 2', 'type': 'essay', 'options': <String>[]},
      ],
    });
    await tester.pumpWidget(_app(QuizResultView(
      quiz: quiz,
      answers: [
        for (var i = 0; i < 8; i++) 'صح $i',
        'إجابة مقالية',
        'إجابة تانية',
      ],
      verdicts: const {},
      essayQuestions: const {8, 9},
      result: const {
        'score': 8,
        'total_questions': 8,
        'queued_offline': true,
      },
      onExit: () {},
    )));
    await tester.pump(const Duration(milliseconds: 700));
    expect(find.textContaining('من أصل 8 صحيح'), findsOneWidget);
    expect(find.textContaining('من أصل 6'), findsNothing);
  });

  testWidgets("score '7.0' parses as seven, not zero", (tester) async {
    _phone(tester);
    await tester.pumpWidget(_app(QuizResultView(
      quiz: _quiz(objective: 10),
      answers: List<String?>.filled(10, 'صح 0'),
      verdicts: const {},
      result: const {'score': '7.0', 'total_questions': '10.0'},
      onExit: () {},
    )));
    await tester.pump(const Duration(milliseconds: 700));
    expect(find.textContaining('7 من أصل 10 صحيح'), findsWidgets);
  });

  testWidgets('essays_not_stored keeps a working resubmit door',
      (tester) async {
    _phone(tester);
    var resubmits = 0;
    await tester.pumpWidget(_app(QuizResultView(
      quiz: _quiz(essay: true),
      answers: const ['صح 0', 'صح 1', 'إجابة مقالية'],
      verdicts: const {0: true, 1: true},
      essayQuestions: const {2},
      result: const {
        'score': 2,
        'total_questions': 3,
        'essays_stored': false,
      },
      essaysNotStored: true,
      onResubmitEssays: () async => resubmits++,
      onExit: () {},
    )));
    await tester.pump(const Duration(milliseconds: 700));
    expect(find.text('ابعت الإجابة المقالية تاني'), findsOneWidget);
    await tester.tap(find.text('ابعت الإجابة المقالية تاني'));
    await tester.pumpAndSettle();
    expect(resubmits, 1);
  });

  testWidgets('unanswered review shows the correct answer', (tester) async {
    _phone(tester);
    await tester.pumpWidget(_app(QuizResultView(
      quiz: _quiz(withKey: false),
      answers: const [null, 'صح 1'],
      verdicts: const {1: true},
      reveals: const {
        0: QuizAnswerCheck(
          correct: false,
          correctIndex: 0,
          correctAnswer: 'صح 0',
          explanation: 'شرح 0',
        ),
      },
      result: const {'score': 1, 'total_questions': 2},
      onExit: () {},
    )));
    await tester.pump(const Duration(milliseconds: 700));
    await tester.tap(find.text('مراجعة الإجابات'));
    await tester.pumpAndSettle();
    expect(find.text('مفيش إجابة'), findsOneWidget);
    expect(find.textContaining('الإجابة الصحيحة: صح 0'), findsOneWidget);
  });

  test('share percent clamps to 0-100', () {
    expect(
      resultShareText(
        quizTitle: 'اختبار',
        score: 15,
        total: 10,
        pendingEssay: false,
      ),
      contains('(100%)'),
    );
    expect(
      resultShareText(
        quizTitle: 'اختبار',
        score: -3,
        total: 10,
        pendingEssay: false,
      ),
      contains('(0%)'),
    );
  });

  test('printable copy does not call a blank essay pending', () {
    final html = printableResultHtml(
      quiz: _quiz(essay: true),
      answers: const ['صح 0', 'صح 1', null],
      verdicts: const {0: true, 1: true},
      correctAnswers: const {},
      essayQuestions: const {2},
      score: 2,
      total: 3,
    );
    expect(html, contains('مفيش إجابة مكتوبة'));
    expect(html, isNot(contains('في انتظار التصحيح')));
  });
}
