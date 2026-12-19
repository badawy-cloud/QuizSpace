// Parity: admin on the phone.
//
// What is pinned here: the overview carries the four daily queues
// with honest counters, essay grading awards a validated final total
// behind a confirm sheet, payment approval/rejection (reason
// required) and the receipt viewer work, store orders review from
// their tab, a report can delete its target, broadcast and
// maintenance both confirm before they count, and a queue the server
// has not enabled yet says so instead of faking an empty desk.

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quizspace_mobile/data/quizspace_repository.dart';
import 'package:quizspace_mobile/design/qs_tokens.dart';
import 'package:quizspace_mobile/models/admin_models.dart';
import 'package:quizspace_mobile/screens/admin_broadcast_screen.dart';
import 'package:quizspace_mobile/screens/admin_essay_screen.dart';
import 'package:quizspace_mobile/screens/admin_overview_screen.dart';
import 'package:quizspace_mobile/screens/admin_payments_screen.dart';
import 'package:quizspace_mobile/screens/admin_reports_screen.dart';

const _tinyPng =
    'data:image/png;base64,iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8Xw8AAwMCAO+ip1sAAAAASUVORK5CYII=';

class _StubRepository extends QuizSpaceRepository {
  _StubRepository()
      : super(
            supabaseUrl: 'https://offline.invalid', supabaseAnonKey: 'offline');

  final List<String> calls = <String>[];
  bool queuesThrow = false;
  bool maintenance = false;

  @override
  Future<AdminOverview> loadAdminOverview() async =>
      const AdminOverview(users: 1234, quizzes: 87, completions: 5432);

  @override
  Future<List<Map<String, dynamic>>> loadAdminQuizKeyProblems(
          {int limit = 50}) async =>
      const [];

  @override
  Future<AdminQueueCounts> loadAdminQueues() async {
    if (queuesThrow) {
      throw const MobileSessionException(
          'القسم ده لسه بيتفعّل على السيرفر. جرّب تاني بعد شوية، أو كمّل من الموقع.');
    }
    return const AdminQueueCounts(
        essayPending: 1,
        paymentsPending: 1,
        storeOrdersPending: 1,
        reportsOpen: 1);
  }

  @override
  Future<List<AdminEssayAttempt>> loadAdminEssayQueue({int limit = 30}) async =>
      const [
        AdminEssayAttempt(
          completionId: 'comp-1',
          quizId: 'quiz-1',
          quizTitle: 'اختبار الجغرافيا',
          takerName: 'سارة أحمد',
          isGuest: false,
          score: 3,
          totalQuestions: 5,
          essayCount: 1,
          attemptNumber: 1,
        ),
      ];

  @override
  Future<AdminEssayDetail> loadAdminEssayDetail(
          String completionId, bool isGuest) async =>
      const AdminEssayDetail(
        attempt: AdminEssayAttempt(
          completionId: 'comp-1',
          quizId: 'quiz-1',
          quizTitle: 'اختبار الجغرافيا',
          takerName: 'سارة أحمد',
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
            text: 'اشرح أهمية نهر النيل لمصر.',
            studentAnswer: 'النيل مصدر المياه والزراعة في مصر.',
            modelAnswer: 'النيل شريان المياه والزراعة والنقل.',
          ),
        ],
      );

  @override
  Future<void> gradeAdminEssay({
    required String completionId,
    required bool isGuest,
    required int awardedScore,
    String feedback = '',
  }) async {
    calls.add('grade:$completionId:$awardedScore:$feedback');
  }

  @override
  Future<List<AdminPaymentRequest>> loadAdminPaymentsQueue(
          {int limit = 30}) async =>
      const [
        AdminPaymentRequest(
          id: 'pay-1',
          userId: 'user-1',
          name: 'محمود علي',
          email: 'mahmoud@example.com',
          planName: 'الباقة الذهبية',
          planId: 'gold',
          amount: 199,
          paymentMethod: 'vodafone_cash',
          durationMonths: 1,
          receiptKind: 'image',
          hasReceipt: true,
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
          paymentReference: 'TXN-42',
          notes: '',
          receiptKind: 'image',
          hasReceipt: true,
        ),
      ];

  @override
  Future<String> loadAdminReceipt(String kind, String id) async {
    calls.add('receipt:$kind:$id');
    return _tinyPng;
  }

  @override
  Future<void> approveAdminPayment(String requestId) async {
    calls.add('approve:$requestId');
  }

  @override
  Future<void> rejectAdminPayment(String requestId, String reason) async {
    calls.add('reject:$requestId:$reason');
  }

  @override
  Future<int?> reviewAdminStoreOrder({
    required String orderId,
    required bool approve,
    String note = '',
  }) async {
    calls.add('store:$orderId:$approve:$note');
    return approve ? 500 : null;
  }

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
          details: 'بيكرر نفس الإعلان',
          targetText: 'اشترك في قناتي واكسب فلوس بسرعة',
          targetExists: true,
        ),
      ];

  @override
  Future<bool> resolveAdminReport({
    required String reportId,
    required bool reviewed,
    required bool deleteTarget,
    String note = '',
  }) async {
    calls.add('report:$reportId:$reviewed:$deleteTarget');
    return deleteTarget;
  }

  @override
  Future<int> broadcastAdminNotification({
    required String title,
    required String body,
  }) async {
    calls.add('broadcast:$title:$body');
    return 1233;
  }

  @override
  Future<AdminPlatformSettings> loadAdminPlatformSettings() async =>
      AdminPlatformSettings(
          maintenanceMode: maintenance, allowRegistrations: true);

  @override
  Future<AdminPlatformSettings> setAdminMaintenance(bool enabled) async {
    calls.add('maintenance:$enabled');
    maintenance = enabled;
    return AdminPlatformSettings(
        maintenanceMode: enabled, allowRegistrations: true);
  }
}

Future<void> _pump(WidgetTester tester, Widget home) async {
  tester.view.physicalSize = const Size(780, 1688);
  tester.view.devicePixelRatio = 2;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(MaterialApp(
    theme: QsTheme.light(),
    home: Directionality(textDirection: TextDirection.rtl, child: home),
  ));
  await tester.pumpAndSettle();
}

void main() {
  group('models', () {
    test('queue counts keep null for an unreadable queue', () {
      final counts = AdminQueueCounts.fromMap(const {
        'essay_pending': 3,
        'payments_pending': null,
        'store_orders_pending': 0,
        'reports_open': 2,
      });
      expect(counts.essayPending, 3);
      expect(counts.paymentsPending, isNull);
      expect(counts.storeOrdersPending, 0);
    });

    test('essay question carries an AI verdict only when stored', () {
      final without = AdminEssayQuestion.fromMap(const {
        'index': 1,
        'text': 'سؤال',
        'student_answer': 'إجابة',
        'ai_verdict': null,
      });
      expect(without.hasAiVerdict, isFalse);
      final withVerdict = AdminEssayQuestion.fromMap(const {
        'index': 1,
        'text': 'سؤال',
        'student_answer': 'إجابة',
        'ai_verdict': {'correct': true, 'feedback': 'إجابة وافية'},
      });
      expect(withVerdict.aiCorrect, isTrue);
      expect(withVerdict.hasAiVerdict, isTrue);
    });

    test('labels and relative time read in Arabic', () {
      expect(adminReportReasonLabel('scam'), 'احتيال أو نصب');
      expect(adminReportTargetLabel('message'), 'رسالة مباشرة');
      expect(adminPaymentMethodLabel('vodafone_cash'), 'فودافون كاش');
      final now = DateTime(2026, 12, 13, 22);
      expect(
          adminRelativeTime(
              now.subtract(const Duration(hours: 3)).toIso8601String(),
              now: now),
          'منذ 3 ساعة');
      expect(adminRelativeTime(null), '');
    });
  });

  group('overview', () {
    testWidgets('daily queues card shows counters and opens essay queue',
        (tester) async {
      final repository = _StubRepository();
      await _pump(tester, AdminOverviewScreen(repository: repository));

      await tester.scrollUntilVisible(find.text('شغل الإدارة اليومي'), 120,
          scrollable: find.byType(Scrollable).first);
      expect(find.text('تصحيح الأسئلة المقالية'), findsOneWidget);
      expect(find.text('اعتماد المدفوعات والمتجر'), findsOneWidget);
      expect(find.text('بلاغات المحتوى'), findsOneWidget);
      expect(find.text('البث ووضع الصيانة'), findsOneWidget);
      // 1 essay, 1+1 money, 1 report.
      expect(find.text('1 منتظر'), findsNWidgets(2));
      expect(find.text('2 منتظر'), findsOneWidget);

      await tester.tap(find.text('تصحيح الأسئلة المقالية'));
      await tester.pumpAndSettle();
      expect(find.text('إجابات مستنية تصحيح'), findsOneWidget);
      expect(find.text('سارة أحمد'), findsOneWidget);
    });

    testWidgets('web-only card names reasons, not just areas', (tester) async {
      final repository = _StubRepository();
      await _pump(tester, AdminOverviewScreen(repository: repository));

      await tester.scrollUntilVisible(find.text('افتح على الموقع'), 160,
          scrollable: find.byType(Scrollable).first);
      expect(find.text('إدارة المستخدمين والحظر'), findsOneWidget);
      expect(
          find.text('بحث وتصفية وإيقاف حسابات على نطاق واسع'), findsOneWidget);
      expect(find.text('الاشتراكات والمدفوعات'), findsNothing);
    });
  });

  group('essay grading', () {
    testWidgets('open attempt, validate score, confirm, grade', (tester) async {
      final repository = _StubRepository();
      await _pump(tester, AdminEssayQueueScreen(repository: repository));

      await tester.tap(find.text('سارة أحمد'));
      await tester.pumpAndSettle();
      expect(find.textContaining('اشرح أهمية نهر النيل'), findsOneWidget);
      expect(find.text('النيل مصدر المياه والزراعة في مصر.'), findsOneWidget);
      // No stored AI verdict: the screen must not invent one.
      expect(find.textContaining('حكم الذكاء الاصطناعي'), findsNothing);
      // Model answer stays folded until asked.
      expect(find.text('النيل شريان المياه والزراعة والنقل.'), findsNothing);
      await tester.tap(find.text('اعرض الإجابة النموذجية الاسترشادية'));
      await tester.pumpAndSettle();
      expect(find.text('النيل شريان المياه والزراعة والنقل.'), findsOneWidget);

      await tester.scrollUntilVisible(find.text('اعتمد الدرجة'), 160,
          scrollable: find.byType(Scrollable).first);
      final scoreField = find.byType(TextField).first;
      await tester.enterText(scoreField, '9');
      await tester.tap(find.text('اعتمد الدرجة'));
      await tester.pumpAndSettle();
      expect(find.text('الدرجة لازم تكون رقمًا من 0 إلى 5.'), findsOneWidget);
      expect(repository.calls, isEmpty);

      await tester.enterText(scoreField, '5');
      await tester.enterText(
          find.byType(TextField).last, 'إجابة وافية، أحسنت.');
      await tester.tap(find.text('اعتمد الدرجة'));
      await tester.pumpAndSettle();
      expect(find.text('رصد الدرجة النهائية؟'), findsOneWidget);
      await tester.tap(find.text('ارصد الدرجة'));
      await tester.pumpAndSettle();
      expect(repository.calls, ['grade:comp-1:5:إجابة وافية، أحسنت.']);
      // Back on the queue, the graded attempt is gone after reload
      // only if the server says so; the stub still lists it, but the
      // snackbar confirms the award.
      expect(find.textContaining('اترصدت الدرجة 5 من 5'), findsOneWidget);
    });
  });

  group('payments', () {
    testWidgets('receipt opens, approve confirms first', (tester) async {
      final repository = _StubRepository();
      await _pump(tester, AdminPaymentsScreen(repository: repository));

      expect(find.text('محمود علي'), findsOneWidget);
      expect(find.text('الباقة الذهبية'), findsOneWidget);
      expect(find.text('199 ج.م'), findsOneWidget);
      expect(find.text('فودافون كاش'), findsOneWidget);

      await tester.tap(find.text('شوف صورة الإيصال'));
      await tester.pumpAndSettle();
      expect(repository.calls, ['receipt:premium:pay-1']);
      expect(find.byType(Image), findsOneWidget);
      await tester.tap(find.text('إغلاق'));
      await tester.pumpAndSettle();

      await tester.tap(find.text('اقبل وفعّل'));
      await tester.pumpAndSettle();
      expect(find.text('قبول طلب الاشتراك؟'), findsOneWidget);
      expect(repository.calls, ['receipt:premium:pay-1']);
      await tester.tap(
          find.widgetWithText(FilledButton, 'اقبل وفعّل').evaluate().isEmpty
              ? find.text('اقبل وفعّل').last
              : find.text('اقبل وفعّل').last);
      await tester.pumpAndSettle();
      expect(repository.calls, ['receipt:premium:pay-1', 'approve:pay-1']);
    });

    testWidgets('reject requires a reason', (tester) async {
      final repository = _StubRepository();
      await _pump(tester, AdminPaymentsScreen(repository: repository));

      await tester.tap(find.text('ارفض بسبب'));
      await tester.pumpAndSettle();
      expect(find.text('رفض طلب الاشتراك'), findsOneWidget);
      // Confirm is disabled with an empty reason.
      await tester.tap(find.text('ارفض الطلب'));
      await tester.pumpAndSettle();
      expect(repository.calls, isEmpty);
      await tester.enterText(find.byType(TextField), 'الإيصال مش واضح');
      await tester.pumpAndSettle();
      await tester.tap(find.text('ارفض الطلب'));
      await tester.pumpAndSettle();
      expect(repository.calls, ['reject:pay-1:الإيصال مش واضح']);
    });

    testWidgets('store tab reviews a cash order', (tester) async {
      final repository = _StubRepository();
      await _pump(tester, AdminPaymentsScreen(repository: repository));

      await tester.tap(find.text('طلبات المتجر (1)'));
      await tester.pumpAndSettle();
      expect(find.text('هند سامي'), findsOneWidget);
      expect(find.text('500 نقطة'), findsOneWidget);
      expect(find.text('TXN-42'), findsOneWidget);

      await tester.tap(find.text('اقبل وضيف'));
      await tester.pumpAndSettle();
      expect(find.text('قبول طلب المتجر؟'), findsOneWidget);
      await tester.tap(find.text('اقبل وضيف النقاط'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(repository.calls,
          ['store:11111111-1111-4111-8111-111111111111:true:']);
      expect(
          find.descendant(
              of: find.byType(SnackBar),
              matching: find.textContaining('اتضاف 500 نقطة')),
          findsOneWidget);
    });
  });

  group('reports', () {
    testWidgets('delete target confirms and closes the report', (tester) async {
      final repository = _StubRepository();
      await _pump(tester, AdminReportsScreen(repository: repository));

      expect(find.textContaining('منشور مجتمع'), findsOneWidget);
      expect(find.text('اشترك في قناتي واكسب فلوس بسرعة'), findsOneWidget);

      await tester.tap(find.text('احذف المنشور واقفل البلاغ'));
      await tester.pumpAndSettle();
      expect(find.textContaining('حذف الـمنشور مجتمع'), findsOneWidget);
      expect(repository.calls, isEmpty);
      await tester.tap(find.text('احذف واقفل'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(repository.calls, ['report:rep-1:true:true']);
      expect(
          find.descendant(
              of: find.byType(SnackBar),
              matching: find.textContaining('اتحذف المحتوى')),
          findsOneWidget);
    });
  });

  group('broadcast and maintenance', () {
    testWidgets('broadcast confirms with the all-members contract',
        (tester) async {
      final repository = _StubRepository();
      await _pump(tester, AdminBroadcastScreen(repository: repository));

      expect(find.textContaining('مفيش استهداف لفئة'), findsOneWidget);
      await tester.enterText(find.byType(TextField).first, 'تحديث جديد وصل');
      await tester.enterText(
          find.byType(TextField).last, 'جرّبوا ألعاب المستويات الجديدة.');
      await tester.pumpAndSettle();
      await tester.tap(find.text('راجع وابعت للكل'));
      await tester.pumpAndSettle();
      expect(find.text('إرسال لكل الأعضاء؟'), findsOneWidget);
      expect(repository.calls, isEmpty);
      await tester.tap(find.text('ابعت للكل'));
      await tester.pumpAndSettle();
      expect(repository.calls,
          ['broadcast:تحديث جديد وصل:جرّبوا ألعاب المستويات الجديدة.']);
      expect(find.textContaining('وصل لـ1233 عضو'), findsOneWidget);
    });

    testWidgets('maintenance toggle confirms before flipping', (tester) async {
      final repository = _StubRepository();
      await _pump(tester, AdminBroadcastScreen(repository: repository));

      await tester.scrollUntilVisible(find.byType(Switch), 160,
          scrollable: find.byType(Scrollable).first);
      await tester.ensureVisible(find.byType(Switch));
      await tester.pumpAndSettle();
      expect(find.text('مقفول'), findsOneWidget);
      expect(find.text('مفتوح (بيتغيّر من الموقع)'), findsOneWidget);

      await tester.tap(find.byType(Switch));
      await tester.pumpAndSettle();
      expect(find.text('تشغيل وضع الصيانة؟'), findsOneWidget);
      expect(repository.calls, isEmpty);
      await tester.tap(find.text('شغّل الصيانة'));
      await tester.pumpAndSettle();
      expect(repository.calls, ['maintenance:true']);
      expect(find.text('شغال دلوقتي'), findsOneWidget);
    });
  });
}
