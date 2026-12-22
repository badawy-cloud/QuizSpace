import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quizspace_mobile/design/qs_fonts.dart';
import 'package:quizspace_mobile/design/qs_motion.dart';
import 'package:quizspace_mobile/design/qs_tokens.dart';
import 'package:quizspace_mobile/design/theme_pref.dart';
import 'package:shared_preferences/shared_preferences.dart';

Widget _app(Widget child, {bool dark = false, bool reduced = false}) {
  return MaterialApp(
    theme: dark ? QsTheme.dark() : QsTheme.light(),
    home: Builder(
      builder: (context) {
        final body = Directionality(
          textDirection: TextDirection.rtl,
          child: Scaffold(body: child),
        );
        if (!reduced) return body;
        return MediaQuery(
          data: MediaQuery.of(context).copyWith(disableAnimations: true),
          child: body,
        );
      },
    ),
  );
}

double _contrast(Color a, Color b) {
  double luminance(Color c) {
    double channel(double v) => v <= 0.03928
        ? v / 12.92
        : math.pow((v + 0.055) / 1.055, 2.4).toDouble();
    return 0.2126 * channel(c.r) +
        0.7152 * channel(c.g) +
        0.0722 * channel(c.b);
  }

  final la = luminance(a);
  final lb = luminance(b);
  return (math.max(la, lb) + 0.05) / (math.min(la, lb) + 0.05);
}

void main() {
  group('tokens: paper, ink, brass', () {
    test('semantic roles carry the brief values in both themes', () {
      const light = QsTokens.light;
      expect(light.paper, const Color(0xFFFBF8F1));
      expect(light.paperRaised, const Color(0xFFFFFFFF));
      expect(light.ink, const Color(0xFF123B2F));
      expect(light.brass, const Color(0xFFA87F33));
      expect(light.brassBright, const Color(0xFFC9A24B));
      expect(light.brick, const Color(0xFFB3402A));
      expect(light.success, const Color(0xFF1E7A4F));
      expect(light.primaryFill, light.ink, reason: 'ink-filled in light');
      expect(light.onPrimary, light.paper);

      const dark = QsTokens.dark;
      expect(dark.paper, const Color(0xFF121714));
      expect(dark.paperRaised, const Color(0xFF1A211D));
      expect(dark.ink, const Color(0xFFF1E8D2));
      expect(dark.brass, const Color(0xFFD4AF5A));
      expect(dark.brassBright, const Color(0xFFE8C97E));
      expect(dark.brick, const Color(0xFFE07856));
      expect(dark.success, const Color(0xFF4CC38A));
      expect(dark.primaryFill, dark.brass, reason: 'brass-filled in dark');
      expect(dark.onPrimary, dark.paper);
    });

    test('petrol/coral/teal are retired; paperLifted carries the step', () {
      expect(QsTokens.light.paperLifted, QsTokens.light.paperDeep);
      expect(QsTokens.dark.paperLifted, const Color(0xFF232B26));
      for (final t in [QsTokens.light, QsTokens.dark]) {
        expect(t.paper, isNot(const Color(0xFF007472)));
        expect(t.primaryFill, isNot(const Color(0xFFEE8361)));
        expect(t.accent, isNot(const Color(0xFF2AC3BB)));
      }
    });

    test('readable pairs clear 4.5:1; brass is never small text on light paper',
        () {
      for (final t in [QsTokens.light, QsTokens.dark]) {
        expect(_contrast(t.ink, t.paper), greaterThan(4.5));
        expect(_contrast(t.inkSoft, t.paper), greaterThan(4.5));
        expect(_contrast(t.brick, t.paper), greaterThan(4.5));
        expect(_contrast(t.success, t.paper), greaterThan(4.5));
        expect(_contrast(t.onPrimary, t.primaryFill), greaterThan(4.5));
        expect(_contrast(t.accent, t.paper), greaterThan(4.5),
            reason: 'the accent role is the readable brass');
      }
      expect(
          _contrast(QsTokens.light.brass, QsTokens.light.paper), lessThan(4.5),
          reason: 'raw brass on light paper is accent-only, by design');
      expect(QsTokens.light.scrim.a, closeTo(0.32, 0.01));
      expect(QsTokens.dark.scrim.a, closeTo(0.65, 0.01));
    });

    test('card radius is stamped down to 20 and shadows are hard offsets', () {
      expect(QsRadius.card, 20);
      final shadow = QsTokens.light.hardShadow().single;
      expect(shadow.blurRadius, 0);
      expect(shadow.offset, const Offset(3, 3));
    });

    test(
        'heroes and numbers are display face, body stays app face, no tracking',
        () {
      const t = QsTokens.light;
      expect(QsType.hero(t).fontFamily, QsFont.displayFamily);
      expect(QsType.title(t).fontFamily, QsFont.displayFamily);
      expect(QsType.metric(t).fontFamily, QsFont.displayFamily);
      expect(QsType.body(t).fontFamily, QsFont.family);
      expect(QsType.cardTitle(t).fontFamily, QsFont.family);
      for (final style in [QsType.hero(t), QsType.body(t), QsType.micro(t)]) {
        expect(style.letterSpacing, isNull,
            reason: 'letter-spacing breaks Arabic joins');
      }
    });
  });

  group('one motion vocabulary', () {
    test('the token table matches the plan', () {
      expect(QsMotion.easeEnter, const Cubic(0.16, 1, 0.3, 1));
      expect(QsMotion.easeExit, const Cubic(0.7, 0, 0.84, 0));
      expect(QsMotion.easeTravel, const Cubic(0.65, 0, 0.35, 1));
      expect(QsMotion.springSnap.stiffness, 380);
      expect(QsMotion.springSnap.damping, 30);
      expect(QsMotion.springSoft.stiffness, 220);
      expect(QsMotion.springSoft.damping, 26);
      expect(QsMotion.press, const Duration(milliseconds: 120));
      expect(QsMotion.pressScale, 0.97);
      expect(QsMotion.rise, const Duration(milliseconds: 280));
      expect(QsMotion.route, const Duration(milliseconds: 280));
      expect(QsMotion.tabSwitch, const Duration(milliseconds: 220));
      expect(QsMotion.sheet, const Duration(milliseconds: 320));
      expect(QsMotion.sheetExit, const Duration(milliseconds: 200));
      expect(QsMotion.odometer, const Duration(milliseconds: 320));
      expect(QsMotion.scramble, const Duration(milliseconds: 650));
      expect(QsMotion.shake, const Duration(milliseconds: 300));
      expect(QsMotion.pop, const Duration(milliseconds: 260));
      expect(QsMotion.shimmerWait, const Duration(milliseconds: 300));
      expect(QsMotion.shimmerMinShown, const Duration(milliseconds: 500));
      expect(QsMotion.headerCollapseRange, 120);
    });

    test('stagger steps 35ms and caps the cascade at 210ms', () {
      expect(qsStaggerDelay(0), Duration.zero);
      expect(qsStaggerDelay(1), const Duration(milliseconds: 35));
      expect(qsStaggerDelay(6), const Duration(milliseconds: 210));
      expect(qsStaggerDelay(7), const Duration(milliseconds: 210));
      expect(qsStaggerDelay(40), const Duration(milliseconds: 210),
          reason: 'past 6 items arrive together');
    });
  });

  group('theme preference', () {
    test('new installs start light; stored choices still parse exactly',
        () async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      expect((await ThemePref.load()).mode, ThemeMode.light);

      SharedPreferences.setMockInitialValues(
          <String, Object>{'theme_mode': 'light'});
      expect((await ThemePref.load()).mode, ThemeMode.light);

      SharedPreferences.setMockInitialValues(
          <String, Object>{'theme_mode': 'dark'});
      expect((await ThemePref.load()).mode, ThemeMode.dark);

      SharedPreferences.setMockInitialValues(
          <String, Object>{'theme_mode': 'system'});
      expect((await ThemePref.load()).mode, ThemeMode.system);

      SharedPreferences.setMockInitialValues(
          <String, Object>{'theme_mode': 'nonsense'});
      expect((await ThemePref.load()).mode, ThemeMode.light,
          reason: 'an unrecognised value falls back to light, never crashes');
    });

    test('system choice is stored and read back', () async {
      SharedPreferences.setMockInitialValues(
          <String, Object>{'theme_mode': 'dark'});
      final pref = await ThemePref.load();
      await pref.set(ThemeMode.system);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString('theme_mode'), 'system');
      expect((await ThemePref.load()).mode, ThemeMode.system);
    });

    test('toggle from system lands opposite the platform brightness', () async {
      final onLightPhone = ThemePref.memory(ThemeMode.system);
      await onLightPhone.toggle(platformBrightness: Brightness.light);
      expect(onLightPhone.mode, ThemeMode.dark);

      final onDarkPhone = ThemePref.memory(ThemeMode.system);
      await onDarkPhone.toggle(platformBrightness: Brightness.dark);
      expect(onDarkPhone.mode, ThemeMode.light);
    });
  });

  group('shared motion widgets', () {
    testWidgets('QsPressable fires, announces as a button, pads hit area',
        (tester) async {
      var taps = 0;
      await tester.pumpWidget(_app(
        Center(
          child: QsPressable(
            onTap: () => taps++,
            semanticLabel: 'ابدأ',
            minHitSize: 44,
            child: const SizedBox(width: 20, height: 20),
          ),
        ),
      ));
      final size = tester.getSize(find.byType(QsPressable));
      expect(size.width, greaterThanOrEqualTo(44));
      expect(size.height, greaterThanOrEqualTo(44));
      await tester.tap(find.byType(QsPressable));
      await tester.pump(const Duration(milliseconds: 300));
      expect(taps, 1);
      final semantics = tester.getSemantics(find.byType(QsPressable));
      expect(semantics.label, 'ابدأ');
    });

    testWidgets('QsPressable squash settles back to rest after release',
        (tester) async {
      await tester.pumpWidget(_app(
        Center(
          child: QsPressable(
            onTap: () {},
            child: const SizedBox(width: 100, height: 50),
          ),
        ),
      ));
      final gesture =
          await tester.startGesture(tester.getCenter(find.byType(QsPressable)));
      await tester.pump(const Duration(milliseconds: 150));
      final pressed = tester.getSize(find.byType(SizedBox).first);
      expect(pressed.width, 100,
          reason: 'squash is a transform, layout never moves');
      await gesture.up();
      await tester.pump(const Duration(milliseconds: 600));
      expect(tester.takeException(), isNull);
    });

    testWidgets('QsRise lands visible; reduced motion shows it at once',
        (tester) async {
      await tester.pumpWidget(_app(const QsRise(index: 3, child: Text('وصل'))));
      await tester.pump(const Duration(milliseconds: 900));
      expect(find.text('وصل'), findsOneWidget);
      final opacity = tester.widget<Opacity>(
        find
            .ancestor(of: find.text('وصل'), matching: find.byType(Opacity))
            .first,
      );
      expect(opacity.opacity, 1);

      await tester.pumpWidget(
          _app(const QsRise(index: 3, child: Text('وصل')), reduced: true));
      await tester.pump();
      expect(find.text('وصل'), findsOneWidget);
      expect(
        find.ancestor(of: find.text('وصل'), matching: find.byType(Opacity)),
        findsNothing,
        reason: 'reduced motion has no entrance to wait for',
      );
    });

    testWidgets('QsRise survives its index changing in a reordered list',
        (tester) async {
      await tester.pumpWidget(_app(const QsRise(index: 0, child: Text('صف'))));
      await tester.pump(const Duration(milliseconds: 100));
      await tester.pumpWidget(_app(const QsRise(index: 5, child: Text('صف'))));
      await tester.pump(const Duration(milliseconds: 900));
      expect(find.text('صف'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('QsShimmer waits, then sweeps; reduced motion is static',
        (tester) async {
      await tester.pumpWidget(
          _app(const QsShimmer(child: SizedBox(width: 100, height: 20))));
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.byType(ShaderMask), findsNothing,
          reason: 'no flash on a fast load');
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.byType(ShaderMask), findsOneWidget);
      await tester.pumpWidget(const SizedBox());

      await tester.pumpWidget(_app(
        const QsShimmer(child: SizedBox(width: 100, height: 20)),
        reduced: true,
      ));
      await tester.pump(const Duration(milliseconds: 600));
      expect(find.byType(ShaderMask), findsNothing);
    });

    testWidgets(
        'QsShake and QsPop replay on trigger change, still when reduced',
        (tester) async {
      Widget build(int trigger, {bool reduced = false}) => _app(
            Column(children: [
              QsShake(trigger: trigger, child: const Text('غلط')),
              QsPop(trigger: trigger, child: const Text('صح')),
            ]),
            reduced: reduced,
          );
      await tester.pumpWidget(build(0));
      await tester.pumpWidget(build(1));
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.text('غلط'), findsOneWidget);
      expect(find.text('صح'), findsOneWidget);

      await tester.pumpWidget(build(2, reduced: true));
      await tester.pump(const Duration(milliseconds: 500));
      await tester.pump();
      expect(find.text('غلط'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('QsRoute pushes with the shared axis and pops back',
        (tester) async {
      await tester.pumpWidget(_app(
        Builder(
          builder: (context) => TextButton(
            onPressed: () => Navigator.of(context).push(
              QsRoute<void>(
                  builder: (_) => const Scaffold(body: Text('الصفحة التانية'))),
            ),
            child: const Text('افتح'),
          ),
        ),
      ));
      await tester.tap(find.text('افتح'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));
      expect(find.text('الصفحة التانية'), findsOneWidget);
      Navigator.of(tester.element(find.text('الصفحة التانية'))).pop();
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pump();
      expect(find.text('افتح'), findsOneWidget);
    });

    testWidgets('QsPaper paints the sheet in both themes', (tester) async {
      for (final dark in [false, true]) {
        await tester
            .pumpWidget(_app(const QsPaper(child: Text('ورقة')), dark: dark));
        await tester.pump();
        expect(find.text('ورقة'), findsOneWidget);
        expect(find.byType(CustomPaint), findsWidgets);
      }
    });
  });
}
