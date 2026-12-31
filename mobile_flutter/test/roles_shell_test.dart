// Roles rotation: the admin destination is guarded at the shell for
// every door, a cold-start admin link waits for the role answer instead
// of being refused as a member's, and a demotion discovered on a later
// profile read evicts the kept-alive admin page.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quizspace_mobile/data/quizspace_repository.dart';
import 'package:quizspace_mobile/design/qs_tokens.dart';
import 'package:quizspace_mobile/design/theme_pref.dart';
import 'package:quizspace_mobile/models/admin_models.dart';
import 'package:quizspace_mobile/models/profile_models.dart';
import 'package:quizspace_mobile/models/reward_models.dart';
import 'package:quizspace_mobile/screens/admin_overview_screen.dart';
import 'package:quizspace_mobile/screens/native_app_shell.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Stub extends QuizSpaceRepository {
  _Stub({required this.admin})
      : super(
            supabaseUrl: 'https://offline.invalid', supabaseAnonKey: 'offline');

  bool admin;

  @override
  Future<ProfileModel> loadOwnProfile() async => ProfileModel(
        id: 'me',
        name: 'عضو',
        customId: 'member',
        bio: '',
        location: '',
        photoUrl: '',
        isPremium: false,
        isFounder: false,
        isAdmin: admin,
        xp: 0,
        createdQuizzes: const [],
        completions: const [],
      );

  @override
  Future<RewardBalance> loadRewardBalance() async =>
      const RewardBalance(stars: 0, coins: 0);

  @override
  Future<int> loadUnreadNotificationCount() async => 0;

  @override
  Future<int> loadDmUnreadCount() async => 0;

  @override
  Future<AdminOverview> loadAdminOverview() async =>
      const AdminOverview(users: 1, quizzes: 2, completions: 3);

  @override
  Future<AdminQueueCounts> loadAdminQueues() async => const AdminQueueCounts();

  @override
  Future<List<Map<String, dynamic>>> loadAdminQuizKeyProblems(
          {int limit = 50}) async =>
      const [];
}

Widget _app(_Stub stub) => ThemeScope(
      notifier: ThemePref.memory(),
      child: MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: QsTheme.light(),
        home: Directionality(
          textDirection: TextDirection.rtl,
          child: NativeAppShell(repository: stub, initialTab: 'admin'),
        ),
      ),
    );

Future<void> _pump(WidgetTester tester, _Stub stub) async {
  tester.view.physicalSize = const Size(780, 1688);
  tester.view.devicePixelRatio = 2;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(_app(stub));
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 900));
  await tester.pump(const Duration(milliseconds: 400));
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  testWidgets('member asking for admin lands elsewhere with the honest '
      'notice, never on the admin page', (tester) async {
    await _pump(tester, _Stub(admin: false));
    expect(find.byType(AdminOverviewScreen), findsNothing);
    expect(find.text('القسم ده للإدارة بس.'), findsOneWidget);
  });

  testWidgets('admin asking for admin on a cold start is admitted once '
      'the role read lands', (tester) async {
    await _pump(tester, _Stub(admin: true));
    expect(find.byType(AdminOverviewScreen), findsOneWidget);
  });

  testWidgets('demotion discovered on resume evicts the admin page',
      (tester) async {
    final stub = _Stub(admin: true);
    await _pump(tester, stub);
    expect(find.byType(AdminOverviewScreen), findsOneWidget);

    stub.admin = false;
    tester.binding
        .handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 900));
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.byType(AdminOverviewScreen), findsNothing);
  });
}
