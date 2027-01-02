// The hunt on screen: start, a caught word, a wrong word, the hint, the
// bar running out, and the end panel paying through both paths — with the
// claim refusing and the stars still landing. Deals are predicted with a
// replica dealer on the same seed, so taps place real letters.

import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quizspace_mobile/arcade/word_hunter_engine.dart';
import 'package:quizspace_mobile/data/quizspace_repository.dart';
import 'package:quizspace_mobile/design/qs_tokens.dart';
import 'package:quizspace_mobile/models/reward_models.dart';
import 'package:quizspace_mobile/screens/word_hunter_screen.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Stub extends QuizSpaceRepository {
  _Stub({this.claimThrows = false, this.progress})
      : super(
            supabaseUrl: 'https://offline.invalid', supabaseAnonKey: 'offline');

  final bool claimThrows;
  final GameProgress? progress;
  int claimCalls = 0;
  int? lastClaimScore;
  final List<({int level, int stars})> starsCalls = [];

  @override
  Future<GameProgress?> loadGameProgress(String game) async {
    expect(game, 'word_hunter');
    return progress;
  }

  @override
  Future<MiniGamePlay> claimMiniGamePlay({
    required String game,
    required int score,
    GameRunTicket? ticket,
  }) async {
    expect(game, 'word_hunter');
    claimCalls += 1;
    lastClaimScore = score;
    if (claimThrows) {
      throw const MobileSessionException('اللعبة غير معروفة.');
    }
    return const MiniGamePlay(
      ok: true,
      reason: null,
      coinsAwarded: 25,
      xpAwarded: 40,
      coins: 125,
      xp: 940,
      allowance: null,
    );
  }

  @override
  Future<Map<String, dynamic>> awardGameStars({
    required String game,
    required int level,
    required int stars,
    GameRunTicket? ticket,
  }) async {
    expect(game, 'word_hunter');
    starsCalls.add((level: level, stars: stars));
    return {'stars_awarded': stars, 'total_stars': 42};
  }
}

Widget _harness(_Stub stub, {int seed = 7}) {
  return MaterialApp(
    theme: QsTheme.light(),
    locale: const Locale('ar'),
    builder: (context, child) =>
        Directionality(textDirection: TextDirection.rtl, child: child!),
    home: Scaffold(
        body: SafeArea(child: WordHunterScreen(repository: stub, seed: seed))),
  );
}

Future<void> _pump(WidgetTester tester, _Stub stub, {int seed = 7}) async {
  tester.view.physicalSize = const Size(390 * 2, 844 * 2);
  tester.view.devicePixelRatio = 2;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(_harness(stub, seed: seed));
  await tester.pump(const Duration(milliseconds: 800));
}

Future<void> _start(WidgetTester tester) async {
  await tester.tap(find.text('ابدأ اللعب'));
  await tester.pump(const Duration(milliseconds: 150));
}

/// Tile ids that build [deal]'s word, in slot order.
List<int> _correctIds(WordHunterDeal deal) {
  final unused = [...deal.tiles];
  return [
    for (final rune in deal.entry.word.runes)
      unused
          .removeAt(
            unused.indexWhere((t) => t.letter == String.fromCharCode(rune)),
          )
          .id,
  ];
}

/// Tile ids that fill the slots with something that is not the word.
List<int> _wrongIds(WordHunterDeal deal) {
  final ids = _correctIds(deal);
  String built(List<int> order) =>
      order.map((id) => deal.tiles.firstWhere((t) => t.id == id).letter).join();
  for (var i = 0; i < ids.length; i++) {
    for (var j = i + 1; j < ids.length; j++) {
      final swapped = [...ids];
      final held = swapped[i];
      swapped[i] = swapped[j];
      swapped[j] = held;
      if (built(swapped) != deal.entry.word) return swapped;
    }
  }
  fail('no wrong arrangement for ${deal.entry.word}');
}

Future<void> _place(WidgetTester tester, List<int> tileIds) async {
  for (final id in tileIds) {
    await tester.tap(find.byKey(ValueKey('wh-tile-$id')));
    await tester.pump(const Duration(milliseconds: 40));
  }
}

void _expectNoDailyCopy(WidgetTester tester) {
  for (final banned in ['محاولات', 'النهارده', 'اليوم', 'يومي']) {
    expect(find.textContaining(banned), findsNothing,
        reason: 'level games never imply a daily limit: $banned');
  }
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  testWidgets('start screen: honest stats, hero button, no daily copy',
      (tester) async {
    SharedPreferences.setMockInitialValues({'qs_word_hunter_best': 850});
    final stub = _Stub(
      progress: const GameProgress(clearedLevels: 4, stars: 9, totalStars: 30),
    );
    await _pump(tester, stub);

    expect(find.text('صياد الكلمات'), findsWidgets);
    expect(find.textContaining('رتب الحروف المبعثرة'), findsOneWidget);
    expect(find.text('أفضل نتيجة'), findsOneWidget);
    expect(find.bySemanticsLabel('850'), findsOneWidget);
    expect(find.text('أعلى مستوى'), findsOneWidget);
    // The odometer's digit strip also renders '4' texts; the stat is there.
    expect(find.text('4'), findsWidgets);
    expect(find.text('ابدأ اللعب'), findsOneWidget);
    expect(find.text('العودة للردهة'), findsOneWidget);
    _expectNoDailyCopy(tester);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('start deals a word; catching it pays and deals the next',
      (tester) async {
    final stub = _Stub();
    final replica = WordHunterDealer(random: math.Random(7));
    final first = replica.deal(0);
    await _pump(tester, stub);
    await _start(tester);

    expect(find.text(first.entry.category), findsOneWidget);
    expect(find.textContaining('حللت 0 كلمة'), findsOneWidget);
    expect(find.bySemanticsLabel('القلوب المتبقية 3'), findsOneWidget);
    _expectNoDailyCopy(tester);

    await _place(tester, _correctIds(first));
    expect(find.textContaining('+'), findsWidgets,
        reason: 'the gain chip shows beside the category');
    await tester.pump(const Duration(milliseconds: 600));
    expect(find.textContaining('حللت 1 كلمة'), findsOneWidget);
    expect(find.bySemanticsLabel('القلوب المتبقية 3'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a wrong word shakes, costs a heart, resets the streak',
      (tester) async {
    final stub = _Stub();
    final replica = WordHunterDealer(random: math.Random(7));
    final first = replica.deal(0);
    await _pump(tester, stub);
    await _start(tester);

    await _place(tester, _wrongIds(first));
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.bySemanticsLabel('القلوب المتبقية 2'), findsOneWidget);
    expect(find.textContaining('حللت 0 كلمة'), findsOneWidget);
    expect(find.text('×1'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('hint stamps the first letter, floor zero; lift, shuffle, clear',
      (tester) async {
    final stub = _Stub();
    final replica = WordHunterDealer(random: math.Random(7));
    final first = replica.deal(0);
    await _pump(tester, stub);
    await _start(tester);

    // Place a tile, then lift it back out of its slot.
    await _place(tester, [first.tiles.first.id]);
    expect(find.bySemanticsLabel('خانة فاضية'),
        findsNWidgets(first.tiles.length - 1));
    await tester.tap(find.byKey(const ValueKey('wh-slot-0')));
    await tester.pump(const Duration(milliseconds: 60));
    expect(
        find.bySemanticsLabel('خانة فاضية'), findsNWidgets(first.tiles.length));

    // Hint at a zero score: first letter lands, score stays at zero.
    await tester.tap(find.byKey(const ValueKey('wh-hint')));
    await tester.pump(const Duration(milliseconds: 60));
    final firstLetter = String.fromCharCode(first.entry.word.runes.first);
    expect(find.bySemanticsLabel('حرف $firstLetter، اضغط للإرجاع'),
        findsOneWidget);
    expect(find.bySemanticsLabel('0'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('wh-shuffle')));
    await tester.pump(const Duration(milliseconds: 60));
    await tester.tap(find.byKey(const ValueKey('wh-clear')));
    await tester.pump(const Duration(milliseconds: 60));
    expect(
        find.bySemanticsLabel('خانة فاضية'), findsNWidgets(first.tiles.length));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('an empty bar costs a heart and deals again', (tester) async {
    final stub = _Stub();
    await _pump(tester, stub);
    await _start(tester);
    await tester.pump(const Duration(seconds: 31));
    expect(find.bySemanticsLabel('القلوب المتبقية 2'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets(
      'end panel: claim refuses, stars still attempted, play again re-settles',
      (tester) async {
    final stub = _Stub(claimThrows: true);
    final replica = WordHunterDealer(random: math.Random(7));
    final first = replica.deal(0);
    await _pump(tester, stub);
    await _start(tester);

    // Catch one word so the run earns a star, then miss three times.
    await _place(tester, _correctIds(first));
    await tester.pump(const Duration(milliseconds: 600));
    for (var miss = 0; miss < 3; miss++) {
      final deal = replica.deal(1);
      await _place(tester, _wrongIds(deal));
      await tester.pump(const Duration(milliseconds: 600));
    }
    await tester.pump(const Duration(milliseconds: 300));

    // First run on an empty best is a record, and the stamp says so.
    expect(find.text('رقم قياسي جديد'), findsOneWidget);
    expect(find.text('نتيجتك'), findsOneWidget);
    expect(
      find.text(
          'مكافأة العملات لسه بتتجهز على السيرفر، ونتيجتك ونجومك محفوظين.'),
      findsOneWidget,
    );
    expect(stub.claimCalls, 1);
    expect(stub.starsCalls, [(level: 1, stars: 1)],
        reason: 'stars are attempted even though the claim threw');
    _expectNoDailyCopy(tester);

    // Play again is a fresh run that settles again — rewards stay open.
    replica.reset();
    await tester.tap(find.byKey(const ValueKey('wh-again')));
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.bySemanticsLabel('القلوب المتبقية 3'), findsOneWidget);
    expect(find.textContaining('حللت 0 كلمة'), findsOneWidget);
    for (var miss = 0; miss < 3; miss++) {
      final deal = replica.deal(0);
      await _place(tester, _wrongIds(deal));
      await tester.pump(const Duration(milliseconds: 600));
    }
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('انتهى الصيد'), findsOneWidget);
    expect(stub.claimCalls, 2, reason: 'every run claims, no daily lockout');
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('end panel shows what the server paid', (tester) async {
    final stub = _Stub();
    final replica = WordHunterDealer(random: math.Random(7));
    await _pump(tester, stub);
    await _start(tester);
    for (var miss = 0; miss < 3; miss++) {
      final deal = replica.deal(0);
      await _place(tester, _wrongIds(deal));
      await tester.pump(const Duration(milliseconds: 600));
    }
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('عملات'), findsOneWidget);
    expect(find.text('خبرة'), findsOneWidget);
    expect(find.bySemanticsLabel('25'), findsOneWidget);
    expect(find.bySemanticsLabel('40'), findsOneWidget);
    expect(stub.claimCalls, 1);
    expect(stub.starsCalls, isEmpty, reason: 'no solved word, no stars');
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('back returns to the lobby', (tester) async {
    final stub = _Stub();
    tester.view.physicalSize = const Size(390 * 2, 844 * 2);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      MaterialApp(
        theme: QsTheme.light(),
        builder: (context, child) =>
            Directionality(textDirection: TextDirection.rtl, child: child!),
        home: Builder(
          builder: (context) => Scaffold(
            body: Center(
              child: ElevatedButton(
                onPressed: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => Scaffold(
                      body: SafeArea(
                        child: WordHunterScreen(repository: stub, seed: 7),
                      ),
                    ),
                  ),
                ),
                child: const Text('افتح اللعبة'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('افتح اللعبة'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('ابدأ اللعب'), findsOneWidget);
    await tester.tap(find.text('العودة للردهة'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('افتح اللعبة'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });
}
