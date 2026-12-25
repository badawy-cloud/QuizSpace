// The extraction, run from inside the app, on his own English bank.
//
// The server does the reading; this asks whether the app's own path reaches it
// and whether the app keeps what comes back. The file is a fixture in the repo
// (80 solved MCQs, the same one the site reads 80 of 80 from), handed to the
// create screen because the system picker cannot be driven from a test. Nothing
// is published: the run stops at the filled form and never presses save.
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:quizspace_mobile/main.dart' as app;
import 'package:quizspace_mobile/screens/auth_screen.dart';
import 'package:quizspace_mobile/screens/native_app_shell.dart';
import 'package:quizspace_mobile/screens/quiz_creator_screen.dart';
import 'uat_frames.dart';

const _email = String.fromEnvironment('UAT_EMAIL');
const _password = String.fromEnvironment('UAT_PASSWORD');

Future<bool> _pumpUntil(WidgetTester tester, Finder finder,
    {Duration timeout = const Duration(seconds: 90)}) async {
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

  testWidgets('UAT: his English bank, extracted from inside the app',
      (tester) async {
    uatIgnoreKnownFrameworkAssertions();
    await uatConvertSurface(binding);

    app.main();
    expect(await uatOpenSignIn(tester, _pumpUntil), isTrue,
        reason: 'the app never reached the sign-in screen');
    if (_email.isEmpty || _password.isEmpty) {
      debugPrint('UAT: no UAT_EMAIL/UAT_PASSWORD supplied; nothing signed-in can run.');
      return;
    }
    await tester.enterText(find.byType(TextFormField).at(0), _email);
    await tester.pump(const Duration(milliseconds: 400));
    await tester.enterText(find.byType(TextFormField).at(1), _password);
    await tester.pump(const Duration(milliseconds: 400));
    await tester.tap(find.widgetWithText(FilledButton, 'تسجيل الدخول').first);
    expect(
        await _pumpUntil(tester, find.byType(NativeAppShell),
            timeout: const Duration(seconds: 180)),
        isTrue,
        reason: 'signing in did not reach the app shell');
    await tester.pump(const Duration(seconds: 3));

    final bytes = File('integration_test/fixtures/uat-english-bank.pdf').readAsBytesSync();
    expect(bytes.length, greaterThan(100000), reason: 'the bank fixture is missing');

    final navigator = Navigator.of(tester.element(find.byType(NativeAppShell)));
    navigator.push(MaterialPageRoute<void>(
      builder: (_) => Scaffold(
        body: QuizCreatorScreen(
          repository: (tester.widget<NativeAppShell>(find.byType(NativeAppShell))).repository,
          initialDocument: (name: 'uat-english-bank.pdf', bytes: bytes),
        ),
      ),
    ));
    await tester.pump(const Duration(seconds: 2));

    // The worker reads the document; the phone polls. Give it the app's own
    // six minutes, with the frames in between as evidence of progress.
    final note = find.textContaining('اتقرأ');
    final read = await _pumpUntil(tester, note, timeout: const Duration(seconds: 360));
    await tester.pump(const Duration(seconds: 1));
    try {
      await uatShot(binding, '01-extraction-in-app');
    } catch (error) {
      debugPrint('UAT: the extraction screenshot failed ($error)');
    }
    expect(read, isTrue,
        reason: 'the app never reported a finished extraction; the note that says how many '
            'questions were read never appeared');

    final noteText = tester.widget<Text>(note.first).data ?? '';
    final questions = find.textContaining('السؤال ').evaluate().length;
    debugPrint('UAT-EXTRACTION note: $noteText');
    debugPrint('UAT-EXTRACTION question cards in the form: $questions');

    expect(questions, greaterThan(0),
        reason: 'the app read the file and put no questions in the form');

    // The bank is 80 solved MCQs. If the app kept far fewer, it dropped rows.
    final match = RegExp(r'اتقرأ (\d+) سؤال').firstMatch(noteText);
    final reported = match == null ? -1 : int.parse(match.group(1)!);
    expect(reported, greaterThanOrEqualTo(70),
        reason: 'the app kept only $reported of the 80 questions the server read: $noteText');
  });
}
