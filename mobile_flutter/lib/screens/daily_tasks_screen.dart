// «مهامي اليومية» — the retention loop in one place: the daily quiz,
// the daily reward box with its printed odds, today's challenges, the
// week's tasks, the points ledger, and the weekly VIP board.
//
// Every section loads on its own and fails soft: a section the server
// cannot answer for yet (the retention migration pending, a table
// missing) shows one honest line with a retry instead of taking the
// screen down or printing invented numbers. Claims are the database's
// verdict — already-claimed and not-complete are states, not errors.
import 'dart:async';

import 'package:flutter/foundation.dart'
    show ValueListenable, visibleForTesting;
import 'package:flutter/material.dart';

import '../data/quizspace_repository.dart';
import '../design/qs_motion.dart';
import '../design/qs_tokens.dart';
import '../design/qs_widgets.dart';
import '../models/parity_models.dart';
import '../widgets/parity_widgets.dart';
import 'public_profile_screen.dart';
import 'quiz_solve_screen.dart';
import 'rewards_depth_screen.dart';

/// How a claim answer reads. An unrecognised reason is NOT
/// already-claimed: printing «اتستلمت خلاص» for e.g. a rate limit
/// would lie about the member's reward.
enum DailyClaimOutcome { claimed, notComplete, alreadyClaimed, unknown }

@visibleForTesting
DailyClaimOutcome dailyClaimOutcome({required bool claimed, String? reason}) {
  if (claimed) return DailyClaimOutcome.claimed;
  return switch (reason) {
    'not_complete' => DailyClaimOutcome.notComplete,
    'already_claimed' => DailyClaimOutcome.alreadyClaimed,
    _ => DailyClaimOutcome.unknown,
  };
}

/// Progress as shown: a malformed server count (negative progress,
/// zero/negative target) must not crash the clamp or print
/// «فاضل ٧ من ٥», and over-target progress reads complete, not 140%.
@visibleForTesting
({int shown, int total, bool complete, int remaining}) dailyTaskProgress({
  required int progress,
  required int target,
}) {
  final total = target < 1 ? 1 : target;
  final shown = progress.clamp(0, total);
  return (
    shown: shown,
    total: total,
    complete: progress >= total,
    remaining: total - shown,
  );
}

/// Odds percent as printed: NaN never reaches the sheet, tiny real
/// odds keep two decimals instead of rounding away to 0%.
@visibleForTesting
String dailyBoxPercentLabel(double raw) {
  if (raw.isNaN) return '0%';
  final value = (raw.clamp(0, 100).toDouble() * 100).round() / 100;
  if (value == value.roundToDouble()) return '${value.round()}%';
  var text = value.toStringAsFixed(2);
  if (text.endsWith('0')) text = text.substring(0, text.length - 1);
  return '$text%';
}

/// The local calendar day moved on while the tab sat open: yesterday's
/// challenges/box must be re-read even when no countdown deadline
/// exists to expire.
@visibleForTesting
bool dailyTasksDayRolledOver(DateTime lastSeen, DateTime now) =>
    lastSeen.year != now.year ||
    lastSeen.month != now.month ||
    lastSeen.day != now.day;

/// A passed deadline whose reload still answers with the same past
/// deadline (server lag at Cairo midnight) retries a few times,
/// spaced out, instead of once-ever or every tick.
@visibleForTesting
bool dailyTasksExpiryRetryDue({
  required DateTime deadline,
  required DateTime now,
  required DateTime? lastAttempt,
  required int attempts,
}) =>
    !deadline.isAfter(now) &&
    attempts < 5 &&
    (lastAttempt == null ||
        now.difference(lastAttempt) >= const Duration(seconds: 90));

/// Anchors a slot that only carries a seconds snapshot to a real
/// deadline, so its countdown actually runs down and expiry reloads.
@visibleForTesting
DailyQuizSlot dailyQuizSlotWithDeadline(DailyQuizSlot slot, DateTime now) {
  if (slot.nextAvailableAt != null || slot.secondsUntilRefresh <= 0) {
    return slot;
  }
  return DailyQuizSlot(
    quizId: slot.quizId,
    title: slot.title,
    description: slot.description,
    questionsCount: slot.questionsCount,
    refreshing: slot.refreshing,
    refreshIntervalSeconds: slot.refreshIntervalSeconds,
    secondsUntilRefresh: slot.secondsUntilRefresh,
    nextAvailableAt: now.add(Duration(seconds: slot.secondsUntilRefresh)),
    answered: slot.answered,
    tier: slot.tier,
    empty: slot.empty,
  );
}

@visibleForTesting
int dailyQuizSecondsLeft(DailyQuizSlot? slot, DateTime now) {
  if (slot == null) return 0;
  final next = slot.nextAvailableAt;
  if (next != null) {
    final left = next.difference(now).inSeconds;
    return left < 0 ? 0 : left;
  }
  return slot.secondsUntilRefresh.clamp(0, 1 << 31);
}

/// Local claimed mark, applied the moment the database confirms (or
/// says already-claimed) so a failed re-read cannot resurrect the
/// claim button; the re-read then overwrites with server truth.
@visibleForTesting
List<DailyChallenge> dailyChallengesMarkedClaimed(
        List<DailyChallenge> challenges, String id) =>
    [
      for (final challenge in challenges)
        challenge.id == id ? challenge.copyWith(claimed: true) : challenge,
    ];

@visibleForTesting
List<WeeklyTask> weeklyTasksMarkedClaimed(
        List<WeeklyTask> tasks, String id, DateTime at) =>
    [
      for (final task in tasks)
        task.id == id && !task.claimed ? task.copyWith(claimedAt: at) : task,
    ];

/// The box as spent, from the claim answer itself: a failed status
/// re-read must not re-enable today's box.
@visibleForTesting
DailyBoxStatus dailyBoxAfterClaim(
    DailyBoxStatus? previous, DailyBoxClaim claim) {
  return DailyBoxStatus(
    claimedToday: true,
    streak: claim.streak > 0 ? claim.streak : (previous?.streak ?? 0),
    planId: previous?.planId,
    nextAvailableAt: claim.nextAvailableAt ?? previous?.nextAvailableAt,
    prizeRarity: claim.rarity ?? previous?.prizeRarity,
    prizePoints: claim.claimed ? claim.prizePoints : previous?.prizePoints,
    prizeCoins: claim.claimed ? claim.prizeCoins : previous?.prizeCoins,
  );
}

/// What the box paid, in words: an empty label or a 0/0 prize (a
/// membership prize carries neither) must not print «وكسبت .».
@visibleForTesting
String dailyBoxPrizeText(DailyBoxClaim claim) {
  final label = claim.prizeLabel?.trim() ?? '';
  if (label.isNotEmpty) return label;
  final reward =
      dailyRewardText(points: claim.prizePoints, coins: claim.prizeCoins);
  if (reward.isNotEmpty) return reward;
  return 'جائزة الصندوق';
}

/// An empty ledger page ends paging even if the server still claims
/// more: otherwise «حمّل أكتر» re-reads the same offset forever.
@visibleForTesting
bool dailyLedgerHasMore(
        {required bool serverHasMore, required int pageLength}) =>
    serverHasMore && pageLength > 0;

/// Top five plus the member's own row, one row per member: a
/// duplicated server row must not print twice or push the member's
/// real row out.
@visibleForTesting
List<VipWeeklyEntry> dailyVipShown(List<VipWeeklyEntry> entries) {
  // Rank decides the board, not arrival order: a shuffled server
  // answer must not crown the wrong top five. Rank-less rows sink.
  final sorted = [...entries]..sort((a, b) {
      final rankA = a.rank < 1 ? 1 << 30 : a.rank;
      final rankB = b.rank < 1 ? 1 << 30 : b.rank;
      if (rankA != rankB) return rankA.compareTo(rankB);
      return b.weeklyPoints.compareTo(a.weeklyPoints);
    });
  final seen = <String>{};
  bool fresh(VipWeeklyEntry entry) =>
      entry.userId.isEmpty || seen.add(entry.userId);
  return [
    for (final entry in sorted.take(5))
      if (fresh(entry)) entry,
    for (final entry in sorted.skip(5))
      if (entry.isMe && fresh(entry)) entry,
  ];
}

/// What a claim paid, in words: only real positive parts print, so a
/// 10-point/0-coin (or malformed negative) answer never reads
/// «استلمت 10 نقطة و-5 عملة». Empty when nothing was paid.
@visibleForTesting
String dailyRewardText({required int points, required int coins}) {
  final parts = [
    if (points > 0) '$points نقطة',
    if (coins > 0) '$coins عملة',
  ];
  return parts.join(' و');
}

/// VIP tier as printed: the server's 'none' is not a tier a member
/// should read raw («VIP none»); known keys read in Arabic.
@visibleForTesting
String? dailyVipTierLabel(String? tier) {
  final value = tier?.trim() ?? '';
  if (value.isEmpty || value.toLowerCase() == 'none') return null;
  final arabic = switch (value.toLowerCase()) {
    'gold' => 'الذهبي',
    'diamond' => 'الماسي',
    'silver' => 'الفضي',
    'bronze' => 'البرونزي',
    'platinum' => 'البلاتيني',
    _ => value,
  };
  return 'VIP $arabic';
}

/// One ledger movement's amounts: a 0/0 row is neutral, never a red
/// deduction; mixed signs keep both parts visible.
@visibleForTesting
({String main, String? secondary, bool positive, bool neutral})
    dailyLedgerAmount(RewardLedgerEntry entry) {
  if (entry.points != 0) {
    return (
      main: '${entry.points > 0 ? '+' : ''}${entry.points} نقطة',
      secondary: entry.coins == 0
          ? null
          : '${entry.coins > 0 ? '+' : ''}${entry.coins} عملة',
      positive: entry.points > 0,
      neutral: false,
    );
  }
  if (entry.coins != 0) {
    return (
      main: '${entry.coins > 0 ? '+' : ''}${entry.coins} عملة',
      secondary: null,
      positive: entry.coins > 0,
      neutral: false,
    );
  }
  return (main: '0 نقطة', secondary: null, positive: false, neutral: true);
}

/// Balances as printed: a malformed negative balance/level must not
/// reach the header pill, odometer or progress rail.
@visibleForTesting
({int points, int coins, int level}) dailyBalanceShown(
        RewardsSummary summary) =>
    (
      points: summary.points < 0 ? 0 : summary.points,
      coins: summary.coins < 0 ? 0 : summary.coins,
      level: summary.level < 1 ? 1 : summary.level,
    );

/// Challenges/tasks as shown: one row per id, and a row without an
/// id can never be claimed, so it is not a live claim door.
@visibleForTesting
List<DailyChallenge> dailyChallengesShown(List<DailyChallenge> challenges) {
  final seen = <String>{};
  return [
    for (final challenge in challenges)
      if (challenge.id.trim().isNotEmpty && seen.add(challenge.id.trim()))
        challenge,
  ];
}

@visibleForTesting
List<WeeklyTask> weeklyTasksShown(List<WeeklyTask> tasks) {
  final seen = <String>{};
  return [
    for (final task in tasks)
      if (task.id.trim().isNotEmpty && seen.add(task.id.trim())) task,
  ];
}

/// Odds as shown: one row per rarity/prize id.
@visibleForTesting
DailyBoxOdds dailyOddsShown(DailyBoxOdds odds) {
  final rarities = <String>{};
  final prizes = <String>{};
  return DailyBoxOdds(
    rarities: [
      for (final row in odds.rarities)
        if (rarities.add(row.rarity)) row,
    ],
    prizes: [
      for (final row in odds.prizes)
        if (prizes.add(row.id)) row,
    ],
  );
}

/// Claimed-box line: with no future deadline there is no countdown
/// to print («بعد أقل من دقيقة» forever would lie); it reopens at
/// Cairo midnight, decided in the database.
@visibleForTesting
String dailyBoxClaimedText({String? rarity, required int secondsLeft}) {
  final opened =
      'فتحت صندوق النهارده${rarity == null ? '' : ' (${dailyBoxRarityLabel(rarity)})'}.';
  return secondsLeft > 0
      ? '$opened اللي بعده ${parityCountdownLabel(secondsLeft)}.'
      : '$opened اللي بعده بيفتح بعد نص الليل بتوقيت القاهرة.';
}

/// Answered-slot line, same rule: an expired cooldown invites the
/// refresh instead of promising «بعد أقل من دقيقة».
@visibleForTesting
String dailyQuizAnsweredText(int secondsLeft) => secondsLeft > 0
    ? 'خلصت تحدي النهارده. اللي بعده ${parityCountdownLabel(secondsLeft)}.'
    : 'خلصت تحدي النهارده. جهّز التحدي اللي بعده.';

class DailyTasksScreen extends StatefulWidget {
  const DailyTasksScreen({super.key, required this.repository});

  final QuizSpaceRepository repository;

  @override
  State<DailyTasksScreen> createState() => _DailyTasksScreenState();
}

class _DailyTasksScreenState extends State<DailyTasksScreen> {
  RewardsSummary? _summary;
  List<WeeklyTask>? _weekly;
  List<VipWeeklyEntry>? _vip;
  DailyBoxStatus? _box;
  DailyQuizSlot? _slot;
  final Set<String> _failed = {};
  final Set<String> _busy = {};
  bool _loading = true;
  Timer? _ticker;
  bool _navBusy = false;
  StreamSubscription<dynamic>? _authSubscription;
  String? _knownUid;

  /// Bumped on account switch: reads and claims started for the
  /// previous account may not land on (or clear busy flags of) the
  /// new account's screen.
  int _epoch = 0;
  int _loadAllGeneration = 0;
  DateTime _lastSeenDay = DateTime.now();

  /// Per-section load generation: the newest read of a section wins.
  /// Without it a slow pull-refresh started before a claim landed
  /// after the claim's own re-read and visually un-claimed the reward.
  final Map<String, int> _sectionGeneration = {};

  /// Expiry reload attempts per deadline, so a server still answering
  /// with the old deadline retries a few spaced times (midnight lag)
  /// instead of spinning every tick or never again.
  final Map<String, ({DateTime at, int attempts})> _expiryAttempts = {};

  /// Clock for the two countdown cards only. The labels are
  /// minute-grained («بعد ٣ ساعات و٥ دقائق»), so the old one-second
  /// whole-screen setState rebuilt every section sixty times a minute
  /// to change nothing. Now a tick touches just those cards, at most
  /// every 30 seconds — sooner only when a label is about to flip or
  /// a countdown is about to expire.
  final ValueNotifier<DateTime> _now = ValueNotifier<DateTime>(DateTime.now());

  String? get _currentUid {
    try {
      final uid = widget.repository.currentUser?.uid;
      return (uid == null || uid.isEmpty) ? null : uid;
    } catch (_) {
      return null;
    }
  }

  @override
  void initState() {
    super.initState();
    _knownUid = _currentUid;
    // The shell is keyed by uid, so a switch normally recreates this
    // screen; this listener is the belt to that brace for any host
    // that keeps it mounted — the previous member's balances,
    // challenges and box must never stay on screen or be claimable.
    try {
      _authSubscription = widget.repository.authChanges.listen((user) {
        final uid = (user?.uid ?? '').isEmpty ? null : user!.uid;
        if (uid == _knownUid) return;
        _knownUid = uid;
        _resetForAccount();
      }, onError: (_) {});
    } catch (_) {
      _authSubscription = null;
    }
    _loadAll();
    _scheduleTick();
  }

  void _resetForAccount() {
    _epoch++;
    _loadAllGeneration++;
    _expiryAttempts.clear();
    _lastSeenDay = DateTime.now();
    if (!mounted) return;
    setState(() {
      _summary = null;
      _weekly = null;
      _vip = null;
      _box = null;
      _slot = null;
      _failed.clear();
      _busy.clear();
      _loading = true;
    });
    _loadAll();
    _scheduleTick();
  }

  void _scheduleTick() {
    if (!mounted) return;
    _ticker?.cancel();
    var delay = const Duration(seconds: 30);
    final now = DateTime.now();
    for (final deadline in [_slot?.nextAvailableAt, _box?.nextAvailableAt]) {
      if (deadline == null) continue;
      final remaining = deadline.difference(now);
      if (remaining <= Duration.zero) continue;
      // Wake just after the remaining time crosses a whole minute
      // (when the label flips) or expires, whichever comes first.
      final toMinuteBoundary = Duration(
        microseconds: remaining.inMicroseconds % Duration.microsecondsPerMinute,
      );
      final wake = toMinuteBoundary < remaining
          ? toMinuteBoundary + const Duration(milliseconds: 250)
          : remaining + const Duration(milliseconds: 250);
      if (wake < delay) delay = wake;
    }
    if (delay < const Duration(milliseconds: 250)) {
      delay = const Duration(milliseconds: 250);
    }
    _ticker = Timer(delay, () {
      if (!mounted) return;
      _now.value = DateTime.now();
      _reloadIfExpired();
      _scheduleTick();
    });
  }

  /// Cairo midnight (or the slot's cooldown end) passing while this
  /// kept-alive tab sits open must fetch the new day: before, the
  /// countdown hit zero and the box stayed «اتفتح النهارده» with a
  /// dead button until a manual pull-refresh. A passed deadline
  /// retries a few spaced times in case the server lags at midnight,
  /// and a calendar-day rollover reloads even with no deadline at
  /// all (yesterday's challenges have no countdown of their own).
  void _reloadIfExpired() {
    final now = DateTime.now();
    if (dailyTasksDayRolledOver(_lastSeenDay, now)) {
      _lastSeenDay = now;
      _expiryAttempts.clear();
      _loadAll(quiet: true);
      return;
    }
    _lastSeenDay = now;
    var expired = false;
    final sections = <String, ({bool blocked, DateTime? deadline})>{
      'box': (
        blocked: _box?.claimedToday ?? false,
        deadline: _box?.nextAvailableAt
      ),
      'slot': (
        blocked: (_slot?.answered ?? false) && !(_slot?.hasQuiz ?? false),
        deadline: _slot?.nextAvailableAt,
      ),
    };
    for (final entry in sections.entries) {
      final deadline = entry.value.deadline;
      if (!entry.value.blocked || deadline == null) continue;
      final key = '${entry.key}:${deadline.toIso8601String()}';
      _expiryAttempts.removeWhere(
          (other, _) => other.startsWith('${entry.key}:') && other != key);
      final previous = _expiryAttempts[key];
      if (dailyTasksExpiryRetryDue(
        deadline: deadline,
        now: now,
        lastAttempt: previous?.at,
        attempts: previous?.attempts ?? 0,
      )) {
        _expiryAttempts[key] =
            (at: now, attempts: (previous?.attempts ?? 0) + 1);
        expired = true;
      }
    }
    if (expired) _loadAll(quiet: true);
  }

  @override
  void dispose() {
    _authSubscription?.cancel();
    _ticker?.cancel();
    _now.dispose();
    super.dispose();
  }

  /// Reads one section; only the newest read of that section may
  /// apply its answer or move its failed flag.
  Future<void> _guard<T>(
      String section, Future<T> Function() read, void Function(T) apply) async {
    final generation = (_sectionGeneration[section] ?? 0) + 1;
    _sectionGeneration[section] = generation;
    final epoch = _epoch;
    bool current() =>
        mounted && epoch == _epoch && _sectionGeneration[section] == generation;
    try {
      final value = await read();
      if (!current()) return;
      setState(() {
        apply(value);
        _failed.remove(section);
      });
    } catch (_) {
      if (current()) setState(() => _failed.add(section));
    }
  }

  Future<void> _loadAll({bool quiet = false}) async {
    final epoch = _epoch;
    final generation = ++_loadAllGeneration;
    if (mounted && !quiet) setState(() => _loading = true);
    await Future.wait([
      _guard('summary', widget.repository.loadRewardsSummary,
          (summary) => _summary = summary),
      _guard('weekly', widget.repository.loadWeeklyTasks,
          (weekly) => _weekly = weekly),
      _guard('vip', widget.repository.loadVipWeeklyLeaderboard,
          (vip) => _vip = vip),
      _guard('box', widget.repository.loadDailyBoxStatus, (box) => _box = box),
      _guard('slot', widget.repository.loadDailyQuizSlot,
          (slot) => _slot = dailyQuizSlotWithDeadline(slot, DateTime.now())),
    ]);
    // Only the newest load of this account owns the spinner and the
    // ticker: an older one finishing late must not hide the skeleton
    // while its replacement is still reading.
    if (!mounted || epoch != _epoch || generation != _loadAllGeneration) {
      return;
    }
    setState(() => _loading = false);
    // Deadlines are known now: fresh clock, tick timed to them.
    _now.value = DateTime.now();
    _scheduleTick();
  }

  void _note(String message) {
    if (!mounted) return;
    // Replace, never queue: repeated claim notes must not stack up
    // and replay stale verdicts after the member moved on.
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  /// Every claim outcome re-reads its section before the busy flag
  /// clears: claimed, already-claimed and not-complete are all server
  /// verdicts the row must reflect, and a claim whose answer was lost
  /// (timeout after the database committed) reconciles instead of
  /// leaving a live claim button. A confirmed claim is also marked
  /// locally first, so a failed re-read cannot resurrect the button.
  Future<void> _claimChallenge(DailyChallenge challenge) async {
    if (!_busy.add('challenge-${challenge.id}')) return;
    final epoch = _epoch;
    setState(() {});
    try {
      final result = await widget.repository.claimDailyChallenge(challenge.id);
      if (!mounted || epoch != _epoch) return;
      switch (
          dailyClaimOutcome(claimed: result.claimed, reason: result.reason)) {
        case DailyClaimOutcome.claimed:
          _markChallengeClaimed(challenge.id);
          final reward =
              dailyRewardText(points: result.points, coins: result.coins);
          _note(reward.isNotEmpty
              ? 'استلمت $reward من «${challenge.name}».'
              : 'استلمت مكافأة «${challenge.name}».');
        case DailyClaimOutcome.alreadyClaimed:
          _markChallengeClaimed(challenge.id);
          _note('مكافأة التحدي ده اتستلمت النهارده خلاص.');
        case DailyClaimOutcome.notComplete:
          _note('التحدي لسه ما كملش. كمّله الأول وبعدين استلم المكافأة.');
        case DailyClaimOutcome.unknown:
          _note(
              'السيرفر ما أكدش الاستلام. حدّثنا الحالة، وجرّب تاني لو لسه متاحة.');
      }
    } on MobileSessionException catch (error) {
      if (epoch == _epoch) _note(error.message);
    } catch (_) {
      if (epoch == _epoch) {
        _note('تعذر استلام مكافأة التحدي دلوقتي. جرّب تاني.');
      }
    }
    if (mounted && epoch == _epoch) {
      await _guard('summary', widget.repository.loadRewardsSummary,
          (summary) => _summary = summary);
    }
    if (epoch == _epoch) _busy.remove('challenge-${challenge.id}');
    if (mounted && epoch == _epoch) setState(() {});
  }

  void _markChallengeClaimed(String id) {
    final summary = _summary;
    if (summary == null) return;
    setState(() {
      _summary = RewardsSummary(
        points: summary.points,
        coins: summary.coins,
        level: summary.level,
        dailyStreak: summary.dailyStreak,
        vipTier: summary.vipTier,
        currentLevelName: summary.currentLevelName,
        nextLevelName: summary.nextLevelName,
        nextLevelMinPoints: summary.nextLevelMinPoints,
        currentVipName: summary.currentVipName,
        nextVipName: summary.nextVipName,
        nextVipMinPoints: summary.nextVipMinPoints,
        badges: summary.badges,
        recentEntries: summary.recentEntries,
        dailyChallenges:
            dailyChallengesMarkedClaimed(summary.dailyChallenges, id),
        giftClaimed: summary.giftClaimed,
        giftDayNumber: summary.giftDayNumber,
      );
    });
  }

  Future<void> _claimWeekly(WeeklyTask task) async {
    if (!_busy.add('weekly-${task.id}')) return;
    final epoch = _epoch;
    setState(() {});
    try {
      final result = await widget.repository.claimWeeklyTask(task.id);
      if (!mounted || epoch != _epoch) return;
      switch (
          dailyClaimOutcome(claimed: result.claimed, reason: result.reason)) {
        case DailyClaimOutcome.claimed:
          _markWeeklyClaimed(task.id);
          final reward =
              dailyRewardText(points: result.points, coins: result.coins);
          _note(reward.isNotEmpty
              ? 'استلمت $reward من «${task.name}».'
              : 'استلمت مكافأة «${task.name}».');
        case DailyClaimOutcome.alreadyClaimed:
          _markWeeklyClaimed(task.id);
          _note('مكافأة المهمة دي اتستلمت الأسبوع ده خلاص.');
        case DailyClaimOutcome.notComplete:
          _note('المهمة لسه ما كملتش الأسبوع ده.');
        case DailyClaimOutcome.unknown:
          _note(
              'السيرفر ما أكدش الاستلام. حدّثنا الحالة، وجرّب تاني لو لسه متاحة.');
      }
    } on MobileSessionException catch (error) {
      if (epoch == _epoch) _note(error.message);
    } catch (_) {
      if (epoch == _epoch) {
        _note('تعذر استلام مكافأة المهمة دلوقتي. جرّب تاني.');
      }
    }
    if (mounted && epoch == _epoch) {
      await Future.wait([
        _guard('weekly', widget.repository.loadWeeklyTasks,
            (weekly) => _weekly = weekly),
        _guard('summary', widget.repository.loadRewardsSummary,
            (summary) => _summary = summary),
      ]);
    }
    if (epoch == _epoch) _busy.remove('weekly-${task.id}');
    if (mounted && epoch == _epoch) setState(() {});
  }

  void _markWeeklyClaimed(String id) {
    final weekly = _weekly;
    if (weekly == null) return;
    setState(
        () => _weekly = weeklyTasksMarkedClaimed(weekly, id, DateTime.now()));
  }

  Future<void> _claimBox() async {
    if (!_busy.add('box')) return;
    final epoch = _epoch;
    setState(() {});
    try {
      final claim = await widget.repository.claimDailyBox();
      if (!mounted || epoch != _epoch) return;
      // Claimed or already-spent, today's box is spent either way:
      // mark it before the re-read so a failed re-read cannot
      // re-enable it.
      setState(() => _box = dailyBoxAfterClaim(_box, claim));
      if (claim.claimed) {
        _note(
            'فتحت صندوق ${dailyBoxRarityLabel(claim.rarity)} وكسبت ${dailyBoxPrizeText(claim)}.');
      } else {
        _note(
            'صندوق النهارده اتفتح خلاص. بيفتح تاني بعد نص الليل بتوقيت القاهرة.');
      }
    } on MobileSessionException catch (error) {
      if (epoch == _epoch) _note(error.message);
    } catch (_) {
      if (epoch == _epoch) _note('تعذر فتح صندوق اليوم دلوقتي. جرّب تاني.');
    }
    // Reconcile even after an error: the box may have opened while
    // its answer was lost.
    if (mounted && epoch == _epoch) {
      await Future.wait([
        _guard(
            'box', widget.repository.loadDailyBoxStatus, (box) => _box = box),
        _guard('summary', widget.repository.loadRewardsSummary,
            (summary) => _summary = summary),
      ]);
    }
    if (epoch == _epoch) _busy.remove('box');
    if (mounted && epoch == _epoch) {
      setState(() {});
      _now.value = DateTime.now();
      _scheduleTick();
    }
  }

  /// One navigation at a time: a double tap must not stack two
  /// sheets or two routes before the first covers the page.
  Future<void> _pushOnce(Future<void> Function() open) async {
    if (_navBusy) return;
    _navBusy = true;
    try {
      await open();
    } finally {
      _navBusy = false;
    }
  }

  void _showOdds() {
    _pushOnce(() => QsSheet.show<void>(
          context,
          builder: (_) => _OddsSheet(repository: widget.repository),
        ));
  }

  void _showLedger() {
    _pushOnce(() => QsSheet.show<void>(
          context,
          builder: (_) => _LedgerSheet(repository: widget.repository),
        ));
  }

  Future<void> _refreshDaily() async {
    if (!_busy.add('slot')) return;
    final epoch = _epoch;
    // This write supersedes any slot read still in flight.
    _sectionGeneration['slot'] = (_sectionGeneration['slot'] ?? 0) + 1;
    setState(() {});
    try {
      final slot = await widget.repository.refreshDailyQuiz();
      if (!mounted || epoch != _epoch) return;
      // The write also supersedes slot reads started while it was in
      // flight: their answers predate the refresh and must not land
      // after it and resurrect the old slot.
      _sectionGeneration['slot'] = (_sectionGeneration['slot'] ?? 0) + 1;
      setState(() => _slot = dailyQuizSlotWithDeadline(slot, DateTime.now()));
      if (!slot.hasQuiz && !slot.answered) {
        _note('التحدي اليومي لسه بيتجهز. جرّب تاني بعد شوية.');
      }
    } on MobileSessionException catch (error) {
      if (epoch == _epoch) _note(error.message);
    } catch (_) {
      if (epoch == _epoch) _note('تعذر تجهيز التحدي اليومي دلوقتي. جرّب تاني.');
    } finally {
      if (epoch == _epoch) _busy.remove('slot');
      if (mounted && epoch == _epoch) {
        setState(() {});
        _now.value = DateTime.now();
        _scheduleTick();
      }
    }
  }

  Future<void> _openDaily() async {
    final slot = _slot;
    if (slot == null || !slot.hasQuiz || _navBusy) return;
    _navBusy = true;
    try {
      await _openDailyOnce(slot);
    } finally {
      _navBusy = false;
    }
  }

  Future<void> _openDailyOnce(DailyQuizSlot slot) async {
    final epoch = _epoch;
    await Navigator.of(context).push(QsRoute(
      builder: (_) =>
          QuizSolveScreen(repository: widget.repository, quizId: slot.quizId!),
    ));
    if (!mounted || epoch != _epoch) return;
    // Back from the solve: the slot may now be answered and cooling
    // down, and the balance moved.
    await Future.wait([
      _guard('slot', widget.repository.loadDailyQuizSlot,
          (fresh) => _slot = dailyQuizSlotWithDeadline(fresh, DateTime.now())),
      _guard('summary', widget.repository.loadRewardsSummary,
          (summary) => _summary = summary),
    ]);
    if (mounted) setState(() {});
  }

  void _openProfile(String userId) {
    if (userId.trim().isEmpty) return;
    _pushOnce(() => Navigator.of(context).push(QsRoute(
          builder: (_) => PublicProfileScreen(
              repository: widget.repository, userId: userId),
        )));
  }

  @override
  Widget build(BuildContext context) {
    return DailyTasksView(
      loading: _loading,
      summary: _summary,
      weekly: _weekly,
      vip: _vip,
      box: _box,
      slot: _slot,
      failed: _failed,
      busy: _busy,
      now: _now.value,
      nowListenable: _now,
      onRefresh: _loadAll,
      onClaimChallenge: _claimChallenge,
      onClaimWeekly: _claimWeekly,
      onClaimBox: _claimBox,
      onShowOdds: _showOdds,
      onShowLedger: _showLedger,
      onRefreshDaily: _refreshDaily,
      onOpenDaily: _openDaily,
      onOpenProfile: _openProfile,
      onOpenRewardsDepth: () => _pushOnce(() => Navigator.of(context).push(
            QsRoute(
              builder: (_) => RewardsDepthScreen(repository: widget.repository),
            ),
          )),
    );
  }
}

/// Pure view for captures: plain data in, callbacks out.
class DailyTasksView extends StatelessWidget {
  const DailyTasksView({
    super.key,
    required this.loading,
    required this.summary,
    required this.weekly,
    required this.vip,
    required this.box,
    required this.slot,
    required this.failed,
    required this.busy,
    required this.now,
    this.nowListenable,
    required this.onRefresh,
    required this.onClaimChallenge,
    required this.onClaimWeekly,
    required this.onClaimBox,
    required this.onShowOdds,
    required this.onShowLedger,
    required this.onRefreshDaily,
    required this.onOpenDaily,
    required this.onOpenProfile,
    this.onOpenRewardsDepth,
  });

  final bool loading;
  final RewardsSummary? summary;
  final List<WeeklyTask>? weekly;
  final List<VipWeeklyEntry>? vip;
  final DailyBoxStatus? box;
  final DailyQuizSlot? slot;

  /// Section keys that failed: summary, weekly, vip, box, slot.
  final Set<String> failed;
  final Set<String> busy;
  final DateTime now;

  /// Live clock when the screen owns one: only the two countdown
  /// cards rebuild as it ticks. Null in captures, which pass [now].
  final ValueListenable<DateTime>? nowListenable;
  final Future<void> Function() onRefresh;
  final ValueChanged<DailyChallenge> onClaimChallenge;
  final ValueChanged<WeeklyTask> onClaimWeekly;
  final VoidCallback onClaimBox;
  final VoidCallback onShowOdds;
  final VoidCallback onShowLedger;
  final VoidCallback onRefreshDaily;
  final VoidCallback onOpenDaily;
  final ValueChanged<String> onOpenProfile;

  /// Streak / brain / happy hour / roadmap / season. Optional so
  /// captures render without the door.
  final VoidCallback? onOpenRewardsDepth;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    return QsPaper(
      child: RefreshIndicator(
        onRefresh: onRefresh,
        color: t.accent,
        backgroundColor: t.paperRaised,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(
              QsSpace.page, QsSpace.lg, QsSpace.page, QsSpace.xl),
          children: [
            ParityHeader(
              icon: Icons.task_alt_rounded,
              title: 'مهامي اليومية',
              subtitle: 'التحدي اليومي وصندوق اليوم وتحدياتك، في مكان واحد.',
              trailing: summary == null
                  ? null
                  : QsPill(
                      label:
                          '${qsIsolate('${dailyBalanceShown(summary!).points}')} نقطة',
                      icon: Icons.star_rounded,
                    ),
            ),
            if (onOpenRewardsDepth != null) ...[
              const SizedBox(height: QsSpace.md),
              QsCard(
                onTap: onOpenRewardsDepth,
                semanticLabel: 'الحافز والموسم',
                child: Row(
                  children: [
                    const QsIconTile(
                        icon: Icons.local_fire_department_rounded, size: 46),
                    const SizedBox(width: QsSpace.sm),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text('الحافز والموسم', style: QsType.cardTitle(t)),
                          Text(
                            'سلسلة حضورك وتحدي الذهن وساعة الحظ وخريطة المستويات ولوحة الموسم.',
                            style: QsType.small(t),
                          ),
                        ],
                      ),
                    ),
                    Icon(Icons.chevron_left_rounded, color: t.inkFaint),
                  ],
                ),
              ),
            ],
            const SizedBox(height: QsSpace.lg),
            // Skeleton only before anything landed: a pull-refresh
            // keeps the sections on screen instead of blanking them.
            if (loading &&
                summary == null &&
                weekly == null &&
                vip == null &&
                box == null &&
                slot == null)
              const QsCatalogSkeleton(cards: 4, label: 'نجهّز مهامك…')
            else ...[
              _CountdownCard(
                now: now,
                nowListenable: nowListenable,
                builder: (now) => _DailyQuizCard(
                  slot: slot,
                  failed: failed.contains('slot') && slot == null,
                  busy: busy.contains('slot'),
                  now: now,
                  onRefreshDaily: onRefreshDaily,
                  onOpenDaily: onOpenDaily,
                  onRetry: onRefresh,
                ),
              ),
              const SizedBox(height: QsSpace.md),
              _CountdownCard(
                now: now,
                nowListenable: nowListenable,
                builder: (now) => _DailyBoxCard(
                  box: box,
                  failed: failed.contains('box') && box == null,
                  busy: busy.contains('box'),
                  now: now,
                  onClaim: onClaimBox,
                  onShowOdds: onShowOdds,
                  onRetry: onRefresh,
                ),
              ),
              const SizedBox(height: QsSpace.lg),
              const QsSectionHeader(
                title: 'تحديات النهارده',
                subtitle: 'بتتجدد كل يوم، والمكافأة بتتستلم مرة واحدة.',
              ),
              const SizedBox(height: QsSpace.sm),
              if (summary == null)
                _SectionNote(
                  text: 'تحديات النهارده لسه بتتفعّل على السيرفر.',
                  onRetry: onRefresh,
                )
              else if (dailyChallengesShown(summary!.dailyChallenges).isEmpty)
                const _SectionNote(text: 'مفيش تحديات يومية متاحة دلوقتي.')
              else
                for (final challenge
                    in dailyChallengesShown(summary!.dailyChallenges))
                  Padding(
                    padding: const EdgeInsets.only(bottom: QsSpace.sm),
                    child: _ChallengeRow(
                      challenge: challenge,
                      busy: busy.contains('challenge-${challenge.id}'),
                      onClaim: () => onClaimChallenge(challenge),
                    ),
                  ),
              const SizedBox(height: QsSpace.lg),
              const QsSectionHeader(
                title: 'مهام الأسبوع',
                subtitle: 'تقدمك بيتحسب من حلّك وإنشاءك طول الأسبوع.',
              ),
              const SizedBox(height: QsSpace.sm),
              if (weekly == null)
                _SectionNote(
                  text: 'مهام الأسبوع لسه بتتفعّل على السيرفر.',
                  onRetry: onRefresh,
                )
              else if (weeklyTasksShown(weekly!).isEmpty)
                const _SectionNote(text: 'مفيش مهام أسبوعية متاحة دلوقتي.')
              else
                for (final task in weeklyTasksShown(weekly!))
                  Padding(
                    padding: const EdgeInsets.only(bottom: QsSpace.sm),
                    child: _WeeklyRow(
                      task: task,
                      busy: busy.contains('weekly-${task.id}'),
                      onClaim: () => onClaimWeekly(task),
                    ),
                  ),
              if (summary != null) ...[
                const SizedBox(height: QsSpace.lg),
                _BalanceCard(summary: summary!, onShowLedger: onShowLedger),
              ],
              const SizedBox(height: QsSpace.lg),
              const QsSectionHeader(
                title: 'لوحة VIP الأسبوعية',
                subtitle: 'أعلى نقاط مكافآت اتجمعت الأسبوع ده.',
              ),
              const SizedBox(height: QsSpace.sm),
              if (vip == null)
                _SectionNote(
                  text: 'لوحة الأسبوع لسه بتتفعّل على السيرفر.',
                  onRetry: onRefresh,
                )
              else if (vip!.isEmpty)
                const _SectionNote(text: 'لسه محدش جمع نقاط VIP الأسبوع ده.')
              else
                _VipBoard(entries: vip!, onOpenProfile: onOpenProfile),
            ],
          ],
        ),
      ),
    );
  }
}

/// Rebuilds one countdown card as the clock ticks, and nothing else.
/// Without a live clock (captures) it builds once from the fixed [now].
class _CountdownCard extends StatelessWidget {
  const _CountdownCard({
    required this.now,
    required this.nowListenable,
    required this.builder,
  });

  final DateTime now;
  final ValueListenable<DateTime>? nowListenable;
  final Widget Function(DateTime now) builder;

  @override
  Widget build(BuildContext context) {
    final listenable = nowListenable;
    if (listenable == null) return builder(now);
    return ValueListenableBuilder<DateTime>(
      valueListenable: listenable,
      builder: (context, now, _) => builder(now),
    );
  }
}

/// One honest line for a section the server cannot answer for yet.
class _SectionNote extends StatelessWidget {
  const _SectionNote({required this.text, this.onRetry});

  final String text;
  final Future<void> Function()? onRetry;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    return QsCard(
      padding: const EdgeInsets.all(QsSpace.md),
      child: Row(
        children: [
          Icon(Icons.hourglass_empty_rounded, size: 20, color: t.inkSoft),
          const SizedBox(width: QsSpace.sm),
          Expanded(child: Text(text, style: QsType.small(t))),
          if (onRetry != null)
            IconButton(
              icon: const Icon(Icons.refresh_rounded),
              color: t.accent,
              tooltip: 'إعادة المحاولة',
              onPressed: () => onRetry!(),
            ),
        ],
      ),
    );
  }
}

/// The daily quiz door: open quiz, answered cooldown, or the claim
/// that creates the first slot.
class _DailyQuizCard extends StatelessWidget {
  const _DailyQuizCard({
    required this.slot,
    required this.failed,
    required this.busy,
    required this.now,
    required this.onRefreshDaily,
    required this.onOpenDaily,
    required this.onRetry,
  });

  final DailyQuizSlot? slot;
  final bool failed;
  final bool busy;
  final DateTime now;
  final VoidCallback onRefreshDaily;
  final VoidCallback onOpenDaily;
  final Future<void> Function() onRetry;

  int get _secondsLeft => dailyQuizSecondsLeft(slot, now);

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    final current = slot;
    return QsCard(
      borderColor: t.brass,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const QsIconTile(icon: Icons.today_rounded, size: 48),
              const SizedBox(width: QsSpace.sm),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('التحدي اليومي', style: QsType.cardTitle(t)),
                    const SizedBox(height: 2),
                    Text(
                      failed || current == null
                          ? 'التحدي اليومي لسه بيتفعّل على السيرفر.'
                          : current.hasQuiz
                              ? ((current.title?.trim().isNotEmpty ?? false)
                                  ? current.title!.trim()
                                  : 'اختبار قصير جديد مستنيك النهارده.')
                              : current.answered
                                  ? dailyQuizAnsweredText(_secondsLeft)
                                  : 'اختبار قصير بيتجدد حسب باقتك، ونتيجته بتتحسب على السيرفر.',
                      style: QsType.small(t).copyWith(height: 1.6),
                    ),
                  ],
                ),
              ),
              if (current != null)
                QsPill(
                  label: 'الباقة ${current.tierLabel}',
                  icon: Icons.workspace_premium_outlined,
                  tone: QsPillTone.ink,
                ),
            ],
          ),
          const SizedBox(height: QsSpace.md),
          if (failed || current == null)
            QsGhostButton(
              label: 'إعادة المحاولة',
              icon: Icons.refresh_rounded,
              onPressed: () => onRetry(),
            )
          else if (current.hasQuiz)
            QsPrimaryButton(
              label: current.questionsCount > 0
                  ? 'ابدأ التحدي — ${current.questionsCount} سؤال'
                  : 'ابدأ التحدي',
              icon: Icons.play_arrow_rounded,
              onPressed: onOpenDaily,
            )
          else if (current.answered && _secondsLeft > 0)
            QsPrimaryButton(
              label: 'التحدي اللي بعده ${parityCountdownLabel(_secondsLeft)}',
              icon: Icons.hourglass_empty_rounded,
              onPressed: null,
            )
          else
            QsPrimaryButton(
              label:
                  current.refreshing ? 'التحدي بيتجهز…' : 'جهّز تحدي النهارده',
              icon: Icons.auto_awesome_rounded,
              busy: busy,
              onPressed: busy ? null : onRefreshDaily,
            ),
        ],
      ),
    );
  }
}

/// The daily reward box: status, streak, the prize it paid, and the
/// odds door. Opens once per Cairo day, decided in the database.
class _DailyBoxCard extends StatelessWidget {
  const _DailyBoxCard({
    required this.box,
    required this.failed,
    required this.busy,
    required this.now,
    required this.onClaim,
    required this.onShowOdds,
    required this.onRetry,
  });

  final DailyBoxStatus? box;
  final bool failed;
  final bool busy;
  final DateTime now;
  final VoidCallback onClaim;
  final VoidCallback onShowOdds;
  final Future<void> Function() onRetry;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    final current = box;
    final next = current?.nextAvailableAt;
    final secondsLeft =
        next == null ? 0 : next.difference(now).inSeconds.clamp(0, 1 << 31);
    return QsCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const QsIconTile(icon: Icons.inventory_2_rounded, size: 48),
              const SizedBox(width: QsSpace.sm),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('صندوق مكافأة اليوم', style: QsType.cardTitle(t)),
                    const SizedBox(height: 2),
                    Text(
                      failed || current == null
                          ? 'صندوق اليوم لسه بيتفعّل على السيرفر.'
                          : current.claimedToday
                              ? dailyBoxClaimedText(
                                  rarity: current.prizeRarity,
                                  secondsLeft: secondsLeft)
                              : 'صندوق النهارده مستنيك. بيفتح مرة كل يوم بتوقيت القاهرة.',
                      style: QsType.small(t).copyWith(height: 1.6),
                    ),
                  ],
                ),
              ),
              if (current != null && current.streak > 0)
                QsPill(
                  label: 'سلسلة ${qsIsolate('${current.streak}')} يوم',
                  icon: Icons.local_fire_department_rounded,
                ),
            ],
          ),
          const SizedBox(height: QsSpace.md),
          Row(
            children: [
              Expanded(
                child: failed || current == null
                    ? QsGhostButton(
                        label: 'إعادة المحاولة',
                        icon: Icons.refresh_rounded,
                        onPressed: () => onRetry(),
                      )
                    : QsPrimaryButton(
                        label: current.claimedToday
                            ? 'اتفتح النهارده'
                            : 'افتح الصندوق',
                        icon: Icons.lock_open_rounded,
                        busy: busy,
                        onPressed:
                            current.claimedToday || busy ? null : onClaim,
                      ),
              ),
              const SizedBox(width: QsSpace.sm),
              SizedBox(
                width: 132,
                child: QsGhostButton(
                  label: 'الاحتمالات',
                  icon: Icons.percent_rounded,
                  onPressed: onShowOdds,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _ChallengeRow extends StatelessWidget {
  const _ChallengeRow({
    required this.challenge,
    required this.busy,
    required this.onClaim,
  });

  final DailyChallenge challenge;
  final bool busy;
  final VoidCallback onClaim;

  @override
  Widget build(BuildContext context) {
    return _TaskRow(
      name: challenge.name.trim().isEmpty ? 'تحدي يومي' : challenge.name,
      description: challenge.description,
      progress: challenge.progress,
      target: challenge.target,
      pointsReward: challenge.pointsReward,
      coinsReward: challenge.coinsReward,
      claimed: challenge.claimed,
      busy: busy,
      onClaim: onClaim,
    );
  }
}

class _WeeklyRow extends StatelessWidget {
  const _WeeklyRow({
    required this.task,
    required this.busy,
    required this.onClaim,
  });

  final WeeklyTask task;
  final bool busy;
  final VoidCallback onClaim;

  @override
  Widget build(BuildContext context) {
    return _TaskRow(
      name: task.name.trim().isEmpty ? 'مهمة أسبوعية' : task.name,
      description: task.description,
      progress: task.progress,
      target: task.target,
      pointsReward: task.pointsReward,
      coinsReward: task.coinsReward,
      claimed: task.claimed,
      busy: busy,
      onClaim: onClaim,
    );
  }
}

/// One challenge/task row: name, real progress bar, reward, and the
/// claim door only when the server's count says it is complete.
class _TaskRow extends StatelessWidget {
  const _TaskRow({
    required this.name,
    required this.description,
    required this.progress,
    required this.target,
    required this.pointsReward,
    required this.coinsReward,
    required this.claimed,
    required this.busy,
    required this.onClaim,
  });

  final String name;
  final String description;
  final int progress;
  final int target;
  final int pointsReward;
  final int coinsReward;
  final bool claimed;
  final bool busy;
  final VoidCallback onClaim;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    final shown = dailyTaskProgress(progress: progress, target: target);
    final complete = shown.complete;
    return QsCard(
      padding: const EdgeInsets.all(QsSpace.md),
      borderColor: complete && !claimed ? t.brass : null,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              QsIconTile(
                icon: claimed ? Icons.check_circle_rounded : Icons.flag_rounded,
                tone: claimed ? t.success : null,
                size: 40,
              ),
              const SizedBox(width: QsSpace.sm),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(name,
                        style: QsType.cardTitle(t).copyWith(fontSize: 15)),
                    if (description.trim().isNotEmpty) ...[
                      const SizedBox(height: 2),
                      Text(description.trim(),
                          style: QsType.small(t).copyWith(height: 1.55)),
                    ],
                  ],
                ),
              ),
              if (pointsReward > 0)
                QsPill(
                  label: '+${qsIsolate('$pointsReward')} نقطة',
                  icon: Icons.star_rounded,
                ),
              if (coinsReward > 0) ...[
                const SizedBox(width: 6),
                QsPill(
                  label: '+${qsIsolate('$coinsReward')}',
                  icon: Icons.monetization_on_rounded,
                  tone: QsPillTone.ink,
                ),
              ],
            ],
          ),
          const SizedBox(height: QsSpace.sm),
          QsProgressBar(
            value: shown.shown,
            total: shown.total,
            remainingLabel: claimed
                ? 'المكافأة اتستلمت'
                : complete
                    ? 'اكتمل — استلم مكافأتك'
                    : 'فاضل ${shown.remaining} من ${shown.total}',
          ),
          if (complete && !claimed) ...[
            const SizedBox(height: QsSpace.sm),
            QsPrimaryButton(
              label: 'استلم المكافأة',
              icon: Icons.redeem_rounded,
              height: 48,
              busy: busy,
              onPressed: busy ? null : onClaim,
            ),
          ],
        ],
      ),
    );
  }
}

/// Balances with the level rail and the ledger door.
class _BalanceCard extends StatelessWidget {
  const _BalanceCard({required this.summary, required this.onShowLedger});

  final RewardsSummary summary;
  final VoidCallback onShowLedger;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    final nextMin = summary.nextLevelMinPoints;
    final balance = dailyBalanceShown(summary);
    final levelName = summary.currentLevelName?.trim() ?? '';
    final vipName = summary.currentVipName?.trim() ?? '';
    final nextName = summary.nextLevelName?.trim() ?? '';
    return QsCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('رصيد المكافآت', style: QsType.cardTitle(t)),
                    const SizedBox(height: 2),
                    Text(
                      'المستوى ${balance.level}'
                      '${levelName.isEmpty ? '' : ' — $levelName'}'
                      '${vipName.isEmpty ? '' : ' · VIP $vipName'}',
                      style: QsType.small(t),
                    ),
                  ],
                ),
              ),
              QsPill(
                label: '${qsIsolate('${balance.coins}')} عملة',
                icon: Icons.monetization_on_rounded,
                tone: QsPillTone.ink,
              ),
            ],
          ),
          const SizedBox(height: QsSpace.sm),
          Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              QsOdometer(
                value: balance.points,
                style: QsType.metric(t).copyWith(fontSize: 30),
                semanticsLabel: '${balance.points} نقطة',
              ),
              const SizedBox(width: 6),
              Padding(
                padding: const EdgeInsets.only(bottom: 4),
                child: Text('نقطة', style: QsType.small(t)),
              ),
              const Spacer(),
              if (summary.dailyStreak > 0)
                QsPill(
                  label: 'سلسلة ${qsIsolate('${summary.dailyStreak}')} يوم',
                  icon: Icons.local_fire_department_rounded,
                ),
            ],
          ),
          if (nextMin != null && nextMin > balance.points) ...[
            const SizedBox(height: QsSpace.sm),
            QsProgressBar(
              value: balance.points,
              total: nextMin,
              remainingLabel:
                  'فاضل ${nextMin - balance.points} نقطة للمستوى اللي بعده'
                  '${nextName.isEmpty ? '' : ' ($nextName)'}',
            ),
          ],
          const SizedBox(height: QsSpace.md),
          QsGhostButton(
            label: 'سجل النقاط',
            icon: Icons.receipt_long_rounded,
            onPressed: onShowLedger,
          ),
        ],
      ),
    );
  }
}

/// The weekly VIP board: top rows plus the member's own, wherever it
/// sits. Rows open the public profile.
class _VipBoard extends StatelessWidget {
  const _VipBoard({required this.entries, required this.onOpenProfile});

  final List<VipWeeklyEntry> entries;
  final ValueChanged<String> onOpenProfile;

  @override
  Widget build(BuildContext context) {
    final shown = dailyVipShown(entries);
    return Column(
      children: [
        for (final entry in shown)
          Padding(
            padding: const EdgeInsets.only(bottom: QsSpace.sm),
            child: _VipRow(
              entry: entry,
              onTap: () => onOpenProfile(entry.userId),
            ),
          ),
      ],
    );
  }
}

class _VipRow extends StatelessWidget {
  const _VipRow({required this.entry, required this.onTap});

  final VipWeeklyEntry entry;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    final name =
        entry.name.trim().isEmpty ? 'عضو QuizSpace' : entry.name.trim();
    return QsCard(
      padding: const EdgeInsets.all(QsSpace.md),
      borderColor: entry.isMe ? t.brass : null,
      onTap: entry.userId.trim().isEmpty ? null : onTap,
      semanticLabel: 'المركز ${entry.rank}: $name',
      child: Row(
        children: [
          SizedBox(
            width: 30,
            child: QsBidiText(
              entry.rank < 1 ? '—' : '${entry.rank}',
              style: QsType.metric(t).copyWith(
                fontSize: 16,
                color: entry.rank >= 1 && entry.rank <= 3
                    ? t.accent
                    : t.inkFaint,
              ),
            ),
          ),
          QsAvatar(photoUrl: entry.photoUrl, name: name, radius: 19),
          const SizedBox(width: QsSpace.sm),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                QsBidiText(
                  name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: QsType.body(t).copyWith(fontWeight: FontWeight.w900),
                ),
                if (dailyVipTierLabel(entry.vipTier) != null)
                  Text(dailyVipTierLabel(entry.vipTier)!,
                      style: QsType.micro(t)),
              ],
            ),
          ),
          if (entry.isMe) ...[
            const QsPill(label: 'إنت', filled: true),
            const SizedBox(width: QsSpace.sm),
          ],
          QsBidiText(
            '${entry.weeklyPoints < 0 ? 0 : entry.weeklyPoints}',
            style: QsType.metric(t).copyWith(fontSize: 16, color: t.accent),
          ),
          const SizedBox(width: 3),
          Text('نقطة', style: QsType.micro(t)),
        ],
      ),
    );
  }
}

/// The odds sheet: rarities and prizes with the database's own
/// percentages, loaded when opened.
class _OddsSheet extends StatefulWidget {
  const _OddsSheet({required this.repository});

  final QuizSpaceRepository repository;

  @override
  State<_OddsSheet> createState() => _OddsSheetState();
}

class _OddsSheetState extends State<_OddsSheet> {
  DailyBoxOdds? _odds;
  bool _loading = true;
  bool _failed = false;
  int _loadGeneration = 0;
  StreamSubscription<dynamic>? _authSubscription;
  String? _knownUid;

  @override
  void initState() {
    super.initState();
    // Odds can be plan-dependent: an account switch while the sheet
    // is open re-reads instead of keeping the previous member's.
    final initialUid = widget.repository.currentUser?.uid;
    _knownUid = (initialUid ?? '').isEmpty ? null : initialUid;
    try {
      _authSubscription = widget.repository.authChanges.listen((user) {
        final uid = (user?.uid ?? '').isEmpty ? null : user!.uid;
        if (uid == _knownUid) return;
        _knownUid = uid;
        _odds = null;
        _load();
      }, onError: (_) {});
    } catch (_) {
      _authSubscription = null;
    }
    _load();
  }

  @override
  void dispose() {
    _authSubscription?.cancel();
    super.dispose();
  }

  Future<void> _load() async {
    final generation = ++_loadGeneration;
    if (mounted) {
      setState(() {
        _loading = true;
        _failed = false;
      });
    }
    try {
      final odds = await widget.repository.loadDailyBoxOdds();
      if (mounted && generation == _loadGeneration) {
        setState(() => _odds = odds);
      }
    } catch (_) {
      if (mounted && generation == _loadGeneration) {
        setState(() => _failed = true);
      }
    } finally {
      if (mounted && generation == _loadGeneration) {
        setState(() => _loading = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return OddsSheetView(
        odds: _odds, loading: _loading, failed: _failed, onRetry: _load);
  }
}

/// Pure odds view for captures.
class OddsSheetView extends StatelessWidget {
  const OddsSheetView({
    super.key,
    required this.odds,
    required this.loading,
    required this.failed,
    this.onRetry,
  });

  final DailyBoxOdds? odds;
  final bool loading;
  final bool failed;
  final Future<void> Function()? onRetry;

  String _percent(double raw) => dailyBoxPercentLabel(raw);

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    final current = odds == null ? null : dailyOddsShown(odds!);
    return QsSheetSurface(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(
            QsSpace.page, QsSpace.sm, QsSpace.page, QsSpace.lg),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text('احتمالات صندوق اليوم', style: QsType.title(t)),
            const SizedBox(height: 4),
            Text(
              'النسب دي محسوبة من نفس أوزان السحب على السيرفر، مش أرقام مكتوبة في التطبيق.',
              style: QsType.small(t).copyWith(height: 1.6),
            ),
            const SizedBox(height: QsSpace.md),
            if (loading)
              const QsCatalogSkeleton(cards: 2, label: 'نحسب الاحتمالات…')
            else if (failed || current == null)
              _SectionNote(
                  text: 'تعذر تحميل الاحتمالات دلوقتي. جرّب تاني.',
                  onRetry: onRetry)
            else if (current.rarities.isEmpty && current.prizes.isEmpty)
              _SectionNote(
                  text: 'الاحتمالات لسه مش متاحة دلوقتي. جرّب تاني بعد شوية.',
                  onRetry: onRetry)
            else ...[
              for (final rarity in current.rarities)
                Padding(
                  padding: const EdgeInsets.only(bottom: QsSpace.sm),
                  child: Row(
                    children: [
                      QsIconTile(
                        icon: Icons.inventory_2_rounded,
                        tone: rarity.rarity == 'diamond'
                            ? t.accent
                            : rarity.rarity == 'gold'
                                ? t.brass
                                : t.inkSoft,
                        size: 38,
                      ),
                      const SizedBox(width: QsSpace.sm),
                      Expanded(
                        child: Text(
                          'صندوق ${dailyBoxRarityLabel(rarity.rarity)}',
                          style: QsType.body(t)
                              .copyWith(fontWeight: FontWeight.w900),
                        ),
                      ),
                      QsBidiText(
                        _percent(rarity.percent),
                        style: QsType.metric(t)
                            .copyWith(fontSize: 17, color: t.accent),
                      ),
                    ],
                  ),
                ),
              if (current.prizes.isNotEmpty) ...[
                const SizedBox(height: QsSpace.sm),
                Divider(height: 1, color: t.line),
                const SizedBox(height: QsSpace.sm),
                for (final prize in current.prizes)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 6),
                    child: Row(
                      children: [
                        Expanded(
                          child: QsBidiText(
                            dailyBoxPrizeLabel(prize.id, prize.type),
                            style: QsType.small(t),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        const SizedBox(width: QsSpace.sm),
                        Text(dailyBoxRarityLabel(prize.rarity),
                            style: QsType.micro(t)),
                        const SizedBox(width: QsSpace.sm),
                        QsBidiText(_percent(prize.percent),
                            style: QsType.small(t)
                                .copyWith(fontWeight: FontWeight.w900)),
                      ],
                    ),
                  ),
              ],
            ],
          ],
        ),
      ),
    );
  }
}

/// The points ledger sheet, paged from the server.
class _LedgerSheet extends StatefulWidget {
  const _LedgerSheet({required this.repository});

  final QuizSpaceRepository repository;

  @override
  State<_LedgerSheet> createState() => _LedgerSheetState();
}

class _LedgerSheetState extends State<_LedgerSheet> {
  List<RewardLedgerEntry> _entries = const [];
  bool _loading = true;
  bool _loadingMore = false;
  bool _failed = false;
  bool _hasMore = false;

  /// Raw server offset: advances by each page as fetched, before
  /// dedupe, so a window shifted by a new movement cannot stall
  /// «حمّل أكتر» or re-read the same rows forever.
  int _nextOffset = 0;
  int _loadGeneration = 0;
  StreamSubscription<dynamic>? _authSubscription;
  String? _knownUid;

  @override
  void initState() {
    super.initState();
    // The ledger is the member's own money trail: on an account
    // switch the previous member's rows must vanish at once, and
    // «حمّل أكتر» must never append the new account's page to them.
    final initialUid = widget.repository.currentUser?.uid;
    _knownUid = (initialUid ?? '').isEmpty ? null : initialUid;
    try {
      _authSubscription = widget.repository.authChanges.listen((user) {
        final uid = (user?.uid ?? '').isEmpty ? null : user!.uid;
        if (uid == _knownUid) return;
        _knownUid = uid;
        _loadGeneration++;
        if (mounted) {
          setState(() {
            _entries = const [];
            _nextOffset = 0;
            _hasMore = false;
            _loadingMore = false;
          });
        }
        _load();
      }, onError: (_) {});
    } catch (_) {
      _authSubscription = null;
    }
    _load();
  }

  @override
  void dispose() {
    _authSubscription?.cancel();
    super.dispose();
  }

  Future<void> _load() async {
    final generation = ++_loadGeneration;
    if (mounted) {
      setState(() {
        _loading = true;
        _loadingMore = false;
        _failed = false;
      });
    }
    try {
      final page = await widget.repository.loadRewardLedger(limit: 20);
      if (!mounted || generation != _loadGeneration) return;
      setState(() {
        _entries = _deduped(page.entries);
        _nextOffset = page.entries.length;
        _hasMore = dailyLedgerHasMore(
            serverHasMore: page.hasMore, pageLength: page.entries.length);
      });
    } catch (_) {
      if (mounted && generation == _loadGeneration) {
        setState(() => _failed = true);
      }
    } finally {
      if (mounted && generation == _loadGeneration) {
        setState(() => _loading = false);
      }
    }
  }

  /// One row per movement id, first wins: a duplicated server row (or
  /// an overlapping page) must not print the same movement twice.
  static List<RewardLedgerEntry> _deduped(List<RewardLedgerEntry> rows) {
    final seen = <String>{};
    return [
      for (final row in rows)
        if (row.id.isEmpty || seen.add(row.id)) row,
    ];
  }

  Future<void> _loadMore() async {
    if (_loadingMore || !_hasMore) return;
    final generation = _loadGeneration;
    setState(() => _loadingMore = true);
    try {
      final page = await widget.repository
          .loadRewardLedger(offset: _nextOffset, limit: 20);
      if (!mounted || generation != _loadGeneration) return;
      setState(() {
        _entries = _deduped([..._entries, ...page.entries]);
        _nextOffset += page.entries.length;
        _hasMore = dailyLedgerHasMore(
            serverHasMore: page.hasMore, pageLength: page.entries.length);
      });
    } catch (_) {
      if (!mounted || generation != _loadGeneration) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('تعذر تحميل باقي السجل. جرّب تاني.')),
      );
    } finally {
      if (mounted && generation == _loadGeneration) {
        setState(() => _loadingMore = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return LedgerSheetView(
      entries: _entries,
      loading: _loading,
      loadingMore: _loadingMore,
      failed: _failed,
      hasMore: _hasMore,
      onLoadMore: _loadMore,
      onRetry: _load,
    );
  }
}

/// Pure ledger view for captures.
class LedgerSheetView extends StatelessWidget {
  const LedgerSheetView({
    super.key,
    required this.entries,
    required this.loading,
    required this.loadingMore,
    required this.failed,
    required this.hasMore,
    required this.onLoadMore,
    this.onRetry,
  });

  final List<RewardLedgerEntry> entries;
  final bool loading;
  final bool loadingMore;
  final bool failed;
  final bool hasMore;
  final VoidCallback onLoadMore;
  final Future<void> Function()? onRetry;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    return QsSheetSurface(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(
            QsSpace.page, QsSpace.sm, QsSpace.page, QsSpace.lg),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text('سجل النقاط', style: QsType.title(t)),
            const SizedBox(height: 4),
            Text(
              'كل حركة نقاط وعملات في حسابك، الأحدث الأول.',
              style: QsType.small(t),
            ),
            const SizedBox(height: QsSpace.md),
            if (loading)
              const QsCatalogSkeleton(cards: 3, label: 'نفتح السجل…')
            else if (failed)
              _SectionNote(
                  text: 'تعذر تحميل سجل النقاط دلوقتي. جرّب تاني.',
                  onRetry: onRetry)
            else if (entries.isEmpty)
              const _SectionNote(
                  text: 'لسه مفيش حركات. أول مكافأة تكسبها هتتسجل هنا.')
            else ...[
              for (var i = 0; i < entries.length; i++) ...[
                _LedgerRow(entry: entries[i]),
                if (i < entries.length - 1) Divider(height: 1, color: t.line),
              ],
              if (hasMore) ...[
                const SizedBox(height: QsSpace.md),
                QsGhostButton(
                  label: loadingMore ? 'بنحمّل…' : 'حمّل أكتر',
                  icon: Icons.expand_more_rounded,
                  onPressed: loadingMore ? null : onLoadMore,
                ),
              ],
            ],
          ],
        ),
      ),
    );
  }
}

class _LedgerRow extends StatelessWidget {
  const _LedgerRow({required this.entry});

  final RewardLedgerEntry entry;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    final amount = dailyLedgerAmount(entry);
    final positive = amount.positive;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: QsSpace.sm),
      child: Row(
        children: [
          QsIconTile(
            icon: amount.neutral
                ? Icons.remove_rounded
                : positive
                    ? Icons.arrow_upward_rounded
                    : Icons.arrow_downward_rounded,
            tone: amount.neutral
                ? t.inkSoft
                : positive
                    ? t.success
                    : t.brick,
            size: 38,
          ),
          const SizedBox(width: QsSpace.sm),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(entry.label,
                    style:
                        QsType.body(t).copyWith(fontWeight: FontWeight.w900)),
                if (entry.createdAt != null)
                  Text(parityDateLabel(entry.createdAt),
                      style: QsType.micro(t)),
              ],
            ),
          ),
          QsBidiText(
            amount.main,
            style: QsType.body(t).copyWith(
              color: amount.neutral
                  ? t.inkSoft
                  : positive
                      ? t.success
                      : t.brick,
              fontWeight: FontWeight.w900,
            ),
          ),
          if (amount.secondary != null) ...[
            const SizedBox(width: 6),
            QsBidiText(
              amount.secondary!,
              style: QsType.micro(t),
            ),
          ],
        ],
      ),
    );
  }
}
