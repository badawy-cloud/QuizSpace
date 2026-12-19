// Admin-on-phone captures: overview queues, essay queue + grading,
// payments + store tabs, reports, broadcast/maintenance — light and
// dark at 390×844. PNGs land in `$QS_SHOT_DIR`
// (default `/tmp/qs_parity_admin`). Captures are a review harness,
// not pixel assertions — layout exceptions still fail.
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quizspace_mobile/data/quizspace_repository.dart';
import 'package:quizspace_mobile/design/qs_fonts.dart';
import 'package:quizspace_mobile/design/qs_tokens.dart';
import 'package:quizspace_mobile/models/admin_models.dart';
import 'package:quizspace_mobile/screens/admin_broadcast_screen.dart';
import 'package:quizspace_mobile/screens/admin_essay_screen.dart';
import 'package:quizspace_mobile/screens/admin_overview_screen.dart';
import 'package:quizspace_mobile/screens/admin_payments_screen.dart';
import 'package:quizspace_mobile/screens/admin_reports_screen.dart';

class _Stub extends QuizSpaceRepository {
  _Stub()
      : super(
            supabaseUrl: 'https://offline.invalid', supabaseAnonKey: 'offline');

  @override
  Future<AdminOverview> loadAdminOverview() async =>
      const AdminOverview(users: 1234, quizzes: 87, completions: 5432);

  @override
  Future<List<Map<String, dynamic>>> loadAdminQuizKeyProblems(
          {int limit = 50}) async =>
      const [];

  @override
  Future<AdminQueueCounts> loadAdminQueues() async => const AdminQueueCounts(
      essayPending: 4,
      paymentsPending: 2,
      storeOrdersPending: 1,
      reportsOpen: 3);

  @override
  Future<List<AdminEssayAttempt>> loadAdminEssayQueue({int limit = 30}) async =>
      const [
        AdminEssayAttempt(
          completionId: 'comp-1',
          quizId: 'quiz-1',
          quizTitle: 'اختبار الجغرافيا العربية والعالمية',
          takerName: 'سارة أحمد محمود',
          isGuest: false,
          score: 3,
          totalQuestions: 5,
          essayCount: 2,
          attemptNumber: 1,
        ),
        AdminEssayAttempt(
          completionId: 'comp-2',
          quizId: 'quiz-2',
          quizTitle: 'أساسيات الفيزياء للصف الثالث الثانوي',
          takerName: 'زائر',
          isGuest: true,
          score: 7,
          totalQuestions: 10,
          essayCount: 1,
          attemptNumber: 2,
        ),
      ];

  @override
  Future<AdminEssayDetail> loadAdminEssayDetail(
          String completionId, bool isGuest) async =>
      const AdminEssayDetail(
        attempt: AdminEssayAttempt(
          completionId: 'comp-1',
          quizId: 'quiz-1',
          quizTitle: 'اختبار الجغرافيا العربية والعالمية',
          takerName: 'سارة أحمد محمود',
          isGuest: false,
          score: 3,
          totalQuestions: 5,
          essayCount: 1,
        ),
        reviewStatus: 'pending_creator_review',
        creatorFeedback: '',
        questions: [
          AdminEssayQuestion(
            index: 4,
            text: 'اشرح أهمية نهر النيل لمصر في الزراعة والنقل.',
            studentAnswer:
                'النيل هو مصدر المياه الأساسي في مصر، وعلى ضفافه قامت الزراعة من آلاف السنين، وكمان وسيلة نقل مهمة بين الشمال والجنوب.',
            modelAnswer:
                'النيل شريان المياه والزراعة والنقل في مصر منذ الحضارة الفرعونية.',
          ),
        ],
      );

  @override
  Future<List<AdminPaymentRequest>> loadAdminPaymentsQueue(
          {int limit = 30}) async =>
      const [
        AdminPaymentRequest(
          id: 'pay-1',
          userId: 'user-1',
          name: 'محمود علي حسن',
          email: 'mahmoud.ali@example.com',
          planName: 'الباقة الذهبية',
          planId: 'gold',
          amount: 199,
          paymentMethod: 'vodafone_cash',
          durationMonths: 1,
          receiptKind: 'image',
          hasReceipt: true,
        ),
        AdminPaymentRequest(
          id: 'pay-2',
          userId: 'user-3',
          name: 'ليلى إبراهيم',
          email: 'layla@example.com',
          planName: 'تجربة مجانية',
          trialDays: 14,
          receiptKind: 'trial',
          hasReceipt: false,
        ),
      ];

  @override
  Future<List<AdminStoreOrder>> loadAdminStoreOrdersQueue(
          {int limit = 30}) async =>
      const [
        AdminStoreOrder(
          id: '11111111-1111-4111-8111-111111111111',
          userId: 'user-2',
          userName: 'هند سامي',
          itemId: 'points_500',
          itemName: 'باقة 500 نقطة',
          amountPoints: 500,
          amountEgp: 50,
          paymentMethod: 'instapay',
          paymentReference: 'TXN-884210',
          notes: '',
          receiptKind: 'image',
          hasReceipt: true,
        ),
      ];

  @override
  Future<List<AdminContentReport>> loadAdminReportsQueue(
          {int limit = 30}) async =>
      const [
        AdminContentReport(
          id: 'rep-1',
          reporterName: 'كريم وليد',
          targetType: 'post',
          targetId: 'post-1',
          targetUserName: 'نور الدين',
          reason: 'spam',
          details: 'بيكرر نفس الإعلان في كل منشور',
          targetText: 'اشترك في قناتي واكسب فلوس بسرعة من غير مجهود',
          targetExists: true,
        ),
        AdminContentReport(
          id: 'rep-2',
          reporterName: 'منى خالد',
          targetType: 'message',
          targetId: 'msg-1',
          targetUserName: 'حساب مجهول',
          reason: 'harassment',
          details: '',
          targetText: 'رسالة مزعجة متكررة بعد ما طلبت الوقوف',
          targetExists: true,
        ),
      ];

  @override
  Future<AdminPlatformSettings> loadAdminPlatformSettings() async =>
      const AdminPlatformSettings(
          maintenanceMode: false, allowRegistrations: true);
}

void main() {
  final outputDir =
      Directory(Platform.environment['QS_SHOT_DIR'] ?? '/tmp/qs_parity_admin');

  setUpAll(() async {
    final families = <String, List<String>>{
      QsFont.family: [QsFont.semiBoldAsset, QsFont.heavyAsset],
      QsFont.displayFamily: [QsFont.displayAsset],
      QsFont.bodyFamily: [
        'assets/fonts/IBMPlexSansArabic-Regular.ttf',
        'assets/fonts/IBMPlexSansArabic-Medium.ttf',
        'assets/fonts/IBMPlexSansArabic-SemiBold.ttf',
        'assets/fonts/IBMPlexSansArabic-Bold.ttf',
      ],
    };
    for (final entry in families.entries) {
      final loader = FontLoader(entry.key);
      for (final path in entry.value) {
        loader.addFont(rootBundle.load(path));
      }
      await loader.load();
    }
    final flutterRoot = Platform.environment['FLUTTER_ROOT'];
    if (flutterRoot != null) {
      final iconFile = File(
        '$flutterRoot/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf',
      );
      if (iconFile.existsSync()) {
        final bytes = iconFile.readAsBytesSync();
        final icons = FontLoader('MaterialIcons')
          ..addFont(
            Future.value(ByteData.view(Uint8List.fromList(bytes).buffer)),
          );
        await icons.load();
      }
    }
    if (!outputDir.existsSync()) outputDir.createSync(recursive: true);
  });

  Widget app(Widget home, {bool dark = false}) {
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: dark ? QsTheme.dark() : QsTheme.light(),
      home: Directionality(
        textDirection: TextDirection.rtl,
        child: RepaintBoundary(child: home),
      ),
    );
  }

  Future<void> pumpScreen(WidgetTester tester, Widget child) async {
    tester.view.physicalSize = const Size(780, 1688);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(child);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 900));
    await tester.pump(const Duration(milliseconds: 400));
  }

  Future<void> capture(WidgetTester tester, String name) async {
    await tester.runAsync(() async {
      final boundary = tester.renderObject(find.byType(RepaintBoundary).first)
          as RenderRepaintBoundary;
      final image = await boundary.toImage(pixelRatio: 2);
      final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
      File('${outputDir.path}/$name.png')
          .writeAsBytesSync(bytes!.buffer.asUint8List());
      image.dispose();
    });
  }

  for (final dark in [false, true]) {
    final theme = dark ? 'dark' : 'light';

    testWidgets('overview queues 390 $theme', (tester) async {
      await pumpScreen(
          tester, app(AdminOverviewScreen(repository: _Stub()), dark: dark));
      await tester.scrollUntilVisible(find.text('شغل الإدارة اليومي'), 160,
          scrollable: find.byType(Scrollable).first);
      await tester.pump(const Duration(milliseconds: 400));
      await capture(tester, 'overview-queues-390-$theme');
      await tester.scrollUntilVisible(find.text('افتح على الموقع'), 200,
          scrollable: find.byType(Scrollable).first);
      await tester.pump(const Duration(milliseconds: 400));
      await capture(tester, 'overview-webonly-390-$theme');
    });

    testWidgets('essay queue and detail 390 $theme', (tester) async {
      await pumpScreen(
          tester, app(AdminEssayQueueScreen(repository: _Stub()), dark: dark));
      await capture(tester, 'essay-queue-390-$theme');
      await tester.tap(find.text('سارة أحمد محمود'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 900));
      await tester.pump(const Duration(milliseconds: 400));
      await capture(tester, 'essay-detail-390-$theme');
      await tester.scrollUntilVisible(find.text('اعتمد الدرجة'), 200,
          scrollable: find.byType(Scrollable).first);
      await tester.pump(const Duration(milliseconds: 400));
      await capture(tester, 'essay-grade-390-$theme');
    });

    testWidgets('payments and store 390 $theme', (tester) async {
      await pumpScreen(
          tester, app(AdminPaymentsScreen(repository: _Stub()), dark: dark));
      await capture(tester, 'payments-390-$theme');
      await tester.tap(find.text('طلبات المتجر (1)'));
      await tester.pump(const Duration(milliseconds: 900));
      await capture(tester, 'store-orders-390-$theme');
    });

    testWidgets('reports 390 $theme', (tester) async {
      await pumpScreen(
          tester, app(AdminReportsScreen(repository: _Stub()), dark: dark));
      await capture(tester, 'reports-390-$theme');
    });

    testWidgets('broadcast maintenance 390 $theme', (tester) async {
      await pumpScreen(
          tester, app(AdminBroadcastScreen(repository: _Stub()), dark: dark));
      await capture(tester, 'broadcast-390-$theme');
      await tester.scrollUntilVisible(find.text('وضع الصيانة'), 200,
          scrollable: find.byType(Scrollable).first);
      await tester.pump(const Duration(milliseconds: 400));
      await capture(tester, 'maintenance-390-$theme');
    });
  }
}
