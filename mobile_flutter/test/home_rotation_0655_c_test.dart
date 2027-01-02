// Home/dashboard rotation (daily tasks): claim verdicts, progress
// sanitising, midnight rollover, odds formatting and ledger paging
// guards in daily_tasks_screen.dart. Pure logic only — no Firebase.
import 'package:flutter_test/flutter_test.dart';
import 'package:quizspace_mobile/models/parity_models.dart';
import 'package:quizspace_mobile/screens/daily_tasks_screen.dart';

void main() {
  group('dailyClaimOutcome', () {
    test('claimed wins regardless of reason', () {
      expect(dailyClaimOutcome(claimed: true, reason: 'already_claimed'),
          DailyClaimOutcome.claimed);
    });

    test('known reasons map to their states', () {
      expect(dailyClaimOutcome(claimed: false, reason: 'not_complete'),
          DailyClaimOutcome.notComplete);
      expect(dailyClaimOutcome(claimed: false, reason: 'already_claimed'),
          DailyClaimOutcome.alreadyClaimed);
    });

    test('unknown or missing reason is not already-claimed', () {
      expect(dailyClaimOutcome(claimed: false, reason: 'rate_limited'),
          DailyClaimOutcome.unknown);
      expect(dailyClaimOutcome(claimed: false), DailyClaimOutcome.unknown);
      expect(dailyClaimOutcome(claimed: false, reason: ''),
          DailyClaimOutcome.unknown);
    });
  });

  group('dailyTaskProgress', () {
    test('normal progress', () {
      final shown = dailyTaskProgress(progress: 2, target: 5);
      expect(shown.shown, 2);
      expect(shown.total, 5);
      expect(shown.complete, isFalse);
      expect(shown.remaining, 3);
    });

    test('over-target progress is complete with nothing remaining', () {
      final shown = dailyTaskProgress(progress: 9, target: 5);
      expect(shown.shown, 5);
      expect(shown.complete, isTrue);
      expect(shown.remaining, 0);
    });

    test('negative progress never prints remaining above total', () {
      final shown = dailyTaskProgress(progress: -3, target: 5);
      expect(shown.shown, 0);
      expect(shown.remaining, 5);
      expect(shown.complete, isFalse);
    });

    test('zero or negative target does not crash or auto-complete', () {
      for (final target in [0, -4]) {
        final shown = dailyTaskProgress(progress: 0, target: target);
        expect(shown.total, 1);
        expect(shown.shown, 0);
        expect(shown.complete, isFalse);
        expect(shown.remaining, 1);
      }
    });
  });

  group('dailyBoxPercentLabel', () {
    test('whole percents print without decimals', () {
      expect(dailyBoxPercentLabel(70), '70%');
      expect(dailyBoxPercentLabel(0), '0%');
      expect(dailyBoxPercentLabel(100), '100%');
    });

    test('fractional percents keep up to two decimals', () {
      expect(dailyBoxPercentLabel(12.5), '12.5%');
      expect(dailyBoxPercentLabel(0.04), '0.04%');
      expect(dailyBoxPercentLabel(33.333), '33.33%');
    });

    test('malformed values are clamped, NaN never prints', () {
      expect(dailyBoxPercentLabel(double.nan), '0%');
      expect(dailyBoxPercentLabel(-5), '0%');
      expect(dailyBoxPercentLabel(140), '100%');
      expect(dailyBoxPercentLabel(double.infinity), '100%');
    });
  });

  group('midnight rollover and expiry retry', () {
    test('same day does not roll over, next day does', () {
      final before = DateTime(2027, 1, 2, 23, 59);
      expect(dailyTasksDayRolledOver(before, DateTime(2027, 1, 2, 23, 59, 30)),
          isFalse);
      expect(
          dailyTasksDayRolledOver(before, DateTime(2027, 1, 3, 0, 0)), isTrue);
      expect(
          dailyTasksDayRolledOver(
              DateTime(2026, 12, 31, 23), DateTime(2027, 1, 1, 1)),
          isTrue);
    });

    test('passed deadline retries spaced out, then stops', () {
      final deadline = DateTime(2027, 1, 3);
      final now = DateTime(2027, 1, 3, 0, 1);
      expect(
          dailyTasksExpiryRetryDue(
              deadline: deadline, now: now, lastAttempt: null, attempts: 0),
          isTrue);
      expect(
          dailyTasksExpiryRetryDue(
              deadline: deadline,
              now: now,
              lastAttempt: now.subtract(const Duration(seconds: 30)),
              attempts: 1),
          isFalse);
      expect(
          dailyTasksExpiryRetryDue(
              deadline: deadline,
              now: now,
              lastAttempt: now.subtract(const Duration(minutes: 2)),
              attempts: 1),
          isTrue);
      expect(
          dailyTasksExpiryRetryDue(
              deadline: deadline,
              now: now,
              lastAttempt: now.subtract(const Duration(minutes: 2)),
              attempts: 5),
          isFalse);
    });

    test('future deadline never retries', () {
      expect(
          dailyTasksExpiryRetryDue(
              deadline: DateTime(2027, 1, 4),
              now: DateTime(2027, 1, 3),
              lastAttempt: null,
              attempts: 0),
          isFalse);
    });
  });

  group('daily quiz slot deadline', () {
    test('seconds snapshot is anchored to a real deadline', () {
      final now = DateTime(2027, 1, 2, 12);
      const slot = DailyQuizSlot(answered: true, secondsUntilRefresh: 3600);
      final anchored = dailyQuizSlotWithDeadline(slot, now);
      expect(anchored.nextAvailableAt, DateTime(2027, 1, 2, 13));
      expect(anchored.answered, isTrue);
      expect(dailyQuizSecondsLeft(anchored, now), 3600);
      expect(
          dailyQuizSecondsLeft(anchored, now.add(const Duration(hours: 2))), 0);
    });

    test('server deadline is kept as-is', () {
      final deadline = DateTime(2027, 1, 3);
      final slot = DailyQuizSlot(
          answered: true, secondsUntilRefresh: 10, nextAvailableAt: deadline);
      expect(
          dailyQuizSlotWithDeadline(slot, DateTime(2027, 1, 2)).nextAvailableAt,
          deadline);
    });

    test('negative snapshot clamps to zero', () {
      const slot = DailyQuizSlot(answered: true, secondsUntilRefresh: -50);
      expect(dailyQuizSecondsLeft(slot, DateTime(2027, 1, 2)), 0);
      expect(dailyQuizSecondsLeft(null, DateTime(2027, 1, 2)), 0);
    });
  });

  group('local claimed marks', () {
    test('only the named challenge is marked', () {
      const challenges = [
        DailyChallenge(id: 'a', name: 'أ'),
        DailyChallenge(id: 'b', name: 'ب'),
      ];
      final marked = dailyChallengesMarkedClaimed(challenges, 'b');
      expect(marked[0].claimed, isFalse);
      expect(marked[1].claimed, isTrue);
      expect(challenges[1].claimed, isFalse, reason: 'input untouched');
    });

    test('weekly mark keeps an existing claimed time', () {
      final at = DateTime(2027, 1, 2);
      final earlier = DateTime(2027, 1, 1);
      final tasks = [
        const WeeklyTask(id: 'a', name: 'أ'),
        WeeklyTask(id: 'b', name: 'ب', claimedAt: earlier),
      ];
      final marked = weeklyTasksMarkedClaimed(tasks, 'a', at);
      expect(marked[0].claimedAt, at);
      expect(weeklyTasksMarkedClaimed(tasks, 'b', at)[1].claimedAt, earlier);
    });

    test('box is spent after claim, keeping streak and deadline', () {
      final deadline = DateTime(2027, 1, 3);
      final previous = DailyBoxStatus(
          claimedToday: false, streak: 4, nextAvailableAt: deadline);
      const claim = DailyBoxClaim(
          claimed: true, streak: 5, rarity: 'gold', prizePoints: 50);
      final after = dailyBoxAfterClaim(previous, claim);
      expect(after.claimedToday, isTrue);
      expect(after.streak, 5);
      expect(after.nextAvailableAt, deadline);
      expect(after.prizeRarity, 'gold');
      expect(after.prizePoints, 50);
    });

    test('already-spent box answer also marks today spent', () {
      const claim = DailyBoxClaim(claimed: false);
      final after = dailyBoxAfterClaim(
          const DailyBoxStatus(claimedToday: false, streak: 2), claim);
      expect(after.claimedToday, isTrue);
      expect(after.streak, 2, reason: 'streak not reset by empty answer');
    });
  });

  group('dailyBoxPrizeText', () {
    test('label wins, blank label falls back', () {
      expect(
          dailyBoxPrizeText(
              const DailyBoxClaim(claimed: true, prizeLabel: 'عضوية ٧ أيام')),
          'عضوية ٧ أيام');
      expect(
          dailyBoxPrizeText(const DailyBoxClaim(
              claimed: true, prizeLabel: '  ', prizeCoins: 30)),
          '0 نقطة و30 عملة');
    });

    test('zero prize never prints 0/0', () {
      expect(dailyBoxPrizeText(const DailyBoxClaim(claimed: true)),
          'جائزة الصندوق');
    });
  });

  group('ledger paging and VIP board', () {
    test('empty page ends paging even if server claims more', () {
      expect(dailyLedgerHasMore(serverHasMore: true, pageLength: 0), isFalse);
      expect(dailyLedgerHasMore(serverHasMore: true, pageLength: 20), isTrue);
      expect(dailyLedgerHasMore(serverHasMore: false, pageLength: 20), isFalse);
    });

    test('VIP shows top five plus own row, deduplicated', () {
      VipWeeklyEntry entry(int rank, String id, {bool me = false}) =>
          VipWeeklyEntry(rank: rank, userId: id, name: id, isMe: me);
      final entries = [
        entry(1, 'a'),
        entry(2, 'b'),
        entry(3, 'b'),
        entry(4, 'c'),
        entry(5, 'd'),
        entry(6, 'e'),
        entry(7, 'me', me: true),
        entry(8, 'me', me: true),
      ];
      final shown = dailyVipShown(entries);
      expect(shown.map((e) => e.userId), ['a', 'b', 'c', 'd', 'me']);
    });
  });
}
