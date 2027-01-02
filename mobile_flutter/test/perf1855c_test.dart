// Performance rotation slice C (store/billing/rewards/referral):
// lazy request history, bounded leaderboard rendering, and the
// display guards for malformed figures.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quizspace_mobile/design/qs_tokens.dart';
import 'package:quizspace_mobile/models/billing_models.dart';
import 'package:quizspace_mobile/models/parity_depth3b_models.dart';
import 'package:quizspace_mobile/screens/billing_screen.dart';
import 'package:quizspace_mobile/screens/referral_screen.dart';
import 'package:quizspace_mobile/screens/rewards_depth_screen.dart';
import 'package:quizspace_mobile/screens/store_screen.dart';
import 'package:quizspace_mobile/widgets/billing_widgets.dart';

Widget _app(Widget child) => MaterialApp(
      theme: QsTheme.light(),
      builder: (context, child) => Directionality(
        textDirection: TextDirection.rtl,
        child: child!,
      ),
      home: Scaffold(body: SafeArea(child: child)),
    );

void main() {
  group('pure guards', () {
    test('dedupeBillingRequests keeps first, keeps id-less rows', () {
      const rows = [
        BillingRequest(id: 'a', planName: 'first'),
        BillingRequest(id: 'a', planName: 'duplicate'),
        BillingRequest(id: '', planName: 'id-less one'),
        BillingRequest(id: '', planName: 'id-less two'),
        BillingRequest(id: ' b ', planName: 'spaced'),
        BillingRequest(id: 'b', planName: 'spaced duplicate'),
      ];
      final result = dedupeBillingRequests(rows);
      expect(result.map((r) => r.planName),
          ['first', 'id-less one', 'id-less two', 'spaced']);
    });

    test('billingTrialOffers drops non-positive and duplicates', () {
      expect(billingTrialOffers([7, 0, -3, 14, 7, 30]), [7, 14, 30]);
      expect(billingTrialOffers(const []), isEmpty);
    });

    test('storeSafeCount floors negatives and null', () {
      expect(storeSafeCount(-5), 0);
      expect(storeSafeCount(null), 0);
      expect(storeSafeCount(42), 42);
    });

    test('referral counts floor and cap at the monthly limit', () {
      expect(referralSafeCount(-1), 0);
      expect(referralSafeCount(3), 3);
      expect(referralMonthCount(7, 5), 5);
      expect(referralMonthCount(3, 5), 3);
      expect(referralMonthCount(-2, 5), 0);
      // No cap recorded: the month count stands as reported.
      expect(referralMonthCount(7, 0), 7);
    });
  });

  testWidgets('billing history builds lazily, not the whole list',
      (tester) async {
    final requests = [
      for (var i = 0; i < 60; i++)
        BillingRequest(
          id: 'req-$i',
          planName: 'باقة $i',
          status: 'pending',
          amount: 150,
        ),
    ];
    await tester.pumpWidget(_app(BillingView(
      catalog: const BillingCatalog(
        plans: [
          BillingPlan(
              id: 'silver', name: 'Silver', nameAr: 'الفضية', price: 150),
        ],
        paymentMethods: PaymentDestinations(instapayHandle: 'x@instapay'),
      ),
      requests: requests,
      requestsHasMore: true,
      onLoadMoreRequests: () {},
      loading: false,
      failed: false,
      onRefresh: () async {},
      onValidateCoupon: (code, planId) async => const CouponVerdict(
        valid: false,
        discountPercent: 0,
        planPrice: 150,
        amountAfter: 150,
      ),
      onSubmit: ({
        required planId,
        required method,
        couponCode,
        receiptBase64,
        required clientRequestId,
      }) async =>
          const BillingSubmitResult(requestId: 'r', status: 'pending'),
      onRequestTrial: (days, key) async =>
          const BillingSubmitResult(requestId: 'r', status: 'pending'),
    )));
    await tester.pump();
    // The wizard header fills the first viewport; none (or only a
    // cache-extent few) of the 60 history rows may be built yet.
    final built = find.byType(BillingHistoryRow).evaluate().length;
    expect(built, lessThan(60));
    // Scrolling to the end still reaches the last request.
    await tester.scrollUntilVisible(
      find.text('اشتراك باقة 59'),
      400,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.text('اشتراك باقة 59'), findsOneWidget);
  });

  testWidgets('season board renders one page, then expands', (tester) async {
    final controller = TextEditingController();
    addTearDown(controller.dispose);
    await tester.pumpWidget(_app(RewardsDepthView(
      motivation: null,
      motivationError: 'غير متاح',
      season: SeasonBoard(
        seasonId: 's1',
        name: 'موسم',
        membersCount: 30,
        enrolled: true,
        entries: [
          for (var i = 0; i < 30; i++)
            SeasonEntry(rank: i + 1, userId: 'u$i', name: 'عضو $i'),
        ],
      ),
      xp: 0,
      brainController: controller,
      onCheckIn: () {},
      onSubmitBrain: () {},
      onEnroll: () {},
      onRetry: () {},
      onOpenMember: (_) {},
    )));
    await tester.pump();
    await tester.scrollUntilVisible(
      find.text('عرض المزيد من الأعضاء'),
      400,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();
    expect(find.byType(ListTile).evaluate().length, seasonBoardPageSize);
    expect(find.text('عضو 29'), findsNothing);
    await tester.tap(find.text('عرض المزيد من الأعضاء'));
    await tester.pump();
    expect(find.byType(ListTile).evaluate().length, 30);
    expect(find.text('عضو 29'), findsOneWidget);
  });

  testWidgets('referral view clamps malformed figures', (tester) async {
    final controller = TextEditingController();
    addTearDown(controller.dispose);
    await tester.pumpWidget(_app(ReferralView(
      status: const ReferralStatus(
        code: 'abc',
        referralsTotal: -4,
        referralsThisMonth: 9,
        monthlyCap: 5,
        pointsEach: -50,
        alreadyReferred: true,
      ),
      codeController: controller,
      onCopyCode: () {},
      onCopyLink: () {},
      onCopyInvite: () {},
      onAttach: () {},
    )));
    await tester.pump();
    expect(find.text('5/5'), findsOneWidget);
    expect(find.textContaining('-50'), findsNothing);
    expect(find.textContaining('-4'), findsNothing);
  });
}
