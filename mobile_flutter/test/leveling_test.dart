// The app ladder must name the same level as the web roadmap
// (`src/lib/levelingSystem.ts`) for the same XP.
import 'package:flutter_test/flutter_test.dart';
import 'package:quizspace_mobile/models/leveling.dart';

void main() {
  group('roadmap thresholds', () {
    test('anchor points match the web table', () {
      expect(qsLevelThreshold(1), 0);
      expect(qsLevelThreshold(2), 100);
      expect(qsLevelThreshold(3), 250);
      expect(qsLevelThreshold(6), 1000);
      expect(qsLevelThreshold(10), 2700);
      expect(qsLevelThreshold(100), 1000000);
      expect(qsLevelThreshold(0), 0, reason: 'clamps to level 1');
      expect(qsLevelThreshold(101), 1000000, reason: 'clamps to level 100');
    });

    test('standing reads level, progress and remaining', () {
      final fresh = qsLevelStanding(0);
      expect(fresh.level, 1);
      expect(fresh.intoLevel, 0);
      expect(fresh.remaining, 100);

      final mid = qsLevelStanding(1250);
      expect(mid.level, 6);
      expect(mid.intoLevel, 250);
      expect(mid.levelSpan, 350);
      expect(mid.remaining, 100);
      expect(mid.isMax, isFalse);

      final negative = qsLevelStanding(-50);
      expect(negative.level, 1);
      expect(negative.intoLevel, 0);
    });

    test('level 100 is the ceiling with nothing remaining', () {
      final max = qsLevelStanding(1000000);
      expect(max.level, 100);
      expect(max.isMax, isTrue);
      expect(max.remaining, 0);
      expect(qsLevelStanding(5000000).level, 100);
    });
  });
}
