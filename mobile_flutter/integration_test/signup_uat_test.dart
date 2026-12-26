// Creates a real member the way a member does: the app's own sign-up screen.
//
// This exists because an account made through an admin API has no Firebase
// identity, so it cannot sign in on a phone at all. A second test member for the
// two-account checks has to be born inside the app, which also exercises the
// sign-up path the auth patch touched.
//
// The address and password come from the environment, never from the repo:
//   --dart-define=UAT_SIGNUP_EMAIL=... --dart-define=UAT_SIGNUP_PASSWORD=...
// Without them the test reports that and does nothing.

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:quizspace_mobile/main.dart' as app;
import 'package:quizspace_mobile/screens/auth_screen.dart';
import 'package:quizspace_mobile/screens/native_app_shell.dart';

import 'uat_frames.dart';

const String _signupEmail = String.fromEnvironment('UAT_SIGNUP_EMAIL');
const String _signupPassword = String.fromEnvironment('UAT_SIGNUP_PASSWORD');

/// Pumps until [finder] matches or [timeout] runs out. Returns whether it
/// matched, so a caller can decide what to report instead of throwing early.
Future<bool> _pumpUntil(
  WidgetTester tester,
  Finder finder, {
  Duration timeout = const Duration(seconds: 60),
}) async {
  final end = DateTime.now().add(timeout);
  while (DateTime.now().isBefore(end)) {
    await tester.pump(const Duration(milliseconds: 250));
    if (finder.evaluate().isNotEmpty) return true;
  }
  return finder.evaluate().isNotEmpty;
}

/// Every visible line of text on the screen, for a failure report that says
/// what the app actually said rather than only that a finder missed.
String _visibleText(WidgetTester tester) {
  final texts = <String>[];
  for (final element in find.byType(Text).evaluate()) {
    final data = (element.widget as Text).data;
    if (data != null && data.trim().isNotEmpty) texts.add(data.trim());
  }
  return texts.join(' | ');
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('a new member can sign up inside the app', (tester) async {
    if (_signupEmail.isEmpty || _signupPassword.isEmpty) {
      // ignore: avoid_print
      print('UAT: UAT_SIGNUP_EMAIL or UAT_SIGNUP_PASSWORD is missing; nothing to create.');
      return;
    }

    app.main();
    final opened = await uatOpenSignIn(tester, _pumpUntil,
        timeout: const Duration(seconds: 120));
    expect(opened, isTrue, reason: 'the app never reached the sign-in screen');

    // Switch the form into register mode: the switch line reads «ليس لديك حساب؟
    // أنشئ حساباً» and turns the submit button into «إنشاء حساب».
    final registerSwitch = find.textContaining('أنشئ حساباً');
    expect(registerSwitch, findsWidgets,
        reason: 'the sign-in screen offers no way to create an account');
    await tester.tap(registerSwitch.first);
    await tester.pump(const Duration(seconds: 1));

    final submit = find.widgetWithText(FilledButton, 'إنشاء حساب');
    expect(submit, findsWidgets,
        reason: 'switching to register mode did not change the submit button');

    final fields = find.byType(TextFormField);
    expect(fields.evaluate().length, greaterThanOrEqualTo(2),
        reason: 'the register form does not have an email and a password field');
    await tester.enterText(fields.at(0), _signupEmail);
    await tester.enterText(fields.at(1), _signupPassword);
    await tester.pump(const Duration(milliseconds: 500));

    await tester.tap(submit.first);

    final created = await _pumpUntil(tester, find.byType(NativeAppShell),
        timeout: const Duration(seconds: 150));
    if (!created) {
      // The refusal is a finding about the app, not a problem with the test:
      // report the screen's own words so it can be quoted back exactly.
      // ignore: avoid_print
      print('UAT: sign-up did not reach the app shell. Screen said: ${_visibleText(tester)}');
    }
    expect(created, isTrue, reason: 'signing up inside the app did not reach the app shell');
  });
}
