// Solving/results rotation, 3rd pass (1955b): remaining mock-exam and
// error-bank bugs — empty dealt paper, confirm-after-expiry resubmit,
// weakest-topic ordering, self-consistent accuracy change, empty
// smart-review card, clearing state, whitespace question text.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quizspace_mobile/design/qs_tokens.dart';
import 'package:quizspace_mobile/models/parity_depth3_models.dart';
import 'package:quizspace_mobile/models/parity_depth_models.dart';
import 'package:quizspace_mobile/screens/error_bank_screen.dart';
import 'package:quizspace_mobile/screens/mock_exam_screen.dart';

Widget _app(Widget child) => MaterialApp(
      theme: QsTheme.light(),
      builder: (context, inner) => Directionality(
        textDirection: TextDirection.rtl,
        child: inner ?? const SizedBox.shrink(),
      ),
      home: Scaffold(body: child),
    );

const _questions = [
  MockExamQuestion(
    key: 'q1',
    quizTitle: 'تشريح',
    text: 'أي عضو يفرز العصارة الصفراوية؟',
    options: ['الكبد', 'الطحال'],
  ),
  MockExamQuestion(
    key: 'q2',
    quizTitle: 'تشريح',
    text: 'الكرش هو المعدة الحقيقية.',
    options: ['صح', 'خطأ'],
  ),
];

MockExamView _mockRunning({
  required bool timeExpired,
  required VoidCallback onFinish,
}) =>
    MockExamView(
      loading: false,
      error: null,
      subjects: const [],
      allCount: 2,
      subject: '__all__',
      count: 2,
      minutes: 2,
      available: 2,
      effectiveCount: 2,
      phase: MockExamPhase.running,
      questions: _questions,
      answers: const {},
      index: 0,
      secondsLeft: timeExpired ? 0 : 90,
      starting: false,
      scoring: false,
      result: null,
      runError: null,
      timeExpired: timeExpired,
      onRetryLoad: () {},
      onPickSubject: (_) {},
      onPickCount: (_) {},
      onMinutesChanged: (_) {},
      onStart: () {},
      onAnswer: (_, __) {},
      onGoTo: (_) {},
      onFinish: onFinish,
      onReset: () {},
    );

SmartReviewData _smart({
  List<SmartReviewCard> cards = const [],
  int currentCompleted = 0,
  double currentAccuracy = 0,
  int previousCompleted = 0,
  double previousAccuracy = 0,
  double accuracyChange = 0,
}) =>
    SmartReviewData(
      cards: cards,
      windowDays: 60,
      currentCompleted: currentCompleted,
      currentAccuracy: currentAccuracy,
      previousCompleted: previousCompleted,
      previousAccuracy: previousAccuracy,
      accuracyChange: accuracyChange,
      completionChange: 0,
    );

ErrorBankView _bank({
  SmartReviewData? smart,
  bool clearing = false,
  VoidCallback? onClearResolved,
}) =>
    ErrorBankView(
      items: const [],
      smart: smart,
      smartFailed: false,
      onRefresh: () async {},
      onRetry: (_) {},
      onResolve: (_) {},
      onClearResolved: onClearResolved ?? () {},
      onOpenQuiz: (_) {},
      clearing: clearing,
    );

void main() {
  group('mock exam dealt session', () {
    test('empty paper or blank session id is not a runnable exam', () {
      expect(
        mockExamSessionUsable(const MockExamSession(
            sessionId: 's1', subject: '__all__', questions: [])),
        isFalse,
      );
      expect(
        mockExamSessionUsable(const MockExamSession(
            sessionId: '  ', subject: '__all__', questions: _questions)),
        isFalse,
      );
      expect(
        mockExamSessionUsable(const MockExamSession(
            sessionId: 's1', subject: '__all__', questions: _questions)),
        isTrue,
      );
    });

    testWidgets(
        'confirming after expiry resubmits the frozen paper once the '
        'auto-submit has failed', (tester) async {
      var finishes = 0;
      await tester.pumpWidget(
          _app(_mockRunning(timeExpired: false, onFinish: () => finishes++)));
      await tester.tap(find.text('إنهاء وتسليم دلوقتي'));
      await tester.pumpAndSettle();
      expect(find.text('سلّم برضه'), findsOneWidget);
      // Clock expires behind the dialog; its auto-submit fails, so the
      // screen rebuilds expired and not scoring.
      await tester.pumpWidget(
          _app(_mockRunning(timeExpired: true, onFinish: () => finishes++)));
      await tester.pump();
      await tester.tap(find.text('سلّم برضه'));
      await tester.pumpAndSettle();
      expect(finishes, 1);
    });
  });

  group('error bank smart review honesty', () {
    test('weakest topics sort weakest first, attempts break ties', () {
      final visible = errorBankVisibleSmartCards(const [
        SmartReviewCard(
            topic: 'قوي', attempts: 10, accuracy: 90, quizIds: []),
        SmartReviewCard(
            topic: 'ضعيف قليل', attempts: 2, accuracy: 20, quizIds: []),
        SmartReviewCard(
            topic: 'ضعيف كثير', attempts: 9, accuracy: 20, quizIds: []),
        SmartReviewCard(
            topic: 'متوسط', attempts: 5, accuracy: 55, quizIds: []),
      ]);
      expect(visible.map((card) => card.topic),
          ['ضعيف كثير', 'ضعيف قليل', 'متوسط', 'قوي']);
    });

    test('accuracy change agrees with the printed period percents', () {
      expect(
        errorBankDisplayAccuracyChange(
          currentCompleted: 4,
          currentAccuracy: 10,
          previousCompleted: 4,
          previousAccuracy: 90,
          serverChange: 50,
        ),
        -80,
      );
      expect(
        errorBankDisplayAccuracyChange(
          currentCompleted: 0,
          currentAccuracy: 10,
          previousCompleted: 4,
          previousAccuracy: 90,
          serverChange: double.nan,
        ),
        0,
      );
    });

    test('attempt-less cards with no completions are not visible data', () {
      expect(
        errorBankSmartHasVisibleData(_smart(cards: const [
          SmartReviewCard(topic: 'تشريح', attempts: 0, accuracy: 0, quizIds: []),
        ])),
        isFalse,
      );
      expect(errorBankSmartHasVisibleData(_smart(currentCompleted: 1)),
          isTrue);
    });

    testWidgets('no smart card of zeroes over an empty bank', (tester) async {
      await tester.pumpWidget(_app(_bank(
        smart: _smart(cards: const [
          SmartReviewCard(topic: 'تشريح', attempts: 0, accuracy: 0, quizIds: []),
        ]),
      )));
      await tester.pump();
      expect(find.text('المراجعة الذكية'), findsNothing);
      expect(find.text('البنك فاضي، وده خبر حلو'), findsOneWidget);
    });

    testWidgets('clear button shows its in-flight state and stops taps',
        (tester) async {
      var clears = 0;
      await tester.pumpWidget(
          _app(_bank(clearing: true, onClearResolved: () => clears++)));
      await tester.pump();
      final label = find.text('بنمسح الأسئلة المتصلحة…');
      expect(label, findsOneWidget);
      await tester.ensureVisible(label);
      await tester.tap(label, warnIfMissed: false);
      await tester.pump();
      expect(clears, 0);
    });

    testWidgets('whitespace-only question text reads as missing, not blank',
        (tester) async {
      await tester.pumpWidget(_app(ErrorRetrySheet(
        item: const ErrorBankItem(
          id: 'e1',
          quizId: 'q1',
          quizTitle: 'تشريح',
          questionId: 'qq1',
          questionText: '   ',
          options: ['الكبد', 'الطحال'],
          userAnswer: 'الطحال',
          correctAnswer: 'الكبد',
          mistakeCount: 1,
        ),
        onResolved: () {},
      )));
      await tester.pump();
      expect(find.text('سؤال من غير نص محفوظ'), findsOneWidget);
    });
  });
}
