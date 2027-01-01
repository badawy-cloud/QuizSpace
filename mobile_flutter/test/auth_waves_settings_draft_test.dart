// Auth waves + settings draft: the orange/turquoise families morph
// between sign-in and sign-up, and appearance/notifications edit as a
// draft — live preview, nothing written until the review sheet saves,
// discard puts everything back.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:quizspace_mobile/data/quizspace_repository.dart';
import 'package:quizspace_mobile/design/qs_tokens.dart';
import 'package:quizspace_mobile/design/qs_widgets.dart';
import 'package:quizspace_mobile/design/theme_pref.dart';
import 'package:quizspace_mobile/screens/auth_screen.dart';
import 'package:quizspace_mobile/screens/settings_screen.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Stub extends QuizSpaceRepository {
  _Stub()
      : super(
            supabaseUrl: 'https://offline.invalid', supabaseAnonKey: 'offline');

  NotificationPreferences saved = const NotificationPreferences();
  var saveCalls = 0;

  /// What the account copy currently says; a test can move it between
  /// the screen's load and its save to play another device.
  NotificationPreferences loadValue = const NotificationPreferences(
      emailAlerts: true,
      rankUpdates: false,
      weeklyReports: true,
      pushEnabled: true);

  /// When set, the save waits on it, so a test can edit mid-save.
  Completer<void>? saveGate;
  var signOutFails = false;

  @override
  Future<NotificationPreferences> loadNotificationPreferences() async =>
      loadValue;

  @override
  Future<NotificationPreferences> saveNotificationPreferences(
      NotificationPreferences preferences) async {
    saveCalls++;
    await saveGate?.future;
    saved = preferences;
    return preferences;
  }

  @override
  Future<void> signOut() async {
    if (signOutFails) throw Exception('sign-out refused');
  }
}

void main() {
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

  Widget app({required Widget child, required ThemePref pref}) {
    return ThemeScope(
      notifier: pref,
      child: ListenableBuilder(
        listenable: pref,
        builder: (context, _) => MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: QsTheme.light(accent: pref.accent),
          darkTheme: QsTheme.dark(accent: pref.accent),
          themeMode: pref.mode,
          themeAnimationDuration: const Duration(milliseconds: 420),
          themeAnimationCurve: Curves.easeInOutCubic,
          home: Directionality(
            textDirection: TextDirection.rtl,
            child: child,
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
    await tester.pumpWidget(child);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 1000));
  }

  group('accent tokens', () {
    test('accent re-inks the brass roles, paper and ink stay', () {
      final orange = QsTokens.light.withAccent(QsAccent.orange);
      expect(orange.accentChoice, QsAccent.orange);
      expect(orange.accent, isNot(QsTokens.light.accent));
      expect(orange.brass, QsAccent.orange.swatch(isDark: false));
      expect(orange.paper, QsTokens.light.paper);
      expect(orange.ink, QsTokens.light.ink);
      expect(orange.game.brass, orange.brass);

      final turquoiseDark = QsTokens.dark.withAccent(QsAccent.turquoise);
      expect(
          turquoiseDark.primaryFill, QsAccent.turquoise.swatch(isDark: true));
      expect(turquoiseDark.paper, QsTokens.dark.paper);

      // Back to brass restores the house sheet exactly.
      final back = orange.withAccent(QsAccent.brass);
      expect(back.brass, QsTokens.light.brass);
      expect(back.accent, QsTokens.light.accent);
    });

    test('token lerp cross-fades instead of snapping', () {
      final mid = QsTokens.light.lerp(QsTokens.dark, 0.5);
      expect(mid.paper, isNot(QsTokens.light.paper));
      expect(mid.paper, isNot(QsTokens.dark.paper));
    });

    test('stored accent parses tolerantly', () {
      expect(QsAccentChoice.parseStored('orange'), QsAccent.orange);
      expect(QsAccentChoice.parseStored('turquoise'), QsAccent.turquoise);
      expect(QsAccentChoice.parseStored(null), QsAccent.brass);
      expect(QsAccentChoice.parseStored('chartreuse'), QsAccent.brass);
    });
  });

  group('theme pref draft', () {
    test('preview writes nothing, commit writes both keys', () async {
      final pref = await ThemePref.load();
      pref.preview(mode: ThemeMode.dark, accent: QsAccent.orange);
      expect(pref.mode, ThemeMode.dark);
      expect(pref.accent, QsAccent.orange);
      expect(pref.hasPreview, isTrue);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString('theme_mode'), isNull);
      expect(prefs.getString('theme_accent'), isNull);

      await pref.commitPreview();
      expect(pref.hasPreview, isFalse);
      expect(pref.committedMode, ThemeMode.dark);
      expect(prefs.getString('theme_mode'), 'dark');
      expect(prefs.getString('theme_accent'), 'orange');
    });

    test('discard and tapping back to the saved value clear the draft',
        () async {
      final pref = await ThemePref.load();
      pref.preview(mode: ThemeMode.dark);
      pref.discardPreview();
      expect(pref.mode, ThemeMode.light);
      expect(pref.hasPreview, isFalse);

      pref.preview(accent: QsAccent.turquoise);
      expect(pref.hasPreview, isTrue);
      pref.preview(accent: QsAccent.brass);
      expect(pref.hasPreview, isFalse,
          reason: 'the committed accent is not a change');
    });

    test('a committed set resolves only its half of the draft', () async {
      final pref = await ThemePref.load();
      pref.preview(mode: ThemeMode.dark, accent: QsAccent.orange);
      await pref.set(ThemeMode.light);
      expect(pref.mode, ThemeMode.light);
      expect(pref.accent, QsAccent.orange,
          reason: 'the accent preview survives a drawer theme commit');
      expect(pref.hasPreview, isTrue);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString('theme_mode'), 'light');
      expect(prefs.getString('theme_accent'), isNull);
    });
  });

  group('auth waves', () {
    testWidgets('sign-in rests orange, sign-up travels to turquoise',
        (tester) async {
      await pumpScreen(
        tester,
        app(
          pref: ThemePref.memory(ThemeMode.light),
          child: AuthScreen(repository: _Stub()),
        ),
      );
      QsAuthWaves waves() =>
          tester.widget<QsAuthWaves>(find.byKey(const Key('qs-auth-waves')));
      expect(waves().targetBlend, 0);
      expect(find.text('أهلاً'), findsOneWidget);

      await tester.tap(find.text('حساب جديد'));
      await tester.pump();
      expect(waves().targetBlend, 1);
      // Mid-travel the sheet is still whole, then it settles.
      await tester.pump(const Duration(milliseconds: 450));
      expect(tester.takeException(), isNull);
      await tester.pump(const Duration(milliseconds: 600));
      expect(find.text('ابدأ'), findsOneWidget);
      expect(find.text('إنشاء حساب'), findsOneWidget);

      await tester.tap(find.text('تسجيل الدخول').first);
      await tester.pump();
      expect(waves().targetBlend, 0);
      await tester.pump(const Duration(milliseconds: 1000));
      expect(tester.takeException(), isNull);
    });
  });

  group('settings draft', () {
    testWidgets('accent previews live and saves from the review sheet',
        (tester) async {
      SharedPreferences.setMockInitialValues({});
      final pref = await ThemePref.load();
      await pumpScreen(
        tester,
        app(
          pref: pref,
          child: Scaffold(body: SettingsScreen(repository: _Stub())),
        ),
      );

      await tester.tap(find.text('البرتقالي'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      expect(pref.accent, QsAccent.orange);
      expect(pref.committedAccent, QsAccent.brass);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString('theme_accent'), isNull);
      expect(find.text('تعديلات غير محفوظة'), findsOneWidget);
      expect(find.text('معاينة مباشرة'), findsOneWidget);

      await tester.tap(find.text('مراجعة'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      expect(find.text('مراجعة التعديلات'), findsOneWidget);
      expect(find.text('لون التمييز'), findsWidgets);

      await tester.tap(find.text('حفظ التعديلات'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      expect(pref.committedAccent, QsAccent.orange);
      expect(pref.hasPreview, isFalse);
      expect(prefs.getString('theme_accent'), 'orange');
    });

    testWidgets('discard puts the preview and the switches back',
        (tester) async {
      SharedPreferences.setMockInitialValues({});
      final pref = await ThemePref.load();
      final stub = _Stub();
      await pumpScreen(
        tester,
        app(
          pref: pref,
          child: Scaffold(body: SettingsScreen(repository: stub)),
        ),
      );

      await tester.tap(find.text('داكن'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      expect(pref.mode, ThemeMode.dark);

      await tester.scrollUntilVisible(find.text('تنبيهات البريد'), 240,
          scrollable: find.byType(Scrollable).first);
      await tester.pump(const Duration(milliseconds: 400));
      // scrollUntilVisible parks the row at the very top edge; pull the
      // sheet back so the row sits in open space, clear of the draft bar.
      await tester.drag(find.byType(Scrollable).first, const Offset(0, 340));
      await tester.pump(const Duration(milliseconds: 400));
      await tester.tap(find.text('تنبيهات البريد'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(stub.saveCalls, 0, reason: 'a switch flip is a draft, not a save');
      expect(find.text('اتغيّر'), findsOneWidget);

      await tester.tap(find.text('تجاهل'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 600));
      expect(pref.mode, ThemeMode.light);
      expect(pref.hasPreview, isFalse);
      expect(find.text('اتغيّر'), findsNothing);
      expect(stub.saveCalls, 0);
    });

    testWidgets('notification draft saves once, from the review sheet',
        (tester) async {
      final stub = _Stub();
      await pumpScreen(
        tester,
        app(
          pref: ThemePref.memory(ThemeMode.light),
          child: Scaffold(body: SettingsScreen(repository: stub)),
        ),
      );

      await tester.scrollUntilVisible(find.text('تنبيهات البريد'), 240,
          scrollable: find.byType(Scrollable).first);
      await tester.pump(const Duration(milliseconds: 400));
      // scrollUntilVisible parks the row at the very top edge; pull the
      // sheet back so the row sits in open space, clear of the draft bar.
      await tester.drag(find.byType(Scrollable).first, const Offset(0, 340));
      await tester.pump(const Duration(milliseconds: 400));
      await tester.tap(find.text('تنبيهات البريد'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(stub.saveCalls, 0);
      expect(find.byType(QsAnimatedSwitch), findsWidgets);

      await tester.tap(find.text('مراجعة'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      expect(find.text('مراجعة التعديلات'), findsOneWidget);
      expect(find.text('موقوف'), findsOneWidget);

      await tester.tap(find.text('حفظ التعديلات'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 600));
      expect(stub.saveCalls, 1);
      expect(stub.saved.emailAlerts, isFalse);
      expect(stub.saved.pushEnabled, isTrue);
      expect(find.text('اتغيّر'), findsNothing);
    });

    Future<void> flipEmailOffAndOpenReview(
        WidgetTester tester, _Stub stub) async {
      await tester.scrollUntilVisible(find.text('تنبيهات البريد'), 240,
          scrollable: find.byType(Scrollable).first);
      await tester.pump(const Duration(milliseconds: 400));
      await tester.drag(find.byType(Scrollable).first, const Offset(0, 340));
      await tester.pump(const Duration(milliseconds: 400));
      await tester.tap(find.text('تنبيهات البريد'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      await tester.tap(find.text('مراجعة'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      expect(find.text('مراجعة التعديلات'), findsOneWidget);
    }

    testWidgets('a switch flipped during the save stays a dirty draft',
        (tester) async {
      final stub = _Stub()..saveGate = Completer<void>();
      await pumpScreen(
        tester,
        app(
          pref: ThemePref.memory(ThemeMode.light),
          child: Scaffold(body: SettingsScreen(repository: stub)),
        ),
      );
      await flipEmailOffAndOpenReview(tester, stub);

      await tester.tap(find.text('حفظ التعديلات'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      expect(stub.saveCalls, 1, reason: 'the save is in flight, gated');

      // Flip rank updates on while the email save is still running.
      await tester.tap(find.text('تحديثات الترتيب'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));

      stub.saveGate!.complete();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 600));
      expect(stub.saved.emailAlerts, isFalse);
      expect(stub.saved.rankUpdates, isFalse,
          reason: 'the snapshot is what was reviewed and saved');
      expect(find.text('تعديلات غير محفوظة'), findsOneWidget,
          reason: 'the mid-save flip survives as an unsaved draft');
      expect(find.text('اتغيّر'), findsOneWidget);
    });

    testWidgets('saving keeps fields another device changed meanwhile',
        (tester) async {
      final stub = _Stub();
      await pumpScreen(
        tester,
        app(
          pref: ThemePref.memory(ThemeMode.light),
          child: Scaffold(body: SettingsScreen(repository: stub)),
        ),
      );
      await flipEmailOffAndOpenReview(tester, stub);
      // Another device turns rank updates on after this screen loaded
      // (rank was off in the draft, untouched by the member here).
      stub.loadValue = const NotificationPreferences(
          emailAlerts: true,
          rankUpdates: true,
          weeklyReports: true,
          pushEnabled: true);

      await tester.tap(find.text('حفظ التعديلات'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 600));
      expect(stub.saved.emailAlerts, isFalse,
          reason: 'the field changed here wins');
      expect(stub.saved.rankUpdates, isTrue,
          reason: 'the untouched field keeps the other device value');
    });

    testWidgets('a failed sign-out keeps the theme draft, dialog once',
        (tester) async {
      final stub = _Stub()..signOutFails = true;
      final pref = ThemePref.memory(ThemeMode.light);
      await pumpScreen(
        tester,
        app(
          pref: pref,
          child: Scaffold(body: SettingsScreen(repository: stub)),
        ),
      );

      await tester.tap(find.text('داكن'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      expect(pref.hasPreview, isTrue);

      await tester.scrollUntilVisible(find.text('تسجيل الخروج'), 300,
          scrollable: find.byType(Scrollable).first);
      await tester.pump(const Duration(milliseconds: 400));
      // Two taps in the same frame must not stack two dialogs.
      await tester.tap(find.text('تسجيل الخروج'));
      await tester.tap(find.text('تسجيل الخروج'), warnIfMissed: false);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      expect(find.byType(AlertDialog), findsOneWidget);

      await tester.tap(find.widgetWithText(FilledButton, 'تسجيل الخروج'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 600));
      expect(find.text('تعذر تسجيل الخروج دلوقتي. جرّب تاني.'),
          findsOneWidget);
      expect(pref.mode, ThemeMode.dark,
          reason: 'a failed sign-out must not eat the theme draft');
      expect(pref.hasPreview, isTrue);
    });
  });
}
