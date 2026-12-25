// Runs on a real Android emulator, against the real backend, from the debug
// APK the workflow builds. It answers the questions that matter on a phone:
// does the app open, does the Arabic sign-in screen render right to left, does
// anything crash, and (when an account is supplied) do the signed-in screens
// and their Arabic layout actually open.
//
// The account is optional. Without UAT_EMAIL and UAT_PASSWORD this stops at the
// sign-in screen and says so; nothing is created, changed or deleted on the
// site, and no credential ever lives in the repository.

import 'dart:io' show Platform;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:quizspace_mobile/data/quizspace_repository.dart';
import 'package:quizspace_mobile/design/qs_overlay.dart';
import 'package:quizspace_mobile/design/qs_tokens.dart';
import 'package:quizspace_mobile/design/qs_widgets.dart';
import 'package:quizspace_mobile/main.dart' as app;
import 'package:quizspace_mobile/models/quiz_models.dart';
import 'package:quizspace_mobile/screens/auth_screen.dart';
import 'package:quizspace_mobile/screens/native_app_shell.dart';
import 'package:quizspace_mobile/screens/quiz_solve_screen.dart';
import 'uat_frames.dart';

const String _uatEmail = String.fromEnvironment('UAT_EMAIL');
const String _uatPassword = String.fromEnvironment('UAT_PASSWORD');

/// Pumps until [finder] matches, or the deadline passes. The app animates
/// continuously, so pumpAndSettle would never return.
Future<bool> pumpUntil(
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

/// The frame harness: the same overlay treatment the app applies, so a captured
/// frame shows the status bar the way a phone shows it.
Widget frameApp({required Key key, required ThemeData theme, required Widget home}) {
  return MaterialApp(
    key: key,
    debugShowCheckedModeBanner: false,
    theme: theme,
    builder: (context, child) => AnnotatedRegion<SystemUiOverlayStyle>(
      value: QsOverlay.of(context),
      child: child ?? const SizedBox.shrink(),
    ),
    home: home,
  );
}

void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  uatIgnoreKnownFrameworkAssertions();
  binding.framePolicy = LiveTestWidgetsFlutterBindingFramePolicy.fullyLive;

  testWidgets('the app opens on the Arabic sign-in screen, right to left', (tester) async {
    uatIgnoreKnownFrameworkAssertions();
    // The sign-up page in both themes first, from the same screen the app uses.
    // The app ships light-only (main.dart pins ThemeMode.light), so the dark
    // frames are the same screen pumped in the dark theme, on the device.
    if (Platform.isAndroid) {
      // The app draws under the system bars from its first frame; the frame
      // harness has to be in the same mode or it captures a different phone.
      await QsOverlay.enableEdgeToEdge();
      await uatConvertSurface(binding);
      await tester.pump(const Duration(seconds: 1));
    }
    final repository = QuizSpaceRepository(
      supabaseUrl: const String.fromEnvironment('SUPABASE_URL'),
      supabaseAnonKey: const String.fromEnvironment('SUPABASE_ANON_KEY'),
    );
    for (final (theme, name) in [(QsTheme.light(), 'light'), (QsTheme.dark(), 'dark')]) {
      await tester.pumpWidget(frameApp(
        key: ValueKey('uat-$name'),
        theme: theme,
        home: AuthScreen(key: ValueKey('auth-$name'), repository: repository),
      ));
      await tester.pump(const Duration(milliseconds: 700));
      await uatShot(binding, '03-signin-$name');
      await tester.tap(find.text('حساب جديد'));
      await tester.pump(const Duration(milliseconds: 700));
      await uatShot(binding, '04-signup-$name');
      // The surface capture above has no system bars in it, so the bars are
      // photographed by the phone itself, from the host, while this frame is on
      // screen. Hold it long enough for the sampler to catch it more than once.
      debugPrint('UAT: holding the $name frame for the device capture');
      await Future<void>.delayed(const Duration(seconds: 6));
    }
    // One game screen, so the bar is seen over a screen that has its own
    // header rather than only over the sign-in field. The shell wraps its
    // routes in RTL, so the frame is wrapped the same way.
    const gameQuiz = QuizDetailModel(
      id: 'uat-frame',
      title: 'اختبار تجريبي',
      description: '',
      questions: [
        QuizQuestionModel(
          text: 'ما هي عاصمة مصر؟',
          options: ['القاهرة', 'الإسكندرية', 'أسوان', 'طنطا'],
          correctAnswer: 'القاهرة',
          correctIndex: 0,
        ),
      ],
      category: 'عام',
      timeLimit: 60,
      creatorName: 'Quiz Space',
      totalPlays: 0,
      averageRating: 0,
    );
    await tester.pumpWidget(frameApp(
      key: const ValueKey('uat-quiz'),
      theme: QsTheme.light(),
      home: Directionality(
        textDirection: TextDirection.rtl,
        child: QuizSolveView(
          quiz: gameQuiz,
          page: 0,
          answers: const <String?>[null],
          verdicts: const <int, bool>{},
          checking: const <int>{},
          remainingSeconds: 42,
          onSelect: (_) {},
          onNext: () async {},
          onPrevious: () {},
          onExit: () {},
        ),
      ),
    ));
    await tester.pump(const Duration(milliseconds: 700));
    await uatShot(binding, '05-quiz-light');
    // The signed-in shell opts out of the bottom SafeArea, so the bar over this
    // frame is the one that shows whether anything sits under the gesture pill.
    debugPrint('UAT: holding the game frame for the device capture');
    await Future<void>.delayed(const Duration(seconds: 6));
    debugPrint('UAT: captured the sign-up page in both themes, both tabs, and one game screen');

    app.main();

    final opened = await uatOpenSignIn(tester, pumpUntil);
    expect(
      opened,
      isTrue,
      reason: 'the app never reached the sign-in screen: it crashed or stayed on a loading screen',
    );

    // The surface was already converted to an image at the top of this test.
    // Converting it a second time throws "Surface already converted to an
    // image" and kills the run before any assertion, so the frame waits here
    // instead. The app animates continuously, so this waits a fixed frame
    // rather than pumpAndSettle, which would never return.
    await tester.pump(const Duration(seconds: 1));
    await uatShot(binding, '01-sign-in');

    // Arabic labels, not placeholders.
    expect(find.text('البريد الإلكتروني'), findsWidgets);
    expect(find.text('كلمة المرور'), findsWidgets);

    // Right to left, read from the widget tree instead of guessed from pixels.
    final emailField = find.byType(TextFormField).first;
    expect(emailField, findsOneWidget);
    expect(Directionality.of(tester.element(emailField)), TextDirection.rtl);

    if (_uatEmail.isEmpty || _uatPassword.isEmpty) {
      debugPrint('UAT: no UAT_EMAIL/UAT_PASSWORD secret supplied, so the signed-in screens were not opened.');
      return;
    }

    await tester.enterText(find.byType(TextFormField).at(0), _uatEmail);
    await tester.pump(const Duration(milliseconds: 400));
    await tester.enterText(find.byType(TextFormField).at(1), _uatPassword);
    await tester.pump(const Duration(milliseconds: 400));

    // The submit button is the app's own QsPrimaryButton, not a Material
    // FilledButton, and the segmented tab above it carries the same words: the
    // button is the last one in the sheet.
    final signInButton = find.widgetWithText(QsPrimaryButton, 'تسجيل الدخول');
    expect(signInButton, findsWidgets, reason: 'the sign-in button was not found on the sign-in screen');
    await tester.tap(signInButton.last);

    final signedIn = await pumpUntil(tester, find.byType(NativeAppShell), timeout: const Duration(seconds: 150));
    expect(signedIn, isTrue, reason: 'signing in did not reach the app shell');

    await tester.pump(const Duration(seconds: 4));
    await uatShot(binding, '02-home');

    // The shell paints right to left and the home tab is the Arabic home.
    expect(Directionality.of(tester.element(find.byType(NativeAppShell))), TextDirection.rtl);

    // The drawer is the app's navigation, the way the web's sidebar is. Open it
    // with the shell's own state so the test does not depend on an icon.
    Future<void> openDrawer() async {
      final scaffold = tester.state<ScaffoldState>(find.byType(Scaffold).first);
      scaffold.openDrawer();
      await tester.pump(const Duration(milliseconds: 800));
    }

    await openDrawer();
    await uatShot(binding, '03-drawer');

    const tabs = <String, String>{
      'استكشاف': '04-explore',
      'التصنيفات': '05-categories',
      'اختباراتي': '06-my-quizzes',
      'الملف': '07-profile',
    };
    for (final entry in tabs.entries) {
      final label = find.text(entry.key);
      if (label.evaluate().isEmpty) {
        debugPrint('UAT: drawer item "${entry.key}" was not in the drawer, skipped.');
        continue;
      }
      await tester.tap(label.first);
      await tester.pump(const Duration(seconds: 3));
      await uatShot(binding, entry.value);
      await openDrawer();
    }

    // Close the drawer so the run ends on a screen, not a menu.
    Navigator.of(tester.element(find.byType(NativeAppShell))).pop();
    await tester.pump(const Duration(milliseconds: 800));
  });
}
