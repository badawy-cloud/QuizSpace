// Fixes from the 2027-01-01 half-hour audit slice: percent clamping,
// the teacher list's honest failure + retry, the ledger's retry door,
// and pull-to-refresh on the kept-alive achievements/analytics tabs.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quizspace_mobile/design/qs_tokens.dart';
import 'package:quizspace_mobile/models/profile_models.dart';
import 'package:quizspace_mobile/screens/achievements_screen.dart';
import 'package:quizspace_mobile/screens/analytics_screen.dart';
import 'package:quizspace_mobile/screens/daily_tasks_screen.dart';

ProfileModel _profile({List<CompletionModel> completions = const []}) {
  return ProfileModel(
    id: 'me',
    name: 'يوسف بدوي',
    customId: 'youssef',
    bio: '',
    location: '',
    photoUrl: '',
    isPremium: false,
    isFounder: false,
    xp: 0,
    createdQuizzes: const [],
    completions: completions,
  );
}

Widget _host(Widget child) {
  return MaterialApp(
    theme: QsTheme.light(),
    home: Directionality(
      textDirection: TextDirection.rtl,
      child: Scaffold(
        body: SizedBox(width: 390, height: 844, child: child),
      ),
    ),
  );
}

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 4; i++) {
    await tester.pump(const Duration(milliseconds: 300));
  }
}

void main() {
  test('analyticsPercent never prints over 100 or below 0', () {
    expect(
        analyticsPercent(const CompletionModel(score: 12, totalQuestions: 10)),
        100);
    expect(
        analyticsPercent(const CompletionModel(score: -1, totalQuestions: 10)),
        0);
    expect(analyticsPercent(const CompletionModel(score: 1, totalQuestions: 3)),
        33);
  });

  testWidgets('teacher list failure says why and offers a retry',
      (tester) async {
    var retries = 0;
    await tester.pumpWidget(_host(AnalyticsView(
      profile: _profile(
          completions: const [CompletionModel(score: 8, totalQuestions: 10)]),
      loading: false,
      failed: false,
      onRetry: () => retries++,
      teacherListError: 'تعذر تحميل اختباراتك دلوقتي. جرّب تاني.',
      onRefresh: () async {},
    )));
    await _settle(tester);

    expect(find.byType(RefreshIndicator), findsOneWidget);
    // The teacher section sits below the fold; scroll it into build.
    await tester.scrollUntilVisible(
        find.text('تعذر تحميل اختباراتك دلوقتي. جرّب تاني.'), 300,
        scrollable: find.byType(Scrollable).first);
    await _settle(tester);
    expect(
        find.text('تعذر تحميل اختباراتك دلوقتي. جرّب تاني.'), findsOneWidget);
    await tester.ensureVisible(find.text('حاول تاني'));
    await tester.tap(find.text('حاول تاني'));
    expect(retries, 1);
  });

  testWidgets('achievements answers pull-to-refresh when wired',
      (tester) async {
    await tester.pumpWidget(_host(AchievementsView(
      profile: _profile(),
      loading: false,
      errorMessage: null,
      onRetry: () {},
      onRefresh: () async {},
    )));
    await _settle(tester);
    expect(find.byType(RefreshIndicator), findsOneWidget);
  });

  testWidgets('failed ledger sheet offers a working retry', (tester) async {
    var retries = 0;
    await tester.pumpWidget(_host(LedgerSheetView(
      entries: const [],
      loading: false,
      loadingMore: false,
      failed: true,
      hasMore: false,
      onLoadMore: () {},
      onRetry: () async => retries++,
    )));
    await _settle(tester);

    expect(
        find.text('تعذر تحميل سجل النقاط دلوقتي. جرّب تاني.'), findsOneWidget);
    await tester.tap(find.byIcon(Icons.refresh_rounded));
    expect(retries, 1);
  });
}
