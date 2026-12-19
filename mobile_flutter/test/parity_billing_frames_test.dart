// Parity Pack 1 captures: billing (plans + payment), billing with a
// coupon verdict, the honest empty-plans state, the home coupon strip
// and the offer popup at phone width, light and dark. Review artifacts
// written to ../../shots/phase3/parity-billing/ (outside the repo),
// not committed goldens.
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quizspace_mobile/design/qs_tokens.dart';
import 'package:quizspace_mobile/design/qs_widgets.dart';
import 'package:quizspace_mobile/models/billing_models.dart';
import 'package:quizspace_mobile/screens/billing_screen.dart';
import 'package:quizspace_mobile/services/receipt_picker.dart';
import 'package:quizspace_mobile/widgets/billing_widgets.dart';

const _shot = Key('shot');
const _outDir = '../../shots/phase3/parity-billing';

BillingCatalog _catalog({bool withPlans = true}) => BillingCatalog(
      plans: withPlans
          ? const [
              BillingPlan(
                id: 'silver',
                name: 'Silver Scholar',
                nameAr: 'الباقة الفضية',
                price: 150,
                features: [
                  'مساعد كوزمو الذكي',
                  '15 اختبار ذكاء اصطناعي شهريًا',
                  'تقارير PDF مفصلة',
                ],
              ),
              BillingPlan(
                id: 'gold',
                name: 'Educator Gold',
                nameAr: 'الباقة الذهبية للمعلمين',
                price: 300,
                features: [
                  'توليد اختبارات بالذكاء الاصطناعي بلا حد',
                  'لوحات متصدرين للفصول',
                  'تقارير فصول مفصلة',
                ],
              ),
              BillingPlan(
                id: 'diamond',
                name: 'Diamond Elite VIP',
                nameAr: 'الباقة الماسية للمؤسسات',
                price: 1500,
                features: ['وصول مؤسسات ومعلمين متعددين', 'تصدير Excel وPDF'],
              ),
            ]
          : const [],
      paymentMethods: const PaymentDestinations(
        instapayHandle: 'quizspace@instapay',
        vodafoneNumber: '01000000000',
      ),
      trialOffers: const [7, 14, 30],
      trialEligible: true,
      membership: MembershipStatus(
        isPremium: true,
        planId: 'silver',
        planName: 'Silver Scholar',
        renewalDate: DateTime(2027, 1, 13),
        status: 'active',
      ),
      activeCoupon: const ActiveCoupon(
          code: 'WINTER40', percent: 40, planLabel: 'الباقة الذهبية للمعلمين'),
    );

ReceiptPick _receipt() {
  final bytes = base64Decode(
      'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8Xw8AAwMCAO+ip1sAAAAASUVORK5CYII=');
  return ReceiptPick(
    dataUrl: 'data:image/png;base64,${base64Encode(bytes)}',
    previewBytes: bytes,
    fileName: 'instapay-receipt.png',
  );
}

Widget _billing({bool withPlans = true, String? coupon}) => BillingView(
      catalog: _catalog(withPlans: withPlans),
      requests: [
        BillingRequest(
          id: 'r1',
          planName: 'Educator Gold',
          amount: 180,
          paymentMethod: 'instapay',
          status: 'pending',
          createdAt: DateTime(2026, 12, 13),
          hasReceipt: true,
        ),
        BillingRequest(
          id: 'r2',
          planName: 'Silver Scholar',
          amount: 150,
          paymentMethod: 'vodafone',
          status: 'approved',
          createdAt: DateTime(2026, 12, 1),
          hasReceipt: true,
        ),
      ],
      loading: false,
      failed: false,
      initialCoupon: coupon,
      initialReceipt: _receipt(),
      onRefresh: () async {},
      onValidateCoupon: (code, planId) async => const CouponVerdict(
        valid: true,
        discountPercent: 40,
        planPrice: 150,
        amountAfter: 90,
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
          const BillingSubmitResult(requestId: 't', status: 'pending'),
    );

Widget _stripAndPopup() => ListView(
      padding: const EdgeInsets.all(QsSpace.page),
      children: [
        CouponStrip(
          coupon: ActiveCoupon(
            code: 'WINTER40',
            percent: 40,
            planLabel: 'الباقة الذهبية للمعلمين',
            validTo: DateTime(2026, 12, 31),
          ),
          onTap: () {},
          onDismiss: () {},
        ),
        const SizedBox(height: QsSpace.lg),
        QsDialogSurface(
          child: OfferPopupCard(
            title: 'عرض الشتاء على الباقة الذهبية',
            body: 'خصم كبير على الاشتراك لفترة محدودة، مع كل مزايا الباقة '
                'من أول يوم. الكوبون بيشتغل مرة واحدة لكل حساب.',
            discountPercent: 40,
            onOpen: () {},
            onClose: () {},
          ),
        ),
        const SizedBox(height: QsSpace.lg),
        const BillingHistoryRow(
          title: 'باقة 800 نقطة',
          status: 'pending',
          amountLabel: '120 جنيه',
          methodLabel: 'فودافون كاش',
          icon: Icons.redeem_rounded,
        ),
      ],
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
  for (var i = 0; i < 5; i++) {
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
    testWidgets('billing $label 390', (tester) async {
      await _render(tester, _billing(), 'billing-$label-390.png',
          theme: theme);
    });
    testWidgets('billing coupon $label 390', (tester) async {
      await _render(tester, _billing(coupon: 'WINTER40'),
          'billing-coupon-$label-390.png',
          theme: theme);
    });
    testWidgets('billing empty $label 390', (tester) async {
      await _render(tester, _billing(withPlans: false),
          'billing-empty-$label-390.png',
          theme: theme);
    });
    testWidgets('strip popup $label 390', (tester) async {
      await _render(tester, _stripAndPopup(), 'strip-popup-$label-390.png',
          theme: theme);
    });
    testWidgets('billing $label 360', (tester) async {
      await _render(tester, _billing(), 'billing-$label-360.png',
          theme: theme, width: 360);
    });
  }
}
