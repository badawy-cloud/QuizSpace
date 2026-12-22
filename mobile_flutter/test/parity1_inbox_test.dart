// Parity Pack 1: bookmarks + notifications models, relative time,
// notification target routing, legal content, and the three new surfaces
// rendered as pure views (empty, error, rows, toggles, badge).
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quizspace_mobile/data/quizspace_repository.dart';
import 'package:quizspace_mobile/design/qs_tokens.dart';
import 'package:quizspace_mobile/design/qs_widgets.dart';
import 'package:quizspace_mobile/models/inbox_models.dart';
import 'package:quizspace_mobile/models/profile_models.dart';
import 'package:quizspace_mobile/screens/bookmarks_screen.dart';
import 'package:quizspace_mobile/screens/legal_screen.dart';
import 'package:quizspace_mobile/screens/notifications_screen.dart';
import 'package:quizspace_mobile/services/deep_link_service.dart';
import 'package:quizspace_mobile/widgets/nav_drawer.dart';

Widget _app(Widget child, {bool dark = false}) => MaterialApp(
      theme: dark ? QsTheme.dark() : QsTheme.light(),
      builder: (context, inner) => Directionality(
        textDirection: TextDirection.rtl,
        child: inner ?? const SizedBox.shrink(),
      ),
      home: Scaffold(body: SafeArea(child: child)),
    );

QuizModel _quiz(String id, String title) => QuizModel(
      id: id,
      title: title,
      description: 'وصف قصير للاختبار',
      creatorName: 'يوسف بدوي',
      category: 'علوم',
      totalPlays: 42,
      averageRating: 4.5,
    );

AppNotification _note({
  String id = 'n1',
  String title = 'إشعار تجريبي',
  bool isRead = false,
  String link = '',
  String type = 'info',
  String resourceType = '',
  String resourceId = '',
}) =>
    AppNotification(
      id: id,
      title: title,
      body: 'تفاصيل الإشعار هنا',
      type: type,
      senderName: 'QuizSpace',
      isRead: isRead,
      createdAt: DateTime(2026, 12, 13, 11, 30),
      link: link,
      resourceType: resourceType,
      resourceId: resourceId,
    );

void main() {
  group('models', () {
    test('bookmarks payload keeps order, ids and gone rows', () {
      final result = BookmarksResult.fromPayload({
        'quiz_ids': ['q1', 'q2'],
        'bookmarks': [
          {
            'quiz_id': 'q1',
            'saved_at': '2026-12-13T10:00:00Z',
            'quiz': {'id': 'q1', 'title': 'اختبار واحد'},
          },
          {'quiz_id': 'q2', 'saved_at': null, 'quiz': null},
        ],
      });
      expect(result.quizIds, ['q1', 'q2']);
      expect(result.items.first.quiz?.title, 'اختبار واحد');
      expect(result.items.last.quiz, isNull);
    });

    test('notifications payload reads unread total, falls back to rows', () {
      final withCount = NotificationsResult.fromPayload({
        'unread_count': 7,
        'notifications': [
          {'id': 'a', 'title': 'أ', 'is_read': false},
        ],
      });
      expect(withCount.unreadCount, 7);
      final without = NotificationsResult.fromPayload({
        'notifications': [
          {'id': 'a', 'title': 'أ', 'is_read': false},
          {'id': 'b', 'title': 'ب', 'is_read': true},
        ],
      });
      expect(without.unreadCount, 1);
    });

    test('relative time speaks Arabic', () {
      final now = DateTime(2026, 12, 13, 12);
      expect(notificationRelativeTime(now, now), 'الآن');
      expect(
          notificationRelativeTime(
              now.subtract(const Duration(minutes: 5)), now),
          'منذ 5 دقيقة');
      expect(
          notificationRelativeTime(now.subtract(const Duration(hours: 1)), now),
          'منذ ساعة');
      expect(
          notificationRelativeTime(now.subtract(const Duration(hours: 3)), now),
          'منذ 3 ساعة');
      expect(
          notificationRelativeTime(now.subtract(const Duration(days: 2)), now),
          'منذ يومين');
      expect(notificationRelativeTime(DateTime(2026, 1, 2), now), '2/1/2026');
      expect(notificationRelativeTime(null, now), '');
    });
  });

  group('notification targets', () {
    test('stored link wins, then resource, then type', () {
      expect(notificationTarget(_note(link: '/#/offer/winter')),
          const DeepLinkTarget(DeepLinkKind.offer, 'winter'));
      expect(notificationTarget(_note(link: '/#/rewards')),
          const DeepLinkTarget(DeepLinkKind.tab, 'rewards'));
      expect(
          notificationTarget(_note(resourceType: 'quiz', resourceId: 'quiz-7')),
          const DeepLinkTarget(DeepLinkKind.quiz, 'quiz-7'));
      expect(
          notificationTarget(
              _note(resourceType: 'profile', resourceId: 'member-3')),
          const DeepLinkTarget(DeepLinkKind.profile, 'member-3'));
      expect(
          notificationTarget(
              _note(resourceType: 'classroom', resourceId: 'class-1')),
          const DeepLinkTarget(DeepLinkKind.tab, 'classrooms'));
      expect(notificationTarget(_note(type: 'reward')),
          const DeepLinkTarget(DeepLinkKind.tab, 'rewards'));
      expect(notificationTarget(_note(type: 'info')), isNull);
    });
  });

  group('legal content', () {
    test('all six web pages, verbatim titles, no invented refund page', () {
      expect(legalPages.map((page) => page.key), [
        'terms',
        'privacy',
        'cookies',
        'acceptable-use',
        'contact',
        'portfolio'
      ]);
      expect(legalPageByKey('terms')?.title, 'شروط استخدام Quiz Space');
      expect(legalPageByKey('privacy')?.sections.length, 10);
      expect(legalPageByKey('refund'), isNull);
      // The refund wording lives inside the terms, as on the web.
      final subscriptions = legalPageByKey('terms')!
          .sections
          .firstWhere((section) => section.title == 'الاشتراكات والمدفوعات');
      expect(subscriptions.body, contains('طلبات الدعم أو الاسترداد'));
    });
  });

  group('bookmarks view', () {
    testWidgets('rows, gone stub, remove and open', (tester) async {
      BookmarkedQuiz? opened;
      BookmarkedQuiz? removed;
      await tester.pumpWidget(_app(BookmarksView(
        items: [
          BookmarkedQuiz(quizId: 'q1', quiz: _quiz('q1', 'عواصم العالم')),
          const BookmarkedQuiz(quizId: 'q2'),
        ],
        loading: false,
        failed: false,
        onRefresh: () async {},
        onOpen: (item) => opened = item,
        onRemove: (item) => removed = item,
      )));
      await tester.pump(const Duration(milliseconds: 500));
      expect(find.text('المحفوظة'), findsOneWidget);
      expect(find.text('عواصم العالم'), findsOneWidget);
      expect(find.text('اختبار لم يعد متاحًا'), findsOneWidget);
      await tester.tap(find.bySemanticsLabel('إزالة من المحفوظة').first);
      expect(removed?.quizId, 'q1');
      await tester.tap(find.text('عواصم العالم'));
      expect(opened?.quizId, 'q1');
    });

    testWidgets('empty and error states offer a way forward', (tester) async {
      var retries = 0;
      await tester.pumpWidget(_app(BookmarksView(
        items: const [],
        loading: false,
        failed: false,
        onRefresh: () async => retries++,
        onOpen: (_) {},
        onRemove: (_) {},
      )));
      await tester.pump(const Duration(milliseconds: 500));
      expect(find.text('لسه مفيش حاجة محفوظة'), findsOneWidget);

      await tester.pumpWidget(_app(BookmarksView(
        items: const [],
        loading: false,
        failed: true,
        onRefresh: () async => retries++,
        onOpen: (_) {},
        onRemove: (_) {},
      )));
      await tester.pump(const Duration(milliseconds: 500));
      expect(find.text('تعذر تحميل المحفوظة'), findsOneWidget);
      await tester.tap(find.text('إعادة المحاولة'));
      expect(retries, 1);
    });
  });

  group('notifications view', () {
    testWidgets('unread stamp, mark-all, dismiss and open', (tester) async {
      AppNotification? opened;
      AppNotification? dismissed;
      var markAll = 0;
      await tester.pumpWidget(_app(NotificationsView(
        items: [
          _note(id: 'n1', title: 'جديد عليك'),
          _note(id: 'n2', title: 'قديم', isRead: true),
        ],
        unreadCount: 1,
        loading: false,
        failed: false,
        now: DateTime(2026, 12, 13, 12),
        onRefresh: () async {},
        onOpen: (item) => opened = item,
        onMarkRead: (_) {},
        onMarkAllRead: () => markAll++,
        onDismiss: (item) => dismissed = item,
      )));
      await tester.pump(const Duration(milliseconds: 500));
      expect(find.text('الإشعارات'), findsOneWidget);
      expect(find.text('جديد'), findsOneWidget);
      expect(find.text('منذ 30 دقيقة'), findsWidgets);
      await tester.tap(find.text('قراءة الكل'));
      expect(markAll, 1);
      await tester.tap(find.bySemanticsLabel('إخفاء الإشعار').first);
      expect(dismissed?.id, 'n1');
      await tester.tap(find.text('جديد عليك'));
      expect(opened?.id, 'n1');
    });

    testWidgets('empty and error states', (tester) async {
      await tester.pumpWidget(_app(NotificationsView(
        items: const [],
        unreadCount: 0,
        loading: false,
        failed: false,
        now: DateTime(2026, 12, 13, 12),
        onRefresh: () async {},
        onOpen: (_) {},
        onMarkRead: (_) {},
        onMarkAllRead: () {},
        onDismiss: (_) {},
      )));
      await tester.pump(const Duration(milliseconds: 500));
      expect(find.text('مفيش إشعارات لسه'), findsOneWidget);
      expect(find.text('قراءة الكل'), findsNothing);
    });
  });

  group('card toggle, drawer badge, header bell', () {
    testWidgets('quiz card bookmark button reports the toggle', (tester) async {
      var toggles = 0;
      await tester.pumpWidget(_app(ListView(children: [
        QsQuizCard(
          quiz: _quiz('q1', 'عواصم العالم'),
          bookmarked: false,
          onToggleBookmark: () => toggles++,
          onOpen: () {},
        ),
      ])));
      await tester.pump(const Duration(milliseconds: 300));
      await tester.tap(find.bySemanticsLabel('حفظ في المحفوظة'));
      expect(toggles, 1);
    });

    testWidgets('drawer row and header action carry the unread count',
        (tester) async {
      await tester.pumpWidget(_app(const QsNavDrawer(
        groups: [
          QsNavGroup(label: 'حساب', destinations: [
            QsNavDestination(
              id: 'notifications',
              label: 'الإشعارات',
              icon: Icons.notifications_none_rounded,
              selectedIcon: Icons.notifications_rounded,
              badgeCount: 3,
            ),
          ]),
        ],
        selectedId: 'notifications',
      )));
      await tester.pump(const Duration(milliseconds: 500));
      expect(find.text('3'), findsOneWidget);

      await tester.pumpWidget(_app(QsHeaderBar(
        title: 'الرئيسية',
        actions: [
          QsHeaderAction(
            icon: Icons.notifications_active_rounded,
            label: 'الإشعارات',
            badgeCount: 12,
            onTap: () {},
          ),
        ],
      )));
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('12'), findsOneWidget);
    });

    testWidgets('drawer groups fold, search cuts across them', (tester) async {
      await tester.pumpWidget(_app(const QsNavDrawer(
        groups: [
          QsNavGroup(label: 'تعلّم', destinations: [
            QsNavDestination(
              id: 'landing',
              label: 'الرئيسية',
              icon: Icons.home_outlined,
              selectedIcon: Icons.home_rounded,
            ),
          ]),
          QsNavGroup(label: 'حساب', destinations: [
            QsNavDestination(
              id: 'settings',
              label: 'الإعدادات',
              icon: Icons.settings_outlined,
              selectedIcon: Icons.settings_rounded,
            ),
          ]),
        ],
        selectedId: 'landing',
      )));
      await tester.pump(const Duration(milliseconds: 500));

      // Essentials first: the first group is open, the rest fold away.
      expect(find.text('الرئيسية'), findsOneWidget);
      expect(find.text('حساب'), findsOneWidget);
      expect(find.text('الإعدادات'), findsNothing);

      // The header unfolds its group.
      await tester.tap(find.text('حساب'));
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.text('الإعدادات'), findsOneWidget);

      // Search finds a destination in any group, folded or not.
      await tester.enterText(find.byType(TextField), 'إعداد');
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.text('الإعدادات'), findsOneWidget);
      expect(find.text('الرئيسية'), findsNothing);

      await tester.enterText(find.byType(TextField), 'حاجة مش موجودة');
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.text('مفيش حاجة بالاسم ده في القائمة.'), findsOneWidget);
    });
  });

  group('screens against a stub repository', () {
    testWidgets('bookmarks screen removes through the repository',
        (tester) async {
      final repo = _StubRepository();
      await tester.pumpWidget(_app(BookmarksScreen(repository: repo)));
      await tester.pump(const Duration(milliseconds: 500));
      expect(find.text('عواصم العالم'), findsOneWidget);
      await tester.pump(const Duration(milliseconds: 500));
      await tester.tap(find.bySemanticsLabel('إزالة من المحفوظة'));
      await tester.pump(const Duration(milliseconds: 500));
      expect(repo.removedBookmarks, ['q1']);
      expect(find.text('لسه مفيش حاجة محفوظة'), findsOneWidget);
    });

    testWidgets('notifications screen marks read and reports unread',
        (tester) async {
      final repo = _StubRepository();
      final unreadReports = <int>[];
      DeepLinkTarget? routed;
      await tester.pumpWidget(_app(NotificationsScreen(
        repository: repo,
        onOpenTarget: (target) => routed = target,
        onUnreadChanged: unreadReports.add,
      )));
      await tester.pump(const Duration(milliseconds: 500));
      expect(find.text('اختبار جديد من صديق'), findsOneWidget);
      await tester.tap(find.text('اختبار جديد من صديق'));
      await tester.pump(const Duration(milliseconds: 500));
      expect(repo.markedRead, ['n1']);
      expect(routed, const DeepLinkTarget(DeepLinkKind.quiz, 'quiz-7'));
      expect(unreadReports.last, 0);
    });

    testWidgets('legal index opens a page with its sections', (tester) async {
      await tester.pumpWidget(_app(const LegalScreen()));
      await tester.pump(const Duration(milliseconds: 500));
      expect(find.text('الشروط والسياسات'), findsOneWidget);
      await tester.tap(find.text('سياسة الخصوصية'));
      await tester.pump(const Duration(milliseconds: 600));
      await tester.scrollUntilVisible(find.text('بيانات الحساب'), 200,
          scrollable: find.byType(Scrollable).last);
      expect(find.text('بيانات الحساب'), findsOneWidget);
    });
  });
}

class _StubRepository extends QuizSpaceRepository {
  _StubRepository()
      : super(supabaseUrl: 'https://offline.invalid', supabaseAnonKey: 'x');

  final removedBookmarks = <String>[];
  final markedRead = <String>[];

  @override
  Future<BookmarksResult> loadBookmarks() async => BookmarksResult(
        quizIds: const ['q1'],
        items: [
          BookmarkedQuiz(quizId: 'q1', quiz: _quiz('q1', 'عواصم العالم'))
        ],
      );

  @override
  Future<void> removeBookmark(String quizId) async =>
      removedBookmarks.add(quizId);

  @override
  Future<NotificationsResult> loadNotifications({int limit = 50, int offset = 0}) async =>
      NotificationsResult(
        unreadCount: 1,
        items: [
          _note(
            id: 'n1',
            title: 'اختبار جديد من صديق',
            resourceType: 'quiz',
            resourceId: 'quiz-7',
          ),
        ],
      );

  @override
  Future<void> markNotificationRead(String notificationId) async =>
      markedRead.add(notificationId);
}
