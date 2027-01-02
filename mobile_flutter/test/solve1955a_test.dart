// Solve/results rotation 19:55, third pass: question images actually
// drawn (solve/cards/review/printable), check-failure banners naming
// the real cause (server code kept, session/transport Arabic shown),
// printable copy respecting a graded essay and the check reveal,
// load/resubmit errors naming the door that is on screen, and
// English text keeping its direction in review and the essay field.
import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quizspace_mobile/data/quizspace_repository.dart';
import 'package:quizspace_mobile/design/qs_tokens.dart';
import 'package:quizspace_mobile/models/quiz_models.dart';
import 'package:quizspace_mobile/screens/quiz_solve_screen.dart';

const _pngDataUri =
    'data:image/png;base64,iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8Xw8AAwMCAO+ip1sAAAAASUVORK5CYII=';

class _StubRepository extends QuizSpaceRepository {
  _StubRepository({this.loadError, this.failResubmit = false})
      : super(supabaseUrl: 'https://offline.invalid', supabaseAnonKey: 'x');

  final Object? loadError;
  final bool failResubmit;
  int submits = 0;

  @override
  Future<QuizDetailModel> loadQuizDetails(String quizId) async {
    if (loadError != null) throw loadError!;
    return QuizDetailModel.fromMap({
      'id': 'quiz-1955',
      'title': 'اختبار مقالي',
      'description': '',
      'category': 'عام',
      'time_limit': 0,
      'creator_name': 'Quiz Space',
      'questions': [
        {'question': 'اكتب رأيك', 'type': 'essay', 'options': <String>[]},
      ],
    });
  }

  @override
  Future<Map<String, dynamic>> submitQuizAttempt({
    required String quizId,
    required List<String?> answers,
    int? rating,
    String feedback = '',
    String? clientAttemptKey,
    Map<int, String> essayAnswers = const {},
  }) async {
    submits += 1;
    if (failResubmit && submits > 1) {
      throw const SocketException('down');
    }
    return {'score': 0, 'total_questions': 1, 'essays_stored': false};
  }

  @override
  Future<QuizReviewModel> loadQuizReview(String quizId,
          {String? attemptId}) async =>
      QuizReviewModel.fromMap({'quiz_id': quizId, 'questions': const []});

  @override
  Future<Map<String, String>> loadMyQuestionRatings({String? quizId}) async =>
      const {};

  @override
  Future<int?> primeAnswers(String quizId) async => null;
}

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

QuizDetailModel _quiz({String imageUrl = '', bool essay = false}) =>
    QuizDetailModel.fromMap({
      'id': 'quiz-1955',
      'title': 'اختبار',
      'description': '',
      'category': 'عام',
      'time_limit': 0,
      'creator_name': 'Quiz Space',
      'questions': [
        if (essay)
          {'question': 'اكتب رأيك', 'type': 'essay', 'options': <String>[]}
        else
          {
            'question': 'What is 500 kg / 1,000 kg?',
            'options': ['0.5', '2'],
            'correctIndex': 0,
            'correctAnswer': '0.5',
            if (imageUrl.isNotEmpty) 'imageUrl': imageUrl,
          },
      ],
    });

QuizSolveView _solveView(
  QuizDetailModel quiz, {
  List<String?> answers = const [null],
  Set<int> failedChecks = const {},
  Map<int, String> checkFailureReasons = const {},
  void Function(int page, String text)? onEssayChanged,
}) =>
    QuizSolveView(
      quiz: quiz,
      page: 0,
      answers: answers,
      verdicts: const {},
      checking: const {},
      failedChecks: failedChecks,
      checkFailureReasons: checkFailureReasons,
      remainingSeconds: 0,
      onSelect: (_) {},
      onEssayChanged: onEssayChanged,
      onNext: () async {},
      onPrevious: () {},
      onExit: () {},
    );

void main() {
  group('check failure cause', () {
    test('server refusal code survives, Arabic causes are kept', () {
      expect(
        checkFailureReasonText(const MobileSessionException(
          'رسالة عربية',
          code: 'answer_key_unavailable',
        )),
        'answer_key_unavailable',
      );
      expect(
        checkFailureReasonText(const MobileSessionException(
          'جلستك انتهت، سجل دخولك تاني',
          code: 'session_expired',
        )),
        'جلستك انتهت، سجل دخولك تاني',
      );
      expect(
        checkFailureReasonText(const SocketException('down')),
        'مفيش اتصال بالخادم',
      );
      expect(
        checkFailureReasonText(TimeoutException('slow')),
        'الخادم اتأخر في الرد',
      );
      expect(checkFailureReasonText(StateError('boom')), '');
    });
  });

  group('printable copy', () {
    test('graded essay is not pending and the reveal fills the key', () {
      final html = printableResultHtml(
        quiz: _quiz(essay: true),
        answers: const ['رأيي'],
        verdicts: const {0: true},
        correctAnswers: const {},
        essayQuestions: const {0},
        score: 1,
        total: 1,
      );
      expect(html, contains('إجابة صحيحة'));
      expect(html, isNot(contains('في انتظار التصحيح')));
    });

    test('reveal answer and http question image are printed', () {
      final html = printableResultHtml(
        quiz: _quiz(imageUrl: 'https://example.com/a.png?x=1&y=2'),
        answers: const ['2'],
        verdicts: const {0: false},
        correctAnswers: const {},
        reveals: const {
          0: QuizAnswerCheck(correct: false, correctAnswer: '0.5'),
        },
        essayQuestions: const {},
        score: 0,
        total: 1,
      );
      expect(html, contains('الإجابة الصحيحة: 0.5'));
      expect(
        html,
        contains('<img src="https://example.com/a.png?x=1&amp;y=2"'),
      );
    });
  });

  testWidgets('question image is drawn in solve, bad scheme is named',
      (tester) async {
    _phone(tester);
    await tester.pumpWidget(_app(_solveView(_quiz(imageUrl: _pngDataUri))));
    await tester.pumpAndSettle();
    expect(
      find.byWidgetPredicate(
        (w) => w is Image && w.semanticLabel == 'صورة السؤال',
      ),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);

    await tester.pumpWidget(
      _app(_solveView(_quiz(imageUrl: 'file:///etc/passwd'))),
    );
    await tester.pumpAndSettle();
    expect(
      find.byWidgetPredicate(
        (w) => w is Image && w.semanticLabel == 'صورة السؤال',
      ),
      findsNothing,
    );
    expect(find.textContaining('صورة السؤال ما اتحمّلتش'), findsOneWidget);
  });

  testWidgets('check-failure banner names the real Arabic cause',
      (tester) async {
    _phone(tester);
    await tester.pumpWidget(_app(_solveView(
      _quiz(),
      answers: const ['0.5'],
      failedChecks: const {0},
      checkFailureReasons: const {0: 'جلستك انتهت، سجل دخولك تاني'},
    )));
    await tester.pumpAndSettle();
    expect(find.textContaining('جلستك انتهت'), findsOneWidget);
    expect(find.textContaining('اختيارك محفوظ'), findsOneWidget);

    // A raw English exception string is never shown as the cause.
    await tester.pumpWidget(_app(_solveView(
      _quiz(),
      answers: const ['0.5'],
      failedChecks: const {0},
      checkFailureReasons: const {0: 'SocketException: failed host lookup'},
    )));
    await tester.pumpAndSettle();
    expect(find.textContaining('SocketException'), findsNothing);
    expect(find.textContaining('تعذر التحقق من الإجابة الآن'), findsOneWidget);
  });

  testWidgets('review keeps English direction and draws the image',
      (tester) async {
    _phone(tester);
    await tester.pumpWidget(_app(QuizResultView(
      quiz: _quiz(imageUrl: _pngDataUri),
      answers: const ['2'],
      verdicts: const {0: false},
      result: const {'score': 0, 'total_questions': 1},
      onExit: () {},
    )));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('مراجعة الإجابات'));
    await tester.tap(find.text('مراجعة الإجابات'));
    await tester.pumpAndSettle();

    final question = tester.widget<Text>(
      find.text('What is 500 kg / 1,000 kg?'),
    );
    expect(question.textDirection, TextDirection.ltr);
    expect(
      find.byWidgetPredicate(
        (w) => w is Image && w.semanticLabel == 'صورة السؤال',
      ),
      findsOneWidget,
    );
  });

  testWidgets('essay field follows the script being written',
      (tester) async {
    _phone(tester);
    await tester.pumpWidget(_app(_solveView(
      _quiz(essay: true),
      onEssayChanged: (_, __) {},
    )));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'My answer is 42 kg');
    await tester.pumpAndSettle();
    final field = tester.widget<TextField>(find.byType(TextField));
    expect(field.textDirection, TextDirection.ltr);
  });

  testWidgets('load failure names the dropped connection', (tester) async {
    _phone(tester);
    await tester.pumpWidget(_app(QuizSolveScreen(
      repository: _StubRepository(loadError: const SocketException('down')),
      quizId: 'quiz-1955',
    )));
    await tester.pumpAndSettle();
    expect(find.textContaining('مفيش اتصال بالخادم'), findsOneWidget);
  });

  testWidgets('failed essay resubmit names the resubmit door, not submit',
      (tester) async {
    _phone(tester);
    final repository = _StubRepository(failResubmit: true);
    await tester.pumpWidget(_app(QuizSolveScreen(
      repository: repository,
      quizId: 'quiz-1955',
    )));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'إجابتي المقالية');
    await tester.pumpAndSettle();
    await tester.tap(find.text('إنهاء وحفظ'));
    await tester.pumpAndSettle();
    expect(find.text('ابعت الإجابة المقالية تاني'), findsOneWidget);

    // The first snackbar sits over the button; let it leave first.
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('ابعت الإجابة المقالية تاني'));
    await tester.tap(find.text('ابعت الإجابة المقالية تاني'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(repository.submits, 2);
    expect(find.textContaining('ودوس «ابعت الإجابة المقالية تاني» تاني'),
        findsOneWidget);
    expect(find.textContaining('إنهاء وحفظ تاني'), findsNothing);
    // Let the snackbar timer finish inside the test.
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
  });
}
