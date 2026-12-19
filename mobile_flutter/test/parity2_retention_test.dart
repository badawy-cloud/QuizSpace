// Parity Pack 2: offers, public profile + follow, rewards depth and
// the daily quiz — model parsing against the Edge contracts, deep-link
// targets that now open real screens, and the pure views rendered with
// their claim/follow doors.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quizspace_mobile/design/qs_tokens.dart';
import 'package:quizspace_mobile/models/parity_models.dart';
import 'package:quizspace_mobile/models/profile_models.dart';
import 'package:quizspace_mobile/screens/daily_tasks_screen.dart';
import 'package:quizspace_mobile/screens/leaderboard_screen.dart';
import 'package:quizspace_mobile/screens/offers_screen.dart';
import 'package:quizspace_mobile/screens/public_profile_screen.dart';
import 'package:quizspace_mobile/services/deep_link_service.dart';
import 'package:quizspace_mobile/widgets/parity_widgets.dart';

Widget _app(Widget child, {bool dark = false}) => MaterialApp(
      theme: dark ? QsTheme.dark() : QsTheme.light(),
      builder: (context, inner) => Directionality(
        textDirection: TextDirection.rtl,
        child: inner ?? const SizedBox.shrink(),
      ),
      home: Scaffold(body: SafeArea(child: child)),
    );

void main() {
  group('offers', () {
    test('list rows carry no coupon code, detail does', () {
      final listed = OfferModel.fromMap(const {
        'id': 'o1',
        'slug': 'winter-sale',
        'title_ar': 'عرض الشتاء',
        'title_en': 'Winter sale',
        'body_ar': 'خصم على الباقة الماسية',
        'size': 'large',
        'has_coupon': true,
        'discount_percent': 40,
      });
      expect(listed.title, 'عرض الشتاء');
      expect(listed.hasCoupon, isTrue);
      expect(listed.couponCode, isNull);
      expect(listed.discountPercent, 40);

      final detail = OfferModel.fromMap(const {
        'id': 'o1',
        'slug': 'winter-sale',
        'title_ar': '',
        'title_en': 'Winter sale',
        'coupon_code': 'WINTER40',
        'discount_percent': 40,
      });
      expect(detail.title, 'Winter sale');
      expect(detail.couponCode, 'WINTER40');
      expect(detail.hasCoupon, isTrue);
    });

    testWidgets('list renders and taps through', (tester) async {
      OfferModel? opened;
      await tester.pumpWidget(_app(OffersView(
        offers: const [
          OfferModel(
            id: 'o1',
            slug: 'winter-sale',
            title: 'عرض الشتاء',
            body: 'خصم على الباقة الماسية لفترة محدودة.',
            hasCoupon: true,
            discountPercent: 40,
          ),
        ],
        loading: false,
        failed: false,
        onRefresh: () async {},
        onOpen: (offer) => opened = offer,
      )));
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.text('العروض'), findsOneWidget);
      expect(find.text('عرض الشتاء'), findsOneWidget);
      await tester.tap(find.text('عرض الشتاء'));
      expect(opened?.slug, 'winter-sale');
    });

    testWidgets('detail shows the code and the billing handoff note',
        (tester) async {
      String? copied;
      await tester.pumpWidget(_app(OfferDetailView(
        offer: const OfferModel(
          id: 'o1',
          slug: 'winter-sale',
          title: 'عرض الشتاء',
          body: 'خصم على الباقة الماسية.',
          hasCoupon: true,
          discountPercent: 40,
          couponCode: 'WINTER40',
        ),
        loading: false,
        errorMessage: null,
        onRetry: () async {},
        onCopyCoupon: (code) => copied = code,
        onUseCoupon: () {},
      )));
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.textContaining('WINTER40'), findsOneWidget);
      expect(find.textContaining('هيتعبّى جاهز في صفحة الاشتراكات'),
          findsOneWidget);
      await tester.tap(find.text('انسخ الكود'));
      expect(copied, 'WINTER40');
    });
  });

  group('public profile', () {
    test('payload parses stats, badges, quizzes and follow state', () {
      final profile = PublicProfile.fromPayload(const {
        'profile': {
          'uid': 'u2',
          'name': 'سارة محمود',
          'custom_id': 'sara',
          'location': 'القاهرة',
          'xp': 4200,
          'is_premium': true,
          'plan_name': 'الذهبية',
        },
        'is_self': false,
        'is_following': true,
        'social_visible': true,
        'followers_count': 128,
        'following_count': 64,
        'stats': {
          'quizzes': 12,
          'completions': 90,
          'accuracy': 87,
          'points': 1500,
          'level': 6,
        },
        'badges': [
          {
            'id': 'b1',
            'name_ar': 'المثابر',
            'earned_at': '2026-12-01T10:00:00Z'
          },
        ],
        'recent_quizzes': [
          {'id': 'q1', 'title': 'عواصم العالم', 'creator_id': 'u2'},
        ],
      });
      expect(profile.name, 'سارة محمود');
      expect(profile.isFollowing, isTrue);
      expect(profile.followersCount, 128);
      expect(profile.accuracy, 87);
      expect(profile.badges.single.earned, isTrue);
      expect(profile.recentQuizzes.single.id, 'q1');
    });

    test('hidden social stats stay null, never zero', () {
      final profile = PublicProfile.fromPayload(const {
        'profile': {'uid': 'u3', 'name': 'عضو'},
        'social_visible': false,
        'followers_count': null,
        'following_count': null,
        'stats': {'quizzes': null, 'accuracy': null},
      });
      expect(profile.socialVisible, isFalse);
      expect(profile.followersCount, isNull);
      expect(profile.quizzesCount, isNull);
      expect(profile.accuracy, isNull);
    });

    testWidgets('profile renders follow door and social counts',
        (tester) async {
      var toggled = false;
      await tester.pumpWidget(_app(PublicProfileView(
        profile: const PublicProfile(
          uid: 'u2',
          name: 'سارة محمود',
          customId: 'sara',
          bio: 'بحب الجغرافيا والعلوم.',
          xp: 4200,
          followersCount: 128,
          followingCount: 64,
          quizzesCount: 12,
          completionsCount: 90,
          accuracy: 87,
          level: 6,
          points: 1500,
        ),
        loading: false,
        errorMessage: null,
        followBusy: false,
        onRetry: () async {},
        onToggleFollow: () => toggled = true,
        onOpenFollowers: () {},
        onOpenFollowing: () {},
        onOpenQuiz: (_) {},
      )));
      await tester.pump(const Duration(milliseconds: 500));
      expect(find.text('سارة محمود'), findsWidgets);
      expect(find.text('تابع العضو'), findsOneWidget);
      await tester.tap(find.text('تابع العضو'));
      expect(toggled, isTrue);
    });

    testWidgets('leaderboard row tap opens the profile', (tester) async {
      tester.view.physicalSize = const Size(390, 1800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      LeaderboardUser? opened;
      await tester.pumpWidget(_app(LeaderboardView(
        users: const [
          LeaderboardUser(userId: 'u1', name: 'الأول', xp: 900),
          LeaderboardUser(userId: 'u2', name: 'الثاني', xp: 800),
          LeaderboardUser(userId: 'u3', name: 'الثالث', xp: 700),
          LeaderboardUser(userId: 'u4', name: 'الرابع', xp: 600),
        ],
        loading: false,
        errorMessage: null,
        onRetry: () {},
        criteria: LeaderboardCriteria.xp,
        onCriteria: (_) {},
        onOpenProfile: (user) => opened = user,
      )));
      await tester.pump(const Duration(milliseconds: 500));
      await tester.tap(find.bySemanticsLabel('ملف الرابع العام'));
      expect(opened?.userId, 'u4');
    });
  });

  group('rewards depth', () {
    test('summary parses challenges with progress and claimed state', () {
      final summary = RewardsSummary.fromPayload(const {
        'summary': {
          'points': 1500,
          'coins': 320,
          'level': 6,
          'daily_streak': 4,
          'vip_tier': 'gold',
          'next_level': {'level': 7, 'name_ar': 'المتقدم', 'min_points': 2000},
          'daily_challenges': [
            {
              'id': 'c1',
              'name_ar': 'حل اختبارين',
              'target': 2,
              'progress': 2,
              'points_reward': 30,
              'coins_reward': 10,
              'claimed': false,
            },
            {
              'id': 'c2',
              'name_ar': 'نتيجة كاملة',
              'target': 1,
              'progress': 0,
              'points_reward': 50,
              'coins_reward': 0,
              'claimed': true,
            },
          ],
          'daily_gift': {'claimed': true, 'day_number': 3},
        },
      });
      expect(summary.points, 1500);
      expect(summary.nextLevelMinPoints, 2000);
      expect(summary.dailyChallenges.first.claimable, isTrue);
      expect(summary.dailyChallenges.last.claimable, isFalse);
      expect(summary.giftClaimed, isTrue);
    });

    test('claim reasons are states, ledger labels are Arabic', () {
      final refused = ClaimResult.fromMap(
          const {'claimed': false, 'reason': 'not_complete'});
      expect(refused.claimed, isFalse);
      expect(refused.reason, 'not_complete');
      final entry = RewardLedgerEntry.fromMap(const {
        'id': 'l1',
        'points': 30,
        'coins': 10,
        'event_type': 'daily_challenge',
        'created_at': '2026-12-13T09:00:00Z',
      });
      expect(entry.label, 'تحدي يومي');
      final unknown = RewardLedgerEntry.fromMap(
          const {'id': 'l2', 'points': -5, 'event_type': 'mystery'});
      expect(unknown.label, 'حركة نقاط');
    });

    test('box status, claim and odds parse the database shapes', () {
      final status = DailyBoxStatus.fromMap(const {
        'claimed_today': true,
        'streak': 5,
        'next_available_at': '2026-12-14T00:00:00+02:00',
        'prize': {'rarity': 'gold', 'points': 80, 'coins': 40},
      });
      expect(status.claimedToday, isTrue);
      expect(status.prizeRarity, 'gold');
      expect(dailyBoxRarityLabel(status.prizeRarity), 'ذهبي');

      final odds = DailyBoxOdds.fromMap(const {
        'rarities': [
          {'rarity': 'ordinary', 'percent': 70},
          {'rarity': 'gold', 'percent': 25.5},
          {'rarity': 'diamond', 'percent': 4.5},
        ],
        'prizes': [
          {
            'id': 'coins_50',
            'rarity': 'ordinary',
            'type': 'coins',
            'percent': 35
          },
        ],
      });
      expect(odds.rarities.length, 3);
      expect(odds.rarities[1].percent, 25.5);
      expect(odds.prizes.single.id, 'coins_50');
    });

    testWidgets('daily tasks: claim doors only where complete', (tester) async {
      tester.view.physicalSize = const Size(390, 1800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      DailyChallenge? claimedChallenge;
      await tester.pumpWidget(_app(DailyTasksView(
        loading: false,
        summary: const RewardsSummary(
          points: 1500,
          coins: 320,
          level: 6,
          dailyChallenges: [
            DailyChallenge(
              id: 'c1',
              name: 'حل اختبارين',
              target: 2,
              progress: 2,
              pointsReward: 30,
              coinsReward: 10,
            ),
            DailyChallenge(
              id: 'c2',
              name: 'أنشئ اختبار',
              target: 1,
              progress: 0,
              pointsReward: 40,
            ),
          ],
        ),
        weekly: const [
          WeeklyTask(
            id: 'w1',
            name: 'أكمل ثلاثة اختبارات',
            target: 3,
            progress: 1,
            pointsReward: 75,
            coinsReward: 10,
          ),
        ],
        vip: const [
          VipWeeklyEntry(
              rank: 1, userId: 'u9', name: 'سارة', weeklyPoints: 400),
        ],
        box: const DailyBoxStatus(claimedToday: false, streak: 3),
        slot: const DailyQuizSlot(
          quizId: 'daily-u1-20000-03',
          title: 'التحدي اليومي — عواصم',
          questionsCount: 10,
          tier: 'gold',
        ),
        failed: const {},
        busy: const {},
        now: DateTime(2026, 12, 13, 12),
        onRefresh: () async {},
        onClaimChallenge: (challenge) => claimedChallenge = challenge,
        onClaimWeekly: (_) {},
        onClaimBox: () {},
        onShowOdds: () {},
        onShowLedger: () {},
        onRefreshDaily: () {},
        onOpenDaily: () {},
        onOpenProfile: (_) {},
      )));
      await tester.pump(const Duration(milliseconds: 500));
      expect(find.text('مهامي اليومية'), findsOneWidget);
      expect(find.textContaining('ابدأ التحدي'), findsOneWidget);
      // One claim door: the finished challenge only.
      expect(find.text('استلم المكافأة'), findsOneWidget);
      await tester.ensureVisible(find.text('استلم المكافأة'));
      await tester.tap(find.text('استلم المكافأة'));
      expect(claimedChallenge?.id, 'c1');
    });

    testWidgets('failed sections say so instead of vanishing', (tester) async {
      await tester.pumpWidget(_app(DailyTasksView(
        loading: false,
        summary: null,
        weekly: null,
        vip: null,
        box: null,
        slot: null,
        failed: const {'summary', 'weekly', 'vip', 'box', 'slot'},
        busy: const {},
        now: DateTime(2026, 12, 13, 12),
        onRefresh: () async {},
        onClaimChallenge: (_) {},
        onClaimWeekly: (_) {},
        onClaimBox: () {},
        onShowOdds: () {},
        onShowLedger: () {},
        onRefreshDaily: () {},
        onOpenDaily: () {},
        onOpenProfile: (_) {},
      )));
      await tester.pump(const Duration(milliseconds: 500));
      expect(find.textContaining('لسه بيتفعّل على السيرفر'), findsWidgets);
    });
  });

  group('daily quiz slot', () {
    test('open, answered and empty slots parse', () {
      final open = DailyQuizSlot.fromPayload(const {
        'empty': false,
        'tier': 'diamond',
        'slot': {
          'quiz_id': 'daily-u1-500000-07',
          'quiz': {
            'id': 'daily-u1-500000-07',
            'title': 'التحدي اليومي — تاريخ',
            'questions': [
              {
                'text': 'س١',
                'options': ['أ', 'ب']
              },
              {
                'text': 'س٢',
                'options': ['أ', 'ب']
              },
            ],
          },
          'refreshing': false,
          'refresh_interval_seconds': 3600,
          'seconds_until_refresh': 0,
          'answered': false,
        },
      });
      expect(open.hasQuiz, isTrue);
      expect(open.questionsCount, 2);
      expect(open.tierLabel, 'الماسية');

      final answered = DailyQuizSlot.fromPayload(const {
        'empty': false,
        'tier': 'free',
        'slot': {
          'quiz_id': null,
          'quiz': null,
          'seconds_until_refresh': 43200,
          'answered': true,
        },
      });
      expect(answered.hasQuiz, isFalse);
      expect(answered.coolingDown, isTrue);

      final empty = DailyQuizSlot.fromPayload(
          const {'empty': true, 'tier': 'free', 'slot': null});
      expect(empty.empty, isTrue);
      expect(empty.hasQuiz, isFalse);
    });

    test('countdown and date labels', () {
      expect(parityCountdownLabel(0), 'متاح دلوقتي');
      expect(parityCountdownLabel(3600), 'بعد 1 ساعة');
      expect(parityCountdownLabel(90000), 'بعد 1 يوم و1 ساعة');
      expect(
        parityDateLabel(DateTime(2026, 12, 13), now: DateTime(2026, 12, 13)),
        '13 ديسمبر',
      );
      expect(
        parityDateLabel(DateTime(2025, 1, 2), now: DateTime(2026, 12, 13)),
        '2 يناير 2025',
      );
    });
  });

  group('deep links open the new destinations', () {
    test('offers and daily-tasks are shell tabs now', () {
      expect(parseDeepLink('/#/dashboard/offers'),
          const DeepLinkTarget(DeepLinkKind.tab, 'offers'));
      expect(parseDeepLink('/#/dashboard/daily-tasks'),
          const DeepLinkTarget(DeepLinkKind.tab, 'daily-tasks'));
      expect(parseDeepLink('/#/daily'),
          const DeepLinkTarget(DeepLinkKind.tab, 'daily-tasks'));
      expect(parseDeepLink('https://quiz-space.live/#/offer/winter-sale'),
          const DeepLinkTarget(DeepLinkKind.offer, 'winter-sale'));
      expect(parseDeepLink('/#/offers'),
          const DeepLinkTarget(DeepLinkKind.offer, ''));
      expect(parseDeepLink('https://quiz-space.live/#/profile/member-9'),
          const DeepLinkTarget(DeepLinkKind.profile, 'member-9'));
    });
  });
}
