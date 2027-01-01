// Quizzes/solving rotation fixes for mock exam, error bank,
// bookmarks and library: deadline clock, unanswered-submit
// confirmation, paper-copy guards, resolve only announced after the
// server confirms, stale refreshes never resurrecting removed rows,
// failed refreshes keeping the list, bookmark toggle recovery, and
// duplicate navigation guards.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quizspace_mobile/data/quizspace_repository.dart';
import 'package:quizspace_mobile/design/qs_tokens.dart';
import 'package:quizspace_mobile/design/qs_widgets.dart';
import 'package:quizspace_mobile/models/inbox_models.dart';
import 'package:quizspace_mobile/models/parity_depth3_models.dart';
import 'package:quizspace_mobile/models/parity_depth_models.dart';
import 'package:quizspace_mobile/models/profile_models.dart';
import 'package:quizspace_mobile/screens/bookmarks_screen.dart';
import 'package:quizspace_mobile/screens/error_bank_screen.dart';
import 'package:quizspace_mobile/screens/mock_exam_screen.dart';
import 'package:quizspace_mobile/screens/quiz_library_screen.dart';

QuizModel _quiz(String id, String title) => QuizModel(
      id: id,
      title: title,
      description: 'وصف $title',
      category: 'علوم',
      totalPlays: 3,
      averageRating: 4.5,
      questionsCount: 5,
      timeLimit: 5,
    );

ProfileModel _profile(List<QuizModel> quizzes, {String id = 'me'}) =>
    ProfileModel(
      id: id,
      name: 'يوسف بدوي',
      customId: 'youssef',
      bio: '',
      location: '',
      photoUrl: '',
      isPremium: false,
      isFounder: false,
      xp: 100,
      createdQuizzes: quizzes,
      completions: const [],
    );

const _errorItem = ErrorBankItem(
  id: 'e1',
  quizId: 'quiz-1',
  quizTitle: 'تشريح',
  questionId: 'q1',
  questionText: 'أكبر عظمة في الجسم؟',
  options: ['الفخذ', 'العضد'],
  userAnswer: 'العضد',
  correctAnswer: 'الفخذ',
  mistakeCount: 2,
);

class _FakeRepository extends QuizSpaceRepository {
  _FakeRepository()
      : super(supabaseUrl: 'https://example.invalid', supabaseAnonKey: 'test');

  @override
  Stream<Never> get authChanges => const Stream.empty();

  // Error bank script.
  final List<Future<List<ErrorBankItem>> Function()> errorBankLoads = [];
  int errorBankLoadCalls = 0;
  Future<bool> Function(String id)? onResolve;

  @override
  Future<List<ErrorBankItem>> loadErrorBank(
      {bool includeResolved = false}) {
    final index = errorBankLoadCalls++;
    return errorBankLoads[index]();
  }

  @override
  Future<SmartReviewData> loadSmartReview() async => const SmartReviewData(
        cards: [],
        windowDays: 60,
        currentCompleted: 0,
        currentAccuracy: 0,
        previousCompleted: 0,
        previousAccuracy: 0,
        accuracyChange: 0,
        completionChange: 0,
      );

  @override
  Future<bool> resolveErrorBankItem(String id) => onResolve!(id);

  // Bookmarks script.
  final List<Future<BookmarksResult> Function()> bookmarkLoads = [];
  int bookmarkLoadCalls = 0;
  int addBookmarkCalls = 0;
  int removeBookmarkCalls = 0;
  Future<void> Function(String quizId)? onAddBookmark;
  Future<void> Function(String quizId)? onRemoveBookmark;

  @override
  Future<BookmarksResult> loadBookmarks() {
    final index = bookmarkLoadCalls++;
    return bookmarkLoads[index]();
  }

  @override
  Future<void> addBookmark(String quizId) {
    addBookmarkCalls++;
    return onAddBookmark?.call(quizId) ?? Future.value();
  }

  @override
  Future<void> removeBookmark(String quizId) {
    removeBookmarkCalls++;
    return onRemoveBookmark?.call(quizId) ?? Future.value();
  }

  // Library script.
  ProfileModel? profile;

  @override
  Future<ProfileModel> loadOwnProfile() async => profile!;
}

Widget _app(Widget home) => MaterialApp(
      theme: QsTheme.light(),
      builder: (context, child) =>
          Directionality(textDirection: TextDirection.rtl, child: child!),
      home: Scaffold(body: home),
    );

Future<void> _pump(WidgetTester tester, Widget home) async {
  tester.view.physicalSize = const Size(390 * 2, 1600 * 2);
  tester.view.devicePixelRatio = 2;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(_app(home));
  await tester.pumpAndSettle();
}

Future<void> _pullRefresh(WidgetTester tester) async {
  // Drive the indicator directly: the gesture itself is framework
  // behaviour; what these tests pin is the refresh wiring behind it.
  tester
      .state<RefreshIndicatorState>(find.byType(RefreshIndicator).first)
      .show();
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 600));
}

MockExamView _mockView({
  MockExamPhase phase = MockExamPhase.running,
  Map<int, int> answers = const {},
  MockExamResult? result,
  VoidCallback? onFinish,
}) {
  return MockExamView(
    loading: false,
    error: null,
    subjects: const [],
    allCount: 2,
    subject: '__all__',
    count: 2,
    minutes: 2,
    available: 2,
    effectiveCount: 2,
    phase: phase,
    questions: const [
      MockExamQuestion(
          key: 'q1',
          quizTitle: 'تشريح',
          text: 'سؤال أول؟',
          options: ['أ', 'ب']),
      MockExamQuestion(
          key: 'q2',
          quizTitle: 'تشريح',
          text: 'سؤال ثاني؟',
          options: ['أ', 'ب']),
    ],
    answers: answers,
    index: 0,
    secondsLeft: 90,
    starting: false,
    scoring: false,
    result: result,
    runError: null,
    onRetryLoad: () {},
    onPickSubject: (_) {},
    onPickCount: (_) {},
    onMinutesChanged: (_) {},
    onStart: () {},
    onAnswer: (_, __) {},
    onGoTo: (_) {},
    onFinish: onFinish ?? () {},
    onReset: () {},
  );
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

void main() {
  setUpAll(_loadFonts);
  group('mock exam', () {
    test('deadline clock counts background time and never goes negative',
        () {
      final start = DateTime(2027, 1, 1, 10);
      final deadline = start.add(const Duration(minutes: 10));
      expect(mockExamSecondsUntil(deadline, start), 600);
      // Ten minutes away in the background: nothing left on resume.
      expect(
          mockExamSecondsUntil(
              deadline, start.add(const Duration(minutes: 10))),
          0);
      expect(
          mockExamSecondsUntil(
              deadline, start.add(const Duration(minutes: 25))),
          0);
      expect(
          mockExamSecondsUntil(
              deadline, start.add(const Duration(seconds: 59, milliseconds: 500))),
          541);
    });

    test('paper copy survives >8 options and bad correct indexes', () {
      final questions = [
        MockExamQuestion(
          key: 'q1',
          quizTitle: '',
          text: 'سؤال بعشر اختيارات؟',
          options: [for (var i = 1; i <= 10; i++) 'اختيار $i'],
        ),
      ];
      const result = MockExamResult(
        total: 3,
        correct: 1,
        wrong: 2,
        unanswered: 0,
        percent: 33,
        review: [
          MockExamReviewItem(
              correct: true,
              pickedIndex: 9,
              correctIndex: 9,
              explanation: ''),
          MockExamReviewItem(
              correct: false,
              pickedIndex: 0,
              correctIndex: 99,
              explanation: ''),
          MockExamReviewItem(
              correct: false,
              pickedIndex: -1,
              correctIndex: -1,
              explanation: ''),
        ],
      );
      final text = mockExamPaperText(questions: questions, result: result);
      expect(text, contains('9) اختيار 9'));
      expect(text, contains('10) اختيار 10'));
      expect(text, contains('1: 10'));
      expect(text, contains('2: —'));
      expect(text, contains('3: —'));
    });

    testWidgets('manual submit with blanks asks first', (tester) async {
      var finishes = 0;
      await _pump(
          tester, _mockView(onFinish: () => finishes++));
      final finishButton = find.ancestor(
          of: find.text('إنهاء وتسليم دلوقتي'),
          matching: find.byType(QsGhostButton));
      await tester.ensureVisible(finishButton);
      await tester.pumpAndSettle();
      await tester.tap(finishButton);
      await tester.pumpAndSettle();
      expect(find.text('لسه فيه أسئلة فاضية'), findsOneWidget);
      expect(finishes, 0);

      await tester.tap(find.text('ارجع أكمل'));
      await tester.pumpAndSettle();
      expect(finishes, 0);

      await tester.ensureVisible(find.text('إنهاء وتسليم دلوقتي'));
      await tester.pumpAndSettle();
      await tester.tap(finishButton);
      await tester.pumpAndSettle();
      await tester.tap(find.text('سلّم برضه'));
      await tester.pumpAndSettle();
      expect(finishes, 1);
    });

    testWidgets('result percent and counts are clamped', (tester) async {
      await _pump(
        tester,
        _mockView(
          phase: MockExamPhase.result,
          result: const MockExamResult(
            total: 2,
            correct: 5,
            wrong: -1,
            unanswered: -2,
            percent: 150,
            review: [],
          ),
        ),
      );
      expect(find.text('100%'), findsOneWidget);
      expect(find.text('150%'), findsNothing);
      expect(find.textContaining('صحيحة: 2 من 2'), findsOneWidget);
      expect(find.textContaining('خاطئة: 0'), findsOneWidget);
    });
  });

  group('error bank', () {
    testWidgets('retry announces success only after server confirms',
        (tester) async {
      final verdicts = <Completer<bool>>[];
      await _pump(
        tester,
        ErrorRetrySheet(
          item: _errorItem,
          onResolved: () {},
          onResolveConfirmed: () {
            final completer = Completer<bool>();
            verdicts.add(completer);
            return completer.future;
          },
        ),
      );
      await tester.tap(find.text('الفخذ'));
      await tester.pump();
      expect(find.textContaining('بنأكد خروج السؤال'), findsOneWidget);
      expect(find.textContaining('السؤال خرج من بنك أخطائك'), findsNothing);

      verdicts.single.complete(false);
      await tester.pump();
      expect(find.textContaining('ما أكدش خروج السؤال'), findsOneWidget);
      expect(find.text('حاول تأكيد الخروج تاني'), findsOneWidget);

      await tester.tap(find.text('حاول تأكيد الخروج تاني'));
      await tester.pump();
      expect(verdicts, hasLength(2));
      verdicts[1].complete(true);
      await tester.pump();
      expect(find.textContaining('السؤال خرج من بنك أخطائك'), findsOneWidget);
    });

    testWidgets('stale refresh never resurrects a resolved error',
        (tester) async {
      final repo = _FakeRepository();
      final stale = Completer<List<ErrorBankItem>>();
      repo.errorBankLoads.addAll([
        () async => const [_errorItem],
        () => stale.future,
      ]);
      repo.onResolve = (_) async => true;
      await _pump(tester, ErrorBankScreen(repository: repo));
      expect(find.text('أكبر عظمة في الجسم؟'), findsOneWidget);

      await _pullRefresh(tester);
      expect(repo.errorBankLoadCalls, 2);

      await tester.tap(find.text('أنا صلحته'));
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('أكبر عظمة في الجسم؟'), findsNothing);

      stale.complete(const [_errorItem]);
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('أكبر عظمة في الجسم؟'), findsNothing);
    });

    testWidgets('failed refresh keeps the list behind a banner',
        (tester) async {
      final repo = _FakeRepository();
      repo.errorBankLoads.addAll([
        () async => const [_errorItem],
        () async => throw const MobileSessionException('الاتصال وقع.'),
      ]);
      await _pump(tester, ErrorBankScreen(repository: repo));
      expect(find.text('أكبر عظمة في الجسم؟'), findsOneWidget);

      await _pullRefresh(tester);
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('أكبر عظمة في الجسم؟'), findsOneWidget);
      expect(find.textContaining('تعذر تحديث بنك الأخطاء'), findsOneWidget);
    });
  });

  group('bookmarks', () {
    testWidgets('stale refresh never resurrects a removed bookmark',
        (tester) async {
      final repo = _FakeRepository();
      const gone = BookmarkedQuiz(quizId: 'gone-1');
      final stale = Completer<BookmarksResult>();
      repo.bookmarkLoads.addAll([
        () async => const BookmarksResult(quizIds: ['gone-1'], items: [gone]),
        () => stale.future,
      ]);
      await _pump(tester, BookmarksScreen(repository: repo));
      expect(find.text('اختبار لم يعد متاحًا'), findsOneWidget);

      await _pullRefresh(tester);
      expect(repo.bookmarkLoadCalls, 2);

      await tester.tap(find.text('إزالة'));
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('اختبار لم يعد متاحًا'), findsNothing);
      expect(repo.removeBookmarkCalls, 1);

      stale.complete(
          const BookmarksResult(quizIds: ['gone-1'], items: [gone]));
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('اختبار لم يعد متاحًا'), findsNothing);
    });

    testWidgets('failed refresh keeps the list behind a banner',
        (tester) async {
      final repo = _FakeRepository();
      const gone = BookmarkedQuiz(quizId: 'gone-1');
      repo.bookmarkLoads.addAll([
        () async => const BookmarksResult(quizIds: ['gone-1'], items: [gone]),
        () async => throw const MobileSessionException('الاتصال وقع.'),
      ]);
      await _pump(tester, BookmarksScreen(repository: repo));
      await _pullRefresh(tester);
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('اختبار لم يعد متاحًا'), findsOneWidget);
      expect(find.textContaining('تعذر تحديث المحفوظة'), findsOneWidget);
    });

    testWidgets('toggle recovers after a failed load and dedupes taps',
        (tester) async {
      final repo = _FakeRepository();
      repo.bookmarkLoads.addAll([
        () async => throw const MobileSessionException('الاتصال وقع.'),
        () async => const BookmarksResult(quizIds: [], items: []),
      ]);
      final toggle = BookmarkToggle(repo);
      await toggle.load(() {});
      expect(toggle.ready, isFalse);
      await toggle.load(() {});
      expect(toggle.ready, isTrue);

      late BuildContext captured;
      await _pump(
        tester,
        Builder(builder: (context) {
          captured = context;
          return const SizedBox.shrink();
        }),
      );
      final gate = Completer<void>();
      repo.onAddBookmark = (_) => gate.future;
      final quiz = _quiz('q1', 'اختبار الفيزياء');
      final first = toggle.toggle(captured, quiz, () {});
      final second = toggle.toggle(captured, quiz, () {});
      expect(repo.addBookmarkCalls, 1);
      expect(toggle.isSaved('q1'), isTrue);
      gate.complete();
      await Future.wait([first, second]);
      expect(toggle.isSaved('q1'), isTrue);
    });
  });

  group('library', () {
    testWidgets('failed refresh keeps quizzes; list pull-refreshes short',
        (tester) async {
      await _pump(
        tester,
        QuizLibraryView(
          profile: _profile([_quiz('q1', 'اختبار الفيزياء')]),
          loading: false,
          errorMessage: 'الاتصال وقع.',
          onRefresh: () async {},
        ),
      );
      expect(find.text('اختبار الفيزياء'), findsOneWidget);
      expect(find.textContaining('تعذر تحديث اختباراتك'), findsOneWidget);
      final list = tester.widget<ListView>(find.byType(ListView).first);
      expect(list.physics, isA<AlwaysScrollableScrollPhysics>());
    });

    testWidgets('search text does not survive a profile switch',
        (tester) async {
      final quizzes = [_quiz('q1', 'اختبار الفيزياء'), _quiz('q2', 'اختبار التاريخ')];
      await _pump(
        tester,
        QuizLibraryView(
          profile: _profile(quizzes, id: 'me'),
          loading: false,
          errorMessage: null,
          onRefresh: () async {},
        ),
      );
      await tester.enterText(find.byType(TextField).first, 'فيزياء');
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('اختبار التاريخ'), findsNothing);

      await tester.pumpWidget(_app(QuizLibraryView(
        profile: _profile(quizzes, id: 'someone-else'),
        loading: false,
        errorMessage: null,
        onRefresh: () async {},
      )));
      await tester.pump(const Duration(milliseconds: 800));
      expect(find.text('اختبار التاريخ'), findsOneWidget);
    });

    testWidgets('duplicate card taps open the quiz once', (tester) async {
      final repo = _FakeRepository()
        ..profile = _profile([_quiz('q1', 'اختبار الفيزياء')]);
      repo.bookmarkLoads
          .add(() async => const BookmarksResult(quizIds: [], items: []));
      final opened = <String>[];
      await _pump(
        tester,
        QuizLibraryScreen(repository: repo, onOpenQuiz: opened.add),
      );
      expect(find.text('اختبار الفيزياء'), findsOneWidget);
      await tester.tap(find.text('اختبار الفيزياء'));
      await tester.tap(find.text('اختبار الفيزياء'));
      await tester.pump(const Duration(milliseconds: 300));
      expect(opened, ['q1']);
    });
  });
}
