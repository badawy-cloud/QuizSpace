// Rotation 15:25 worker A — one-shot + memory games.
// Pure-logic guards extracted from the three screens: an unknown wheel
// error must lock the visit like the mystery box (the claim may already
// have paid), the mystery-box paid line names only amounts that arrived
// with correct Arabic count words, the seven-day table index never runs
// off the list, memory award numbers clamp absurd magnitudes while
// keeping their sign, a level-game refusal is never worded as a lockout,
// and degenerate board constraints yield a zero card instead of throwing.
import 'package:flutter_test/flutter_test.dart';
import 'package:quizspace_mobile/data/quizspace_repository.dart';
import 'package:quizspace_mobile/models/reward_models.dart';
import 'package:quizspace_mobile/screens/lucky_wheel_screen.dart';
import 'package:quizspace_mobile/screens/memory_game_screen.dart';
import 'package:quizspace_mobile/screens/mystery_box_screen.dart';

void main() {
  group('luckyWheelAskIsUncertain', () {
    test('judged refusals stay retryable: the spin was never spent', () {
      expect(
        luckyWheelAskIsUncertain(
            const MobileSessionException('اتغيّر الحساب، اخرج وادخل تاني.')),
        isFalse,
      );
      expect(
        luckyWheelAskIsUncertain(
            const OfflineNetworkException('مفيش نت.', ambiguous: false)),
        isFalse,
      );
    });

    test('lost answers lock the visit: the claim may already have paid', () {
      expect(
        luckyWheelAskIsUncertain(
            const OfflineNetworkException('مهلة.', ambiguous: true)),
        isTrue,
      );
      expect(
        luckyWheelAskIsUncertain(
            const MobileSessionException('السيرفر تعب.', transient: true)),
        isTrue,
      );
      // A reply that broke while being read after the server paid is not
      // a judged refusal and must not offer a second ask.
      expect(
          luckyWheelAskIsUncertain(const FormatException('bad json')), isTrue);
      expect(luckyWheelAskIsUncertain(StateError('boom')), isTrue);
    });
  });

  group('mysteryBoxPaidNote', () {
    test('names both amounts with their count words', () {
      expect(mysteryBoxPaidNote(20, 10), 'فتحت الصندوق: 20 عملة و10 خبرات.');
      expect(mysteryBoxPaidNote(1, 1), 'فتحت الصندوق: 1 عملة و1 خبرة.');
    });

    test('a single-amount box never claims the other amount as zero', () {
      expect(mysteryBoxPaidNote(45, 0), 'فتحت الصندوق: 45 عملة.');
      expect(mysteryBoxPaidNote(0, 25), 'فتحت الصندوق: 25 خبرة.');
    });
  });

  group('mysteryBoxTableIndex', () {
    test('known days index their own rung', () {
      expect(mysteryBoxTableIndex(1), 0);
      expect(mysteryBoxTableIndex(7), 6);
      expect(mysteryBoxCoins[mysteryBoxTableIndex(7)], 150);
    });

    test('unknown days clamp to the nearest rung, never off the list', () {
      expect(mysteryBoxTableIndex(0), 0);
      expect(mysteryBoxTableIndex(-3), 0);
      expect(mysteryBoxTableIndex(8), 6);
      expect(mysteryBoxTableIndex(999), 6);
    });
  });

  group('memoryAwardInt', () {
    test('plain and string numbers parse, fractions truncate', () {
      expect(memoryAwardInt(3), 3);
      expect(memoryAwardInt('42'), 42);
      expect(memoryAwardInt(3.9), 3);
      expect(memoryAwardInt(' -5 '), -5);
    });

    test('non-finite and non-number payloads read as absent', () {
      expect(memoryAwardInt(null), isNull);
      expect(memoryAwardInt(double.nan), isNull);
      expect(memoryAwardInt(double.infinity), isNull);
      expect(memoryAwardInt('NaN'), isNull);
      expect(memoryAwardInt(true), isNull);
      expect(memoryAwardInt(const ['3']), isNull);
    });

    test('absurd magnitudes clamp with sign kept', () {
      expect(memoryAwardInt(1e30), 999999999);
      expect(memoryAwardInt(-1e30), -999999999);
      expect(memoryAwardInt('999999999999999999'), 999999999);
    });
  });

  group('memoryRefusalCopy', () {
    MiniGamePlay refused(String? reason) => MiniGamePlay(
          ok: false,
          reason: reason,
          coinsAwarded: 0,
          xpAwarded: 0,
          coins: 0,
          xp: 0,
          allowance: null,
        );

    test('cap/one-shot reasons are never worded as a lockout', () {
      for (final reason in ['daily_limit', 'already_claimed_ever']) {
        final copy = memoryRefusalCopy(refused(reason));
        expect(copy, contains('اللعب مفتوح على طول'), reason: reason);
        expect(copy, isNot(contains('مرة واحدة بس')), reason: reason);
      }
    });

    test('other refusals keep their own honest line', () {
      expect(memoryRefusalCopy(refused('no_session')), contains('النت شغال'));
      expect(memoryRefusalCopy(refused('mystery_reason')),
          contains('تقدر تلعب تاني على طول'));
      expect(
          memoryRefusalCopy(refused(null)), contains('تقدر تلعب تاني على طول'));
    });
  });

  group('memoryCardWidth', () {
    test('width share decides on a narrow phone', () {
      // (360 - 10*2) / 3 = 113.33, under the height share and the cap.
      expect(
        memoryCardWidth(
            maxWidth: 360,
            maxHeight: 600,
            columns: 3,
            rows: 4,
            ratio: 1.12,
            gap: 10),
        closeTo(113.33, 0.01),
      );
    });

    test('height share and the 132 cap decide on a tall/wide board', () {
      expect(
        memoryCardWidth(
            maxWidth: 800,
            maxHeight: 400,
            columns: 4,
            rows: 6,
            ratio: 1.02,
            gap: 10),
        closeTo(((400 - 50) / 6) / 1.02, 0.01),
      );
      expect(
        memoryCardWidth(
            maxWidth: 2000,
            maxHeight: 2000,
            columns: 3,
            rows: 4,
            ratio: 1.12,
            gap: 10),
        132,
      );
    });

    test('degenerate constraints yield zero, never negative or NaN', () {
      expect(
          memoryCardWidth(
              maxWidth: 10,
              maxHeight: 600,
              columns: 4,
              rows: 6,
              ratio: 1.02,
              gap: 10),
          0);
      expect(
          memoryCardWidth(
              maxWidth: double.nan,
              maxHeight: 600,
              columns: 3,
              rows: 4,
              ratio: 1.12),
          0);
      expect(
          memoryCardWidth(
              maxWidth: 360,
              maxHeight: double.infinity,
              columns: 3,
              rows: 4,
              ratio: 1.12),
          0);
      expect(
          memoryCardWidth(
              maxWidth: 360, maxHeight: 600, columns: 0, rows: 4, ratio: 1.12),
          0);
      expect(
          memoryCardWidth(
              maxWidth: 360, maxHeight: 600, columns: 3, rows: 0, ratio: 1.12),
          0);
    });
  });
}
