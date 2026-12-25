// Proves the app's admin delete end to end on a real emulator: sign in as an
// account that holds the admin flag for the length of this run, open Discover,
// delete a throwaway quiz that belongs to somebody else, and show the card go.
//
// Opt-in and narrow on purpose. It deletes a real row, so it runs only when the
// workflow is asked for it (UAT_ADMIN_DELETE_TITLE names the one quiz to
// delete), and it never touches an account's own quizzes: the whole point is
// the path an admin takes on a quiz that is not his.
//
// The admin flag itself is not this test's business. Whoever dispatches the run
// sets it on the UAT account and puts it back afterwards, so no credential and
// no privilege lives in the repository.

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:quizspace_mobile/design/qs_widgets.dart';
import 'package:quizspace_mobile/main.dart' as app;
import 'package:quizspace_mobile/screens/auth_screen.dart';
import 'package:quizspace_mobile/screens/native_app_shell.dart';
import 'uat_frames.dart';

const String _uatEmail = String.fromEnvironment('UAT_EMAIL');
const String _uatPassword = String.fromEnvironment('UAT_PASSWORD');
const String _title = String.fromEnvironment('UAT_ADMIN_DELETE_TITLE');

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

void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  uatIgnoreKnownFrameworkAssertions();

  testWidgets('an admin deletes a quiz that is not his, from Discover', (tester) async {
    uatIgnoreKnownFrameworkAssertions();
    expect(_uatEmail.isEmpty || _uatPassword.isEmpty, isFalse,
        reason: 'UAT_EMAIL and UAT_PASSWORD are required');
    expect(_title.isEmpty, isFalse,
        reason: 'UAT_ADMIN_DELETE_TITLE must name the throwaway quiz to delete');

    app.main();
    final opened = await uatOpenSignIn(tester, _pumpUntil);
    expect(opened, isTrue, reason: 'the app never reached the sign-in screen');

    await tester.enterText(find.byType(TextFormField).at(0), _uatEmail);
    await tester.pump(const Duration(milliseconds: 400));
    await tester.enterText(find.byType(TextFormField).at(1), _uatPassword);
    await tester.pump(const Duration(milliseconds: 400));

    final signInButton = find.widgetWithText(FilledButton, 'تسجيل الدخول');
    expect(signInButton, findsWidgets, reason: 'the sign-in button was not found');
    await tester.tap(signInButton.first);

    final signedIn = await _pumpUntil(tester, find.byType(NativeAppShell),
        timeout: const Duration(seconds: 150));
    expect(signedIn, isTrue, reason: 'signing in did not reach the app shell');

    // Discover is the app's public catalog, the screen the web's explore page is:
    // the same cards, with the same card actions.
    final scaffold = tester.state<ScaffoldState>(find.byType(Scaffold).first);
    scaffold.openDrawer();
    await tester.pump(const Duration(milliseconds: 900));
    final explore = find.text('استكشاف');
    expect(explore, findsWidgets, reason: 'the drawer has no Discover item');
    await tester.tap(explore.first);
    await tester.pump(const Duration(seconds: 3));

    final card = find.ancestor(of: find.text(_title), matching: find.byType(QsQuizCard));
    expect(await _pumpUntil(tester, card, timeout: const Duration(seconds: 60)), isTrue,
        reason: 'the throwaway quiz never appeared on Discover');

    final deleteButton = find.descendant(
      of: card,
      matching: find.byIcon(Icons.delete_outline_rounded),
    );
    expect(deleteButton, findsOneWidget,
        reason: 'an admin was not offered the delete on a quiz that is not his');
    await tester.tap(deleteButton);
    await tester.pump(const Duration(milliseconds: 700));

    final confirm = find.text('احذف');
    expect(confirm, findsWidgets, reason: 'the delete did not ask first');
    await tester.tap(confirm.first);
    await tester.pump(const Duration(seconds: 3));

    final stillThere = await _pumpUntil(tester, find.text(_title),
        timeout: const Duration(seconds: 20));
    expect(stillThere, isFalse, reason: 'the card is still on Discover after the delete');

    await uatShot(binding, 'admin-delete-done');
    debugPrint('UAT: deleted «$_title» through the admin path and the card is gone');
  });
}
