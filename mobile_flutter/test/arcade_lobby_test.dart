// Arcade lobby guards: card order, logos, start doors, the play-policy
// copy (level games unlimited, wheel/box once-only), honest progress and
// HUD (absent when unread, never a guessed zero), and refresh on return.

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quizspace_mobile/arcade/game_logos.dart';
import 'package:quizspace_mobile/arcade/secret_word_progress.dart';
import 'package:quizspace_mobile/data/quizspace_repository.dart';
import 'package:quizspace_mobile/design/qs_tokens.dart';
import 'package:quizspace_mobile/models/reward_models.dart';
import 'package:quizspace_mobile/screens/arcade_screen.dart';
import 'package:quizspace_mobile/screens/word_hunter_screen.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _titles = [
  'صياد الكلمات',
  'كلمة السر',
  'الكلمة الناقصة',
  'الذاكرة الفضائية',
  'تحدي التسلسل',
  'عجلة الحظ',
  'صندوق الغموض اليومي',
  'لوحة المتصدرين',
  'المتجر',
];

Widget _app(Widget home) => MaterialApp(
      theme: QsTheme.light(),
      locale: const Locale('ar'),
      builder: (context, child) =>
          Directionality(textDirection: TextDirection.rtl, child: child!),
      home: Scaffold(body: home),
    );

Future<List<String>> _pumpLobby(
  WidgetTester tester, {
  int? stars,
  int? coins,
  int? hunterBest,
  int? secretCleared,
  int? missingCleared,
  int? memoryCleared,
  int? sequenceCleared,
}) async {
  tester.view.physicalSize = const Size(390 * 2, 3600 * 2);
  tester.view.devicePixelRatio = 2;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  final opened = <String>[];
  void Function(BuildContext) record(String name) => (_) => opened.add(name);
  await tester.pumpWidget(_app(ArcadeView(
    stars: stars,
    coins: coins,
    hunterBest: hunterBest,
    secretCleared: secretCleared,
    missingCleared: missingCleared,
    memoryCleared: memoryCleared,
    sequenceCleared: sequenceCleared,
    onOpenWordHunter: record('hunter'),
    onOpenSecretWord: record('secret'),
    onOpenMissingLetters: record('missing'),
    onOpenMemory: record('memory'),
    onOpenSequence: record('sequence'),
    onOpenWheel: record('wheel'),
    onOpenMysteryBox: record('mystery'),
    onOpenLeaderboard: record('leaderboard'),
    onOpenStore: record('store'),
  )));
  await tester.pump(const Duration(milliseconds: 900));
  return opened;
}

List<String> _allText(WidgetTester tester) => [
      for (final widget in tester.widgetList<Text>(find.byType(Text)))
        if (widget.data != null) widget.data!,
    ];

void main() {
  testWidgets('nine cards in order, each with its logo and start door',
      (tester) async {
    await _pumpLobby(tester);

    var lastY = -1.0;
    for (final title in _titles) {
      expect(find.text(title), findsOneWidget, reason: title);
      final y = tester.getTopLeft(find.text(title)).dy;
      expect(y, greaterThan(lastY), reason: '$title below the previous card');
      lastY = y;
    }
    for (final logo in [
      QsWordHunterLogo,
      QsSecretWordLogo,
      QsMissingWordLogo,
      QsMemoryLogo,
      QsSequenceLogo,
      QsLuckyWheelLogo,
      QsMysteryBoxLogo,
      QsLeaderboardLogo,
    ]) {
      expect(find.byType(logo), findsOneWidget, reason: '$logo');
    }
    // Seven game doors say «ابدأ اللعب»; leaderboard and store name theirs.
    expect(find.text('ابدأ اللعب'), findsNWidgets(7));
    expect(find.text('افتح اللوحة'), findsOneWidget);
    expect(find.text('افتح المتجر'), findsOneWidget);
    // Every start door is a real target.
    for (final door in find.text('ابدأ اللعب').evaluate()) {
      expect(tester.getSize(find.byWidget(door.widget)).height,
          greaterThanOrEqualTo(20));
    }
  });

  testWidgets('start buttons and whole cards fire their callbacks',
      (tester) async {
    final opened = await _pumpLobby(tester);

    final doors = find.text('ابدأ اللعب');
    for (var i = 0; i < 7; i++) {
      await tester.tap(doors.at(i));
      await tester.pump(const Duration(milliseconds: 200));
    }
    await tester.tap(find.text('افتح اللوحة'));
    await tester.pump(const Duration(milliseconds: 200));
    await tester.tap(find.text('افتح المتجر'));
    await tester.pump(const Duration(milliseconds: 200));
    expect(opened, [
      'hunter',
      'secret',
      'missing',
      'memory',
      'sequence',
      'wheel',
      'mystery',
      'leaderboard',
      'store',
    ]);

    // The whole card is a door too, not just the button.
    await tester.tap(find.text('صياد الكلمات'));
    await tester.pump(const Duration(milliseconds: 200));
    expect(opened.last, 'hunter');
  });

  testWidgets(
      'level games carry no daily or attempts copy; once-only '
      'copy sits only on wheel, box and the footer', (tester) async {
    await _pumpLobby(tester,
        hunterBest: 120,
        secretCleared: 4,
        missingCleared: 2,
        memoryCleared: 1,
        sequenceCleared: 3);
    final texts = _allText(tester);
    final joined = texts.join('\n');
    expect(joined, isNot(contains('محاولات')));
    expect(joined, isNot(contains('9 نجوم')));
    expect(joined, isNot(contains('في اليوم من كل لعبة')));
    // Wheel card + mystery card + footer, nowhere else.
    expect(
        texts.where((text) => text.contains('مرة واحدة كل يوم')), hasLength(3));
    expect(joined, contains('ألعاب المستويات مفتوحة للعب والمكافآت طول الوقت'));
    expect(joined, contains('من نص الليل UTC'));
  });

  testWidgets('progress and HUD are absent when unread, honest when read',
      (tester) async {
    await _pumpLobby(tester);
    var joined = _allText(tester).join('\n');
    expect(joined, isNot(contains('وصلت للمستوى')));
    expect(joined, isNot(contains('أفضل نتيجة')));
    expect(joined, isNot(contains('خلصت')));
    expect(find.text('نجوم'), findsNothing, reason: 'no HUD without balance');
    expect(find.text('عملات'), findsNothing);

    await _pumpLobby(tester,
        stars: 12,
        coins: 340,
        hunterBest: 120,
        secretCleared: 4,
        missingCleared: 2,
        memoryCleared: 10,
        sequenceCleared: 3);
    joined = _allText(tester).join('\n');
    expect(joined, contains('أفضل نتيجة على جهازك: 120'));
    expect(joined, contains('خلصت 4 من 30 مرحلة'));
    expect(joined, contains('وصلت للمستوى 3 من 30'));
    expect(joined, contains('خلصت كل المستويات، واللعب لسه مفتوح'));
    expect(joined, contains('وصلت للمستوى 4 من 20'));
    expect(find.text('نجوم'), findsOneWidget);
    expect(find.text('عملات'), findsOneWidget);
  });

  testWidgets('returning from a pushed game refreshes the lobby',
      (tester) async {
    SharedPreferences.setMockInitialValues({'qs_word_hunter_best': 55});
    tester.view.physicalSize = const Size(390 * 2, 844 * 2);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final repository = _StubRepository();
    await tester.pumpWidget(_app(ArcadeScreen(repository: repository)));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump(const Duration(milliseconds: 700));
    expect(find.text('أفضل نتيجة على جهازك: 55'), findsOneWidget);
    final readsBefore = repository.balanceReads;
    expect(readsBefore, greaterThan(0));

    // Open the first game (visible without scrolling), then return.
    await tester.tap(find.text('ابدأ اللعب').first);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));
    expect(find.byType(WordHunterScreen), findsOneWidget);

    repository.stars = 99;
    final navigator =
        tester.state<NavigatorState>(find.byType(Navigator).first);
    navigator.pop();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump(const Duration(milliseconds: 700));
    expect(find.byType(WordHunterScreen), findsNothing);
    expect(repository.balanceReads, greaterThan(readsBefore),
        reason: 'balance re-read after return');
  });
}

class _StubRepository extends QuizSpaceRepository {
  _StubRepository()
      : super(supabaseUrl: 'https://offline.invalid', supabaseAnonKey: 'x');

  int stars = 7;
  int balanceReads = 0;

  @override
  Future<RewardBalance> loadRewardBalance() async {
    balanceReads++;
    return RewardBalance(stars: stars, coins: 40);
  }

  @override
  Future<SecretWordProgress?> loadSecretWordProgress() async =>
      const SecretWordProgress(cleared: {1: 3, 2: 2});

  @override
  Future<GameProgress?> loadGameProgress(String game) async => GameProgress(
        game: game,
        clearedLevels: 2,
        stars: 5,
        totalStars: 15,
      );
}
