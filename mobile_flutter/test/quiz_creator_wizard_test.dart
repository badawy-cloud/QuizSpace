// The creator wizard: four steps (الأساسيات، الأسئلة، الإعدادات،
// المراجعة والنشر) over the same form the one-page creator held.
// Navigation is guarded per step in words, state survives going back
// and forth, and publish still refuses an incomplete quiz by sending
// the maker to the step that owns the gap.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quizspace_mobile/design/qs_tokens.dart';
import 'package:quizspace_mobile/design/qs_widgets.dart';
import 'package:quizspace_mobile/screens/quiz_creator_screen.dart';
import 'package:quizspace_mobile/services/creator_draft_store.dart';
import 'package:quizspace_mobile/services/mobile_ai_service.dart';
import 'package:quizspace_mobile/widgets/ai_depth_widgets.dart';

class _FakeGenerator implements QuizAiGenerator {
  @override
  Future<GeneratedQuizResult> generateFromTopic({
    required String topic,
    required int count,
    String difficulty = '',
    String language = '',
    Set<String> types = const {'mcq', 'tf', 'essay'},
    void Function(int done, int total)? onProgress,
  }) async =>
      const GeneratedQuizResult(title: '', description: '', questions: []);

  @override
  Future<GeneratedQuizResult> generateFromPastedText({
    required String text,
    required int count,
    Set<String> types = const {'mcq', 'tf', 'essay'},
    void Function(int done, int total)? onProgress,
  }) async =>
      const GeneratedQuizResult(title: '', description: '', questions: []);
}

class _Harness {
  _Harness({List<QuizQuestionDraft>? questions})
      : questions = questions ?? [QuizQuestionDraft()];

  final title = TextEditingController();
  final description = TextEditingController();
  final category = TextEditingController(text: 'عام');
  final timeLimit = TextEditingController(text: '0');
  final List<QuizQuestionDraft> questions;
  var saves = 0;
  var essayGradingMode = 'manual';

  Widget app({
    bool withAi = false,
    bool withExtras = false,
    bool reduceMotion = false,
    bool dark = false,
  }) {
    return MaterialApp(
      theme: dark ? QsTheme.dark() : QsTheme.light(),
      locale: const Locale('ar'),
      builder: (context, child) => Directionality(
        textDirection: TextDirection.rtl,
        child: MediaQuery(
          data:
              MediaQuery.of(context).copyWith(disableAnimations: reduceMotion),
          child: child ?? const SizedBox.shrink(),
        ),
      ),
      home: Scaffold(
        body: StatefulBuilder(
          builder: (context, setState) => QuizCreatorForm(
            formKey: GlobalKey<FormState>(),
            titleController: title,
            descriptionController: description,
            categoryController: category,
            timeLimitController: timeLimit,
            essayGradingMode: essayGradingMode,
            onEssayGradingModeChanged: (mode) =>
                setState(() => essayGradingMode = mode),
            onPickCover: withExtras ? () async {} : null,
            onToggleAiTitle: withExtras ? () {} : null,
            restorableDraft: withExtras
                ? CreatorDraft(
                    title: 'مسودة قديمة',
                    description: '',
                    category: 'عام',
                    timeLimit: 0,
                    essayGradingMode: 'manual',
                    coverUrl: '',
                    questions: const [],
                    savedAt: DateTime(2026, 12, 13),
                  )
                : null,
            onRestoreDraft: () {},
            onDiscardDraft: () async {},
            questions: questions,
            saving: false,
            error: null,
            aiGenerator: withAi ? _FakeGenerator() : null,
            onAiGenerated: withAi ? (_, __) {} : null,
            onAttach: () async {},
            onAddQuestion: () =>
                setState(() => questions.add(QuizQuestionDraft())),
            onAddEssayQuestion: () =>
                setState(() => questions.add(QuizQuestionDraft(type: 'essay'))),
            onRemoveQuestion: (index) =>
                setState(() => questions.removeAt(index).dispose()),
            onSave: () async => saves++,
          ),
        ),
      ),
    );
  }

  void dispose() {
    title.dispose();
    description.dispose();
    category.dispose();
    timeLimit.dispose();
    for (final question in questions) {
      question.dispose();
    }
  }
}

Future<void> _pump(WidgetTester tester, Widget app,
    {Size size = const Size(390, 844)}) async {
  tester.view.physicalSize = Size(size.width * 2, size.height * 2);
  tester.view.devicePixelRatio = 2;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(app);
  await tester.pumpAndSettle();
}

/// The current step's vertical list — not the header's horizontal
/// summary-chip row, which is the first Scrollable in the tree now.
Finder _stepScrollable() => find
    .byWidgetPredicate((widget) =>
        widget is Scrollable && widget.axisDirection == AxisDirection.down)
    .first;

Future<void> _tap(WidgetTester tester, String label) async {
  await tester.tap(find.text(label));
  await tester.pumpAndSettle();
}

Future<void> _completeFirstQuestion(WidgetTester tester) async {
  // The question card sits below the fold on a phone, and the step is a lazy
  // list: its fields are not built until it is scrolled to. scrollUntilVisible
  // cannot be pointed at find.byType(TextField).at(0) - the finder throws on an
  // empty match before it scrolls anything - so the step is dragged until the
  // three fields exist, which is the same thing a person does.
  for (var i = 0; i < 12 && find.byType(TextField).evaluate().length < 3; i++) {
    await tester.drag(_stepScrollable(), const Offset(0, -180));
    await tester.pumpAndSettle();
  }
  await tester.enterText(find.byType(TextField).at(0), 'إيه عاصمة مصر؟');
  await tester.enterText(find.byType(TextField).at(1), 'القاهرة');
  await tester.enterText(find.byType(TextField).at(2), 'أسوان');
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
  testWidgets('steps guard in words, preserve state, and publish from review',
      (tester) async {
    final harness = _Harness();
    addTearDown(harness.dispose);
    await _pump(tester, harness.app());

    // Step 1 of 4, labelled, and the questions are not on this page.
    expect(find.text('الأساسيات'), findsWidgets);
    await _expectStep(tester, 1);
    expect(find.text('إضافة سؤال اختيار'), findsNothing);

    // No title yet: التالي refuses in words and stays put.
    await _tap(tester, 'التالي');
    expect(find.textContaining('اكتب اسمًا واضحًا للاختبار الأول'),
        findsOneWidget);
    // The two full-width file doors stand over the name field now, so it
    // is scrolled to like a person would.
    await tester.scrollUntilVisible(find.text('اسم الاختبار'), 200,
        scrollable: _stepScrollable());
    expect(find.text('اسم الاختبار'), findsOneWidget);

    await tester.enterText(find.byType(TextFormField).at(0), 'اختبار العواصم');
    await tester.enterText(find.byType(TextFormField).at(1), 'عواصم عربية');
    await tester.pumpAndSettle();
    await _tap(tester, 'التالي');
    await _expectStep(tester, 2);
    expect(find.text('الأسئلة من ملف'), findsOneWidget);
    expect(find.text('استخراج الأسئلة الموجودة'), findsWidgets);
    expect(find.text('توليد أسئلة جديدة من ملف'), findsWidgets);

    // No complete question yet: refused here too.
    await _tap(tester, 'التالي');
    expect(
        find.textContaining('سؤالًا مكتملًا واحدًا على الأقل'), findsOneWidget);

    // Back keeps everything typed; forward again keeps it too.
    await _tap(tester, 'السابق');
    expect(find.text('اختبار العواصم'), findsOneWidget);
    expect(find.text('عواصم عربية'), findsOneWidget);
    await _tap(tester, 'التالي');

    await _completeFirstQuestion(tester);
    await _tap(tester, 'التالي');
    await _expectStep(tester, 3);
    expect(find.text('التصنيف'), findsOneWidget);
    expect(find.text('تصحيح الأسئلة المقالية'), findsOneWidget);

    // An out-of-range time limit blocks the settings step.
    await tester.enterText(find.byType(TextFormField).at(1), '9999');
    await tester.pumpAndSettle();
    await _tap(tester, 'التالي');
    expect(find.textContaining('الحد الزمني بالدقائق من 0'), findsOneWidget);
    await tester.enterText(find.byType(TextFormField).at(1), '30');
    await tester.pumpAndSettle();
    await _tap(tester, 'التالي');

    // Review summarises the whole quiz; publish lives in the nav bar.
    await _expectStep(tester, 4);
    expect(find.text('اختبار العواصم'), findsOneWidget);
    expect(find.textContaining('1 مكتمل من 1 سؤال'), findsOneWidget);
    // The review's own line and the summary chip both carry it now.
    expect(find.text('30 دقيقة'), findsWidgets);
    // The review step builds lazily: the summary card is below the fold until
    // it is scrolled to.
    await tester.scrollUntilVisible(find.text('كل الأسئلة مكتملة'), 200,
        scrollable: _stepScrollable());
    expect(find.text('كل الأسئلة مكتملة'), findsOneWidget);
    await _tap(tester, 'حفظ ونشر الاختبار');
    expect(harness.saves, 1);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
      'an incomplete extra question is named at review and blocks '
      'publish back to the questions step', (tester) async {
    final complete = QuizQuestionDraft()
      ..question.text = 'إيه عاصمة مصر؟'
      ..options[0].text = 'القاهرة'
      ..options[1].text = 'أسوان';
    final harness = _Harness(questions: [complete, QuizQuestionDraft()]);
    harness.title.text = 'اختبار العواصم';
    addTearDown(harness.dispose);
    await _pump(tester, harness.app());

    await _tap(tester, 'التالي');
    await _tap(tester, 'التالي');
    await _tap(tester, 'التالي');
    expect(find.textContaining('لسه فيه 1 سؤال ناقص'), findsOneWidget);

    await _tap(tester, 'حفظ ونشر الاختبار');
    expect(harness.saves, 0);
    await _expectStep(tester, 2);
    expect(find.textContaining('لسه فيه أسئلة ناقصة'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('the AI panel keeps its own state across steps', (tester) async {
    final harness = _Harness();
    harness.title.text = 'اختبار الأحياء';
    addTearDown(harness.dispose);
    await _pump(tester, harness.app(withAi: true));

    await _tap(tester, 'التالي');
    expect(find.byType(CreatorAiPanel), findsOneWidget);
    final topicField = find.descendant(
      of: find.byType(CreatorAiPanel),
      matching: find.byType(TextField),
    );
    await tester.enterText(topicField.first, 'الخلية ووظائفها');
    await tester.pumpAndSettle();

    await _tap(tester, 'السابق');
    await _tap(tester, 'التالي');
    expect(find.text('الخلية ووظائفها'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
      'every old control still has a step: draft, cover, suggest, '
      'essay add, grading chips', (tester) async {
    final harness = _Harness();
    harness.title.text = 'اختبار التشريح';
    addTearDown(harness.dispose);
    await _pump(tester, harness.app(withExtras: true));

    expect(find.text('فيه مسودة محفوظة على الجهاز'), findsOneWidget);
    await tester.scrollUntilVisible(
        find.text('ولّد الاسم بالذكاء الاصطناعي'), 200,
        scrollable: _stepScrollable());
    expect(find.text('ولّد الاسم بالذكاء الاصطناعي'), findsOneWidget);
    await tester.scrollUntilVisible(find.text('اختر صورة غلاف'), 200,
        scrollable: _stepScrollable());
    expect(find.text('اختر صورة غلاف'), findsOneWidget);

    await _tap(tester, 'التالي');
    await tester.scrollUntilVisible(find.text('إضافة سؤال مقالي'), 300,
        scrollable: _stepScrollable());
    expect(find.text('إضافة سؤال اختيار'), findsOneWidget);
    expect(find.text('إضافة سؤال مقالي'), findsOneWidget);

    await _completeFirstQuestionAtTop(tester);
    await _tap(tester, 'التالي');
    expect(find.text('يدوي من المنشئ'), findsOneWidget);
    expect(find.text('فوري بالذكاء الاصطناعي'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
      'header names the step and its purpose, summary chips track the '
      'quiz, and no second progress bar stacks under the segments',
      (tester) async {
    final harness = _Harness();
    addTearDown(harness.dispose);
    await _pump(tester, harness.app(withExtras: true));

    // One header: step title, purpose, step count, compact segments.
    expect(find.text('أساسيات الاختبار'), findsOneWidget);
    // The step's one line of guidance, in the copy the compact head uses
    // now (main, 2026-12-27).
    expect(find.textContaining('اسم واضح ووصف قصير'), findsOneWidget);
    await _expectStep(tester, 1);
    expect(find.byType(QsProgressBar), findsNothing);
    // The old in-step hero is gone; sections carry the grouping instead.
    expect(find.text('استوديو صياغة الأسئلة والاختبارات'), findsNothing);

    // Summary chips start honest and update live as fields fill.
    expect(find.text('الاسم ناقص'), findsOneWidget);
    expect(find.text('الأسئلة 0/1'), findsOneWidget);
    expect(find.text('مفتوح'), findsOneWidget);
    // The file card and the draft card stand over the basics section now,
    // so it is scrolled to the way a person reaches it.
    await tester.scrollUntilVisible(find.text('بيانات الاختبار'), 200,
        scrollable: _stepScrollable());
    expect(find.text('بيانات الاختبار'), findsOneWidget);
    await tester.enterText(find.byType(TextFormField).at(0), 'اختبار العواصم');
    await tester.pumpAndSettle();
    expect(find.text('الاسم ✓'), findsOneWidget);

    await _tap(tester, 'التالي');
    expect(find.text('أسئلة الاختبار'), findsOneWidget);
    expect(find.text('إضافة الأسئلة'), findsOneWidget);
    // The file card above the list carries a line about how long the file is
    // kept, so the list header can start just below the fold.
    await tester.scrollUntilVisible(find.text('قائمة الأسئلة'), 120,
        scrollable: _stepScrollable());
    expect(find.text('قائمة الأسئلة'), findsOneWidget);
    await tester.scrollUntilVisible(find.text('نوع السؤال'), 200,
        scrollable: _stepScrollable());
    expect(find.text('ناقص'), findsOneWidget);
    await _completeFirstQuestionAtTop(tester);
    expect(find.text('الأسئلة 1/1'), findsOneWidget);
    expect(find.text('مكتمل'), findsOneWidget);

    await _tap(tester, 'التالي');
    expect(find.text('إعدادات الاختبار'), findsOneWidget);
    expect(find.text('التصنيف والوقت'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('dark theme at phone width lays out every step cleanly',
      (tester) async {
    final harness = _Harness();
    harness.title.text = 'اختبار ليلي طويل الاسم شوية عشان يختبر العرض';
    harness.questions.first
      ..question.text = 'سؤال؟'
      ..options[0].text = 'أ'
      ..options[1].text = 'ب';
    addTearDown(harness.dispose);
    await _pump(tester, harness.app(withExtras: true, dark: true));

    expect(find.text('أساسيات الاختبار'), findsOneWidget);
    await _tap(tester, 'التالي');
    expect(find.text('أسئلة الاختبار'), findsOneWidget);
    await _tap(tester, 'التالي');
    expect(find.text('تصحيح الأسئلة المقالية'), findsOneWidget);
    await _tap(tester, 'التالي');
    expect(find.text('المراجعة والنشر'), findsOneWidget);
    expect(find.text('ملخص الاختبار'), findsOneWidget);
    // The review's last card is below the fold on a phone and the step builds
    // lazily, so it has to be scrolled to before it exists.
    await tester.scrollUntilVisible(find.text('قبل النشر'), 200,
        scrollable: _stepScrollable());
    expect(find.text('قبل النشر'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
      'every step keeps its last control clear of the bar on a short phone',
      (tester) async {
    // 667 is the shortest phone this app is expected on in numbers. The
    // floating bar stands over the page, so each step's list has to reserve
    // the bar's clearance at its foot or the last control comes to rest
    // under the glass (main, 2026-12-27 07:16).
    final harness = _Harness();
    harness.title.text = 'اختبار قصير';
    harness.questions.first
      ..question.text = 'سؤال؟'
      ..options[0].text = 'أ'
      ..options[1].text = 'ب';
    addTearDown(harness.dispose);
    await _pump(tester, harness.app(withExtras: true),
        size: const Size(390, 667));

    const steps = [
      'أساسيات الاختبار',
      'أسئلة الاختبار',
      'تصحيح الأسئلة المقالية',
      'المراجعة والنشر',
    ];
    for (var i = 0; i < steps.length; i++) {
      expect(find.text(steps[i]), findsOneWidget);
      final list = tester.widget<ListView>(
        find
            .ancestor(of: _stepScrollable(), matching: find.byType(ListView))
            .first,
      );
      final padding = list.padding as EdgeInsets?;
      expect(padding?.bottom ?? 0, greaterThanOrEqualTo(140),
          reason: 'step ${i + 1} does not reserve the bar clearance');
      expect(tester.takeException(), isNull);
      if (i < steps.length - 1) await _tap(tester, 'التالي');
    }
  });

  testWidgets('reduced motion still navigates every step', (tester) async {
    final harness = _Harness();
    harness.title.text = 'اختبار هادي';
    harness.questions.first
      ..question.text = 'سؤال؟'
      ..options[0].text = 'أ'
      ..options[1].text = 'ب';
    addTearDown(harness.dispose);
    await _pump(tester, harness.app(reduceMotion: true));

    await _tap(tester, 'التالي');
    await _tap(tester, 'التالي');
    await _tap(tester, 'التالي');
    expect(find.text('حفظ ونشر الاختبار'), findsOneWidget);
    await _tap(tester, 'السابق');
    await _expectStep(tester, 3);
    expect(tester.takeException(), isNull);
  });
}

/// The question card sits below the extraction card; scroll back to it
/// and complete it through its controllers' fields.
Future<void> _completeFirstQuestionAtTop(WidgetTester tester) async {
  await tester.scrollUntilVisible(find.text('نص السؤال'), -300,
      scrollable: _stepScrollable());
  await tester.pumpAndSettle();
  await _completeFirstQuestion(tester);
}
