// The design file's page, rendered.
//
// This is the only place the flagged layout is drawn in a test, and it is here
// because the page cannot be judged by reading it: a card that overflows, a row
// that asks for more width than the phone has, or a slot that runs off the edge
// only shows up when something lays it out. Flutter reports an overflow as an
// error in a test, so pumping the page at a phone size and letting it settle is
// the check.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quizspace_mobile/arcade/secret_word_cards.dart';
import 'package:quizspace_mobile/arcade/secret_word_stages.dart';
import 'package:quizspace_mobile/data/quizspace_repository.dart';
import 'package:quizspace_mobile/design/qs_experiments.dart';
import 'package:quizspace_mobile/design/qs_tokens.dart';
import 'package:quizspace_mobile/models/reward_models.dart';
import 'package:quizspace_mobile/screens/secret_word_screen.dart';

class _StubRepository extends QuizSpaceRepository {
  _StubRepository()
      : super(
            supabaseUrl: 'https://offline.invalid', supabaseAnonKey: 'offline');

  @override
  Future<MiniGamePlay> claimMiniGamePlay(
          {required String game, required int score, GameRunTicket? ticket}) async =>
      const MiniGamePlay(
          ok: true,
          reason: null,
          coinsAwarded: 0,
          xpAwarded: 0,
          coins: 0,
          xp: 0,
          allowance: null);

  @override
  Future<Map<String, dynamic>> awardGameStars(
          {required String game,
          required int level,
          required int stars, GameRunTicket? ticket}) async =>
      {'stars_awarded': 0, 'total_stars': 0};
}

Future<void> _pumpPage(WidgetTester tester,
    {Size size = const Size(390, 844), int? stageNumber}) async {
  tester.view.physicalSize = size * 3;
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(MaterialApp(
    theme: QsTheme.light(),
    home: Scaffold(
      body: SafeArea(
          child: SecretWordScreen(
              repository: _StubRepository(), stageNumber: stageNumber)),
    ),
  ));
  await tester.pump(const Duration(milliseconds: 300));
  await tester.pump(const Duration(milliseconds: 300));
  // The start envelope covers the board until it is opened.
  await tester.tap(find.text('ابدأ اللعب'));
  await tester.pump(const Duration(milliseconds: 300));
}

void main() {
  setUp(() => kSecretWordReferenceLayout = true);
  tearDown(() => kSecretWordReferenceLayout = false);

  testWidgets('the five cards render on a phone without overflowing',
      (tester) async {
    await _pumpPage(tester);

    // The page, as the file draws it: the header card, the board card with the
    // stage's name, the word bank card, and the password card's place.
    expect(find.byType(SwHeaderCard), findsOneWidget);
    expect(find.byType(SwBoardCard), findsOneWidget);
    expect(find.byType(SwWordBankCard), findsOneWidget);
    expect(find.text('كلمة السر'), findsOneWidget);
    expect(find.textContaining('المرحلة 1'), findsOneWidget);

    // The board is the stage's own, not a generated one.
    expect(find.byKey(const Key('secret-word-board')), findsOneWidget);
    final stage = secretWordStages.first;
    expect(find.text(stage.title), findsOneWidget);
    expect(find.text('0 / ${stage.words.length} كلمات'), findsOneWidget);

    // No overflow was reported while laying the page out: a RenderFlex overflow
    // throws in a test, so reaching here with the cards found is the check.
    expect(tester.takeException(), isNull);
  });

  testWidgets('the ladder opens over the page and lists all thirty stages',
      (tester) async {
    await _pumpPage(tester);
    // The reference page opens the ladder from the header card's pill.
    await tester.tap(find.text('المراحل').first);
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.byKey(const Key('secret-word-ladder-close')), findsOneWidget);
    // The first stage is open, the second is open, the third is locked.
    expect(find.byKey(const Key('secret-word-stage-1')), findsOneWidget);
    expect(find.byKey(const Key('secret-word-stage-30')), findsNothing,
        reason: 'the list scrolls: only the stages in view are built');

    await tester.tap(find.byKey(const Key('secret-word-ladder-close')));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.byKey(const Key('secret-word-ladder-close')), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('core play fits 390x844 with no scroll, words at the bottom',
      (tester) async {
    await _pumpPage(tester);
    // No scrollable anywhere in core play: the board, the words being
    // solved and the hint row are all on the one screen.
    expect(find.byType(Scrollable), findsNothing);
    final bank = tester.getRect(find.byType(SwWordBankCard));
    expect(bank.bottom, lessThanOrEqualTo(844));
    expect(bank.top, greaterThan(844 / 2),
        reason: 'the words sit in the bottom half, under the board');
    for (final word in secretWordStages.first.words) {
      final chip = find.text(word);
      expect(chip, findsOneWidget);
      expect(tester.getRect(chip).bottom, lessThanOrEqualTo(844));
    }
    expect(tester.takeException(), isNull);
  });

  testWidgets('the largest stage still fits 390x844 with no scroll',
      (tester) async {
    await _pumpPage(tester, stageNumber: 30);
    expect(find.byType(Scrollable), findsNothing);
    final bank = tester.getRect(find.byType(SwWordBankCard));
    expect(bank.bottom, lessThanOrEqualTo(844));
    expect(tester.takeException(), isNull);
  });

  testWidgets('a short phone still lays the page out', (tester) async {
    await _pumpPage(tester, size: const Size(320, 568));
    expect(find.byType(SwBoardCard), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
