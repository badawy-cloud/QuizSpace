// Parity auth/settings: password policy (the web's rules), settings
// security (verification status, providers, change password with
// re-authentication, honest web-only rows), the verify-email step,
// recovery-link states and the post-register onboarding sheet.
//
// Fakes drive everything — no Firebase, no network. Captures land in
// `$QS_SHOT_DIR` (default /tmp/qs_parity_auth), light + dark.
import 'dart:io';
import 'dart:ui' as ui;

import 'package:firebase_auth/firebase_auth.dart' as firebase;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:quizspace_mobile/data/quizspace_repository.dart';
import 'package:quizspace_mobile/design/qs_fonts.dart';
import 'package:quizspace_mobile/design/qs_tokens.dart';
import 'package:quizspace_mobile/design/theme_pref.dart';
import 'package:quizspace_mobile/screens/auth_screen.dart';
import 'package:quizspace_mobile/screens/settings_screen.dart';
import 'package:quizspace_mobile/services/account_security_service.dart';
import 'package:quizspace_mobile/widgets/security_section.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FakeSecurity implements AccountSecurityService {
  _FakeSecurity(this.info);

  AccountSecurityInfo? info;
  String? changedFrom;
  String? changedTo;
  Object? changeError;
  int resends = 0;
  int credentialResends = 0;
  bool verifiedAfterRefresh = true;

  @override
  Future<AccountSecurityInfo?> snapshot() async => info;

  @override
  Future<void> changePassword({
    required String currentPassword,
    required String newPassword,
  }) async {
    if (changeError != null) throw changeError!;
    changedFrom = currentPassword;
    changedTo = newPassword;
  }

  @override
  Future<void> resendVerification() async => resends++;

  @override
  Future<bool> refreshEmailVerified() async => verifiedAfterRefresh;

  @override
  Future<void> resendVerificationForCredentials({
    required String email,
    required String password,
  }) async =>
      credentialResends++;
}

class _StubRepo extends QuizSpaceRepository {
  _StubRepo()
      : super(
            supabaseUrl: 'https://offline.invalid', supabaseAnonKey: 'offline');

  bool signInVerified = true;
  int signIns = 0;
  int signUps = 0;
  int resets = 0;
  String? appliedName;

  @override
  Future<void> signUp(
          {required String email, required String password}) async =>
      signUps++;

  @override
  Future<void> signIn({required String email, required String password}) async {
    signIns++;
    if (!signInVerified) {
      throw firebase.FirebaseAuthException(code: 'email-not-verified');
    }
  }

  @override
  Future<void> sendPasswordReset({required String email}) async => resets++;

  @override
  Future<Map<String, dynamic>> updateOwnProfile({
    String? name,
    String? customId,
    String? bio,
    String? location,
    String? photoUrl,
    String? coverUrl,
    String? activeFrameId,
    String? gender,
    String? birthdate,
    bool? onboarded,
    bool? socialVisible,
  }) async {
    appliedName = name;
    return {'name': name};
  }

  @override
  Future<NotificationPreferences> loadNotificationPreferences() async =>
      const NotificationPreferences();

  @override
  Future<NotificationPreferences> saveNotificationPreferences(
          NotificationPreferences preferences) async =>
      preferences;

  @override
  Future<void> signOut() async {}
}

void main() {
  final outputDir =
      Directory(Platform.environment['QS_SHOT_DIR'] ?? '/tmp/qs_parity_auth');

  setUpAll(() async {
    final families = <String, List<String>>{
      QsFont.family: [QsFont.semiBoldAsset, QsFont.heavyAsset],
      QsFont.displayFamily: [QsFont.displayAsset],
      QsFont.bodyFamily: [
        'assets/fonts/IBMPlexSansArabic-Regular.ttf',
        'assets/fonts/IBMPlexSansArabic-Medium.ttf',
        'assets/fonts/IBMPlexSansArabic-SemiBold.ttf',
        'assets/fonts/IBMPlexSansArabic-Bold.ttf',
      ],
    };
    for (final entry in families.entries) {
      final loader = FontLoader(entry.key);
      for (final path in entry.value) {
        loader.addFont(rootBundle.load(path));
      }
      await loader.load();
    }
    final flutterRoot = Platform.environment['FLUTTER_ROOT'];
    if (flutterRoot != null) {
      final iconFile = File(
        '$flutterRoot/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf',
      );
      if (iconFile.existsSync()) {
        final bytes = iconFile.readAsBytesSync();
        final icons = FontLoader('MaterialIcons')
          ..addFont(
            Future.value(ByteData.view(Uint8List.fromList(bytes).buffer)),
          );
        await icons.load();
      }
    }
    if (!outputDir.existsSync()) outputDir.createSync(recursive: true);
  });

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    PackageInfo.setMockInitialValues(
      appName: 'Quiz Space',
      packageName: 'live.quizspace.app',
      version: '3.2.0',
      buildNumber: '3001234',
      buildSignature: '',
    );
  });

  Widget app({required Widget child, ThemeMode mode = ThemeMode.light}) {
    final pref = ThemePref.memory(mode);
    return ThemeScope(
      notifier: pref,
      child: MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: QsTheme.light(),
        darkTheme: QsTheme.dark(),
        themeMode: mode,
        home: Builder(
          builder: (context) => MediaQuery(
            data: MediaQuery.of(context).copyWith(
              padding: const EdgeInsets.only(top: 24, bottom: 24),
            ),
            child: Directionality(
              textDirection: TextDirection.rtl,
              child: child,
            ),
          ),
        ),
      ),
    );
  }

  Future<void> pumpScreen(WidgetTester tester, Widget child) async {
    tester.view.physicalSize = const Size(780, 1688);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(RepaintBoundary(child: child));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 900));
  }

  Future<void> capture(WidgetTester tester, String name) async {
    expect(tester.takeException(), isNull, reason: '$name layout');
    await tester.runAsync(() async {
      final boundary = tester.renderObject(find.byType(RepaintBoundary).first)
          as RenderRepaintBoundary;
      final image = await boundary.toImage(pixelRatio: 2);
      final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
      File('${outputDir.path}/$name.png')
          .writeAsBytesSync(bytes!.buffer.asUint8List());
      image.dispose();
    });
    // Dispose resend-cooldown timers before the test ends.
    await tester.pumpWidget(const SizedBox());
    await tester.pump();
  }

  group('password policy mirrors the web', () {
    test('rule failures in web order', () {
      expect(qsPasswordRuleFailures(''), QsPasswordRule.values);
      expect(qsPasswordRuleFailures('abcdefghij'),
          [QsPasswordRule.uppercase, QsPasswordRule.number]);
      expect(qsPasswordRuleFailures('Abcdefgh1'), [QsPasswordRule.length]);
      expect(qsIsStrongPassword('Abcdefgh12'), isTrue);
      expect(qsIsStrongPassword('abcdefgh12'), isFalse);
    });

    test('provider labels and error copy are Arabic', () {
      expect(qsProviderLabel('password'), 'البريد وكلمة المرور');
      expect(qsProviderLabel('google.com'), 'Google');
      expect(accountSecurityErrorMessage('wrong-password', fallback: 'x'),
          contains('الحالية غير صحيحة'));
      expect(accountSecurityErrorMessage('mystery', fallback: 'بديل'), 'بديل');
    });
  });

  group('settings security', () {
    Future<void> pumpSettings(
      WidgetTester tester,
      _FakeSecurity security, {
      ThemeMode mode = ThemeMode.light,
    }) async {
      await pumpScreen(
        tester,
        app(
          mode: mode,
          child: Scaffold(
            body: SettingsScreen(
              repository: _StubRepo(),
              securityService: security,
            ),
          ),
        ),
      );
      await tester.scrollUntilVisible(find.text('الأمان والحساب'), 300,
          scrollable: find.byType(Scrollable).first);
      await tester.pump(const Duration(milliseconds: 400));
    }

    Future<void> tapChangePassword(WidgetTester tester) async {
      FocusManager.instance.primaryFocus?.unfocus();
      await tester.ensureVisible(find.byKey(const Key('qs-change-password')));
      await tester.pump(const Duration(milliseconds: 300));
      // ensureVisible parks the button at the very top edge, where the
      // tap misses; nudge the sheet down so it sits in open space.
      await tester.drag(find.byType(Scrollable).first, const Offset(0, 140));
      await tester.pump(const Duration(milliseconds: 400));
      await tester.tap(find.byKey(const Key('qs-change-password')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
    }

    testWidgets('verified account: status, providers, web-only rows',
        (tester) async {
      final security = _FakeSecurity(const AccountSecurityInfo(
        email: 'member@example.com',
        emailVerified: true,
        providerIds: ['password', 'google.com'],
      ));
      await pumpSettings(tester, security);
      expect(find.textContaining('member@example.com'), findsOneWidget);
      expect(find.text('مؤكّد'), findsOneWidget);
      expect(find.text('البريد وكلمة المرور'), findsOneWidget);
      expect(find.text('Google'), findsOneWidget);
      expect(find.text('تغيير كلمة المرور'), findsWidgets);

      await tester.scrollUntilVisible(find.text('التحقق بخطوتين (TOTP)'), 300,
          scrollable: find.byType(Scrollable).first);
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.textContaining('مش بيغطي التطبيق'), findsOneWidget);
      await tester.scrollUntilVisible(find.text('حذف الحساب'), 300,
          scrollable: find.byType(Scrollable).first);
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.textContaining('مش متاح حاليًا لا في التطبيق ولا على الموقع'),
          findsOneWidget);
    });

    testWidgets('web-only rows open the web settings page', (tester) async {
      var webOpens = 0;
      await pumpScreen(
        tester,
        app(
          child: Scaffold(
            body: ListView(children: [
              QsSecuritySection(
                service: _FakeSecurity(const AccountSecurityInfo(
                  email: 'member@example.com',
                  emailVerified: true,
                  providerIds: ['password'],
                )),
                onOpenWebSettings: () async => webOpens++,
              ),
            ]),
          ),
        ),
      );
      await tester.scrollUntilVisible(
          find.text('افتح إعدادات الأمان على الموقع').first, 300,
          scrollable: find.byType(Scrollable).first);
      await tester.pump(const Duration(milliseconds: 400));
      await tester.tap(find.text('افتح إعدادات الأمان على الموقع').first);
      await tester.pump(const Duration(milliseconds: 300));
      expect(webOpens, 1);
      expect(qsWebSettingsUrl, contains('quiz-space.live'));
    });

    testWidgets('change password succeeds with re-authentication',
        (tester) async {
      final security = _FakeSecurity(const AccountSecurityInfo(
        email: 'member@example.com',
        emailVerified: true,
        providerIds: ['password'],
      ));
      await pumpSettings(tester, security);
      await tester.scrollUntilVisible(find.text('كلمة المرور الحالية'), 200,
          scrollable: find.byType(Scrollable).first);
      final fields = find.byType(TextFormField);
      await tester.enterText(fields.at(0), 'OldPass123');
      await tester.enterText(fields.at(1), 'NewPass456');
      await tester.pump();
      expect(find.text('10 أحرف على الأقل'), findsOneWidget);
      await tester.enterText(fields.at(2), 'NewPass456');
      await tapChangePassword(tester);
      expect(security.changedFrom, 'OldPass123');
      expect(security.changedTo, 'NewPass456');
      expect(find.textContaining('اتغيّرت كلمة المرور'), findsOneWidget);
    });

    testWidgets('wrong current password and weak new password are honest',
        (tester) async {
      final security = _FakeSecurity(const AccountSecurityInfo(
        email: 'member@example.com',
        emailVerified: true,
        providerIds: ['password'],
      ))
        ..changeError = const AccountSecurityException(
            'كلمة المرور الحالية غير صحيحة. راجعها وحاول مرة أخرى.');
      await pumpSettings(tester, security);
      await tester.scrollUntilVisible(find.text('كلمة المرور الحالية'), 200,
          scrollable: find.byType(Scrollable).first);
      final fields = find.byType(TextFormField);
      await tester.enterText(fields.at(0), 'WrongPass1');
      await tester.enterText(fields.at(1), 'weak');
      await tester.enterText(fields.at(2), 'weak');
      await tapChangePassword(tester);
      // Policy blocks before any service call.
      expect(find.text(qsPasswordRequirementMessage), findsWidgets);
      expect(security.changedTo, isNull);

      await tester.enterText(fields.at(1), 'NewPass456');
      await tester.enterText(fields.at(2), 'NewPass456');
      await tapChangePassword(tester);
      expect(find.textContaining('الحالية غير صحيحة'), findsOneWidget);
    });

    testWidgets('google-only account has no password form', (tester) async {
      final security = _FakeSecurity(const AccountSecurityInfo(
        email: 'member@gmail.com',
        emailVerified: true,
        providerIds: ['google.com'],
      ));
      await pumpSettings(tester, security);
      expect(find.text('مفيش كلمة مرور للحساب ده'), findsOneWidget);
      expect(find.textContaining('بيدخل بـ Google بس'), findsOneWidget);
      expect(find.byType(TextFormField), findsNothing);
    });

    testWidgets('unverified: resend, then refresh flips the status',
        (tester) async {
      final security = _FakeSecurity(const AccountSecurityInfo(
        email: 'member@example.com',
        emailVerified: false,
        providerIds: ['password'],
      ));
      await pumpSettings(tester, security);
      expect(find.text('غير مؤكّد'), findsOneWidget);
      await tester.ensureVisible(find.text('إرسال رسالة التأكيد'));
      await tester.tap(find.text('إرسال رسالة التأكيد'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(security.resends, 1);
      expect(find.textContaining('اتبعتت رسالة تأكيد جديدة'), findsOneWidget);
      // Cooldown is visible and blocks a second send.
      expect(find.textContaining('إعادة الإرسال بعد'), findsOneWidget);

      await tester.ensureVisible(find.text('تحقّق الآن'));
      await tester.tap(find.text('تحقّق الآن'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('مؤكّد'), findsOneWidget);
      expect(find.textContaining('بريدك بقى مؤكّد'), findsOneWidget);
      // Let the cooldown timer finish so the test can end.
      await tester.pump(const Duration(seconds: 61));
    });
  });

  group('auth flow', () {
    Future<void> pumpAuth(
      WidgetTester tester,
      _StubRepo repo,
      _FakeSecurity security, {
      ThemeMode mode = ThemeMode.light,
    }) =>
        pumpScreen(
          tester,
          app(
            mode: mode,
            child: AuthScreen(
              repository: repo,
              securityService: security,
              resendCooldown: const Duration(seconds: 3),
            ),
          ),
        );

    testWidgets(
        'sign-up: onboarding once, verify step, name applied on verified sign-in',
        (tester) async {
      final repo = _StubRepo()..signInVerified = false;
      final security = _FakeSecurity(null);
      await pumpAuth(tester, repo, security);

      await tester.tap(find.text('حساب جديد'));
      await tester.pump(const Duration(milliseconds: 400));
      // The web policy checklist is live while registering.
      expect(find.text('حرف كبير (A-Z)'), findsOneWidget);
      final fields = find.byType(TextFormField);
      await tester.enterText(fields.at(0), 'new@example.com');
      await tester.enterText(fields.at(1), 'weak');
      await tester.tap(find.text('إنشاء حساب'));
      await tester.pump(const Duration(milliseconds: 400));
      expect(repo.signUps, 0, reason: 'weak password never reaches sign-up');
      expect(find.text(qsPasswordRequirementMessage), findsWidgets);

      await tester.enterText(fields.at(1), 'StrongPass1');
      await tester.tap(find.text('إنشاء حساب'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 600));

      // Onboarding sheet over the verify step.
      expect(find.text('أهلاً بك في Quiz Space'), findsOneWidget);
      await tester.enterText(
          find.widgetWithText(TextField, 'اكتب اسمك اللي هيظهر للناس'),
          'طالب جديد');
      await tester.tap(find.text('ذكر'));
      await tester.pump(const Duration(milliseconds: 300));
      await tester.tap(find.text('حفظ والمتابعة'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 600));

      expect(find.text('أكّد بريدك الإلكتروني'), findsOneWidget);
      expect(find.textContaining('new@example.com'), findsOneWidget);
      // Resend starts cooling down: a mail was just sent.
      expect(find.textContaining('إعادة الإرسال بعد'), findsOneWidget);

      // Not verified yet: the check keeps the member on this step.
      await tester.tap(find.text('أكّدت بريدي، سجّل دخولي'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.textContaining('لسه البريد مش مؤكّد'), findsOneWidget);
      expect(repo.appliedName, isNull);

      // Verified now: sign-in succeeds and the onboarding name lands
      // on the account through the existing profile update.
      repo.signInVerified = true;
      await tester.tap(find.text('أكّدت بريدي، سجّل دخولي'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(repo.appliedName, 'طالب جديد');
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getBool('qs_onboarding_done'), isTrue);
      expect(prefs.getString('qs_onboarding_gender'), 'male');
      expect(prefs.getString('qs_onboarding_pending_name'), isNull);
      await tester.pump(const Duration(seconds: 4));
    });

    testWidgets('onboarding can be skipped and does not return',
        (tester) async {
      final repo = _StubRepo();
      await pumpAuth(tester, repo, _FakeSecurity(null));
      await tester.tap(find.text('حساب جديد'));
      await tester.pump(const Duration(milliseconds: 400));
      final fields = find.byType(TextFormField);
      await tester.enterText(fields.at(0), 'skip@example.com');
      await tester.enterText(fields.at(1), 'StrongPass1');
      await tester.tap(find.text('إنشاء حساب'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 600));
      await tester.tap(find.text('تخطي دلوقتي'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 600));
      expect(find.text('أكّد بريدك الإلكتروني'), findsOneWidget);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getBool('qs_onboarding_done'), isTrue);
      await tester.pump(const Duration(seconds: 4));
    });

    testWidgets('unverified sign-in lands on the verify step with resend',
        (tester) async {
      final repo = _StubRepo()..signInVerified = false;
      final security = _FakeSecurity(null);
      await pumpAuth(tester, repo, security);
      final fields = find.byType(TextFormField);
      await tester.enterText(fields.at(0), 'old@example.com');
      await tester.enterText(fields.at(1), 'Whatever1');
      await tester.tap(find.text('تسجيل الدخول').last);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.text('أكّد بريدك الإلكتروني'), findsOneWidget);

      await tester.pump(const Duration(seconds: 4));
      await tester.tap(find.text('إعادة إرسال رسالة التأكيد'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(security.credentialResends, 1);
      expect(find.textContaining('اتبعتت رسالة تأكيد جديدة'), findsOneWidget);
      await tester.pump(const Duration(seconds: 4));
    });

    testWidgets('recovery: ask, sent state, resend cooldown, back',
        (tester) async {
      final repo = _StubRepo();
      await pumpAuth(tester, repo, _FakeSecurity(null));
      final fields = find.byType(TextFormField);
      await tester.enterText(fields.at(0), 'lost@example.com');
      await tester.tap(find.text('نسيت كلمة المرور؟'));
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.text('استعادة كلمة المرور'), findsOneWidget);
      // No fake code entry anywhere in the flow.
      expect(find.textContaining('كود'), findsNothing);

      await tester.tap(find.text('إرسال رابط الاستعادة'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(repo.resets, 1);
      expect(find.text('اتبعت رابط الاستعادة'), findsOneWidget);
      expect(find.textContaining('لو البريد ده مسجّل عندنا'), findsOneWidget);
      expect(find.textContaining('إعادة الإرسال بعد'), findsOneWidget);

      await tester.pump(const Duration(seconds: 4));
      await tester.tap(find.text('إعادة إرسال الرابط'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(repo.resets, 2);

      await tester.tap(find.text('رجوع لتسجيل الدخول'));
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.text('نسيت كلمة المرور؟'), findsOneWidget);
      await tester.pump(const Duration(seconds: 4));
    });
  });

  group('captures', () {
    Future<void> toVerifyStep(WidgetTester tester, ThemeMode mode) async {
      SharedPreferences.setMockInitialValues({'qs_onboarding_done': true});
      await pumpScreen(
        tester,
        app(
          mode: mode,
          child: AuthScreen(
            repository: _StubRepo(),
            securityService: _FakeSecurity(null),
          ),
        ),
      );
      await tester.tap(find.text('حساب جديد'));
      await tester.pump(const Duration(milliseconds: 400));
      final fields = find.byType(TextFormField);
      await tester.enterText(fields.at(0), 'new@example.com');
      await tester.enterText(fields.at(1), 'StrongPass1');
      await tester.tap(find.text('إنشاء حساب'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 600));
    }

    testWidgets('verify step light + dark', (tester) async {
      await toVerifyStep(tester, ThemeMode.light);
      await capture(tester, 'auth-verify-light');
      await toVerifyStep(tester, ThemeMode.dark);
      await capture(tester, 'auth-verify-dark');
    });

    testWidgets('recovery sent light', (tester) async {
      await pumpScreen(
        tester,
        app(
          child: AuthScreen(
            repository: _StubRepo(),
            securityService: _FakeSecurity(null),
          ),
        ),
      );
      final fields = find.byType(TextFormField);
      await tester.enterText(fields.at(0), 'lost@example.com');
      await tester.tap(find.text('نسيت كلمة المرور؟'));
      await tester.pump(const Duration(milliseconds: 400));
      await tester.tap(find.text('إرسال رابط الاستعادة'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      await capture(tester, 'auth-recovery-sent-light');
    });

    testWidgets('onboarding sheet dark', (tester) async {
      await pumpScreen(
        tester,
        app(
          mode: ThemeMode.dark,
          child: AuthScreen(
            repository: _StubRepo(),
            securityService: _FakeSecurity(null),
          ),
        ),
      );
      await tester.tap(find.text('حساب جديد'));
      await tester.pump(const Duration(milliseconds: 400));
      final fields = find.byType(TextFormField);
      await tester.enterText(fields.at(0), 'new@example.com');
      await tester.enterText(fields.at(1), 'StrongPass1');
      await tester.tap(find.text('إنشاء حساب'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 700));
      expect(find.text('أهلاً بك في Quiz Space'), findsOneWidget);
      await capture(tester, 'auth-onboarding-dark');
    });

    testWidgets('settings security light + dark', (tester) async {
      for (final (mode, name) in [
        (ThemeMode.light, 'settings-security-light'),
        (ThemeMode.dark, 'settings-security-dark'),
      ]) {
        final security = _FakeSecurity(const AccountSecurityInfo(
          email: 'member@example.com',
          emailVerified: false,
          providerIds: ['password', 'google.com'],
        ));
        await pumpScreen(
          tester,
          app(
            mode: mode,
            child: Scaffold(
              body: SettingsScreen(
                repository: _StubRepo(),
                securityService: security,
              ),
            ),
          ),
        );
        await tester.scrollUntilVisible(find.text('الأمان والحساب'), 300,
            scrollable: find.byType(Scrollable).first);
        await tester.pump(const Duration(milliseconds: 500));
        await capture(tester, name);
      }
    });
  });
}
