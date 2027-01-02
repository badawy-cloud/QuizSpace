// Account-rotation races (02:25 audit, account-adjacent batch):
// resend-verification busy guard, profile load uid/generation guard
// and admin door, settings draft refusing to write one account's
// preferences onto the next when the re-read fails, profile sign-out
// double-fire, onboarding stale pending name, expedited background
// sync surviving a refused periodic registration, and profile-cache
// writes serialising against sign-out's clear.
import 'dart:async';

import 'package:firebase_auth/firebase_auth.dart' as firebase;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:quizspace_mobile/data/quizspace_repository.dart';
import 'package:quizspace_mobile/design/qs_tokens.dart';
import 'package:quizspace_mobile/design/theme_pref.dart';
import 'package:quizspace_mobile/models/profile_models.dart';
import 'package:quizspace_mobile/screens/auth_screen.dart';
import 'package:quizspace_mobile/screens/profile_screen.dart';
import 'package:quizspace_mobile/screens/settings_screen.dart';
import 'package:quizspace_mobile/services/account_security_service.dart';
import 'package:quizspace_mobile/services/background_sync_scheduler.dart';
import 'package:quizspace_mobile/services/onboarding_store.dart';
import 'package:quizspace_mobile/services/profile_store.dart';
import 'package:quizspace_mobile/widgets/account_widgets.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:workmanager/workmanager.dart';

class _FakeUser implements firebase.User {
  _FakeUser(this.uid, this.email);

  @override
  final String uid;

  @override
  final String? email;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _StubRepo extends QuizSpaceRepository {
  _StubRepo()
      : super(
            supabaseUrl: 'https://offline.invalid', supabaseAnonKey: 'offline');

  _FakeUser? user;
  int signIns = 0;
  int signOutCalls = 0;
  Completer<void>? signOutGate;

  final List<Future<ProfileModel> Function()> profileReads = [];
  int profileReadCalls = 0;

  int notifLoadCalls = 0;
  int notifSaveCalls = 0;

  /// Runs inside the settings draft's re-read, before it fails.
  void Function()? onNotifReRead;

  @override
  firebase.User? get currentUser => user;

  @override
  Future<void> signIn({required String email, required String password}) async {
    signIns++;
    throw firebase.FirebaseAuthException(code: 'email-not-verified');
  }

  @override
  Future<void> signOut() async {
    signOutCalls++;
    await signOutGate?.future;
  }

  @override
  Future<ProfileModel?> cachedOwnProfile() async => null;

  @override
  Future<ProfileModel> loadOwnProfile() {
    profileReadCalls++;
    return profileReads.removeAt(0)();
  }

  @override
  Future<NotificationPreferences> loadNotificationPreferences() async {
    notifLoadCalls++;
    if (notifLoadCalls == 1) return const NotificationPreferences();
    // The draft save's re-read: the account switches under it and the
    // read itself fails — the exact window that used to write the
    // first account's draft onto the second.
    onNotifReRead?.call();
    throw Exception('re-read refused');
  }

  @override
  Future<NotificationPreferences> saveNotificationPreferences(
      NotificationPreferences preferences) async {
    notifSaveCalls++;
    return preferences;
  }
}

class _GatedSecurity implements AccountSecurityService {
  int credentialResends = 0;
  final Completer<void> gate = Completer<void>();

  @override
  Future<void> resendVerificationForCredentials({
    required String email,
    required String password,
  }) async {
    credentialResends++;
    await gate.future;
  }

  @override
  Future<AccountSecurityInfo?> snapshot() async => null;

  @override
  Future<void> changePassword({
    required String currentPassword,
    required String newPassword,
  }) async {}

  @override
  Future<void> resendVerification() async {}

  @override
  Future<bool> refreshEmailVerified() async => false;

  @override
  Future<void> changeEmail({
    required String newEmail,
    String? currentPassword,
  }) async {}

  @override
  Future<void> addPassword({required String newPassword}) async {}

  @override
  Future<void> linkGoogle() async {}
}

class _FakeWorkmanager extends WorkmanagerPlatform {
  int initializeCalls = 0;
  int periodicCalls = 0;
  int oneOffCalls = 0;

  @override
  Future<void> initialize(Function callbackDispatcher,
      {@Deprecated(
          'Use WorkmanagerDebug handlers instead. This parameter has no effect.')
      bool isInDebugMode = false}) async {
    initializeCalls++;
  }

  @override
  Future<void> registerPeriodicTask(
    String uniqueName,
    String taskName, {
    Duration? frequency,
    Duration? flexInterval,
    Map<String, dynamic>? inputData,
    Duration? initialDelay,
    Constraints? constraints,
    ExistingPeriodicWorkPolicy? existingWorkPolicy,
    BackoffPolicy? backoffPolicy,
    Duration? backoffPolicyDelay,
    String? tag,
  }) async {
    periodicCalls++;
    throw Exception('periodic registration refused');
  }

  @override
  Future<void> registerOneOffTask(
    String uniqueName,
    String taskName, {
    Map<String, dynamic>? inputData,
    Duration? initialDelay,
    Constraints? constraints,
    ExistingWorkPolicy? existingWorkPolicy,
    BackoffPolicy? backoffPolicy,
    Duration? backoffPolicyDelay,
    String? tag,
    OutOfQuotaPolicy? outOfQuotaPolicy,
  }) async {
    oneOffCalls++;
  }
}

ProfileModel _profile(String name, {bool admin = false}) => ProfileModel(
      id: 'app-$name',
      name: name,
      customId: name,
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

void _phoneSize(WidgetTester tester) {
  tester.view.physicalSize = const Size(780, 1688);
  tester.view.devicePixelRatio = 2;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
}

Widget _host(Widget child) => MaterialApp(
      theme: QsTheme.light(),
      home: Directionality(
        textDirection: TextDirection.rtl,
        child: Scaffold(body: child),
      ),
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    PackageInfo.setMockInitialValues(
      appName: 'Quiz Space',
      packageName: 'live.quizspace.app',
      version: '3.4.12',
      buildNumber: '1',
      buildSignature: '',
    );
  });

  test('onboarding save with no name drops the stale pending name', () async {
    const store = OnboardingStore();
    await store.save(const OnboardingAnswers(
      name: 'الاسم القديم',
      email: 'first@example.com',
    ));
    expect(await store.pendingName(email: 'first@example.com'), 'الاسم القديم');

    // A later capture with no name re-stamps the email; the old pending
    // name must not ride along onto this account.
    await store.save(const OnboardingAnswers(email: 'second@example.com'));
    expect(await store.pendingName(email: 'second@example.com'), isNull);
    expect((await store.answers()).name, isEmpty);
  });

  test('profile cache save serialises against sign-out clear', () async {
    const store = ProfileStore();
    final envelope = <String, dynamic>{
      'app_user_uid': 'app-a',
      'owner_uid': 'uid-a',
      'profile': {
        'user': {'name': 'A'},
        'quizzes': <dynamic>[],
        'completions': <dynamic>[],
      },
    };
    // Asked in this order, they must land in this order: the clear
    // wins, and nothing resurrects behind it.
    final saving = store.save(envelope);
    final clearing = store.clearAll();
    await Future.wait([saving, clearing]);
    expect(await store.load(ownerUid: 'uid-a'), isNull);
    expect(await store.load(), isNull);

    // A merge queued after the clear finds no envelope to fold into.
    await store.mergeUser({'name': 'B'}, ownerUid: 'uid-a');
    expect(await store.load(ownerUid: 'uid-a'), isNull);
  });

  test('expedited sync runs even when periodic registration is refused',
      () async {
    final fake = _FakeWorkmanager();
    WorkmanagerPlatform.instance = fake;
    await BackgroundSyncScheduler.initialize(() {});
    expect(fake.initializeCalls, 1);
    expect(fake.periodicCalls, 1);

    BackgroundSyncScheduler.scheduleExpedited();
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(fake.oneOffCalls, 1,
        reason: 'the refused periodic pass must not block expedited work');
    expect(fake.initializeCalls, 1, reason: 'WorkManager itself is already up');
  });

  testWidgets(
      'resend verification is busy-guarded against itself and '
      'the verified check', (tester) async {
    _phoneSize(tester);
    final repo = _StubRepo();
    final security = _GatedSecurity();
    // The card's AnimatedSize throws a framework assertion on this
    // Flutter when its child changes size (pre-existing at HEAD —
    // parity_auth_settings_test hits it too). Drain exactly that
    // known assertion; anything else still fails this test, which is
    // about the busy guard, not the size travel.
    void drainAnimatedSize() {
      var error = tester.takeException();
      while (error != null) {
        expect(
            error.toString(),
            anyOf(contains('RenderAnimatedSize'),
                contains('Multiple exceptions')));
        error = tester.takeException();
      }
    }

    await tester.pumpWidget(MaterialApp(
      theme: QsTheme.light(),
      home: Builder(
        builder: (context) => MediaQuery(
          data: MediaQuery.of(context).copyWith(disableAnimations: true),
          child: Directionality(
            textDirection: TextDirection.rtl,
            child: Scaffold(
                body: AuthScreen(
              repository: repo,
              securityService: security,
              resendCooldown: Duration.zero,
            )),
          ),
        ),
      ),
    ));
    await tester.pump(const Duration(milliseconds: 600));

    final fields = find.byType(TextFormField);
    await tester.enterText(fields.at(0), 'old@example.com');
    drainAnimatedSize();
    await tester.enterText(fields.at(1), 'Whatever1');
    drainAnimatedSize();
    await tester.tap(find.text('تسجيل الدخول').last);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.text('أكّد بريدك الإلكتروني'), findsOneWidget);
    expect(repo.signIns, 1);

    await tester.tap(find.text('إعادة إرسال رسالة التأكيد'));
    await tester.pump();
    expect(security.credentialResends, 1);

    // While the transient sign-in/out is in flight, neither a second
    // resend nor the verified check may start.
    await tester.tap(find.byType(QsResendButton), warnIfMissed: false);
    await tester.tap(find.text('أكّدت بريدي، سجّل دخولي'), warnIfMissed: false);
    await tester.pump();
    expect(security.credentialResends, 1);
    expect(repo.signIns, 1);

    security.gate.complete();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.textContaining('اتبعتت رسالة تأكيد جديدة'), findsOneWidget);
    drainAnimatedSize();
    await tester.pump(const Duration(seconds: 2));
    drainAnimatedSize();
  });

  testWidgets(
      'profile read landing after an account switch is dropped '
      'and re-read for the new account', (tester) async {
    _phoneSize(tester);
    final repo = _StubRepo()..user = _FakeUser('uid-a', 'a@example.com');
    final firstRead = Completer<ProfileModel>();
    repo.profileReads.addAll([
      () => firstRead.future,
      () async => _profile('حساب ب'),
    ]);
    await tester.pumpWidget(_host(ProfileScreen(repository: repo)));
    await tester.pump();
    expect(repo.profileReadCalls, 1);

    // Account B signs in while A's read is still in flight; A's answer
    // (an admin) must never draw on B's page.
    repo.user = _FakeUser('uid-b', 'b@example.com');
    firstRead.complete(_profile('حساب أ', admin: true));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));

    expect(repo.profileReadCalls, 2, reason: 're-read for the new account');
    expect(find.text('حساب ب'), findsOneWidget);
    expect(find.text('حساب أ'), findsNothing);
    expect(find.text('لوحة الإدارة'), findsNothing);
  });

  testWidgets('profile sign-out cannot double-fire', (tester) async {
    _phoneSize(tester);
    final repo = _StubRepo()
      ..user = _FakeUser('uid-a', 'a@example.com')
      ..signOutGate = Completer<void>();
    repo.profileReads.add(() async => _profile('حساب أ'));
    await tester.pumpWidget(_host(ProfileScreen(repository: repo)));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));

    await tester.scrollUntilVisible(find.text('تسجيل الخروج'), 240,
        scrollable: find.byType(Scrollable).first);
    await tester.pump(const Duration(milliseconds: 400));
    await tester.tap(find.text('تسجيل الخروج'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.text('تسجيل الخروج؟'), findsOneWidget);

    await tester.tap(find.text('اخرج من الحساب'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(repo.signOutCalls, 1);

    // The first sign-out is still settling: tapping the row again must
    // not stack a second confirmation over it.
    await tester.tap(find.text('تسجيل الخروج'), warnIfMissed: false);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.text('تسجيل الخروج؟'), findsNothing);
    expect(repo.signOutCalls, 1);

    repo.signOutGate!.complete();
    await tester.pump();
  });

  testWidgets(
      'settings draft refuses to save onto the next account when '
      'the re-read fails', (tester) async {
    _phoneSize(tester);
    final repo = _StubRepo()..user = _FakeUser('uid-a', 'a@example.com');
    repo.onNotifReRead = () => repo.user = _FakeUser('uid-b', 'b@example.com');
    final pref = ThemePref.memory(ThemeMode.light);
    await tester.pumpWidget(ThemeScope(
      notifier: pref,
      child: ListenableBuilder(
        listenable: pref,
        builder: (context, _) => _host(SettingsScreen(repository: repo)),
      ),
    ));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));
    expect(repo.notifLoadCalls, 1);

    await tester.scrollUntilVisible(find.text('تنبيهات البريد'), 240,
        scrollable: find.byType(Scrollable).first);
    await tester.pump(const Duration(milliseconds: 400));
    await tester.drag(find.byType(Scrollable).first, const Offset(0, 340));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.tap(find.text('تنبيهات البريد'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    await tester.tap(find.text('مراجعة'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    await tester.tap(find.text('حفظ التعديلات'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));

    expect(repo.notifLoadCalls, 2, reason: 'the save re-read ran');
    expect(repo.notifSaveCalls, 0,
        reason: "account A's draft must not be written onto account B");
    expect(find.textContaining('الحساب اتغيّر أثناء الحفظ'), findsOneWidget);
    await tester.pump(const Duration(seconds: 5));
  });
}
