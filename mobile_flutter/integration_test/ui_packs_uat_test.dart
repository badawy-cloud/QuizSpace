// The three pieces the app got from the December packs, on a real emulator:
// the feedback sheet, the theme flip under a cover, and the whiteboard's
// Gold/Diamond lock.
//
// Each phase photographs what a member sees and prints the facts behind it:
// the plan the server answered, whether the theme actually changed, and what
// the feedback form carries. Nothing here is reachable from a release build.
//
// The feedback send is off unless UAT_SEND_FEEDBACK=1: a drive that writes to
// the live feedback inbox on every run would fill it with test rows. With it
// on, the message is labelled as a UAT row and the drive prints what the
// worker answered.

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:quizspace_mobile/data/quizspace_repository.dart';
import 'package:quizspace_mobile/design/qs_tokens.dart';
import 'package:quizspace_mobile/design/theme_flip.dart';
import 'package:quizspace_mobile/design/theme_pref.dart';
import 'package:quizspace_mobile/main.dart' as app;
import 'package:quizspace_mobile/screens/support_screen.dart';
import 'package:quizspace_mobile/screens/whiteboard_screen.dart';
import 'package:quizspace_mobile/services/feedback_service.dart';
import 'uat_frames.dart';

const String _userEmail = String.fromEnvironment('UAT_EMAIL');
const String _userPassword = String.fromEnvironment('UAT_PASSWORD');
const bool _sendFeedback = bool.fromEnvironment('UAT_SEND_FEEDBACK');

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

Future<void> _wait(WidgetTester tester, {int seconds = 3}) async {
  final deadline = DateTime.now().add(Duration(seconds: seconds));
  while (DateTime.now().isBefore(deadline)) {
    await tester.pump(const Duration(milliseconds: 250));
  }
}

void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  uatIgnoreKnownFrameworkAssertions();
  binding.framePolicy = LiveTestWidgetsFlutterBindingFramePolicy.fullyLive;

  testWidgets('feedback sheet, theme cover, whiteboard lock', (tester) async {
    uatIgnoreKnownFrameworkAssertions();
    final report = <String>[];

    app.main();
    final opened = await uatOpenSignIn(tester, _pumpUntil);
    expect(opened, isTrue, reason: 'the app never reached the sign-in screen');

    expect(_userEmail.isNotEmpty && _userPassword.isNotEmpty, isTrue,
        reason: 'no credential reached the run: set UAT_EMAIL and UAT_PASSWORD');

    final repository = QuizSpaceRepository(
      supabaseUrl: const String.fromEnvironment('SUPABASE_URL'),
      supabaseAnonKey: const String.fromEnvironment('SUPABASE_ANON_KEY'),
    );
    await repository.signIn(email: _userEmail, password: _userPassword);
    debugPrint('ui-packs UAT: signed in as $_userEmail');

    await uatConvertSurface(binding);
    await tester.pump(const Duration(milliseconds: 600));

    // ---------------------------------------------------------------- theme
    // The flip: a sheet of the old paper covers the app, the theme commits
    // under it, and the sheet lifts. The mid-frame is the evidence that the
    // cover is real, not a cross-fade.
    try {
      final pref = ThemeScope.of(tester.element(find.byType(MaterialApp).first));
      final before = pref.mode;
      // The flip is a quarter second, which a screenshot cannot catch. The
      // cover is slowed for this drive only, so the frame shows it mid-flight
      // rather than the page it already finished revealing.
      final restore = ThemeFlipLayer.coverDuration;
      final restoreForce = ThemeFlipLayer.forceCover;
      ThemeFlipLayer.coverDuration = const Duration(milliseconds: 3000);
      // The emulator runs with system animations off, so the widget's own
      // reduce-motion rule would skip the cover and the frame would only ever
      // show the app after the flip.
      ThemeFlipLayer.forceCover = true;
      await uatShot(binding, '01-theme-before');
      final flip = pref.set(
          before == ThemeMode.dark ? ThemeMode.light : ThemeMode.dark);
      // A screenshot takes a few hundred milliseconds of its own, so the
      // cover is held long enough that the capture lands inside it rather
      // than after the flip.
      await tester.pump(const Duration(milliseconds: 1200));
      await uatShot(binding, '02-theme-cover-mid');
      await uatHoldFrame('theme-cover', hold: const Duration(seconds: 2));
      await tester.pump(const Duration(milliseconds: 900));
      await uatShot(binding, '03-theme-cover-full');
      await flip;
      ThemeFlipLayer.coverDuration = restore;
      ThemeFlipLayer.forceCover = restoreForce;
      await _wait(tester, seconds: 2);
      await tester.pump(const Duration(milliseconds: 500));
      await uatShot(binding, '04-theme-after');
      final after = pref.mode;
      // Read the theme from inside the app's own subtree: the context above
      // MaterialApp still carries the previous theme and reported light.
      final inside = Theme.of(tester.element(find.byType(Scaffold).first));
      report.add('theme: $before -> $after, screen brightness ${inside.brightness}');
      expect(after, isNot(before), reason: 'the theme never changed');
      // Back to where it started, so the rest of the drive photographs the
      // same sheet a member has.
      await pref.set(before);
      await _wait(tester, seconds: 1);
    } catch (error) {
      report.add('theme: FAILED — $error');
      fail('the theme flip failed: $error');
    }

    // ------------------------------------------------------------- feedback
    // Printed so a run says which host it posted to: the endpoint is a
    // build-time secret, and "the row did not arrive" is unanswerable without
    // knowing where it was sent.
    debugPrint('ui-packs UAT: feedback endpoint = '
        '${FeedbackService.workerUrl.replaceFirst(RegExp(r'/+$'), '')}/api/feedback');
    await tester.pumpWidget(MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: QsTheme.light(),
      home: const Scaffold(body: SupportScreen()),
    ));
    await tester.pump(const Duration(seconds: 2));
    final entry = find.text('قول لنا رأيك');
    final entryVisible = await _pumpUntil(tester, entry,
        timeout: const Duration(seconds: 20));
    expect(entryVisible, isTrue,
        reason: 'the support screen does not carry the feedback door');
    await uatShot(binding, '05-support-feedback-door');

    await tester.tap(entry.first);
    await _wait(tester, seconds: 2);
    await uatShot(binding, '06-feedback-sheet');

    // A suggestion, with words and a reply address, is the fullest form the
    // member can fill.
    await tester.tap(find.text('اقتراح').first);
    await tester.pump(const Duration(milliseconds: 400));
    final fields = find.byType(TextField);
    expect(fields.evaluate().length, greaterThanOrEqualTo(2),
        reason: 'the feedback sheet is missing its message or email field');
    await tester.enterText(fields.at(0), 'UAT: التجربة بتاعت الملاحظات شغالة من التطبيق.');
    await tester.enterText(fields.at(1), 'uat-feedback@example.com');
    await tester.pump(const Duration(milliseconds: 500));
    await uatShot(binding, '07-feedback-filled');

    if (_sendFeedback) {
      await tester.tap(find.byKey(const Key('qs-feedback-send')));
      await _wait(tester, seconds: 8);
      final arrived = find.text('وصلتنا').evaluate().isNotEmpty;
      report.add('feedback: sent, confirmation shown = $arrived');
      await uatShot(binding, '08-feedback-after-send');
    } else {
      report.add('feedback: form filled and photographed, send not pressed '
          '(set UAT_SEND_FEEDBACK=1 to post a labelled row)');
    }

    // ------------------------------------------------------------ whiteboard
    // The account the drives sign in with is not Gold or Diamond, so the
    // screen must come back locked — and the plan it read must be printed, so
    // the field can be checked against the web's own.
    //
    // The sheet is torn down first: pumping a second MaterialApp reuses the
    // Navigator, so the open sheet stayed on top of the next screen and the
    // whiteboard frame was half a feedback form.
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pumpWidget(MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: QsTheme.light(),
      home: Scaffold(
        body: WhiteboardScreen(repository: repository),
      ),
    ));
    final locked = await _pumpUntil(tester, find.text('السبورة الذكية للمشتركين'),
        timeout: const Duration(seconds: 40));
    await tester.pump(const Duration(seconds: 2));
    await uatShot(binding, '09-whiteboard-locked');
    await uatHoldFrame('whiteboard-locked');

    final status = await repository.loadMembershipStatus();
    report.add('whiteboard: locked view shown = $locked; server plan: '
        'is_premium=${status?.isPremium} plan_id=${status?.planId} '
        'plan_name=${status?.planName} is_lifetime=${status?.isLifetime} '
        'is_founder=${status?.isFounder} renewal=${status?.renewalDate} '
        'goldOrDiamond=${status?.hasGoldOrDiamondAccess}');
    expect(locked, isTrue,
        reason: 'a non-Gold account still got the open whiteboard');

    debugPrint('ui-packs UAT report:\n${report.join('\n')}');
  });
}
