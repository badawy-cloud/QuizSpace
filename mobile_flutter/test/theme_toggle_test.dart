import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quizspace_mobile/data/quizspace_repository.dart';
import 'package:quizspace_mobile/design/qs_tokens.dart';
import 'package:quizspace_mobile/design/theme_pref.dart';
import 'package:quizspace_mobile/screens/auth_screen.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// The app's own fonts. Without them the test draws with the square test font,
/// Arabic runs wider than the screen and the page overflows for the wrong
/// reason.
Future<void> _loadFonts() async {
  const families = <String, List<String>>{
    'QsAppFont': ['assets/fonts/QsApp-SemiBold.ttf', 'assets/fonts/QsApp-Heavy.ttf'],
    'Cairo': [
      'assets/fonts/Cairo-400.ttf',
      'assets/fonts/Cairo-600.ttf',
      'assets/fonts/Cairo-700.ttf',
      'assets/fonts/Cairo-800.ttf',
      'assets/fonts/Cairo-900.ttf',
    ],
  };
  for (final entry in families.entries) {
    final loader = FontLoader(entry.key);
    for (final path in entry.value) {
      loader.addFont(Future.value(ByteData.view(Uint8List.fromList(File(path).readAsBytesSync()).buffer)));
    }
    await loader.load();
  }
}

void main() {
  test('a new install starts light, and a remembered dark choice is read back', () async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final fresh = await ThemePref.load();
    expect(fresh.mode, ThemeMode.light, reason: 'a new install starts on the light sheet (owner, 2026-12-22)');

    SharedPreferences.setMockInitialValues(<String, Object>{'theme_mode': 'dark'});
    final remembered = await ThemePref.load();
    expect(remembered.mode, ThemeMode.dark);
  });

  test('the choice is written to the device, so it survives a launch', () async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final pref = await ThemePref.load();
    expect(pref.mode, ThemeMode.light);
    await pref.toggle();

    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString('theme_mode'), 'dark');

    // A second launch reads the same value back.
    final next = await ThemePref.load();
    expect(next.mode, ThemeMode.dark);
  });

  testWidgets('the toggle on the auth page switches the whole app, both ways', (tester) async {
    // A phone's surface: the page is a full screen, not the test default.
    await _loadFonts();
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 2.625;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final pref = await ThemePref.load();

    // The same wiring main.dart uses: one preference, one MaterialApp.
    await tester.pumpWidget(ThemeScope(
      notifier: pref,
      child: ListenableBuilder(
        listenable: pref,
        builder: (context, _) => MaterialApp(
          theme: QsTheme.light(),
          darkTheme: QsTheme.dark(),
          themeMode: pref.mode,
          home: AuthScreen(
            repository: QuizSpaceRepository(supabaseUrl: 'https://offline.invalid', supabaseAnonKey: 'offline'),
          ),
        ),
      ),
    ));
    await tester.pump(const Duration(milliseconds: 300));

    expect(pref.mode, ThemeMode.light);
    expect(find.byIcon(Icons.dark_mode_rounded), findsOneWidget, reason: 'light shows the moon that offers dark');

    await tester.tap(find.byIcon(Icons.dark_mode_rounded));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    expect(pref.mode, ThemeMode.dark);
    final authContext = tester.element(find.byType(AuthScreen));
    expect(Theme.of(authContext).brightness, Brightness.dark, reason: 'the screen itself is dark, not only the preference');
    expect(find.byIcon(Icons.light_mode_rounded), findsOneWidget, reason: 'dark shows the sun that offers light');

    await tester.tap(find.byIcon(Icons.light_mode_rounded));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    expect(pref.mode, ThemeMode.light);
    expect(Theme.of(tester.element(find.byType(AuthScreen))).brightness, Brightness.light);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString('theme_mode'), 'light');
  });
}
