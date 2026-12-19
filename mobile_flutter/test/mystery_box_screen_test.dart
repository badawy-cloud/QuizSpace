// «صندوق الغموض» room: start gate, cycle strip honesty, server claim.
//
// What is pinned: before the claim the strip is the cycle, not «يومك
// النهاردة», and no prize is printed; the claim asks the server once
// however the button is mashed and the panel shows the server's numbers;
// already-claimed and failed asks fail soft; the local table's drift
// warning still fires; previewDay/previewClaimed still render a claimed
// day for captures without touching the server.
import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quizspace_mobile/data/quizspace_repository.dart';
import 'package:quizspace_mobile/design/qs_game_widgets.dart';
import 'package:quizspace_mobile/design/qs_tokens.dart';
import 'package:quizspace_mobile/models/reward_models.dart';
import 'package:quizspace_mobile/screens/mystery_box_screen.dart';

class _Stub extends QuizSpaceRepository {
  _Stub(this._answer)
      : super(supabaseUrl: 'https://offline.invalid', supabaseAnonKey: 'x');

  final Future<DailyGiftResult> Function() _answer;
  int calls = 0;

  @override
  Future<DailyGiftResult> claimDailyGift() {
    calls++;
    return _answer();
  }
}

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
  await tester.pump(const Duration(milliseconds: 900));
}

Future<void> _start(WidgetTester tester) async {
  await tester.tap(find.text('ابدأ اللعب'));
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 700));
}

/// Lets the chest frames (12 × 45ms) and confetti (1.6s) finish.
Future<void> _settleCelebration(WidgetTester tester) async {
  await tester.pump(const Duration(milliseconds: 1800));
}

void main() {
  setUpAll(_loadFonts);
  test('the local table is the seven-day cycle the server pays', () {
    expect(mysteryBoxPoints, [10, 15, 20, 25, 35, 50, 100]);
    expect(mysteryBoxCoins, [20, 25, 35, 45, 60, 80, 150]);
  });

  testWidgets(
      'start is honest once-a-day; pre-claim strip is the cycle, not today',
      (tester) async {
    final stub = _Stub(() async => throw StateError('not asked yet'));
    await _pumpRoom(tester, _harness(MysteryBoxScreen(repository: stub)));

    expect(find.textContaining('صندوق واحد كل يوم'), findsWidgets);
    expect(find.text('مرة كل يوم'), findsOneWidget);
    expect(find.text('7 أيام'), findsOneWidget);
    expect(find.text('العودة للردهة'), findsOneWidget);
    expect(find.text('افتح الصندوق'), findsNothing);
    expect(stub.calls, 0);

    await _start(tester);
    expect(find.text('سلسلة السبع أيام'), findsOneWidget);
    expect(find.textContaining('بيبان بعد ما تفتح الصندوق'), findsOneWidget);
    expect(find.textContaining('يومك النهاردة'), findsNothing);
    expect(find.bySemanticsLabel('يوم 1: 20 عملة'), findsOneWidget);
    expect(find.bySemanticsLabel('يوم 7: 150 عملة'), findsOneWidget);
    expect(find.text('صندوق النهاردة'), findsNothing,
        reason: 'no prize stamp before the server pays');
    expect(find.text('افتح الصندوق'), findsOneWidget);
    expect(find.text('العودة للردهة'), findsOneWidget);
    expect(stub.calls, 0, reason: 'no pre-read spends or guesses the day');
    final button = tester.getSize(find.byType(QsGameButton).last);
    expect(button.height, greaterThanOrEqualTo(48));
  });

  testWidgets('open asks once and the panel shows the server numbers',
      (tester) async {
    final stub = _Stub(() async => const DailyGiftResult(
          claimed: true,
          dayNumber: 3,
          streak: 3,
          points: 20,
          coins: 35,
        ));
    await _pumpRoom(tester, _harness(MysteryBoxScreen(repository: stub)));
    await _start(tester);

    await tester.tap(find.text('افتح الصندوق'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(stub.calls, 1);
    expect(find.text('صندوق النهاردة'), findsOneWidget);
    expect(find.textContaining('يوم 3 من سبعة'), findsWidgets);
    expect(find.bySemanticsLabel('عملات 35'), findsOneWidget);
    expect(find.bySemanticsLabel('خبرة 20'), findsOneWidget);
    expect(find.text('فتحت صندوق النهاردة: 35 عملة و20 خبرة.'), findsOneWidget);
    expect(find.byType(QsPaperConfetti), findsOneWidget);
    expect(find.text('تعالى بكرة'), findsOneWidget);

    await tester.tap(find.text('تعالى بكرة'));
    await _settleCelebration(tester);
    expect(stub.calls, 1, reason: 'a claimed chest never asks again');
    expect(tester.takeException(), isNull);
  });

  testWidgets('mashing the button while claiming still asks once',
      (tester) async {
    final gate = Completer<DailyGiftResult>();
    final stub = _Stub(() => gate.future);
    await _pumpRoom(tester, _harness(MysteryBoxScreen(repository: stub)));
    await _start(tester);

    await tester.tap(find.text('افتح الصندوق'));
    await tester.pump(const Duration(milliseconds: 100));
    await tester.tap(find.text('الصندوق بيفتح').last);
    await tester.pump(const Duration(milliseconds: 100));
    expect(stub.calls, 1);

    gate.complete(const DailyGiftResult(
        claimed: true, dayNumber: 1, streak: 1, points: 10, coins: 20));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('صندوق النهاردة'), findsOneWidget);
    await _settleCelebration(tester);
    expect(stub.calls, 1);
  });

  testWidgets('already-claimed day fails soft with no prize panel',
      (tester) async {
    final stub = _Stub(() async => const DailyGiftResult(
          claimed: false,
          dayNumber: 2,
          streak: 2,
          points: 0,
          coins: 0,
        ));
    await _pumpRoom(tester, _harness(MysteryBoxScreen(repository: stub)));
    await _start(tester);

    await tester.tap(find.text('افتح الصندوق'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(
        find.text('صندوق النهاردة اتفتح قبل كده. ارجع بكرة للصندوق اللي بعده.'),
        findsOneWidget);
    expect(find.text('صندوق النهاردة'), findsNothing);
    expect(find.byType(QsPaperConfetti), findsNothing);
  });

  testWidgets('a failed ask shows its Arabic note and can be retried',
      (tester) async {
    var attempts = 0;
    final stub = _Stub(() async {
      attempts++;
      if (attempts == 1) {
        throw const MobileSessionException('يجب تسجيل الدخول أولًا.');
      }
      return const DailyGiftResult(
          claimed: true, dayNumber: 1, streak: 1, points: 10, coins: 20);
    });
    await _pumpRoom(tester, _harness(MysteryBoxScreen(repository: stub)));
    await _start(tester);

    await tester.tap(find.text('افتح الصندوق'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('يجب تسجيل الدخول أولًا.'), findsOneWidget);
    expect(find.text('افتح الصندوق'), findsOneWidget);

    await tester.tap(find.text('افتح الصندوق'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('صندوق النهاردة'), findsOneWidget);
    await _settleCelebration(tester);
    expect(stub.calls, 2);
  });

  testWidgets('server paying off-table still raises the drift warning',
      (tester) async {
    final stub = _Stub(() async => const DailyGiftResult(
          claimed: true,
          dayNumber: 2,
          streak: 2,
          points: 99,
          coins: 10,
        ));
    await _pumpRoom(tester, _harness(MysteryBoxScreen(repository: stub)));
    await _start(tester);

    await tester.tap(find.text('افتح الصندوق'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.textContaining('مش مطابقة للسيرفر'), findsOneWidget);
    // The panel still shows what the server actually paid.
    expect(find.bySemanticsLabel('عملات 10'), findsOneWidget);
    expect(find.bySemanticsLabel('خبرة 99'), findsOneWidget);
    await _settleCelebration(tester);
  });

  testWidgets('preview day renders claimed without touching the server',
      (tester) async {
    final stub = _Stub(() async => throw StateError('preview must not ask'));
    await _pumpRoom(
      tester,
      _harness(MysteryBoxScreen(
          repository: stub, previewDay: 7, previewClaimed: true)),
    );
    await _start(tester);

    expect(find.text('الصندوق اتفتح'), findsOneWidget);
    expect(find.textContaining('يوم 7 من سبعة'), findsWidgets);
    expect(find.bySemanticsLabel('عملات 150'), findsOneWidget);
    expect(find.bySemanticsLabel('خبرة 100'), findsOneWidget);
    expect(find.text('تعالى بكرة'), findsOneWidget);
    expect(stub.calls, 0);
    await _settleCelebration(tester);
  });

  testWidgets('reduced motion opens at once with no confetti painted',
      (tester) async {
    final stub = _Stub(() async => const DailyGiftResult(
          claimed: true,
          dayNumber: 1,
          streak: 1,
          points: 10,
          coins: 20,
        ));
    await _pumpRoom(
      tester,
      _harness(MysteryBoxScreen(repository: stub), reduced: true),
    );
    await _start(tester);

    await tester.tap(find.text('افتح الصندوق'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('صندوق النهاردة'), findsOneWidget);
    expect(
      find.descendant(
          of: find.byType(QsPaperConfetti), matching: find.byType(CustomPaint)),
      findsNothing,
    );
    await _settleCelebration(tester);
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
