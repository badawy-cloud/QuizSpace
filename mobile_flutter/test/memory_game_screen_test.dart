// «الذاكرة الفضائية» screen behaviour: the start screen gates the deal
// and the clock, the ladder opens from progress (server or device cache),
// matches build the combo and mismatches flip back and reset it, a clear
// pays coins and stars in independent tries exactly once, a timeout pays
// nothing, and no copy anywhere implies a daily attempt limit.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quizspace_mobile/arcade/arcade_engine.dart';
import 'package:quizspace_mobile/data/quizspace_repository.dart';
import 'package:quizspace_mobile/design/qs_tokens.dart';
import 'package:quizspace_mobile/models/reward_models.dart';
import 'package:quizspace_mobile/screens/memory_game_screen.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Stub extends QuizSpaceRepository {
  _Stub({
    this.progress,
    this.progressError,
    this.play,
    this.claimError,
    this.starsError,
  }) : super(
            supabaseUrl: 'https://offline.invalid', supabaseAnonKey: 'offline');

  final GameProgress? progress;
  final Object? progressError;
  final MiniGamePlay? play;
  final Object? claimError;
  final Object? starsError;

  int claimCalls = 0;
  final List<int> claimScores = [];
  final List<({String game, int level, int stars})> starAwards = [];

  @override
  Future<GameProgress?> loadGameProgress(String game) async {
    if (progressError != null) throw progressError!;
    return progress;
  }

  @override
  Future<MiniGamePlay> claimMiniGamePlay(
      {required String game, required int score, GameRunTicket? ticket}) async {
    claimCalls += 1;
    claimScores.add(score);
    if (claimError != null) throw claimError!;
    return play ??
        const MiniGamePlay(
          ok: true,
          reason: null,
          coinsAwarded: 40,
          xpAwarded: 64,
          coins: 140,
          xp: 964,
          allowance: null,
        );
  }

  @override
  Future<Map<String, dynamic>> awardGameStars(
      {required String game, required int level, required int stars, GameRunTicket? ticket}) async {
    starAwards.add((game: game, level: level, stars: stars));
    if (starsError != null) throw starsError!;
    return {'stars_awarded': stars, 'total_stars': 42};
  }
}

Widget _harness(
  _Stub stub, {
  int? seed,
  int? initialLevel,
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
        child: Scaffold(
          body: SafeArea(
            child: MemoryGameScreen(
              repository: stub,
              seed: seed,
              initialLevel: initialLevel,
            ),
          ),
        ),
      ),
    ),
  );
}

/// Pumps the start screen and lets the scramble and rises land. No clock
/// runs here: the deal has not happened yet.
Future<void> _pumpStart(
  WidgetTester tester,
  _Stub stub, {
  int? seed,
  int? initialLevel,
  bool dark = false,
  bool reducedMotion = false,
  Size size = const Size(390, 844),
}) async {
  // MediaQuery alone does not resize the surface; without this the board
  // lays out at the default 800x600 and half the cards sit off-screen.
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(_harness(
    stub,
    seed: seed,
    initialLevel: initialLevel,
    dark: dark,
    reducedMotion: reducedMotion,
    size: size,
  ));
  await tester.pump(const Duration(milliseconds: 900));
}

Future<void> _tapStart(WidgetTester tester) async {
  await tester.tap(find.text('ابدأ اللعب'));
  await tester.pump(const Duration(milliseconds: 750));
}

Future<void> _tapCard(WidgetTester tester, int index) async {
  await tester.tap(find.byKey(Key('memory-card-$index')));
  // One frame to start the flip, one past its end to land it: a single
  // long pump draws only the animation's first frame.
  await tester.pump(const Duration(milliseconds: 50));
  await tester.pump(const Duration(milliseconds: 450));
}

/// Board indices grouped by pair, in the order the screen dealt them
/// (the first deal uses the seed exactly).
List<List<int>> _pairIndices(int seed, int pairCount) {
  final deck = buildMemoryDeck(seed: seed, pairCount: pairCount);
  final byPair = <String, List<int>>{};
  for (var i = 0; i < deck.length; i++) {
    byPair.putIfAbsent(deck[i].pairId, () => []).add(i);
  }
  return byPair.values.toList();
}

Future<void> _winBoard(WidgetTester tester, int seed, int pairCount) async {
  for (final pair in _pairIndices(seed, pairCount)) {
    await _tapCard(tester, pair[0]);
    await _tapCard(tester, pair[1]);
  }
  await tester.pump(const Duration(milliseconds: 400));
}

/// Semantics labels as wired on the widgets. The semantics tree merges
/// some of these into their neighbours (the odometer into its HUD card),
/// which is right for a screen reader and wrong for counting here.
Finder _byLabel(String label) => find.byWidgetPredicate(
      (widget) => widget is Semantics && widget.properties.label == label,
    );

/// The unlimited ruling in copy form: nothing on screen may talk about
/// attempts, a day, or a limit.
void _expectNoDailyCopy(WidgetTester tester) {
  for (final text in tester.widgetList<Text>(find.byType(Text))) {
    final data = text.data ?? '';
    for (final banned in ['النهارده', 'اليوم', 'محاولات', 'محاولة', 'يومية']) {
      expect(data.contains(banned), isFalse,
          reason: 'daily-limit copy leaked: «$data»');
    }
  }
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  testWidgets('start screen gates the deal and the clock', (tester) async {
    await _pumpStart(tester, _Stub(), seed: 5);

    expect(find.text('الذاكرة الفضائية'), findsOneWidget);
    expect(find.text('ابدأ اللعب'), findsOneWidget);
    expect(find.text('المستوى 1: 6 أزواج في 45 ثانية'), findsOneWidget);
    expect(find.byKey(const Key('memory-card-0')), findsNothing,
        reason: 'nothing is dealt before the start button');
    expect(_byLabel('المستوى 2، مقفول'), findsOneWidget);

    // Time passing on the start screen starts nothing.
    await tester.pump(const Duration(seconds: 5));
    expect(find.byKey(const Key('memory-card-0')), findsNothing);
    expect(find.text('ابدأ اللعب'), findsOneWidget);

    // A locked rung cannot be selected.
    await tester.tap(find.byKey(const Key('memory-level-2')));
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.text('المستوى 1: 6 أزواج في 45 ثانية'), findsOneWidget);

    await _tapStart(tester);
    expect(find.byKey(const Key('memory-card-11')), findsOneWidget);
    expect(find.byKey(const Key('memory-card-12')), findsNothing);
    expect(_byLabel('الوقت 45'), findsOneWidget,
        reason: 'the clock starts at the level seconds, on the deal');

    await tester.pump(const Duration(seconds: 3));
    expect(_byLabel('الوقت 42'), findsOneWidget);
    _expectNoDailyCopy(tester);
    expect(tester.takeException(), isNull);
  });

  testWidgets('server progress opens the ladder at the next rung',
      (tester) async {
    final stub = _Stub(
      progress: const GameProgress(clearedLevels: 3, stars: 9, totalStars: 42),
    );
    await _pumpStart(tester, stub, seed: 5);

    expect(find.text('3 من 10'), findsOneWidget);
    expect(find.text('المستوى 4: 8 أزواج في 45 ثانية'), findsOneWidget,
        reason: 'the next uncleared level is preselected');
    expect(_byLabel('المستوى 3، خلصته'), findsOneWidget);
    expect(_byLabel('المستوى 5، مقفول'), findsOneWidget);

    // Cleared levels replay freely.
    await tester.tap(find.byKey(const Key('memory-level-2')));
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.text('المستوى 2: 6 أزواج في 40 ثانية'), findsOneWidget);

    await _tapStart(tester);
    expect(_byLabel('الوقت 40'), findsOneWidget);
    expect(find.text('المستوى 2 · طابقت 0 من 6'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('device cache opens the ladder when the server cannot',
      (tester) async {
    SharedPreferences.setMockInitialValues({'qs_cosmic_match_cleared': 2});
    final stub = _Stub(progressError: Exception('offline'));
    await _pumpStart(tester, stub, seed: 5);

    expect(find.text('2 من 10'), findsOneWidget);
    expect(find.text('المستوى 3: 8 أزواج في 50 ثانية'), findsOneWidget);
    expect(_byLabel('المستوى 4، مقفول'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('unknown progress shows no invented cleared count',
      (tester) async {
    final stub = _Stub(progressError: Exception('signed out'));
    await _pumpStart(tester, stub, seed: 5);

    expect(find.textContaining('من 10'), findsNothing);
    expect(find.text('المستوى 1: 6 أزواج في 45 ثانية'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('match builds the combo, mismatch flips back and resets it',
      (tester) async {
    const seed = 9;
    await _pumpStart(tester, _Stub(), seed: seed);
    await _tapStart(tester);
    final pairs = _pairIndices(seed, 6);

    // Mismatch first: both cards show, then flip back, combo stays 1.
    await _tapCard(tester, pairs[0][0]);
    await _tapCard(tester, pairs[1][0]);
    expect(find.text('مش زي بعض، الكومبو هيرجع ×1'), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 900));
    expect(_byLabel('ميدالية مقلوبة'), findsNWidgets(12));
    expect(_byLabel('الكومبو 1'), findsOneWidget);

    // Two matches in a row: combo climbs and the gain is announced.
    await _tapCard(tester, pairs[0][0]);
    await _tapCard(tester, pairs[0][1]);
    expect(
      find.textContaining(RegExp(r'مطابقة! \+\d+ نقطة، والكومبو بقى ×2')),
      findsOneWidget,
    );
    expect(_byLabel('الكومبو 2'), findsOneWidget);

    await _tapCard(tester, pairs[1][0]);
    await _tapCard(tester, pairs[1][1]);
    expect(_byLabel('الكومبو 3'), findsOneWidget);
    expect(find.text('المستوى 1 · طابقت 2 من 6'), findsOneWidget);
    expect(find.byIcon(Icons.check_rounded), findsNWidgets(4),
        reason: 'matched medallions actually show their stamped face');

    // A mismatch now resets the built combo after the flip-back.
    await _tapCard(tester, pairs[2][0]);
    await _tapCard(tester, pairs[3][0]);
    await tester.pump(const Duration(milliseconds: 900));
    expect(_byLabel('الكومبو 1'), findsOneWidget);
    expect(_byLabel('ميدالية مقلوبة'), findsNWidgets(8),
        reason: 'matched pairs stay face up');
    _expectNoDailyCopy(tester);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a clear pays once, stars land even when the claim fails',
      (tester) async {
    const seed = 4;
    final stub = _Stub(claimError: Exception('network'));
    await _pumpStart(tester, stub, seed: seed);
    await _tapStart(tester);
    await _winBoard(tester, seed, 6);

    expect(find.text('خلصت المستوى'), findsOneWidget);
    expect(stub.claimCalls, 1);
    expect(stub.starAwards, [(game: 'cosmic_match', level: 1, stars: 3)],
        reason: 'stars are recorded at the ladder level, flat three');
    expect(find.textContaining('تعذر تسجيل مكافأة العملات'), findsOneWidget);
    expect(find.text('+3 نجوم، رصيدك 42 نجمة'), findsOneWidget,
        reason: 'the split try blocks let the stars land');
    expect(find.text('المستوى اللي بعده'), findsOneWidget);
    _expectNoDailyCopy(tester);

    // Settled once: waiting does not pay again or time the board out.
    await tester.pump(const Duration(seconds: 3));
    expect(stub.claimCalls, 1);
    expect(stub.starAwards, hasLength(1));
    expect(find.text('خلصت المستوى'), findsOneWidget);

    // The clear is cached on the device and the next level deals.
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getInt('qs_cosmic_match_cleared'), 1);
    await tester.tap(find.text('المستوى اللي بعده'));
    await tester.pump(const Duration(milliseconds: 750));
    expect(find.text('المستوى 2 · طابقت 0 من 6'), findsOneWidget);
    expect(_byLabel('الوقت 40'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('server numbers show as returned; stars failing hides nothing',
      (tester) async {
    const seed = 6;
    final stub = _Stub(starsError: Exception('network'));
    await _pumpStart(tester, stub, seed: seed);
    await _tapStart(tester);
    await _winBoard(tester, seed, 6);

    expect(find.text('+40 عملة و+64 خبرة'), findsOneWidget,
        reason: 'coins and XP are the server response, not a local guess');
    expect(find.textContaining('تعذر تسجيل النجوم'), findsOneWidget);
    expect(stub.claimCalls, 1);
    expect(stub.starAwards, hasLength(1));
    _expectNoDailyCopy(tester);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a daily-limit refusal shape never reaches the copy',
      (tester) async {
    const seed = 8;
    final stub = _Stub(
      play: const MiniGamePlay(
        ok: false,
        reason: 'daily_limit',
        coinsAwarded: 0,
        xpAwarded: 0,
        coins: 100,
        xp: 900,
        allowance: null,
      ),
    );
    await _pumpStart(tester, stub, seed: seed);
    await _tapStart(tester);
    await _winBoard(tester, seed, 6);

    expect(
      find.text(
          'المكافأة ماتسجلتش المرة دي، بس اللعب مفتوح على طول وتقدر تحاول تاني.'),
      findsOneWidget,
    );
    expect(find.text('+3 نجوم، رصيدك 42 نجمة'), findsOneWidget);
    _expectNoDailyCopy(tester);
    expect(tester.takeException(), isNull);
  });

  testWidgets('timeout ends the board, pays nothing, retry redeals',
      (tester) async {
    final stub = _Stub();
    await _pumpStart(tester, stub, seed: 5, initialLevel: 2);
    await _tapStart(tester);
    expect(_byLabel('الوقت 40'), findsOneWidget);

    await tester.pump(const Duration(seconds: 41));
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('الوقت خلص'), findsWidgets);
    expect(find.text('حاول تاني'), findsOneWidget);
    expect(
      find.text('مفيش مكافأة في الجولة دي، بس تقدر تحاول تاني على طول.'),
      findsOneWidget,
    );
    expect(stub.claimCalls, 0);
    expect(stub.starAwards, isEmpty);
    _expectNoDailyCopy(tester);

    await tester.tap(find.text('حاول تاني'));
    await tester.pump(const Duration(milliseconds: 750));
    expect(find.byKey(const Key('memory-card-0')), findsOneWidget);
    expect(_byLabel('الوقت 40'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('reduced motion shows the title and faces at once',
      (tester) async {
    const seed = 9;
    await tester.pumpWidget(_harness(_Stub(), seed: seed, reducedMotion: true));
    await tester.pump();
    expect(find.text('الذاكرة الفضائية'), findsOneWidget);
    expect(find.text('ابدأ اللعب'), findsOneWidget);

    await tester.tap(find.text('ابدأ اللعب'));
    await tester.pump();
    final deck = buildMemoryDeck(seed: seed);
    await tester.tap(find.byKey(const Key('memory-card-0')));
    await tester.pump();
    expect(_byLabel(deck[0].label), findsOneWidget,
        reason: 'the flip swaps instantly under reduced motion');
    expect(tester.takeException(), isNull);
  });

  testWidgets('the twelve-pair board fits 360 wide with big targets',
      (tester) async {
    await _pumpStart(tester, _Stub(),
        seed: 5, initialLevel: 9, size: const Size(360, 800));
    await _tapStart(tester);

    expect(find.byKey(const Key('memory-card-23')), findsOneWidget);
    expect(find.text('المستوى 9 · طابقت 0 من 12'), findsOneWidget);
    for (final index in [0, 11, 23]) {
      final size = tester.getSize(find.byKey(Key('memory-card-$index')));
      expect(size.width, greaterThanOrEqualTo(48), reason: 'card $index');
      expect(size.height, greaterThanOrEqualTo(48), reason: 'card $index');
    }
    expect(tester.takeException(), isNull);
  });

  testWidgets('dark theme start and board lay out cleanly', (tester) async {
    await _pumpStart(tester, _Stub(), seed: 5, dark: true);
    expect(find.text('ابدأ اللعب'), findsOneWidget);
    await _tapStart(tester);
    expect(find.byKey(const Key('memory-card-0')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
