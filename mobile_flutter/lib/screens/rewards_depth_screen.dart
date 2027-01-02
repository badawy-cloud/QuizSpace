// Rewards depth: the streak, today's brain challenge, the happy-hour
// window, the level roadmap and the season leaderboard — the pieces the
// daily-tasks screen never carried. Each section reads its own backend
// contract and fails on its own: a wrapper the owner has not applied yet
// renders as an honest unavailable card, never as invented numbers.
// The happy-hour multiplier is the server's config value; no payout
// path applies it today, and the card says exactly that.

import 'package:flutter/material.dart';

import '../data/quizspace_repository.dart';
import '../design/qs_motion.dart';
import '../design/qs_tokens.dart';
import '../design/qs_widgets.dart';
import '../models/parity_depth3b_models.dart';
import 'public_profile_screen.dart';

class RewardsDepthScreen extends StatefulWidget {
  const RewardsDepthScreen({super.key, required this.repository});

  final QuizSpaceRepository repository;

  @override
  State<RewardsDepthScreen> createState() => _RewardsDepthScreenState();
}

class _RewardsDepthScreenState extends State<RewardsDepthScreen> {
  final _brainController = TextEditingController();
  MotivationStatus? _motivation;
  String? _motivationError;
  SeasonBoard? _season;
  String? _seasonError;
  int? _xp;
  bool _loading = true;
  bool _checkingIn = false;
  bool _submittingBrain = false;
  bool _enrolling = false;
  String? _note;

  /// Only the newest load may write: a slow refresh started before a
  /// check-in/brain/enroll must not land after it and resurrect the
  /// un-claimed state (inviting a second claim tap).
  int _loadGeneration = 0;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _brainController.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    if (!mounted) return;
    final generation = ++_loadGeneration;
    setState(() => _loading = true);
    final motivationFuture = widget.repository
        .loadMotivationStatus()
        .then<(MotivationStatus?, String?)>((value) => (value, null))
        .catchError((Object error) => (
              null as MotivationStatus?,
              arabicErrorOrFallback(error, 'تعذر تحميل حالة الحافز دلوقتي.')
            ));
    final seasonFuture = widget.repository
        .loadSeasonLeaderboard()
        .then<(SeasonBoard?, String?)>((value) => (value, null))
        .catchError((Object error) => (
              null as SeasonBoard?,
              arabicErrorOrFallback(error, 'تعذر تحميل لوحة الموسم دلوقتي.')
            ));
    final xpFuture = widget.repository
        .loadOwnProfile()
        .then((profile) => profile.xp as int?)
        .catchError((Object _) => null as int?);
    final (motivation, motivationError) = await motivationFuture;
    final (season, seasonError) = await seasonFuture;
    final xp = await xpFuture;
    if (!mounted || generation != _loadGeneration) return;
    setState(() {
      _motivation = motivation;
      _motivationError = motivationError;
      _season = season;
      _seasonError = seasonError;
      _xp = (xp != null && xp < 0) ? 0 : xp;
      _loading = false;
    });
  }

  Future<void> _checkIn() async {
    if (_checkingIn) return;
    setState(() {
      _checkingIn = true;
      _note = null;
    });
    try {
      final result = await widget.repository.checkInStreak();
      if (!mounted) return;
      // Busy stays up through the reload: clearing it first would
      // re-enable the button over the stale un-claimed card.
      setState(() {
        _note = result.alreadyCheckedIn
            ? 'حضور النهاردة متسجل أصلًا. سلسلتك ${result.streak < 0 ? 0 : result.streak} يوم.'
            : 'اتسجل حضورك. سلسلتك ${result.streak < 0 ? 0 : result.streak} يوم وخدت ${result.points < 0 ? 0 : result.points} نقطة.${result.usedProtection ? ' استخدمت يوم حماية عشان السلسلة متتقطعش.' : ''}${result.earnedProtection ? ' وكسبت يوم حماية جديد.' : ''}';
      });
      await _load();
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _note = arabicErrorOrFallback(error, 'تعذر تسجيل حضور اليوم دلوقتي. جرّب تاني.');
      });
    } finally {
      if (mounted) setState(() => _checkingIn = false);
    }
  }

  Future<void> _submitBrain() async {
    final answer = _brainController.text.trim();
    if (answer.isEmpty || _submittingBrain) return;
    setState(() {
      _submittingBrain = true;
      _note = null;
    });
    try {
      final result = await widget.repository.submitBrainChallenge(answer);
      if (!mounted) return;
      // The attempt is spent whatever the verdict: clear the answer so
      // a stale un-attempted card after a failed reload cannot resend
      // it, and keep busy through the reload like check-in.
      _brainController.clear();
      setState(() {
        _note = !result.success
            ? 'محاولة النهاردة اتسجلت أصلًا. تعالى بكره لسؤال جديد.'
            : result.isCorrect
                ? 'إجابة صح. خدت ${result.points < 0 ? 0 : result.points} نقطة.'
                : 'مش دي الإجابة الصح، ومحاولة النهاردة خلصت. تعالى بكره لسؤال جديد.';
      });
      await _load();
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _note = arabicErrorOrFallback(error, 'تعذر تسجيل إجابتك دلوقتي. جرّب تاني.');
      });
    } finally {
      if (mounted) setState(() => _submittingBrain = false);
    }
  }

  Future<void> _enroll() async {
    final seasonId = _season?.seasonId ?? '';
    if (seasonId.isEmpty || _enrolling) return;
    setState(() {
      _enrolling = true;
      _note = null;
    });
    try {
      await widget.repository.enrollInSeason(seasonId);
      if (!mounted) return;
      setState(() {
        _note = 'انضميت للموسم. نقاطك في الموسم هتظهر في اللوحة.';
      });
      await _load();
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _note = arabicErrorOrFallback(error, 'تعذر الانضمام للموسم دلوقتي. جرّب تاني.');
      });
    } finally {
      if (mounted) setState(() => _enrolling = false);
    }
  }

  void _openMember(SeasonEntry entry) {
    Navigator.of(context).push(
      QsRoute<void>(
        builder: (_) => PublicProfileScreen(
          repository: widget.repository,
          userId: entry.userId,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    return Scaffold(
      backgroundColor: t.paper,
      appBar: AppBar(title: const Text('الحافز والموسم')),
      body: QsPaper(
        child: _loading && _motivation == null && _season == null
            ? const Padding(
                padding: EdgeInsets.all(QsSpace.page),
                child: QsPageSkeleton(label: 'جارٍ تحميل الحافز والموسم…'),
              )
            : RefreshIndicator(
                onRefresh: _load,
                child: RewardsDepthView(
                  motivation: _motivation,
                  motivationError: _motivationError,
                  season: _season,
                  seasonError: _seasonError,
                  xp: _xp,
                  brainController: _brainController,
                  checkingIn: _checkingIn,
                  submittingBrain: _submittingBrain,
                  enrolling: _enrolling,
                  note: _note,
                  onCheckIn: _checkIn,
                  onSubmitBrain: _submitBrain,
                  onEnroll: _enroll,
                  onRetry: _load,
                  onOpenMember: _openMember,
                ),
              ),
      ),
    );
  }
}

/// The rewards-depth surface, pure for captures. A null section with an
/// error renders its unavailable card; a null section without one is
/// still loading and renders a skeleton.
class RewardsDepthView extends StatelessWidget {
  const RewardsDepthView({
    super.key,
    required this.motivation,
    required this.season,
    required this.xp,
    required this.brainController,
    required this.onCheckIn,
    required this.onSubmitBrain,
    required this.onEnroll,
    required this.onRetry,
    required this.onOpenMember,
    this.motivationError,
    this.seasonError,
    this.checkingIn = false,
    this.submittingBrain = false,
    this.enrolling = false,
    this.note,
  });

  final MotivationStatus? motivation;
  final String? motivationError;
  final SeasonBoard? season;
  final String? seasonError;
  final int? xp;
  final TextEditingController brainController;
  final bool checkingIn;
  final bool submittingBrain;
  final bool enrolling;
  final String? note;
  final VoidCallback onCheckIn;
  final VoidCallback onSubmitBrain;
  final VoidCallback onEnroll;
  final VoidCallback onRetry;
  final ValueChanged<SeasonEntry> onOpenMember;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    var index = 0;
    QsRise rise(Widget child) => QsRise(index: index++, child: child);
    return ListView(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsetsDirectional.fromSTEB(
          QsSpace.page, QsSpace.lg, QsSpace.page, QsSpace.xl),
      children: [
        rise(Text('الحافز والموسم', style: QsType.hero(t))),
        const SizedBox(height: 8),
        rise(Text(
          'سلسلة حضورك، سؤال ذهن كل يوم، ساعة الحظ، خريطة مستوياتك، ولوحة الموسم — كلها من بيانات حسابك الحقيقية.',
          style: QsType.body(t),
        )),
        if (note != null) ...[
          const SizedBox(height: QsSpace.md),
          rise(QsCard(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(Icons.info_outline_rounded, size: 20, color: t.accent),
                const SizedBox(width: 10),
                Expanded(child: Text(note!, style: QsType.small(t))),
              ],
            ),
          )),
        ],
        const SizedBox(height: QsSpace.lg),
        if (motivation == null)
          rise(_UnavailableCard(
            title: 'الحافز مش متاح دلوقتي',
            body: motivationError ??
                'تعذر تحميل السلسلة وتحدي الذهن دلوقتي. جرّب تاني بعد شوية.',
            onRetry: onRetry,
          ))
        else ...[
          rise(_StreakCard(
            streak: motivation!.streak,
            checkingIn: checkingIn,
            onCheckIn: onCheckIn,
          )),
          const SizedBox(height: QsSpace.md),
          rise(_BrainCard(
            brain: motivation!.brain,
            controller: brainController,
            submitting: submittingBrain,
            onSubmit: onSubmitBrain,
          )),
          const SizedBox(height: QsSpace.md),
          rise(_HappyHourCard(happyHour: motivation!.happyHour)),
        ],
        const SizedBox(height: QsSpace.lg),
        rise(const QsSectionHeader(
          title: 'خريطة المستويات',
          subtitle: 'مستويات الموقع من ١ لـ ١٠٠، بعتبات XP نفسها.',
        )),
        const SizedBox(height: QsSpace.md),
        rise(_LevelRoadmapCard(xp: xp)),
        const SizedBox(height: QsSpace.lg),
        rise(const QsSectionHeader(title: 'لوحة الموسم')),
        const SizedBox(height: QsSpace.md),
        if (season == null)
          rise(_UnavailableCard(
            title: 'لوحة الموسم مش متاحة دلوقتي',
            body:
                seasonError ?? 'تعذر تحميل الموسم دلوقتي. جرّب تاني بعد شوية.',
            onRetry: onRetry,
          ))
        else
          rise(_SeasonCard(
            season: season!,
            enrolling: enrolling,
            onEnroll: onEnroll,
            onOpenMember: onOpenMember,
          )),
      ],
    );
  }
}

class _UnavailableCard extends StatelessWidget {
  const _UnavailableCard({
    required this.title,
    required this.body,
    required this.onRetry,
  });

  final String title;
  final String body;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    return QsErrorState(title: title, body: body, onRetry: onRetry);
  }
}

class _StreakCard extends StatelessWidget {
  const _StreakCard({
    required this.streak,
    required this.checkingIn,
    required this.onCheckIn,
  });

  final StreakStatus streak;
  final bool checkingIn;
  final VoidCallback onCheckIn;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    final currentStreak = streak.currentStreak < 0 ? 0 : streak.currentStreak;
    final longestStreak = streak.longestStreak < 0 ? 0 : streak.longestStreak;
    final protectionDays =
        streak.protectionDays < 0 ? 0 : streak.protectionDays;
    return QsCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              const QsIconTile(
                  icon: Icons.local_fire_department_rounded, size: 48),
              const SizedBox(width: QsSpace.sm),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('سلسلة الحضور', style: QsType.cardTitle(t)),
                    Text(
                      currentStreak == 0
                          ? 'لسه مفيش سلسلة. سجّل حضورك النهاردة وابدأ.'
                          : 'سلسلتك $currentStreak يوم، وأطول سلسلة $longestStreak يوم.',
                      style: QsType.small(t),
                    ),
                  ],
                ),
              ),
              QsCountUp(value: currentStreak),
            ],
          ),
          const SizedBox(height: QsSpace.md),
          Row(
            children: [
              Icon(Icons.shield_rounded, size: 18, color: t.accent),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  protectionDays == 0
                      ? 'مفيش أيام حماية دلوقتي. كل ٧ أيام سلسلة بتكسب يوم حماية، لحد يومين.'
                      : 'عندك $protectionDays ${protectionDays == 1 ? 'يوم حماية' : 'يومي حماية'}: لو فاتك يوم، السلسلة بتكمل بدل ما تتقطع.',
                  style: QsType.small(t),
                ),
              ),
            ],
          ),
          const SizedBox(height: QsSpace.md),
          if (streak.checkedInToday)
            Row(
              children: [
                Icon(Icons.verified_rounded, color: t.success, size: 20),
                const SizedBox(width: 8),
                Expanded(
                  child: Text('حضور النهاردة متسجل. تعالى بكره تكمل السلسلة.',
                      style: QsType.body(t)),
                ),
              ],
            )
          else
            QsPrimaryButton(
              label: 'سجّل حضور النهاردة',
              icon: Icons.how_to_reg_rounded,
              busy: checkingIn,
              onPressed: checkingIn ? null : onCheckIn,
            ),
          const SizedBox(height: 8),
          Text(
            'نقاط الحضور بتكبر مع السلسلة: ٥، ثم ٢٠، ثم ٥٠، ثم ١٠٠، ثم ٢٠٠ نقطة.',
            style: QsType.micro(t),
          ),
        ],
      ),
    );
  }
}

class _BrainCard extends StatelessWidget {
  const _BrainCard({
    required this.brain,
    required this.controller,
    required this.submitting,
    required this.onSubmit,
  });

  final BrainChallenge brain;
  final TextEditingController controller;
  final bool submitting;
  final VoidCallback onSubmit;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    return QsCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              const QsIconTile(icon: Icons.psychology_rounded, size: 48),
              const SizedBox(width: QsSpace.sm),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('تحدي الذهن اليومي', style: QsType.cardTitle(t)),
                    Text('سؤال واحد، محاولة واحدة، ٢٠ نقطة لو صح.',
                        style: QsType.small(t)),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: QsSpace.md),
          if (brain.question.isNotEmpty)
            Text(brain.question, style: QsType.body(t)),
          const SizedBox(height: QsSpace.md),
          if (brain.attempted)
            Row(
              children: [
                Icon(Icons.verified_rounded, color: t.success, size: 20),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                      'محاولة النهاردة اتسجلت. سؤال جديد بكره في نفس المعاد.',
                      style: QsType.body(t)),
                ),
              ],
            )
          else ...[
            TextField(
              controller: controller,
              textInputAction: TextInputAction.done,
              decoration: const InputDecoration(
                labelText: 'إجابتك',
                hintText: 'اكتب الإجابة زي ما هي',
                prefixIcon: Icon(Icons.edit_rounded),
              ),
              onSubmitted: (_) => onSubmit(),
            ),
            const SizedBox(height: QsSpace.md),
            QsPrimaryButton(
              label: 'إرسال الإجابة',
              icon: Icons.send_rounded,
              busy: submitting,
              onPressed: submitting ? null : onSubmit,
            ),
          ],
        ],
      ),
    );
  }
}

class _HappyHourCard extends StatelessWidget {
  const _HappyHourCard({required this.happyHour});

  final HappyHour happyHour;

  String _multiplierLabel(double multiplier) {
    if (!multiplier.isFinite || multiplier <= 0) return '—';
    return multiplier.toStringAsFixed(multiplier % 1 == 0 ? 0 : 1);
  }

  String _hourLabel(int hour) {
    final normalized = hour % 24;
    if (normalized == 0) return '١٢ بالليل';
    if (normalized < 12) return '$normalized صباحًا';
    if (normalized == 12) return '١٢ ظهرًا';
    return '${normalized - 12} مساءً';
  }

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    final active = happyHour.isHappyHour;
    return QsCard(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          QsIconTile(
            icon: active ? Icons.celebration_rounded : Icons.schedule_rounded,
            size: 48,
          ),
          const SizedBox(width: QsSpace.sm),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Flexible(
                      child: Text('ساعة الحظ', style: QsType.cardTitle(t)),
                    ),
                    const SizedBox(width: 8),
                    QsPill(
                      label: active ? 'شغالة دلوقتي' : 'مش شغالة دلوقتي',
                      tone: active ? QsPillTone.brass : QsPillTone.neutral,
                    ),
                  ],
                ),
                const SizedBox(height: 4),
                Text(
                  'نافذتها من ${_hourLabel(happyHour.startHour)} لـ ${_hourLabel(happyHour.endHour)} بتوقيت القاهرة، والمضاعف المعلن في إعدادات المنصة ×${_multiplierLabel(happyHour.multiplier)}. المضاعف ده لسه مش مطبق على أي نقاط بتتكسب، فمش هنوعدك بنقاط مضاعفة لحد ما يشتغل فعليًا.',
                  style: QsType.small(t),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _LevelRoadmapCard extends StatelessWidget {
  const _LevelRoadmapCard({required this.xp});

  final int? xp;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    final value = xp;
    if (value == null) {
      return QsCard(
        child: Text(
          'تعذر قراءة XP حسابك دلوقتي، فالخريطة مستنية رقمك الحقيقي بدل ما تخمنه.',
          style: QsType.small(t),
        ),
      );
    }
    final safeValue = value < 0 ? 0 : value;
    final rawLevel = LevelRoadmap.levelForXp(safeValue);
    final level = rawLevel < 1 ? 1 : (rawLevel > 100 ? 100 : rawLevel);
    final nextLevel = level >= 100 ? null : level + 1;
    final currentThreshold = LevelRoadmap.thresholds[level];
    final nextThreshold =
        nextLevel == null ? null : LevelRoadmap.thresholds[nextLevel];
    return QsCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              const QsIconTile(icon: Icons.map_rounded, size: 48),
              const SizedBox(width: QsSpace.sm),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'مستوى $level · ${LevelRoadmap.divisionTitle(level)}',
                      style: QsType.cardTitle(t),
                    ),
                    QsBidiText('$safeValue XP', style: QsType.small(t)),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: QsSpace.md),
          if (nextLevel != null && nextThreshold != null) ...[
            QsProgressBar(
              value: safeValue - currentThreshold,
              total: nextThreshold - currentThreshold,
              remainingLabel:
                  'باقي ${nextThreshold - safeValue} XP لمستوى $nextLevel',
            ),
            const SizedBox(height: QsSpace.md),
          ] else
            Text('وصلت لقمة المدار: مستوى ١٠٠.', style: QsType.body(t)),
          for (var division = 0; division < 10; division++)
            _DivisionRow(
              division: division,
              currentLevel: level,
              xp: safeValue,
            ),
          const SizedBox(height: QsSpace.sm),
          Text(
            'المستوى ١٠٠ بيتحسب عند ١٠٠٠٠٠٠ XP، وهو سقف الخريطة كلها.',
            style: QsType.micro(t),
          ),
        ],
      ),
    );
  }
}

class _DivisionRow extends StatelessWidget {
  const _DivisionRow({
    required this.division,
    required this.currentLevel,
    required this.xp,
  });

  final int division;
  final int currentLevel;
  final int xp;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    final firstLevel = division * 10 + 1;
    final lastLevel = division * 10 + 10;
    final reached = xp >= LevelRoadmap.thresholds[firstLevel];
    final isCurrent = LevelRoadmap.divisionForLevel(currentLevel) == division;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Row(
        children: [
          Icon(
            isCurrent
                ? Icons.my_location_rounded
                : reached
                    ? Icons.verified_rounded
                    : Icons.lock_outline_rounded,
            size: 19,
            color: isCurrent
                ? t.accent
                : reached
                    ? t.success
                    : t.inkFaint,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              LevelRoadmap.divisionTitles[division],
              style: QsType.body(t).copyWith(
                fontWeight: isCurrent ? FontWeight.w800 : FontWeight.w500,
                color: reached || isCurrent ? t.ink : t.inkFaint,
              ),
            ),
          ),
          QsBidiText(
            '$firstLevel–$lastLevel',
            style: QsType.micro(t),
          ),
          const SizedBox(width: 10),
          QsBidiText(
            // The web thresholds overshoot a million before level 100
            // and level 100 itself is pinned at 1,000,000 XP, so the
            // printed gate never claims more than the summit costs.
            '${LevelRoadmap.thresholds[firstLevel] > 1000000 ? 1000000 : LevelRoadmap.thresholds[firstLevel]} XP',
            style: QsType.micro(t),
          ),
        ],
      ),
    );
  }
}

class _SeasonCard extends StatelessWidget {
  const _SeasonCard({
    required this.season,
    required this.enrolling,
    required this.onEnroll,
    required this.onOpenMember,
  });

  final SeasonBoard season;
  final bool enrolling;
  final VoidCallback onEnroll;
  final ValueChanged<SeasonEntry> onOpenMember;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    if (!season.hasSeason) {
      return const QsEmptyState(
        icon: Icons.emoji_events_outlined,
        title: 'مفيش موسم شغال دلوقتي',
        body:
            'لما يبدأ موسم جديد، لوحته هتظهر هنا وتقدر تنضم وتتنافس على الترتيب.',
      );
    }
    return QsCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              const QsIconTile(icon: Icons.emoji_events_rounded, size: 48),
              const SizedBox(width: QsSpace.sm),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      season.name.isEmpty ? 'موسم شغال' : season.name,
                      style: QsType.cardTitle(t),
                    ),
                    Text(
                      '${season.membersCount < 0 ? 0 : season.membersCount} عضو منضم${(season.maxParticipants == null || season.maxParticipants! < 0) ? '' : ' من ${season.maxParticipants}'}${(season.myRank == null || season.myRank! < 1) ? '' : ' · ترتيبك ${season.myRank}'}',
                      style: QsType.small(t),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: QsSpace.md),
          if (!season.enrolled) ...[
            QsPrimaryButton(
              label: 'انضم للموسم',
              icon: Icons.how_to_reg_rounded,
              busy: enrolling,
              onPressed: enrolling ? null : onEnroll,
            ),
            const SizedBox(height: QsSpace.md),
          ] else
            Row(
              children: [
                Icon(Icons.verified_rounded, color: t.success, size: 20),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    season.myScore == null
                        ? 'أنت منضم للموسم.'
                        : 'أنت منضم للموسم، ونقاطك فيه ${season.myScore! < 0 ? 0 : season.myScore}.',
                    style: QsType.body(t),
                  ),
                ),
              ],
            ),
          if (season.entries.isEmpty) ...[
            const SizedBox(height: QsSpace.md),
            Text(
              'لسه مفيش أعضاء في اللوحة. كن أول اسم يظهر فيها.',
              style: QsType.small(t),
            ),
          ] else ...[
            const SizedBox(height: QsSpace.sm),
            for (final entry in season.entries)
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    SizedBox(
                      width: 30,
                      child: QsBidiText('${entry.rank}',
                          textAlign: TextAlign.center,
                          style: QsType.cardTitle(t).copyWith(
                            color: entry.rank <= 3 ? t.accent : t.inkFaint,
                          )),
                    ),
                    QsAvatar(
                      photoUrl: entry.photoUrl,
                      name: entry.name,
                      radius: 18,
                    ),
                  ],
                ),
                title: Row(
                  children: [
                    Flexible(
                      child: Text(
                        entry.name.isEmpty ? 'عضو QuizSpace' : entry.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: QsType.body(t).copyWith(
                          fontWeight:
                              entry.isSelf ? FontWeight.w800 : FontWeight.w500,
                        ),
                      ),
                    ),
                    if (entry.isSelf) ...[
                      const SizedBox(width: 6),
                      const QsPill(label: 'أنت', tone: QsPillTone.neutral),
                    ],
                  ],
                ),
                subtitle: Text(
                  '${entry.quizzesCompleted} اختبار مكتمل في الموسم',
                  style: QsType.micro(t),
                ),
                trailing: QsBidiText('${entry.totalScore}',
                    style: QsType.cardTitle(t)),
                onTap:
                    entry.customId.isEmpty ? null : () => onOpenMember(entry),
              ),
          ],
        ],
      ),
    );
  }
}
