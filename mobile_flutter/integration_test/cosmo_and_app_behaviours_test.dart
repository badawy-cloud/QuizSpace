// Four behaviours he reported, in one signed-in session on the device:
//
// 1. a real JPG attached to Cosmo and answered by the live model, which fails
//    loudly if the reply says the picture could not be read;
// 2. whether a screen refreshes on its own, with no pull-down;
// 3. right or wrong the moment an answer is tapped, before the next question;
// 4. the admin panel reachable for the super admin, and quiz editing from it.
//
// One screenshot per point. The picture is a fixture in the repo, so the run
// needs no secret but the account's own email and password.
import 'dart:async';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:quizspace_mobile/design/qs_motion.dart';
import 'package:quizspace_mobile/design/qs_widgets.dart';
import 'package:quizspace_mobile/main.dart' as app;
import 'package:quizspace_mobile/screens/admin_overview_screen.dart';
import 'package:quizspace_mobile/screens/admin_quiz_editor_screen.dart';
import 'package:quizspace_mobile/screens/auth_screen.dart';
import 'package:quizspace_mobile/screens/cosmo_screen.dart';
import 'package:quizspace_mobile/screens/native_app_shell.dart';
import 'package:quizspace_mobile/services/cosmo_attachments.dart';
import 'uat_frames.dart';

const _email = String.fromEnvironment('UAT_EMAIL');
const _password = String.fromEnvironment('UAT_PASSWORD');

/// What Cosmo says when it never saw the picture. The whole point of point 1 is
/// that none of these may appear in the answer.
const _couldNotRead = <String>[
  'مش قادر أشوف',
  'مش قادر أقرأ',
  'مقدرش أشوف',
  'مقدرش أقرأ',
  'ما وصلتني',
  'مش واصلة',
  'لم يصل',
  'مفيش صورة',
  'الصورة مش وصلت',
  "can't see",
  'cannot see',
  "couldn't read",
  'could not read',
  "didn't receive",
  'no image',
];

Future<bool> _pumpUntil(WidgetTester tester, Finder finder,
    {Duration timeout = const Duration(seconds: 90)}) async {
  final deadline = DateTime.now().add(timeout);
  while (DateTime.now().isBefore(deadline)) {
    await tester.pump(const Duration(milliseconds: 200));
    if (finder.evaluate().isNotEmpty) return true;
  }
  return false;
}

/// The frame capture is evidence, not the test: bound it and keep going.
Future<void> _shoot(IntegrationTestWidgetsFlutterBinding binding, String name) async {
  try {
    await uatShot(binding, name);
  } on TimeoutException {
    debugPrint('UAT: screenshot $name did not come back in 15s; continuing without it');
  } catch (error) {
    debugPrint('UAT: screenshot $name failed ($error); continuing without it');
  }
}

String _textOf(WidgetTester tester, Finder finder) {
  final parts = <String>[];
  for (final element
      in find.descendant(of: finder, matching: find.byType(Text)).evaluate()) {
    final widget = element.widget as Text;
    final data = widget.data ?? widget.textSpan?.toPlainText();
    if (data != null && data.trim().isNotEmpty) parts.add(data.trim());
  }
  return parts.join('\n');
}

Future<void> _openDrawer(WidgetTester tester) async {
  final scaffold = tester.state<ScaffoldState>(find.byType(Scaffold).first);
  scaffold.openDrawer();
  await tester.pump(const Duration(milliseconds: 900));
}

void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  uatIgnoreKnownFrameworkAssertions();

  testWidgets('UAT: a picture to Cosmo, a refresh, the answer feedback, the admin panel',
      (tester) async {
    uatIgnoreKnownFrameworkAssertions();
    await uatConvertSurface(binding);

    app.main();
    final opened = await uatOpenSignIn(tester, _pumpUntil);
    expect(opened, isTrue, reason: 'the app never reached the sign-in screen');

    if (_email.isEmpty || _password.isEmpty) {
      debugPrint('UAT: no UAT_EMAIL/UAT_PASSWORD supplied; nothing signed-in can run.');
      return;
    }
    await tester.enterText(find.byType(TextFormField).at(0), _email);
    await tester.pump(const Duration(milliseconds: 400));
    await tester.enterText(find.byType(TextFormField).at(1), _password);
    await tester.pump(const Duration(milliseconds: 400));
    await tester.tap(find.widgetWithText(FilledButton, 'تسجيل الدخول').first);
    final signedIn = await _pumpUntil(tester, find.byType(NativeAppShell),
        timeout: const Duration(seconds: 180));
    expect(signedIn, isTrue, reason: 'signing in did not reach the app shell');
    await tester.pump(const Duration(seconds: 4));

    // ---------------------------------------------------------------- 1: picture
    final bytes = File('integration_test/fixtures/uat-picture.jpg').readAsBytesSync();
    expect(bytes.length, greaterThan(1000), reason: 'the fixture JPG is missing or empty');
    final attachment = CosmoAttachments.fromBytes('uat-picture.jpg', bytes);

    final navigator = Navigator.of(tester.element(find.byType(NativeAppShell)));
    navigator.push(MaterialPageRoute<void>(
      builder: (_) => Scaffold(body: CosmoScreen(initialAttachment: attachment)),
    ));
    await _pumpUntil(tester, find.byKey(const ValueKey('cosmo-message-0')));
    await tester.pump(const Duration(seconds: 1));
    await _shoot(binding, '01-cosmo-picture-attached');

    await tester.enterText(find.byType(TextField).first, 'وصف الصورة دي في سطرين.');
    await tester.pump(const Duration(milliseconds: 500));
    await tester.tap(find.byIcon(Icons.arrow_upward_rounded));
    final reply = find.byKey(const ValueKey('cosmo-message-2'));
    final answered = await _pumpUntil(tester, reply, timeout: const Duration(seconds: 200));
    expect(answered, isTrue, reason: 'Cosmo did not answer the picture within 200s');
    await tester.pump(const Duration(seconds: 2));
    await _shoot(binding, '02-cosmo-answered-a-picture');

    final replyText = _textOf(tester, reply);
    expect(replyText.trim(), isNotEmpty, reason: 'the answer bubble was empty');
    for (final phrase in _couldNotRead) {
      expect(replyText.toLowerCase().contains(phrase.toLowerCase()), isFalse,
          reason: 'Cosmo answered that it could not read the picture («$phrase»). '
              'The phone sent the file and the model never saw it. Answer: $replyText');
    }
    debugPrint('UAT: Cosmo answered the picture: ${replyText.substring(0, replyText.length.clamp(0, 200))}');

    navigator.pop();
    await tester.pump(const Duration(seconds: 2));

    // ---------------------------------------------------------------- 2: refresh
    await _openDrawer(tester);
    final explore = find.text('استكشاف');
    expect(explore, findsWidgets, reason: 'the drawer has no استكشاف item');
    await tester.tap(explore.first);
    await tester.pump(const Duration(seconds: 4));
    await _shoot(binding, '03-explore-loaded');

    // No gesture from here on: does anything reload by itself?
    final refreshed = await _pumpUntil(tester, find.byType(QsCatalogSkeleton),
        timeout: const Duration(seconds: 45));
    await tester.pump(const Duration(seconds: 1));
    await _shoot(binding, '04-explore-after-45s');
    debugPrint('UAT: a refresh without a pull-down happened on its own: $refreshed');

    // ---------------------------------------------------------------- 3: feedback
    final card = find.byType(QsQuizCard);
    if (card.evaluate().isEmpty) {
      debugPrint('UAT: no quiz card on استكشاف, so the answer feedback was not exercised.');
    } else {
      await tester.tap(card.first);
      final onQuiz = await _pumpUntil(tester, find.textContaining('السؤال'),
          timeout: const Duration(seconds: 60));
      debugPrint('UAT: opened a quiz: $onQuiz');
      await tester.pump(const Duration(seconds: 2));

      final options = find.byType(QsPressable);
      expect(options, findsWidgets, reason: 'the solve screen drew no answer options');
      await tester.tap(options.at(1));
      await tester.pump(const Duration(milliseconds: 600));
      await _shoot(binding, '05-answer-just-tapped');

      final started = DateTime.now();
      final marked = await _pumpUntil(
          tester,
          find.textContaining(RegExp('الإجابة صحيحة|الإجابة خاطئة')),
          timeout: const Duration(seconds: 20));
      final took = DateTime.now().difference(started);
      await tester.pump(const Duration(milliseconds: 400));
      await _shoot(binding, '06-answer-feedback');
      expect(marked, isTrue,
          reason: 'tapping an answer produced no right/wrong feedback within 20s');
      debugPrint('UAT: the verdict appeared after ${took.inMilliseconds} ms, before any tap on التالي');
    }

    // ---------------------------------------------------------------- 4: admin
    await _openDrawer(tester);
    final admin = find.text('لوحة الإدارة');
    if (admin.evaluate().isEmpty) {
      // Pop the quiz first: the drawer is the shell's, not this route's.
      Navigator.of(tester.element(find.byType(Scaffold).first)).pop();
      await tester.pump(const Duration(seconds: 2));
      await _openDrawer(tester);
    }
    expect(admin, findsWidgets,
        reason: 'the admin panel is not in the drawer for this account, so a super admin '
            'cannot reach it at all');
    await tester.tap(admin.first);
    final panel = await _pumpUntil(tester, find.byType(AdminOverviewScreen),
        timeout: const Duration(seconds: 60));
    expect(panel, isTrue, reason: 'لوحة الإدارة did not open the admin panel');
    await tester.pump(const Duration(seconds: 3));
    await _shoot(binding, '07-admin-panel');

    final editorButton = find.text('افتح المحرر');
    expect(editorButton, findsWidgets, reason: 'the admin panel has no way into quiz editing');
    await tester.tap(editorButton.first);
    final editor = await _pumpUntil(tester, find.byType(AdminQuizEditorScreen),
        timeout: const Duration(seconds: 60));
    expect(editor, isTrue, reason: 'quiz editing did not open from the admin panel');
    await tester.pump(const Duration(seconds: 3));
    await _shoot(binding, '08-admin-quiz-editor');
  });
}
