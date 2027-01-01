// Roles rotation, second pass: pushed admin routes close on demotion
// and account switch, a failed queue refresh locks stale rows instead
// of silently keeping them actionable, cached profile role opens no
// admin door, kept-alive pages follow a confirmed role change, the
// broadcast form locks after admin_required, receipt images are
// https-only, and the platform gate fails closed when bootstrap fails
// for a reason other than losing the connection.
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quizspace_mobile/data/quizspace_repository.dart';
import 'package:quizspace_mobile/design/qs_tokens.dart';
import 'package:quizspace_mobile/design/qs_widgets.dart';
import 'package:quizspace_mobile/design/theme_pref.dart';
import 'package:quizspace_mobile/models/admin_models.dart';
import 'package:quizspace_mobile/models/profile_models.dart';
import 'package:quizspace_mobile/models/reward_models.dart';
import 'package:quizspace_mobile/screens/admin_broadcast_screen.dart';
import 'package:quizspace_mobile/screens/admin_payments_screen.dart';
import 'package:quizspace_mobile/screens/admin_widgets.dart';
import 'package:quizspace_mobile/screens/discover_screen.dart';
import 'package:quizspace_mobile/screens/native_app_shell.dart';
import 'package:quizspace_mobile/screens/profile_screen.dart';
import 'package:shared_preferences/shared_preferences.dart';

ProfileModel _profile({required bool admin, String id = 'me'}) => ProfileModel(
      id: id,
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

class _Stub extends QuizSpaceRepository {
  _Stub()
      : super(
            supabaseUrl: 'https://offline.invalid', supabaseAnonKey: 'offline');

  ProfileModel? cached;
  ProfileModel fresh = _profile(admin: false);
  Object? profileError;
  bool paymentsFail = false;
  bool broadcastRefused = false;

  @override
  Future<ProfileModel?> cachedOwnProfile() async => cached;

  @override
  Future<ProfileModel> loadOwnProfile() async {
    final error = profileError;
    if (error != null) throw error;
    return fresh;
  }

  @override
  Future<List<AdminPaymentRequest>> loadAdminPaymentsQueue({
    int limit = 30,
  }) async {
    if (paymentsFail) {
      throw const MobileSessionException('تعذر تحميل طلبات الدفع.');
    }
    return const [
      AdminPaymentRequest(
        id: 'pay-1',
        userId: 'user-1',
        name: 'محمود علي',
        email: 'mahmoud@example.com',
        planName: 'الباقة الذهبية',
        amount: 199,
        paymentMethod: 'vodafone_cash',
        durationMonths: 1,
        receiptKind: 'image',
        hasReceipt: true,
      ),
    ];
  }

  @override
  Future<List<AdminStoreOrder>> loadAdminStoreOrdersQueue({
    int limit = 30,
  }) async =>
      const [];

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
    if (broadcastRefused) {
      // The translated sentence the repository hands screens after an
      // admin_required answer.
      throw const MobileSessionException(
        'الصلاحية الإدارية مطلوبة. الحساب ده مش مشرف على المنصة.',
      );
    }
    return 1;
  }

  @override
  Future<List<QuizModel>> loadPublicQuizzes({
    String search = '',
    String category = '',
    String tag = '',
    int limit = 20,
    int offset = 0,
  }) async =>
      [
        QuizModel.fromMap({
          'id': 'other',
          'title': 'اختبار حد تاني',
          'creator_id': 'uid-someone',
          'category': 'علوم',
          'created_at': '2026-12-01T10:00:00Z',
          'questions_count': 5,
        }),
      ];

  @override
  Future<RewardBalance> loadRewardBalance() async =>
      const RewardBalance(stars: 0, coins: 0);

  @override
  Future<int> loadUnreadNotificationCount() async => 0;

  @override
  Future<int> loadDmUnreadCount() async => 0;
}

Future<void> _pump(
  WidgetTester tester,
  Widget home, {
  bool settle = true,
}) async {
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
  if (settle) {
    await tester.pumpAndSettle();
  } else {
    // Profile/discover/shell carry repeating ornaments; timed pumps
    // like the roles shell test, not settle.
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 900));
    await tester.pump(const Duration(milliseconds: 400));
  }
}

Future<void> _loadFonts() async {
  Future<void> load(String family, List<String> files) async {
    final loader = FontLoader(family);
    for (final file in files) {
      loader.addFont(rootBundle.load(file));
    }
    await loader.load();
  }

  await load('QsGameBody', [
    'assets/fonts/IBMPlexSansArabic-Regular.ttf',
    'assets/fonts/IBMPlexSansArabic-Medium.ttf',
    'assets/fonts/IBMPlexSansArabic-SemiBold.ttf',
    'assets/fonts/IBMPlexSansArabic-Bold.ttf',
  ]);
  await load('QsGameDisplay', ['assets/fonts/BalooBhaijaan2.ttf']);
  await load('QsAppFont', [
    'assets/fonts/QsApp-SemiBold.ttf',
    'assets/fonts/QsApp-Heavy.ttf',
  ]);
}

void main() {
  setUpAll(_loadFonts);
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('receipt image URLs are https-only', () {
    expect(isAdminReceiptUrl('https://cdn.example.com/r.png'), isTrue);
    expect(isAdminReceiptUrl('http://cdn.example.com/r.png'), isFalse);
    expect(isAdminReceiptUrl('https://user@cdn.example.com/r.png'), isFalse);
    expect(isAdminReceiptUrl('//cdn.example.com/r.png'), isFalse);
    expect(isAdminReceiptUrl('data:image/png;base64,AAAA'), isFalse);
    expect(isAdminReceiptUrl(''), isFalse);
  });

  testWidgets('pushed admin route pops with its rows on demotion', (
    tester,
  ) async {
    final stub = _Stub()..fresh = _profile(admin: true);
    stub.noteAdminAccess('', true);
    await _pump(
      tester,
      Builder(
        builder: (context) => Scaffold(
          body: Center(
            child: TextButton(
              onPressed: () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => AdminPaymentsScreen(repository: stub),
                ),
              ),
              child: const Text('افتح المدفوعات'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('افتح المدفوعات'));
    await tester.pumpAndSettle();
    expect(find.text('محمود علي'), findsOneWidget);

    // Demotion confirmed elsewhere (shell profile read / admin_required).
    stub.noteAdminAccess('', false);
    await tester.pumpAndSettle();
    expect(find.byType(AdminPaymentsScreen), findsNothing);
    expect(find.text('محمود علي'), findsNothing);
    expect(find.text('افتح المدفوعات'), findsOneWidget);
  });

  testWidgets('admin screen opened after revocation never renders rows', (
    tester,
  ) async {
    final stub = _Stub();
    stub.revokeAdminAccess('someone-else');
    await _pump(tester, AdminPaymentsScreen(repository: stub));
    expect(find.text('محمود علي'), findsNothing);
    expect(find.text('القسم ده للإدارة بس'), findsOneWidget);
  });

  testWidgets('failed payments refresh locks stale rows behind a banner', (
    tester,
  ) async {
    final stub = _Stub();
    stub.noteAdminAccess('', true);
    await _pump(tester, AdminPaymentsScreen(repository: stub));
    expect(find.text('محمود علي'), findsOneWidget);
    expect(find.byType(AdminStaleBanner), findsNothing);

    stub.paymentsFail = true;
    await tester.tap(find.byIcon(Icons.refresh_rounded));
    await tester.pumpAndSettle();

    expect(find.byType(AdminStaleBanner), findsOneWidget);
    expect(find.text('محمود علي'), findsOneWidget);
    final approveButtons = tester.widgetList<QsPrimaryButton>(
      find.byType(QsPrimaryButton),
    );
    expect(approveButtons, isNotEmpty);
    expect(approveButtons.every((button) => button.onPressed == null), isTrue);
  });

  testWidgets('broadcast form locks after admin_required', (tester) async {
    final stub = _Stub()..broadcastRefused = true;
    stub.noteAdminAccess('', true);
    await _pump(tester, AdminBroadcastScreen(repository: stub));
    await tester.enterText(find.byType(TextField).first, 'عنوان');
    await tester.enterText(find.byType(TextField).last, 'نص الإشعار');
    await tester.pumpAndSettle();
    await tester.tap(find.text('راجع وابعت للكل'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('ابعت للكل'));
    await tester.pumpAndSettle();

    expect(find.textContaining('مش مشرف'), findsWidgets);
    final fields = tester.widgetList<TextField>(find.byType(TextField));
    expect(fields.every((field) => field.enabled == false), isTrue);
  });

  testWidgets('cached admin profile opens no door for a demoted account', (
    tester,
  ) async {
    final stub = _Stub()
      ..cached = _profile(admin: true)
      ..fresh = _profile(admin: false);
    await _pump(
      tester,
      Scaffold(body: ProfileScreen(repository: stub)),
      settle: false,
    );
    await tester.scrollUntilVisible(
      find.text('تسجيل الخروج'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('لوحة الإدارة'), findsNothing);
    expect(find.text('لوحة السوبر أدمن'), findsNothing);
  });

  testWidgets('kept-alive profile follows a confirmed promotion', (
    tester,
  ) async {
    final stub = _Stub()
      ..cached = _profile(admin: false)
      ..fresh = _profile(admin: false);
    await _pump(
      tester,
      Scaffold(body: ProfileScreen(repository: stub)),
      settle: false,
    );
    stub.noteAdminAccess('', true);
    await tester.pump(const Duration(milliseconds: 400));
    await tester.scrollUntilVisible(
      find.text('لوحة الإدارة'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('لوحة الإدارة'), findsOneWidget);
  });

  testWidgets('discover moderation ignores a cached admin flag', (
    tester,
  ) async {
    final stub = _Stub()
      ..cached = _profile(admin: true, id: 'uid-admin')
      ..fresh = _profile(admin: false, id: 'uid-admin');
    await _pump(
      tester,
      Scaffold(body: DiscoverScreen(repository: stub)),
      settle: false,
    );
    expect(find.byIcon(Icons.edit_outlined), findsNothing);
    expect(find.byIcon(Icons.delete_outline_rounded), findsNothing);
  });

  testWidgets('gate fails closed when bootstrap fails server-side', (
    tester,
  ) async {
    final stub = _Stub()
      ..profileError = const MobileSessionException('تعذر تحميل حسابك الآن.');
    await _pump(
      tester,
      ThemeScope(
        notifier: ThemePref.memory(),
        child: NativeAppShell(repository: stub),
      ),
      settle: false,
    );
    expect(find.text('مش قادرين نتأكد من حالة المنصة'), findsOneWidget);
  });

  testWidgets('gate stays open offline so offline mode keeps working', (
    tester,
  ) async {
    final stub = _Stub()
      ..profileError = const OfflineNetworkException('تعذر الاتصال بالخادم.');
    await _pump(
      tester,
      ThemeScope(
        notifier: ThemePref.memory(),
        child: NativeAppShell(repository: stub),
      ),
      settle: false,
    );
    expect(find.text('مش قادرين نتأكد من حالة المنصة'), findsNothing);
  });
}
