// Parity Pack 4 (community + direct messages) tests: model parsing
// fail-soft, the reaction toggle mirror, Arabic time wording, deep
// links opening the real destinations, and the views' honest states —
// feed with reactions, composer publish, empty/error, inbox unread,
// conversation receipts and the failed bubble that never fakes sent.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quizspace_mobile/design/qs_tokens.dart';
import 'package:quizspace_mobile/design/qs_widgets.dart';
import 'package:quizspace_mobile/models/community_models.dart';
import 'package:quizspace_mobile/screens/community_screen.dart';
import 'package:quizspace_mobile/screens/messages_screen.dart';
import 'package:quizspace_mobile/services/deep_link_service.dart';
import 'package:quizspace_mobile/widgets/community_widgets.dart';

final _now = DateTime(2026, 12, 13, 21, 30);

CommunityPost _post({
  String id = 'cp-1',
  bool mine = false,
  bool canEdit = false,
  Map<String, int> reactions = const {'like': 3, 'fire': 2},
  String? myReaction,
  int? viewsCount,
}) =>
    CommunityPost(
      id: id,
      text:
          'مين جرّب يذاكر التشريح بالخرائط الذهنية؟ فرقت معايا جدًا قبل الامتحان.',
      authorId: mine ? 'me' : 'user-2',
      authorName: mine ? 'يوسف بدوي' : 'سارة محمود',
      authorCustomId: mine ? 'youssef' : 'sara',
      authorBadgeTier: 'premium',
      likeCount: 4,
      reactions: reactions,
      myReaction: myReaction,
      isMine: mine,
      canEdit: canEdit,
      canDelete: canEdit,
      viewsCount: viewsCount,
      createdAt: _now.subtract(const Duration(minutes: 12)),
    );

void _phone(WidgetTester tester) {
  tester.view.physicalSize = const Size(390 * 2, 844 * 2);
  tester.view.devicePixelRatio = 2;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
}

Widget _app(Widget child, {bool dark = false}) => MaterialApp(
      theme: dark ? QsTheme.dark() : QsTheme.light(),
      builder: (context, child) => Directionality(
        textDirection: TextDirection.rtl,
        child: child!,
      ),
      home: Scaffold(body: SafeArea(child: child)),
    );

CommunityView _feed({
  List<CommunityPost>? posts,
  bool loading = false,
  bool failed = false,
  bool isAdmin = false,
  void Function(CommunityPost, String)? onReact,
  Future<bool> Function(String)? onCreate,
}) =>
    CommunityView(
      posts: posts ?? [_post(), _post(id: 'cp-2', mine: true, canEdit: true)],
      loading: loading,
      failed: failed,
      loadingMore: false,
      hasMore: false,
      isAdmin: isAdmin,
      blocksAvailable: true,
      ownName: 'يوسف بدوي',
      ownPhotoUrl: '',
      ownFrameId: '',
      now: _now,
      onRefresh: () async {},
      onLoadMore: () {},
      onCreate: onCreate ?? (_) async => true,
      onReact: onReact ?? (_, __) {},
      onEdit: (_, __) async => true,
      onDelete: (_) {},
      onReport: (_) {},
      onBlock: (_) {},
      onOpenAuthor: (_) {},
      onOpenInsights: (_) {},
      onOpenMessages: () {},
    );

DmThread _thread({int unread = 0, String name = 'سارة محمود'}) => DmThread(
      contact: SocialMember(uid: 'user-2', name: name, customId: 'sara'),
      lastText: 'تمام، هبعت لك ملخص المحاضرة دلوقتي',
      lastAt: _now.subtract(const Duration(minutes: 5)),
      unreadCount: unread,
    );

MessagesView _inbox({List<DmThread>? threads, bool failed = false}) =>
    MessagesView(
      threads: threads ?? [_thread(unread: 3), _thread(name: 'أحمد علي')],
      loading: false,
      failed: failed,
      blocksAvailable: true,
      now: _now,
      onRefresh: () async {},
      onOpenThread: (_) {},
      onOpenBlocked: () {},
    );

ConversationView _conversation({
  List<DmMessage>? messages,
  void Function(DmMessage)? onRetryMessage,
}) =>
    ConversationView(
      contact: const SocialMember(uid: 'user-2', name: 'سارة محمود'),
      messages: messages ??
          [
            DmMessage(
              id: 'msg-1',
              senderId: 'user-2',
              receiverId: 'me',
              text: 'أهلًا يوسف، خلصت ملخص التشريح؟',
              isRead: true,
              createdAt: _now.subtract(const Duration(minutes: 20)),
            ),
            DmMessage(
              id: 'msg-2',
              senderId: 'me',
              receiverId: 'user-2',
              text: 'أيوه، هبعته لك دلوقتي',
              isMine: true,
              isRead: true,
              createdAt: _now.subtract(const Duration(minutes: 18)),
            ),
          ],
      loading: false,
      errorMessage: null,
      loadingOlder: false,
      hasOlder: false,
      now: _now,
      onRetry: () async {},
      onLoadOlder: () {},
      onSend: (_) async => true,
      onRetryMessage: onRetryMessage ?? (_) {},
      onDeleteMessage: (_) {},
      onReportMessage: (_) {},
      onHeaderActions: () {},
    );

void main() {
  group('models fail soft', () {
    test('post parses counts and hides views for non-admins', () {
      final post = CommunityPost.fromMap({
        'id': 'cp-9',
        'text': 'منشور',
        'author_id': 'u1',
        'author_name': 'عضو',
        'like_count': 7,
        'reactions': {'like': 2, 'bogus': 9, 'fire': 0},
        'my_reaction': 'fire',
        'views_count': null,
        'created_at': '2026-12-13T19:00:00Z',
      });
      expect(post.reactions, {'like': 2});
      expect(post.myReaction, 'fire');
      expect(post.viewsCount, isNull);
      expect(post.displayTotal, 2);
    });

    test('garbage payloads read as empty, never as the word null', () {
      final page = CommunityFeedPage.fromPayload({
        'posts': [
          {'id': '', 'text': 'x'},
          'junk',
          {'id': 'cp-1', 'text': ''},
        ],
        'next_cursor': {'created_at': '', 'id': ''},
      });
      expect(page.posts, isEmpty);
      expect(page.hasMore, isFalse);
      final threads = DmThreadsResult.fromPayload({'threads': 'nope'});
      expect(threads.threads, isEmpty);
      expect(threads.unreadTotal, 0);
    });

    test('reaction toggle mirrors the server rule', () {
      final post = _post(reactions: const {'like': 3}, myReaction: 'like');
      final removed = post.toggledReaction('like');
      expect(removed.myReaction, isNull);
      expect(removed.reactions, {'like': 2});
      final moved = post.toggledReaction('fire');
      expect(moved.myReaction, 'fire');
      expect(moved.reactions, {'like': 2, 'fire': 1});
      final fresh = _post(reactions: const {}).toggledReaction('love');
      expect(fresh.reactions, {'love': 1});
    });

    test('arabic time wording', () {
      expect(socialTimeLabel(_now, now: _now), 'دلوقتي');
      expect(
          socialTimeLabel(_now.subtract(const Duration(minutes: 1)), now: _now),
          'من دقيقة');
      expect(
          socialTimeLabel(_now.subtract(const Duration(hours: 3)), now: _now),
          'من 3 ساعة');
      expect(socialTimeLabel(_now.subtract(const Duration(days: 2)), now: _now),
          'من 2 أيام');
      expect(socialClockLabel(DateTime(2026, 12, 13, 21, 5)), '9:05 مساءً');
      expect(socialClockLabel(DateTime(2026, 12, 13, 0, 5)), '12:05 صباحًا');
    });
  });

  group('deep links open the real destinations', () {
    test('community and messages are shell tabs now', () {
      expect(parseDeepLink('#/dashboard/community'),
          const DeepLinkTarget(DeepLinkKind.tab, 'community'));
      expect(parseDeepLink('#/dashboard/messages'),
          const DeepLinkTarget(DeepLinkKind.tab, 'messages'));
      expect(parseDeepLink('https://quiz-space.live/#/dashboard/community'),
          const DeepLinkTarget(DeepLinkKind.tab, 'community'));
      expect(parseDeepLink('#/dashboard/billing'),
          const DeepLinkTarget(DeepLinkKind.tab, 'billing'));
    });
  });

  group('community view', () {
    testWidgets('feed shows posts, reactions and the edit window hint',
        (tester) async {
      _phone(tester);
      await tester.pumpWidget(_app(_feed()));
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.text('المجتمع'), findsOneWidget);
      expect(find.text('سارة محمود'), findsOneWidget);
      await tester.drag(find.byType(ListView), const Offset(0, -520));
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.textContaining('تقدر تعدّل أو تحذف'), findsOneWidget);
      expect(find.byType(CommunityReactionRow), findsNWidgets(2));
    });

    testWidgets('tapping a reaction chip reports it', (tester) async {
      _phone(tester);
      String? reacted;
      await tester.pumpWidget(_app(_feed(
        posts: [_post()],
        onReact: (_, reaction) => reacted = reaction,
      )));
      await tester.pump(const Duration(milliseconds: 400));
      await tester.ensureVisible(find.bySemanticsLabel('نار'));
      await tester.pump(const Duration(milliseconds: 300));
      await tester.tap(find.bySemanticsLabel('نار'));
      await tester.pump();
      expect(reacted, 'fire');
    });

    testWidgets('composer publishes and clears on success', (tester) async {
      String? published;
      await tester.pumpWidget(_app(_feed(
        posts: const [],
        onCreate: (text) async {
          published = text;
          return true;
        },
      )));
      await tester.pump(const Duration(milliseconds: 400));
      await tester.enterText(
          find.byType(TextField).first, 'أول منشور ليا في المجتمع');
      await tester.pump();
      await tester.tap(find.text('نشر الآن'));
      await tester.pump(const Duration(milliseconds: 300));
      expect(published, 'أول منشور ليا في المجتمع');
    });

    testWidgets('empty and error states are honest', (tester) async {
      await tester.pumpWidget(_app(_feed(posts: const [])));
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.text('لا توجد منشورات حتى الآن'), findsOneWidget);

      await tester.pumpWidget(_app(_feed(posts: const [], failed: true)));
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.text('تعذر تحميل المجتمع'), findsOneWidget);
      expect(find.text('إعادة المحاولة'), findsOneWidget);
    });

    testWidgets('admin sees the views chip, members do not', (tester) async {
      await tester.pumpWidget(
          _app(_feed(posts: [_post(viewsCount: 42)], isAdmin: true)));
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.bySemanticsLabel('إحصائيات مشاهدات المنشور'), findsOneWidget);

      await tester.pumpWidget(_app(_feed(posts: [_post()])));
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.bySemanticsLabel('إحصائيات مشاهدات المنشور'), findsNothing);
    });
  });

  group('messages views', () {
    testWidgets('inbox shows unread counts and search filters', (tester) async {
      await tester.pumpWidget(_app(_inbox()));
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.text('الرسائل'), findsOneWidget);
      expect(find.textContaining('غير مقروءة'), findsWidgets);
      await tester.enterText(find.byType(TextField).first, 'أحمد');
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('أحمد علي'), findsOneWidget);
      expect(find.text('سارة محمود'), findsNothing);
    });

    testWidgets('inbox empty state points at the profile door', (tester) async {
      await tester.pumpWidget(_app(_inbox(threads: const [])));
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.text('لسه مفيش محادثات'), findsOneWidget);
      expect(find.textContaining('راسل العضو'), findsOneWidget);
    });

    testWidgets('conversation shows read receipt on the last own message',
        (tester) async {
      await tester.pumpWidget(_app(_conversation()));
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.text('اتقرت'), findsOneWidget);
      expect(find.text('أهلًا يوسف، خلصت ملخص التشريح؟'), findsOneWidget);
    });

    testWidgets('failed bubble stays failed with a working retry',
        (tester) async {
      DmMessage? retried;
      final failed = DmMessage(
        id: 'local-1',
        senderId: 'me',
        receiverId: 'user-2',
        text: 'رسالة ما وصلتش',
        isMine: true,
        failed: true,
        clientKey: 'att-test',
        createdAt: _now,
      );
      await tester.pumpWidget(_app(_conversation(
        messages: [failed],
        onRetryMessage: (message) => retried = message,
      )));
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.text('ما اتبعتتش'), findsOneWidget);
      expect(find.text('اتقرت'), findsNothing);
      await tester.tap(find.text('حاول تاني'));
      await tester.pump();
      expect(retried?.id, 'local-1');
      expect(retried?.clientKey, 'att-test');
    });
  });

  group('report sheet', () {
    testWidgets('needs a reason before it can send', (tester) async {
      _phone(tester);
      ({String reason, String details})? choice;
      await tester.pumpWidget(_app(Builder(
        builder: (context) => Center(
          child: ElevatedButton(
            onPressed: () async {
              choice = await showReportSheet(context, title: 'الإبلاغ');
            },
            child: const Text('افتح'),
          ),
        ),
      )));
      await tester.tap(find.text('افتح'));
      await tester.pumpAndSettle();
      final send = tester.widget<QsPrimaryButton>(find
          .ancestor(
              of: find.text('إرسال البلاغ'),
              matching: find.byType(QsPrimaryButton))
          .first);
      expect(send.onPressed, isNull);
      await tester.tap(find.text('مضايقة أو تنمر'));
      await tester.pump(const Duration(milliseconds: 300));
      await tester.tap(find.text('إرسال البلاغ'));
      await tester.pumpAndSettle();
      expect(choice?.reason, 'harassment');
    });
  });
}
