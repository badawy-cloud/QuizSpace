// Parity Pack 2 captures: offers, offer detail, public profile,
// followers, daily tasks, odds + ledger sheets at phone width, light
// and dark. Review artifacts written to ../../shots/phase3/parity2/
// (outside the repo), not committed goldens.
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quizspace_mobile/design/qs_tokens.dart';
import 'package:quizspace_mobile/models/parity_models.dart';
import 'package:quizspace_mobile/models/profile_models.dart';
import 'package:quizspace_mobile/screens/daily_tasks_screen.dart';
import 'package:quizspace_mobile/screens/offers_screen.dart';
import 'package:quizspace_mobile/screens/public_profile_screen.dart';

const _shot = Key('shot');
const _outDir = '../../shots/phase3/parity2';

Widget _offers() => OffersView(
      offers: const [
        OfferModel(
          id: 'o1',
          slug: 'winter-sale',
          title: 'عرض الشتاء على الباقة الماسية',
          body: 'خصم كبير على الاشتراك الشهري والسنوي لفترة محدودة، '
              'مع كل مزايا الباقة الماسية من أول يوم.',
          size: 'large',
          hasCoupon: true,
          discountPercent: 40,
        ),
        OfferModel(
          id: 'o2',
          slug: 'back-to-study',
          title: 'رجعنا للمذاكرة',
          body: 'باقة الطالب بسعر خاص طول الترم.',
          size: 'medium',
          hasCoupon: true,
          discountPercent: 25,
        ),
        OfferModel(
          id: 'o3',
          slug: 'weekend',
          title: 'عرض نهاية الأسبوع',
          body: 'نجوم إضافية مع كل اختبار تنهيه يوم الجمعة.',
          size: 'small',
        ),
      ],
      loading: false,
      failed: false,
      onRefresh: () async {},
      onOpen: (_) {},
    );

Widget _offerDetail() => OfferDetailView(
      offer: const OfferModel(
        id: 'o1',
        slug: 'winter-sale',
        title: 'عرض الشتاء على الباقة الماسية',
        body: 'خصم 40% على الاشتراك الشهري والسنوي لفترة محدودة. '
            'الكوبون بيشتغل مرة واحدة لكل حساب، وبيتفعّل على طول '
            'بعد إتمام الاشتراك.',
        size: 'large',
        hasCoupon: true,
        discountPercent: 40,
        couponCode: 'WINTER40',
      ),
      loading: false,
      errorMessage: null,
      onRetry: () async {},
      onCopyCoupon: (_) {},
      onUseCoupon: () {},
    );

Widget _profile() => PublicProfileView(
      profile: PublicProfile(
        uid: 'u2',
        name: 'سارة محمود عبد الرحمن',
        customId: 'sara.m',
        bio: 'طالبة طب بيطري، بحب الجغرافيا وأسئلة العلوم. '
            'بجهّز اختبارات مراجعة كل أسبوع.',
        location: 'القاهرة، مصر',
        xp: 12480,
        isPremium: true,
        planName: 'الذهبية',
        createdAt: DateTime(2025, 9, 4),
        followersCount: 128,
        followingCount: 64,
        quizzesCount: 23,
        completionsCount: 412,
        accuracy: 87,
        level: 9,
        points: 5320,
        coins: 840,
        dailyStreak: 12,
        vipTier: 'gold',
        badges: [
          RewardBadgeModel(
              id: 'b1', name: 'المثابر', earnedAt: DateTime(2026, 11, 2)),
          RewardBadgeModel(
              id: 'b2',
              name: 'نجم الجغرافيا',
              earnedAt: DateTime(2026, 11, 18)),
          RewardBadgeModel(
              id: 'b3', name: 'أسبوع كامل', earnedAt: DateTime(2026, 12, 1)),
        ],
        recentQuizzes: [
          QuizModel(
            id: 'q1',
            title: 'عواصم العالم الكبرى وأنهارها',
            description: 'مراجعة سريعة قبل الامتحان.',
            creatorName: 'سارة محمود',
            category: 'جغرافيا',
            totalPlays: 128,
            averageRating: 4.6,
            questionsCount: 20,
          ),
          QuizModel(
            id: 'q2',
            title: 'تشريح الجهاز الهضمي في المجترات',
            description: 'أسئلة مركزة للمراجعة.',
            creatorName: 'سارة محمود',
            category: 'طب بيطري',
            totalPlays: 64,
            averageRating: 4.8,
            questionsCount: 15,
          ),
        ],
      ),
      loading: false,
      errorMessage: null,
      followBusy: false,
      onRetry: () async {},
      onToggleFollow: () {},
      onOpenFollowers: () {},
      onOpenFollowing: () {},
      onOpenQuiz: (_) {},
    );

Widget _followers() => FollowListView(
      users: const [
        FollowUser(
            uid: 'u1', name: 'يوسف بدوي', customId: 'youssef', isSelf: true),
        FollowUser(
            uid: 'u3',
            name: 'أحمد الشاذلي',
            customId: 'ahmed.sh',
            isFollowing: true),
        FollowUser(uid: 'u4', name: 'منى خالد', customId: 'mona'),
        FollowUser(uid: 'u5', name: 'عمر فاروق', customId: 'omar.f'),
      ],
      loading: false,
      errorMessage: null,
      followers: true,
      memberName: 'سارة محمود',
      onRetry: () async {},
      onOpen: (_) {},
    );

Widget _daily() => DailyTasksView(
      loading: false,
      summary: const RewardsSummary(
        points: 5320,
        coins: 840,
        level: 9,
        dailyStreak: 12,
        vipTier: 'gold',
        currentLevelName: 'المتقدم',
        nextLevelName: 'الخبير',
        nextLevelMinPoints: 6000,
        currentVipName: 'الذهبية',
        dailyChallenges: [
          DailyChallenge(
            id: 'c1',
            name: 'حل اختبارين النهاردة',
            description: 'أي اختبارين من الاستكشاف.',
            target: 2,
            progress: 2,
            pointsReward: 30,
            coinsReward: 10,
          ),
          DailyChallenge(
            id: 'c2',
            name: 'نتيجة 80% أو أكتر',
            target: 1,
            progress: 0,
            pointsReward: 50,
            coinsReward: 15,
          ),
          DailyChallenge(
            id: 'c3',
            name: 'أنشئ اختبار جديد',
            target: 1,
            progress: 1,
            pointsReward: 40,
            claimed: true,
          ),
        ],
      ),
      weekly: const [
        WeeklyTask(
          id: 'w1',
          name: 'أكمل عشرة اختبارات الأسبوع ده',
          description: 'كل اختبار بيقرّبك من المكافأة.',
          target: 10,
          progress: 6,
          pointsReward: 200,
          coinsReward: 50,
        ),
        WeeklyTask(
          id: 'w2',
          name: 'ثلاث نتائج كاملة',
          target: 3,
          progress: 3,
          pointsReward: 150,
          coinsReward: 30,
        ),
      ],
      vip: const [
        VipWeeklyEntry(
            rank: 1,
            userId: 'u9',
            name: 'سارة محمود',
            vipTier: 'gold',
            weeklyPoints: 940),
        VipWeeklyEntry(
            rank: 2,
            userId: 'u8',
            name: 'أحمد الشاذلي',
            vipTier: 'diamond',
            weeklyPoints: 860),
        VipWeeklyEntry(
            rank: 3,
            userId: 'u1',
            name: 'يوسف بدوي',
            vipTier: 'gold',
            weeklyPoints: 720,
            isMe: true),
      ],
      box: DailyBoxStatus(
        claimedToday: false,
        streak: 4,
        nextAvailableAt: DateTime(2026, 12, 14),
      ),
      slot: const DailyQuizSlot(
        quizId: 'daily-u1-20000-03',
        title: 'التحدي اليومي — عواصم وأنهار',
        questionsCount: 10,
        tier: 'gold',
        secondsUntilRefresh: 7200,
      ),
      failed: const {},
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
    );

Widget _odds() => const OddsSheetView(
      odds: DailyBoxOdds(
        rarities: [
          (rarity: 'ordinary', percent: 70),
          (rarity: 'gold', percent: 25.5),
          (rarity: 'diamond', percent: 4.5),
        ],
        prizes: [
          (id: 'coins_50', rarity: 'ordinary', type: 'coins', percent: 35),
          (id: 'points_80', rarity: 'gold', type: 'points', percent: 12.5),
          (
            id: 'membership_7d',
            rarity: 'diamond',
            type: 'membership',
            percent: 1.5
          ),
        ],
      ),
      loading: false,
      failed: false,
    );

Widget _ledger() => LedgerSheetView(
      entries: [
        RewardLedgerEntry(
          id: 'l1',
          points: 30,
          coins: 10,
          eventType: 'daily_challenge',
          createdAt: DateTime(2026, 12, 13, 9, 15),
        ),
        RewardLedgerEntry(
          id: 'l2',
          points: 80,
          coins: 40,
          eventType: 'daily_reward_box',
          createdAt: DateTime(2026, 12, 12, 8, 2),
        ),
        RewardLedgerEntry(
          id: 'l3',
          points: 25,
          coins: 0,
          eventType: 'quiz_completion',
          createdAt: DateTime(2026, 12, 12, 7, 40),
        ),
        RewardLedgerEntry(
          id: 'l4',
          points: -100,
          coins: 0,
          eventType: 'store_purchase',
          createdAt: DateTime(2026, 12, 11, 20, 5),
        ),
      ],
      loading: false,
      loadingMore: false,
      failed: false,
      hasMore: true,
      onLoadMore: () {},
    );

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
  final icons =
      '${Platform.environment['HOME']}/workspace/quiz-space-work/tools/'
      'flutter-3.35.3/bin/cache/artifacts/material_fonts/'
      'MaterialIcons-Regular.otf';
  if (File(icons).existsSync()) {
    final loader = FontLoader('MaterialIcons')
      ..addFont(
          Future.value(ByteData.sublistView(File(icons).readAsBytesSync())));
    await loader.load();
  }
}

Future<void> _shoot(WidgetTester tester, String name) async {
  await tester.runAsync(() async {
    final boundary =
        tester.renderObject<RenderRepaintBoundary>(find.byKey(_shot));
    final image = await boundary.toImage(pixelRatio: 1.5);
    final data = await image.toByteData(format: ui.ImageByteFormat.png);
    Directory(_outDir).createSync(recursive: true);
    File('$_outDir/$name').writeAsBytesSync(data!.buffer.asUint8List());
    image.dispose();
    debugPrint('capture: $_outDir/$name');
  });
}

Future<void> _render(
  WidgetTester tester,
  Widget screen,
  String name, {
  required ThemeData theme,
  double width = 390,
}) async {
  tester.view.physicalSize = Size(width * 2, 844 * 2);
  tester.view.devicePixelRatio = 2;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(RepaintBoundary(
    key: _shot,
    child: MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: theme,
      locale: const Locale('ar'),
      builder: (context, child) => Directionality(
        textDirection: TextDirection.rtl,
        child: child!,
      ),
      home: Scaffold(body: SafeArea(child: screen)),
    ),
  ));
  for (var i = 0; i < 4; i++) {
    await tester.pump(const Duration(milliseconds: 300));
  }
  await _shoot(tester, name);
}

void main() {
  setUpAll(_loadFonts);

  for (final (label, theme) in [
    ('light', QsTheme.light()),
    ('dark', QsTheme.dark()),
  ]) {
    testWidgets('offers $label 390', (tester) async {
      await _render(tester, _offers(), 'offers-$label-390.png', theme: theme);
    });
    testWidgets('offer detail $label 390', (tester) async {
      await _render(tester, _offerDetail(), 'offer-detail-$label-390.png',
          theme: theme);
    });
    testWidgets('public profile $label 390', (tester) async {
      await _render(tester, _profile(), 'public-profile-$label-390.png',
          theme: theme);
    });
    testWidgets('followers $label 390', (tester) async {
      await _render(tester, _followers(), 'followers-$label-390.png',
          theme: theme);
    });
    testWidgets('daily tasks $label 390', (tester) async {
      await _render(tester, _daily(), 'daily-tasks-$label-390.png',
          theme: theme);
    });
    testWidgets('odds sheet $label 390', (tester) async {
      await _render(tester, _odds(), 'odds-sheet-$label-390.png', theme: theme);
    });
    testWidgets('ledger sheet $label 390', (tester) async {
      await _render(tester, _ledger(), 'ledger-sheet-$label-390.png',
          theme: theme);
    });
    testWidgets('daily tasks $label 360', (tester) async {
      await _render(tester, _daily(), 'daily-tasks-$label-360.png',
          theme: theme, width: 360);
    });
    testWidgets('public profile $label 360', (tester) async {
      await _render(tester, _profile(), 'public-profile-$label-360.png',
          theme: theme, width: 360);
    });
    testWidgets('offers $label 360', (tester) async {
      await _render(tester, _offers(), 'offers-$label-360.png',
          theme: theme, width: 360);
    });
  }
}
