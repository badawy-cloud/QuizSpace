// Perf rotation 1255 slice A: messages / notifications / community
// lists build lazily (ListView.builder) instead of constructing every
// row up front, so a row far below the fold is not in the tree at all
// until scrolled to (or filtered to). Behaviour around the lists —
// search, the read receipt, empty states — is unchanged.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quizspace_mobile/design/qs_tokens.dart';
import 'package:quizspace_mobile/models/community_models.dart';
import 'package:quizspace_mobile/models/inbox_models.dart';
import 'package:quizspace_mobile/screens/community_screen.dart';
import 'package:quizspace_mobile/screens/messages_screen.dart';
import 'package:quizspace_mobile/screens/notifications_screen.dart';

final _now = DateTime(2026, 12, 13, 21, 30);
const _count = 120;

void _phone(WidgetTester tester) {
  tester.view.physicalSize = const Size(390 * 2, 844 * 2);
  tester.view.devicePixelRatio = 2;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
}

Widget _app(Widget child) => MaterialApp(
      theme: QsTheme.light(),
      builder: (context, inner) => Directionality(
        textDirection: TextDirection.rtl,
        child: inner ?? const SizedBox.shrink(),
      ),
      home: Scaffold(body: SafeArea(child: child)),
    );

DmThread _thread(int i) => DmThread(
      contact: SocialMember(uid: 'user-$i', name: 'عضو رقم $i'),
      lastText: 'آخر رسالة $i',
      lastAt: _now.subtract(const Duration(minutes: 5)),
      unreadCount: 0,
    );

MessagesView _inbox(List<DmThread> threads) => MessagesView(
      threads: threads,
      loading: false,
      failed: false,
      blocksAvailable: true,
      now: _now,
      onRefresh: () async {},
      onOpenThread: (_) {},
      onOpenBlocked: () {},
    );

DmMessage _message(int i, {bool mine = false, bool failed = false}) =>
    DmMessage(
      id: 'msg-$i',
      senderId: mine ? 'me' : 'user-2',
      receiverId: mine ? 'user-2' : 'me',
      text: 'نص الرسالة $i',
      isMine: mine,
      isRead: true,
      failed: failed,
      createdAt: _now.subtract(const Duration(minutes: 5)),
    );

ConversationView _conversation(List<DmMessage> messages) => ConversationView(
      contact: const SocialMember(uid: 'user-2', name: 'سارة محمود'),
      messages: messages,
      loading: false,
      errorMessage: null,
      loadingOlder: false,
      hasOlder: false,
      now: _now,
      onRetry: () async {},
      onLoadOlder: () {},
      onSend: (_) async => true,
      onRetryMessage: (_) {},
      onDeleteMessage: (_) {},
      onReportMessage: (_) {},
      onHeaderActions: () {},
    );

AppNotification _note(int i) => AppNotification(
      id: 'n$i',
      title: 'إشعار رقم $i',
      body: 'تفاصيل الإشعار هنا',
      type: 'info',
      senderName: 'QuizSpace',
      isRead: true,
      createdAt: _now.subtract(const Duration(minutes: 5)),
    );

CommunityPost _post(int i) => CommunityPost(
      id: 'cp-$i',
      text: 'نص المنشور $i',
      authorId: 'user-$i',
      authorName: 'كاتب رقم $i',
      authorCustomId: 'writer$i',
      authorBadgeTier: '',
      likeCount: 0,
      reactions: const {},
      isMine: false,
      canEdit: false,
      canDelete: false,
      createdAt: _now.subtract(const Duration(minutes: 12)),
    );

CommunityView _feed(List<CommunityPost> posts) => CommunityView(
      posts: posts,
      loading: false,
      failed: false,
      loadingMore: false,
      hasMore: false,
      isAdmin: false,
      blocksAvailable: true,
      ownName: 'يوسف بدوي',
      ownPhotoUrl: '',
      ownFrameId: '',
      now: _now,
      onRefresh: () async {},
      onLoadMore: () {},
      onCreate: (_) async => true,
      onReact: (_, __) {},
      onEdit: (_, __) async => true,
      onDelete: (_) {},
      onReport: (_) {},
      onBlock: (_) {},
      onOpenAuthor: (_) {},
      onOpenInsights: (_) {},
      onOpenMessages: () {},
    );

void main() {
  testWidgets('inbox builds only near rows; search still reaches the last',
      (tester) async {
    _phone(tester);
    await tester.pumpWidget(
        _app(_inbox([for (var i = 0; i < _count; i++) _thread(i)])));
    await tester.pump(const Duration(milliseconds: 400));

    expect(find.text('عضو رقم 0'), findsOneWidget);
    // Not merely offstage: never built.
    expect(
        find.text('عضو رقم ${_count - 1}', skipOffstage: false), findsNothing);

    await tester.enterText(
        find.byType(TextField).first, 'عضو رقم ${_count - 1}');
    await tester.pump(const Duration(milliseconds: 400));
    // The row itself (its last-message line), not the search field's
    // own copy of the query.
    expect(find.text('آخر رسالة ${_count - 1}'), findsOneWidget);
    expect(find.text('عضو رقم 0', skipOffstage: false), findsNothing);
  });

  testWidgets('conversation builds only near bubbles', (tester) async {
    _phone(tester);
    await tester.pumpWidget(
        _app(_conversation([for (var i = 0; i < _count; i++) _message(i)])));
    await tester.pump(const Duration(milliseconds: 400));

    expect(find.text('نص الرسالة 0'), findsOneWidget);
    expect(find.text('نص الرسالة ${_count - 1}', skipOffstage: false),
        findsNothing);
  });

  testWidgets('receipt stays on the newest own, non-failed message',
      (tester) async {
    _phone(tester);
    await tester.pumpWidget(_app(_conversation([
      _message(0, mine: true),
      _message(1),
      _message(2, mine: true, failed: true),
    ])));
    await tester.pump(const Duration(milliseconds: 400));

    // The failed newest own bubble carries no receipt; the earlier
    // delivered one does — exactly one «اتقرت» on screen.
    expect(find.text('اتقرت'), findsOneWidget);
  });

  testWidgets('notifications build only near rows, footer included',
      (tester) async {
    _phone(tester);
    await tester.pumpWidget(_app(NotificationsView(
      items: [for (var i = 0; i < _count; i++) _note(i)],
      unreadCount: 0,
      loading: false,
      failed: false,
      now: _now,
      onRefresh: () async {},
      onOpen: (_) {},
      onMarkRead: (_) {},
      onMarkAllRead: () {},
      onDismiss: (_) {},
      hasMore: true,
      onLoadMore: () {},
    )));
    await tester.pump(const Duration(milliseconds: 400));

    expect(find.text('إشعار رقم 0'), findsOneWidget);
    expect(find.text('إشعار رقم ${_count - 1}', skipOffstage: false),
        findsNothing);
    expect(find.text('عرض المزيد من الإشعارات', skipOffstage: false),
        findsNothing);
  });

  testWidgets('community feed builds only near posts, footer included',
      (tester) async {
    _phone(tester);
    await tester
        .pumpWidget(_app(_feed([for (var i = 0; i < _count; i++) _post(i)])));
    await tester.pump(const Duration(milliseconds: 400));

    expect(find.text('كاتب رقم 0'), findsOneWidget);
    expect(
        find.text('كاتب رقم ${_count - 1}', skipOffstage: false), findsNothing);
    expect(
        find.text('وصلت لآخر المنشورات.', skipOffstage: false), findsNothing);
  });

  testWidgets('empty states still render under the header', (tester) async {
    _phone(tester);
    await tester.pumpWidget(_app(_inbox(const [])));
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('لسه مفيش محادثات'), findsOneWidget);

    await tester.pumpWidget(_app(NotificationsView(
      items: const [],
      unreadCount: 0,
      loading: false,
      failed: false,
      now: _now,
      onRefresh: () async {},
      onOpen: (_) {},
      onMarkRead: (_) {},
      onMarkAllRead: () {},
      onDismiss: (_) {},
    )));
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('مفيش إشعارات لسه'), findsOneWidget);

    await tester.pumpWidget(_app(_feed(const [])));
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('لا توجد منشورات حتى الآن'), findsOneWidget);
  });
}
