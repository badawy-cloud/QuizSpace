// Roles rotation 17:25, agent A: admin models/overview/widgets.
// Malformed server rows must not crash the parse or print as facts,
// a non-positive trial marker must not hide a payment row, the
// destructive report action needs both ids, untranslated English
// must not leak as an error, an unconfirmed role claim must not open
// a screen, a confirm sheet above the shell tab must die with the
// role, a partial money counter reads as a floor, and a double
// refresh coalesces into one queued rerun.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quizspace_mobile/data/quizspace_repository.dart';
import 'package:quizspace_mobile/design/qs_tokens.dart';
import 'package:quizspace_mobile/models/admin_models.dart';
import 'package:quizspace_mobile/screens/admin_overview_screen.dart';
import 'package:quizspace_mobile/screens/admin_widgets.dart';

class _Stub extends QuizSpaceRepository {
  _Stub()
      : super(
            supabaseUrl: 'https://offline.invalid', supabaseAnonKey: 'offline');

  int overviewCalls = 0;
  Completer<void>? overviewGate;
  AdminQueueCounts queues = const AdminQueueCounts(
      essayPending: 0, paymentsPending: 1, storeOrdersPending: 2,
      reportsOpen: 0);
  List<Map<String, dynamic>> problems = const [];

  @override
  Future<AdminOverview> loadAdminOverview() async {
    overviewCalls++;
    final gate = overviewGate;
    if (gate != null) await gate.future;
    return const AdminOverview(users: 10, quizzes: 3, completions: 7);
  }

  @override
  Future<AdminQueueCounts> loadAdminQueues() async => queues;

  @override
  Future<List<Map<String, dynamic>>> loadAdminQuizKeyProblems(
          {int limit = 50}) async =>
      problems;
}

Future<void> _pump(WidgetTester tester, Widget home) async {
  tester.view.physicalSize = const Size(1080, 3600);
  tester.view.devicePixelRatio = 2;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(
    MaterialApp(
      theme: QsTheme.light(),
      home: Directionality(textDirection: TextDirection.rtl, child: home),
    ),
  );
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 600));
}

void main() {
  group('malformed numeric rows', () {
    test('non-finite counts parse as unknown, never crash', () {
      final counts = AdminQueueCounts.fromMap({
        'essay_pending': double.nan,
        'payments_pending': double.infinity,
        'store_orders_pending': 'NaN',
        'reports_open': '5',
      });
      expect(counts.essayPending, isNull);
      expect(counts.paymentsPending, isNull);
      expect(counts.storeOrdersPending, isNull);
      expect(counts.reportsOpen, 5);
    });

    test('fractional strings are not counts; JSON doubles still round', () {
      final attempt = AdminEssayAttempt.fromMap({
        'score': '3.5',
        'total_questions': 10.0,
        'essay_count': '2',
      });
      expect(attempt.score, 0);
      expect(attempt.totalQuestions, 10);
      expect(attempt.essayCount, 2);
    });

    test('non-finite money parses as unrecorded', () {
      final request = AdminPaymentRequest.fromMap({
        'amount': 'Infinity',
        'plan_price': double.nan,
      });
      expect(request.amount, isNull);
      expect(request.planPrice, isNull);
    });
  });

  group('trial marker', () {
    test('zero or negative trial_days is not a trial', () {
      expect(AdminPaymentRequest.fromMap({'trial_days': 0}).isTrial, isFalse);
      expect(
          AdminPaymentRequest.fromMap({'trial_days': -3}).isTrial, isFalse);
      expect(AdminPaymentRequest.fromMap({'trial_days': 14}).isTrial, isTrue);
      expect(AdminPaymentRequest.fromMap({}).isTrial, isFalse);
    });
  });

  group('malformed text and bool rows', () {
    test('nested values do not dump as raw maps on the card', () {
      final request = AdminPaymentRequest.fromMap({
        'name': {'first': 'x'},
        'email': ['a@b.c'],
        'has_receipt': 'true',
      });
      expect(request.name, isEmpty);
      expect(request.email, isEmpty);
      expect(request.hasReceipt, isTrue);
    });

    test('string booleans keep their meaning in platform settings', () {
      final settings = AdminPlatformSettings.fromMap({
        'maintenance_mode': 'true',
        'allow_registrations': 'false',
      });
      expect(settings.maintenanceMode, isTrue);
      expect(settings.allowRegistrations, isFalse);
      expect(AdminPlatformSettings.fromMap({}).allowRegistrations, isTrue);
      expect(AdminPlatformSettings.fromMap({}).maintenanceMode, isFalse);
    });

    test('essay rows with non-string keys or nested answers survive', () {
      final detail = AdminEssayDetail.fromMap({
        'review_status': 'pending_creator_review',
        'questions': [
          {
            'index': 0,
            'text': 'سؤال',
            'student_answer': {'nested': true},
            'ai_verdict': {1: 'x', 'correct': true},
          },
          {2: 'orphan key'},
        ],
      });
      expect(detail.questions, hasLength(2));
      expect(detail.questions.first.studentAnswer, isEmpty);
      expect(detail.questions.first.aiCorrect, isTrue);
    });
  });

  group('content reports', () {
    Map<String, dynamic> row(Map<String, dynamic> over) => {
          'id': 'r1',
          'target_type': 'post',
          'target_id': 'p1',
          'target_exists': true,
          ...over,
        };

    test('delete needs both ids', () {
      expect(AdminContentReport.fromMap(row({})).canDeleteTarget, isTrue);
      expect(AdminContentReport.fromMap(row({'target_id': '  '}))
          .canDeleteTarget, isFalse);
      expect(
          AdminContentReport.fromMap(row({'id': ''})).canDeleteTarget, isFalse);
      expect(AdminContentReport.fromMap(row({'target_type': 'user'}))
          .canDeleteTarget, isFalse);
    });

    test('codes are normalised so labels and actions agree', () {
      final report = AdminContentReport.fromMap(
          row({'target_type': ' Post ', 'reason': ' Spam '}));
      expect(report.targetType, 'post');
      expect(report.canDeleteTarget, isTrue);
      expect(adminReportReasonLabel(report.reason), 'محتوى مزعج أو مكرر');
      expect(adminReportTargetLabel(' MESSAGE '), 'رسالة مباشرة');
    });
  });

  group('labels and relative time', () {
    test('payment method codes never leak raw English', () {
      expect(adminPaymentMethodLabel('bank_transfer'), 'تحويل بنكي');
      expect(adminPaymentMethodLabel('orange_cash'), 'طريقة دفع أخرى');
      expect(adminPaymentMethodLabel('vodafone_cash'), 'فودافون كاش');
      expect(adminPaymentMethodLabel('تحويل من البنك'), 'تحويل من البنك');
    });

    test('future stamps beyond clock skew read as their date', () {
      final now = DateTime(2027, 1, 2, 12);
      expect(
        adminRelativeTime(
            now.add(const Duration(days: 2)).toIso8601String(),
            now: now),
        '4/1/2027',
      );
      expect(
        adminRelativeTime(
            now.add(const Duration(minutes: 3)).toIso8601String(),
            now: now),
        'دلوقتي',
      );
    });

    test('past stamps keep the house counted-noun style', () {
      final now = DateTime(2027, 1, 2, 12);
      String ago(Duration d) =>
          adminRelativeTime(now.subtract(d).toIso8601String(), now: now);
      expect(ago(const Duration(minutes: 5)), 'منذ 5 دقيقة');
      expect(ago(const Duration(hours: 3)), 'منذ 3 ساعة');
      expect(ago(const Duration(days: 1)), 'منذ يوم');
    });
  });

  group('adminErrorText / isAdminAccessLost / revokedFor', () {
    test('untranslated English sentences fall back', () {
      expect(
        adminErrorText(
            const MobileSessionException(
                'Permission denied for table users'),
            'بديل'),
        'بديل',
      );
      expect(adminErrorText(const MobileSessionException('500'), 'بديل'),
          'بديل');
      expect(
        adminErrorText(
            const MobileSessionException('تعذر الاتصال بـ QuizSpace.'),
            'بديل'),
        'تعذر الاتصال بـ QuizSpace.',
      );
    });

    test('demotion codes match trimmed and lowercased', () {
      expect(
        isAdminAccessLost(
            const MobileSessionException('x', code: ' Forbidden ')),
        isTrue,
      );
      expect(isAdminAccessLost(const MobileSessionException('ADMIN_REQUIRED')),
          isTrue);
      expect(
        isAdminAccessLost(
            const MobileSessionException('مش موجود.', code: 'not_found')),
        isFalse,
      );
    });

    test('an unconfirmed admin claim does not open a screen', () {
      expect(
        adminAccessRevokedFor(
          ownerUid: 'a',
          state: (uid: 'a', isAdmin: true, confirmed: false),
        ),
        isTrue,
      );
      expect(
        adminAccessRevokedFor(
          ownerUid: 'a',
          state: (uid: 'a', isAdmin: true, confirmed: true),
        ),
        isFalse,
      );
    });
  });

  testWidgets('confirm sheet above the shell tab dies with the role',
      (tester) async {
    final stub = _Stub();
    stub.noteAdminAccess('', true);
    await _pump(
      tester,
      AdminAccessGuard(
        repository: stub,
        child: Builder(
          builder: (context) => Scaffold(
            body: Center(
              child: ElevatedButton(
                onPressed: () => showAdminConfirm(context,
                    title: 'تأكيد؟', body: 'نص', confirmLabel: 'نفّذ'),
                child: const Text('افتح'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('افتح'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));
    expect(find.text('نفّذ'), findsOneWidget);

    stub.revokeAdminAccess('');
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    // The sheet is gone and the closed door stands in its place.
    expect(find.text('نفّذ'), findsNothing);
    expect(find.text('القسم ده للإدارة بس'), findsOneWidget);
  });

  testWidgets('partial money counter reads as a floor, orphan problem '
      'row is not a button', (tester) async {
    final stub = _Stub();
    stub.noteAdminAccess('', true);
    stub.queues = const AdminQueueCounts(
        essayPending: 0, paymentsPending: null, storeOrdersPending: 5,
        reportsOpen: 0);
    stub.problems = [
      {'quiz_id': '  ', 'quiz_title': '', 'text': 'سؤال يتيم'},
    ];
    await _pump(tester, AdminOverviewScreen(repository: stub));
    expect(find.text('5+ منتظر'), findsOneWidget);
    expect(find.text('سؤال يتيم'), findsOneWidget);
    expect(find.byIcon(Icons.edit_rounded), findsNothing);
  });

  testWidgets('double refresh coalesces into one queued rerun',
      (tester) async {
    final stub = _Stub();
    stub.noteAdminAccess('', true);
    stub.overviewGate = Completer<void>();
    await _pump(tester, AdminOverviewScreen(repository: stub));
    expect(stub.overviewCalls, 1);

    final refresh = tester.widget<IconButton>(
        find.widgetWithIcon(IconButton, Icons.refresh_rounded));
    refresh.onPressed!();
    refresh.onPressed!();
    await tester.pump();
    // Still one load running; the two extra asks are one queued rerun.
    expect(stub.overviewCalls, 1);

    stub.overviewGate!.complete();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));
    expect(stub.overviewCalls, 2);
  });
}
