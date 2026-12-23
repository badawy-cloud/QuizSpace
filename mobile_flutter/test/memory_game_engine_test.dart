// «الذاكرة الفضائية» ladder and deck rules: ten levels with level one
// exactly the board the game always had, twelve pairs dealt from the
// front of the list, and the score formula the web and database share.
import 'package:flutter_test/flutter_test.dart';
import 'package:quizspace_mobile/arcade/arcade_engine.dart';

void main() {
  group('ladder', () {
    test('ten levels, pairs against time, level one is the old board', () {
      expect(
        [for (final s in memoryLevels) (s.level, s.pairs, s.seconds)],
        [
          (1, 6, 45),
          (2, 6, 40),
          (3, 8, 50),
          (4, 8, 45),
          (5, 8, 40),
          (6, 10, 55),
          (7, 10, 50),
          (8, 10, 45),
          (9, 12, 60),
          (10, 12, 50),
        ],
      );
    });

    test('columns grow with the board so cards stay fingertip-sized', () {
      expect(memoryLevelSpec(1).columns, 3);
      expect(memoryLevelSpec(2).columns, 3);
      for (var level = 3; level <= 10; level++) {
        expect(memoryLevelSpec(level).columns, 4, reason: 'level $level');
      }
    });

    test('spec lookup clamps into the ladder', () {
      expect(memoryLevelSpec(0).level, 1);
      expect(memoryLevelSpec(-4).level, 1);
      expect(memoryLevelSpec(11).level, 10);
      expect(memoryLevelSpec(999).level, 10);
    });

    test('unlock is the next rung, capped at the top', () {
      expect(memoryUnlockedLevel(0), 1);
      expect(memoryUnlockedLevel(3), 4);
      expect(memoryUnlockedLevel(9), 10);
      expect(memoryUnlockedLevel(10), 10);
      expect(memoryUnlockedLevel(40), 10);
    });

    test('every level deals pairs the pair list actually has', () {
      for (final spec in memoryLevels) {
        expect(spec.pairs, lessThanOrEqualTo(memoryPairs.length));
        expect(spec.seconds, greaterThan(0));
      }
    });
  });

  group('pairs', () {
    test('twelve pairs, unique ids, labels and icons', () {
      expect(memoryPairs, hasLength(12));
      expect(memoryPairs.map((p) => p.pairId).toSet(), hasLength(12));
      expect(memoryPairs.map((p) => p.label).toSet(), hasLength(12));
      expect(memoryPairs.map((p) => p.icon).toSet(), hasLength(12));
      for (final pair in memoryPairs) {
        expect(pair.label.trim(), isNotEmpty);
        // No tashkeel in UI text.
        expect(RegExp(r'[\u064B-\u065F\u0670]').hasMatch(pair.label), isFalse,
            reason: pair.label);
      }
    });

    test('the first six are the original board, in order', () {
      expect(
        memoryPairs.take(6).map((p) => p.pairId),
        ['star', 'trophy', 'sparkles', 'book', 'crown', 'flame'],
      );
    });
  });

  group('deck', () {
    test('default deal is twelve cards from six pairs, each pair twice', () {
      final deck = buildMemoryDeck(seed: 7);
      expect(deck, hasLength(12));
      final counts = <String, int>{};
      for (final card in deck) {
        counts[card.pairId] = (counts[card.pairId] ?? 0) + 1;
      }
      expect(counts, hasLength(6));
      expect(counts.values, everyElement(2));
      expect(deck.map((c) => c.id).toSet(), hasLength(12),
          reason: 'card ids are unique');
      expect(deck.every((c) => !c.faceUp && !c.matched), isTrue);
    });

    test('pair counts deal that many pairs from the front of the list', () {
      for (final pairCount in [6, 8, 10, 12]) {
        final deck = buildMemoryDeck(seed: 3, pairCount: pairCount);
        expect(deck, hasLength(pairCount * 2), reason: '$pairCount pairs');
        final dealt = deck.map((c) => c.pairId).toSet();
        expect(dealt, hasLength(pairCount));
        expect(
          dealt,
          memoryPairs.take(pairCount).map((p) => p.pairId).toSet(),
        );
        for (final pairId in dealt) {
          expect(deck.where((c) => c.pairId == pairId), hasLength(2),
              reason: pairId);
        }
        expect(deck.map((c) => c.id).toSet(), hasLength(pairCount * 2));
      }
    });

    test('pair count clamps to the pairs that exist', () {
      expect(buildMemoryDeck(seed: 1, pairCount: 99), hasLength(24));
      expect(buildMemoryDeck(seed: 1, pairCount: 0), hasLength(2));
    });

    test('the same seed deals the same deck, another seed shuffles', () {
      List<String> ids(int seed) =>
          buildMemoryDeck(seed: seed, pairCount: 12).map((c) => c.id).toList();
      expect(ids(42), ids(42));
      expect(ids(42), isNot(ids(43)));
    });
  });

  group('score and policy', () {
    test('a match is worth 32 times the combo plus 6 a second left', () {
      // The web's cosmicMatchPairScore, so both boards pay on one scale and
      // a slow clear lands under the server cap instead of on it.
      expect(matchScore(combo: 1, secondsLeft: 45), 302);
      expect(matchScore(combo: 3, secondsLeft: 10), 156);
      expect(matchScore(combo: 1, secondsLeft: 0), 32);
      expect(matchScore(combo: 0, secondsLeft: -5), 32);
    });

    test('coins stay a quarter of the score, never under ten', () {
      expect(coinsForScore(0), 0);
      expect(coinsForScore(20), 10);
      expect(coinsForScore(400), 100);
    });

    test('a cleared level pays a flat three stars at every level', () {
      expect(arcadeStarsPerRound, 3);
    });

    test('level games carry no daily limit; the wheel still does', () {
      expect(arcadeDailyLimits['cosmic_match'], isNegative,
          reason: 'negative is the unlimited sentinel, not a count');
      expect(arcadeDailyLimits['secret_word'], isNegative);
      expect(arcadeDailyLimits['spin_wheel'], 1);
    });
  });
}
