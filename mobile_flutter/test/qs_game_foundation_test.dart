// The games foundation: paper/ink/brass tokens, the shared widgets every
// game room is built from, and the logo family.
//
// What is pinned here is behaviour a game screen will rely on without
// re-checking: contrast that holds in both themes, an odometer that lands
// on its value (and swaps at once under reduced motion), a start screen
// whose hero button works and never implies a daily limit for a level
// game, logos that render at lobby size in light and dark, and celebration
// pieces that respect reduced motion.

import 'dart:math' as math;
import 'dart:ui' show SemanticsAction;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quizspace_mobile/arcade/game_logos.dart';
import 'package:quizspace_mobile/design/qs_game_widgets.dart';
import 'package:quizspace_mobile/design/qs_tokens.dart';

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
  final hi = math.max(la, lb);
  final lo = math.min(la, lb);
  return (hi + 0.05) / (lo + 0.05);
}

Widget _harness(
  Widget child, {
  bool dark = false,
  bool reducedMotion = false,
  Size size = const Size(390, 844),
}) {
  return MediaQuery(
    data: MediaQueryData(size: size, disableAnimations: reducedMotion),
    child: MaterialApp(
      theme: dark ? QsTheme.dark() : QsTheme.light(),
      home: Directionality(
        textDirection: TextDirection.rtl,
        child: Scaffold(body: child),
      ),
    ),
  );
}

void main() {
  group('game tokens', () {
    test('ink and inkSoft read on paper in both themes', () {
      for (final g in [QsGameTokens.light, QsGameTokens.dark]) {
        expect(_contrast(g.ink, g.paper), greaterThan(7));
        expect(_contrast(g.inkSoft, g.paper), greaterThan(4.5));
        expect(_contrast(g.ink, g.paperRaised), greaterThan(7));
        expect(_contrast(g.brick, g.paper), greaterThan(4.5));
        expect(_contrast(g.success, g.paper), greaterThan(4.5));
        expect(_contrast(g.onPrimary, g.primaryFill), greaterThan(4.5));
      }
    });

    test('brass is an accent in light, readable in dark', () {
      // 3.2:1 on light paper: rims and large marks only, never body text.
      expect(_contrast(QsGameTokens.light.brass, QsGameTokens.light.paper),
          greaterThan(3));
      expect(_contrast(QsGameTokens.dark.brass, QsGameTokens.dark.paper),
          greaterThan(4.5));
    });

    test('the palettes ride inside QsTokens for both brightnesses', () {
      expect(QsTokens.light.game, same(QsGameTokens.light));
      expect(QsTokens.dark.game, same(QsGameTokens.dark));
      expect(QsGameTokens.light.hardShadow().single.blurRadius, 0,
          reason: 'letterpress shadow has no blur');
    });

    test('level games are unlimited, one-shot games are not', () {
      expect(QsGamePolicy.levelGames, QsGamePlayPolicy.unlimited);
      expect(QsGamePolicy.oneShotGames, QsGamePlayPolicy.onceOnly);
      expect(QsGamePolicy.levelGameRewardsDailyCapped, isFalse);
    });
  });

  group('odometer', () {
    testWidgets('lands on the new value after rolling', (tester) async {
      await tester.pumpWidget(_harness(const QsOdometer(value: 10)));
      await tester.pumpWidget(_harness(const QsOdometer(value: 125)));
      await tester.pump(const Duration(milliseconds: 700));
      expect(find.bySemanticsLabel('125'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('reduced motion swaps the value at once', (tester) async {
      await tester.pumpWidget(
        _harness(const QsOdometer(value: 42), reducedMotion: true),
      );
      expect(find.bySemanticsLabel('42'), findsOneWidget);
      await tester.pumpWidget(
        _harness(const QsOdometer(value: 7), reducedMotion: true),
      );
      await tester.pump();
      expect(find.bySemanticsLabel('7'), findsOneWidget);
    });

    testWidgets('a falling number still lands, negatives read as zero',
        (tester) async {
      await tester.pumpWidget(_harness(const QsOdometer(value: 90)));
      await tester.pumpWidget(_harness(const QsOdometer(value: 3)));
      await tester.pump(const Duration(milliseconds: 700));
      expect(find.bySemanticsLabel('3'), findsOneWidget);
      await tester.pumpWidget(_harness(const QsOdometer(value: -5)));
      expect(find.bySemanticsLabel('0'), findsOneWidget);
    });
  });

  group('scramble title', () {
    testWidgets('reduced motion shows the whole title immediately',
        (tester) async {
      await tester.pumpWidget(
        _harness(
          const QsScrambleTitle(text: 'صياد الكلمات'),
          reducedMotion: true,
        ),
      );
      await tester.pump();
      expect(find.text('صياد الكلمات'), findsOneWidget);
      expect(find.bySemanticsLabel('صياد الكلمات'), findsOneWidget);
    });

    testWidgets('settles on the whole title after decoding', (tester) async {
      await tester.pumpWidget(
        _harness(const QsScrambleTitle(text: 'الكلمة الناقصة')),
      );
      await tester.pump(const Duration(milliseconds: 800));
      expect(find.text('الكلمة الناقصة'), findsOneWidget);
      expect(find.bySemanticsLabel('الكلمة الناقصة'), findsOneWidget);
    });
  });

  group('start screen', () {
    testWidgets('hero button starts the game, stats are honest numbers',
        (tester) async {
      var starts = 0;
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(
        _harness(
          QsGameStartScreen(
            logo: const QsWordHunterLogo(size: 84),
            title: 'صياد الكلمات',
            howTo:
                'رتب الحروف المبعثرة وكون الكلمة من فئتها قبل ما الوقت يخلص.',
            stats: const [
              QsGameStartStat(
                  label: 'أفضل نتيجة', value: QsOdometer(value: 320)),
            ],
            onStart: () => starts++,
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 900));

      expect(find.text('ابدأ اللعب'), findsOneWidget);
      expect(find.text('أفضل نتيجة'), findsOneWidget);
      // No daily-limit copy anywhere on a level game's start screen.
      expect(find.textContaining('يوم'), findsNothing);
      expect(find.textContaining('محاولة'), findsNothing);
      // The hero is on screen at phone width, no scrolling needed.
      final button = tester.getRect(find.text('ابدأ اللعب'));
      expect(button.bottom, lessThan(844));
      expect(button.height, greaterThan(0));

      await tester.tap(find.text('ابدأ اللعب'));
      await tester.pump();
      expect(starts, 1);
    });

    testWidgets('start button is a labelled, enabled button in semantics',
        (tester) async {
      final handle = tester.ensureSemantics();
      await tester.pumpWidget(
        _harness(
          QsGameStartScreen(
            logo: const QsMissingWordLogo(size: 84),
            title: 'الكلمة الناقصة',
            howTo: 'اكمل الحرف الناقص وكمل الكلمة.',
            onStart: () {},
          ),
          reducedMotion: true,
        ),
      );
      await tester.pump();
      final node = tester.getSemantics(find.bySemanticsLabel('ابدأ اللعب'));
      expect(node.getSemanticsData().hasAction(SemanticsAction.tap), isTrue);
      handle.dispose();
    });
  });

  group('buttons and tiles', () {
    testWidgets('primary button is at least 48dp and fires once',
        (tester) async {
      var taps = 0;
      await tester.pumpWidget(
        _harness(
          Center(child: QsGameButton(label: 'العب', onPressed: () => taps++)),
        ),
      );
      final size = tester.getSize(find.byType(QsGameButton));
      expect(size.height, greaterThanOrEqualTo(48));
      await tester.tap(find.text('العب'));
      await tester.pump();
      expect(taps, 1);
    });

    testWidgets('disabled button does not fire', (tester) async {
      await tester.pumpWidget(
        _harness(
          const Center(child: QsGameButton(label: 'العب', onPressed: null)),
        ),
      );
      await tester.tap(find.text('العب'));
      await tester.pump();
      expect(tester.takeException(), isNull);
    });

    testWidgets('tile is a 48dp target and used tiles stop firing',
        (tester) async {
      var taps = 0;
      await tester.pumpWidget(
        _harness(
          Center(
            child: QsGameTile(
              semanticLabel: 'حرف ك',
              onTap: () => taps++,
              child: const Text('ك'),
            ),
          ),
        ),
      );
      final size = tester.getSize(find.byType(QsGameTile));
      expect(size.width, greaterThanOrEqualTo(48));
      expect(size.height, greaterThanOrEqualTo(48));
      await tester.tap(find.text('ك'));
      await tester.pump();
      expect(taps, 1);

      await tester.pumpWidget(
        _harness(
          Center(
            child: QsGameTile(
              used: true,
              onTap: () => taps++,
              child: const Text('ك'),
            ),
          ),
        ),
      );
      await tester.tap(find.text('ك'));
      await tester.pump();
      expect(taps, 1, reason: 'a used tile is out of play');
    });
  });

  group('logos', () {
    const logos = <Widget>[
      QsWordHunterLogo(size: 40),
      QsSecretWordLogo(size: 40),
      QsMemoryLogo(size: 40),
      QsLuckyWheelLogo(size: 40),
      QsMysteryBoxLogo(size: 40),
      QsMissingWordLogo(size: 40),
      QsSequenceLogo(size: 40),
      QsLeaderboardLogo(size: 40),
    ];

    for (final dark in [false, true]) {
      testWidgets('all eight render at 40dp, ${dark ? 'dark' : 'light'}',
          (tester) async {
        await tester.pumpWidget(
          _harness(
            const Wrap(children: logos),
            dark: dark,
          ),
        );
        await tester.pump();
        expect(tester.takeException(), isNull);
        for (final type in [
          QsWordHunterLogo,
          QsSecretWordLogo,
          QsMemoryLogo,
          QsLuckyWheelLogo,
          QsMysteryBoxLogo,
          QsMissingWordLogo,
          QsSequenceLogo,
          QsLeaderboardLogo,
        ]) {
          expect(tester.getSize(find.byType(type)), const Size(40, 40));
        }
      });
    }
  });

  group('celebration', () {
    testWidgets('stamp lands rotated, reduced motion already landed',
        (tester) async {
      await tester.pumpWidget(
        _harness(
          const Center(child: QsGameStamp(text: 'رقم قياسي جديد')),
          reducedMotion: true,
        ),
      );
      await tester.pump();
      expect(find.text('رقم قياسي جديد'), findsOneWidget);
      final angles = [
        for (final transform in tester.widgetList<Transform>(
          find.ancestor(
            of: find.text('رقم قياسي جديد'),
            matching: find.byType(Transform),
          ),
        ))
          math.atan2(
            transform.transform.storage[1],
            transform.transform.storage[0],
          ),
      ];
      // -4 degrees, the family's stamp tilt.
      expect(angles, contains(closeTo(-4 * math.pi / 180, 0.001)));
    });

    testWidgets('confetti paints, and reduced motion paints nothing',
        (tester) async {
      await tester.pumpWidget(
        _harness(
          const SizedBox(
            width: 300,
            height: 300,
            child: QsPaperConfetti(particleCount: 30),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 200));
      expect(
        find.descendant(
          of: find.byType(QsPaperConfetti),
          matching: find.byType(CustomPaint),
        ),
        findsOneWidget,
      );
      await tester.pump(const Duration(milliseconds: 1600));

      await tester.pumpWidget(
        _harness(
          const SizedBox(
            width: 300,
            height: 300,
            child: QsPaperConfetti(particleCount: 30),
          ),
          reducedMotion: true,
        ),
      );
      await tester.pump();
      expect(
        find.descendant(
          of: find.byType(QsPaperConfetti),
          matching: find.byType(CustomPaint),
        ),
        findsNothing,
      );
    });
  });
}
