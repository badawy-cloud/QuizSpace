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

import 'package:flutter/foundation.dart' show ValueListenable;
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

  /// Per-section load generation: the newest read of a section wins.
  /// Without it a slow pull-refresh started before a claim landed
  /// after the claim's own re-read and visually un-claimed the reward.
  final Map<String, int> _sectionGeneration = {};

  /// Deadlines already auto-reloaded once, so a server still answering
  /// with the old deadline cannot spin a reload loop every tick.
  final Set<String> _expiryReloaded = {};

  /// Clock for the two countdown cards only. The labels are
  /// minute-grained («بعد ٣ ساعات و٥ دقائق»), so the old one-second
  /// whole-screen setState rebuilt every section sixty times a minute
  /// to change nothing. Now a tick touches just those cards, at most
  /// every 30 seconds — sooner only when a label is about to flip or
  /// a countdown is about to expire.
  final ValueNotifier<DateTime> _now = ValueNotifier<DateTime>(DateTime.now());

  @override
  void initState() {
    super.initState();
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
  /// dead button until a manual pull-refresh. One quiet reload per
  /// deadline; the fresh deadlines re-arm the ticker.
  void _reloadIfExpired() {
    final now = DateTime.now();
    var expired = false;
    for (final entry in {
      'box': _box?.nextAvailableAt,
      'slot': _slot?.nextAvailableAt,
    }.entries) {
      final deadline = entry.value;
      if (deadline == null || deadline.isAfter(now)) continue;
      if (_expiryReloaded.add('${entry.key}:${deadline.toIso8601String()}')) {
        expired = true;
      }
    }
    if (expired) _loadAll(quiet: true);
  }

  @override
  void dispose() {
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
    bool current() =>
        mounted && _sectionGeneration[section] == generation;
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
    if (mounted && !quiet) setState(() => _loading = true);
    await Future.wait([
      _guard('summary', widget.repository.loadRewardsSummary,
          (summary) => _summary = summary),
      _guard('weekly', widget.repository.loadWeeklyTasks,
          (weekly) => _weekly = weekly),
      _guard('vip', widget.repository.loadVipWeeklyLeaderboard,
          (vip) => _vip = vip),
      _guard('box', widget.repository.loadDailyBoxStatus,
          (box) => _box = box),
      _guard('slot', widget.repository.loadDailyQuizSlot,
          (slot) => _slot = slot),
    ]);
    if (mounted) setState(() => _loading = false);
    // Deadlines are known now: fresh clock, tick timed to them.
    if (mounted) _now.value = DateTime.now();
    _scheduleTick();
  }

  void _note(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _claimChallenge(DailyChallenge challenge) async {
    if (!_busy.add('challenge-${challenge.id}')) return;
    setState(() {});
    try {
      final result = await widget.repository.claimDailyChallenge(challenge.id);
      if (!mounted) return;
      if (result.claimed) {
        _note(
            'استلمت ${result.points} نقطة و${result.coins} عملة من «${challenge.name}».');
        await _guard('summary', widget.repository.loadRewardsSummary,
            (summary) => _summary = summary);
      } else if (result.reason == 'not_complete') {
        _note('التحدي لسه ما كملش. كمّله الأول وبعدين استلم المكافأة.');
      } else {
        _note('مكافأة التحدي ده اتستلمت النهارده خلاص.');
      }
    } on MobileSessionException catch (error) {
      _note(error.message);
    } catch (_) {
      _note('تعذر استلام مكافأة التحدي دلوقتي. جرّب تاني.');
    } finally {
      _busy.remove('challenge-${challenge.id}');
      if (mounted) setState(() {});
    }
  }

  Future<void> _claimWeekly(WeeklyTask task) async {
    if (!_busy.add('weekly-${task.id}')) return;
    setState(() {});
    try {
      final result = await widget.repository.claimWeeklyTask(task.id);
      if (!mounted) return;
      if (result.claimed) {
        _note(
            'استلمت ${result.points} نقطة و${result.coins} عملة من «${task.name}».');
        await Future.wait([
          _guard('weekly', widget.repository.loadWeeklyTasks,
              (weekly) => _weekly = weekly),
          _guard('summary', widget.repository.loadRewardsSummary,
              (summary) => _summary = summary),
        ]);
      } else if (result.reason == 'not_complete') {
        _note('المهمة لسه ما كملتش الأسبوع ده.');
      } else {
        _note('مكافأة المهمة دي اتستلمت الأسبوع ده خلاص.');
      }
    } on MobileSessionException catch (error) {
      _note(error.message);
    } catch (_) {
      _note('تعذر استلام مكافأة المهمة دلوقتي. جرّب تاني.');
    } finally {
      _busy.remove('weekly-${task.id}');
      if (mounted) setState(() {});
    }
  }

  Future<void> _claimBox() async {
    if (!_busy.add('box')) return;
    setState(() {});
    try {
      final claim = await widget.repository.claimDailyBox();
      if (!mounted) return;
      if (claim.claimed) {
        final prize = claim.prizeLabel ??
            '${claim.prizePoints} نقطة و${claim.prizeCoins} عملة';
        _note('فتحت صندوق ${dailyBoxRarityLabel(claim.rarity)} وكسبت $prize.');
      } else {
        _note(
            'صندوق النهارده اتفتح خلاص. بيفتح تاني بعد نص الليل بتوقيت القاهرة.');
      }
      await Future.wait([
        _guard('box', widget.repository.loadDailyBoxStatus,
            (box) => _box = box),
        _guard('summary', widget.repository.loadRewardsSummary,
            (summary) => _summary = summary),
      ]);
    } on MobileSessionException catch (error) {
      _note(error.message);
    } catch (_) {
      _note('تعذر فتح صندوق اليوم دلوقتي. جرّب تاني.');
    } finally {
      _busy.remove('box');
      if (mounted) setState(() {});
      if (mounted) _now.value = DateTime.now();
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
    // This write supersedes any slot read still in flight.
    _sectionGeneration['slot'] = (_sectionGeneration['slot'] ?? 0) + 1;
    setState(() {});
    try {
      final slot = await widget.repository.refreshDailyQuiz();
      if (!mounted) return;
      setState(() => _slot = slot);
      if (!slot.hasQuiz && !slot.answered) {
        _note('التحدي اليومي لسه بيتجهز. جرّب تاني بعد شوية.');
      }
    } on MobileSessionException catch (error) {
      _note(error.message);
    } catch (_) {
      _note('تعذر تجهيز التحدي اليومي دلوقتي. جرّب تاني.');
    } finally {
      _busy.remove('slot');
      if (mounted) setState(() {});
      if (mounted) _now.value = DateTime.now();
      _scheduleTick();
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
    await Navigator.of(context).push(QsRoute(
      builder: (_) =>
          QuizSolveScreen(repository: widget.repository, quizId: slot.quizId!),
    ));
    if (!mounted) return;
    // Back from the solve: the slot may now be answered and cooling
    // down, and the balance moved.
    await Future.wait([
      _guard('slot', widget.repository.loadDailyQuizSlot,
          (fresh) => _slot = fresh),
      _guard('summary', widget.repository.loadRewardsSummary,
          (summary) => _summary = summary),
    ]);
    if (mounted) setState(() {});
  }

  void _openProfile(String userId) {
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
              builder: (_) =>
                  RewardsDepthScreen(repository: widget.repository),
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
                      label: '${qsIsolate('${summary!.points}')} نقطة',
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
            if (loading)
              const QsCatalogSkeleton(cards: 4, label: 'نجهّز مهامك…')
            else ...[
              _CountdownCard(
                now: now,
                nowListenable: nowListenable,
                builder: (now) => _DailyQuizCard(
                  slot: slot,
                  failed: failed.contains('slot'),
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
                  failed: failed.contains('box'),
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
              if (failed.contains('summary') || summary == null)
                _SectionNote(
                  text: 'تحديات النهارده لسه بتتفعّل على السيرفر.',
                  onRetry: onRefresh,
                )
              else if (summary!.dailyChallenges.isEmpty)
                const _SectionNote(text: 'مفيش تحديات يومية متاحة دلوقتي.')
              else
                for (final challenge in summary!.dailyChallenges)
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
              if (failed.contains('weekly') || weekly == null)
                _SectionNote(
                  text: 'مهام الأسبوع لسه بتتفعّل على السيرفر.',
                  onRetry: onRefresh,
                )
              else if (weekly!.isEmpty)
                const _SectionNote(text: 'مفيش مهام أسبوعية متاحة دلوقتي.')
              else
                for (final task in weekly!)
                  Padding(
                    padding: const EdgeInsets.only(bottom: QsSpace.sm),
                    child: _WeeklyRow(
                      task: task,
                      busy: busy.contains('weekly-${task.id}'),
                      onClaim: () => onClaimWeekly(task),
                    ),
                  ),
              if (summary != null && !failed.contains('summary')) ...[
                const SizedBox(height: QsSpace.lg),
                _BalanceCard(summary: summary!, onShowLedger: onShowLedger),
              ],
              const SizedBox(height: QsSpace.lg),
              const QsSectionHeader(
                title: 'لوحة VIP الأسبوعية',
                subtitle: 'أعلى نقاط مكافآت اتجمعت الأسبوع ده.',
              ),
              const SizedBox(height: QsSpace.sm),
              if (failed.contains('vip') || vip == null)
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

  int get _secondsLeft {
    final current = slot;
    if (current == null) return 0;
    final next = current.nextAvailableAt;
    if (next != null) {
      final left = next.difference(now).inSeconds;
      return left < 0 ? 0 : left;
    }
    return current.secondsUntilRefresh;
  }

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
                              ? (current.title ??
                                  'اختبار قصير جديد مستنيك النهارده.')
                              : current.answered
                                  ? 'خلصت تحدي النهارده. اللي بعده ${parityCountdownLabel(_secondsLeft)}.'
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
                              ? 'فتحت صندوق النهارده${current.prizeRarity == null ? '' : ' (${dailyBoxRarityLabel(current.prizeRarity)})'}. اللي بعده ${parityCountdownLabel(secondsLeft)}.'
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
      name: challenge.name,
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
      name: task.name,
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
    final complete = progress >= target;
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
            value: progress.clamp(0, target),
            total: target,
            remainingLabel: claimed
                ? 'المكافأة اتستلمت'
                : complete
                    ? 'اكتمل — استلم مكافأتك'
                    : 'فاضل ${target - progress} من $target',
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
                      'المستوى ${summary.level}'
                      '${summary.currentLevelName == null ? '' : ' — ${summary.currentLevelName}'}'
                      '${summary.currentVipName == null ? '' : ' · VIP ${summary.currentVipName}'}',
                      style: QsType.small(t),
                    ),
                  ],
                ),
              ),
              QsPill(
                label: '${qsIsolate('${summary.coins}')} عملة',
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
                value: summary.points,
                style: QsType.metric(t).copyWith(fontSize: 30),
                semanticsLabel: '${summary.points} نقطة',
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
          if (nextMin != null && nextMin > summary.points) ...[
            const SizedBox(height: QsSpace.sm),
            QsProgressBar(
              value: summary.points,
              total: nextMin,
              remainingLabel:
                  'فاضل ${nextMin - summary.points} نقطة للمستوى اللي بعده'
                  '${summary.nextLevelName == null ? '' : ' (${summary.nextLevelName})'}',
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
    final shown = <VipWeeklyEntry>[
      ...entries.take(5),
      for (final entry in entries.skip(5))
        if (entry.isMe) entry,
    ];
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
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    final name =
        entry.name.trim().isEmpty ? 'عضو QuizSpace' : entry.name.trim();
    return QsCard(
      padding: const EdgeInsets.all(QsSpace.md),
      borderColor: entry.isMe ? t.brass : null,
      onTap: onTap,
      semanticLabel: 'المركز ${entry.rank}: $name',
      child: Row(
        children: [
          SizedBox(
            width: 30,
            child: QsBidiText(
              '${entry.rank}',
              style: QsType.metric(t).copyWith(
                fontSize: 16,
                color: entry.rank <= 3 ? t.accent : t.inkFaint,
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
                Text('VIP ${entry.vipTier}', style: QsType.micro(t)),
              ],
            ),
          ),
          if (entry.isMe) ...[
            const QsPill(label: 'إنت', filled: true),
            const SizedBox(width: QsSpace.sm),
          ],
          QsBidiText(
            '${entry.weeklyPoints}',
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

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    if (mounted) {
      setState(() {
        _loading = true;
        _failed = false;
      });
    }
    try {
      final odds = await widget.repository.loadDailyBoxOdds();
      if (mounted) setState(() => _odds = odds);
    } catch (_) {
      if (mounted) setState(() => _failed = true);
    } finally {
      if (mounted) setState(() => _loading = false);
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

  String _percent(double raw) {
    final value = raw.clamp(0, 100).toDouble();
    return value == value.roundToDouble() ? '${value.round()}%' : '$value%';
  }

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    final current = odds;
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

  @override
  void initState() {
    super.initState();
    _load();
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
      final page = await widget.repository.loadRewardLedger(limit: 20);
      if (!mounted || generation != _loadGeneration) return;
      setState(() {
        _entries = _deduped(page.entries);
        _nextOffset = page.entries.length;
        _hasMore = page.hasMore;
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
        _hasMore = page.hasMore;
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
    final positive = entry.points > 0 || (entry.points == 0 && entry.coins > 0);
    final amount = entry.points != 0
        ? '${entry.points > 0 ? '+' : ''}${entry.points} نقطة'
        : '${entry.coins > 0 ? '+' : ''}${entry.coins} عملة';
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: QsSpace.sm),
      child: Row(
        children: [
          QsIconTile(
            icon: positive
                ? Icons.arrow_upward_rounded
                : Icons.arrow_downward_rounded,
            tone: positive ? t.success : t.brick,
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
            amount,
            style: QsType.body(t).copyWith(
              color: positive ? t.success : t.brick,
              fontWeight: FontWeight.w900,
            ),
          ),
          if (entry.points != 0 && entry.coins != 0) ...[
            const SizedBox(width: 6),
            QsBidiText(
              '${entry.coins > 0 ? '+' : ''}${entry.coins} عملة',
              style: QsType.micro(t),
            ),
          ],
        ],
      ),
    );
  }
}
