// Performance rotation, games slice: the pure helpers the smoothness
// fixes introduced, plus proof the arcade lobby really builds its
// cards lazily now (below-fold cards absent until scrolled to).

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quizspace_mobile/arcade/word_hunter_engine.dart';
import 'package:quizspace_mobile/design/qs_tokens.dart';
import 'package:quizspace_mobile/screens/arcade_screen.dart';
import 'package:quizspace_mobile/screens/sequence_challenge_screen.dart';
import 'package:quizspace_mobile/screens/word_hunter_screen.dart';

void main() {
  group('arcadeMergedMax', () {
    test('an unanswered read leaves the known value standing', () {
      expect(arcadeMergedMax(7, null), 7);
      expect(arcadeMergedMax(null, null), isNull);
    });

    test('the first answer stands, later answers only move forwards', () {
      expect(arcadeMergedMax(null, 3), 3);
      expect(arcadeMergedMax(3, 9), 9);
      // A stale/slower read must never move a ladder backwards — this
      // equality is also what lets the lobby skip a no-op rebuild.
      expect(arcadeMergedMax(9, 3), 9);
      expect(arcadeMergedMax(9, 9), 9);
    });
  });

  group('wordHunterPlacedLetters', () {
    final tilesById = {
      1: const WordHunterTile(id: 1, letter: 'ب'),
      2: const WordHunterTile(id: 2, letter: 'ا'),
      // Same letter, different tile: identity is by id, not letter.
      3: const WordHunterTile(id: 3, letter: 'ا'),
    };

    test('resolves slots in slot order, empty slots as empty', () {
      expect(wordHunterPlacedLetters([1, null, 3], tilesById), ['ب', '', 'ا']);
      expect(wordHunterPlacedLetters(const [], tilesById), isEmpty);
      expect(wordHunterPlacedLetters([null, null], tilesById), ['', '']);
    });

    test('an unknown tile id reads as empty, never throws', () {
      expect(wordHunterPlacedLetters([99, 2], tilesById), ['', 'ا']);
    });
  });

  group('sequenceAwardInt', () {
    test('numbers and numeric strings parse, truncation toward zero', () {
      expect(sequenceAwardInt(3), 3);
      expect(sequenceAwardInt(3.9), 3);
      expect(sequenceAwardInt(' 12 '), 12);
      expect(sequenceAwardInt('-2.5'), -2);
    });

    test('non-numbers read as absent instead of throwing', () {
      // The old `as num?` cast threw on every one of these and left
      // the payout line stuck.
      expect(sequenceAwardInt(null), isNull);
      expect(sequenceAwardInt(true), isNull);
      expect(sequenceAwardInt('ثلاثة'), isNull);
      expect(sequenceAwardInt(double.nan), isNull);
      expect(sequenceAwardInt(double.infinity), isNull);
      expect(sequenceAwardInt('Infinity'), isNull);
    });

    test('absurd magnitudes clamp, sign kept', () {
      expect(sequenceAwardInt(1e20), 999999999);
      expect(sequenceAwardInt(-1e20), -999999999);
    });
  });

  testWidgets('arcade lobby builds below-fold cards only when scrolled to',
      (tester) async {
    tester.view.physicalSize = const Size(390 * 2, 700 * 2);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    void ignore(BuildContext _) {}
    await tester.pumpWidget(MaterialApp(
      theme: QsTheme.light(),
      locale: const Locale('ar'),
      builder: (context, child) =>
          Directionality(textDirection: TextDirection.rtl, child: child!),
      home: Scaffold(
        body: ArcadeView(
          onOpenWordHunter: ignore,
          onOpenSecretWord: ignore,
          onOpenMissingLetters: ignore,
          onOpenMemory: ignore,
          onOpenSequence: ignore,
          onOpenWheel: ignore,
          onOpenMysteryBox: ignore,
          onOpenLeaderboard: ignore,
          onOpenStore: ignore,
        ),
      ),
    ));
    await tester.pump(const Duration(milliseconds: 900));

    // First card is on screen; the last card (المتجر) has not been
    // built at all — the builders list is only invoked by the
    // ListView for items near the viewport.
    expect(find.text('صياد الكلمات'), findsWidgets);
    expect(find.text('المتجر'), findsNothing);

    await tester.scrollUntilVisible(find.text('المتجر'), 300,
        scrollable: find.byType(Scrollable).first);
    await tester.pump(const Duration(milliseconds: 900));
    expect(find.text('المتجر'), findsWidgets);
  });
}
