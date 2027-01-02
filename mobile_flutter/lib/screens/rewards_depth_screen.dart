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
import '../models/leveling.dart';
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

  /// Bumped when the repository (account) under this State changes:
  /// an action started for the old account must not land its note,
  /// busy flag or reload on the new account's screen.
  int _accountEpoch = 0;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(RewardsDepthScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.repository != widget.repository) {
      // Account switch reusing this State: the previous account's
      // streak, season, XP and half-typed brain answer must not
      // carry over, and in-flight work for it must not land.
      _accountEpoch++;
      _loadGeneration++;
      _motivation = null;
      _motivationError = null;
      _season = null;
      _seasonError = null;
      _xp = null;
      _note = null;
      _checkingIn = false;
      _submittingBrain = false;
      _enrolling = false;
      _brainController.clear();
      _load();
    }
  }

  @override
  void dispose() {
    _brainController.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    if (!mounted) return;
    final generation = ++_loadGeneration;
    // Already showing the loading state: a second setState here
    // rebuilds the whole surface for no visible change.
    if (!_loading) setState(() => _loading = true);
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
      // A failed refresh keeps the last loaded sections (the view
      // flags them stale) instead of replacing real content with an
      // error card; only a section that never loaded shows the error
      // as its whole body. A failed XP read likewise keeps the last
      // known XP rather than blanking the roadmap.
      if (motivation != null || _motivation == null) {
        _motivation = motivation;
      }
      _motivationError = motivationError;
      if (season != null || _season == null) {
        _season = season;
      }
      _seasonError = seasonError;
      if (xp != null) _xp = xp < 0 ? 0 : xp;
      _loading = false;
    });
  }

  Future<void> _checkIn() async {
    if (_checkingIn) return;
    final epoch = _accountEpoch;
    setState(() {
      _checkingIn = true;
      _note = null;
    });
    try {
      final result = await widget.repository.checkInStreak();
      if (!mounted || epoch != _accountEpoch) return;
      // Mark today claimed locally before reloading: if the reload
      // fails and keeps the stale card, the button must not come
      // back inviting a second check-in.
      final current = _motivation;
      if (current != null && !current.streak.checkedInToday) {
        _motivation = MotivationStatus(
          streak: StreakStatus(
            currentStreak: result.streak < 0
                ? current.streak.currentStreak
                : result.streak,
            longestStreak: current.streak.longestStreak,
            protectionDays: current.streak.protectionDays,
            checkedInToday: true,
          ),
          brain: current.brain,
          happyHour: current.happyHour,
          referralsUsed: current.referralsUsed,
          referralsTotal: current.referralsTotal,
        );
      }
      // Busy stays up through the reload: clearing it first would
      // re-enable the button over the stale un-claimed card.
      setState(() {
        _note = result.alreadyCheckedIn
            ? 'حضور النهاردة متسجل أصلًا. سلسلتك ${result.streak < 0 ? 0 : result.streak} يوم.'
            : 'اتسجل حضورك. سلسلتك ${result.streak < 0 ? 0 : result.streak} يوم وخدت ${result.points < 0 ? 0 : result.points} نقطة.${result.usedProtection ? ' استخدمت يوم حماية عشان السلسلة متتقطعش.' : ''}${result.earnedProtection ? ' وكسبت يوم حماية جديد.' : ''}';
      });
      await _load();
    } catch (error) {
      if (!mounted || epoch != _accountEpoch) return;
      setState(() {
        _note = arabicErrorOrFallback(
            error, 'تعذر تسجيل حضور اليوم دلوقتي. جرّب تاني.');
      });
    } finally {
      if (mounted && epoch == _accountEpoch) {
        setState(() => _checkingIn = false);
      }
    }
  }

  Future<void> _submitBrain() async {
    final answer = _brainController.text.trim();
    if (_submittingBrain) return;
    if (answer.isEmpty) {
      // Never a silent no-op: the tap did nothing, say why.
      setState(() => _note = 'اكتب إجابتك الأول، وبعدين ابعتها.');
      return;
    }
    final epoch = _accountEpoch;
    setState(() {
      _submittingBrain = true;
      _note = null;
    });
    try {
      final result = await widget.repository.submitBrainChallenge(answer);
      if (!mounted || epoch != _accountEpoch) return;
      // The attempt is spent locally too, so a failed reload keeping
      // the stale card cannot offer the input again.
      final current = _motivation;
      if (current != null && !current.brain.attempted) {
        _motivation = MotivationStatus(
          streak: current.streak,
          brain: BrainChallenge(
            question: current.brain.question,
            attempted: true,
            attemptsRemaining: 0,
          ),
          happyHour: current.happyHour,
          referralsUsed: current.referralsUsed,
          referralsTotal: current.referralsTotal,
        );
      }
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
      if (!mounted || epoch != _accountEpoch) return;
      setState(() {
        _note = arabicErrorOrFallback(
            error, 'تعذر تسجيل إجابتك دلوقتي. جرّب تاني.');
      });
    } finally {
      if (mounted && epoch == _accountEpoch) {
        setState(() => _submittingBrain = false);
      }
    }
  }

  Future<void> _enroll() async {
    final seasonId = (_season?.seasonId ?? '').trim();
    if (seasonId.isEmpty || _enrolling) return;
    final epoch = _accountEpoch;
    setState(() {
      _enrolling = true;
      _note = null;
    });
    try {
      await widget.repository.enrollInSeason(seasonId);
      if (!mounted || epoch != _accountEpoch) return;
      // Mark enrolled locally so a failed reload keeping the stale
      // board cannot offer the join button a second time.
      final current = _season;
      if (current != null && !current.enrolled) {
        _season = SeasonBoard(
          seasonId: current.seasonId,
          name: current.name,
          endsAt: current.endsAt,
          membersCount: current.membersCount,
          maxParticipants: current.maxParticipants,
          entries: current.entries,
          enrolled: true,
          myRank: current.myRank,
          myScore: current.myScore,
        );
      }
      setState(() {
        _note = 'انضميت للموسم. نقاطك في الموسم هتظهر في اللوحة.';
      });
      await _load();
    } catch (error) {
      if (!mounted || epoch != _accountEpoch) return;
      setState(() {
        _note = arabicErrorOrFallback(
            error, 'تعذر الانضمام للموسم دلوقتي. جرّب تاني.');
      });
    } finally {
      if (mounted && epoch == _accountEpoch) {
        setState(() => _enrolling = false);
      }
    }
  }

  void _openMember(SeasonEntry entry) {
    Navigator.of(context).push(
      QsRoute<void>(
        builder: (_) => PublicProfileScreen(
          repository: widget.repository,
          userId: entry.userId.trim(),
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
        if (note != null && note!.trim().isNotEmpty) ...[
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
            body: (motivationError?.trim().isNotEmpty ?? false)
                ? motivationError!.trim()
                : 'تعذر تحميل السلسلة وتحدي الذهن دلوقتي. جرّب تاني بعد شوية.',
            onRetry: onRetry,
          ))
        else ...[
          if ((motivationError?.trim().isNotEmpty ?? false)) ...[
            rise(const _StaleBanner(
                text:
                    'تعذر تحديث الحافز دلوقتي، واللي شايفه آخر بيانات اتحمّلت.')),
            const SizedBox(height: QsSpace.md),
          ],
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
            body: (seasonError?.trim().isNotEmpty ?? false)
                ? seasonError!.trim()
                : 'تعذر تحميل الموسم دلوقتي. جرّب تاني بعد شوية.',
            onRetry: onRetry,
          ))
        else ...[
          if ((seasonError?.trim().isNotEmpty ?? false)) ...[
            rise(const _StaleBanner(
                text:
                    'تعذر تحديث لوحة الموسم دلوقتي، واللي شايفه آخر بيانات اتحمّلت.')),
            const SizedBox(height: QsSpace.md),
          ],
          rise(_SeasonCard(
            season: season!,
            enrolling: enrolling,
            onEnroll: onEnroll,
            onOpenMember: onOpenMember,
          )),
        ],
      ],
    );
  }
}

class _StaleBanner extends StatelessWidget {
  const _StaleBanner({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    return QsCard(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(Icons.info_outline_rounded, size: 20, color: t.accent),
          const SizedBox(width: 10),
          Expanded(child: Text(text, style: QsType.small(t))),
        ],
      ),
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
    var currentStreak = streak.currentStreak < 0 ? 0 : streak.currentStreak;
    // Checked in today with a zero streak is contradictory server
    // data; today itself is a day of the streak.
    if (streak.checkedInToday && currentStreak < 1) currentStreak = 1;
    final rawLongest = streak.longestStreak < 0 ? 0 : streak.longestStreak;
    // The longest streak can never read shorter than the current one.
    final longestStreak =
        rawLongest < currentStreak ? currentStreak : rawLongest;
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
                      : 'عندك $protectionDays ${protectionDays == 1 ? 'يوم حماية' : protectionDays == 2 ? 'يومي حماية' : 'أيام حماية'}: لو فاتك يوم، السلسلة بتكمل بدل ما تتقطع.',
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
    final question = brain.question.trim();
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
          if (question.isNotEmpty) Text(question, style: QsType.body(t)),
          const SizedBox(height: QsSpace.md),
          if (!brain.attempted && question.isEmpty)
            // No question arrived: never offer the day's single
            // attempt against a question the player cannot see.
            Text(
              'سؤال النهاردة لسه موصلش. جرّب تحدّث الصفحة بعد شوية، ومحاولتك محفوظة.',
              style: QsType.body(t),
            )
          else if (brain.attempted)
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

  static final _trailingZeros = RegExp(r'0+$');
  static final _trailingDot = RegExp(r'\.$');

  String _multiplierLabel(double multiplier) {
    if (!multiplier.isFinite || multiplier <= 0) return '—';
    // Up to two decimals, trailing zeros trimmed: rounding 2.25 to
    // one decimal misquotes the server's own config value.
    var label = multiplier.toStringAsFixed(2);
    if (label.contains('.')) {
      label = label.replaceFirst(_trailingZeros, '');
      label = label.replaceFirst(_trailingDot, '');
    }
    return label;
  }

  String? _hourLabel(int hour) {
    // An out-of-range hour is unknown, not a wrapped-around time:
    // -1 must not render as ١١ مساءً and 25 must not render as ١ صباحًا.
    if (hour < 0 || hour > 23) return null;
    if (hour == 0) return '١٢ بالليل';
    if (hour < 12) return '$hour صباحًا';
    if (hour == 12) return '١٢ ظهرًا';
    return '${hour - 12} مساءً';
  }

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    final placeholder = !happyHour.configured &&
        !happyHour.isHappyHour &&
        ((happyHour.startHour == 18 &&
                happyHour.endHour == 20 &&
                happyHour.multiplier == 2) ||
            (happyHour.startHour == 0 && happyHour.endHour == 0));
    if (placeholder) {
      // No config row backs a window: the model's defaults (18–20,
      // ×2) and an absent-fields read (0–0) are placeholders, never
      // numbers to present as the platform's schedule. A window the
      // server actually sent still shows even if it omitted the
      // configured flag.
      return QsCard(
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const QsIconTile(icon: Icons.schedule_rounded, size: 48),
            const SizedBox(width: QsSpace.sm),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('ساعة الحظ', style: QsType.cardTitle(t)),
                  const SizedBox(height: 4),
                  Text(
                    'مفيش ساعة حظ مفعّلة في إعدادات المنصة دلوقتي، فمش هنعرض معاد أو مضاعف مش موجود.',
                    style: QsType.small(t),
                  ),
                ],
              ),
            ),
          ],
        ),
      );
    }
    final active = happyHour.isHappyHour;
    final startLabel = _hourLabel(happyHour.startHour);
    final endLabel = _hourLabel(happyHour.endHour);
    final window = (startLabel == null || endLabel == null)
        ? 'نافذتها مش معلنة بمعاد واضح'
        : 'نافذتها من $startLabel لـ $endLabel بتوقيت القاهرة';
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
                  '$window، والمضاعف المعلن في إعدادات المنصة ×${_multiplierLabel(happyHour.multiplier)}. المضاعف ده لسه مش مطبق على أي نقاط بتتكسب، فمش هنوعدك بنقاط مضاعفة لحد ما يشتغل فعليًا.',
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
    // The shared ladder, not a second copy of its math: it knows the
    // raw thresholds overshoot the 1,000,000-XP summit from level 69
    // on, so remaining XP counts to the summit and the next level
    // after 68 is 100. LevelRoadmap.levelForXp alone named the level
    // but left progress counting to a threshold past the summit.
    final standing = qsLevelStanding(safeValue);
    final level = standing.level;
    final nextLevel = standing.isMax ? null : standing.nextLevel;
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
          if (nextLevel != null) ...[
            QsProgressBar(
              value: standing.intoLevel,
              total: standing.levelSpan,
              remainingLabel: 'باقي ${standing.remaining} XP لمستوى $nextLevel',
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
    // The gate is capped at the summit like the printed figure: at
    // 1,000,000 XP every division is reached, even though the raw
    // thresholds for divisions past level 68 overshoot a million.
    final gate = LevelRoadmap.thresholds[firstLevel] > 1000000
        ? 1000000
        : LevelRoadmap.thresholds[firstLevel];
    final reached = xp >= gate;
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
            // The printed gate is the capped [gate] above, so it
            // never claims more than the summit costs.
            '$gate XP',
            style: QsType.micro(t),
          ),
        ],
      ),
    );
  }
}

/// How many leaderboard rows build before «عرض المزيد»: the board is
/// server-sized, and building every row (avatar decode included)
/// inside the page's eager Column janks the first frame.
@visibleForTesting
const int seasonBoardPageSize = 20;

class _SeasonCard extends StatefulWidget {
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
  State<_SeasonCard> createState() => _SeasonCardState();
}

class _SeasonCardState extends State<_SeasonCard> {
  int _visibleCount = seasonBoardPageSize;

  @override
  void didUpdateWidget(_SeasonCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    // A different season starts from the first page again; a refresh
    // of the same season keeps how far the member expanded it.
    if (oldWidget.season.seasonId != widget.season.seasonId) {
      _visibleCount = seasonBoardPageSize;
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    final season = widget.season;
    if (season.seasonId.trim().isEmpty) {
      return const QsEmptyState(
        icon: Icons.emoji_events_outlined,
        title: 'مفيش موسم شغال دلوقتي',
        body:
            'لما يبدأ موسم جديد، لوحته هتظهر هنا وتقدر تنضم وتتنافس على الترتيب.',
      );
    }
    // Duplicate rows for one member (a join the server repeated)
    // render once, first occurrence wins; blank-id rows cannot be
    // opened or told apart, so they do not render at all.
    final seenIds = <String>{};
    final entries = <SeasonEntry>[];
    for (final entry in season.entries) {
      final id = entry.userId.trim();
      if (id.isEmpty || !seenIds.add(id)) continue;
      entries.add(entry);
    }
    final visibleEntries = entries.length <= _visibleCount
        ? entries
        : entries.sublist(0, _visibleCount);
    final members = season.membersCount < 0 ? 0 : season.membersCount;
    // A cap the member count already exceeds, or a rank beyond the
    // member count, is contradictory data: drop the impossible half
    // rather than print "١٥٠ عضو من ١٠٠".
    final maxParticipants = season.maxParticipants;
    final showCap = maxParticipants != null &&
        maxParticipants > 0 &&
        members <= maxParticipants;
    final myRank = season.myRank;
    final showRank =
        myRank != null && myRank >= 1 && (members == 0 || myRank <= members);
    final seasonName = season.name.trim();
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
                      seasonName.isEmpty ? 'موسم شغال' : seasonName,
                      style: QsType.cardTitle(t),
                    ),
                    Text(
                      '$members عضو منضم${showCap ? ' من $maxParticipants' : ''}${showRank ? ' · ترتيبك $myRank' : ''}',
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
              busy: widget.enrolling,
              onPressed: widget.enrolling ? null : widget.onEnroll,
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
          if (entries.isEmpty) ...[
            const SizedBox(height: QsSpace.md),
            Text(
              'لسه مفيش أعضاء في اللوحة. كن أول اسم يظهر فيها.',
              style: QsType.small(t),
            ),
          ] else ...[
            const SizedBox(height: QsSpace.sm),
            for (var i = 0; i < visibleEntries.length; i++)
              _SeasonEntryTile(
                key: ValueKey('season-entry-${visibleEntries[i].userId}'),
                entry: visibleEntries[i],
                fallbackRank: i + 1,
                onTap: () => widget.onOpenMember(visibleEntries[i]),
              ),
            if (visibleEntries.length < entries.length) ...[
              const SizedBox(height: QsSpace.sm),
              QsGhostButton(
                label: 'عرض المزيد من الأعضاء',
                icon: Icons.expand_more_rounded,
                onPressed: () =>
                    setState(() => _visibleCount += seasonBoardPageSize),
              ),
            ],
          ],
        ],
      ),
    );
  }
}

/// One leaderboard row. Extracted so each row's trimmed name and rank
/// are computed once, in its own build.
class _SeasonEntryTile extends StatelessWidget {
  const _SeasonEntryTile({
    super.key,
    required this.entry,
    required this.fallbackRank,
    required this.onTap,
  });

  final SeasonEntry entry;
  final int fallbackRank;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    final rank = entry.rank >= 1 ? entry.rank : fallbackRank;
    final name = entry.name.trim();
    return ListTile(
      contentPadding: EdgeInsets.zero,
      leading: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          SizedBox(
            width: 30,
            child: QsBidiText('$rank',
                textAlign: TextAlign.center,
                style: QsType.cardTitle(t).copyWith(
                  color: rank <= 3 ? t.accent : t.inkFaint,
                )),
          ),
          QsAvatar(
            photoUrl: entry.photoUrl,
            name: name,
            radius: 18,
          ),
        ],
      ),
      title: Row(
        children: [
          Flexible(
            child: Text(
              name.isEmpty ? 'عضو QuizSpace' : name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: QsType.body(t).copyWith(
                fontWeight: entry.isSelf ? FontWeight.w800 : FontWeight.w500,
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
        '${entry.quizzesCompleted < 0 ? 0 : entry.quizzesCompleted} اختبار مكتمل في الموسم',
        style: QsType.micro(t),
      ),
      trailing: QsBidiText('${entry.totalScore < 0 ? 0 : entry.totalScore}',
          style: QsType.cardTitle(t)),
      // Gate on the id the tap actually opens (userId), not customId:
      // a member without a custom id still has a profile, and a blank
      // userId opens nothing (blank-id rows never render).
      onTap: onTap,
    );
  }
}
