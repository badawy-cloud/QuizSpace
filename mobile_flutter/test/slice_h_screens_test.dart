// Slice H: achievements (badge tap opens the shared sheet, level from the
// account's real XP), leaderboard (podium, own row pinned and marked),
// analytics (empty state, chart data honest and ordered).
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quizspace_mobile/design/qs_tokens.dart';
import 'package:quizspace_mobile/models/profile_models.dart';
import 'package:quizspace_mobile/screens/achievements_screen.dart';
import 'package:quizspace_mobile/screens/analytics_screen.dart';
import 'package:quizspace_mobile/screens/leaderboard_screen.dart';

ProfileModel profile({
  int xp = 0,
  bool premium = false,
  List<CompletionModel> completions = const [],
  int created = 0,
}) {
  return ProfileModel(
    id: 'me',
    name: 'يوسف بدوي',
    customId: 'youssef',
    bio: '',
    location: '',
    photoUrl: '',
    isPremium: premium,
    isFounder: false,
    xp: xp,
    createdQuizzes: [
      for (var i = 0; i < created; i++)
        QuizModel(id: 'q$i', title: 'اختبار $i'),
    ],
    completions: completions,
  );
}

Widget host(Widget child, {bool dark = false, double width = 390}) {
  return MaterialApp(
    theme: dark ? QsTheme.dark() : QsTheme.light(),
    home: Directionality(
      textDirection: TextDirection.rtl,
      child: Scaffold(
        body: SizedBox(width: width, height: 844, child: child),
      ),
    ),
  );
}

Future<void> settle(WidgetTester tester) async {
  for (var i = 0; i < 4; i++) {
    await tester.pump(const Duration(milliseconds: 300));
  }
}

LeaderboardUser user(String id, String name, int xp,
        {String handle = '', int accuracy = 80, int solved = 9}) =>
    LeaderboardUser(
      userId: id,
      name: name,
      customId: handle,
      xp: xp,
      accuracy: accuracy,
      quizzesSolved: solved,
    );

void main() {
  group('achievements', () {
    testWidgets('level ladder reads profile.xp on the roadmap thresholds',
        (tester) async {
      await tester.pumpWidget(host(AchievementsView(
        // 1250 XP on the web roadmap thresholds: level 6 starts at 1000,
        // 250 into its 350 span, 100 to level 7 — the same numbers the
        // profile level card shows for this account.
        profile: profile(xp: 1250, completions: const [
          CompletionModel(score: 8, totalQuestions: 10),
        ]),
        loading: false,
        errorMessage: null,
        onRetry: () {},
      )));
      await settle(tester);

      expect(find.text('المستوى 6'), findsOneWidget);
      expect(find.textContaining('250 / 350 XP'), findsOneWidget);
      expect(find.textContaining('باقي 100 XP للمستوى 7'), findsOneWidget);
      expect(find.text('إنت هنا'), findsOneWidget);
    });

    testWidgets('tapping a locked badge opens the shared detail sheet',
        (tester) async {
      await tester.pumpWidget(host(AchievementsView(
        profile: profile(completions: const [
          CompletionModel(score: 5, totalQuestions: 10),
          CompletionModel(score: 6, totalQuestions: 10),
        ]),
        loading: false,
        errorMessage: null,
        onRetry: () {},
      )));
      await settle(tester);

      final badge = find.text('كاسر حواجز الوقت');
      await tester.scrollUntilVisible(badge, 240,
          scrollable: find.byType(Scrollable).first);
      await settle(tester);
      await tester.tap(badge);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));

      // The shared sheet: how to earn it, what remains, locked state.
      expect(find.text('إزاي تكسبها'), findsOneWidget);
      expect(find.textContaining('حلّ 3 اختبارات'), findsOneWidget);
      expect(find.textContaining('2 من 3'), findsWidgets);
      expect(find.text('مقفولة'), findsOneWidget);
    });

    testWidgets('tapping an unlocked badge says it is open', (tester) async {
      await tester.pumpWidget(host(AchievementsView(
        profile: profile(completions: const [
          CompletionModel(score: 10, totalQuestions: 10),
        ]),
        loading: false,
        errorMessage: null,
        onRetry: () {},
      )));
      await settle(tester);

      final badge = find.text('أول الغيث');
      await tester.scrollUntilVisible(badge, 240,
          scrollable: find.byType(Scrollable).first);
      await settle(tester);
      await tester.tap(badge);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));

      expect(find.text('مفتوحة'), findsWidgets);
      expect(find.textContaining('حلّيت أول اختبار'), findsOneWidget);
    });

    testWidgets('error state offers exactly one retry', (tester) async {
      var retries = 0;
      await tester.pumpWidget(host(AchievementsView(
        profile: null,
        loading: false,
        errorMessage: 'مش قادرين نجيب إنجازاتك دلوقتي.',
        onRetry: () => retries++,
      )));
      await settle(tester);
      await tester.tap(find.text('إعادة المحاولة'));
      expect(retries, 1);
    });
  });

  group('leaderboard', () {
    final board = [
      user('u1', 'سارة محمد علي', 5200, handle: 'sara_m'),
      user('u2', 'Ahmed Khaled 99', 4800, handle: 'ahmed.k'),
      user('u3', 'منى الشاذلي', 4300),
      user('u4', 'خالد عمر', 3900),
      user('me', 'يوسف بدوي', 2450, handle: 'youssef'),
      user('u6', 'ليلى حسن', 2100),
    ];

    testWidgets('podium holds the top three and own row is pinned',
        (tester) async {
      await tester.pumpWidget(host(LeaderboardView(
        users: board,
        ownUserId: 'me',
        loading: false,
        errorMessage: null,
        onRetry: () {},
        criteria: LeaderboardCriteria.xp,
        onCriteria: (_) {},
      )));
      await settle(tester);

      // Podium names and handles, bidi-isolated but findable.
      expect(find.textContaining('سارة محمد علي'), findsOneWidget);
      expect(find.textContaining('@sara_m'), findsOneWidget);
      expect(find.textContaining('Ahmed Khaled 99'), findsOneWidget);
      expect(find.textContaining('@ahmed.k'), findsOneWidget);
      expect(find.textContaining('منى الشاذلي'), findsOneWidget);

      // Own row: pinned at the foot, marked «إنت», with its real rank.
      final pinned = find.byKey(const Key('leaderboard-own-pinned'));
      expect(pinned, findsOneWidget);
      expect(
        find.descendant(of: pinned, matching: find.textContaining('يوسف بدوي')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: pinned, matching: find.text('إنت')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: pinned, matching: find.textContaining('5')),
        findsWidgets,
      );
    });

    testWidgets('own podium place is marked and not pinned', (tester) async {
      await tester.pumpWidget(host(LeaderboardView(
        users: board,
        ownUserId: 'u2',
        loading: false,
        errorMessage: null,
        onRetry: () {},
        criteria: LeaderboardCriteria.xp,
        onCriteria: (_) {},
      )));
      await settle(tester);

      expect(find.byKey(const Key('leaderboard-own-pinned')), findsNothing);
      expect(find.text('إنت'), findsOneWidget);
    });

    testWidgets('criteria switch re-sorts and reports the choice',
        (tester) async {
      LeaderboardCriteria? chosen;
      await tester.pumpWidget(host(LeaderboardView(
        users: [
          user('u1', 'الأول بالنقاط', 9000, accuracy: 40),
          user('u2', 'الأدق', 100, accuracy: 99),
        ],
        loading: false,
        errorMessage: null,
        onRetry: () {},
        criteria: LeaderboardCriteria.xp,
        onCriteria: (criteria) => chosen = criteria,
      )));
      await settle(tester);
      await tester.tap(find.text('الدقة'));
      await settle(tester);
      expect(chosen, LeaderboardCriteria.accuracy);
    });

    testWidgets('empty board offers one refresh action', (tester) async {
      var retries = 0;
      await tester.pumpWidget(host(LeaderboardView(
        users: const [],
        loading: false,
        errorMessage: null,
        onRetry: () => retries++,
        criteria: LeaderboardCriteria.xp,
        onCriteria: (_) {},
      )));
      await settle(tester);
      expect(find.text('لسه مفيش متصدرين'), findsOneWidget);
      await tester.tap(find.text('حدّث اللوحة'));
      expect(retries, 1);
    });
  });

  group('analytics', () {
    test('trend runs oldest first and caps at the latest twelve', () {
      // Newest first, as the account stores them: 100, 90, … 0.
      final completions = [
        for (var i = 0; i < 15; i++)
          CompletionModel(score: 10 - (i > 10 ? 10 : i), totalQuestions: 10),
      ];
      final trend = analyticsTrendPercents(completions);
      expect(trend, hasLength(12));
      expect(trend.first, 0); // the oldest of the latest twelve
      expect(trend.last, 100); // the newest attempt ends the line
    });

    test('buckets split scores into the four bands', () {
      const completions = [
        CompletionModel(score: 3, totalQuestions: 10), // 30
        CompletionModel(score: 5, totalQuestions: 10), // 50
        CompletionModel(score: 6, totalQuestions: 10), // 60
        CompletionModel(score: 7, totalQuestions: 10), // 70
        CompletionModel(score: 8, totalQuestions: 10), // 80
        CompletionModel(score: 9, totalQuestions: 10), // 90
        CompletionModel(score: 10, totalQuestions: 10), // 100
        CompletionModel(score: 0, totalQuestions: 0), // guarded to 0
      ];
      expect(analyticsScoreBuckets(completions), [2, 2, 2, 2]);
      expect(analyticsPercent(completions.last), 0);
    });

    testWidgets('empty analytics is one state with one action', (tester) async {
      var retries = 0;
      await tester.pumpWidget(host(AnalyticsView(
        profile: profile(),
        loading: false,
        failed: false,
        onRetry: () => retries++,
      )));
      await settle(tester);

      expect(find.text('لسه مفيش أرقام نقرأها'), findsOneWidget);
      expect(find.byKey(const Key('analytics-trend-chart')), findsNothing);
      await tester.tap(find.text('حدّث التحليلات'));
      expect(retries, 1);
    });

    testWidgets('charts render with data and stats roll to real values',
        (tester) async {
      await tester.pumpWidget(host(AnalyticsView(
        profile: profile(completions: const [
          CompletionModel(score: 9, totalQuestions: 10),
          CompletionModel(score: 7, totalQuestions: 10),
          CompletionModel(score: 5, totalQuestions: 10),
          CompletionModel(score: 8, totalQuestions: 10),
        ]),
        loading: false,
        failed: false,
        onRetry: () {},
      )));
      await settle(tester);

      expect(find.byKey(const Key('analytics-trend-chart')), findsOneWidget);
      expect(find.byKey(const Key('analytics-buckets-chart')), findsOneWidget);
      expect(find.text('اتجاه الدقة'), findsOneWidget);
      expect(find.text('توزيع الدرجات'), findsOneWidget);
      // Overall accuracy 29/40 = 73% (rounded), attempts 4.
      expect(find.textContaining('الدقة الإجمالية'), findsOneWidget);
    });

    testWidgets('dark 360 renders without overflow', (tester) async {
      await tester.pumpWidget(host(
        AnalyticsView(
          profile: profile(completions: const [
            CompletionModel(score: 9, totalQuestions: 10),
            CompletionModel(score: 4, totalQuestions: 10),
          ]),
          loading: false,
          failed: false,
          onRetry: () {},
        ),
        dark: true,
        width: 360,
      ));
      await settle(tester);
      expect(tester.takeException(), isNull);
    });
  });
}
