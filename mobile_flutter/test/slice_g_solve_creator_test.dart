// Slice G: «كروت» flashcards, the honest review label, and the creator's
// step progress / extraction states.
//
// Flashcards are study only: flipping and paging must never record an
// answer or ask for a verdict, and the back may only print an answer the
// device honestly holds (the server strips the key before an attempt).
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quizspace_mobile/design/qs_tokens.dart';
import 'package:quizspace_mobile/design/qs_widgets.dart';
import 'package:quizspace_mobile/models/quiz_models.dart';
import 'package:quizspace_mobile/screens/quiz_creator_screen.dart';
import 'package:quizspace_mobile/screens/quiz_solve_screen.dart';

QuizDetailModel _quiz({bool withKey = true}) => QuizDetailModel.fromMap({
      'id': 'quiz-g',
      'title': 'اختبار العواصم',
      'description': '',
      'category': 'جغرافيا',
      'time_limit': 5,
      'creator_name': 'Quiz Space',
      'total_plays': 0,
      'avg_rating': 0,
      'questions': [
        {
          'question': 'إيه عاصمة مصر؟',
          'options': ['القاهرة', 'الإسكندرية', 'أسوان'],
          if (withKey) 'correctIndex': 0,
          if (withKey) 'correctAnswer': 'القاهرة',
          if (withKey) 'explanation': 'القاهرة هي العاصمة وأكبر مدينة في مصر.',
        },
        {
          'question': 'إيه عاصمة فرنسا؟',
          'options': ['لندن', 'باريس', 'روما'],
          if (withKey) 'correctIndex': 1,
          if (withKey) 'correctAnswer': 'باريس',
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

Future<void> _openSolve(
  WidgetTester tester, {
  required QuizDetailModel quiz,
  List<String?> answers = const [null, null],
  Map<int, bool> verdicts = const {},
  required void Function(String) onSelect,
}) async {
  tester.view.physicalSize = const Size(390 * 2, 844 * 2);
  tester.view.devicePixelRatio = 2;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(_app(QuizSolveView(
    quiz: quiz,
    page: 0,
    answers: answers,
    verdicts: verdicts,
    checking: const {},
    remainingSeconds: 240,
    onSelect: onSelect,
    onNext: () async {},
    onPrevious: () {},
    onExit: () {},
  )));
  await tester.pumpAndSettle();
}

/// The wizard's step counter is a semantics label now; the visible ribbon
/// names the step instead (main, 2026-12-27). This reads the label with the
/// semantics tree switched on for the length of the check.
Future<void> _expectStep(WidgetTester tester, int step) async {
  final semantics = tester.ensureSemantics();
  expect(find.bySemanticsLabel(RegExp('الخطوة $step من 4')), findsWidgets);
  semantics.dispose();
}

void main() {
  testWidgets(
      'flashcards flip to the answer, page both ways, and score nothing',
      (tester) async {
    var selects = 0;
    final answers = <String?>[null, null];
    await _openSolve(tester,
        quiz: _quiz(), answers: answers, onSelect: (_) => selects++);

    // «حل» is the honest default; «كروت» opens the deck at the same question.
    await tester.tap(find.text('كروت'));
    await tester.pumpAndSettle();
    expect(find.text('إيه عاصمة مصر؟'), findsOneWidget);
    expect(find.text('وضع مذاكرة — مش بيتحسب'), findsOneWidget);

    // Flip: the back prints the answer and its explanation.
    await tester.tap(find.text('اقلب الإجابة'));
    await tester.pumpAndSettle();
    expect(find.text('الإجابة الصحيحة'), findsOneWidget);
    expect(find.text('القاهرة'), findsOneWidget);
    expect(find.textContaining('أكبر مدينة'), findsOneWidget);

    // Next card arrives face-up; previous returns to the first question.
    await tester.tap(find.text('التالي'));
    await tester.pumpAndSettle();
    expect(find.text('إيه عاصمة فرنسا؟'), findsOneWidget);
    expect(find.text('الإجابة الصحيحة'), findsNothing);
    await tester.tap(find.text('السابق'));
    await tester.pumpAndSettle();
    expect(find.text('إيه عاصمة مصر؟'), findsOneWidget);

    // A leftward swipe also moves to the next card in RTL.
    await tester.fling(find.text('إيه عاصمة مصر؟'), const Offset(-320, 0), 900);
    await tester.pumpAndSettle();
    expect(find.text('إيه عاصمة فرنسا؟'), findsOneWidget);

    // Studying recorded nothing.
    expect(selects, 0);
    expect(answers, [null, null]);
    expect(tester.takeException(), isNull);
  });

  testWidgets('flashcard back stays locked when the key is not on the device',
      (tester) async {
    await _openSolve(tester, quiz: _quiz(withKey: false), onSelect: (_) {});
    await tester.tap(find.text('كروت'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('اقلب الإجابة'));
    await tester.pumpAndSettle();
    expect(find.text('الإجابة بعد التسليم'), findsOneWidget);
    expect(find.text('الإجابة تظهر بعد ما تسلّم الاختبار'), findsOneWidget);
    expect(find.text('الإجابة الصحيحة'), findsNothing);
  });

  testWidgets('a pick already marked correct is the revealed answer',
      (tester) async {
    await _openSolve(
      tester,
      quiz: _quiz(withKey: false),
      answers: const ['القاهرة', null],
      verdicts: const {0: true},
      onSelect: (_) {},
    );
    await tester.tap(find.text('كروت'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('اقلب الإجابة'));
    await tester.pumpAndSettle();
    expect(find.text('الإجابة الصحيحة'), findsOneWidget);
    expect(find.text('القاهرة'), findsOneWidget);
  });

  testWidgets('result review is labelled as review only, and opens read-only',
      (tester) async {
    tester.view.physicalSize = const Size(390 * 2, 844 * 2);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(_app(QuizResultView(
      quiz: _quiz(),
      answers: const ['القاهرة', 'لندن'],
      verdicts: const {0: true, 1: false},
      result: const {'score': 1, 'total_questions': 2},
      onExit: () {},
    )));
    await tester.pump(const Duration(milliseconds: 700));
    expect(find.text('مراجعة الإجابات'), findsOneWidget);
    expect(find.textContaining('وتعديلها'), findsNothing);
    expect(find.byType(QsStamp), findsOneWidget);
    expect(find.byType(QsOdometer), findsWidgets);

    await tester.ensureVisible(find.text('مراجعة الإجابات'));
    await tester.pump(const Duration(milliseconds: 200));
    await tester.tap(find.text('مراجعة الإجابات'));
    await tester.pumpAndSettle();
    expect(find.text('إخفاء مراجعة الإجابات'), findsOneWidget);
    await tester.scrollUntilVisible(find.text('التقرير المفصل للإجابات'), 300);
    expect(find.text('التقرير المفصل للإجابات'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('creator wizard steps follow what is actually typed',
      (tester) async {
    tester.view.physicalSize = const Size(390 * 2, 844 * 2);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final title = TextEditingController();
    final description = TextEditingController();
    final category = TextEditingController(text: 'عام');
    final question = QuizQuestionDraft();
    addTearDown(() {
      title.dispose();
      description.dispose();
      category.dispose();
      question.dispose();
    });
    await tester.pumpWidget(_app(Scaffold(
      body: QuizCreatorForm(
        formKey: GlobalKey<FormState>(),
        titleController: title,
        descriptionController: description,
        categoryController: category,
        questions: [question],
        saving: false,
        error: null,
        onAddQuestion: () {},
        onRemoveQuestion: (_) {},
        onSave: () async {},
      ),
    )));
    await tester.pumpAndSettle();
    // The wizard opens on الأساسيات; التالي refuses without a title.
    await _expectStep(tester, 1);
    await tester.tap(find.text('التالي'));
    await tester.pumpAndSettle();
    expect(find.textContaining('اكتب اسمًا واضحًا'), findsOneWidget);
    await _expectStep(tester, 1);

    title.text = 'اختبار العواصم';
    await tester.pumpAndSettle();
    await tester.tap(find.text('التالي'));
    await tester.pumpAndSettle();
    await _expectStep(tester, 2);

    question.question.text = 'إيه عاصمة مصر؟';
    question.options[0].text = 'القاهرة';
    question.options[1].text = 'أسوان';
    await tester.pumpAndSettle();
    await tester.tap(find.text('التالي'));
    await tester.pumpAndSettle();
    await _expectStep(tester, 3);
    await tester.tap(find.text('التالي'));
    await tester.pumpAndSettle();
    await _expectStep(tester, 4);
    expect(find.text('حفظ ونشر الاختبار'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
      'creator extraction shows skeleton progress and an error next step',
      (tester) async {
    tester.view.physicalSize = const Size(390 * 2, 844 * 2);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final title = TextEditingController(text: 'اختبار');
    final description = TextEditingController();
    final category = TextEditingController(text: 'عام');
    final question = QuizQuestionDraft();
    addTearDown(() {
      title.dispose();
      description.dispose();
      category.dispose();
      question.dispose();
    });
    await tester.pumpWidget(_app(Scaffold(
      body: QuizCreatorForm(
        formKey: GlobalKey<FormState>(),
        titleController: title,
        descriptionController: description,
        categoryController: category,
        questions: [question],
        saving: false,
        error: 'تعذر استخراج الأسئلة من الملف. حاول مرة أخرى.',
        extracting: true,
        uploadProgress: .45,
        extractionNote: 'بيتم رفع الملف...',
        onAttach: () async {},
        onAddQuestion: () {},
        onRemoveQuestion: (_) {},
        onSave: () async {},
      ),
    )));
    await tester.pump(const Duration(milliseconds: 400));
    // Extraction opens on the questions step, where its progress lands;
    // the error banner is pinned above the wizard nav, no scroll needed.
    expect(find.byType(QsSkeleton), findsWidgets);
    expect(find.textContaining('بيترفع الملف'), findsOneWidget);
    expect(find.textContaining('بيتم رفع الملف'), findsOneWidget);
    expect(find.textContaining('شغلك زي ما هو ما ضاعش'), findsOneWidget);
    expect(find.textContaining('تعذر استخراج الأسئلة'), findsOneWidget);
    expect(find.textContaining('اكتب الأسئلة يدويًا'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
