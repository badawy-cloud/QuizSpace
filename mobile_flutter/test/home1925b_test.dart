// Home/dashboard rotation, slice B: analytics, leaderboard and
// achievements display maths — normalised scores, Arabic counted
// nouns, tied ranks, duplicate rows, and the stale-data notices.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quizspace_mobile/design/qs_tokens.dart';
import 'package:quizspace_mobile/models/parity_depth3_models.dart';
import 'package:quizspace_mobile/models/profile_models.dart';
import 'package:quizspace_mobile/screens/achievements_screen.dart';
import 'package:quizspace_mobile/screens/analytics_screen.dart';
import 'package:quizspace_mobile/screens/leaderboard_screen.dart';

Widget host(Widget child) {
  return MaterialApp(
    theme: QsTheme.light(),
    home: Directionality(
      textDirection: TextDirection.rtl,
      child: Scaffold(body: SizedBox(width: 390, height: 844, child: child)),
    ),
  );
}

Future<void> settle(WidgetTester tester) async {
  for (var i = 0; i < 4; i++) {
    await tester.pump(const Duration(milliseconds: 300));
  }
}

LeaderboardUser lbUser(
  String id,
  String name, {
  int xp = 0,
  int accuracy = 0,
  int solved = 0,
}) =>
    LeaderboardUser(
      userId: id,
      name: name,
      xp: xp,
      accuracy: accuracy,
      quizzesSolved: solved,
    );

void main() {
  group('analytics maths', () {
    test('totals normalise per attempt so counts produce the percent', () {
      final totals = analyticsTotals(const [
        CompletionModel(score: 15, totalQuestions: 10), // clamps to 10/10
        CompletionModel(score: -3, totalQuestions: 10), // clamps to 0/10
        CompletionModel(score: 5, totalQuestions: 0), // no questions: out
        CompletionModel(score: 5, totalQuestions: -2), // malformed: out
      ]);
      expect(totals.correct, 10);
      expect(totals.questions, 20);
      expect(totals.percent, 50);
    });

    test('score label never prints past its total or below zero', () {
      expect(analyticsScoreLabel(15, 10), '10 / 10');
      expect(analyticsScoreLabel(-2, 10), '0 / 10');
      expect(analyticsScoreLabel(3, -1), '0 / 0');
      expect(analyticsScoreLabel(3, 10), '3 / 10');
    });

    test('counted nouns follow the Arabic number', () {
      expect(analyticsAttemptsLabel(1), '1 محاولة');
      expect(analyticsAttemptsLabel(2), '2 محاولتان');
      expect(analyticsAttemptsLabel(5), '5 محاولات');
      expect(analyticsAttemptsLabel(12), '12 محاولة');
      expect(analyticsAttemptsLabel(-4), '0 محاولة');
      expect(analyticsStudentsLabel(3), '3 طلاب');
      expect(analyticsQuestionsLabel(11), '11 سؤالًا');
      expect(analyticsQuestionsLabel(4), '4 أسئلة');
    });

    test('a UTC stamp prints its local calendar day', () {
      final utc = DateTime.utc(2027, 1, 2, 23, 30);
      final local = utc.toLocal();
      expect(analyticsDateLabel(utc),
          contains('${local.day}/${local.month}/${local.year}'));
      expect(analyticsDateLabel(null), 'محاولة محفوظة');
    });

    test('duplicate teacher quizzes fold to the first row', () {
      const quiz = TeacherQuiz(
          id: 'q1', title: 'أ', category: '', classroomId: null, totalPlays: 0);
      const same = TeacherQuiz(
          id: 'q1', title: 'ب', category: '', classroomId: null, totalPlays: 9);
      const other = TeacherQuiz(
          id: 'q2', title: 'ج', category: '', classroomId: null, totalPlays: 0);
      final deduped = analyticsTeacherQuizzesDeduped([quiz, same, other]);
      expect(deduped.map((q) => q.id), ['q1', 'q2']);
      expect(deduped.first.title, 'أ');
    });

    test('duplicate categories merge with question-weighted accuracy', () {
      final merged = analyticsCategoriesMerged(const [
        AnalyticsCategory(
            category: 'تشريح', attempts: 1, accuracy: 100, questions: 10),
        AnalyticsCategory(
            category: 'تشريح', attempts: 3, accuracy: 50, questions: 30),
        AnalyticsCategory(
            category: '  ', attempts: -1, accuracy: 140, questions: -5),
      ]);
      expect(merged, hasLength(2));
      expect(merged.first.category, 'تشريح');
      expect(merged.first.attempts, 4);
      expect(merged.first.questions, 40);
      // (100*10 + 50*30) / 40 = 62.5 -> 63, not the plain mean 75.
      expect(merged.first.accuracy, 63);
      expect(merged.last.category, 'عام');
      expect(merged.last.attempts, 0);
      expect(merged.last.accuracy, 100);
    });

    test('duplicate students fold; percent follows the printed score', () {
      const student = TeacherStudentProgress(
        studentId: 's1',
        studentName: 'طالب',
        completed: true,
        attemptsCount: 1,
        score: 15,
        totalQuestions: 10,
        percent: 40, // disagrees with 15/10: the score wins
      );
      expect(analyticsStudentsDeduped([student, student]), hasLength(1));
      expect(analyticsStudentPercent(student), 100);
      const noTotal = TeacherStudentProgress(
        studentId: 's2',
        studentName: 'طالب',
        completed: true,
        attemptsCount: 1,
        percent: 140,
      );
      expect(analyticsStudentPercent(noTotal), 100);
    });

    test('attempt percent follows its printed score', () {
      const attempt = AnalyticsAttempt(
        quizId: 'q',
        quizTitle: 'اختبار',
        category: 'عام',
        score: 2,
        totalQuestions: 3,
        percent: 10,
      );
      expect(analyticsAttemptPercent(attempt), 67);
    });
  });

  group('leaderboard ranking', () {
    test('ties share a competition rank and order deterministically', () {
      final ranked = leaderboardRanked(
        [
          lbUser('b', 'بدر', xp: 100),
          lbUser('a', 'أحمد', xp: 100),
          lbUser('c', 'كريم', xp: 50),
          lbUser('d', 'دينا', xp: 50),
        ],
        LeaderboardCriteria.xp,
      );
      expect(ranked.map((e) => e.user.userId), ['a', 'b', 'd', 'c']);
      expect(ranked.map((e) => e.rank), [1, 1, 3, 3]);
    });

    test('duplicate ids fold to the strongest row', () {
      final ranked = leaderboardRanked(
        [
          lbUser('a', 'أحمد', xp: 10),
          lbUser('a', 'أحمد', xp: 90),
          lbUser('b', 'بدر', xp: 50),
        ],
        LeaderboardCriteria.xp,
      );
      expect(ranked, hasLength(2));
      expect(ranked.first.user.xp, 90);
      expect(ranked.first.rank, 1);
    });

    test('values sanitise and solved suffix counts in Arabic', () {
      final user = lbUser('a', 'أحمد', xp: -5, accuracy: 140, solved: -1);
      expect(leaderboardValue(user, LeaderboardCriteria.xp), 0);
      expect(leaderboardValue(user, LeaderboardCriteria.accuracy), 100);
      expect(leaderboardValue(user, LeaderboardCriteria.solved), 0);
      expect(leaderboardValueSuffix(LeaderboardCriteria.solved, 5), 'اختبارات');
      expect(leaderboardValueSuffix(LeaderboardCriteria.solved, 1), 'اختبار');
      expect(leaderboardValueSuffix(LeaderboardCriteria.xp, 5), 'XP');
    });

    testWidgets('stale-board notice shows above the rows', (tester) async {
      await tester.pumpWidget(host(LeaderboardView(
        users: [lbUser('a', 'أحمد', xp: 10)],
        loading: false,
        errorMessage: null,
        noticeMessage: 'التحديث ما كملش',
        onRetry: () {},
        criteria: LeaderboardCriteria.xp,
        onCriteria: (_) {},
      )));
      await settle(tester);
      expect(find.text('التحديث ما كملش'), findsOneWidget);
    });
  });

  group('achievements maths', () {
    test('accuracy is weighted like analytics, not a mean of ratios', () {
      // 1/1 plus 0/99: weighted 1%, mean-of-ratios would read 50%.
      expect(
        achievementsAccuracy(const [
          CompletionModel(score: 1, totalQuestions: 1),
          CompletionModel(score: 0, totalQuestions: 99),
        ]),
        1,
      );
    });

    test('no attempt with questions is null, not a zero score', () {
      expect(achievementsAccuracy(const []), isNull);
      expect(
        achievementsAccuracy(
            const [CompletionModel(score: 0, totalQuestions: 0)]),
        isNull,
      );
      expect(achievementsBestPercent(const []), isNull);
      expect(
        achievementsBestPercent(const [
          CompletionModel(score: 15, totalQuestions: 10),
          CompletionModel(score: 1, totalQuestions: 10),
        ]),
        100,
      );
    });

    test('badge count label follows the Arabic number', () {
      expect(achievementsBadgesLabel(5), '5 شارات');
      expect(achievementsBadgesLabel(1), '1 شارة');
      expect(achievementsBadgesLabel(-2), '0 شارة');
    });

    testWidgets('stale-shelf notice shows above the badges', (tester) async {
      await tester.pumpWidget(host(AchievementsView(
        profile: const ProfileModel(
          id: 'me',
          name: 'يوسف',
          customId: 'youssef',
          bio: '',
          location: '',
          photoUrl: '',
          isPremium: false,
          isFounder: false,
          xp: 0,
          createdQuizzes: [],
          completions: [],
        ),
        loading: false,
        errorMessage: null,
        noticeMessage: 'التحديث ما كملش',
        onRetry: () {},
      )));
      await settle(tester);
      expect(find.text('التحديث ما كملش'), findsOneWidget);
    });
  });
}
