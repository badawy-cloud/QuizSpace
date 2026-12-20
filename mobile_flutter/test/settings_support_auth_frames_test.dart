// Settings / support / auth (Phase 3, Slice I): the theme selector bound
// to the same ThemePref as the drawer, the honest installed-version line,
// the FAQ accordion, plus capture frames at 390×844 and 360-wide, light
// and dark, settings at textScale 1.3.
//
// PNGs land in `$QS_SHOT_DIR` (default `/tmp/qs_slice_i`). Captures are a
// review harness, not pixel assertions — layout exceptions still fail.
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:quizspace_mobile/data/quizspace_repository.dart';
import 'package:quizspace_mobile/design/qs_fonts.dart';
import 'package:quizspace_mobile/design/qs_tokens.dart';
import 'package:quizspace_mobile/design/qs_widgets.dart';
import 'package:quizspace_mobile/design/theme_pref.dart';
import 'package:quizspace_mobile/screens/auth_screen.dart';
import 'package:quizspace_mobile/screens/settings_screen.dart';
import 'package:quizspace_mobile/screens/support_screen.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Stub extends QuizSpaceRepository {
  _Stub()
      : super(
            supabaseUrl: 'https://offline.invalid', supabaseAnonKey: 'offline');

  NotificationPreferences saved = const NotificationPreferences();

  @override
  Future<NotificationPreferences> loadNotificationPreferences() async =>
      const NotificationPreferences(
          emailAlerts: true,
          rankUpdates: false,
          weeklyReports: true,
          pushEnabled: true);

  @override
  Future<NotificationPreferences> saveNotificationPreferences(
      NotificationPreferences preferences) async {
    saved = preferences;
    return preferences;
  }

  @override
  Future<void> signOut() async {}
}

void main() {
  final outputDir =
      Directory(Platform.environment['QS_SHOT_DIR'] ?? '/tmp/qs_slice_i');

  setUpAll(() async {
    final families = <String, List<String>>{
      QsFont.family: [QsFont.semiBoldAsset, QsFont.heavyAsset],
      QsFont.displayFamily: [QsFont.displayAsset],
      QsFont.bodyFamily: [
        'assets/fonts/IBMPlexSansArabic-Regular.ttf',
        'assets/fonts/IBMPlexSansArabic-Medium.ttf',
        'assets/fonts/IBMPlexSansArabic-SemiBold.ttf',
        'assets/fonts/IBMPlexSansArabic-Bold.ttf',
      ],
    };
    for (final entry in families.entries) {
      final loader = FontLoader(entry.key);
      for (final path in entry.value) {
        loader.addFont(rootBundle.load(path));
      }
      await loader.load();
    }
    final flutterRoot = Platform.environment['FLUTTER_ROOT'];
    if (flutterRoot != null) {
      final iconFile = File(
        '$flutterRoot/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf',
      );
      if (iconFile.existsSync()) {
        final bytes = iconFile.readAsBytesSync();
        final icons = FontLoader('MaterialIcons')
          ..addFont(
            Future.value(ByteData.view(Uint8List.fromList(bytes).buffer)),
          );
        await icons.load();
      }
    }
    if (!outputDir.existsSync()) outputDir.createSync(recursive: true);
  });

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

  Widget app({
    required Widget child,
    required ThemePref pref,
    double textScale = 1,
  }) {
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
          home: Builder(
            builder: (context) => MediaQuery(
              data: MediaQuery.of(context).copyWith(
                textScaler: TextScaler.linear(textScale),
                padding: const EdgeInsets.only(top: 24, bottom: 24),
              ),
              child: Directionality(
                textDirection: TextDirection.rtl,
                child: child,
              ),
            ),
          ),
        ),
      ),
    );
  }

  Future<void> pumpScreen(WidgetTester tester, Widget child,
      {double width = 390, double height = 844}) async {
    tester.view.physicalSize = Size(width * 2, height * 2);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(RepaintBoundary(child: child));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 900));
    await tester.pump(const Duration(milliseconds: 400));
  }

  Future<void> capture(WidgetTester tester, String name) async {
    expect(tester.takeException(), isNull, reason: '$name layout');
    await tester.runAsync(() async {
      final boundary = tester.renderObject(find.byType(RepaintBoundary).first)
          as RenderRepaintBoundary;
      final image = await boundary.toImage(pixelRatio: 2);
      final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
      File('${outputDir.path}/$name.png')
          .writeAsBytesSync(bytes!.buffer.asUint8List());
      image.dispose();
    });
  }

  group('settings', () {
    test('version label is the installed version and build, plainly', () {
      expect(settingsVersionLabel('3.2.0', '3001234'),
          'إصدار التطبيق 3.2.0 (3001234)');
      expect(settingsVersionLabel('1.0.0', '1'), 'إصدار التطبيق 1.0.0 (1)');
    });

    testWidgets('theme selector previews live, saves on review, stays in sync',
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

      // A new install follows the system; the card says so and names what
      // the system is showing.
      expect(pref.mode, ThemeMode.system);
      expect(
          tester
              .widget<QsSegmentedTabs>(find.byType(QsSegmentedTabs))
              .selectedIndex,
          2);
      expect(find.textContaining('النظام دلوقتي'), findsOneWidget);

      await tester.tap(find.text('داكن'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      // The preview is live across the app but nothing is written yet:
      // the draft bar carries the save.
      expect(pref.mode, ThemeMode.dark);
      expect(pref.committedMode, ThemeMode.system);
      expect(pref.hasPreview, isTrue);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString('theme_mode'), isNull,
          reason: 'a preview writes nothing until the review saves');
      expect(Theme.of(tester.element(find.byType(SettingsScreen))).brightness,
          Brightness.dark);
      expect(find.text('تعديلات غير محفوظة'), findsOneWidget);

      await tester.tap(find.text('مراجعة'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      expect(find.text('مراجعة التعديلات'), findsOneWidget);
      await tester.tap(find.text('حفظ التعديلات'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      expect(pref.hasPreview, isFalse);
      expect(pref.committedMode, ThemeMode.dark);
      expect(prefs.getString('theme_mode'), 'dark',
          reason: 'the review save writes the same key the drawer writes');

      // The drawer footer binds the same pref: a change made there (here,
      // directly on the pref) moves this selector without a rebuild hack.
      await pref.set(ThemeMode.light);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(
          tester
              .widget<QsSegmentedTabs>(find.byType(QsSegmentedTabs))
              .selectedIndex,
          0);
      expect(prefs.getString('theme_mode'), 'light');
    });

    testWidgets('about card shows the installed version from PackageInfo',
        (tester) async {
      await pumpScreen(
        tester,
        app(
          pref: ThemePref.memory(ThemeMode.light),
          child: Scaffold(body: SettingsScreen(repository: _Stub())),
        ),
      );
      await tester.scrollUntilVisible(find.textContaining('إصدار التطبيق'), 200,
          scrollable: find.byType(Scrollable).first);
      await tester.pump(const Duration(milliseconds: 400));
      expect(
          find.textContaining('إصدار التطبيق 3.2.0 (3001234)'), findsOneWidget);
      expect(
          find.text('ده رقم النسخة المثبتة على جهازك دلوقتي.'), findsOneWidget);
    });
  });

  group('support', () {
    testWidgets('FAQ accordion opens one answer at a time', (tester) async {
      await pumpScreen(
        tester,
        app(
          pref: ThemePref.memory(ThemeMode.light),
          child: const Scaffold(body: SupportScreen()),
        ),
      );

      const firstQ = 'حسابي اتعمل على الموقع، أدخل بيه هنا إزاي؟';
      const secondQ = 'نسيت كلمة المرور، أعمل إيه؟';
      await tester.scrollUntilVisible(find.text(firstQ), 200,
          scrollable: find.byType(Scrollable).first);
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.textContaining('كلمة سر حساب الموقع'), findsNothing);

      await tester.tap(find.text(firstQ));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 600));
      expect(find.textContaining('كلمة سر حساب الموقع'), findsOneWidget);

      await tester.tap(find.text(secondQ));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 600));
      expect(find.textContaining('هنبعتلك رابط تعيين'), findsOneWidget);
      expect(find.textContaining('كلمة سر حساب الموقع'), findsNothing,
          reason: 'opening the second closes the first');

      await tester.tap(find.text(secondQ));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 600));
      expect(find.textContaining('هنبعتلك رابط تعيين'), findsNothing,
          reason: 'tapping the open question closes it');
    });

    testWidgets('channel values are bidi-isolated', (tester) async {
      await pumpScreen(
        tester,
        app(
          pref: ThemePref.memory(ThemeMode.light),
          child: const Scaffold(body: SupportScreen()),
        ),
      );
      final email = tester.widget<QsBidiText>(find
          .byWidgetPredicate(
              (w) => w is QsBidiText && w.text == 'youssefbadawy5002@gmail.com')
          .first);
      expect(email.isolate, isTrue);
      expect(find.text('الأسرع ردًا'), findsOneWidget);
    });
  });

  group('captures', () {
    for (final width in [390.0, 360.0]) {
      for (final dark in [false, true]) {
        final themeName = dark ? 'dark' : 'light';
        final widthName = width.toInt();

        testWidgets('settings $widthName $themeName', (tester) async {
          await pumpScreen(
            tester,
            app(
              pref: ThemePref.memory(dark ? ThemeMode.dark : ThemeMode.light),
              child: Scaffold(body: SettingsScreen(repository: _Stub())),
            ),
            width: width,
          );
          await capture(tester, 'settings-$widthName-$themeName');
        });

        testWidgets('support $widthName $themeName', (tester) async {
          await pumpScreen(
            tester,
            app(
              pref: ThemePref.memory(dark ? ThemeMode.dark : ThemeMode.light),
              child: const Scaffold(body: SupportScreen()),
            ),
            width: width,
          );
          await capture(tester, 'support-$widthName-$themeName');
        });

        testWidgets('auth $widthName $themeName', (tester) async {
          await pumpScreen(
            tester,
            app(
              pref: ThemePref.memory(dark ? ThemeMode.dark : ThemeMode.light),
              child: AuthScreen(repository: _Stub()),
            ),
            width: width,
          );
          await capture(tester, 'auth-$widthName-$themeName');
        });
      }
    }

    for (final dark in [false, true]) {
      testWidgets('settings 390 ${dark ? 'dark' : 'light'} textScale 1.3',
          (tester) async {
        await pumpScreen(
          tester,
          app(
            pref: ThemePref.memory(dark ? ThemeMode.dark : ThemeMode.light),
            textScale: 1.3,
            child: Scaffold(body: SettingsScreen(repository: _Stub())),
          ),
        );
        await capture(tester, 'settings-390-${dark ? 'dark' : 'light'}-text13');
      });
    }

    testWidgets('support FAQ open 390 light', (tester) async {
      await pumpScreen(
        tester,
        app(
          pref: ThemePref.memory(ThemeMode.light),
          child: const Scaffold(body: SupportScreen()),
        ),
      );
      const firstQ = 'حسابي اتعمل على الموقع، أدخل بيه هنا إزاي؟';
      await tester.scrollUntilVisible(find.text(firstQ), 200,
          scrollable: find.byType(Scrollable).first);
      await tester.pump(const Duration(milliseconds: 400));
      await tester.tap(find.text(firstQ));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 600));
      await capture(tester, 'support-faq-390-light');
    });

    testWidgets('auth sign-up 390 dark', (tester) async {
      await pumpScreen(
        tester,
        app(
          pref: ThemePref.memory(ThemeMode.dark),
          child: AuthScreen(repository: _Stub()),
        ),
      );
      await tester.tap(find.text('حساب جديد'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 600));
      await capture(tester, 'auth-signup-390-dark');
    });
  });
}
