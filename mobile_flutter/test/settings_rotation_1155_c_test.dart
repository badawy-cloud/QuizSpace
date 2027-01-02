// Settings rotation 11:55, part C (icon/theme/motion/support).
//
// The headline defect: a deferred automatic icon switch queued at
// launch was never cancelled by a manual pick, so it landed on top of
// the member's choice when the app left the screen. The rest cover
// the theme double-tap under the cover, malformed persisted values,
// the reduced-motion route fade, and feedback validation.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quizspace_mobile/design/qs_motion.dart';
import 'package:quizspace_mobile/design/theme_pref.dart';
import 'package:quizspace_mobile/screens/support_screen.dart';
import 'package:quizspace_mobile/services/app_icon_service.dart';
import 'package:quizspace_mobile/services/feedback_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

const MethodChannel _iconChannel = MethodChannel(AppIconService.channelName);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('app icon pending switch', () {
    late List<(String, String?)> calls;
    late String nativeVariant;

    setUp(() {
      calls = <(String, String?)>[];
      nativeVariant = 'default';
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(_iconChannel, (call) async {
        final variant =
            (call.arguments as Map?)?['variant'] as String?;
        calls.add((call.method, variant));
        switch (call.method) {
          case 'getCurrentIcon':
            return nativeVariant;
          case 'setIcon':
            nativeVariant = variant!;
            return true;
          case 'setAutoIcon':
            return true;
        }
        return null;
      });
    });

    tearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(_iconChannel, null);
    });

    test('a manual pick re-points a queued automatic switch at itself',
        () async {
      SharedPreferences.setMockInitialValues(<String, Object>{
        'app_icon_auto': true,
      });
      final service = AppIconService();
      // Launch queues the deferred winter switch...
      await service.applyAutoOnLaunch(today: DateTime(2026, 12, 15));
      expect(calls, contains(('setAutoIcon', 'winter')));
      // ...then the member picks summer by hand in the same session.
      expect(await service.selectManually(AppIconVariant.summer), isTrue);
      // The pending switch now holds summer, so leaving the screen
      // cannot resurrect winter over the manual choice.
      expect(calls.last, ('setAutoIcon', 'summer'));
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getBool('app_icon_auto'), isFalse);
    });

    test('turning automatic off re-points the queued switch at the '
        'icon already showing', () async {
      SharedPreferences.setMockInitialValues(<String, Object>{
        'app_icon_auto': true,
        'app_icon_pending': 'winter',
        'app_icon_variant': 'spring',
      });
      nativeVariant = 'spring';
      expect(await AppIconService().setAuto(false), isTrue);
      expect(calls, contains(('setAutoIcon', 'spring')));
      expect(calls.where((c) => c.$1 == 'setIcon'), isEmpty);
    });

    test('a manual pick with nothing queued asks for no deferred switch',
        () async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      expect(
          await AppIconService().selectManually(AppIconVariant.autumn),
          isTrue);
      expect(calls.where((c) => c.$1 == 'setAutoIcon'), isEmpty);
    });

    test('a string-stored auto-off is honoured, not read as on', () async {
      SharedPreferences.setMockInitialValues(<String, Object>{
        'app_icon_auto': 'false',
      });
      expect(await AppIconService().autoEnabled(), isFalse);
    });

    test('a wrong-typed remembered variant falls back, never throws',
        () async {
      SharedPreferences.setMockInitialValues(<String, Object>{
        'app_icon_variant': 42,
      });
      nativeVariant = 'not_a_variant';
      expect(await AppIconService().currentVariant(),
          AppIconVariant.defaultIcon);
    });
  });

  group('theme preference', () {
    test('stored values parse past case and padding', () {
      expect(ThemePref.parseStored(' Dark '), ThemeMode.dark);
      expect(ThemePref.parseStored('SYSTEM'), ThemeMode.system);
      expect(ThemePref.parseStored('nonsense'), ThemeMode.light);
      expect(ThemePref.parseStored(null), ThemeMode.light);
    });

    test('two moon taps under the cover flip twice, not once', () async {
      final pref = ThemePref.memory(ThemeMode.light);
      final gate = Completer<void>();
      pref.cover = (apply) async {
        await gate.future;
        await apply();
      };
      final first = pref.toggle();
      final second = pref.toggle();
      gate.complete();
      await Future.wait([first, second]);
      expect(pref.mode, ThemeMode.light);
    });

    test('a settings save supersedes a mode commit still under the cover',
        () async {
      final pref = ThemePref.memory(ThemeMode.light);
      final gate = Completer<void>();
      pref.cover = (apply) async {
        await gate.future;
        await apply();
      };
      final queued = pref.set(ThemeMode.dark);
      pref.preview(mode: ThemeMode.system);
      await pref.commitPreview();
      gate.complete();
      await queued;
      expect(pref.committedMode, ThemeMode.system);
    });
  });

  group('motion preference', () {
    test('stored values parse past case and padding', () {
      expect(QsMotionPref.parseStored(' Off '), QsMotionMode.off);
      expect(QsMotionPref.parseStored(7), QsMotionMode.auto);
      expect(QsMotionPref.parseStored(null), QsMotionMode.auto);
    });

    test('an unanswered processor count is not a weak device', () {
      expect(QsMotionPref.isWeakProcessorCount(0), isFalse);
      expect(QsMotionPref.isWeakProcessorCount(4), isTrue);
      expect(QsMotionPref.isWeakProcessorCount(8), isFalse);
    });

    test('the reduced route fade finishes inside 120ms of the route', () {
      // Entering: 120ms of the 280ms route is value 120/280.
      expect(qsReducedRouteOpacity(0, reversing: false), 0);
      expect(qsReducedRouteOpacity(120 / 280, reversing: false), 1);
      expect(qsReducedRouteOpacity(1, reversing: false), 1);
      // Leaving: 120ms of the 200ms exit is value 1 - 120/200.
      expect(qsReducedRouteOpacity(1, reversing: true), 1);
      expect(qsReducedRouteOpacity(1 - 120 / 200, reversing: true), 0);
      expect(qsReducedRouteOpacity(0, reversing: true), 0);
    });

    testWidgets('QsRise with a zero duration does not divide by zero',
        (tester) async {
      await tester.pumpWidget(const MaterialApp(
        home: QsRise(duration: Duration.zero, child: Text('تمام')),
      ));
      await tester.pump();
      expect(find.text('تمام'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });

  group('feedback validation', () {
    Future<Object?> submitError({required String message, String? email}) async {
      try {
        await const FeedbackService().submit(
          kind: FeedbackKind.problem,
          message: message,
          email: email,
          pageUrl: 'app:/support',
          pageTitle: 'الدعم',
        );
        return null;
      } on FeedbackException catch (error) {
        return error.message;
      }
    }

    test('malformed reply emails are refused before any send', () async {
      for (final bad in [
        'a@b@c.example',
        'a b@example.com',
        'a\tb@example.com',
        'a@example..com',
        '${'a' * 250}@example.com',
      ]) {
        expect(await submitError(message: 'مشكلة', email: bad),
            contains('الإيميل مش مظبوط'),
            reason: bad);
      }
    });

    test('emoji count as characters, matching the form counter', () async {
      // 1,500 emoji are 3,000 UTF-16 units: the old length check
      // refused this as over the 2,000 limit the counter showed as
      // satisfied. Whatever refuses it now, it is not the length.
      final error = await submitError(message: '😀' * 1500);
      expect(error, isNot(contains('طويلة')));
    });
  });

  testWidgets('a refused clipboard on the support page says so',
      (tester) async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') {
        throw PlatformException(code: 'denied');
      }
      return null;
    });
    addTearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform, null);
    });
    await tester.pumpWidget(const MaterialApp(
      home: Scaffold(
        body: Directionality(
          textDirection: TextDirection.rtl,
          child: SupportScreen(),
        ),
      ),
    ));
    await tester.pump();
    final copyButtons = find.byIcon(Icons.copy_rounded);
    expect(copyButtons, findsWidgets);
    await tester.ensureVisible(copyButtons.first);
    await tester.pumpAndSettle();
    await tester.tap(copyButtons.first);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('النسخ ما تمش. جرّب تاني.'), findsOneWidget);
  });
}
