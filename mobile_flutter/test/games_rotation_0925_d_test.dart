// Games rotation 09:25 part D: صندوق الغموض is one-shot — an ambiguous
// or transient failure after the claim ask must not re-enable the open
// button this visit, a plain refusal stays retryable, a spent answer
// never celebrates, broken prize amounts never render garbage, and an
// account switch while the screen is open neither shows nor spends the
// other account's box.
import 'dart:async';
import 'dart:io';

import 'package:firebase_auth/firebase_auth.dart' show User;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quizspace_mobile/data/quizspace_repository.dart';
import 'package:quizspace_mobile/design/qs_game_widgets.dart';
import 'package:quizspace_mobile/design/qs_tokens.dart';
import 'package:quizspace_mobile/models/reward_models.dart';
import 'package:quizspace_mobile/screens/mystery_box_screen.dart';

class _FakeUser implements User {
  _FakeUser(this.uid);
  @override
  final String uid;
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Stub extends QuizSpaceRepository {
  _Stub(this._answer)
      : super(supabaseUrl: 'https://offline.invalid', supabaseAnonKey: 'x');

  final Future<DailyGiftResult> Function() _answer;
  int calls = 0;
  String? uid = 'uid-a';
  final StreamController<User?> auth = StreamController<User?>.broadcast();

  @override
  User? get currentUser => uid == null ? null : _FakeUser(uid!);

  @override
  Stream<User?> get authChanges => auth.stream;

  @override
  Future<DailyGiftResult> claimDailyGift() {
    calls++;
    return _answer();
  }

  void switchTo(String? next) {
    uid = next;
    auth.add(next == null ? null : _FakeUser(next));
  }
}

Widget _harness(Widget child) {
  return MediaQuery(
    data: const MediaQueryData(size: Size(390, 844)),
    child: MaterialApp(
      theme: QsTheme.light(),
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

Future<void> _open(WidgetTester tester) async {
  await tester.tap(find.text('افتح الصندوق'));
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 400));
}

void main() {
  setUpAll(_loadFonts);

  testWidgets('ambiguous timeout locks the box for this visit',
      (tester) async {
    final stub = _Stub(() async => throw const OfflineNetworkException(
        'timeout',
        ambiguous: true));
    await _pumpRoom(tester, _harness(MysteryBoxScreen(repository: stub)));
    await _start(tester);
    await _open(tester);

    expect(find.text('راجع رصيدك'), findsOneWidget);
    expect(find.textContaining('اخرج وادخل تاني'), findsOneWidget);
    expect(find.text('افتح الصندوق'), findsNothing);
    await tester.tap(find.text('راجع رصيدك'));
    await tester.pump(const Duration(milliseconds: 400));
    expect(stub.calls, 1, reason: 'the claim may already be paid');
    expect(tester.takeException(), isNull);
  });

  testWidgets('transient 5xx and unknown errors also lock this visit',
      (tester) async {
    for (final error in <Object>[
      const MobileSessionException('server', transient: true),
      StateError('boom'),
    ]) {
      final stub = _Stub(() async => throw error);
      await _pumpRoom(tester, _harness(MysteryBoxScreen(repository: stub)));
      await _start(tester);
      await _open(tester);
      expect(find.text('راجع رصيدك'), findsOneWidget, reason: '$error');
      await tester.tap(find.text('راجع رصيدك'));
      await tester.pump(const Duration(milliseconds: 200));
      expect(stub.calls, 1, reason: '$error');
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(milliseconds: 100));
    }
  });

  testWidgets('plain refusal and offline pre-check stay retryable',
      (tester) async {
    var attempts = 0;
    final stub = _Stub(() async {
      attempts++;
      if (attempts == 1) {
        throw const MobileSessionException('صندوق الغموض محتاج إنترنت.');
      }
      if (attempts == 2) {
        throw const OfflineNetworkException('offline');
      }
      return const DailyGiftResult(
          claimed: true, dayNumber: 1, streak: 1, points: 10, coins: 20);
    });
    await _pumpRoom(tester, _harness(MysteryBoxScreen(repository: stub)));
    await _start(tester);

    await _open(tester);
    expect(find.text('افتح الصندوق'), findsOneWidget);
    await _open(tester);
    expect(find.text('افتح الصندوق'), findsOneWidget,
        reason: 'never sent, never spent');
    await _open(tester);
    expect(find.text('صندوقك'), findsOneWidget);
    expect(stub.calls, 3);
    await tester.pump(const Duration(milliseconds: 1800));
  });

  testWidgets('spent answer with prize numbers never celebrates',
      (tester) async {
    final stub = _Stub(() async => const DailyGiftResult(
        claimed: false, dayNumber: 1, streak: 1, points: 10, coins: 20));
    await _pumpRoom(tester, _harness(MysteryBoxScreen(repository: stub)));
    await _start(tester);
    await _open(tester);

    expect(find.text('صندوقك'), findsNothing);
    expect(find.byType(QsPaperConfetti), findsNothing);
    expect(find.text('اتعملت خلاص'), findsOneWidget);
    await tester.tap(find.text('اتعملت خلاص'));
    await tester.pump(const Duration(milliseconds: 400));
    expect(stub.calls, 1);
  });

  testWidgets('negative amounts render as zero, never garbage',
      (tester) async {
    final stub = _Stub(() async => const DailyGiftResult(
        claimed: true, dayNumber: 1, streak: 1, points: 10, coins: -50));
    await _pumpRoom(tester, _harness(MysteryBoxScreen(repository: stub)));
    await _start(tester);
    await _open(tester);

    expect(find.bySemanticsLabel('عملات 0'), findsOneWidget);
    expect(find.bySemanticsLabel('خبرة 10'), findsOneWidget);
    expect(find.textContaining('-50'), findsNothing);
    expect(find.text('فتحت الصندوق: 0 عملة و10 خبرة.'), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 1800));
  });

  testWidgets('zero-amount claim is honest and does not celebrate',
      (tester) async {
    final stub = _Stub(() async => const DailyGiftResult(
        claimed: true, dayNumber: 0, streak: 0, points: 0, coins: 0));
    await _pumpRoom(tester, _harness(MysteryBoxScreen(repository: stub)));
    await _start(tester);
    await _open(tester);

    expect(find.textContaining('ما وصلش مبلغ جايزة'), findsOneWidget);
    expect(find.text('صندوقك'), findsNothing);
    expect(find.byType(QsPaperConfetti), findsNothing);
    expect(find.text('اتعملت خلاص'), findsOneWidget,
        reason: 'claimed is still spent, even at zero');
    await tester.tap(find.text('اتعملت خلاص'));
    await tester.pump(const Duration(milliseconds: 400));
    expect(stub.calls, 1);
  });

  testWidgets('account switch after a claim hides it and frees the new box',
      (tester) async {
    final stub = _Stub(() async => const DailyGiftResult(
        claimed: true, dayNumber: 1, streak: 1, points: 10, coins: 20));
    await _pumpRoom(tester, _harness(MysteryBoxScreen(repository: stub)));
    await _start(tester);
    await _open(tester);
    expect(find.text('صندوقك'), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 1800));

    stub.switchTo('uid-b');
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 700));
    expect(find.text('صندوقك'), findsNothing);
    expect(find.textContaining('فتحت الصندوق'), findsNothing);

    await _start(tester);
    expect(find.text('افتح الصندوق'), findsOneWidget,
        reason: "account B's own box is not spent by A");
    await _open(tester);
    expect(stub.calls, 2);
    expect(find.text('صندوقك'), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 1800));
  });

  testWidgets('account switch mid-claim discards the landing result',
      (tester) async {
    final gate = Completer<DailyGiftResult>();
    var first = true;
    final stub = _Stub(() {
      if (first) {
        first = false;
        return gate.future;
      }
      return Future.value(const DailyGiftResult(
          claimed: true, dayNumber: 1, streak: 1, points: 10, coins: 20));
    });
    await _pumpRoom(tester, _harness(MysteryBoxScreen(repository: stub)));
    await _start(tester);
    await tester.tap(find.text('افتح الصندوق'));
    await tester.pump(const Duration(milliseconds: 100));
    expect(stub.calls, 1);

    stub.switchTo('uid-b');
    await tester.pump();
    gate.complete(const DailyGiftResult(
        claimed: true, dayNumber: 1, streak: 1, points: 10, coins: 20));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 700));
    expect(find.text('صندوقك'), findsNothing,
        reason: "A's prize must not land on B's screen");
    expect(tester.takeException(), isNull);

    await _start(tester);
    await _open(tester);
    expect(stub.calls, 2, reason: 'B can still open its own box');
    expect(find.text('صندوقك'), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 1800));
  });

  testWidgets('dispose mid-await is safe', (tester) async {
    final gate = Completer<DailyGiftResult>();
    final stub = _Stub(() => gate.future);
    await _pumpRoom(tester, _harness(MysteryBoxScreen(repository: stub)));
    await _start(tester);
    await tester.tap(find.text('افتح الصندوق'));
    await tester.pump(const Duration(milliseconds: 100));

    await tester.pumpWidget(const SizedBox());
    gate.complete(const DailyGiftResult(
        claimed: true, dayNumber: 1, streak: 1, points: 10, coins: 20));
    await tester.pump(const Duration(milliseconds: 500));
    expect(tester.takeException(), isNull);
  });
}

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
