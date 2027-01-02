// Home/dashboard rotation, 2nd pass (offers + daily tasks): absurd
// discounts/balances, whitespace coupons, refresh keeping loaded
// content, VIP tier/rank display, ledger zero rows and odds dedupe.
// Pure logic and pure views only — no Firebase, no repository.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quizspace_mobile/design/qs_tokens.dart';
import 'package:quizspace_mobile/models/parity_models.dart';
import 'package:quizspace_mobile/screens/daily_tasks_screen.dart';
import 'package:quizspace_mobile/screens/offers_screen.dart';

Widget _wrap(Widget child) => MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: QsTheme.light(),
      locale: const Locale('ar'),
      builder: (context, child) => Directionality(
        textDirection: TextDirection.rtl,
        child: child!,
      ),
      home: Scaffold(body: SafeArea(child: child)),
    );

OfferModel _offer({
  String slug = 'sale',
  String title = 'عرض',
  bool hasCoupon = false,
  int? discountPercent,
  String? couponCode,
}) =>
    OfferModel(
      id: slug,
      slug: slug,
      title: title,
      body: '',
      hasCoupon: hasCoupon,
      discountPercent: discountPercent,
      couponCode: couponCode,
    );

void main() {
  group('offersShown / offerTitle', () {
    test('slug-less and duplicated offers do not print', () {
      final shown = offersShown([
        _offer(slug: 'a'),
        _offer(slug: ''),
        _offer(slug: '  '),
        _offer(slug: 'a', title: 'مكرر'),
        _offer(slug: 'b'),
      ]);
      expect(shown.map((o) => o.slug), ['a', 'b']);
    });

    test('blank title falls back, real title trims', () {
      expect(offerTitle(_offer(title: '  ')), 'عرض من المنصة');
      expect(offerTitle(_offer(title: '  خصم الشتاء ')), 'خصم الشتاء');
    });
  });

  group('offerCouponCode / offerDiscountPercent', () {
    test('whitespace-only code is no code; real code trims', () {
      expect(offerCouponCode(_offer(couponCode: '   ')), isNull);
      expect(offerCouponCode(_offer()), isNull);
      expect(offerCouponCode(_offer(couponCode: ' SAVE10 ')), 'SAVE10');
    });

    test('absurd discounts never print as a live promise', () {
      for (final bad in [0, -20, 101, 150]) {
        expect(
            offerDiscountPercent(_offer(hasCoupon: true, discountPercent: bad)),
            isNull,
            reason: '$bad');
      }
      expect(offerDiscountPercent(_offer(hasCoupon: true, discountPercent: 40)),
          40);
      expect(
          offerDiscountPercent(_offer(hasCoupon: true, discountPercent: 100)),
          100);
    });

    test('discount without a coupon stays hidden, code alone shows it', () {
      expect(offerDiscountPercent(_offer(discountPercent: 40)), isNull);
      expect(
          offerDiscountPercent(
              _offer(discountPercent: 40, couponCode: 'SAVE10')),
          40);
    });
  });

  group('dailyRewardText / dailyBoxPrizeText', () {
    test('only positive parts print', () {
      expect(dailyRewardText(points: 10, coins: 5), '10 نقطة و5 عملة');
      expect(dailyRewardText(points: 10, coins: 0), '10 نقطة');
      expect(dailyRewardText(points: 0, coins: 5), '5 عملة');
      expect(dailyRewardText(points: 10, coins: -5), '10 نقطة');
      expect(dailyRewardText(points: -1, coins: 0), '');
    });

    test('box prize with a malformed negative part stays honest', () {
      expect(
          dailyBoxPrizeText(const DailyBoxClaim(
              claimed: true, prizePoints: 30, prizeCoins: -2)),
          '30 نقطة');
    });
  });

  group('dailyVipTierLabel / dailyVipShown', () {
    test("'none' and blank tiers print nothing, known keys read Arabic", () {
      expect(dailyVipTierLabel('none'), isNull);
      expect(dailyVipTierLabel(' None '), isNull);
      expect(dailyVipTierLabel(''), isNull);
      expect(dailyVipTierLabel(null), isNull);
      expect(dailyVipTierLabel('gold'), 'VIP الذهبي');
      expect(dailyVipTierLabel('diamond'), 'VIP الماسي');
    });

    test('rank decides the top five, not arrival order', () {
      VipWeeklyEntry entry(int rank, String uid, {bool me = false}) =>
          VipWeeklyEntry(
              rank: rank,
              userId: uid,
              name: uid,
              weeklyPoints: 100 - rank,
              isMe: me);
      final shown = dailyVipShown([
        entry(7, 'u7', me: true),
        entry(3, 'u3'),
        entry(1, 'u1'),
        entry(6, 'u6'),
        entry(2, 'u2'),
        entry(5, 'u5'),
        entry(4, 'u4'),
        entry(0, 'u0'),
      ]);
      expect(shown.map((e) => e.rank), [1, 2, 3, 4, 5, 7]);
    });
  });

  group('dailyLedgerAmount', () {
    RewardLedgerEntry row(int points, int coins) => RewardLedgerEntry(
        id: 'x', points: points, coins: coins, eventType: 'daily_challenge');

    test('zero movement is neutral, not a deduction', () {
      final amount = dailyLedgerAmount(row(0, 0));
      expect(amount.neutral, isTrue);
      expect(amount.positive, isFalse);
      expect(amount.main, '0 نقطة');
      expect(amount.secondary, isNull);
    });

    test('mixed signs keep both parts', () {
      final amount = dailyLedgerAmount(row(-10, 5));
      expect(amount.main, '-10 نقطة');
      expect(amount.secondary, '+5 عملة');
      expect(amount.positive, isFalse);
    });

    test('coins-only movement reads as coins', () {
      final amount = dailyLedgerAmount(row(0, -3));
      expect(amount.main, '-3 عملة');
      expect(amount.positive, isFalse);
    });
  });

  group('balances, shown rows and odds', () {
    test('negative balance/level clamp for display', () {
      final shown = dailyBalanceShown(
          const RewardsSummary(points: -50, coins: -3, level: 0));
      expect(shown.points, 0);
      expect(shown.coins, 0);
      expect(shown.level, 1);
    });

    test('challenges/tasks: one row per id, id-less rows dropped', () {
      final challenges = dailyChallengesShown(const [
        DailyChallenge(id: 'a', name: 'أ'),
        DailyChallenge(id: 'a', name: 'مكرر'),
        DailyChallenge(id: ' ', name: 'بلا معرف'),
      ]);
      expect(challenges.map((c) => c.name), ['أ']);
      final tasks = weeklyTasksShown(const [
        WeeklyTask(id: 'w', name: 'مهمة'),
        WeeklyTask(id: 'w', name: 'مكررة'),
        WeeklyTask(id: '', name: 'بلا معرف'),
      ]);
      expect(tasks.map((t) => t.name), ['مهمة']);
    });

    test('odds dedupe by rarity and prize id', () {
      final shown = dailyOddsShown(const DailyBoxOdds(
        rarities: [
          (rarity: 'gold', percent: 10),
          (rarity: 'gold', percent: 99),
        ],
        prizes: [
          (id: 'coins_50', rarity: 'gold', type: 'coins', percent: 5),
          (id: 'coins_50', rarity: 'gold', type: 'coins', percent: 50),
        ],
      ));
      expect(shown.rarities.single.percent, 10);
      expect(shown.prizes.single.percent, 5);
    });
  });

  group('countdown copy without a future deadline', () {
    test('claimed box does not promise «بعد أقل من دقيقة» forever', () {
      expect(dailyBoxClaimedText(rarity: 'gold', secondsLeft: 0),
          contains('نص الليل'));
      expect(dailyBoxClaimedText(rarity: 'gold', secondsLeft: 3600),
          contains('بعد'));
      expect(dailyBoxClaimedText(secondsLeft: 0), isNot(contains('(')));
    });

    test('answered slot invites the refresh once cooldown expired', () {
      expect(dailyQuizAnsweredText(0), contains('جهّز'));
      expect(dailyQuizAnsweredText(600), contains('بعد'));
    });
  });

  testWidgets('offers refresh/failure keeps loaded offers on screen',
      (tester) async {
    for (final (loading, failed) in [(true, false), (false, true)]) {
      await tester.pumpWidget(_wrap(OffersView(
        offers: [_offer(title: 'عرض الشتاء')],
        loading: loading,
        failed: failed,
        onRefresh: () async {},
        onOpen: (_) {},
      )));
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.text('عرض الشتاء'), findsOneWidget);
      expect(find.text('نجهّز العروض لك…'), findsNothing);
      expect(find.text('تعذر تحميل العروض'), findsNothing);
    }
  });

  testWidgets('absurd discount seal and blank coupon ticket stay hidden',
      (tester) async {
    await tester.pumpWidget(_wrap(OfferDetailView(
      offer: _offer(
          title: 'عرض',
          hasCoupon: true,
          discountPercent: 150,
          couponCode: '  '),
      loading: false,
      errorMessage: null,
      onRetry: () async {},
      onCopyCoupon: (_) {},
      onUseCoupon: () {},
    )));
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.textContaining('150%'), findsNothing);
    expect(find.text('كود الكوبون'), findsNothing);
    expect(find.text('استخدم الكوبون في الاشتراك'), findsNothing);
    expect(
        find.text('الكوبون المرتبط بالعرض ده مش نشط دلوقتي.'), findsOneWidget);
  });

  testWidgets('daily tasks refresh keeps sections; negative points clamp',
      (tester) async {
    await tester.pumpWidget(_wrap(DailyTasksView(
      loading: true,
      summary: const RewardsSummary(points: -50),
      weekly: const [],
      vip: const [],
      box: const DailyBoxStatus(),
      slot: const DailyQuizSlot(),
      failed: const {},
      busy: const {},
      now: DateTime(2027, 1, 2, 12),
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
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('نجهّز مهامك…'), findsNothing);
    expect(find.textContaining('-50'), findsNothing);
  });

  testWidgets('empty odds sheet says so instead of a blank body',
      (tester) async {
    await tester.pumpWidget(_wrap(const OddsSheetView(
      odds: DailyBoxOdds(),
      loading: false,
      failed: false,
    )));
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.textContaining('الاحتمالات لسه مش متاحة'), findsOneWidget);
  });

  testWidgets('zero ledger row reads neutral', (tester) async {
    await tester.pumpWidget(_wrap(LedgerSheetView(
      entries: const [
        RewardLedgerEntry(
            id: 'z', points: 0, coins: 0, eventType: 'daily_challenge'),
      ],
      loading: false,
      loadingMore: false,
      failed: false,
      hasMore: false,
      onLoadMore: () {},
    )));
    await tester.pump(const Duration(milliseconds: 400));
    // QsBidiText isolates the digits, so match by containment.
    expect(find.textContaining('0'), findsWidgets);
    expect(find.byIcon(Icons.arrow_downward_rounded), findsNothing);
    expect(find.byIcon(Icons.remove_rounded), findsOneWidget);
  });
}
