// «تحدي التسلسل» — watch the medallions light up, then repeat the order.
//
// Twenty levels, three sequences each (see sequence_challenge_engine.dart
// for the ladder). Play and rewards stay open all the time: no daily cap,
// no lockout copy, and a completed level pays through two independent
// tries — coins/XP first, stars second — so a refused claim never eats
// the stars. Progress comes from the server (`loadGameProgress`) with a
// local cleared-level cache underneath for offline/fail-soft opens; the
// level grid only ever shows what one of those reads actually said.
//
// The watch clock is a chain of one-shot timers behind a generation
// counter: leaving, retrying or taking a strike bumps the generation, so
// a stale flash can never fire into a newer phase. Reduced motion keeps
// every total identical — the flash fades instead of popping and the
// shake becomes a still brick flash.

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../arcade/game_logos.dart';
import '../arcade/game_progress_cache.dart';
import '../arcade/sequence_challenge_engine.dart';
import '../data/quizspace_repository.dart';
import '../design/qs_game_type.dart';
import '../design/qs_game_widgets.dart';
import '../design/qs_motion.dart';
import '../design/qs_plural.dart';
import '../design/qs_tokens.dart';

enum _Phase { start, watch, repeat, between, done }

/// One number out of the raw stars award map. The map is untyped
/// server payload: a bare `as num?` cast throws on a string/bool
/// value, which used to kill the payout mid-flight and leave the
/// «بنحفظ…» line up forever. Anything not a finite number (or a
/// numeric string) reads as absent; absurd magnitudes clamp.
@visibleForTesting
int? sequenceAwardInt(Object? value) {
  final number = switch (value) {
    num n => n.toDouble(),
    String text => double.tryParse(text.trim()),
    _ => null,
  };
  if (number == null || !number.isFinite) return null;
  return number.clamp(-999999999, 999999999).toInt();
}

class SequenceChallengeScreen extends StatefulWidget {
  const SequenceChallengeScreen({
    super.key,
    required this.repository,
    this.initialLevel,
    this.seed,
  });

  final QuizSpaceRepository repository;

  /// Level to preselect (the lobby's «continue» door). It also counts as
  /// unlocked: the caller only offers levels the player may open.
  final int? initialLevel;

  /// Fixed sequence seed for captures and tests. Null deals a fresh
  /// stream per attempt (`level * 7919 + attempt`).
  final int? seed;

  @override
  State<SequenceChallengeScreen> createState() =>
      _SequenceChallengeScreenState();
}

class _SequenceChallengeScreenState extends State<SequenceChallengeScreen>
    with SingleTickerProviderStateMixin {
  _Phase _phase = _Phase.start;

  // Progress, as read — never invented. [_cleared] is the highest level
  // known cleared (server wins when it answers, local cache underneath).
  int _cleared = 0;
  int? _serverStars;
  late int _selectedLevel;
  bool _userPickedLevel = false;

  // One attempt.
  int _attempt = 0;
  int _level = 1;
  SequenceLevelSpec get _spec => sequenceLevelSpec(_level);
  List<List<int>> _sequences = const [];
  int _sequenceIndex = 0;
  int _inputIndex = 0;
  int _flashed = 0;
  int _strikes = 0;
  int _score = 0;
  bool _sequencePerfect = true;
  int _scoredUpTo = 0;
  int? _litPad;
  int? _wrongPad;
  bool _replaying = false;
  bool _won = false;

  // Payout, settled once per completed level.
  GameRunTicket? _runTicket;
  bool _settled = false;
  bool _paying = false;
  List<String> _payoutNotes = const [];

  Timer? _timer;
  int _generation = 0;
  // Created in initState, not lazily: a lazy controller first touched by
  // dispose() would be born during unmount, which the framework forbids.
  late final AnimationController _shake;

  int get _unlockedUpTo => math.min(
        sequenceChallengeLevels,
        math.max(_cleared + 1, widget.initialLevel ?? 1),
      );

  List<int> get _sequence =>
      _sequences.isEmpty ? const [] : _sequences[_sequenceIndex];

  @override
  void initState() {
    super.initState();
    _shake = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 320),
    );
    _selectedLevel =
        (widget.initialLevel ?? 1).clamp(1, sequenceChallengeLevels);
    _loadProgress();
  }

  @override
  void dispose() {
    _generation++;
    _timer?.cancel();
    _shake.dispose();
    super.dispose();
  }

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

  /// Local cache first so the grid opens right offline, then the server,
  /// whose answer wins when it comes. Both fail soft: the game plays
  /// signed-out, only the progress line stays honest-empty.
  Future<void> _loadProgress() async {
    // Whose progress this read is for, captured before any await: a
    // sign-in change mid-read must not land the old account's ladder
    // (or read/write the new account's cache copy) on this screen.
    final uid = _uid;
    try {
      final prefs = await SharedPreferences.getInstance();
      final cached =
          prefs.getInt(_cacheKey(sequenceChallengeClearedKey, uid)) ?? 0;
      if (!mounted || _uid != uid) return;
      if (cached > _cleared) {
        setState(() {
          _cleared = cached.clamp(0, sequenceChallengeLevels);
          _followProgress();
        });
      }
    } catch (_) {
      // No cache is not an error the player can act on.
    }
    try {
      final progress =
          await widget.repository.loadGameProgress(sequenceChallengeGameId);
      if (!mounted || _uid != uid || progress == null) return;
      setState(() {
        // The further of the two wins, like the other ladders: a server
        // read taken before an offline clear's queued stars flush must
        // not re-lock levels this account already cleared on the phone.
        _cleared = math.max(
            _cleared, progress.clearedLevels.clamp(0, sequenceChallengeLevels));
        _serverStars = progress.stars;
        _followProgress();
      });
      unawaited(_saveClearedCache(_cleared, uid));
    } catch (_) {
      // Progress read refused (signed out, server still setting up):
      // keep the cache's word and say nothing.
    }
  }

  void _followProgress() {
    if (_userPickedLevel || widget.initialLevel != null) return;
    _selectedLevel = math.min(_cleared + 1, sequenceChallengeLevels);
  }

  Future<void> _saveClearedCache(int cleared, String? uid) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setInt(_cacheKey(sequenceChallengeClearedKey, uid), cleared);
    } catch (_) {
      // The server ledger is the record; the cache is only a shortcut.
    }
  }

  /// One timer at a time, generation-guarded: bumping [_generation]
  /// retires every callback already queued.
  void _after(Duration delay, void Function() action) {
    _timer?.cancel();
    final generation = _generation;
    _timer = Timer(delay, () {
      if (!mounted || generation != _generation) return;
      action();
    });
  }

  void _startLevel(int level) {
    // Only the start/done screens offer this door: a double-tap (or a
    // stale tap landing mid-watch) must not mint a second session,
    // bump the attempt and orphan the first ticket.
    if (_phase != _Phase.start && _phase != _Phase.done) return;
    _runTicket =
        widget.repository.startMiniGameSession(sequenceChallengeGameId);
    _generation++;
    _attempt++;
    final spec = sequenceLevelSpec(level);
    setState(() {
      _level = spec.number;
      _selectedLevel = spec.number;
      _sequences = generateLevelSequences(
        spec,
        widget.seed ?? spec.number * 7919 + _attempt,
      );
      _sequenceIndex = 0;
      _strikes = 0;
      _score = 0;
      _won = false;
      _settled = false;
      _paying = false;
      _payoutNotes = const [];
    });
    _watchSequence(replay: false);
  }

  /// The watch phase: input locked, pads flash in order, then «دورك».
  /// A short anticipation beat first so «ركز» lands before the first flash.
  void _watchSequence({required bool replay}) {
    _generation++;
    setState(() {
      _phase = _Phase.watch;
      _replaying = replay;
      _inputIndex = 0;
      _flashed = 0;
      _litPad = null;
      _wrongPad = null;
      if (!replay) {
        _sequencePerfect = true;
        _scoredUpTo = 0;
      }
    });
    _after(const Duration(milliseconds: 450), () => _flashStep(0));
  }

  void _flashStep(int step) {
    if (step >= _sequence.length) {
      setState(() {
        _phase = _Phase.repeat;
        _litPad = null;
        _inputIndex = 0;
      });
      return;
    }
    setState(() {
      _litPad = _sequence[step];
      _flashed = step + 1;
    });
    _after(Duration(milliseconds: _spec.flashMs), () {
      setState(() => _litPad = null);
      _after(
        Duration(milliseconds: _spec.gapMs),
        () => _flashStep(step + 1),
      );
    });
  }

  void _tapPad(int pad) {
    if (_phase != _Phase.repeat) return;
    if (pad != _sequence[_inputIndex]) {
      _strike(pad);
      return;
    }
    final position = _inputIndex;
    setState(() {
      _litPad = pad;
      _inputIndex++;
      if (position >= _scoredUpTo) {
        _score += sequenceTapPoints(_level);
        _scoredUpTo = position + 1;
      }
    });
    // Brief lit feedback that never blocks the next tap: a newer tap
    // simply replaces the lit pad, and this timer only clears its own.
    final generation = _generation;
    Timer(const Duration(milliseconds: 190), () {
      if (!mounted || generation != _generation) return;
      if (_phase == _Phase.repeat && _litPad == pad) {
        setState(() => _litPad = null);
      }
    });
    if (_inputIndex < _sequence.length) return;

    // Sequence repeated whole.
    if (_sequencePerfect) {
      setState(() => _score += sequencePerfectBonus);
    }
    final last = _sequenceIndex >= _sequences.length - 1;
    setState(() => _phase = _Phase.between);
    _after(const Duration(milliseconds: 620), () {
      if (last) {
        _finish(won: true);
      } else {
        setState(() => _sequenceIndex++);
        _watchSequence(replay: false);
      }
    });
  }

  void _strike(int pad) {
    final strikes = _strikes + 1;
    setState(() {
      _strikes = strikes;
      _sequencePerfect = false;
      _wrongPad = pad;
      _litPad = null;
      _phase = _Phase.between;
    });
    if (!qsReduceMotion(context)) _shake.forward(from: 0);
    _after(const Duration(milliseconds: 650), () {
      if (strikes >= sequenceChallengeMaxStrikes) {
        _finish(won: false);
      } else {
        // One replay per strike, same sequence.
        _watchSequence(replay: true);
      }
    });
  }

  void _finish({required bool won}) {
    _generation++;
    _timer?.cancel();
    setState(() {
      _phase = _Phase.done;
      _won = won;
      _litPad = null;
      _wrongPad = null;
    });
    if (!won) return;
    if (_level > _cleared) {
      setState(() => _cleared = _level);
      unawaited(_saveClearedCache(_level, _uid));
    }
    unawaited(_payOut());
  }

  /// Coins/XP and stars settle concurrently, once per completed
  /// level, each write-ahead queued under this attempt's owner.
  /// Server numbers only in the notes; a refusal is relayed in the
  /// server's own Arabic, never dressed up as a payment.
  Future<void> _payOut() async {
    if (_settled) return;
    _settled = true;
    final attempt = _attempt;
    bool current() => mounted && _attempt == attempt;
    final level = _level;
    final score = _score;
    final stars = sequenceStarsForStrikes(_strikes);
    final ticket = _runTicket;
    final notes = <String>[];
    if (current()) setState(() => _paying = true);

    GameRunSettlement settlement;
    try {
      settlement = await widget.repository.settleGameRun(
        game: sequenceChallengeGameId,
        score: score,
        level: level,
        stars: stars,
        ticket: ticket,
      );
    } catch (error) {
      // A settle that throws whole must still land honestly: the
      // saving line comes down and the note says what happened,
      // instead of an unhandled async error and a stuck spinner line.
      if (current()) {
        setState(() {
          _payoutNotes = [_payoutErrorNote(error)];
          _paying = false;
        });
      }
      return;
    }
    final play = settlement.play;
    if (play != null) {
      if (play.ok) {
        notes.add(
          '+${play.coinsAwarded} ${arabicCoins(play.coinsAwarded)} '
          'و+${play.xpAwarded} ${arabicXp(play.xpAwarded)}',
        );
      } else if (play.refusalNote != null) {
        notes.add(play.refusalNote!);
      }
    } else if (settlement.playError != null) {
      notes.add(_payoutErrorNote(settlement.playError!));
    }

    final award = settlement.award;
    if (award != null) {
      final awarded = sequenceAwardInt(award['stars_awarded']) ?? 0;
      final total = sequenceAwardInt(award['total_stars']) ?? 0;
      if (award['queued_offline'] == true) {
        notes.add('نجومك محفوظة على الجهاز، وهتتزامن أول ما النت يرجع.');
      } else if (awarded > 0) {
        notes.add(
          '+$awarded ${arabicStars(awarded)}، رصيدك $total ${arabicStars(total)}',
        );
      }
    } else if (settlement.awardError != null) {
      notes.add(_payoutErrorNote(settlement.awardError!));
    }
    if (current()) {
      setState(() {
        _payoutNotes = List.of(notes);
        _paying = false;
      });
    }
  }

  String _payoutErrorNote(Object error) {
    if (error is MobileSessionException && error.message.trim().isNotEmpty) {
      // The edge allow-list still learning this game reads as «unknown»;
      // the run and its stars are safe, say exactly that.
      if (error.message.contains('غير معروفة')) {
        return 'مكافأة العملات لسه بتتجهز على السيرفر، ونتيجتك ونجومك محفوظين.';
      }
      return error.message;
    }
    return 'تعذر تسجيل الجولة دلوقتي، العب تاني وهتتسجل.';
  }

  void _leaveToStart() {
    _generation++;
    _timer?.cancel();
    setState(() {
      _phase = _Phase.start;
      _litPad = null;
      _wrongPad = null;
    });
  }

  void _goBack() {
    if (Navigator.of(context).canPop()) {
      Navigator.of(context).maybePop();
    } else {
      _leaveToStart();
    }
  }

  @override
  Widget build(BuildContext context) {
    return switch (_phase) {
      _Phase.start => _buildStart(context),
      _Phase.done => _buildDone(context),
      _ => _buildPlay(context),
    };
  }

  Widget _buildStart(BuildContext context) {
    // A short phone must not have to scroll to reach the ladder: the start
    // button sits above it, so on a 667-tall screen the level grid and
    // «العودة للردهة» were both below the fold (measured 99dp over at 667,
    // 279 at 568). Below 720 the mark and the chips come down a size, which
    // is enough for the whole room to stand still on the phones in use.
    final compact = MediaQuery.sizeOf(context).height < 720;
    final stats = <QsGameStartStat>[
      if (_cleared > 0)
        QsGameStartStat(
          label: 'مستويات خلصتها',
          value: Text('$_cleared من $sequenceChallengeLevels'),
        ),
      if (_serverStars != null)
        QsGameStartStat(
          label: 'نجوم اللعبة',
          value: QsOdometer(value: _serverStars!),
        ),
    ];
    return QsGameStartScreen(
      logo: QsSequenceLogo(size: compact ? 58 : 88),
      title: 'تحدي التسلسل',
      howTo: 'شاهد الأزرار وهي تضيء بالترتيب، ثم كرر نفس الترتيب بالضغط عليها.',
      stats: stats,
      startLabel: 'ابدأ المستوى $_selectedLevel',
      onStart: () => _startLevel(_selectedLevel),
      extra: Column(
        children: [
          _LevelGrid(
            chipHeight: compact ? 40 : 52,
            spacing: compact ? 6 : 8,
            cleared: _cleared,
            unlockedUpTo: _unlockedUpTo,
            selected: _selectedLevel,
            onPick: (level) => setState(() {
              _userPickedLevel = true;
              _selectedLevel = level;
            }),
          ),
          const SizedBox(height: 14),
          QsGameGhostButton(
            label: 'العودة للردهة',
            icon: const Icon(Icons.arrow_back_rounded),
            onPressed: _goBack,
          ),
        ],
      ),
    );
  }

  Widget _buildPlay(BuildContext context) {
    final t = context.qs;
    final g = t.game;
    final watching = _phase == _Phase.watch;
    final banner = switch (_phase) {
      _Phase.watch => _replaying ? 'ركز تاني' : 'ركز',
      _Phase.repeat => 'دورك',
      _ => _wrongPad != null ? 'مش ده الترتيب' : 'أحسنت',
    };
    final bannerIcon = switch (_phase) {
      _Phase.watch => Icons.visibility_rounded,
      _Phase.repeat => Icons.touch_app_rounded,
      _ => _wrongPad != null ? Icons.close_rounded : Icons.check_rounded,
    };
    final dotsFilled = watching ? _flashed : _inputIndex;
    // Below 620 the gaps around the board tighten and the pads take their
    // ceiling from the height too, so the four-pad board still fits a 568
    // screen without the page moving under the player's finger.
    final tight = MediaQuery.sizeOf(context).height < 620;
    // Read once per build, not again inside the switcher's
    // transitionBuilder on every animation frame.
    final reduced = qsReduceMotion(context);

    return SizedBox.expand(
      child: QsPaper(
        child: SafeArea(
          child: LayoutBuilder(
            builder: (context, constraints) => SingleChildScrollView(
              child: ConstrainedBox(
                constraints: BoxConstraints(minHeight: constraints.maxHeight),
                child: Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 430),
                    child: Padding(
                      padding: const EdgeInsets.all(QsSpace.page),
                      child: Column(
                        children: [
                          Row(
                            children: [
                              _RoundIconButton(
                                icon: Icons.arrow_back_rounded,
                                label: 'الخروج لشاشة البداية',
                                onTap: _leaveToStart,
                              ),
                              const SizedBox(width: 10),
                              Expanded(
                                child: Text(
                                  'المستوى $_level',
                                  style: GameType.heading(t,
                                          size: 20, color: g.ink)
                                      .copyWith(fontWeight: FontWeight.w800),
                                ),
                              ),
                              _ScoreChip(score: _score),
                            ],
                          ),
                          const SizedBox(height: 10),
                          Row(
                            children: [
                              Text(
                                'التسلسل ${_sequenceIndex + 1} من ${_sequences.length}',
                                style: GameType.label(t,
                                    size: 13, color: g.inkSoft),
                              ),
                              const Spacer(),
                              Semantics(
                                label:
                                    'باقي ${sequenceChallengeMaxStrikes - _strikes} من $sequenceChallengeMaxStrikes محاولات',
                                child: ExcludeSemantics(
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      for (var i = 0;
                                          i < sequenceChallengeMaxStrikes;
                                          i++)
                                        Padding(
                                          padding:
                                              const EdgeInsetsDirectional.only(
                                                  start: 4),
                                          child: Icon(
                                            i <
                                                    sequenceChallengeMaxStrikes -
                                                        _strikes
                                                ? Icons.favorite_rounded
                                                : Icons.favorite_border_rounded,
                                            size: 20,
                                            color: i <
                                                    sequenceChallengeMaxStrikes -
                                                        _strikes
                                                ? g.brick
                                                : g.inkFaint,
                                          ),
                                        ),
                                    ],
                                  ),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 18),
                          AnimatedSwitcher(
                            duration: reduced
                                ? const Duration(milliseconds: 120)
                                : const Duration(milliseconds: 260),
                            switchInCurve: QsMotion.easeEnter,
                            switchOutCurve: QsMotion.easeExit,
                            transitionBuilder: (child, animation) {
                              final fade = FadeTransition(
                                opacity: animation,
                                child: child,
                              );
                              if (reduced) return fade;
                              return SlideTransition(
                                position: Tween<Offset>(
                                  begin: const Offset(0, 0.35),
                                  end: Offset.zero,
                                ).animate(animation),
                                child: fade,
                              );
                            },
                            child: FittedBox(
                              key:
                                  ValueKey('$banner-$_sequenceIndex-$_strikes'),
                              fit: BoxFit.scaleDown,
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(bannerIcon, size: 26, color: g.brass),
                                  const SizedBox(width: 8),
                                  Text(
                                    banner,
                                    style: GameType.heading(t,
                                            size: 28, color: g.ink)
                                        .copyWith(fontWeight: FontWeight.w800),
                                  ),
                                ],
                              ),
                            ),
                          ),
                          const SizedBox(height: 12),
                          Semantics(
                            label: watching
                                ? 'أضاء $_flashed من ${_sequence.length}'
                                : 'كررت $_inputIndex من ${_sequence.length}',
                            child: ExcludeSemantics(
                              child: Wrap(
                                alignment: WrapAlignment.center,
                                spacing: 7,
                                runSpacing: 7,
                                children: [
                                  for (var i = 0; i < _sequence.length; i++)
                                    AnimatedContainer(
                                      duration: Duration(
                                          milliseconds: reduced ? 120 : 180),
                                      curve: QsMotion.easeEnter,
                                      width: 13,
                                      height: 13,
                                      decoration: BoxDecoration(
                                        shape: BoxShape.circle,
                                        color: i < dotsFilled
                                            ? g.brass
                                            : g.paperDeep,
                                        border: Border.all(
                                          color: i < dotsFilled
                                              ? g.brass
                                              : g.lineStrong,
                                        ),
                                      ),
                                    ),
                                ],
                              ),
                            ),
                          ),
                          SizedBox(height: tight ? 12 : 22),
                          AnimatedBuilder(
                            animation: _shake,
                            builder: (context, child) {
                              final progress = _shake.value;
                              final dx = progress == 0 || progress == 1
                                  ? 0.0
                                  : math.sin(progress * math.pi * 6) *
                                      7 *
                                      (1 - progress);
                              return Transform.translate(
                                offset: Offset(dx, 0),
                                child: child,
                              );
                            },
                            child: _PadBoard(
                              maxPad: tight ? 120 : 148,
                              pads: _spec.pads,
                              litPad: _litPad,
                              wrongPad: _wrongPad,
                              enabled: _phase == _Phase.repeat,
                              onTap: _tapPad,
                            ),
                          ),
                          const SizedBox(height: 18),
                          Text(
                            watching
                                ? 'الأزرار مقفولة دلوقتي، ركز في الترتيب'
                                : _phase == _Phase.repeat
                                    ? 'اضغط الأزرار بنفس الترتيب اللي شفته'
                                    : 'استعد',
                            textAlign: TextAlign.center,
                            style: GameType.body(t, size: 13, color: g.inkSoft),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildDone(BuildContext context) {
    final t = context.qs;
    final g = t.game;
    final stars = _won ? sequenceStarsForStrikes(_strikes) : 0;
    return SizedBox.expand(
      child: QsPaper(
        child: Stack(
          children: [
            SafeArea(
              child: SingleChildScrollView(
                child: ConstrainedBox(
                  constraints: BoxConstraints(
                    minHeight: MediaQuery.sizeOf(context).height - 32,
                  ),
                  child: Center(
                    child: Padding(
                      padding: const EdgeInsets.all(QsSpace.page),
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 384),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const QsSequenceLogo(size: 64),
                            const SizedBox(height: 14),
                            QsGameStamp(
                              text: _won ? 'خلصت المستوى' : 'انتهت المحاولات',
                              brass: !_won,
                            ),
                            const SizedBox(height: 16),
                            Text(
                              _won
                                  ? 'أحسنت، كررت التسلسلات كلها'
                                  : 'ثلاث أخطاء في المستوى $_level، جرب تاني على طول',
                              textAlign: TextAlign.center,
                              style: GameType.heading(t, size: 21, color: g.ink)
                                  .copyWith(fontWeight: FontWeight.w800),
                            ),
                            if (_won) ...[
                              const SizedBox(height: 12),
                              Semantics(
                                label: 'نجوم المستوى $stars من 3',
                                child: ExcludeSemantics(
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      for (var i = 0; i < 3; i++)
                                        Padding(
                                          padding:
                                              const EdgeInsetsDirectional.only(
                                                  start: 4),
                                          child: Icon(
                                            i < stars
                                                ? Icons.star_rounded
                                                : Icons.star_border_rounded,
                                            size: 34,
                                            color: i < stars
                                                ? g.brass
                                                : g.inkFaint,
                                          ),
                                        ),
                                    ],
                                  ),
                                ),
                              ),
                            ],
                            const SizedBox(height: 14),
                            Text(
                              'نقاط المستوى',
                              style: GameType.label(t,
                                  size: 12, color: g.inkFaint),
                            ),
                            QsOdometer(
                              value: _score,
                              style: GameType.number(t, size: 40, color: g.ink),
                              semanticsLabel: 'النقاط $_score',
                            ),
                            const SizedBox(height: 6),
                            Text(
                              _won
                                  ? 'أخطاء: $_strikes من $sequenceChallengeMaxStrikes'
                                  : 'وصلت للتسلسل ${_sequenceIndex + 1} من ${_sequences.length} بنقاط $_score',
                              textAlign: TextAlign.center,
                              style:
                                  GameType.body(t, size: 13, color: g.inkSoft),
                            ),
                            if (_paying) ...[
                              const SizedBox(height: 12),
                              Text(
                                'بنحفظ نتيجتك ونجومك...',
                                style: GameType.body(t,
                                    size: 13, color: g.inkSoft),
                              ),
                            ],
                            for (final note in _payoutNotes) ...[
                              const SizedBox(height: 8),
                              Text(
                                note,
                                textAlign: TextAlign.center,
                                style:
                                    GameType.body(t, size: 13, color: g.inkSoft)
                                        .copyWith(fontWeight: FontWeight.w700),
                              ),
                            ],
                            const SizedBox(height: 24),
                            SizedBox(
                              width: double.infinity,
                              child: QsGameButton(
                                label: _won && _level < sequenceChallengeLevels
                                    ? 'المستوى التالي'
                                    : _won
                                        ? 'العب المستوى تاني'
                                        : 'حاول تاني',
                                onPressed: () => _startLevel(
                                  _won && _level < sequenceChallengeLevels
                                      ? _level + 1
                                      : _level,
                                ),
                              ),
                            ),
                            const SizedBox(height: 12),
                            Wrap(
                              alignment: WrapAlignment.center,
                              spacing: 10,
                              runSpacing: 10,
                              children: [
                                if (_won && _level < sequenceChallengeLevels)
                                  QsGameGhostButton(
                                    label: 'العب المستوى تاني',
                                    onPressed: () => _startLevel(_level),
                                  ),
                                QsGameGhostButton(
                                  label: 'اختيار مستوى',
                                  onPressed: _leaveToStart,
                                ),
                                QsGameGhostButton(
                                  label: 'العودة للردهة',
                                  icon: const Icon(Icons.arrow_back_rounded),
                                  onPressed: _goBack,
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
            if (_won)
              Positioned.fill(
                child: QsPaperConfetti(seed: _level * 31 + _score),
              ),
          ],
        ),
      ),
    );
  }
}

/// The honest level grid: cleared levels carry a check, the next one is
/// open, the rest are locked until the level before them is cleared.
class _LevelGrid extends StatelessWidget {
  const _LevelGrid({
    required this.cleared,
    required this.unlockedUpTo,
    required this.selected,
    required this.onPick,
    this.chipHeight = 52,
    this.spacing = 8,
  });

  /// The chip's own height and the gutter. A short room passes smaller
  /// values so the ladder still stands without scrolling.
  final double chipHeight;
  final double spacing;

  final int cleared;
  final int unlockedUpTo;
  final int selected;
  final ValueChanged<int> onPick;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final chipWidth = (constraints.maxWidth - spacing * 4) / 5;
        return Wrap(
          spacing: spacing,
          runSpacing: spacing,
          children: [
            for (var level = 1; level <= sequenceChallengeLevels; level++)
              SizedBox(
                width: chipWidth,
                height: chipHeight,
                child: _LevelChip(
                  level: level,
                  cleared: level <= cleared,
                  locked: level > unlockedUpTo,
                  selected: level == selected,
                  onTap: level > unlockedUpTo ? null : () => onPick(level),
                ),
              ),
          ],
        );
      },
    );
  }
}

class _LevelChip extends StatelessWidget {
  const _LevelChip({
    required this.level,
    required this.cleared,
    required this.locked,
    required this.selected,
    required this.onTap,
  });

  final int level;
  final bool cleared;
  final bool locked;
  final bool selected;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    final g = t.game;
    final reduced = qsReduceMotion(context);
    final label = locked
        ? 'المستوى $level مقفل، خلص المستوى اللي قبله الأول'
        : cleared
            ? 'المستوى $level، خلصته'
            : 'المستوى $level';
    return Semantics(
      container: true,
      button: true,
      enabled: !locked,
      selected: selected,
      label: label,
      onTap: onTap,
      child: ExcludeSemantics(
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: onTap,
          child: AnimatedContainer(
            duration: Duration(milliseconds: reduced ? 120 : 180),
            curve: QsMotion.easeEnter,
            constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
            decoration: BoxDecoration(
              color: selected ? g.primaryFill : g.paperRaised,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(
                color: selected ? g.brass : g.lineStrong,
                width: selected ? 2 : 1,
              ),
            ),
            // The chip's own floor is 48 wide, and a short room asks for
            // narrower chips than that: the row scales down rather than
            // overflowing by half a pixel (measured 0.578 at 390 wide on the
            // compact grid).
            child: Center(
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (locked)
                      Icon(Icons.lock_rounded, size: 14, color: g.inkFaint)
                    else if (cleared)
                      Icon(
                        Icons.check_rounded,
                        size: 15,
                        color: selected ? g.onPrimary : g.success,
                      ),
                    if (locked || cleared) const SizedBox(width: 3),
                    Text(
                      '$level',
                      style: GameType.number(
                        t,
                        size: 16,
                        color: selected
                            ? g.onPrimary
                            : locked
                                ? g.inkFaint
                                : g.ink,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _ScoreChip extends StatelessWidget {
  const _ScoreChip({required this.score});

  final int score;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    final g = t.game;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: g.paperRaised,
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: g.line),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              'النقاط',
              style: GameType.label(t, size: 12, color: g.inkSoft),
            ),
            const SizedBox(width: 7),
            QsOdometer(
              value: score,
              style: GameType.number(t, size: 18, color: g.ink),
              semanticsLabel: 'النقاط $score',
            ),
          ],
        ),
      ),
    );
  }
}

class _RoundIconButton extends StatelessWidget {
  const _RoundIconButton({
    required this.icon,
    required this.label,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final g = context.qsGame;
    return Semantics(
      container: true,
      button: true,
      label: label,
      onTap: onTap,
      child: ExcludeSemantics(
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: onTap,
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: g.paperRaised,
              shape: BoxShape.circle,
              border: Border.all(color: g.lineStrong),
            ),
            child: SizedBox(
              width: 48,
              height: 48,
              child: Icon(icon, size: 21, color: g.ink),
            ),
          ),
        ),
      ),
    );
  }
}

/// The medallions: two across for four pads, three across above that,
/// sized from the room so every pad stays a generous target.
class _PadBoard extends StatelessWidget {
  const _PadBoard({
    required this.pads,
    this.maxPad = 148,
    required this.litPad,
    required this.wrongPad,
    required this.enabled,
    required this.onTap,
  });

  final int pads;

  /// The pad's ceiling. A short room passes a smaller one.
  final double maxPad;
  final int? litPad;
  final int? wrongPad;
  final bool enabled;
  final ValueChanged<int> onTap;

  @override
  Widget build(BuildContext context) {
    final columns = pads <= 4 ? 2 : 3;
    return LayoutBuilder(
      builder: (context, constraints) {
        // Square pads and equal gutters both ways, so the four read as one
        // block. The pads were shorter than they were wide, which made the
        // same 14dp gutter look wider between rows than between columns
        // (main, 2026-12-27).
        const spacing = 14.0;
        final rows = (pads / columns).ceil();
        final byWidth =
            (constraints.maxWidth - spacing * (columns - 1)) / columns;
        final byHeight = constraints.hasBoundedHeight
            ? (constraints.maxHeight - spacing * (rows - 1)) / rows
            : byWidth;
        final size = math.min(maxPad, math.min(byWidth, byHeight));
        return Wrap(
          alignment: WrapAlignment.center,
          spacing: spacing,
          runSpacing: spacing,
          children: [
            for (var i = 0; i < pads; i++)
              // A lit pad's flood (and the board shake's transform)
              // repaints its own layer, not its neighbours.
              RepaintBoundary(
                child: _Pad(
                  pad: sequencePads[i],
                  size: size,
                  lit: litPad == i,
                  wrong: wrongPad == i,
                  enabled: enabled,
                  onTap: () => onTap(i),
                ),
              ),
          ],
        );
      },
    );
  }
}

/// One medallion. Resting: raised paper, tone rim, tone icon, ink label.
/// Lit: the tone floods the pad and it pops (a fade under reduced
/// motion, same clock). Wrong: brick flood. Icon and label never leave,
/// so the pad is never identified by colour alone.
class _Pad extends StatefulWidget {
  const _Pad({
    required this.pad,
    required this.size,
    required this.lit,
    required this.wrong,
    required this.enabled,
    required this.onTap,
  });

  final SequencePad pad;
  final double size;
  final bool lit;
  final bool wrong;
  final bool enabled;
  final VoidCallback onTap;

  @override
  State<_Pad> createState() => _PadState();
}

class _PadState extends State<_Pad> {
  bool _pressed = false;
  bool _focused = false;

  (Color, Color) _toneColors(QsGameTokens g) => switch (widget.pad.tone) {
        SequencePadTone.brass => (g.brass, g.onBrass),
        SequencePadTone.ink => (g.ink, g.onInk),
        SequencePadTone.brick => (g.brick, g.paper),
        SequencePadTone.success => (g.success, g.paper),
        SequencePadTone.inkSoft => (g.inkSoft, g.paper),
        SequencePadTone.brassBright => (g.brassBright, g.onBrass),
      };

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    final g = t.game;
    final reduced = qsReduceMotion(context);
    final (tone, onTone) = _toneColors(g);
    final flooded = widget.lit || widget.wrong;
    final fill = widget.wrong ? g.brick : (widget.lit ? tone : g.paperRaised);
    final foreground = widget.wrong ? g.paper : (widget.lit ? onTone : tone);
    final labelColor = flooded ? foreground : g.ink;

    Widget pad = AnimatedContainer(
      duration: reduced
          ? const Duration(milliseconds: 140)
          : const Duration(milliseconds: 160),
      curve: QsMotion.easeEnter,
      width: widget.size,
      height: widget.size,
      transform: Matrix4.diagonal3Values(
        _pressed && widget.enabled && !reduced
            ? 1.04
            : widget.lit && !reduced
                ? 1.06
                : 1,
        _pressed && widget.enabled && !reduced
            ? 0.94
            : widget.lit && !reduced
                ? 1.06
                : 1,
        1,
      ),
      transformAlignment: Alignment.center,
      decoration: BoxDecoration(
        color: fill,
        borderRadius: BorderRadius.circular(26),
        // One border for all four. Each pad keeps its tone for the flood it
        // shows when it lights, but a different border on each pad read as a
        // category or a rule the player was supposed to work out (main,
        // 2026-12-27).
        border: Border.all(
          color: _focused && widget.enabled
              ? g.brassBright
              : flooded
                  ? g.ink
                  : g.lineStrong,
          width: _focused && widget.enabled
              ? 3
              : flooded
                  ? 2.5
                  : 1.6,
        ),
      ),
      // Icon and label colours tween with the fill: snapping them while
      // the flood fades would leave ink on ink for a beat.
      child: TweenAnimationBuilder<Color?>(
        tween: ColorTween(end: foreground),
        duration: reduced
            ? const Duration(milliseconds: 140)
            : const Duration(milliseconds: 160),
        curve: QsMotion.easeEnter,
        builder: (context, iconColor, _) => TweenAnimationBuilder<Color?>(
          tween: ColorTween(end: labelColor),
          duration: reduced
              ? const Duration(milliseconds: 140)
              : const Duration(milliseconds: 160),
          curve: QsMotion.easeEnter,
          builder: (context, textColor, _) => Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(widget.pad.icon, size: 42, color: iconColor),
              const SizedBox(height: 6),
              Text(
                widget.pad.label,
                style: GameType.label(t, size: 16, color: textColor)
                    .copyWith(fontWeight: FontWeight.w800),
              ),
            ],
          ),
        ),
      ),
    );

    pad = Listener(
      onPointerDown: (_) {
        if (widget.enabled && mounted) setState(() => _pressed = true);
      },
      onPointerUp: (_) {
        if (mounted) setState(() => _pressed = false);
      },
      onPointerCancel: (_) {
        if (mounted) setState(() => _pressed = false);
      },
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.enabled ? widget.onTap : null,
        child: pad,
      ),
    );
    pad = FocusableActionDetector(
      enabled: widget.enabled,
      mouseCursor:
          widget.enabled ? SystemMouseCursors.click : MouseCursor.defer,
      shortcuts: const <ShortcutActivator, Intent>{
        SingleActivator(LogicalKeyboardKey.enter): ActivateIntent(),
        SingleActivator(LogicalKeyboardKey.space): ActivateIntent(),
      },
      actions: <Type, Action<Intent>>{
        ActivateIntent: CallbackAction<ActivateIntent>(
          onInvoke: (_) {
            if (widget.enabled) widget.onTap();
            return null;
          },
        ),
      },
      onShowFocusHighlight: (value) {
        if (mounted && value != _focused) {
          setState(() => _focused = value);
        }
      },
      child: pad,
    );
    return Semantics(
      container: true,
      button: true,
      enabled: widget.enabled,
      label: 'زر ${widget.pad.label}',
      onTap: widget.enabled ? widget.onTap : null,
      child: ExcludeSemantics(child: pad),
    );
  }
}
