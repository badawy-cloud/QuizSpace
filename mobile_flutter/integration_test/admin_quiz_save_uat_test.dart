// Proves the admin panel's save with a real finger: sign in as an account that
// holds the admin flag for the length of this run, open the admin editor on a
// throwaway quiz that belongs to another account, change the title, tap حفظ,
// and require the screen to show the server's answer.
//
// Opt-in and narrow: UAT_ADMIN_SAVE_TITLE names the one quiz it may edit, and
// the caller puts the title back afterwards. The admin flag is not this test's
// business either; whoever dispatches sets it and takes it away.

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
const String _title = String.fromEnvironment('UAT_ADMIN_SAVE_TITLE');
const String _newTitle = String.fromEnvironment('UAT_ADMIN_SAVE_NEW_TITLE');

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

  testWidgets('an admin edits a quiz in the panel and the save reaches the server', (tester) async {
    uatIgnoreKnownFrameworkAssertions();
    expect(_uatEmail.isEmpty || _uatPassword.isEmpty, isFalse,
        reason: 'UAT_EMAIL and UAT_PASSWORD are required');
    expect(_title.isEmpty || _newTitle.isEmpty, isFalse,
        reason: 'UAT_ADMIN_SAVE_TITLE and UAT_ADMIN_SAVE_NEW_TITLE name the quiz and the new title');

    app.main();
    final opened = await uatOpenSignIn(tester, _pumpUntil);
    expect(opened, isTrue, reason: 'the app never reached the sign-in screen');

    await tester.enterText(find.byType(TextFormField).at(0), _uatEmail);
    await tester.pump(const Duration(milliseconds: 400));
    await tester.enterText(find.byType(TextFormField).at(1), _uatPassword);
    await tester.pump(const Duration(milliseconds: 400));
    await tester.tap(find.widgetWithText(FilledButton, 'تسجيل الدخول').first);

    final signedIn = await _pumpUntil(tester, find.byType(NativeAppShell),
        timeout: const Duration(seconds: 150));
    expect(signedIn, isTrue, reason: 'signing in did not reach the app shell');

    final scaffold = tester.state<ScaffoldState>(find.byType(Scaffold).first);
    scaffold.openDrawer();
    await tester.pump(const Duration(milliseconds: 900));
    final explore = find.text('استكشاف');
    expect(explore, findsWidgets, reason: 'the drawer has no Discover item');
    await tester.tap(explore.first);
    await tester.pump(const Duration(seconds: 3));

    final card = find.ancestor(of: find.text(_title), matching: find.byType(QsQuizCard));
    expect(await _pumpUntil(tester, card, timeout: const Duration(seconds: 60)), isTrue,
        reason: 'the quiz never appeared on Discover');

    // Someone else's quiz is what opens the admin editor; the pencil on the card
    // is the app's own way in, the same gate the web has.
    final editButton = find.descendant(of: card, matching: find.byIcon(Icons.edit_outlined));
    expect(editButton, findsOneWidget, reason: 'an admin was not offered the edit on a quiz that is not his');
    await tester.tap(editButton);
    await tester.pump(const Duration(seconds: 2));

    final titleField = find.widgetWithText(TextField, 'اسم الاختبار');
    expect(await _pumpUntil(tester, titleField, timeout: const Duration(seconds: 60)), isTrue,
        reason: 'the admin editor did not open with an editable title');

    await tester.enterText(titleField, _newTitle);
    await tester.pump(const Duration(milliseconds: 600));

    final save = find.text('حفظ');
    expect(save, findsWidgets, reason: 'the editor has no save button');
    await tester.tap(save.first);
    await tester.pump(const Duration(seconds: 4));

    // The screen re-reads the quiz after saving, so the notice and the field are
    // the server's answer, not the text the test typed.
    expect(await _pumpUntil(tester, find.textContaining('اتحفظ التعديل'), timeout: const Duration(seconds: 30)),
        isTrue, reason: 'the editor never reported a saved edit');
    final field = tester.widget<TextField>(titleField);
    expect(field.controller?.text, _newTitle,
        reason: 'the editor is not showing the title the server stored');

    await uatShot(binding, 'admin-save-done');
    debugPrint('UAT: saved «$_title» as «$_newTitle» from the admin editor');
  });
}
