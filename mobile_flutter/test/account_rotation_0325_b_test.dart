// Account-rotation fixes (03:25 audit, notifications/push slice):
// foreground push drawing rules, tray tags, other-account payloads,
// stale register retries, the prompted flag, and inbox badge/paging
// arithmetic under in-flight mutations.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quizspace_mobile/data/quizspace_repository.dart';
import 'package:quizspace_mobile/design/qs_tokens.dart';
import 'package:quizspace_mobile/models/inbox_models.dart';
import 'package:quizspace_mobile/screens/notifications_screen.dart';
import 'package:quizspace_mobile/services/permissions_service.dart';
import 'package:quizspace_mobile/services/push_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

AppNotification _note(int i, {bool isRead = false, String type = 'info'}) =>
    AppNotification(
      id: 'n$i',
      title: 'إشعار $i',
      body: 'تفاصيل $i',
      type: type,
      isRead: isRead,
      createdAt: DateTime(2027, 1, 1, 12),
    );

class _Stub extends QuizSpaceRepository {
  _Stub() : super(supabaseUrl: 'https://offline.invalid', supabaseAnonKey: 'x');

  List<AppNotification> serverItems = const [];
  int serverUnread = 0;
  final List<int> offsets = <int>[];
  Completer<void>? markGate;
  Completer<void>? dismissGate;
  bool markAllFails = false;

  @override
  Future<NotificationsResult> loadNotifications(
      {int limit = 50, int offset = 0}) async {
    offsets.add(offset);
    final page = serverItems.skip(offset).take(limit).toList();
    return NotificationsResult(items: page, unreadCount: serverUnread);
  }

  @override
  Future<int> loadUnreadNotificationCount() async => serverUnread;

  @override
  Future<void> markNotificationRead(String notificationId) async {
    await markGate?.future;
    serverUnread -= 1;
  }

  @override
  Future<void> markAllNotificationsRead() async {
    if (markAllFails) throw StateError('offline');
    serverUnread = 0;
  }

  @override
  Future<void> dismissNotification(String notificationId) async {
    await dismissGate?.future;
    serverItems =
        serverItems.where((row) => row.id != notificationId).toList();
  }
}

Widget _app(_Stub stub,
        {List<int>? badges, ValueChanged<dynamic>? onTarget}) =>
    MaterialApp(
      theme: QsTheme.light(),
      builder: (context, inner) => Directionality(
        textDirection: TextDirection.rtl,
        child: inner ?? const SizedBox.shrink(),
      ),
      home: Scaffold(
        body: NotificationsScreen(
          repository: stub,
          onUnreadChanged: badges?.add,
          onOpenTarget: onTarget == null ? null : (target) => onTarget(target),
        ),
      ),
    );

void main() {
  group('foreground push drawing', () {
    test('data-only and expired pushes draw nothing', () {
      expect(
          shouldDrawForegroundPush(
              expired: false,
              hasNotificationBlock: false,
              title: '',
              body: '',
              isApproval: false),
          isFalse);
      expect(
          shouldDrawForegroundPush(
              expired: true,
              hasNotificationBlock: true,
              title: 'عنوان',
              body: 'نص',
              isApproval: false),
          isFalse);
      expect(
          shouldDrawForegroundPush(
              expired: true,
              hasNotificationBlock: false,
              title: '',
              body: '',
              isApproval: true),
          isFalse);
    });

    test('real notices and approvals draw', () {
      expect(
          shouldDrawForegroundPush(
              expired: false,
              hasNotificationBlock: true,
              title: '',
              body: '',
              isApproval: false),
          isTrue);
      expect(
          shouldDrawForegroundPush(
              expired: false,
              hasNotificationBlock: false,
              title: ' ',
              body: 'نص فقط',
              isApproval: false),
          isTrue);
      expect(
          shouldDrawForegroundPush(
              expired: false,
              hasNotificationBlock: false,
              title: '',
              body: '',
              isApproval: true),
          isTrue);
    });
  });

  group('tray tags and owner binding', () {
    test('stable tag from approval, notification id, then message id', () {
      expect(pushTrayTag({}, approvalId: 'abc'), 'security-approval-abc');
      expect(pushTrayTag({'notification_id': 'n7'}, messageId: 'm1'),
          'quizspace-notification-n7');
      expect(pushTrayTag({'id': 'n8'}), 'quizspace-notification-n8');
      expect(pushTrayTag({}, messageId: 'm1'), 'quizspace-push-m1');
      expect(pushTrayTag({}), isNull);
    });

    test('payload naming another account is refused, unnamed is not', () {
      expect(pushPayloadForOtherAccount({'uid': 'old'}, 'new'), isTrue);
      expect(pushPayloadForOtherAccount({'user_id': 'old'}, null), isTrue);
      expect(pushPayloadForOtherAccount({'uid': 'same'}, 'same'), isFalse);
      expect(pushPayloadForOtherAccount({'type': 'reward'}, 'new'), isFalse);
    });

    test('superseded register retry is recognised', () {
      expect(
          isSupersededRegisterRetry(retryToken: 'old', currentToken: 'new'),
          isTrue);
      expect(
          isSupersededRegisterRetry(retryToken: 'same', currentToken: 'same'),
          isFalse);
      expect(isSupersededRegisterRetry(retryToken: null, currentToken: 'new'),
          isFalse);
    });
  });

  group('inbox arithmetic', () {
    test('pending delta adjusts a stale server count', () {
      expect(unreadWithPendingDelta(50, -1), 49);
      expect(unreadWithPendingDelta(0, -3), 0);
      expect(unreadWithPendingDelta(7, 0), 7);
    });

    test('mark-all rollback assigns instead of double-counting', () {
      // 3 unread loaded, one dismiss rollback already counted its row
      // (badge 1): rollback target is the 3 restored rows, not 1 + 3.
      expect(
          markAllRollbackUnread(
              previousUnread: 3, wasUnreadLoaded: 3, restoredPresent: 3),
          3);
      // Unread beyond the page survives the rollback.
      expect(
          markAllRollbackUnread(
              previousUnread: 80, wasUnreadLoaded: 50, restoredPresent: 49),
          79);
    });

    test('paging offset counts pending dismissals', () {
      expect(
          nextNotificationsOffset(
              fetchedCount: 50, dismissedCount: 0, pendingDismissCount: 1),
          49);
      expect(
          nextNotificationsOffset(
              fetchedCount: 50, dismissedCount: 2, pendingDismissCount: 0),
          48);
    });
  });

  group('notification permission prompted flag', () {
    const channel = MethodChannel('io.quizspace.mobile/permissions');
    var requests = 0;
    var grantedChecks = 0;
    var granted = true;
    Object? requestError;
    Completer<bool>? requestGate;

    setUp(() {
      TestWidgetsFlutterBinding.ensureInitialized();
      SharedPreferences.setMockInitialValues({});
      requests = 0;
      grantedChecks = 0;
      granted = true;
      requestError = null;
      requestGate = null;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
        switch (call.method) {
          case 'request':
            requests += 1;
            if (requestError != null) throw requestError!;
            if (requestGate != null) return requestGate!.future;
            return true;
          case 'isGranted':
            grantedChecks += 1;
            return granted;
          default:
            return null;
        }
      });
    });

    tearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null);
    });

    test('a failed request does not mark the member as prompted', () async {
      final service = AppPermissionsService();
      requestError = PlatformException(code: 'no_activity');
      expect(await service.requestNotificationsOnce(), isFalse);
      // The next attempt prompts again instead of treating the member
      // as someone who already denied.
      requestError = null;
      expect(await service.requestNotificationsOnce(), isTrue);
      expect(requests, 2);
      // Now prompted: the once-guard answers from the grant state.
      expect(await service.requestNotificationsOnce(), isTrue);
      expect(requests, 2);
      expect(grantedChecks, 1);
    });

    test('concurrent prompts share one system dialog', () async {
      final service = AppPermissionsService();
      granted = false;
      requestGate = Completer<bool>();
      final first = service.requestNotificationsOnce();
      final second = AppPermissionsService().requestNotificationsFromSheet();
      await Future<void>.delayed(Duration.zero);
      requestGate!.complete(false);
      expect(await first, isFalse);
      expect(await second, isFalse);
      expect(requests, 1);
    });
  });

  group('inbox under in-flight mutations', () {
    testWidgets('load-more does not bounce the badge over a pending '
        'mark-read', (tester) async {
      final stub = _Stub()
        ..serverItems = [for (var i = 0; i < 51; i++) _note(i)]
        ..serverUnread = 51
        ..markGate = Completer<void>();
      final badges = <int>[];
      await tester.pumpWidget(_app(stub, badges: badges));
      await tester.pumpAndSettle();
      expect(badges.last, 51);

      final semantics = tester.ensureSemantics();
      await tester.tap(find.bySemanticsLabel('تحديد كمقروء').first);
      await tester.pump();
      expect(badges.last, 50);

      // Page in while the mark is still on its way: the server count
      // in that answer (51) predates the mark.
      await tester.scrollUntilVisible(
          find.text('عرض المزيد من الإشعارات'), 400,
          scrollable: find.byType(Scrollable).first);
      await tester.tap(find.text('عرض المزيد من الإشعارات'));
      await tester.pumpAndSettle();
      expect(badges.last, 50);
      expect(badges.where((count) => count == 51).length, 1);

      stub.markGate!.complete();
      await tester.pumpAndSettle();
      expect(badges.last, 50);
      semantics.dispose();
    });

    testWidgets('load-more during a pending dismiss uses the shifted '
        'offset', (tester) async {
      final stub = _Stub()
        ..serverItems = [for (var i = 0; i < 51; i++) _note(i)]
        ..serverUnread = 51
        ..dismissGate = Completer<void>();
      await tester.pumpWidget(_app(stub));
      await tester.pumpAndSettle();

      final semantics = tester.ensureSemantics();
      await tester.tap(find.bySemanticsLabel('إخفاء الإشعار').first);
      await tester.pump();

      await tester.scrollUntilVisible(
          find.text('عرض المزيد من الإشعارات'), 400,
          scrollable: find.byType(Scrollable).first);
      await tester.tap(find.text('عرض المزيد من الإشعارات'));
      await tester.pumpAndSettle();
      // 50 fetched, one dismissal in flight: offset 49, so the row
      // that shifted into place is not skipped.
      expect(stub.offsets.last, 49);

      stub.dismissGate!.complete();
      await tester.pumpAndSettle();
      semantics.dispose();
    });

    testWidgets('failed mark-all restores the badge exactly once',
        (tester) async {
      final stub = _Stub()
        ..serverItems = [_note(1), _note(2), _note(3)]
        ..serverUnread = 3
        ..markAllFails = true;
      final badges = <int>[];
      await tester.pumpWidget(_app(stub, badges: badges));
      await tester.pumpAndSettle();
      await tester.tap(find.text('قراءة الكل'));
      await tester.pumpAndSettle();
      expect(badges.last, 3);
    });

    testWidgets('debounce blocks the same row, not the next row',
        (tester) async {
      final stub = _Stub()
        ..serverItems = [
          _note(1, type: 'reward'),
          _note(2, type: 'reward'),
        ]
        ..serverUnread = 2;
      final targets = <dynamic>[];
      await tester.pumpWidget(_app(stub, onTarget: targets.add));
      await tester.pumpAndSettle();
      await tester.tap(find.text('إشعار 1'));
      await tester.pump();
      await tester.tap(find.text('إشعار 2'));
      await tester.pump();
      await tester.tap(find.text('إشعار 2'));
      await tester.pump();
      expect(targets.length, 2);
    });
  });
}
