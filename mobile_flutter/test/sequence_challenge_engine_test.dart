// «تحدي التسلسل» rules: the ladder table, the generator's constraints
// over a thousand seeds, and the score/star arithmetic the screen pays by.

import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:quizspace_mobile/arcade/sequence_challenge_engine.dart';

void main() {
  group('ladder', () {
    test('spec table at the band edges', () {
      // level: (pads, length, flashMs, gapMs)
      const table = <int, (int, int, int, int)>{
        1: (4, 3, 700, 180),
        2: (4, 3, 680, 176),
        8: (4, 6, 560, 154),
        9: (5, 7, 540, 151),
        10: (5, 7, 520, 147),
        14: (5, 9, 440, 132),
        15: (6, 10, 420, 128),
        19: (6, 12, 340, 114),
        20: (6, 12, 320, 110),
      };
      table.forEach((level, expected) {
        final spec = sequenceLevelSpec(level);
        expect(
          (spec.pads, spec.length, spec.flashMs, spec.gapMs),
          expected,
          reason: 'level $level',
        );
        expect(spec.number, level);
      });
    });

    test('every level follows the formulas and never gets easier', () {
      var previous = sequenceLevelSpec(1);
      for (var level = 1; level <= sequenceChallengeLevels; level++) {
        final spec = sequenceLevelSpec(level);
        expect(spec.pads, level <= 8 ? 4 : (level <= 14 ? 5 : 6));
        expect(spec.length, math.min(12, 3 + (level - 1) ~/ 2));
        expect(spec.flashMs, math.max(320, 700 - 20 * (level - 1)));
        expect(spec.gapMs, inInclusiveRange(110, 180));
        expect(spec.length, greaterThanOrEqualTo(previous.length));
        expect(spec.pads, greaterThanOrEqualTo(previous.pads));
        expect(spec.flashMs, lessThanOrEqualTo(previous.flashMs));
        expect(spec.gapMs, lessThanOrEqualTo(previous.gapMs));
        previous = spec;
      }
    });

    test('levels clamp into the ladder', () {
      expect(sequenceLevelSpec(0).number, 1);
      expect(sequenceLevelSpec(-5).number, 1);
      expect(sequenceLevelSpec(21).number, 20);
      expect(sequenceLevelSpec(999).number, 20);
    });

    test('six pads, each with its own icon, label and tone', () {
      expect(sequencePads, hasLength(6));
      expect(sequencePads.map((pad) => pad.label).toSet(), hasLength(6));
      expect(sequencePads.map((pad) => pad.icon).toSet(), hasLength(6));
      expect(sequencePads.map((pad) => pad.tone).toSet(), hasLength(6));
      for (final pad in sequencePads) {
        expect(pad.label, isNotEmpty);
      }
    });
  });

  group('generator', () {
    test('constraints hold over 1000 seeds at every band', () {
      for (final level in [1, 4, 5, 8, 9, 14, 15, 20]) {
        final spec = sequenceLevelSpec(level);
        for (var seed = 0; seed < 1000; seed++) {
          final sequences = generateLevelSequences(spec, seed * 31 + level);
          expect(sequences, hasLength(sequenceChallengeSequencesPerLevel));
          for (var i = 0; i < sequences.length; i++) {
            final sequence = sequences[i];
            expect(
              sequenceObeysConstraints(spec, sequence),
              isTrue,
              reason: 'level $level seed $seed sequence $sequence',
            );
            // No pad three times in a row, stated plainly.
            for (var j = 2; j < sequence.length; j++) {
              expect(
                sequence[j] == sequence[j - 1] &&
                    sequence[j] == sequence[j - 2],
                isFalse,
              );
            }
            if (i == 0) {
              expect(sequence.toSet().length, greaterThan(1),
                  reason: 'first sequence is never all the same pad');
            }
            if (level >= 5) {
              expect(
                sequence.toSet().length,
                greaterThanOrEqualTo(math.min(3, spec.pads)),
              );
            }
          }
        }
      }
    });

    test('same seed deals the same level, different seeds differ', () {
      final spec = sequenceLevelSpec(12);
      expect(
          generateLevelSequences(spec, 42), generateLevelSequences(spec, 42));
      final dealt = {
        for (var seed = 0; seed < 50; seed++)
          generateLevelSequences(spec, seed).toString(),
      };
      expect(dealt.length, greaterThan(40));
    });

    test('constraint checker refuses broken sequences', () {
      final spec = sequenceLevelSpec(5); // length 5, 4 pads
      expect(sequenceObeysConstraints(spec, [0, 0, 0, 1, 2]), isFalse);
      expect(sequenceObeysConstraints(spec, [1, 1, 1, 1, 1]), isFalse);
      expect(sequenceObeysConstraints(spec, [0, 1, 0, 1, 0]), isFalse,
          reason: 'only two distinct pads from level 5');
      expect(sequenceObeysConstraints(spec, [0, 1, 2]), isFalse,
          reason: 'wrong length');
      expect(sequenceObeysConstraints(spec, [0, 1, 2, 4, 0]), isFalse,
          reason: 'pad out of play');
      expect(sequenceObeysConstraints(spec, [0, 1, 2, 0, 1]), isTrue);
      // Before level 5 two distinct pads are allowed.
      expect(
        sequenceObeysConstraints(sequenceLevelSpec(1), [0, 1, 0]),
        isTrue,
      );
    });
  });

  group('score and stars', () {
    test('tap points carry the level multiplier', () {
      expect(sequenceTapPoints(1), 10);
      expect(sequenceTapPoints(9), 10);
      expect(sequenceTapPoints(10), 20);
      expect(sequenceTapPoints(19), 20);
      expect(sequenceTapPoints(20), 30);
    });

    test('max score is every tap once plus every perfect bonus', () {
      // Level 1: 3 sequences × (3 taps × 10 + 25).
      expect(sequenceMaxScore(1), 165);
      // Level 20: 3 × (12 × 30 + 25).
      expect(sequenceMaxScore(20), 1155);
      for (var level = 1; level <= 20; level++) {
        expect(sequenceMaxScore(level), lessThan(1600),
            reason: 'under the server score cap at level $level');
      }
    });

    test('stars by strikes, fail pays none', () {
      expect(sequenceStarsForStrikes(0), 3);
      expect(sequenceStarsForStrikes(1), 2);
      expect(sequenceStarsForStrikes(2), 1);
      expect(sequenceStarsForStrikes(3), 0);
      expect(sequenceStarsForStrikes(9), 0);
    });
  });
}
