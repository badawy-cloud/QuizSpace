// Perf rotation 0625, agent C: the list-heavy screens (library,
// categories, leaderboard, bookmarks, analytics) build their rows
// lazily instead of every row on the first frame, and the memoised
// derivations (library search fields, category grouping) return
// exactly what the unmemoised code returned.
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quizspace_mobile/design/qs_motion.dart';
import 'package:quizspace_mobile/design/qs_tokens.dart';
import 'package:quizspace_mobile/design/qs_widgets.dart';
import 'package:quizspace_mobile/models/inbox_models.dart';
import 'package:quizspace_mobile/models/parity_depth3_models.dart';
import 'package:quizspace_mobile/models/profile_models.dart';
import 'package:quizspace_mobile/screens/analytics_screen.dart';
import 'package:quizspace_mobile/screens/bookmarks_screen.dart';
import 'package:quizspace_mobile/screens/categories_screen.dart';
import 'package:quizspace_mobile/screens/leaderboard_screen.dart';
import 'package:quizspace_mobile/screens/quiz_library_screen.dart';

QuizModel _quiz(String id, String title,
        {String description = '', String category = 'علوم'}) =>
    QuizModel(
      id: id,
      title: title,
      description: description,
      category: category,
      questionsCount: 5,
      timeLimit: 5,
    );

ProfileModel _profile(List<QuizModel> quizzes,
        {List<CompletionModel> completions = const []}) =>
    ProfileModel(
      id: 'me',
      name: 'يوسف بدوي',
      customId: 'youssef',
      bio: '',
      location: '',
      photoUrl: '',
      isPremium: false,
      isFounder: false,
      xp: 2450,
      createdQuizzes: quizzes,
      completions: completions,
    );

Widget _app(Widget home) => MaterialApp(
      theme: QsTheme.light(),
      locale: const Locale('ar'),
      builder: (context, child) =>
          Directionality(textDirection: TextDirection.rtl, child: child!),
      home: Scaffold(body: home),
    );

Future<void> _pump(WidgetTester tester, Widget home) async {
  tester.view.physicalSize = const Size(390 * 2, 700 * 2);
  tester.view.devicePixelRatio = 2;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(_app(home));
  await tester.pump(const Duration(milliseconds: 800));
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

  testWidgets('library builds only the cards near the viewport',
      (tester) async {
    final quizzes = [
      for (var i = 0; i < 60; i++) _quiz('q$i', 'اختبار رقم $i'),
    ];
    await _pump(
      tester,
      QuizLibraryView(
        profile: _profile(quizzes),
        loading: false,
        errorMessage: null,
        onRefresh: () async {},
      ),
    );
    final built = find.byType(QsQuizCard).evaluate().length;
    expect(built, greaterThan(0));
    expect(built, lessThan(20),
        reason: '60 quizzes must not all build on the first frame');
    expect(find.text('اختبار رقم 59'), findsNothing);
  });

  testWidgets('library search matches title/description/category exactly',
      (tester) async {
    final quizzes = [
      _quiz('q1', 'Physics Basics', description: 'motion'),
      _quiz('q2', 'كيمياء', description: 'Organic CHEMISTRY'),
      _quiz('q3', 'تاريخ', category: 'Geography'),
      // A query spanning the title/description boundary must not
      // match: the fields are searched separately, as before.
      _quiz('q4', 'ab', description: 'cd'),
    ];
    await _pump(
      tester,
      QuizLibraryView(
        profile: _profile(quizzes),
        loading: false,
        errorMessage: null,
        onRefresh: () async {},
      ),
    );
    final field = find.byType(TextField);

    await tester.enterText(field, 'physics');
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('Physics Basics'), findsOneWidget);
    expect(find.text('كيمياء'), findsNothing);

    await tester.enterText(field, 'chemistry');
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('كيمياء'), findsOneWidget);

    await tester.enterText(field, 'geography');
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('تاريخ'), findsOneWidget);

    await tester.enterText(field, 'abcd');
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('ab'), findsNothing);
    expect(find.text('مفيش اختبار بالاسم ده'), findsOneWidget);
  });

  testWidgets('library search cache follows a replaced quiz list',
      (tester) async {
    Widget view(List<QuizModel> quizzes) => QuizLibraryView(
          profile: _profile(quizzes),
          loading: false,
          errorMessage: null,
          onRefresh: () async {},
        );
    await _pump(tester, view([_quiz('q1', 'فيزياء قديمة')]));
    await tester.enterText(find.byType(TextField), 'فيزياء');
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('فيزياء قديمة'), findsOneWidget);

    // Same member, refreshed list: the cached search fields of the
    // old objects must not answer for the new ones.
    await tester.pumpWidget(_app(view([_quiz('q2', 'فيزياء جديدة')])));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('فيزياء جديدة'), findsOneWidget);
    expect(find.text('فيزياء قديمة'), findsNothing);
  });

  testWidgets('categories builds lazily and grouping follows selection',
      (tester) async {
    final quizzes = [
      for (var i = 0; i < 50; i++) _quiz('g$i', 'موضوع عام $i'),
      _quiz('ai1', 'مدخل الذكاء الاصطناعي'),
      _quiz('ai2', 'ذكاء اصطناعي متقدم'),
    ];
    Widget view(String? selected) => CategoriesView(
          quizzes: quizzes,
          loading: false,
          errorMessage: null,
          onRetry: () {},
          selectedCategory: selected,
        );
    await _pump(tester, view(null));
    final built = find.byType(QsQuizCard).evaluate().length;
    expect(built, lessThan(20),
        reason: '52 quizzes must not all build on the first frame');

    // Same list identity, new selection: the memoised grouping must
    // still answer for the selected track.
    await tester.pumpWidget(_app(view('ai')));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('مدخل الذكاء الاصطناعي'), findsOneWidget);
    await tester.scrollUntilVisible(
        find.text('ذكاء اصطناعي متقدم'), 200);
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('ذكاء اصطناعي متقدم'), findsOneWidget);
    expect(find.text('موضوع عام 0'), findsNothing);

    // A replaced list regroups instead of serving the old grouping.
    await tester.pumpWidget(_app(CategoriesView(
      quizzes: [_quiz('h1', 'تاريخ مصر')],
      loading: false,
      errorMessage: null,
      onRetry: () {},
      selectedCategory: 'history',
    )));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('تاريخ مصر'), findsOneWidget);
  });

  testWidgets('leaderboard builds only the rows near the viewport',
      (tester) async {
    final users = [
      for (var i = 0; i < 100; i++)
        LeaderboardUser(userId: 'u$i', name: 'عضو $i', xp: 10000 - i),
    ];
    await _pump(
      tester,
      LeaderboardView(
        users: users,
        loading: false,
        errorMessage: null,
        onRetry: () {},
        criteria: LeaderboardCriteria.xp,
        onCriteria: (_) {},
      ),
    );
    final built = find.byType(QsRise).evaluate().length;
    expect(built, lessThan(30),
        reason: '100 ranked rows must not all build on the first frame');
    expect(find.text('عضو 99'), findsNothing);
    // Rank order is unchanged: scrolling reaches the fourth user
    // (rank 4) long before the tail of the board.
    await tester.scrollUntilVisible(find.textContaining('عضو 3'), 200);
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.textContaining('عضو 3'), findsWidgets);
    expect(find.textContaining('عضو 99'), findsNothing);
  });

  testWidgets('bookmarks builds only the cards near the viewport',
      (tester) async {
    final items = [
      for (var i = 0; i < 60; i++)
        BookmarkedQuiz(quizId: 'q$i', quiz: _quiz('q$i', 'محفوظ $i')),
    ];
    await _pump(
      tester,
      BookmarksView(
        items: items,
        loading: false,
        failed: false,
        onRefresh: () async {},
        onOpen: (_) {},
        onRemove: (_) {},
      ),
    );
    final built = find.byType(QsQuizCard).evaluate().length;
    expect(built, greaterThan(0));
    expect(built, lessThan(20),
        reason: '60 bookmarks must not all build on the first frame');
    expect(find.text('محفوظ 59'), findsNothing);
  });

  testWidgets('analytics builds only the attempt tiles near the viewport',
      (tester) async {
    final profile = _profile(
      const [],
      completions: [
        for (var i = 0; i < 40; i++)
          const CompletionModel(score: 8, totalQuestions: 10),
      ],
    );
    final depth = AnalyticsDepth(
      categories: const [],
      attempts: [
        for (var i = 0; i < 100; i++)
          AnalyticsAttempt(
            quizId: 'q$i',
            quizTitle: 'محاولة رقم $i',
            category: 'علوم',
            score: 8,
            totalQuestions: 10,
            percent: 80,
          ),
      ],
    );
    await _pump(
      tester,
      AnalyticsView(
        profile: profile,
        loading: false,
        failed: false,
        onRetry: () {},
        depth: depth,
      ),
    );
    final built = find.byType(QsRise).evaluate().length;
    expect(built, lessThan(30),
        reason: '100 attempt tiles must not all build on the first frame');
    expect(find.text('محاولة رقم 99'), findsNothing);
  });
}
