// Roles rotation 05:55, agent A: admin UI gating. The guard fails
// closed while the role is unknown, a screen opened by one account
// does not become usable by the next, and the broadcast send is
// claimed before its confirm sheet so a double tap cannot stack two
// sheets and broadcast twice.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quizspace_mobile/data/quizspace_repository.dart';
import 'package:quizspace_mobile/design/qs_tokens.dart';
import 'package:quizspace_mobile/design/qs_widgets.dart';
import 'package:quizspace_mobile/models/admin_models.dart';
import 'package:quizspace_mobile/models/profile_models.dart';
import 'package:quizspace_mobile/screens/admin_broadcast_screen.dart';
import 'package:quizspace_mobile/screens/admin_widgets.dart';

class _Stub extends QuizSpaceRepository {
  _Stub()
      : super(
            supabaseUrl: 'https://offline.invalid', supabaseAnonKey: 'offline');

  int broadcasts = 0;

  @override
  Future<ProfileModel> loadOwnProfile() async => const ProfileModel(
        id: 'me',
        name: 'مشرف',
        customId: 'admin',
        bio: '',
        location: '',
        photoUrl: '',
        isPremium: false,
        isFounder: false,
        isAdmin: true,
        xp: 0,
        createdQuizzes: [],
        completions: [],
      );

  @override
  Future<AdminPlatformSettings> loadAdminPlatformSettings() async =>
      const AdminPlatformSettings(
        maintenanceMode: false,
        allowRegistrations: true,
      );

  @override
  Future<int> broadcastAdminNotification({
    required String title,
    required String body,
  }) async {
    broadcasts++;
    return 3;
  }
}

Future<void> _pump(WidgetTester tester, Widget home) async {
  tester.view.physicalSize = const Size(780, 1688);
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
  group('adminAccessRevokedFor', () {
    test('unknown role is not permission', () {
      expect(adminAccessRevokedFor(ownerUid: 'a', state: null), isTrue);
      expect(adminAccessRevokedFor(ownerUid: '', state: null), isTrue);
    });

    test('confirmed admin for the opening account may render', () {
      expect(
        adminAccessRevokedFor(
          ownerUid: 'a',
          state: (uid: 'a', isAdmin: true, confirmed: true),
        ),
        isFalse,
      );
    });

    test('non-admin and unconfirmed revocation stay closed', () {
      expect(
        adminAccessRevokedFor(
          ownerUid: 'a',
          state: (uid: 'a', isAdmin: false, confirmed: true),
        ),
        isTrue,
      );
      expect(
        adminAccessRevokedFor(
          ownerUid: 'a',
          state: (uid: 'b', isAdmin: false, confirmed: false),
        ),
        isTrue,
      );
    });

    test('another account\'s admin answer does not open this screen', () {
      expect(
        adminAccessRevokedFor(
          ownerUid: 'a',
          state: (uid: 'b', isAdmin: true, confirmed: true),
        ),
        isTrue,
      );
      // A screen that predates any signed-in account cannot prove it
      // belongs to the admin who signed in later.
      expect(
        adminAccessRevokedFor(
          ownerUid: '',
          state: (uid: 'b', isAdmin: true, confirmed: true),
        ),
        isTrue,
      );
    });

    test('empty-uid transient note does not revoke a named owner', () {
      expect(
        adminAccessRevokedFor(
          ownerUid: 'a',
          state: (uid: '', isAdmin: true, confirmed: true),
        ),
        isFalse,
      );
      expect(
        adminAccessRevokedFor(
          ownerUid: '',
          state: (uid: '', isAdmin: true, confirmed: true),
        ),
        isFalse,
      );
    });
  });

  testWidgets('guard renders closed door while role unknown, recheck opens',
      (tester) async {
    final stub = _Stub();
    await _pump(tester, AdminBroadcastScreen(repository: stub));
    // No server answer yet: the form must not render, let alone send.
    expect(find.text('القسم ده للإدارة بس'), findsOneWidget);
    expect(find.byType(TextField), findsNothing);

    await tester.tap(find.text('إعادة المحاولة'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));
    expect(find.byType(TextField), findsNWidgets(2));
  });

  testWidgets('double tap on broadcast opens one confirm, sends once',
      (tester) async {
    final stub = _Stub();
    stub.noteAdminAccess('', true);
    await _pump(tester, AdminBroadcastScreen(repository: stub));
    await tester.enterText(find.byType(TextField).first, 'عنوان');
    await tester.enterText(find.byType(TextField).last, 'نص الإشعار');
    await tester.pump();

    // Fire the button's callback twice back-to-back, the double-tap
    // race before the sheet covers the button.
    final sendButton = tester.widget<QsPrimaryButton>(
      find.widgetWithText(QsPrimaryButton, 'راجع وابعت للكل'),
    );
    sendButton.onPressed!();
    sendButton.onPressed!();
    await tester.pumpAndSettle();
    expect(find.text('ابعت للكل'), findsOneWidget);

    await tester.tap(find.text('ابعت للكل'));
    await tester.pumpAndSettle();
    expect(stub.broadcasts, 1);
  });
}
