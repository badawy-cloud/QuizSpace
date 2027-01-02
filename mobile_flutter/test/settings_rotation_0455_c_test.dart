import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quizspace_mobile/design/qs_motion.dart';
import 'package:quizspace_mobile/design/qs_tokens.dart';
import 'package:quizspace_mobile/design/theme_pref.dart';
import 'package:quizspace_mobile/services/permissions_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  tearDown(() async {
    SharedPreferences.setMockInitialValues({});
    await QsMotionPref.instance.setMode(QsMotionMode.auto);
  });

  group('motion pref', () {
    test('parseStored tolerates corrupt values', () {
      expect(QsMotionPref.parseStored('off'), QsMotionMode.off);
      expect(QsMotionPref.parseStored(true), QsMotionMode.auto);
      expect(QsMotionPref.parseStored(42), QsMotionMode.auto);
      expect(QsMotionPref.parseStored(null), QsMotionMode.auto);
      expect(QsMotionPref.parseStored('banana'), QsMotionMode.auto);
    });

    test('explicit modes override system and weak-device sensing', () {
      expect(
          qsReduceMotionFor(QsMotionMode.full,
              system: true, weakDevice: true),
          isFalse);
      expect(
          qsReduceMotionFor(QsMotionMode.reduced,
              system: false, weakDevice: false),
          isTrue);
      expect(
          qsReduceMotionFor(QsMotionMode.off,
              system: false, weakDevice: false),
          isTrue);
      expect(
          qsReduceMotionFor(QsMotionMode.auto,
              system: true, weakDevice: false),
          isTrue);
      expect(
          qsReduceMotionFor(QsMotionMode.auto,
              system: false, weakDevice: true),
          isTrue);
      expect(
          qsReduceMotionFor(QsMotionMode.auto,
              system: false, weakDevice: false),
          isFalse);
    });

    test('load with a wrong-typed stored value falls to auto, no throw',
        () async {
      SharedPreferences.setMockInitialValues({'qs_motion_mode': true});
      await QsMotionPref.instance.load();
      expect(QsMotionPref.instance.mode, QsMotionMode.auto);
    });

    test('load restores the stored mode and setMode persists it', () async {
      SharedPreferences.setMockInitialValues({'qs_motion_mode': 'reduced'});
      await QsMotionPref.instance.load();
      expect(QsMotionPref.instance.mode, QsMotionMode.reduced);
      expect(await QsMotionPref.instance.setMode(QsMotionMode.off), isTrue);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString('qs_motion_mode'), 'off');
    });

    test('rapid taps persist the last tap, not whichever write lands last',
        () async {
      SharedPreferences.setMockInitialValues({});
      final first = QsMotionPref.instance.setMode(QsMotionMode.reduced);
      final second = QsMotionPref.instance.setMode(QsMotionMode.full);
      final third = QsMotionPref.instance.setMode(QsMotionMode.off);
      await Future.wait([first, second, third]);
      final prefs = await SharedPreferences.getInstance();
      expect(QsMotionPref.instance.mode, QsMotionMode.off);
      expect(prefs.getString('qs_motion_mode'), 'off');
    });

    test('a slow load does not overwrite a choice made while it ran',
        () async {
      SharedPreferences.setMockInitialValues({'qs_motion_mode': 'full'});
      final loading = QsMotionPref.instance.load();
      final setting = QsMotionPref.instance.setMode(QsMotionMode.off);
      await Future.wait([loading, setting]);
      expect(QsMotionPref.instance.mode, QsMotionMode.off);
    });

    testWidgets('full mode is honoured under system reduce-motion',
        (tester) async {
      SharedPreferences.setMockInitialValues({});
      // Real async (the persist write) cannot complete in the widget
      // test's fake-async zone; run it outside.
      await tester
          .runAsync(() => QsMotionPref.instance.setMode(QsMotionMode.full));
      bool? reduced;
      await tester.pumpWidget(MediaQuery(
        data: const MediaQueryData(disableAnimations: true),
        child: Builder(builder: (context) {
          reduced = qsReduceMotion(context);
          return const SizedBox.shrink();
        }),
      ));
      expect(reduced, isFalse);
    });
  });

  group('theme pref', () {
    test('a corrupt mode key does not discard a valid accent or persistence',
        () async {
      SharedPreferences.setMockInitialValues(
          {'theme_mode': 42, 'theme_accent': 'orange'});
      final pref = await ThemePref.load();
      expect(pref.mode, ThemeMode.light);
      expect(pref.accent, QsAccent.orange);
      expect(pref.persists, isTrue);
      pref.preview(mode: ThemeMode.dark);
      expect(await pref.commitPreview(), isTrue);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString('theme_mode'), 'dark');
    });

    test('a corrupt accent key does not discard a valid mode', () async {
      SharedPreferences.setMockInitialValues(
          {'theme_mode': 'dark', 'theme_accent': false});
      final pref = await ThemePref.load();
      expect(pref.mode, ThemeMode.dark);
      expect(pref.accent, QsAccent.brass);
      expect(pref.persists, isTrue);
    });

    test('memory-only commit reports that nothing was written', () async {
      final pref = ThemePref.memory(ThemeMode.light);
      pref.preview(mode: ThemeMode.dark);
      expect(await pref.commitPreview(), isFalse);
      expect(pref.committedMode, ThemeMode.dark);
    });
  });

  group('notification prompted flag', () {
    const channel = MethodChannel('io.quizspace.mobile/permissions');
    var requests = 0;

    setUp(() {
      requests = 0;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
        if (call.method == 'request') {
          requests += 1;
          return true;
        }
        // isGranted: granted once the dialog has been answered yes.
        return requests > 0;
      });
    });

    tearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null);
    });

    test('a wrong-typed flag prompts instead of throwing', () async {
      SharedPreferences.setMockInitialValues(
          {'notification_permission_prompted_v1': 'yes'});
      final service = AppPermissionsService();
      expect(await service.requestNotificationsOnce(), isTrue);
      expect(requests, 1);
      // The prompt rewrote the flag as a real bool: no second dialog.
      expect(await service.requestNotificationsOnce(), isTrue);
      expect(requests, 1);
    });

    test('a wrong-typed flag does not break the sheet door', () async {
      SharedPreferences.setMockInitialValues(
          {'notification_permission_prompted_v1': 1});
      final service = AppPermissionsService();
      expect(await service.requestNotificationsFromSheet(), isTrue);
      expect(requests, 1);
    });
  });
}
