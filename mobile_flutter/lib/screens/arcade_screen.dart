// «مركز المكافآت والألعاب» — the arcade lobby: every game room and station
// on one paper sheet, in the games' paper-and-ink family.
//
// Play policy (owner ruling, 2026-12-13): level games — صياد الكلمات،
// كلمة السر، الكلمة الناقصة، الذاكرة الفضائية، تحدي التسلسل — are open for
// play and rewards all the time, with no daily cap and no lockout copy
// anywhere on their cards. Only عجلة الحظ and صندوق الغموض are once-only
// (one paid play per account, ever), and only their cards say so.
//
// [ArcadeScreen] owns the reads: balance, per-game progress and the local
// best/cleared caches, each fail-soft and independent — a failed read omits
// its line, it never blocks the lobby or invents a zero. [ArcadeView] stays
// pure and callback-driven, taking plain nullable values, so captures and
// tests render it without a repository.
import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../arcade/game_logos.dart';
import '../arcade/game_progress_cache.dart';
import '../data/quizspace_repository.dart';
import '../design/qs_game_type.dart';
import '../design/qs_game_widgets.dart';
import '../design/qs_motion.dart';
import '../design/qs_tokens.dart';
import '../design/qs_widgets.dart' show QsIconTile;
import '../widgets/mascot/cosmo_mascot.dart';
import 'leaderboard_screen.dart';
import 'lucky_wheel_screen.dart';
import 'memory_game_screen.dart';
import 'missing_letters_screen.dart';
import 'mystery_box_screen.dart';
import 'rewards_depth_screen.dart';
import 'secret_word_screen.dart';
import 'sequence_challenge_screen.dart';
import 'store_screen.dart';
import 'word_hunter_screen.dart';

/// Progress lines only ever move forwards: a stale or slower read can
/// never move a ladder backwards, and an unanswered read (null) leaves
/// the known value standing.
@visibleForTesting
int? arcadeMergedMax(int? current, int? value) => value == null
    ? current
    : current == null
        ? value
        : math.max(current, value);

class ArcadeScreen extends StatefulWidget {
  const ArcadeScreen({super.key, required this.repository});

  final QuizSpaceRepository repository;

  @override
  State<ArcadeScreen> createState() => _ArcadeScreenState();
}

class _ArcadeScreenState extends State<ArcadeScreen> {
  int? _stars;
  int? _coins;
  int? _hunterBest;
  int? _secretCleared;

  /// The stage كلمة السر opens next, from the same progress read. It is
  /// handed to the room as both its stage and its star-bank level:
  /// without it the room defaulted to level 1 and every clear past the
  /// first stage asked the bank to pay for the wrong level.
  int? _secretNextStage;
  bool _opening = false;
  Timer? _settleReloadTimer;
  int _reloadGeneration = 0;
  int? _missingCleared;
  int? _memoryCleared;
  int? _sequenceCleared;

  String? get _uid {
    try {
      return widget.repository.currentUser?.uid;
    } catch (_) {
      return null;
    }
  }

  /// The cache key for a [uid] captured earlier; progress never
  /// crosses accounts, and a captured guest stays the guest key.
  String _cacheKey(String base, String? uid) => gameProgressCacheKey(base, uid);

  @override
  void didUpdateWidget(covariant ArcadeScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.repository == widget.repository) return;
    // A new repository is a new session's lobby: the old account's
    // balance/progress must not sit under the new one, and reads
    // still in flight for it are stale by generation.
    _settleReloadTimer?.cancel();
    _stars = null;
    _coins = null;
    _hunterBest = null;
    _secretCleared = null;
    _secretNextStage = null;
    _missingCleared = null;
    _memoryCleared = null;
    _sequenceCleared = null;
    unawaited(_reload());
  }

  @override
  void initState() {
    super.initState();
    _reload();
  }

  /// Every read stands alone: one failure omits only its own line.
  /// A reload that lands after a newer one started is stale and
  /// discarded by generation, and progress lines merge by max so a
  /// stale read can never move a ladder backwards.
  Future<void> _reload() async {
    final generation = ++_reloadGeneration;
    final repository = widget.repository;
    // Whose lobby this read is for: an account switch mid-read makes
    // every line stale, however fresh the generation is — merged-max
    // progress from the old account must never unlock the new one's.
    final uid = _uid;
    bool stale() => !mounted || generation != _reloadGeneration || _uid != uid;
    Future<void> guard(Future<void> Function() read) async {
      try {
        await read();
      } catch (_) {
        // Fail soft: the lobby and the other lines carry on.
      }
    }

    // One prefs read shared by every cache line below, instead of four
    // separate getInstance() round-trips racing each other.
    final prefsFuture = SharedPreferences.getInstance();
    // A line whose merged value did not move must not rebuild the whole
    // lobby: the settle re-read after a room usually answers with the
    // same numbers, and each setState here repaints every visible card.
    void apply(int? current, int? value, void Function(int?) assign) {
      final merged = arcadeMergedMax(current, value);
      if (merged == current) return;
      setState(() => assign(merged));
    }

    await Future.wait([
      guard(() async {
        final balance = await repository.loadRewardBalance();
        if (stale()) return;
        if (balance.stars == _stars && balance.coins == _coins) return;
        setState(() {
          _stars = balance.stars;
          _coins = balance.coins;
        });
      }),
      guard(() async {
        final progress = await repository.loadSecretWordProgress();
        if (stale() || progress == null) return;
        final cleared =
            arcadeMergedMax(_secretCleared, progress.cleared.length);
        final next = arcadeMergedMax(_secretNextStage, progress.nextStage);
        if (cleared == _secretCleared && next == _secretNextStage) return;
        setState(() {
          _secretCleared = cleared;
          _secretNextStage = next;
        });
      }),
      guard(() async {
        final value = await _loadCleared(repository, 'missing_letters',
            'qs_missing_letters_cleared', uid, prefsFuture);
        if (stale()) return;
        apply(_missingCleared, value, (v) => _missingCleared = v);
      }),
      guard(() async {
        final value = await _loadCleared(repository, 'cosmic_match',
            'qs_cosmic_match_cleared', uid, prefsFuture);
        if (stale()) return;
        apply(_memoryCleared, value, (v) => _memoryCleared = v);
      }),
      guard(() async {
        final value = await _loadCleared(repository, 'sequence_challenge',
            'qs_sequence_challenge_cleared', uid, prefsFuture);
        if (stale()) return;
        apply(_sequenceCleared, value, (v) => _sequenceCleared = v);
      }),
      guard(() async {
        // Word hunter has no ladder; its progress is the local best score,
        // with the server read kept so a future stars line has its source.
        await repository.loadGameProgress('word_hunter');
        final prefs = await prefsFuture;
        final best = prefs.getInt(_cacheKey('qs_word_hunter_best', uid));
        if (stale()) return;
        apply(_hunterBest, best, (v) => _hunterBest = v);
      }),
    ]);
  }

  /// Cleared levels for one ladder game: the further of the server row and
  /// the on-device cache wins; neither answering leaves the line absent.
  Future<int?> _loadCleared(
      QuizSpaceRepository repository,
      String game,
      String cacheKey,
      String? uid,
      Future<SharedPreferences> prefsFuture) async {
    int? server;
    int? local;
    try {
      server = (await repository.loadGameProgress(game))?.clearedLevels;
    } catch (_) {
      server = null;
    }
    try {
      final prefs = await prefsFuture;
      // The captured account's copy, even if the sign-in changed
      // while the server read was in flight.
      local = prefs.getInt(_cacheKey(cacheKey, uid));
    } catch (_) {
      local = null;
    }
    final known =
        [server, local].whereType<int>().where((v) => v >= 0).toList();
    if (known.isEmpty) return null;
    return known.reduce(math.max);
  }

  /// Pushes a room on the house pattern and refreshes the lobby on return,
  /// so progress and balance reflect the game just played.
  Future<void> _open(Widget screen) async {
    // A double-tap must not stack two rooms (the second one-shot room
    // would offer its button again).
    if (_opening) return;
    _opening = true;
    try {
      await Navigator.of(context).push(
        QsRoute<void>(
          builder: (_) => Scaffold(body: SafeArea(child: screen)),
        ),
      );
    } catch (_) {
      // The room never opened (navigator gone mid-tap): no unhandled
      // async error out of a tap, and the lobby stays usable.
      return;
    } finally {
      _opening = false;
    }
    if (!mounted) return;
    await _reload();
    // A settle that was still in flight when the member left lands
    // after this read; one delayed re-read catches its coins/stars.
    _settleReloadTimer?.cancel();
    _settleReloadTimer = Timer(const Duration(seconds: 3), () {
      if (mounted) unawaited(_reload());
    });
  }

  @override
  void dispose() {
    _settleReloadTimer?.cancel();
    super.dispose();
  }

  int? _continueLevel(int? cleared, int total) =>
      cleared == null ? null : (cleared + 1).clamp(1, total);

  @override
  Widget build(BuildContext context) {
    final repository = widget.repository;
    return ArcadeView(
      stars: _stars,
      coins: _coins,
      hunterBest: _hunterBest,
      secretCleared: _secretCleared,
      missingCleared: _missingCleared,
      memoryCleared: _memoryCleared,
      sequenceCleared: _sequenceCleared,
      onOpenWordHunter: (_) => _open(WordHunterScreen(repository: repository)),
      onOpenSecretWord: (_) => _open(SecretWordScreen(
        repository: repository,
        // The actual stage, so the clear pays for the level being
        // played — not the constructor's level-1 default. Unknown progress
        // (the read failed) leaves the room to open from its own copy.
        level: _secretNextStage ?? 1,
        stageNumber: _secretNextStage,
      )),
      onOpenMissingLetters: (_) => _open(MissingLettersScreen(
        repository: repository,
        initialLevel: _continueLevel(_missingCleared, 30),
      )),
      onOpenMemory: (_) => _open(MemoryGameScreen(
        repository: repository,
        initialLevel: _continueLevel(_memoryCleared, 10),
      )),
      onOpenSequence: (_) => _open(SequenceChallengeScreen(
        repository: repository,
        initialLevel: _continueLevel(_sequenceCleared, 20),
      )),
      onOpenWheel: (_) {
        // The spin belongs to the account that opened the room: if
        // the sign-in changed while the wheel sat open, this visit
        // must not spend (or show) another account's one spin.
        final uid = _uid;
        _open(LuckyWheelScreen(spin: () async {
          if (_uid != uid) {
            throw const MobileSessionException(
                'اتغيّر الحساب، اخرج وادخل تاني عشان تلف العجلة.');
          }
          return repository.claimLuckyWheel();
        }));
      },
      onOpenMysteryBox: (_) => _open(MysteryBoxScreen(repository: repository)),
      onOpenLeaderboard: (_) =>
          _open(LeaderboardScreen(repository: repository)),
      onOpenStore: (_) => _open(StoreScreen(repository: repository)),
      onOpenRewardsDepth: (_) =>
          _open(RewardsDepthScreen(repository: repository)),
    );
  }
}

/// The pure lobby. Progress values are nullable plain numbers: null means
/// the read has not answered (or failed) and the card shows no progress
/// line at all — never a skeleton, never a guessed zero.
class ArcadeView extends StatelessWidget {
  const ArcadeView({
    super.key,
    required this.onOpenWordHunter,
    required this.onOpenSecretWord,
    required this.onOpenMissingLetters,
    required this.onOpenMemory,
    required this.onOpenSequence,
    required this.onOpenWheel,
    required this.onOpenMysteryBox,
    required this.onOpenLeaderboard,
    required this.onOpenStore,
    this.onOpenRewardsDepth,
    this.stars,
    this.coins,
    this.hunterBest,
    this.secretCleared,
    this.missingCleared,
    this.memoryCleared,
    this.sequenceCleared,
  });

  final void Function(BuildContext context) onOpenWordHunter;
  final void Function(BuildContext context) onOpenSecretWord;
  final void Function(BuildContext context) onOpenMissingLetters;
  final void Function(BuildContext context) onOpenMemory;
  final void Function(BuildContext context) onOpenSequence;
  final void Function(BuildContext context) onOpenWheel;
  final void Function(BuildContext context) onOpenMysteryBox;
  final void Function(BuildContext context) onOpenLeaderboard;
  final void Function(BuildContext context) onOpenStore;

  /// Streak / brain / happy hour / roadmap / season board. Optional so
  /// older captures render the lobby without the card.
  final void Function(BuildContext context)? onOpenRewardsDepth;

  /// Balance HUD, shown only when the balance read answered.
  final int? stars;
  final int? coins;

  /// صياد الكلمات best score on this device.
  final int? hunterBest;

  /// Stages cleared in كلمة السر, of 30.
  final int? secretCleared;

  /// Levels cleared: الكلمة الناقصة of 30, الذاكرة الفضائية of 10,
  /// تحدي التسلسل of 20.
  final int? missingCleared;
  final int? memoryCleared;
  final int? sequenceCleared;

  static String? _ladderLine(int? cleared, int total) {
    if (cleared == null) return null;
    // A broken payload's negative count is not a rung to print.
    final known = cleared.clamp(0, total);
    if (known >= total) return 'خلصت كل المستويات، واللعب لسه مفتوح';
    return 'وصلت للمستوى ${known + 1} من $total';
  }

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    final g = context.qsGame;
    // Builders, not widgets: constructing every card up front defeated
    // the ListView.builder below — below-fold cards (logo painters,
    // pressables, QsRise tickers) now build only as they near the
    // viewport, and each card's tap gets its own item context.
    final cardBuilders = <Widget Function(BuildContext)>[
      (context) => _LobbyCard(
            logo: const QsWordHunterLogo(size: 60),
            title: 'صياد الكلمات',
            description: 'كوّن الكلمة المطلوبة من الحروف قبل انتهاء الوقت.',
            progress: hunterBest != null && hunterBest! > 0
                ? 'أفضل نتيجة على جهازك: $hunterBest'
                : null,
            reward: 'نجوم وعملات كل جولة',
            action: 'ابدأ اللعب',
            onTap: () => onOpenWordHunter(context),
          ),
      (context) => _LobbyCard(
            logo: const QsSecretWordLogo(size: 60),
            title: 'كلمة السر',
            description: 'ابحث عن الكلمات المخبّية في الشبكة واكشف كلمة السر.',
            progress: secretCleared == null
                ? null
                : secretCleared! >= 30
                    ? 'خلصت كل المراحل، واللعب لسه مفتوح'
                    : 'خلصت ${secretCleared!.clamp(0, 30)} من 30 مرحلة',
            reward: 'نجوم وعملات كل جولة',
            action: 'ابدأ اللعب',
            onTap: () => onOpenSecretWord(context),
          ),
      (context) => _LobbyCard(
            logo: const QsMissingWordLogo(size: 60),
            title: 'الكلمة الناقصة',
            description: 'كمّل الحروف الناقصة من البنك وخلّص الكلمة.',
            progress: _ladderLine(missingCleared, 30),
            reward: 'نجوم وعملات كل جولة',
            action: 'ابدأ اللعب',
            onTap: () => onOpenMissingLetters(context),
          ),
      (context) => _LobbyCard(
            logo: const QsMemoryLogo(size: 60),
            title: 'الذاكرة الفضائية',
            description: 'طابق أزواج البطاقات، والكومبو بيزوّد نقاطك.',
            progress: _ladderLine(memoryCleared, 10),
            reward: 'نجوم وعملات كل جولة',
            action: 'ابدأ اللعب',
            onTap: () => onOpenMemory(context),
          ),
      (context) => _LobbyCard(
            logo: const QsSequenceLogo(size: 60),
            title: 'تحدي التسلسل',
            description: 'شوف ترتيب الومضات وكرّره بنفس الترتيب.',
            progress: _ladderLine(sequenceCleared, 20),
            reward: 'نجوم وعملات كل جولة',
            action: 'ابدأ اللعب',
            onTap: () => onOpenSequence(context),
          ),
      (context) => _LobbyCard(
            logo: const QsLuckyWheelLogo(size: 60),
            title: 'عجلة الحظ',
            description: 'لف العجلة واكسب جايزة من السيرفر.',
            progress: 'مرة واحدة بس',
            reward: 'عملات وخبرة',
            action: 'ابدأ اللعب',
            onTap: () => onOpenWheel(context),
          ),
      (context) => _LobbyCard(
            logo: const QsMysteryBoxLogo(size: 60),
            title: 'صندوق الغموض',
            description: 'افتح الصندوق واكسب جايزة من السيرفر.',
            progress: 'مرة واحدة بس',
            reward: 'عملات وخبرة',
            action: 'ابدأ اللعب',
            onTap: () => onOpenMysteryBox(context),
          ),
      (context) => _LobbyCard(
            logo: const QsLeaderboardLogo(size: 60),
            title: 'لوحة المتصدرين',
            description: 'ترتيب اللاعبين بالنقاط والدقة.',
            reward: 'ترتيب حي',
            rewardIcon: Icons.emoji_events_rounded,
            action: 'افتح اللوحة',
            onTap: () => onOpenLeaderboard(context),
          ),
      if (onOpenRewardsDepth != null)
        (context) => _LobbyCard(
              logo: const QsIconTile(
                  icon: Icons.local_fire_department_rounded, size: 60),
              title: 'الحافز والموسم',
              description: 'سلسلة حضورك وتحدي الذهن وساعة الحظ ولوحة الموسم.',
              reward: 'نقاط كل يوم',
              rewardIcon: Icons.psychology_rounded,
              action: 'افتح الحافز',
              onTap: () => onOpenRewardsDepth!(context),
            ),
      (context) => _LobbyCard(
            logo: const _StoreMark(size: 60),
            title: 'المتجر',
            description: 'حوّل نجومك لعملات واشتري من المتجر.',
            reward: '20 عملة للنجمة',
            rewardIcon: Icons.paid_rounded,
            action: 'افتح المتجر',
            onTap: () => onOpenStore(context),
          ),
    ];

    final header = QsRise(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              // كوزمو في دايرته بيستقبل اللاعب في اللوبي، زي
              // ظهوره جوّه الألعاب نفسها.
              // The mascot animates on its own clock; its repaint must
              // not drag the header text (or the list) with it.
              const RepaintBoundary(
                child: CosmoMascot(state: MascotState.welcome, size: 84),
              ),
              const SizedBox(width: QsSpace.sm),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'مركز المكافآت والألعاب',
                      style: GameType.heading(t, size: 25, color: g.ink)
                          .copyWith(fontWeight: FontWeight.w800),
                    ),
                    const SizedBox(height: QsSpace.xs),
                    Text(
                      'العب، اجمع نجوم وعملات، وكمّل من حيث وقفت.',
                      style: GameType.body(t, size: 14.5, color: g.inkSoft),
                    ),
                  ],
                ),
              ),
            ],
          ),
          if (stars != null && coins != null) ...[
            const SizedBox(height: QsSpace.md),
            Wrap(
              spacing: QsSpace.sm,
              runSpacing: QsSpace.sm,
              children: [
                _BalancePill(
                  icon: Icons.star_rounded,
                  label: 'نجوم',
                  value: math.max(0, stars!),
                ),
                _BalancePill(
                  icon: Icons.paid_rounded,
                  label: 'عملات',
                  value: math.max(0, coins!),
                ),
              ],
            ),
          ],
        ],
      ),
    );
    // Lazy: lobby cards below the fold (logo painters, QsRise
    // controllers, pressables) build only as they near the viewport.
    return QsPaper(
      child: ListView.builder(
        padding: EdgeInsetsDirectional.fromSTEB(QsSpace.page, QsSpace.lg,
            QsSpace.page, QsSpace.bottomBarClearanceFor(context)),
        itemCount: cardBuilders.length + 2,
        itemBuilder: (context, index) {
          if (index == 0) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [header, const SizedBox(height: QsSpace.lg)],
            );
          }
          if (index == cardBuilders.length + 1) {
            return Padding(
              padding: const EdgeInsets.only(top: QsSpace.lg),
              child: Text(
                'ألعاب المستويات مفتوحة للعب والمكافآت طول الوقت. '
                'عجلة الحظ وصندوق الغموض مرة واحدة بس لكل حساب، '
                'وبعدها اتعملت خلاص.',
                style: GameType.body(t, size: 13, color: g.inkSoft),
              ),
            );
          }
          final i = index - 1;
          return Padding(
            padding: EdgeInsets.only(
                bottom: i == cardBuilders.length - 1 ? 0 : QsSpace.md),
            child: QsRise(
                index: (i + 1).clamp(0, 5), child: cardBuilders[i](context)),
          );
        },
      ),
    );
  }
}

/// One station on the sheet: logo, title, one-line description, honest
/// progress (or nothing), a reward pill and the full-width hero action.
/// The whole card is tappable; the button is the visible door.
class _LobbyCard extends StatelessWidget {
  const _LobbyCard({
    required this.logo,
    required this.title,
    required this.description,
    required this.reward,
    this.rewardIcon = Icons.star_rounded,
    required this.action,
    required this.onTap,
    this.progress,
  });

  final Widget logo;
  final String title;
  final String description;
  final String? progress;
  final String reward;
  final IconData rewardIcon;
  final String action;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    final g = context.qsGame;
    return QsGameCard(
      onTap: onTap,
      semanticLabel: '$title، $action',
      padding: const EdgeInsets.all(QsSpace.lg),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              logo,
              const SizedBox(width: QsSpace.md),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: GameType.heading(t, size: 21, color: g.ink)
                          .copyWith(fontWeight: FontWeight.w800),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      description,
                      style: GameType.body(t, size: 13.5, color: g.inkSoft),
                    ),
                    if (progress != null) ...[
                      const SizedBox(height: QsSpace.xs),
                      Text(
                        progress!,
                        style: GameType.label(t, size: 13, color: g.success)
                            .copyWith(fontWeight: FontWeight.w700),
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: QsSpace.md),
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: _RewardPill(label: reward, icon: rewardIcon),
          ),
          const SizedBox(height: QsSpace.sm),
          QsGameButton(label: action, onPressed: onTap),
        ],
      ),
    );
  }
}

class _RewardPill extends StatelessWidget {
  const _RewardPill({required this.label, required this.icon});

  final String label;
  final IconData icon;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    final g = context.qsGame;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: g.paperDeep,
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: g.lineStrong),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 15, color: g.brass),
            const SizedBox(width: 5),
            Flexible(
              child: Text(
                label,
                style: GameType.label(t, size: 12.5, color: g.ink)
                    .copyWith(fontWeight: FontWeight.w700),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _BalancePill extends StatelessWidget {
  const _BalancePill({
    required this.icon,
    required this.label,
    required this.value,
  });

  final IconData icon;
  final String label;
  final int value;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    final g = context.qsGame;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: g.paperRaised,
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: g.lineStrong),
      ),
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 48),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 20, color: g.brass),
              const SizedBox(width: QsSpace.xs),
              Text(
                label,
                style: GameType.label(t, size: 13.5, color: g.inkSoft)
                    .copyWith(fontWeight: FontWeight.w700),
              ),
              const SizedBox(width: QsSpace.xs),
              QsOdometer(
                value: value,
                semanticsLabel: '$label $value',
                style: GameType.number(t, size: 20, color: g.ink),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// The store's mark in the same family (no foundation logo exists for it):
/// a brass awning over an ink counter, one star on the counter front.
class _StoreMark extends StatelessWidget {
  const _StoreMark({required this.size});

  final double size;

  @override
  Widget build(BuildContext context) {
    return ExcludeSemantics(
      child: SizedBox(
        width: size,
        height: size,
        child: CustomPaint(painter: _StoreMarkPainter(context.qsGame)),
      ),
    );
  }
}

class _StoreMarkPainter extends CustomPainter {
  const _StoreMarkPainter(this.g);

  final QsGameTokens g;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.scale(size.width / 64);
    Paint stroke(Color color, double width) => Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = width
      ..strokeJoin = StrokeJoin.round
      ..strokeCap = StrokeCap.round;
    final ink = stroke(g.ink, 3);
    final brass = stroke(g.brass, 3);
    final raised = Paint()..color = g.paperRaised;

    // Counter body.
    final counter = RRect.fromRectAndRadius(
        const Rect.fromLTWH(12, 30, 40, 24), const Radius.circular(4));
    canvas.drawRRect(counter, raised);
    canvas.drawRRect(counter, ink);
    // Awning: a scalloped brass canopy.
    final awning = Path()
      ..moveTo(8, 30)
      ..lineTo(14, 14)
      ..lineTo(50, 14)
      ..lineTo(56, 30)
      ..arcToPoint(const Offset(46, 30),
          radius: const Radius.circular(5), clockwise: false)
      ..arcToPoint(const Offset(36, 30),
          radius: const Radius.circular(5), clockwise: false)
      ..arcToPoint(const Offset(26, 30),
          radius: const Radius.circular(5), clockwise: false)
      ..arcToPoint(const Offset(16, 30),
          radius: const Radius.circular(5), clockwise: false)
      ..arcToPoint(const Offset(8, 30),
          radius: const Radius.circular(4), clockwise: false)
      ..close();
    canvas.drawPath(awning, raised);
    canvas.drawPath(awning, brass);
    // Awning stripes.
    for (final x in [24.0, 32.0, 40.0]) {
      canvas.drawLine(Offset(x, 15), Offset(x - 1, 27), stroke(g.brass, 2));
    }
    // Star on the counter.
    final star = Path();
    for (var i = 0; i < 10; i++) {
      final radius = i.isEven ? 7.0 : 3.0;
      final angle = -math.pi / 2 + i * math.pi / 5;
      final point =
          Offset(32 + radius * math.cos(angle), 42 + radius * math.sin(angle));
      if (i == 0) {
        star.moveTo(point.dx, point.dy);
      } else {
        star.lineTo(point.dx, point.dy);
      }
    }
    star.close();
    canvas.drawPath(star, Paint()..color = g.brassBright);
    canvas.drawPath(star, stroke(g.brass, 1.6));
  }

  @override
  bool shouldRepaint(_StoreMarkPainter oldDelegate) => oldDelegate.g != g;
}
