// Games/store rotation part C: malformed server payloads (NaN,
// Infinity, negatives, string numbers/booleans) in reward/billing
// models, expired/inactive coupons never advertised, and exactly-once
// keys for exchange, purchase and cash orders — locked across an
// ambiguous failure (even across closing the cash sheet), rotated
// after a definitive refusal.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quizspace_mobile/data/quizspace_repository.dart';
import 'package:quizspace_mobile/design/qs_tokens.dart';
import 'package:quizspace_mobile/models/billing_models.dart';
import 'package:quizspace_mobile/models/parity_depth3b_models.dart';
import 'package:quizspace_mobile/models/profile_models.dart';
import 'package:quizspace_mobile/models/reward_models.dart';
import 'package:quizspace_mobile/screens/rewards_depth_screen.dart';
import 'package:quizspace_mobile/screens/store_screen.dart';

StoreItem _item(String id,
        {String type = 'frame', int coins = 0, double egp = 0}) =>
    StoreItem(
      id: id,
      type: type,
      name: id,
      nameAr: 'عنصر $id',
      description: '',
      descriptionAr: '',
      pricePoints: 0,
      priceCoins: coins,
      priceEgp: egp,
      minPlan: 'free',
      featured: false,
      imageUrl: null,
      owned: false,
    );

class _Stub extends QuizSpaceRepository {
  _Stub(this.items)
      : super(
            supabaseUrl: 'https://offline.invalid', supabaseAnonKey: 'offline');

  List<StoreItem> items;
  final List<String?> exchangeKeys = [];
  final List<int> exchangeAmounts = [];
  Object? exchangeError;
  final List<String?> purchaseKeys = [];
  Object? purchaseError;
  final List<String> cashKeys = [];
  bool cashAmbiguousFirst = false;

  @override
  Future<BillingCatalog> loadBillingCatalog(
          {bool forceRefresh = false}) async =>
      const BillingCatalog(
        storePaymentMethods:
            PaymentDestinations(vodafoneNumber: '01000000000'),
        membership: MembershipStatus(status: 'free'),
      );

  @override
  Future<List<StoreCashOrder>> loadMyStoreOrders(
          {int limit = 20, int offset = 0}) async =>
      const [];

  @override
  Future<RewardBalance> loadRewardBalance() async =>
      const RewardBalance(stars: 10, coins: 900, points: 2000);

  @override
  Future<List<StoreItem>> loadStoreItems() async => items;

  @override
  Future<ProfileModel?> cachedOwnProfile() async => null;

  @override
  Future<ProfileModel> loadOwnProfile() async => const ProfileModel(
        id: 'me',
        name: 'يوسف',
        customId: 'youssef',
        bio: '',
        location: '',
        photoUrl: '',
        activeFrameId: '',
        isPremium: false,
        isFounder: false,
        xp: 0,
        createdQuizzes: [],
        completions: [],
      );

  @override
  Future<StarExchangeResult> exchangeStarsForCoins(int stars,
      {String? clientRequestId}) async {
    exchangeAmounts.add(stars);
    exchangeKeys.add(clientRequestId);
    final error = exchangeError;
    if (error != null) {
      exchangeError = null;
      throw error;
    }
    return StarExchangeResult(
        coinsAwarded: stars * 20, totalCoins: 1000, starsLeft: 10 - stars);
  }

  @override
  Future<StorePurchase> purchaseStoreItem(String itemId,
      {String? clientRequestId}) async {
    purchaseKeys.add(clientRequestId);
    final error = purchaseError;
    if (error != null) {
      purchaseError = null;
      throw error;
    }
    return const StorePurchase(ok: true, message: 'ok', coins: 780, points: 2000);
  }

  @override
  Future<StoreCashOrder> createStoreCashOrder({
    required String itemId,
    required String paymentMethod,
    String? paymentReference,
    String? receiptBase64,
    required String clientRequestId,
  }) async {
    cashKeys.add(clientRequestId);
    if (cashAmbiguousFirst && cashKeys.length == 1) {
      throw const OfflineNetworkException('timeout', ambiguous: true);
    }
    return StoreCashOrder(
        id: 'order_1', itemId: itemId, amountEgp: 60, status: 'pending');
  }
}

Future<void> _pump(WidgetTester tester, _Stub stub) async {
  tester.view.physicalSize = const Size(390 * 3, 2400 * 3);
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(MaterialApp(
    theme: QsTheme.light(),
    home: Scaffold(body: SafeArea(child: StoreScreen(repository: stub))),
  ));
  await tester.pump(const Duration(milliseconds: 300));
  await tester.pump(const Duration(milliseconds: 300));
}

Future<void> _tap(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.pump(const Duration(milliseconds: 60));
  await tester.tap(finder);
  await tester.pump(const Duration(milliseconds: 400));
  await tester.pump(const Duration(milliseconds: 400));
}

void main() {
  group('reward models survive malformed payloads', () {
    test('NaN/Infinity/string/negative balances and prices', () {
      final balance = RewardBalance.fromMap(const {
        'stars': 'NaN',
        'coins': double.infinity,
        'points': '-50',
      });
      expect(balance.stars, 0);
      expect(balance.coins, 0);
      expect(balance.points, 0);

      final item = StoreItem.fromMap(const {
        'id': 'f1',
        'item_type': 'frame',
        'price_coins': '99.9',
        'price_points': -5,
        'price_egp': 'Infinity',
        'owned': 'true',
        'is_featured': 1,
      });
      // Price rounds up, never quotes less than the server deducts.
      expect(item.priceCoins, 100);
      expect(item.pricePoints, 0);
      expect(item.priceEgp, 0);
      expect(item.owned, isTrue);
      expect(item.featured, isTrue);

      const nanPriced = StoreItem(
        id: 'f2',
        type: 'frame',
        name: 'x',
        nameAr: 'x',
        description: '',
        descriptionAr: '',
        pricePoints: 0,
        priceCoins: 0,
        priceEgp: double.nan,
        minPlan: 'free',
        featured: false,
        imageUrl: null,
        owned: false,
      );
      expect(nanPriced.free, isFalse);
      expect(nanPriced.pricedInCash, isFalse);

      final purchase = StorePurchase.fromMap(const {
        'success': 'true',
        'coins': 'NaN',
        'points': -10,
      });
      expect(purchase.ok, isTrue);
      expect(purchase.coins, isNull);
      expect(purchase.points, 0);
    });

    test('starsToCoins cannot wrap negative', () {
      expect(starsToCoins(1 << 62), greaterThan(0));
      expect(starsToCoins(-3), 0);
    });

    test('allowance sentinel survives, string booleans parse', () {
      final allowance = MiniGameAllowance.fromMap(const {
        'remainingPlays': -1,
        'maxDailyPlays': -1,
        'canPlay': 'true',
        'unlimited': 'true',
      });
      expect(allowance.unlimited, isTrue);
      expect(allowance.canPlay, isTrue);
    });
  });

  group('billing models survive malformed payloads', () {
    test('NaN percent/price do not throw; money label is sane', () {
      final verdict = CouponVerdict.fromMap(const {
        'valid': 'true',
        'discount_percent': 'NaN',
        'plan_price': 'Infinity',
        'amount_after': -5,
      });
      expect(verdict.valid, isTrue);
      expect(verdict.discountPercent, 0);
      expect(verdict.planPrice, 0);
      expect(verdict.amountAfter, 0);
      expect(verdict.isFullDiscount, isFalse);
      expect(billingMoneyLabel(double.nan), '0 جنيه');
      expect(billingMoneyLabel(-50), '0 جنيه');
      expect(billingMoneyLabel(double.infinity), '0 جنيه');
      // A negative amount after is not a full discount.
      const negative = CouponVerdict(
          valid: true, discountPercent: 100, planPrice: 150, amountAfter: -5);
      expect(negative.isFullDiscount, isFalse);
      final over = CouponVerdict.fromMap(const {
        'valid': true,
        'discount_percent': 150,
        'plan_price': 150,
        'amount_after': 0,
      });
      expect(over.discountPercent, 100);
      expect(over.isFullDiscount, isTrue);
    });

    test('expired/inactive/future coupons are not advertised', () {
      Map<String, dynamic> payload(Map<String, dynamic> coupon) =>
          {'active_coupon': coupon};
      final past =
          DateTime.now().subtract(const Duration(days: 1)).toIso8601String();
      final future =
          DateTime.now().add(const Duration(days: 1)).toIso8601String();
      expect(
          BillingCatalog.fromPayload(
                  payload({'code': 'X', 'percent': 10, 'valid_to': past}))
              .activeCoupon,
          isNull);
      expect(
          BillingCatalog.fromPayload(payload(
                  {'code': 'X', 'percent': 10, 'is_active': false}))
              .activeCoupon,
          isNull);
      expect(
          BillingCatalog.fromPayload(payload(
                  {'code': 'X', 'percent': 10, 'valid_from': future}))
              .activeCoupon,
          isNull);
      expect(
          BillingCatalog.fromPayload(
                  payload({'code': '', 'percent': 10})).activeCoupon,
          isNull);
      expect(
          BillingCatalog.fromPayload(
                  payload({'code': 'X', 'percent': 150})).activeCoupon,
          isNull);
      final live = BillingCatalog.fromPayload(
          payload({'code': 12345, 'percent': '40.9', 'valid_to': future}));
      expect(live.activeCoupon?.code, '12345');
      expect(live.activeCoupon?.percent, 40);
    });

    test('expired membership never lifts the plan gate', () {
      const expired = MembershipStatus(
        isPremium: true,
        planId: 'diamond',
        isLifetime: true,
        status: 'expired',
        isExpired: true,
      );
      expect(expired.isActiveNow, isFalse);
      expect(expired.hasGoldOrDiamondAccess, isFalse);
    });

    test('duplicate plans/trials dedupe; payment link rejects spaces', () {
      final catalog = BillingCatalog.fromPayload(const {
        'plans': [
          {'id': 'gold', 'name': 'Gold', 'price': '300'},
          {'id': 'gold', 'name': 'Gold again', 'price': 300},
        ],
        'trial_offers': [7, 7, 14],
      });
      expect(catalog.plans, hasLength(1));
      expect(catalog.trialOffers, [7, 14]);
      expect(sanitizedPaymentLink('https://ipn.eg/a b'), isNull);
      expect(sanitizedPaymentLink('https://ipn.eg/abc'),
          'https://ipn.eg/abc');
    });
  });

  testWidgets('exchange: ambiguous locks amount+key, other amount refused',
      (tester) async {
    final stub = _Stub([_item('frame_a', coins: 120)]);
    stub.exchangeError =
        const OfflineNetworkException('timeout', ambiguous: true);
    await _pump(tester, stub);

    await _tap(tester, find.bySemanticsLabel('حوّل 5 نجمة إلى 100 عملة'));
    expect(stub.exchangeAmounts, [5]);

    // A different amount would mint a second intent: refused locally.
    await _tap(tester, find.bySemanticsLabel('حوّل 10 نجمة إلى 200 عملة'));
    expect(stub.exchangeAmounts, [5]);
    expect(find.textContaining('نفس العدد'), findsOneWidget);

    // Same amount retries under the same key and lands.
    await _tap(tester, find.bySemanticsLabel('حوّل 5 نجمة إلى 100 عملة'));
    expect(stub.exchangeAmounts, [5, 5]);
    expect(stub.exchangeKeys[1], stub.exchangeKeys[0]);
    expect(find.textContaining('اتحوّلت'), findsOneWidget);
  });

  testWidgets('purchase: definitive refusal rotates key, ambiguous keeps it',
      (tester) async {
    final stub = _Stub([_item('frame_a', coins: 120)]);
    stub.purchaseError = const MobileSessionException('رفض واضح');
    await _pump(tester, stub);

    await _tap(tester, find.text('اشتري'));
    await _tap(tester, find.text('اشتري').last);
    expect(find.text('حاول تاني'), findsOneWidget);
    await _tap(tester, find.text('حاول تاني'));
    await _tap(tester, find.text('اشتري').last);
    expect(stub.purchaseKeys, hasLength(2));
    expect(stub.purchaseKeys[1], isNot(stub.purchaseKeys[0]));
  });

  testWidgets('purchase: ambiguous failure replays the same key',
      (tester) async {
    final stub = _Stub([_item('frame_a', coins: 120)]);
    stub.purchaseError =
        const OfflineNetworkException('timeout', ambiguous: true);
    await _pump(tester, stub);

    await _tap(tester, find.text('اشتري'));
    await _tap(tester, find.text('اشتري').last);
    expect(find.text('حاول تاني'), findsOneWidget);
    await _tap(tester, find.text('حاول تاني'));
    await _tap(tester, find.text('اشتري').last);
    expect(stub.purchaseKeys, hasLength(2));
    expect(stub.purchaseKeys[1], stub.purchaseKeys[0]);
  });

  testWidgets('cash order: closing after ambiguous keeps key+locked form',
      (tester) async {
    final stub = _Stub([_item('bundle_a', type: 'points_bundle', egp: 60)]);
    stub.cashAmbiguousFirst = true;
    await _pump(tester, stub);

    await _tap(tester, find.text('اطلب بالتحويل'));
    await tester.enterText(find.byType(TextField).last, '123456');
    await tester.pump(const Duration(milliseconds: 200));
    await _tap(tester, find.text('ابعت الطلب للمراجعة'));
    expect(find.textContaining('البيانات مقفولة'), findsOneWidget);

    // Close and reopen: same draft, reference restored and locked.
    await _tap(tester, find.bySemanticsLabel('إغلاق').last);
    await _tap(tester, find.text('اطلب بالتحويل'));
    final field = tester.widget<TextField>(find.byType(TextField).last);
    expect(field.controller?.text, '123456');
    expect(field.enabled, isFalse);

    await _tap(tester, find.text('ابعت الطلب للمراجعة'));
    expect(stub.cashKeys, hasLength(2));
    expect(stub.cashKeys[1], stub.cashKeys[0]);
    expect(find.text('اتسجّل طلبك'), findsOneWidget);
  });

  testWidgets('duplicate catalog rows render once', (tester) async {
    final stub = _Stub([_item('frame_a', coins: 120), _item('frame_a', coins: 120)]);
    await _pump(tester, stub);
    expect(find.text('عنصر frame_a'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('rewards view clamps negative streak/xp and NaN multiplier',
      (tester) async {
    tester.view.physicalSize = const Size(390 * 3, 2400 * 3);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(MaterialApp(
      theme: QsTheme.light(),
      home: Scaffold(
        body: RewardsDepthView(
          motivation: const MotivationStatus(
            streak: StreakStatus(
                currentStreak: -5, longestStreak: -2, protectionDays: -1),
            brain: BrainChallenge(question: 'س؟', attempted: true),
            happyHour: HappyHour(multiplier: double.nan),
          ),
          season: null,
          seasonError: 'مش متاح',
          xp: -100,
          brainController: TextEditingController(),
          onCheckIn: () {},
          onSubmitBrain: () {},
          onEnroll: () {},
          onRetry: () {},
          onOpenMember: (_) {},
        ),
      ),
    ));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.textContaining('NaN'), findsNothing);
    expect(find.textContaining('-5'), findsNothing);
    expect(find.textContaining('-100'), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
