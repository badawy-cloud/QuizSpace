// What the security cards actually answer, on a real emulator, signed in,
// against the live backend.
//
// The four cards that sit above account deletion in settings - two-step
// verification, device sessions, Drive backup, deletion - all talk to the
// account-security Edge Function, and a member reported them as buttons that
// sit there and do nothing. The code cannot answer that: the cards only render
// once register_session has answered (otherwise the whole block is replaced by
// one "لسه بتتفعّل" message), so the failure is inside one of the actions, and
// the only place the answer exists is a device.
//
// This drive therefore asserts nothing about behaviour. It opens settings,
// walks to «الأمان والحساب», taps one action at a time, and after each tap
// saves a screenshot and prints every banner the card is showing. The banners
// are the deliverable: a failed action is an Arabic sentence inside
// QsAccountBanner, and the screenshot shows whether the tap landed at all.
//
// Two actions are deliberately not tapped by default:
//   * «تسجيل الخروج من كل الأجهزة التانية» signs the account out of every other
//     device. On a shared UAT account that is somebody's phone, so it stays
//     behind UAT_TAP_SESSION_REVOKE=1 and a dedicated account.
//   * «جدولة حذف حسابي» schedules a real deletion. The drive opens the form and
//     stops there, which is the state the member sees when he taps
//     «طلب حذف الحساب» - and that is the tap the report was about.
//
// Nothing here is reachable from a release build: integration_test is a dev
// dependency, no lib/ file imports it, and `flutter build apk --release` never
// compiles this directory.

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:quizspace_mobile/data/quizspace_repository.dart';
import 'package:quizspace_mobile/main.dart' as app;
import 'package:quizspace_mobile/screens/auth_screen.dart';
import 'package:quizspace_mobile/screens/settings_screen.dart';
import 'package:quizspace_mobile/widgets/account_widgets.dart';
import 'uat_frames.dart';

const String _adminEmail = String.fromEnvironment('UAT_ADMIN_EMAIL');
const String _adminPassword = String.fromEnvironment('UAT_ADMIN_PASSWORD');
const String _userEmail = String.fromEnvironment('UAT_EMAIL');
const String _userPassword = String.fromEnvironment('UAT_PASSWORD');

/// Opt-in, because the action it enables signs the account out everywhere else.
const bool _tapSessionRevoke = bool.fromEnvironment('UAT_TAP_SESSION_REVOKE');

/// Pumps until [finder] matches, or the deadline passes. The app animates
/// continuously, so pumpAndSettle would never return.
Future<bool> _pumpUntil(
  WidgetTester tester,
  Finder finder, {
  Duration timeout = const Duration(seconds: 90),
}) async {
  final deadline = DateTime.now().add(timeout);
  while (DateTime.now().isBefore(deadline)) {
    await tester.pump(const Duration(milliseconds: 200));
    if (finder.evaluate().isNotEmpty) return true;
  }
  return false;
}

/// Lets a tapped action reach the server and answer, without asserting what
/// the answer is.
Future<void> _wait(WidgetTester tester, {int seconds = 14}) async {
  final deadline = DateTime.now().add(Duration(seconds: seconds));
  while (DateTime.now().isBefore(deadline)) {
    await tester.pump(const Duration(milliseconds: 500));
  }
}

/// Scrolls the settings list until [finder] is on screen.
Future<bool> _scrollTo(WidgetTester tester, Finder finder) async {
  if (finder.evaluate().isNotEmpty) return true;
  final scrollables = find.byType(Scrollable);
  if (scrollables.evaluate().isEmpty) return false;
  try {
    await tester.scrollUntilVisible(
      finder,
      320,
      scrollable: scrollables.first,
      maxScrolls: 80,
    );
  } catch (_) {
    // Ran out of list: the finder below says so.
  }
  await tester.pump(const Duration(milliseconds: 400));
  return finder.evaluate().isNotEmpty;
}

/// Every banner the cards are showing right now. This is where an action's
/// failure is written, and the reason the drive exists.
List<String> _banners(WidgetTester tester) {
  final out = <String>[];
  for (final element in find.byType(QsAccountBanner).evaluate()) {
    final widget = element.widget as QsAccountBanner;
    final text = widget.text.trim();
    if (text.isNotEmpty && !out.contains(text)) out.add(text);
  }
  return out;
}

void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  uatIgnoreKnownFrameworkAssertions();
  binding.framePolicy = LiveTestWidgetsFlutterBindingFramePolicy.fullyLive;

  testWidgets('security cards: what each action answers', (tester) async {
    uatIgnoreKnownFrameworkAssertions();
    final report = <String>[];

    app.main();
    final opened = await uatOpenSignIn(tester, _pumpUntil);
    expect(opened, isTrue,
        reason: 'the app never reached the sign-in screen: it crashed or stayed on a loading screen');

    final useAdmin = _adminEmail.isNotEmpty && _adminPassword.isNotEmpty;
    final email = useAdmin ? _adminEmail : _userEmail;
    final password = useAdmin ? _adminPassword : _userPassword;
    expect(
      email.isNotEmpty && password.isNotEmpty,
      isTrue,
      reason: 'no credential reached the run: set UAT_EMAIL and UAT_PASSWORD '
          '(and UAT_ADMIN_EMAIL/UAT_ADMIN_PASSWORD for the super admin account)',
    );

    final repository = QuizSpaceRepository(
      supabaseUrl: const String.fromEnvironment('SUPABASE_URL'),
      supabaseAnonKey: const String.fromEnvironment('SUPABASE_ANON_KEY'),
    );
    await repository.signIn(email: email, password: password);
    debugPrint('security UAT: signed in as $email');

    await uatConvertSurface(binding);
    await tester.pump(const Duration(milliseconds: 500));

    // The real settings screen, not a stand-in: the report was about what a
    // member sees when he opens it.
    // SettingsScreen's own root is QsPaper, not a Scaffold: in the app it is
    // hosted inside the shell's Scaffold, which is where its text fields get
    // the Material they draw on. Pumping the screen bare left them with no
    // Material ancestor above them, and the debug assertion for that failed
    // the drive six times over fields that work in the app. The host here is
    // the one the app gives it.
    await tester.pumpWidget(MaterialApp(
      debugShowCheckedModeBanner: false,
      home: Scaffold(body: SettingsScreen(repository: repository)),
    ));
    await tester.pump(const Duration(seconds: 2));
    await uatShot(binding, '40-settings-opened');

    final sectionTitle = find.text('الأمان والحساب');
    final reached = await _scrollTo(tester, sectionTitle);
    report.add('settings: reached «الأمان والحساب» = $reached');
    await uatShot(binding, '41-security-section');

    // The cards answer "not ready" by replacing themselves with one message.
    // If that is what the member sees, it is the finding and there is nothing
    // to tap.
    final notReady = find.textContaining('لسه بتتفعّل');
    if (notReady.evaluate().isNotEmpty) {
      report.add('cards: NOT RENDERED - the section shows the "لسه بتتفعّل" message, '
          'so register_session or sessions() failed before any button existed');
      await uatShot(binding, '42-cards-not-ready');
      debugPrint('security UAT report:\n${report.join('\n')}');
      return;
    }

    final twoFactor = find.text('تفعيل التحقق بخطوتين');
    final twoFactorOn = find.textContaining('مفعّل على التطبيق والموقع');
    final cardsRendered = await _scrollTo(tester, twoFactor) ||
        await _scrollTo(tester, twoFactorOn) ||
        await _scrollTo(tester, find.text('الأجهزة والجلسات النشطة'));
    report.add('cards: rendered = $cardsRendered');
    await _wait(tester, seconds: 4);
    await uatShot(binding, '42-cards-loaded');

    /// Taps one action and records what the page says afterwards.
    Future<void> tapAction(String id, Finder finder, {int waitSeconds = 14}) async {
      final found = await _scrollTo(tester, finder);
      if (!found) {
        report.add('$id: BUTTON NOT FOUND on screen');
        return;
      }
      await tester.pump(const Duration(milliseconds: 400));
      await uatShot(binding, '$id-before');
      final before = _banners(tester);
      await tester.tap(finder.first, warnIfMissed: false);
      await _wait(tester, seconds: waitSeconds);
      await uatShot(binding, '$id-after');
      final after = _banners(tester);
      final appeared = after.where((b) => !before.contains(b)).toList();
      report.add('$id: tapped; banners after = '
          '${after.isEmpty ? 'none' : after.join(' || ')}');
      if (appeared.isNotEmpty) {
        report.add('$id: new banner = ${appeared.join(' || ')}');
      }
    }

    // 1. Two-step verification: enrolling asks the server for a secret and
    //    must answer with a key or an error banner.
    await tapAction('43-2fa', twoFactor);

    // 2. Drive backup. When Drive is not connected the card offers the connect
    //    button instead, and opening Google's consent screen is outside this
    //    drive - so the report says which state it found.
    final driveSave = find.text('احفظ نسخة الآن');
    final driveConnect = find.text('اربط Google Drive');
    if (driveSave.evaluate().isNotEmpty || await _scrollTo(tester, driveSave)) {
      await tapAction('44-drive', driveSave, waitSeconds: 20);
    } else if (driveConnect.evaluate().isNotEmpty ||
        await _scrollTo(tester, driveConnect)) {
      report.add('44-drive: NOT TAPPED - Drive is not connected, the card only offers '
          '«اربط Google Drive», which leaves the app for Google consent');
      await uatShot(binding, '44-drive-connect-only');
    } else {
      report.add('44-drive: card not found');
    }

    // 3. Device sessions. The list itself is proof that sessions() answered;
    //    the revoke button is opt-in because it signs the account out of every
    //    other device.
    final sessionsTitle = find.text('الأجهزة والجلسات النشطة');
    final sessionsShown = await _scrollTo(tester, sessionsTitle);
    report.add('45-sessions: card on screen = $sessionsShown');
    await uatShot(binding, '45-sessions');
    if (_tapSessionRevoke) {
      await tapAction('46-sessions-revoke',
          find.text('تسجيل الخروج من كل الأجهزة التانية'));
    } else {
      report.add('46-sessions-revoke: NOT TAPPED - it signs the account out of '
          'every other device; set UAT_TAP_SESSION_REVOKE=1 on a dedicated account');
    }

    // 4. Account deletion. The member's tap is «طلب حذف الحساب», which reveals
    //    the confirm form; the form's own button schedules a real deletion and
    //    is never pressed here.
    final deleteRequest = find.text('طلب حذف الحساب');
    await tapAction('47-delete', deleteRequest);
    final deleteForm = find.textContaining('للتأكيد اكتب بريد حسابك');
    report.add('47-delete: confirm form visible = '
        '${deleteForm.evaluate().isNotEmpty}');
    await uatShot(binding, '48-delete-form');
    final back = find.text('تراجع — خلي حسابي');
    if (back.evaluate().isNotEmpty) {
      await tester.tap(back.first, warnIfMissed: false);
      await tester.pump(const Duration(seconds: 1));
      report.add('48-delete: backed out of the form without scheduling');
    }

    await uatShot(binding, '49-security-final');
    debugPrint('security UAT report:\n${report.join('\n')}');
  });
}
