// The hunt's arithmetic: deals that are never the solved word, no repeat
// until a pool runs dry, and the score/streak/hearts/settle rules the web
// plays by.

import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:quizspace_mobile/arcade/word_hunter_engine.dart';

void main() {
  group('dealer', () {
    test('tiles are the word shuffled, never the word itself', () {
      for (var seed = 0; seed < 60; seed++) {
        final dealer = WordHunterDealer(random: math.Random(seed));
        for (final solved in [0, 5, 10, 15, 20, 25, 40]) {
          final deal = dealer.deal(solved);
          final letters = deal.tiles.map((t) => t.letter).join();
          expect(letters, isNot(deal.entry.word),
              reason: 'seed $seed solved $solved dealt ${deal.entry.word}');
          expect(
            [...letters.runes]..sort(),
            [...deal.entry.word.runes]..sort(),
            reason: 'tiles must be exactly the word letters',
          );
          final range = wordHunterLengthRange(wordHunterLevel(solved));
          expect(deal.entry.word.runes.length,
              inInclusiveRange(range.min, range.max));
          expect(deal.seconds, wordHunterSeconds(wordHunterLevel(solved)));
          expect(deal.tiles.map((t) => t.id).toSet().length, deal.tiles.length);
        }
      }
    });

    test('same seed deals the same hunt', () {
      List<String> hunt(int seed) {
        final dealer = WordHunterDealer(random: math.Random(seed));
        return [for (var i = 0; i < 12; i++) dealer.deal(i).entry.word];
      }

      expect(hunt(7), hunt(7));
      expect(hunt(7), isNot(hunt(8)));
    });

    test('no repeat until the pool is exhausted, then it resets', () {
      // Level 6 pool (6-7 letters) holds 14 words.
      final dealer = WordHunterDealer(random: math.Random(3));
      final dealt = [for (var i = 0; i < 14; i++) dealer.deal(25).entry.word];
      expect(dealt.toSet().length, 14);
      expect(dealer.usedCount, 14);
      final fifteenth = dealer.deal(25).entry.word;
      expect(dealt, contains(fifteenth),
          reason: 'after exhaustion the pool starts over');
      expect(dealer.usedCount, 1);
    });

    test('reset forgets the run but tile ids keep climbing', () {
      final dealer = WordHunterDealer(random: math.Random(5));
      final first = dealer.deal(0);
      dealer.reset();
      expect(dealer.usedCount, 0);
      final second = dealer.deal(0);
      expect(
        second.tiles.map((t) => t.id),
        isNot(contains(first.tiles.first.id)),
      );
    });

    test('shuffleLoose keeps placed tiles in their places', () {
      final dealer = WordHunterDealer(random: math.Random(11));
      final deal = dealer.deal(10);
      final placed = {deal.tiles[1].id};
      for (var i = 0; i < 20; i++) {
        final shuffled = dealer.shuffleLoose(deal.tiles, placed);
        expect(shuffled[1].id, deal.tiles[1].id);
        expect(shuffled.map((t) => t.id).toSet(),
            deal.tiles.map((t) => t.id).toSet());
      }
    });
  });

  group('scoring', () {
    test('gain is letters plus time left, times the streak multiplier', () {
      expect(wordHunterGain(wordLength: 4, timeLeft: 20, streak: 0), 60);
      expect(wordHunterGain(wordLength: 4, timeLeft: 19.2, streak: 0), 60,
          reason: 'time left rounds up');
      expect(wordHunterGain(wordLength: 5, timeLeft: 10, streak: 3), 120);
      expect(wordHunterGain(wordLength: 7, timeLeft: 15, streak: 6), 255);
      expect(wordHunterGain(wordLength: 7, timeLeft: 15, streak: 30), 255,
          reason: 'multiplier caps at x3');
    });

    test('multiplier steps at streak 3 and 6', () {
      expect([0, 2, 3, 5, 6, 9].map(wordHunterMultiplier), [1, 1, 2, 2, 3, 3]);
    });

    test('stars by depth: 1, 8, 15 solved', () {
      expect(
          [0, 1, 7, 8, 14, 15, 40].map(wordHunterStars), [0, 1, 1, 2, 2, 3, 3]);
    });
  });

  group('run', () {
    test('solve pays at the old streak, then the streak climbs', () {
      final run = WordHunterRun();
      expect(run.solve(wordLength: 3, timeLeft: 30), 60);
      expect(run.score, 60);
      expect(run.solved, 1);
      expect(run.streak, 1);
      run.streak = 3;
      expect(run.solve(wordLength: 3, timeLeft: 30), 120);
      expect(run.streak, 4);
      expect(run.level, 1);
    });

    test('hint costs 30 and floors at zero', () {
      final run = WordHunterRun()..score = 50;
      run.deductHint();
      expect(run.score, 20);
      run.deductHint();
      expect(run.score, 0);
      run.deductHint();
      expect(run.score, 0);
    });

    test('losing a heart resets the streak; three ends the run', () {
      final run = WordHunterRun()
        ..streak = 5
        ..solved = 9;
      expect(run.loseHeart(), isFalse);
      expect(run.hearts, 2);
      expect(run.streak, 0);
      expect(run.solved, 9, reason: 'the next word deals at the same count');
      expect(run.loseHeart(), isFalse);
      expect(run.loseHeart(), isTrue);
      expect(run.isOver, isTrue);
    });

    test('settles exactly once per run', () {
      final run = WordHunterRun();
      expect(run.trySettle(), isTrue);
      expect(run.trySettle(), isFalse);
      expect(WordHunterRun().trySettle(), isTrue,
          reason: 'a new run settles again — play and rewards stay open');
    });
  });
}
