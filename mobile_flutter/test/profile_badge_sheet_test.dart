// The shared badge detail sheet and the profile badge rail: progress is
// honest, tapping a badge explains how it was earned, locked badges say
// what remains.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quizspace_mobile/design/qs_tokens.dart';
import 'package:quizspace_mobile/models/profile_models.dart';
import 'package:quizspace_mobile/widgets/badge_detail_sheet.dart';
import 'package:quizspace_mobile/widgets/profile_badge_rail.dart';

ProfileModel profile({
  int solved = 0,
  int created = 0,
  bool premium = false,
  List<CompletionModel> completions = const [],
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
    xp: 0,
    createdQuizzes: [
      for (var i = 0; i < created; i++)
        QuizModel(id: 'q$i', title: 'اختبار $i'),
    ],
    completions: completions.isNotEmpty
        ? completions
        : [
            for (var i = 0; i < solved; i++)
              const CompletionModel(score: 5, totalQuestions: 10),
          ],
  );
}

Widget host(Widget child, {bool dark = false}) {
  return MaterialApp(
    theme: dark ? QsTheme.dark() : QsTheme.light(),
    home: Directionality(
      textDirection: TextDirection.rtl,
      child: Scaffold(body: SingleChildScrollView(child: child)),
    ),
  );
}

void main() {
  group('buildProfileBadges', () {
    test('five badges, all locked for a new account, progress at zero', () {
      final badges = buildProfileBadges(profile());
      expect(badges, hasLength(5));
      expect(badges.every((b) => !b.unlocked), isTrue);
      expect(badges[3].progressLabel, contains('0 من 3'));
    });

    test('conditions match the achievements screen', () {
      final badges = buildProfileBadges(profile(
        created: 1,
        premium: true,
        completions: const [
          CompletionModel(score: 10, totalQuestions: 10),
          CompletionModel(score: 5, totalQuestions: 10),
          CompletionModel(score: 5, totalQuestions: 10),
        ],
      ));
      expect(badges.map((b) => b.unlocked), [true, true, true, true, true]);
      expect(badges[1].progressValue, 100);
    });

    test('progress caps at the total and names what remains', () {
      final badges = buildProfileBadges(profile(solved: 2));
      expect(badges[0].unlocked, isTrue);
      expect(badges[3].unlocked, isFalse);
      expect(badges[3].progressValue, 2);
      expect(badges[3].progressLabel, contains('2 من 3'));
      final many = buildProfileBadges(profile(solved: 9));
      expect(many[3].progressValue, 3);
      expect(many[3].progressFraction, 1);
    });
  });

  testWidgets('rail shows count and tapping a badge opens its sheet',
      (tester) async {
    await tester.pumpWidget(host(
      Padding(
        padding: const EdgeInsets.all(16),
        child: ProfileBadgeRail(profile: profile(solved: 2)),
      ),
    ));
    await tester.pump(const Duration(milliseconds: 600));

    expect(find.text('شاراتي'), findsOneWidget);
    expect(find.text('1 من 5 مفتوحة'), findsOneWidget);

    await tester.tap(find.text('كاسر حواجز الوقت'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));

    // The sheet: how to earn it, honest progress, locked state.
    expect(find.text('إزاي تكسبها'), findsOneWidget);
    expect(find.textContaining('حلّ 3 اختبارات'), findsOneWidget);
    expect(find.textContaining('2 من 3'), findsOneWidget);
    expect(find.text('مقفولة'), findsOneWidget);
  });

  testWidgets('unlocked badge sheet says it is open', (tester) async {
    final badge = buildProfileBadges(profile(solved: 1)).first;
    await tester.pumpWidget(host(BadgeDetailSheet(badge: badge)));
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('أول الغيث'), findsOneWidget);
    expect(find.text('مفتوحة'), findsOneWidget);
    expect(find.textContaining('+50 XP'), findsOneWidget);
  });

  testWidgets('sheet renders in dark without overflow at 360 wide',
      (tester) async {
    tester.view.physicalSize = const Size(360 * 2, 800 * 2);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final badge = buildProfileBadges(profile()).last;
    await tester.pumpWidget(host(BadgeDetailSheet(badge: badge), dark: true));
    await tester.pump(const Duration(milliseconds: 400));
    expect(tester.takeException(), isNull);
    expect(find.text('التاج الذهبي المعتمد'), findsOneWidget);
  });
}
