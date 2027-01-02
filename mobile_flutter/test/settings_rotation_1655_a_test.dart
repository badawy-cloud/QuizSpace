// Settings rotation 1655 slice A (2nd pass): a sign-out confirmed
// after the account changed under its dialog must not sign out the
// account that arrived next; a finished sign-out must not reset a
// screen a new account already owns; the save's success line must
// not claim the account received choices the repository may only
// have queued offline; and a double-tapped door must not stack two
// copies of its page.
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:quizspace_mobile/data/quizspace_repository.dart';
import 'package:quizspace_mobile/design/qs_tokens.dart';
import 'package:quizspace_mobile/design/theme_pref.dart';
import 'package:quizspace_mobile/screens/legal_screen.dart';
import 'package:quizspace_mobile/screens/settings_screen.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FakeUser implements User {
  _FakeUser(this.uid);

  @override
  final String uid;

  @override
  String? get email => null;

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      super.noSuchMethod(invocation);
}

class _Stub extends QuizSpaceRepository {
  _Stub()
      : super(
            supabaseUrl: 'https://offline.invalid', supabaseAnonKey: 'offline');

  String? uid = 'account-a';
  var signOutCalls = 0;

  @override
  User? get currentUser => uid == null ? null : _FakeUser(uid!);

  @override
  Stream<User?> get authChanges => const Stream<User?>.empty();

  @override
  Future<NotificationPreferences> loadNotificationPreferences() async =>
      const NotificationPreferences();

  @override
  Future<void> signOut() async {
    signOutCalls++;
    uid = null;
  }
}

void main() {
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

  group('sign-out reset ownership', () {
    test('only a signed-out screen is reset by a finished sign-out', () {
      expect(settingsSignOutResetApplies(null), isTrue);
      expect(settingsSignOutResetApplies(''), isTrue);
      // A new (or re-signed-in) account already reset and loaded
      // through the auth stream; resetting over it stranded its
      // switches unknown with no reload.
      expect(settingsSignOutResetApplies('account-b'), isFalse);
    });
  });

  group('save success copy', () {
    test('never claims the account received possibly-queued choices', () {
      for (final savedNotifications in [true, false]) {
        for (final localCacheOk in [true, false]) {
          for (final themeOk in [true, false]) {
            final message = settingsSaveSuccessMessage(
              savedNotifications: savedNotifications,
              localCacheOk: localCacheOk,
              themeOk: themeOk,
            );
            expect(message, isNot(contains('على حسابك')),
                reason: 'offline/transient saves queue and return the '
                    'same answer, so receipt is not known here');
            expect(message, isNotEmpty);
          }
        }
      }
    });

    test('the verified caveats still ride along', () {
      expect(
        settingsSaveSuccessMessage(
            savedNotifications: true, localCacheOk: true, themeOk: true),
        'اتحفظت تفضيلات الإشعارات.',
      );
      expect(
        settingsSaveSuccessMessage(
            savedNotifications: false, localCacheOk: true, themeOk: true),
        'اتحفظت التعديلات.',
      );
      expect(
        settingsSaveSuccessMessage(
            savedNotifications: true, localCacheOk: false, themeOk: true),
        contains('نسخة الجهاز ما اتحدثتش'),
      );
      expect(
        settingsSaveSuccessMessage(
            savedNotifications: true, localCacheOk: true, themeOk: false),
        contains('المظهر ما اتثبتش'),
      );
      expect(
        settingsSaveSuccessMessage(
            savedNotifications: false, localCacheOk: true, themeOk: false),
        contains('المظهر ما اتحفظش'),
      );
    });
  });

  Widget app(Widget child) {
    final pref = ThemePref.memory(ThemeMode.light);
    return ThemeScope(
      notifier: pref,
      child: ListenableBuilder(
        listenable: pref,
        builder: (context, _) => MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: QsTheme.light(accent: pref.accent),
          darkTheme: QsTheme.dark(accent: pref.accent),
          themeMode: pref.mode,
          home: Directionality(
            textDirection: TextDirection.rtl,
            child: child,
          ),
        ),
      ),
    );
  }

  Future<void> pumpScreen(WidgetTester tester, _Stub stub) async {
    tester.view.physicalSize = const Size(780, 1688);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(app(Scaffold(body: SettingsScreen(repository: stub))));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 1000));
  }

  testWidgets(
      'confirming sign-out after an account switch signs nobody out',
      (tester) async {
    final stub = _Stub();
    await pumpScreen(tester, stub);

    await tester.scrollUntilVisible(find.text('تسجيل الخروج'), 300,
        scrollable: find.byType(Scrollable).first);
    await tester.pump(const Duration(milliseconds: 400));
    await tester.tap(find.text('تسجيل الخروج'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.byType(AlertDialog), findsOneWidget);

    // Another account signs in while the dialog is up; confirming
    // must not sign that account out.
    stub.uid = 'account-b';
    await tester.tap(find.widgetWithText(FilledButton, 'تسجيل الخروج'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));

    expect(stub.signOutCalls, 0);
    expect(stub.uid, 'account-b');
    expect(find.textContaining('ما سجلناش خروج أي حساب'), findsOneWidget);
  });

  testWidgets('a double-tapped legal door stacks one page, then reopens',
      (tester) async {
    final stub = _Stub();
    await pumpScreen(tester, stub);

    await tester.scrollUntilVisible(
        find.text('شروط استخدام Quiz Space'), 300,
        scrollable: find.byType(Scrollable).first);
    await tester.pump(const Duration(milliseconds: 400));

    // Two taps in the same frame: one page, not two stacked copies.
    await tester.tap(find.text('شروط استخدام Quiz Space'));
    await tester.tap(find.text('شروط استخدام Quiz Space'),
        warnIfMissed: false);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));
    expect(find.byType(LegalPageScreen, skipOffstage: false), findsOneWidget);

    // Back out and tap again: the guard released with the page.
    tester.state<NavigatorState>(find.byType(Navigator).first).pop();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));
    expect(find.byType(LegalPageScreen, skipOffstage: false), findsNothing);

    await tester.tap(find.text('شروط استخدام Quiz Space'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));
    expect(find.byType(LegalPageScreen, skipOffstage: false), findsOneWidget);
  });
}
