// Games/coins/stars/coupons/store rotation (2027-01-01 02:00 EET):
// game progress caches are per-account, and a coupon verdict priced
// for one plan must not land after the member switches plans.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quizspace_mobile/arcade/game_progress_cache.dart';
import 'package:quizspace_mobile/design/qs_tokens.dart';
import 'package:quizspace_mobile/models/billing_models.dart';
import 'package:quizspace_mobile/screens/billing_screen.dart';

void main() {
  group('game progress cache key', () {
    test('scoped per account, guest copy stays bare', () {
      expect(gameProgressCacheKey('qs_cosmic_match_cleared', 'uid-a'),
          'qs_cosmic_match_cleared:uid-a');
      expect(gameProgressCacheKey('qs_cosmic_match_cleared', 'uid-b'),
          isNot(gameProgressCacheKey('qs_cosmic_match_cleared', 'uid-a')));
      expect(gameProgressCacheKey('qs_word_hunter_best', null),
          'qs_word_hunter_best');
      expect(gameProgressCacheKey('qs_word_hunter_best', '  '),
          'qs_word_hunter_best');
    });
  });

  testWidgets('coupon verdict for the old plan does not land after a '
      'plan switch', (tester) async {
    tester.view.physicalSize = const Size(780, 8000);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final verdict = Completer<CouponVerdict>();
    const catalog = BillingCatalog(
      plans: [
        BillingPlan(
          id: 'silver',
          name: 'Silver Scholar',
          nameAr: 'الباقة الفضية',
          price: 150,
          features: ['مساعد كوزمو'],
        ),
        BillingPlan(
          id: 'gold',
          name: 'Educator Gold',
          nameAr: 'الباقة الذهبية للمعلمين',
          price: 300,
          features: ['توليد اختبارات'],
        ),
      ],
      paymentMethods: PaymentDestinations(instapayHandle: 'quizspace@instapay'),
      trialOffers: [7],
      trialEligible: true,
      membership: MembershipStatus(status: 'free'),
    );

    await tester.pumpWidget(MaterialApp(
      theme: QsTheme.light(),
      builder: (context, child) => Directionality(
        textDirection: TextDirection.rtl,
        child: child!,
      ),
      home: Scaffold(
        body: SafeArea(
          child: BillingView(
            catalog: catalog,
            requests: const [],
            loading: false,
            failed: false,
            initialCoupon: 'FREE100',
            onRefresh: () async {},
            onValidateCoupon: (code, planId) => verdict.future,
            onSubmit: ({
              required planId,
              required method,
              couponCode,
              receiptBase64,
              required clientRequestId,
            }) async =>
                const BillingSubmitResult(
                    requestId: 'req_1', status: 'pending'),
            onRequestTrial: (days, key) async =>
                const BillingSubmitResult(requestId: 'trial_1', status: 'pending'),
          ),
        ),
      ),
    ));
    await tester.pump(const Duration(milliseconds: 400));

    // Switch plans while the silver verdict is still in flight.
    await tester.ensureVisible(find.text('الباقة الذهبية للمعلمين').first);
    await tester.tap(find.text('الباقة الذهبية للمعلمين').first);
    await tester.pump(const Duration(milliseconds: 300));

    verdict.complete(const CouponVerdict(
      valid: true,
      discountPercent: 100,
      planPrice: 150,
      amountAfter: 0,
    ));
    await tester.pump(const Duration(milliseconds: 600));

    // The 100% verdict was priced for silver; gold must not inherit it.
    expect(find.textContaining('خصم 100%'), findsNothing);
    expect(find.textContaining('هتحوّل 0 جنيه'), findsNothing);
  });
}
