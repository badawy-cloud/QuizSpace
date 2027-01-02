// Roles rotation (classroom/community): role parsing must fail
// closed, the community owner edit/delete window must expire in the
// UI (not only on the server), and report/block doors must not appear
// when the server never said they exist.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quizspace_mobile/design/qs_tokens.dart';
import 'package:quizspace_mobile/models/classroom_models.dart';
import 'package:quizspace_mobile/models/community_models.dart';
import 'package:quizspace_mobile/screens/community_screen.dart';

ClassroomSummary _summary(String? role, {bool? allowMessages}) =>
    ClassroomSummary.fromMap({
      'id': 'c1',
      'name': 'أحياء',
      'code': 'ABC123',
      'created_by': 'teacher',
      'creator_name': 'معلم',
      'my_role': role,
      'member_count': 3,
      if (allowMessages != null) 'allow_student_messages': allowMessages,
    });

CommunityPost _post({
  bool mine = true,
  bool canEdit = true,
  DateTime? canEditUntil,
}) =>
    CommunityPost(
      id: 'p1',
      text: 'منشور للاختبار',
      authorId: mine ? 'me' : 'other',
      authorName: 'عضو',
      isMine: mine,
      canEdit: canEdit,
      canDelete: canEdit,
      canEditUntil: canEditUntil,
      createdAt: DateTime.now().subtract(const Duration(minutes: 10)),
    );

Widget _app(Widget child) => MaterialApp(
      theme: QsTheme.light(),
      builder: (context, child) => Directionality(
        textDirection: TextDirection.rtl,
        child: child!,
      ),
      home: Scaffold(body: SafeArea(child: child)),
    );

CommunityView _feed(CommunityPost post, {bool isAdmin = false}) =>
    CommunityView(
      posts: [post],
      loading: false,
      failed: false,
      loadingMore: false,
      hasMore: false,
      isAdmin: isAdmin,
      blocksAvailable: true,
      ownName: 'يوسف',
      ownPhotoUrl: '',
      ownFrameId: '',
      now: DateTime.now(),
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
  group('classroom role parsing fails closed', () {
    test('unknown roles read as student, never privileged', () {
      for (final role in ['admin', 'teacher', 'super', 'owner', '', null]) {
        final summary = _summary(role, allowMessages: false);
        expect(summary.myRole, 'student', reason: '$role');
        expect(summary.isCreator, isFalse, reason: '$role');
        expect(summary.isCoModerator, isFalse, reason: '$role');
        expect(summary.roleLabel, 'طالب', reason: '$role');
        // With student messages closed, an unknown role cannot send.
        expect(summary.canSendMessages, isFalse, reason: '$role');
      }
    });

    test('real privileged roles survive casing and spaces', () {
      expect(_summary(' Creator ').isCreator, isTrue);
      expect(_summary('CO-MODERATOR').isCoModerator, isTrue);
      expect(
        _summary('co-moderator', allowMessages: false).canSendMessages,
        isTrue,
      );
      expect(_summary('creator', allowMessages: false).canSendMessages, isTrue);
    });

    test('member rows normalize the same way', () {
      final member = ClassroomMember.fromMap({
        'student_id': 's1',
        'student_name': 'طالب',
        'role': 'admin',
      });
      expect(member.role, 'student');
      expect(member.roleLabel, 'طالب');
    });
  });

  group('community owner window expires in the UI model', () {
    final until = DateTime(2027, 1, 2, 6, 0);

    test('owner loses edit/delete after canEditUntil', () {
      final post = _post(canEditUntil: until);
      final before = until.subtract(const Duration(seconds: 1));
      final after = until.add(const Duration(seconds: 1));
      expect(post.canEditAt(before, isAdmin: false), isTrue);
      expect(post.canDeleteAt(before, isAdmin: false), isTrue);
      expect(post.canEditAt(after, isAdmin: false), isFalse);
      expect(post.canDeleteAt(after, isAdmin: false), isFalse);
    });

    test('admin is exempt from the owner window', () {
      final post = _post(mine: false, canEditUntil: until);
      final after = until.add(const Duration(days: 1));
      expect(post.canEditAt(after, isAdmin: true), isTrue);
      expect(post.canDeleteAt(after, isAdmin: true), isTrue);
    });

    test('no server permission stays closed inside any window', () {
      final post = _post(canEdit: false, canEditUntil: until);
      expect(
        post.canEditAt(until.subtract(const Duration(minutes: 1)),
            isAdmin: true),
        isFalse,
      );
    });
  });

  group('report/block availability fails closed', () {
    test('missing blocks_available hides the doors', () {
      expect(CommunityFeedPage.fromPayload(const {}).blocksAvailable, isFalse);
      expect(DmThreadsResult.fromPayload(const {}).blocksAvailable, isFalse);
      expect(
        CommunityFeedPage.fromPayload(const {'blocks_available': true})
            .blocksAvailable,
        isTrue,
      );
    });
  });

  group('community post actions honour expiry', () {
    testWidgets('expired owner post offers no edit/delete', (tester) async {
      tester.view.physicalSize = const Size(780, 1688);
      tester.view.devicePixelRatio = 2;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final post = _post(
        canEditUntil: DateTime.now().subtract(const Duration(minutes: 1)),
      );
      await tester.pumpWidget(_app(_feed(post)));
      await tester.pumpAndSettle();
      await tester.tap(find.byIcon(Icons.more_horiz_rounded));
      await tester.pumpAndSettle();
      expect(find.text('تعديل المنشور'), findsNothing);
      expect(find.text('حذف المنشور'), findsNothing);
    });

    testWidgets('admin still moderates an old post', (tester) async {
      tester.view.physicalSize = const Size(780, 1688);
      tester.view.devicePixelRatio = 2;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final post = _post(
        mine: false,
        canEditUntil: DateTime.now().subtract(const Duration(days: 1)),
      );
      await tester.pumpWidget(_app(_feed(post, isAdmin: true)));
      await tester.pumpAndSettle();
      await tester.tap(find.byIcon(Icons.more_horiz_rounded));
      await tester.pumpAndSettle();
      expect(find.text('تعديل المنشور'), findsOneWidget);
      expect(find.text('حذف المنشور'), findsOneWidget);
    });
  });
}
