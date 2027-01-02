// Parity Pack 1 (billing/money) tests: model parsing fail-soft, Arabic
// state/reason wording, receipt caps, and the billing wizard's honest
// states — plan + coupon, then payment destination, then receipt +
// review; per-step validation and back navigation; a 100% coupon
// skipping payment to confirmation; and the web door when
// plans/destinations are not configured.
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quizspace_mobile/data/quizspace_repository.dart';
import 'package:quizspace_mobile/design/qs_tokens.dart';
import 'package:quizspace_mobile/models/billing_models.dart';
import 'package:quizspace_mobile/screens/billing_screen.dart';
import 'package:quizspace_mobile/services/receipt_picker.dart';
import 'package:quizspace_mobile/widgets/billing_widgets.dart';

BillingCatalog _catalog({
  bool withPlans = true,
  bool withDestinations = true,
  bool trialEligible = true,
  PaymentDestinations? destinations,
}) =>
    BillingCatalog(
      plans: withPlans
          ? const [
              BillingPlan(
                id: 'silver',
                name: 'Silver Scholar',
                nameAr: 'الباقة الفضية',
                price: 150,
                features: ['مساعد كوزمو', 'تقارير مفصلة'],
              ),
              BillingPlan(
                id: 'gold',
                name: 'Educator Gold',
                nameAr: 'الباقة الذهبية للمعلمين',
                price: 300,
                features: ['توليد اختبارات بالذكاء الاصطناعي'],
              ),
            ]
          : const [],
      paymentMethods: destinations ??
          (withDestinations
              ? const PaymentDestinations(
                  instapayHandle: 'quizspace@instapay',
                  vodafoneNumber: '01000000000',
                )
              : const PaymentDestinations()),
      trialOffers: const [7, 14],
      trialEligible: trialEligible,
      trialReason: trialEligible ? null : 'trial_used',
      membership: const MembershipStatus(status: 'free'),
      activeCoupon: const ActiveCoupon(code: 'WINTER40', percent: 40),
    );

ReceiptPick _receipt() {
  final bytes = base64Decode(
      'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8Xw8AAwMCAO+ip1sAAAAASUVORK5CYII=');
  return ReceiptPick(
    dataUrl: 'data:image/png;base64,${base64Encode(bytes)}',
    previewBytes: bytes,
    fileName: 'receipt.png',
  );
}

Widget _app(Widget child, {bool dark = false}) => MaterialApp(
      theme: dark ? QsTheme.dark() : QsTheme.light(),
      builder: (context, child) => Directionality(
        textDirection: TextDirection.rtl,
        child: child!,
      ),
      home: Scaffold(body: SafeArea(child: child)),
    );

BillingView _view({
  BillingCatalog? catalog,
  List<BillingRequest> requests = const [],
  String? initialCoupon,
  ReceiptPick? initialReceipt,
  Future<CouponVerdict> Function(String, String)? onValidateCoupon,
  Future<BillingSubmitResult> Function({
    required String planId,
    required String method,
    String? couponCode,
    String? receiptBase64,
    required String clientRequestId,
  })? onSubmit,
}) =>
    BillingView(
      catalog: catalog ?? _catalog(),
      requests: requests,
      loading: false,
      failed: false,
      initialCoupon: initialCoupon,
      initialReceipt: initialReceipt,
      onRefresh: () async {},
      onValidateCoupon: onValidateCoupon ??
          (code, planId) async => const CouponVerdict(
                valid: true,
                discountPercent: 40,
                planPrice: 150,
                amountAfter: 90,
              ),
      onSubmit: onSubmit ??
          ({
            required planId,
            required method,
            couponCode,
            receiptBase64,
            required clientRequestId,
          }) async =>
              const BillingSubmitResult(
                  requestId: 'req_1', status: 'pending', amount: 150),
      onRequestTrial: (days, key) async =>
          const BillingSubmitResult(requestId: 'trial_1', status: 'pending'),
    );

void _bigViewport(WidgetTester tester) {
  tester.view.physicalSize = const Size(780, 8000);
  tester.view.devicePixelRatio = 2;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
}

Future<void> _tapNext(WidgetTester tester) async {
  await tester.ensureVisible(find.text('التالي').first);
  await tester.pump(const Duration(milliseconds: 300));
  await tester.tap(find.text('التالي'));
  await tester.pump(const Duration(milliseconds: 500));
}

Future<void> _tapBack(WidgetTester tester) async {
  await tester.ensureVisible(find.text('السابق').first);
  await tester.pump(const Duration(milliseconds: 300));
  await tester.tap(find.text('السابق'));
  await tester.pump(const Duration(milliseconds: 500));
}

void main() {
  group('billing models', () {
    test('catalog parses server payload and stays empty when unseeded', () {
      final catalog = BillingCatalog.fromPayload({
        'plans': [
          {
            'id': 'gold',
            'name': 'Educator Gold',
            'name_ar': 'الباقة الذهبية',
            'price': '300.00',
            'currency': 'EGP',
            'duration_months': 1,
            'features': ['ميزة'],
          },
          {'id': '', 'name': 'broken'},
        ],
        'plans_available': true,
        'payment_methods': {'instapay_handle': 'a@instapay'},
        'trial_offers': [7, 99, 30],
        'trial_eligible': false,
        'trial_reason': 'paid_active',
        'membership': {
          'is_premium': true,
          'plan_id': 'gold',
          'plan_name': 'Educator Gold',
          'renewal_date': '2027-01-13T00:00:00Z',
          'membership_status': 'active',
        },
        'active_coupon': {'code': 'X10', 'percent': 10},
      });
      expect(catalog.plans, hasLength(1));
      expect(catalog.plans.single.price, 300);
      expect(catalog.plans.single.displayName, 'الباقة الذهبية');
      expect(catalog.trialOffers, [7, 30]);
      expect(catalog.membership?.isPremium, isTrue);
      expect(catalog.activeCoupon?.code, 'X10');

      final empty = BillingCatalog.fromPayload(const {});
      expect(empty.plans, isEmpty);
      expect(empty.paymentMethods.hasAny, isFalse);
      expect(empty.activeCoupon, isNull);
    });

    test('Arabic state and reason wording', () {
      expect(billingStatusLabel('pending'), 'قيد المراجعة');
      expect(billingStatusLabel('approved'), 'اتقبل واتفعّل');
      expect(billingStatusLabel('rejected'), 'اترفض');
      expect(billingStatusLabel('needs_info'), 'محتاج معلومة منك');
      expect(paymentMethodLabel('vodafone_cash'), 'فودافون كاش');
      expect(couponReasonLabel('coupon_expired'), contains('خلصت مدته'));
      expect(couponReasonLabel('coupon_already_used'), contains('قبل كده'));
      expect(billingMoneyLabel(300), '300 جنيه');
      expect(billingMoneyLabel(149.5), '149.50 جنيه');
    });

    test('coupon percent floors, string decimals parse, full needs zero', () {
      // 99.6% is not a free plan: never rounded up to 100.
      final verdict = CouponVerdict.fromMap(const {
        'valid': true,
        'discount_percent': 99.6,
        'plan_price': '150.00',
        'amount_after': '0.60',
      });
      expect(verdict.discountPercent, 99);
      expect(verdict.isFullDiscount, isFalse);
      // String decimal percent parses instead of reading as zero.
      final stringy = CouponVerdict.fromMap(const {
        'valid': true,
        'discount_percent': '99.6',
        'plan_price': 150,
        'amount_after': 0.6,
      });
      expect(stringy.discountPercent, 99);
      // Belt: 100% with a non-zero amount after is not full discount.
      const belt = CouponVerdict(
          valid: true, discountPercent: 100, planPrice: 150, amountAfter: 5);
      expect(belt.isFullDiscount, isFalse);
      const full = CouponVerdict(
          valid: true, discountPercent: 100, planPrice: 150, amountAfter: 0);
      expect(full.isFullDiscount, isTrue);
      final coupon =
          ActiveCoupon.fromMap(const {'code': 'X', 'percent': '40.9'});
      expect(coupon.percent, 40);
    });

    test('isActiveNow mirrors effective_membership_active', () {
      final past = DateTime.now().subtract(const Duration(days: 1));
      final future = DateTime.now().add(const Duration(days: 1));
      expect(const MembershipStatus(isPremium: true).isActiveNow, isTrue);
      expect(
          MembershipStatus(isPremium: true, renewalDate: future).isActiveNow,
          isTrue);
      expect(
          MembershipStatus(isPremium: true, renewalDate: past).isActiveNow,
          isFalse);
      expect(
          MembershipStatus(
                  isPremium: true, isLifetime: true, renewalDate: past)
              .isActiveNow,
          isTrue);
      expect(
          MembershipStatus(isPremium: true, isFounder: true, renewalDate: past)
              .isActiveNow,
          isTrue);
      expect(const MembershipStatus().isActiveNow, isFalse);
    });

    test('membership labels derive from server status', () {
      const expired = MembershipStatus(
          status: 'expired', isExpired: true, planName: 'Educator Gold');
      expect(expired.planLabel, 'منتهية');
      expect(expired.statusLabel, 'الاشتراك انتهى');
      const trial = MembershipStatus(
          isPremium: true, planId: 'trial_7d', status: 'active');
      expect(trial.isTrial, isTrue);
      expect(trial.statusLabel, 'تجربة شغالة');
    });
  });

  group('receipt picker rules', () {
    test('mime by extension, unknown refused', () {
      expect(receiptMimeForName('a.JPG'), 'image/jpeg');
      expect(receiptMimeForName('a.png'), 'image/png');
      expect(receiptMimeForName('a.webp'), 'image/webp');
      expect(receiptMimeForName('a.pdf'), isNull);
    });

    test('data URL only when under the cap', () {
      final small = Uint8List.fromList([1, 2, 3]);
      expect(receiptDataUrlIfFits(small, 'image/png', 10),
          'data:image/png;base64,AQID');
      expect(receiptDataUrlIfFits(small, 'image/png', 2), isNull);
      expect(receiptDataUrlIfFits(Uint8List(0), 'image/png', 10), isNull);
    });
  });

  group('billing view', () {
    testWidgets('plans, membership, trial and history render', (tester) async {
      _bigViewport(tester);
      await tester.pumpWidget(_app(_view(requests: [
        BillingRequest(
          id: 'r1',
          planName: 'Educator Gold',
          amount: 300,
          paymentMethod: 'instapay',
          status: 'pending',
          createdAt: DateTime(2026, 12, 13),
          hasReceipt: true,
        ),
        const BillingRequest(
          id: 'r2',
          planName: 'باقة تجريبية 7 يوماً',
          status: 'rejected',
          rejectReason: 'الإيصال مش واضح.',
          isTrial: true,
        ),
      ])));
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.text('الاشتراكات'), findsOneWidget);
      expect(find.textContaining('باقتك الحالية:'), findsOneWidget);
      expect(find.text('الباقة الفضية'), findsOneWidget);
      expect(find.text('الباقة الذهبية للمعلمين'), findsOneWidget);
      expect(find.textContaining('150 جنيه'), findsWidgets);

      await tester.ensureVisible(find.text('طلباتي').first);
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('قيد المراجعة'), findsWidgets);
      expect(find.text('اترفض'), findsOneWidget);
      expect(find.text('الإيصال مش واضح.'), findsOneWidget);
    });

    testWidgets('empty plans is honest with the web door', (tester) async {
      _bigViewport(tester);
      await tester.pumpWidget(_app(_view(catalog: _catalog(withPlans: false))));
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.textContaining('مفيش باقات مدفوعة منشورة'), findsOneWidget);
      expect(find.text('كمّل على الموقع'), findsOneWidget);
    });

    testWidgets('coupon verdict shows the amount before transfer',
        (tester) async {
      _bigViewport(tester);
      await tester.pumpWidget(_app(_view(initialCoupon: 'WINTER40')));
      // Prefilled coupon auto-validates once the plan is selected.
      await tester.pump(const Duration(milliseconds: 600));
      await tester.ensureVisible(find.textContaining('خصم 40%').first);
      await tester.pump(const Duration(milliseconds: 300));
      expect(
          find.textContaining('هتحوّل 90 جنيه بدل 150 جنيه'), findsOneWidget);

      // Payment step: the discounted amount and the backend
      // destination with its copy button.
      await _tapNext(tester);
      expect(find.byType(PaymentMethodPicker), findsOneWidget);
      expect(find.textContaining('حوّل'), findsWidgets);
      expect(find.textContaining('90 جنيه'), findsWidgets);
      expect(find.textContaining('quizspace@instapay'), findsOneWidget);
      expect(find.text('انسخ'), findsOneWidget);

      // Review step: plan, coupon and amount due in the summary.
      await _tapNext(tester);
      expect(find.text('ملخص الطلب'), findsOneWidget);
      expect(find.textContaining('WINTER40'), findsOneWidget);
      expect(find.textContaining('خصم 40%'), findsOneWidget);
      expect(find.text('المبلغ المطلوب تحويله'), findsOneWidget);
    });

    testWidgets('submit without receipt asks for it, keeps the form',
        (tester) async {
      _bigViewport(tester);
      var submitted = false;
      await tester.pumpWidget(_app(_view(onSubmit: ({
        required planId,
        required method,
        couponCode,
        receiptBase64,
        required clientRequestId,
      }) async {
        submitted = true;
        return const BillingSubmitResult(requestId: 'req_1', status: 'pending');
      })));
      await tester.pump(const Duration(milliseconds: 400));
      await _tapNext(tester);
      await _tapNext(tester);
      expect(find.text('ملخص الطلب'), findsOneWidget);
      expect(find.textContaining('لسه ما اترفعش'), findsOneWidget);
      await tester.ensureVisible(find.text('ابعت طلب الاشتراك للمراجعة').first);
      await tester.tap(find.text('ابعت طلب الاشتراك للمراجعة'));
      await tester.pump(const Duration(milliseconds: 300));
      expect(submitted, isFalse);
      expect(
          find.textContaining('ارفع صورة إيصال التحويل الأول'), findsOneWidget);
    });

    testWidgets('submit with receipt sends plan/method/receipt only',
        (tester) async {
      _bigViewport(tester);
      Map<String, Object?>? sent;
      await tester.pumpWidget(_app(_view(
        initialReceipt: _receipt(),
        onSubmit: ({
          required planId,
          required method,
          couponCode,
          receiptBase64,
          required clientRequestId,
        }) async {
          sent = {
            'planId': planId,
            'method': method,
            'couponCode': couponCode,
            'hasReceipt': receiptBase64?.startsWith('data:image/png') ?? false,
            'key': clientRequestId,
          };
          return const BillingSubmitResult(
              requestId: 'req_1', status: 'pending', amount: 150);
        },
      )));
      await tester.pump(const Duration(milliseconds: 400));
      await _tapNext(tester);
      await _tapNext(tester);
      expect(find.textContaining('receipt.png'), findsWidgets);
      await tester.ensureVisible(find.text('ابعت طلب الاشتراك للمراجعة').first);
      await tester.tap(find.text('ابعت طلب الاشتراك للمراجعة'));
      await tester.pump(const Duration(milliseconds: 600));
      expect(sent?['planId'], 'silver');
      expect(sent?['method'], 'instapay');
      expect(sent?['hasReceipt'], isTrue);
      expect(find.textContaining('قيد المراجعة دلوقتي'), findsOneWidget);
      // A fresh form starts the wizard over at the plan step.
      expect(find.text('اختار باقتك'), findsOneWidget);
      expect(find.text('التالي'), findsOneWidget);
    });

    testWidgets('ambiguous submit locks the form and the key', (tester) async {
      _bigViewport(tester);
      final keys = <String>[];
      final plans = <String>[];
      var attempts = 0;
      await tester.pumpWidget(_app(_view(
        initialReceipt: _receipt(),
        onSubmit: ({
          required planId,
          required method,
          couponCode,
          receiptBase64,
          required clientRequestId,
        }) async {
          attempts++;
          keys.add(clientRequestId);
          plans.add(planId);
          if (attempts == 1) {
            throw const OfflineNetworkException('timeout', ambiguous: true);
          }
          return const BillingSubmitResult(
              requestId: 'req_1', status: 'pending', amount: 150);
        },
      )));
      await tester.pump(const Duration(milliseconds: 400));
      await _tapNext(tester);
      await _tapNext(tester);
      await tester.ensureVisible(find.text('ابعت طلب الاشتراك للمراجعة').first);
      await tester.tap(find.text('ابعت طلب الاشتراك للمراجعة'));
      await tester.pump(const Duration(milliseconds: 600));
      expect(find.textContaining('البيانات مقفولة'), findsOneWidget);
      // Edits are disabled while locked: picking Gold does not take.
      await _tapBack(tester);
      await _tapBack(tester);
      await tester.ensureVisible(find.text('الباقة الذهبية للمعلمين').first);
      await tester.tap(find.text('الباقة الذهبية للمعلمين'));
      await tester.pump(const Duration(milliseconds: 300));
      await _tapNext(tester);
      await _tapNext(tester);
      await tester.ensureVisible(find.text('ابعت طلب الاشتراك للمراجعة').first);
      await tester.tap(find.text('ابعت طلب الاشتراك للمراجعة'));
      await tester.pump(const Duration(milliseconds: 600));
      // Same key, same plan: the retry replays the stored intent.
      expect(keys, hasLength(2));
      expect(keys[1], keys[0]);
      expect(plans, ['silver', 'silver']);
      expect(find.textContaining('قيد المراجعة دلوقتي'), findsOneWidget);
    });

    testWidgets('100% coupon activates without receipt or destination',
        (tester) async {
      _bigViewport(tester);
      Map<String, Object?>? sent;
      await tester.pumpWidget(_app(_view(
        catalog: _catalog(withDestinations: false),
        initialCoupon: 'FREE100',
        onValidateCoupon: (code, planId) async => const CouponVerdict(
          valid: true,
          discountPercent: 100,
          planPrice: 150,
          amountAfter: 0,
        ),
        onSubmit: ({
          required planId,
          required method,
          couponCode,
          receiptBase64,
          required clientRequestId,
        }) async {
          sent = {'couponCode': couponCode, 'receipt': receiptBase64};
          return const BillingSubmitResult(
              requestId: 'req_2', status: 'approved', amount: 0);
        },
      )));
      await tester.pump(const Duration(milliseconds: 600));
      // Next skips the payment step entirely: no method picker, no
      // destination, no receipt field — straight to confirmation.
      await _tapNext(tester);
      expect(find.text('تأكيد التفعيل'), findsOneWidget);
      expect(find.byType(PaymentMethodPicker), findsNothing);
      expect(find.byType(PaymentDestinationCard), findsNothing);
      expect(find.byType(ReceiptField), findsNothing);
      expect(find.textContaining('مفيش تحويل ولا إيصال'), findsOneWidget);
      expect(find.text('ملخص الطلب'), findsOneWidget);
      expect(find.textContaining('مجاني بالكوبون'), findsOneWidget);

      // Back returns to the plan step, not the skipped payment step.
      await _tapBack(tester);
      expect(find.text('اختار باقتك'), findsOneWidget);
      expect(find.byType(PaymentMethodPicker), findsNothing);
      await _tapNext(tester);

      await tester.ensureVisible(find.text('فعّل الباقة بالكوبون').first);
      await tester.pump(const Duration(milliseconds: 300));
      await tester.tap(find.text('فعّل الباقة بالكوبون'));
      await tester.pump(const Duration(milliseconds: 600));
      expect(sent?['couponCode'], 'FREE100');
      expect(sent?['receipt'], isNull);
      expect(find.textContaining('اتفعّلت باقتك فورًا'), findsOneWidget);
    });

    testWidgets('wizard steps, indicator and back navigation', (tester) async {
      _bigViewport(tester);
      await tester.pumpWidget(_app(_view()));
      await tester.pump(const Duration(milliseconds: 400));

      // Step 1: indicator + plans + coupon only.
      expect(find.text('اختيار الباقة'), findsOneWidget);
      expect(find.text('الدفع'), findsOneWidget);
      expect(find.text('الإيصال والتأكيد'), findsOneWidget);
      expect(find.textContaining('الخطوة 1 من 3'), findsWidgets);
      expect(find.text('اختار باقتك'), findsOneWidget);
      expect(find.text('عندك كود خصم؟'), findsOneWidget);
      expect(find.byType(PaymentMethodPicker), findsNothing);
      expect(find.byType(ReceiptField), findsNothing);
      expect(find.text('السابق'), findsNothing);
      // Trials and history stay below the wizard.
      expect(find.text('عروض تجريبية'), findsOneWidget);
      expect(find.text('طلباتي'), findsOneWidget);

      // Step 2: method + backend destination with copy.
      await _tapNext(tester);
      expect(find.textContaining('الخطوة 2 من 3'), findsWidgets);
      expect(find.byType(PaymentMethodPicker), findsOneWidget);
      expect(find.byType(PaymentDestinationCard), findsOneWidget);
      expect(find.textContaining('quizspace@instapay'), findsOneWidget);
      expect(find.text('انسخ'), findsOneWidget);
      expect(find.text('عندك كود خصم؟'), findsNothing);

      // Switching method swaps the destination to the backend number.
      await tester.ensureVisible(find.text('فودافون كاش').first);
      await tester.tap(find.text('فودافون كاش'));
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.textContaining('01000000000'), findsOneWidget);
      expect(find.textContaining('quizspace@instapay'), findsNothing);

      // Back to the plan, forward again, then step 3 review.
      await _tapBack(tester);
      expect(find.text('اختار باقتك'), findsOneWidget);
      await _tapNext(tester);
      await _tapNext(tester);
      expect(find.textContaining('الخطوة 3 من 3'), findsWidgets);
      expect(find.byType(ReceiptField), findsOneWidget);
      expect(find.text('ملخص الطلب'), findsOneWidget);
      expect(find.textContaining('فودافون كاش'), findsWidgets);
      expect(find.textContaining('150 جنيه'), findsWidgets);

      await _tapBack(tester);
      expect(find.byType(PaymentMethodPicker), findsOneWidget);
    });

    testWidgets('unapplied or invalid coupon blocks leaving step 1',
        (tester) async {
      _bigViewport(tester);
      await tester.pumpWidget(_app(_view(
        onValidateCoupon: (code, planId) async => const CouponVerdict(
          valid: false,
          reason: 'coupon_expired',
          discountPercent: 0,
          planPrice: 150,
          amountAfter: 150,
        ),
      )));
      await tester.pump(const Duration(milliseconds: 400));
      await tester.ensureVisible(find.byType(TextField).first);
      await tester.enterText(find.byType(TextField), 'OLD10');
      await tester.pump(const Duration(milliseconds: 300));

      await _tapNext(tester);
      expect(find.textContaining('طبّق كود الخصم الأول'), findsOneWidget);
      expect(find.byType(PaymentMethodPicker), findsNothing);

      await tester.ensureVisible(find.text('طبّق الكود').first);
      await tester.tap(find.text('طبّق الكود'));
      await tester.pump(const Duration(milliseconds: 600));
      await _tapNext(tester);
      expect(find.textContaining('شيل الكود أو جرّب كود تاني'), findsOneWidget);
      expect(find.byType(PaymentMethodPicker), findsNothing);

      // Removing the code unblocks the step.
      await tester.ensureVisible(find.byType(TextField).first);
      await tester.enterText(find.byType(TextField), '');
      await tester.pump(const Duration(milliseconds: 300));
      await _tapNext(tester);
      expect(find.byType(PaymentMethodPicker), findsOneWidget);
    });

    testWidgets('no configured destination blocks leaving step 2',
        (tester) async {
      _bigViewport(tester);
      await tester
          .pumpWidget(_app(_view(catalog: _catalog(withDestinations: false))));
      await tester.pump(const Duration(milliseconds: 400));
      await _tapNext(tester);
      expect(find.textContaining('لسه مش مفعّلة في التطبيق'), findsWidgets);
      expect(find.text('كمّل على الموقع'), findsOneWidget);

      await _tapNext(tester);
      expect(find.textContaining('اختار طريقة تانية أو كمّل على الموقع'),
          findsWidgets);
      expect(find.byType(ReceiptField), findsNothing);
    });

    testWidgets('only configured method is preselected', (tester) async {
      _bigViewport(tester);
      await tester.pumpWidget(_app(_view(
        catalog: _catalog(
          destinations:
              const PaymentDestinations(vodafoneNumber: '01000000000'),
        ),
      )));
      await tester.pump(const Duration(milliseconds: 400));
      await _tapNext(tester);
      expect(find.textContaining('01000000000'), findsOneWidget);
      expect(find.textContaining('quizspace@instapay'), findsNothing);
      await _tapNext(tester);
      expect(find.text('ملخص الطلب'), findsOneWidget);
    });

    testWidgets('trial ineligibility is worded, no claim button',
        (tester) async {
      _bigViewport(tester);
      await tester
          .pumpWidget(_app(_view(catalog: _catalog(trialEligible: false))));
      await tester.pump(const Duration(milliseconds: 400));
      await tester.ensureVisible(find.text('عروض تجريبية').first);
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.textContaining('استخدم التجربة المجانية قبل كده'),
          findsOneWidget);
      expect(find.text('اطلب التجربة'), findsNothing);
    });
  });

  group('billing widgets', () {
    testWidgets('coupon strip tap and dismiss', (tester) async {
      var tapped = false;
      var dismissed = false;
      await tester.pumpWidget(_app(CouponStrip(
        coupon: const ActiveCoupon(
            code: 'WINTER40', percent: 40, planLabel: 'الباقة الذهبية'),
        onTap: () => tapped = true,
        onDismiss: () => dismissed = true,
      )));
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.textContaining('خصم 40%'), findsOneWidget);
      await tester.tap(find.byTooltip('اخفي شريط الكوبون'));
      expect(dismissed, isTrue);
      await tester.tap(find.textContaining('خصم 40%'));
      expect(tapped, isTrue);
    });

    testWidgets('offer popup card doors', (tester) async {
      var opened = false;
      await tester.pumpWidget(_app(OfferPopupCard(
        title: 'عرض الشتاء',
        body: 'خصم على الباقات لفترة محدودة.',
        discountPercent: 40,
        onOpen: () => opened = true,
        onClose: () {},
      )));
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('عرض الشتاء'), findsOneWidget);
      await tester.tap(find.text('شوف العرض'));
      expect(opened, isTrue);
    });

    testWidgets('destination card copies the server value', (tester) async {
      await tester.pumpWidget(_app(const PaymentDestinationCard(
        method: 'vodafone',
        destinations: PaymentDestinations(vodafoneNumber: '01000000000'),
        amountLabel: '300 جنيه',
      )));
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.textContaining('01000000000'), findsOneWidget);
      expect(find.text('انسخ'), findsOneWidget);
    });

    testWidgets('vodafone link alone configures the door and its button',
        (tester) async {
      await tester.pumpWidget(_app(const PaymentDestinationCard(
        method: 'vodafone_cash',
        destinations:
            PaymentDestinations(vodafoneLink: 'https://example.com/vf'),
        amountLabel: '300 جنيه',
      )));
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('افتح رابط فودافون كاش'), findsOneWidget);
      expect(find.textContaining('لسه مش مفعّلة'), findsNothing);
    });

    testWidgets('unconfigured destination words the web door', (tester) async {
      await tester.pumpWidget(_app(const PaymentDestinationCard(
        method: 'instapay',
        destinations: PaymentDestinations(),
        amountLabel: '300 جنيه',
      )));
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.textContaining('لسه مش مفعّلة في التطبيق'), findsOneWidget);
    });
  });
}
