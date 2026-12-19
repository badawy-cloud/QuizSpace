// «عجلة الحظ» room: start gate, server-first spin, peak-end panel.
//
// What is pinned: the slice order/labels are the server contract, the
// server is asked before the wheel turns and only once however the button
// is mashed, an already-claimed day and a failed ask both fail soft with
// the wheel unspun, a null spin never spins, and the once-only copy is
// honest on the start screen. The 4.8s spin is pumped, never settled.
import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quizspace_mobile/data/quizspace_repository.dart';
import 'package:quizspace_mobile/design/qs_game_widgets.dart';
import 'package:quizspace_mobile/design/qs_tokens.dart';
import 'package:quizspace_mobile/models/reward_models.dart';
import 'package:quizspace_mobile/screens/lucky_wheel_screen.dart';

Widget _harness(Widget child, {bool dark = false, bool reduced = false}) {
  return MediaQuery(
    data:
        MediaQueryData(size: const Size(390, 844), disableAnimations: reduced),
    child: MaterialApp(
      theme: dark ? QsTheme.dark() : QsTheme.light(),
      home: Directionality(
        textDirection: TextDirection.rtl,
        child: Scaffold(body: SafeArea(child: child)),
      ),
    ),
  );
}

Future<void> _pumpRoom(WidgetTester tester, Widget screen) async {
  tester.view.physicalSize = const Size(390, 844);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(screen);
  // Scramble title (650ms) and the staggered rise settle.
  await tester.pump(const Duration(milliseconds: 900));
}

Future<void> _start(WidgetTester tester) async {
  await tester.tap(find.text('ابدأ اللعب'));
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 700));
}

const _win = LuckyWheelResult(
  claimed: true,
  alreadyClaimed: false,
  segmentIndex: 2,
  prizeLabel: '+50 عملة',
  coinsAwarded: 50,
  pointsAwarded: 0,
  starsAwarded: 1,
);

void main() {
  setUpAll(_loadFonts);
  test('slice order and labels are the server contract', () {
    expect(
      [for (final slice in wheelSlices) slice.label],
      [
        '+10 عملات',
        '+25 XP',
        '+50 عملة',
        '+40 XP',
        '+100 XP',
        '+75 عملة',
        '+15 عملة',
        '+60 XP',
      ],
    );
  });

  testWidgets('start screen is honest about once a day, then the room opens',
      (tester) async {
    var calls = 0;
    await _pumpRoom(
      tester,
      _harness(LuckyWheelScreen(spin: () async {
        calls++;
        return _win;
      })),
    );

    expect(find.text('عجلة الحظ'), findsWidgets);
    expect(find.textContaining('لفة واحدة كل يوم'), findsWidgets);
    expect(find.text('مرة واحدة'), findsOneWidget);
    expect(find.text('نص الليل UTC'), findsOneWidget);
    expect(find.text('العودة للردهة'), findsOneWidget);
    expect(find.text('لف العجلة'), findsNothing,
        reason: 'the wheel waits behind the start gate');
    expect(calls, 0, reason: 'no server ask before the player starts');

    await _start(tester);
    expect(find.text('لف العجلة'), findsOneWidget);
    expect(find.text('العودة للردهة'), findsOneWidget);
    expect(calls, 0, reason: 'starting the room does not spend the spin');
    final button = tester.getSize(find.byType(QsGameButton).last);
    expect(button.height, greaterThanOrEqualTo(48));
  });

  testWidgets('spin asks the server, turns 4.8s, lands on its slice once',
      (tester) async {
    var calls = 0;
    await _pumpRoom(
      tester,
      _harness(LuckyWheelScreen(spin: () async {
        calls++;
        return _win;
      })),
    );
    await _start(tester);

    await tester.tap(find.text('لف العجلة'));
    await tester.pump();
    expect(calls, 1);
    expect(find.text('جايزة النهاردة'), findsNothing,
        reason: 'no prize panel while the wheel is still turning');

    await tester.pump(const Duration(milliseconds: 4900));
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('جايزة النهاردة'), findsOneWidget);
    expect(find.textContaining('وقفت على +50 عملة'), findsOneWidget);
    expect(find.bySemanticsLabel('عملات 50'), findsOneWidget);
    expect(find.bySemanticsLabel('نجوم 1'), findsOneWidget);
    expect(find.byType(QsPaperConfetti), findsOneWidget);
    expect(find.text('لفة تانية بكرة'), findsOneWidget);

    await tester.tap(find.text('لفة تانية بكرة'));
    await tester.pump(const Duration(milliseconds: 1800));
    expect(calls, 1, reason: 'the landed wheel never asks again');
    expect(tester.takeException(), isNull);
  });

  testWidgets('mashing the button while asking still asks once',
      (tester) async {
    var calls = 0;
    final gate = Completer<LuckyWheelResult>();
    await _pumpRoom(
      tester,
      _harness(LuckyWheelScreen(spin: () {
        calls++;
        return gate.future;
      })),
    );
    await _start(tester);

    await tester.tap(find.text('لف العجلة'));
    await tester.pump(const Duration(milliseconds: 100));
    await tester.tap(find.text('العجلة بتلف').last);
    await tester.pump(const Duration(milliseconds: 100));
    expect(calls, 1);

    gate.complete(_win);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 4900));
    await tester.pump(const Duration(milliseconds: 1800));
    expect(find.text('جايزة النهاردة'), findsOneWidget);
    expect(calls, 1);
  });

  testWidgets('already-claimed day fails soft and the wheel does not turn',
      (tester) async {
    await _pumpRoom(
      tester,
      _harness(LuckyWheelScreen(
        spin: () async => const LuckyWheelResult(
          claimed: false,
          alreadyClaimed: true,
          segmentIndex: 0,
          prizeLabel: null,
          coinsAwarded: 0,
          pointsAwarded: 0,
          starsAwarded: 0,
        ),
      )),
    );
    await _start(tester);

    await tester.tap(find.text('لف العجلة'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(
        find.text(
            'لفة النهاردة اتاخدت. العجلة بتلف مرة كل يوم من نص الليل UTC.'),
        findsOneWidget);
    expect(find.text('جايزة النهاردة'), findsNothing);
    expect(find.byType(QsPaperConfetti), findsNothing);
  });

  testWidgets('a failed ask shows its Arabic note and can be retried',
      (tester) async {
    var calls = 0;
    await _pumpRoom(
      tester,
      _harness(LuckyWheelScreen(spin: () async {
        calls++;
        if (calls == 1) {
          throw const MobileSessionException('يجب تسجيل الدخول أولًا.');
        }
        return _win;
      })),
    );
    await _start(tester);

    await tester.tap(find.text('لف العجلة'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('يجب تسجيل الدخول أولًا.'), findsOneWidget);
    expect(find.text('لف العجلة'), findsOneWidget);

    await tester.tap(find.text('لف العجلة'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 4900));
    await tester.pump(const Duration(milliseconds: 1800));
    expect(find.text('جايزة النهاردة'), findsOneWidget);
    expect(calls, 2);
  });

  testWidgets('null spin never spins', (tester) async {
    await _pumpRoom(tester, _harness(const LuckyWheelScreen()));
    await _start(tester);

    expect(find.text('هنفعّلها قريب'), findsOneWidget);
    await tester.tap(find.text('لف العجلة'));
    await tester.pump(const Duration(milliseconds: 600));
    expect(find.text('جايزة النهاردة'), findsNothing);
    expect(find.byType(QsPaperConfetti), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('reduced motion lands on the slice without the long turn',
      (tester) async {
    await _pumpRoom(
      tester,
      _harness(
        LuckyWheelScreen(spin: () async => _win),
        reduced: true,
      ),
    );
    await _start(tester);

    await tester.tap(find.text('لف العجلة'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('جايزة النهاردة'), findsOneWidget);
    expect(find.byType(QsPaperConfetti), findsOneWidget,
        reason: 'mounted, but the foundation paints nothing reduced');
  });
}

/// Real faces, so layout is judged at the widths the phone will see —
/// the fallback test font is far wider than the bundled Arabic.
Future<void> _loadFonts() async {
  Future<void> load(String family, List<String> files) async {
    final loader = FontLoader(family);
    for (final file in files) {
      loader.addFont(rootBundle.load(file));
    }
    await loader.load();
  }

  await load('QsGameBody', [
    'assets/fonts/IBMPlexSansArabic-Regular.ttf',
    'assets/fonts/IBMPlexSansArabic-Medium.ttf',
    'assets/fonts/IBMPlexSansArabic-SemiBold.ttf',
    'assets/fonts/IBMPlexSansArabic-Bold.ttf',
  ]);
  await load('QsGameDisplay', ['assets/fonts/BalooBhaijaan2.ttf']);
  await load('QsAppFont', [
    'assets/fonts/QsApp-SemiBold.ttf',
    'assets/fonts/QsApp-Heavy.ttf',
  ]);
  for (final path in [
    '/tmp/sdk/flutter/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf',
    '../../tools/flutter-3.35.3/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf',
  ]) {
    final icons = File(path);
    if (icons.existsSync()) {
      final loader = FontLoader('MaterialIcons')
        ..addFont(Future.value(ByteData.sublistView(icons.readAsBytesSync())));
      await loader.load();
      break;
    }
  }
}
