// «الذاكرة الفضائية» — brass-rimmed stamped medallions on the paper sheet.
//
// Ten levels: level one is the board the game always had (six pairs, 45
// seconds), and the ladder trades pairs against time up to twelve pairs.
// A start screen gates the deal and the clock — nothing is dealt and no
// second runs until «ابدأ اللعب». Play and rewards are unlimited (owner's
// ruling, 2026-12-13): no daily attempt count, no lockout, no allowance
// gate anywhere on this screen. A cleared level claims its coins/XP and
// its flat three stars in two independent tries, so one refusing can
// never swallow the other; the stars are recorded at the ladder level,
// which is also how progress reads back.
import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../arcade/arcade_engine.dart';
import '../arcade/game_logos.dart';
import '../arcade/game_progress_cache.dart';
import '../data/quizspace_repository.dart';
import '../design/qs_game_type.dart';
import '../design/qs_game_widgets.dart';
import '../design/qs_motion.dart';
import '../design/qs_plural.dart';
import '../design/qs_tokens.dart';
import '../models/reward_models.dart';

class MemoryGameScreen extends StatefulWidget {
  const MemoryGameScreen({
    super.key,
    required this.repository,
    this.playIndex = 1,
    this.seed,
    this.initialLevel,
  });

  final QuizSpaceRepository repository;

  /// Kept for call-site compatibility. It used to name the round of the
  /// day for the star award; stars are recorded at the ladder level now,
  /// so this no longer changes anything.
  final int playIndex;

  /// Makes the first deal repeatable for a capture or a test. Later deals
  /// in the same visit shuffle differently, as a replay should.
  final int? seed;

  /// The level selected when the start screen opens. Null opens on the
  /// next uncleared level once progress is known. A caller may name a
  /// level past the unlock line (a capture of the big board does); the
  /// level select still shows the true lock state.
  final int? initialLevel;

  @override
  State<MemoryGameScreen> createState() => _MemoryGameScreenState();
}

enum _Phase { start, playing, finished }

/// One number out of the raw stars award map. The map is untyped server
/// payload: numbers may arrive as strings, and a bare `as num?` cast (or
/// `toInt()` on NaN/Infinity) throws inside setState and takes the whole
/// payout panel down. Anything that is not a finite number reads as
/// absent; an absurd magnitude is clamped (sign kept, so a negative
/// total still reads as broken rather than as a printed balance).
int? memoryAwardInt(Object? value) {
  final number = switch (value) {
    num n => n.toDouble(),
    String text => double.tryParse(text.trim()),
    _ => null,
  };
  if (number == null || !number.isFinite) return null;
  return number.clamp(-999999999, 999999999).toInt();
}

/// What a refused claim says here. Level games play and pay with no cap
/// (owner's ruling), so neither a daily-limit nor a one-shot-ever reason
/// may ever be worded as a lockout on this screen.
String memoryRefusalCopy(MiniGamePlay play) {
  if (play.reason == 'daily_limit' || play.reason == 'already_claimed_ever') {
    return 'المكافأة ماتسجلتش المرة دي، بس اللعب مفتوح على طول وتقدر تحاول تاني.';
  }
  return play.refusalNote ??
      'الجولة ماتسجلتش المرة دي، وتقدر تلعب تاني على طول.';
}

/// Card width for the board: the narrower of the width share and the
/// height share, capped so a medallion stays card-sized. Degenerate
/// constraints (a sliver of split-screen, a non-finite measure) yield
/// zero instead of a negative/NaN size that throws in layout.
double memoryCardWidth({
  required double maxWidth,
  required double maxHeight,
  required int columns,
  required int rows,
  required double ratio,
  double gap = 8,
}) {
  if (!maxWidth.isFinite ||
      !maxHeight.isFinite ||
      !ratio.isFinite ||
      columns <= 0 ||
      rows <= 0 ||
      ratio <= 0) {
    return 0;
  }
  final byWidth = (maxWidth - gap * (columns - 1)) / columns;
  final byHeight = (maxHeight - gap * (rows - 1)) / rows;
  final width = math.min(byWidth, math.min(byHeight / ratio, 132.0));
  return width.isFinite && width > 0 ? width : 0;
}

/// The device's copy of the highest cleared level, so the ladder opens at
/// the right rung offline or signed out. The server's read wins when it
/// answers; the two are combined by taking the higher.
const String _clearedCacheKey = 'qs_cosmic_match_cleared';

class _MemoryGameScreenState extends State<MemoryGameScreen> {
  _Phase _phase = _Phase.start;

  /// The level selected on the start screen / being played.
  int _level = 1;

  /// Highest level known cleared, from the local cache and the server.
  int _cleared = 0;

  /// True once either progress source has actually said something, so the
  /// start screen never invents a cleared count.
  bool _progressKnown = false;
  bool _levelTouched = false;

  List<MemoryCard> _deck = const [];
  final List<int> _faceUp = [];
  int _matchedPairs = 0;
  int _combo = 1;
  int _bestCombo = 1;
  int _score = 0;
  int _secondsLeft = 0;

  /// The clock's display value, kept out of setState: the one-second
  /// tick used to rebuild the whole board (up to 24 medallions, each
  /// with its flip tween) just to move the HUD number and the time
  /// bar. Only those two listen now. [_secondsLeft] stays the logic
  /// value (scoring, the finished screen); this mirrors it for paint.
  final ValueNotifier<int> _clock = ValueNotifier<int>(0);
  bool _locked = false;
  bool _won = false;
  String? _feedback;
  bool _feedbackGood = true;

  /// Deals so far this visit; also the settle guard's round number, so a
  /// slow payout can never write its notes onto a newer board.
  int _deals = 0;

  /// This deal's run ticket: its session and owner, captured at deal
  /// time so the settle pays this board, never a newer one's session.
  GameRunTicket? _runTicket;

  /// Who dealt this board and through which repository, captured at
  /// deal time: the settle pays through the same door, and its notes
  /// are only shown while that account is still the signed-in one.
  String? _dealUid;
  QuizSpaceRepository? _dealRepository;
  bool _settled = false;
  bool _awarding = false;
  MiniGamePlay? _play;
  String? _claimNote;
  int? _starsAwarded;
  int? _totalStars;
  String? _starsNote;

  Timer? _timer;
  Timer? _flipBackTimer;

  /// The account this visit's ladder/board belongs to. A switch while the
  /// screen is open must neither show the previous account's cleared
  /// ladder (unlocking rungs the new account never cleared) nor let its
  /// board settle onto the new account.
  String? _seenUid;
  StreamSubscription<dynamic>? _authSub;

  /// Bumped on every account reset so a progress read started for the old
  /// account cannot land on the new one's ladder.
  int _progressGeneration = 0;

  /// Whether the start screen may still auto-select the next uncleared
  /// level once progress lands. False when the caller named a level;
  /// true again after an account switch (the caller's level was the old
  /// account's continue point).
  bool _autoSelectLevel = true;

  String? get _uid {
    try {
      return widget.repository.currentUser?.uid;
    } catch (_) {
      return null;
    }
  }

  /// The key for a [uid] captured earlier — null stays the guest key
  /// even if someone has signed in since the capture.
  String _cacheKeyFor(String base, String? uid) =>
      gameProgressCacheKey(base, uid);

  MemoryLevelSpec get _spec => memoryLevelSpec(_level);
  int get _unlocked => memoryUnlockedLevel(_cleared);

  @override
  void initState() {
    super.initState();
    _level = memoryLevelSpec(widget.initialLevel ?? 1).level;
    _autoSelectLevel = widget.initialLevel == null;
    _seenUid = _uid;
    _watchAccount();
    // Total by construction: every read inside is fail-soft.
    unawaited(_loadProgress());
  }

  void _watchAccount() {
    try {
      _authSub = widget.repository.authChanges.listen(
        (user) {
          final uid = user?.uid;
          if (uid == _seenUid) return;
          _seenUid = uid;
          if (!mounted) return;
          setState(_resetAccountState);
          unawaited(_loadProgress());
        },
        onError: (_) {},
      );
    } catch (_) {
      // Firebase not ready yet (cold start, tests): no stream to watch;
      // the deal/settle guards still pin payout to the dealing account.
      _authSub = null;
    }
  }

  /// Field-level reset for a new account/repository. The caller wraps it
  /// in setState when needed (didUpdateWidget already rebuilds).
  void _resetAccountState() {
    _timer?.cancel();
    _flipBackTimer?.cancel();
    _progressGeneration++;
    // A settle still in flight for the old board must not write its
    // notes (or clear the busy flag) over the new account's screen.
    _deals++;
    _phase = _Phase.start;
    _level = 1;
    _cleared = 0;
    _progressKnown = false;
    _levelTouched = false;
    _autoSelectLevel = true;
    _deck = const [];
    _faceUp.clear();
    _matchedPairs = 0;
    _combo = 1;
    _bestCombo = 1;
    _score = 0;
    _secondsLeft = 0;
    _locked = false;
    _won = false;
    _feedback = null;
    _runTicket = null;
    _dealUid = null;
    _dealRepository = null;
    _settled = false;
    _awarding = false;
    _play = null;
    _claimNote = null;
    _starsAwarded = null;
    _totalStars = null;
    _starsNote = null;
  }

  @override
  void didUpdateWidget(MemoryGameScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.repository, widget.repository)) {
      unawaited(_authSub?.cancel() ?? Future<void>.value());
      _seenUid = _uid;
      _resetAccountState();
      _watchAccount();
      unawaited(_loadProgress());
    }
  }

  @override
  void dispose() {
    unawaited(_authSub?.cancel() ?? Future<void>.value());
    _timer?.cancel();
    _flipBackTimer?.cancel();
    _clock.dispose();
    super.dispose();
  }

  /// Reads where the player left off: the device cache first, then the
  /// server. Either failing leaves the other standing; both failing
  /// leaves level one open and no progress line shown. The board is
  /// never gated on this.
  Future<void> _loadProgress() async {
    // Whose progress this read is for, captured before any await: a
    // sign-in change mid-read must not land the old account's ladder
    // (or its cache copy) on the new account.
    final uid = _uid;
    final generation = _progressGeneration;
    final repository = widget.repository;
    var cleared = 0;
    var known = false;
    try {
      final prefs = await SharedPreferences.getInstance();
      final cached = prefs.getInt(_cacheKeyFor(_clearedCacheKey, uid)) ?? 0;
      if (cached > 0) {
        cleared = cached;
        known = true;
      }
    } catch (_) {
      // No cache is not an error worth a message; the server may answer.
    }
    try {
      final progress = await repository.loadGameProgress('cosmic_match');
      if (progress != null) {
        known = true;
        if (progress.clearedLevels > cleared) {
          cleared = progress.clearedLevels;
        }
      }
    } catch (_) {
      // Signed out or offline: the cache (or level one) carries the ladder.
    }
    if (!mounted || _uid != uid || generation != _progressGeneration) return;
    setState(() {
      if (cleared > _cleared) _cleared = cleared.clamp(0, memoryLevels.length);
      _progressKnown = _progressKnown || known;
      if (_autoSelectLevel && !_levelTouched && _phase == _Phase.start) {
        _level = _unlocked;
      }
    });
  }

  void _saveCleared() {
    // Keyed to the account that dealt the board, not whoever is signed
    // in by the time the write lands: a switch in between must not
    // write this clear into the next account's copy.
    final key = _cacheKeyFor(_clearedCacheKey, _dealUid);
    final cleared = _cleared;
    // Total by construction: a cache that cannot be written only means
    // the next visit asks the server again.
    unawaited(() async {
      try {
        final prefs = await SharedPreferences.getInstance();
        await prefs.setInt(key, cleared);
      } catch (_) {
        // See above.
      }
    }());
  }

  void _selectLevel(int level) {
    // A stale tap landing after the deal must not re-aim the board
    // being played (its spec, its settle level) at another rung.
    if (_phase != _Phase.start) return;
    final clamped = memoryLevelSpec(level).level;
    if (clamped > _unlocked && clamped != _level) return;
    setState(() {
      _levelTouched = true;
      _level = clamped;
    });
  }

  /// Deals a fresh board at [level] (the selected level by default) and
  /// starts its clock. This is the only place either happens.
  void _deal([int? level]) {
    // No door redeals a board in play: a double-tap on start/next (or
    // a stale finished-screen tap) must not mint a second session,
    // reset the clock, or orphan the first board's ticket.
    if (_phase == _Phase.playing) return;
    _dealUid = _uid;
    _dealRepository = widget.repository;
    _runTicket = widget.repository.startMiniGameSession('cosmic_match');
    _timer?.cancel();
    _flipBackTimer?.cancel();
    final spec = memoryLevelSpec(level ?? _level);
    final seed = widget.seed == null ? null : widget.seed! + _deals * 7919;
    setState(() {
      _level = spec.level;
      _phase = _Phase.playing;
      _deck = buildMemoryDeck(seed: seed, pairCount: spec.pairs);
      _faceUp.clear();
      _matchedPairs = 0;
      _combo = 1;
      _bestCombo = 1;
      _score = 0;
      _secondsLeft = spec.seconds;
      _clock.value = spec.seconds;
      _locked = false;
      _won = false;
      _feedback = null;
      _settled = false;
      _awarding = false;
      _play = null;
      _claimNote = null;
      _starsAwarded = null;
      _totalStars = null;
      _starsNote = null;
      _deals += 1;
    });
    _timer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!mounted || _phase != _Phase.playing) return;
      _secondsLeft -= 1;
      if (_secondsLeft <= 0) {
        _secondsLeft = 0;
        _clock.value = 0;
        _finish(won: false);
      } else {
        // Paint only: no setState, so the board does not rebuild
        // once a second for a number in the HUD.
        _clock.value = _secondsLeft;
      }
    });
  }

  void _finish({required bool won}) {
    if (_phase != _Phase.playing) return;
    _timer?.cancel();
    _flipBackTimer?.cancel();
    setState(() {
      _phase = _Phase.finished;
      _won = won;
      _locked = true;
      _awarding = won;
      if (won && _level > _cleared) _cleared = _level;
      _progressKnown = _progressKnown || won;
    });
    if (!won) return;
    _saveCleared();
    // Total by construction: both payout tries catch their own errors.
    unawaited(_settle());
  }

  /// Pays a cleared board exactly once: coins/XP and stars settle
  /// concurrently, each write-ahead queued under this deal's owner,
  /// so one refusing never costs the other and killing the app
  /// mid-settle loses neither. Every number shown afterwards is the
  /// server's.
  Future<void> _settle() async {
    if (_settled) return;
    _settled = true;
    final round = _deals;
    final level = _level;
    final score = _score;
    final ticket = _runTicket;

    bool current() => mounted && _deals == round && _phase == _Phase.finished;

    GameRunSettlement settlement;
    try {
      settlement = await (_dealRepository ?? widget.repository).settleGameRun(
        game: 'cosmic_match',
        score: score,
        level: level,
        stars: arcadeStarsPerRound,
        ticket: ticket,
      );
    } catch (error) {
      // The repository captures each leg's error, but a settle that
      // throws whole must still land honestly: spinner off, both
      // lines saying so, no unhandled async error, no fake success.
      if (!current()) return;
      setState(() {
        _awarding = false;
        if (_uid == _dealUid) {
          _claimNote =
              'تعذر تسجيل مكافأة العملات دلوقتي، بس نتيجتك محفوظة وتقدر تلعب تاني.';
          _starsNote =
              'تعذر تسجيل النجوم دلوقتي، بس مستواك اتفتح وتقدر تكمل لعب.';
        }
      });
      return;
    }
    if (!current()) return;
    if (_uid != _dealUid) {
      // Paid (or queued) for the account that dealt the board; its
      // numbers are not the new account's to read.
      setState(() => _awarding = false);
      return;
    }
    setState(() {
      final play = settlement.play;
      if (play != null) {
        if (play.ok) {
          _play = play;
        } else {
          _claimNote = memoryRefusalCopy(play);
        }
      } else {
        final error = settlement.playError;
        _claimNote = error is MobileSessionException &&
                error.message.trim().isNotEmpty
            ? error.message
            : 'تعذر تسجيل مكافأة العملات دلوقتي، بس نتيجتك محفوظة وتقدر تلعب تاني.';
      }
      final award = settlement.award;
      if (award != null) {
        if (award['queued_offline'] == true ||
            award['queued_offline'] == 'true') {
          _starsNote = 'نجومك محفوظة على الجهاز، وهتتزامن أول ما النت يرجع.';
        } else {
          final awarded = memoryAwardInt(award['stars_awarded']);
          if (awarded == null) {
            // The award answered without saying how many stars it paid:
            // unknown is not zero, so never print «مفيش نجوم جديدة».
            _starsNote = 'ما وصلش تأكيد بعدد النجوم في الرد، راجع رصيدك.';
          } else {
            _starsAwarded = awarded;
          }
          final total = memoryAwardInt(award['total_stars']);
          // A negative balance is a broken payload, not a number to
          // print: unknown total, omitted like a missing one.
          _totalStars = (total == null || total < 0) ? null : total;
        }
      } else if (settlement.awardError != null) {
        final error = settlement.awardError;
        _starsNote =
            error is MobileSessionException && error.message.trim().isNotEmpty
                ? error.message
                : 'تعذر تسجيل النجوم دلوقتي، بس مستواك اتفتح وتقدر تكمل لعب.';
      }
      _awarding = false;
    });
  }

  void _tap(int index) {
    if (_phase != _Phase.playing || _locked) return;
    // A stale tap from a bigger previous board must not index past
    // this deck, and a third card never joins a pair being judged.
    if (index < 0 || index >= _deck.length || _faceUp.length >= 2) return;
    final card = _deck[index];
    if (card.matched || card.faceUp) return;
    setState(() {
      card.faceUp = true;
      _faceUp.add(index);
    });
    if (_faceUp.length < 2) return;

    if (_faceUp[0] == _faceUp[1] ||
        _faceUp.any((i) => i < 0 || i >= _deck.length)) {
      _faceUp.clear();
      return;
    }
    final first = _deck[_faceUp[0]];
    final second = _deck[_faceUp[1]];
    if (first.pairId == second.pairId) {
      final gain = matchScore(combo: _combo, secondsLeft: _secondsLeft);
      setState(() {
        first.matched = true;
        second.matched = true;
        _matchedPairs += 1;
        _score += gain;
        _combo += 1;
        if (_combo > _bestCombo) _bestCombo = _combo;
        _feedback =
            'مطابقة! +$gain ${arabicPoints(gain)}، والكومبو بقى ×$_combo';
        _feedbackGood = true;
        _faceUp.clear();
      });
      if (_matchedPairs == _spec.pairs) _finish(won: true);
      return;
    }

    setState(() {
      _locked = true;
      _feedback = 'مش زي بعض، الكومبو هيرجع ×1';
      _feedbackGood = false;
    });
    _flipBackTimer?.cancel();
    _flipBackTimer = Timer(const Duration(milliseconds: 700), () {
      if (!mounted || _phase != _Phase.playing) return;
      setState(() {
        first.faceUp = false;
        second.faceUp = false;
        _faceUp.clear();
        _combo = 1;
        _locked = false;
      });
    });
  }

  void _backToStart() {
    // Only the finished screen offers this; a stale tap mid-board
    // must not pause the clock by leaving the phase, nor climb a
    // rung the player has not cleared.
    if (_phase != _Phase.finished) return;
    _timer?.cancel();
    _flipBackTimer?.cancel();
    setState(() {
      _phase = _Phase.start;
      _levelTouched = true;
      if (_won && _level < memoryLevels.length) _level += 1;
    });
  }

  void _leave() => Navigator.of(context).maybePop();

  @override
  Widget build(BuildContext context) {
    return switch (_phase) {
      _Phase.start => _buildStart(context),
      _Phase.playing => _buildPlaying(context),
      _Phase.finished => _buildFinished(context),
    };
  }

  Widget _buildStart(BuildContext context) {
    final t = context.qs;
    final g = t.game;
    final spec = _spec;
    return QsGameStartScreen(
      logo: const QsMemoryLogo(size: 84),
      title: 'الذاكرة الفضائية',
      howTo: 'اقلب الميداليات وطابق كل زوجين زي بعض قبل ما الوقت يخلص. '
          'المطابقات ورا بعض بتزوّد الكومبو ونقطك.',
      stats: [
        QsGameStartStat(label: 'أزواج المستوى', value: Text('${spec.pairs}')),
        QsGameStartStat(
          label: 'وقت المستوى',
          value: Text('${spec.seconds} ${arabicSeconds(spec.seconds)}'),
        ),
        if (_progressKnown && _cleared > 0)
          QsGameStartStat(
            label: 'خلصت',
            value: Text('$_cleared من ${memoryLevels.length}'),
          ),
      ],
      onStart: () => _deal(),
      extra: Column(
        children: [
          _LevelSelect(
            selected: _level,
            cleared: _cleared,
            unlocked: _unlocked,
            onSelect: _selectLevel,
          ),
          const SizedBox(height: QsSpace.sm),
          Text(
            'المستوى $_level: ${spec.pairs} ${_pairsWord(spec.pairs)} '
            'في ${spec.seconds} ${arabicSeconds(spec.seconds)}',
            textAlign: TextAlign.center,
            style: GameType.label(t, size: 13, color: g.inkSoft)
                .copyWith(fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: QsSpace.md),
          QsGameGhostButton(
            label: 'العودة للردهة',
            icon: const Icon(Icons.arrow_back_rounded),
            onPressed: _leave,
          ),
        ],
      ),
    );
  }

  Widget _buildPlaying(BuildContext context) {
    final t = context.qs;
    final g = t.game;
    final spec = _spec;
    return QsPaper(
      // A fitted page, not a list: the board takes the height that is left
      // instead of stopping two thirds down a tall phone and leaving the
      // rest as empty paper (main, 2026-12-27). Twenty-four cards at
      // 320x568 is the worst case, and it fits without a scroll.
      child: Padding(
        padding: const EdgeInsets.fromLTRB(
            QsSpace.page, QsSpace.md, QsSpace.page, QsSpace.md),
        child: Column(
          children: [
            Row(
              children: [
                _RoundIconButton(
                  icon: Icons.arrow_back_rounded,
                  label: 'العودة للردهة',
                  onTap: _leave,
                ),
                const SizedBox(width: QsSpace.sm),
                const QsMemoryLogo(size: 40),
                const SizedBox(width: QsSpace.sm),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('الذاكرة الفضائية',
                          style: GameType.heading(t, size: 20, color: g.ink)),
                      Text(
                        'المستوى $_level · طابقت $_matchedPairs من ${spec.pairs}',
                        style: GameType.label(t, size: 12, color: g.inkSoft),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: QsSpace.md),
            Row(
              children: [
                Expanded(
                  child: ValueListenableBuilder<int>(
                    valueListenable: _clock,
                    builder: (context, secondsLeft, _) => _HudStat(
                      label: 'الوقت',
                      icon: Icons.timer_outlined,
                      child: QsOdometer(
                        value: secondsLeft,
                        semanticsLabel: 'الوقت $secondsLeft',
                        style: GameType.number(t,
                            size: 22,
                            color: secondsLeft <= 10 ? g.brick : g.ink),
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: QsSpace.sm),
                Expanded(
                  child: _HudStat(
                    label: arabicPoints(_score),
                    icon: Icons.bolt_rounded,
                    child: QsOdometer(
                      value: _score,
                      semanticsLabel: 'النقاط $_score',
                      style: GameType.number(t, size: 22, color: g.ink),
                    ),
                  ),
                ),
                const SizedBox(width: QsSpace.sm),
                Expanded(
                  child: _HudStat(
                    label: 'الكومبو',
                    icon: Icons.local_fire_department_rounded,
                    child: Directionality(
                      textDirection: TextDirection.ltr,
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text('×',
                              style:
                                  GameType.number(t, size: 18, color: g.brass)),
                          QsOdometer(
                            value: _combo,
                            semanticsLabel: 'الكومبو $_combo',
                            style: GameType.number(t, size: 22, color: g.ink),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: QsSpace.sm),
            ValueListenableBuilder<int>(
              valueListenable: _clock,
              builder: (context, secondsLeft, _) => RepaintBoundary(
                child: _TimeBar(
                  fraction: spec.seconds == 0 ? 0 : secondsLeft / spec.seconds,
                  urgent: secondsLeft <= 10,
                ),
              ),
            ),
            SizedBox(
              height: 30,
              child: Center(
                child: _feedback == null
                    ? const SizedBox.shrink()
                    : Text(
                        _feedback!,
                        key: ValueKey(_feedback),
                        textAlign: TextAlign.center,
                        style: GameType.label(t,
                                size: 13,
                                color: _feedbackGood ? g.success : g.brick)
                            .copyWith(fontWeight: FontWeight.w800),
                      ),
              ),
            ),
            Expanded(
              child: Center(
                child: LayoutBuilder(
                  builder: (context, constraints) {
                    const gap = QsSpace.sm;
                    final columns = spec.columns;
                    final rows = (_deck.length / columns).ceil();
                    final ratio = spec.pairs <= 6
                        ? 1.12
                        : spec.pairs <= 8
                            ? 1.05
                            : 1.02;
                    // Both axes: the width decides on a narrow phone, the
                    // height decides once the board is the thing filling the
                    // page. Capped, because a medallion the size of a hand is
                    // not a better card than a medallion the size of a card.
                    final width = memoryCardWidth(
                      maxWidth: constraints.maxWidth,
                      maxHeight: constraints.maxHeight,
                      columns: columns,
                      rows: rows,
                      ratio: ratio,
                      gap: gap,
                    );
                    final height = width * ratio;
                    return Wrap(
                      spacing: gap,
                      runSpacing: gap,
                      alignment: WrapAlignment.center,
                      runAlignment: WrapAlignment.center,
                      children: [
                        for (var i = 0; i < _deck.length; i++)
                          SizedBox(
                            width: width,
                            height: height,
                            child: QsRise(
                              index: math.min(i, 8),
                              // The whole card is the target, as it was: the
                              // box is the size of the card, not of the
                              // medallion inside it.
                              child: RepaintBoundary(
                                child: _MedallionCard(
                                  key: Key('memory-card-$i'),
                                  card: _deck[i],
                                  width: width,
                                  height: height,
                                  onTap: () => _tap(i),
                                ),
                              ),
                            ),
                          ),
                      ],
                    );
                  },
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildFinished(BuildContext context) {
    final t = context.qs;
    final g = t.game;
    final spec = _spec;
    final hasNext = _won && _level < memoryLevels.length;
    return QsPaper(
      child: Stack(
        children: [
          Center(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(QsSpace.page),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 384),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    QsGameStamp(
                      text: _won ? 'خلصت المستوى' : 'الوقت خلص',
                      brass: !_won,
                    ),
                    const SizedBox(height: QsSpace.md),
                    Text(
                      _won
                          ? 'طابقت كل الأزواج في المستوى $_level'
                          : 'طابقت $_matchedPairs من ${spec.pairs} في المستوى $_level',
                      textAlign: TextAlign.center,
                      style: GameType.heading(t, size: 22, color: g.ink),
                    ),
                    const SizedBox(height: QsSpace.sm),
                    QsOdometer(
                      value: _score,
                      semanticsLabel: 'النقاط $_score',
                      style: GameType.number(t, size: 44, color: g.ink),
                    ),
                    Text(arabicPoints(_score),
                        style: GameType.label(t, size: 13, color: g.inkSoft)),
                    const SizedBox(height: QsSpace.md),
                    Wrap(
                      alignment: WrapAlignment.center,
                      spacing: QsSpace.sm,
                      runSpacing: QsSpace.sm,
                      children: [
                        _EndChip(
                          icon: Icons.grid_view_rounded,
                          text:
                              '$_matchedPairs من ${spec.pairs} ${_pairsWord(spec.pairs)}',
                        ),
                        _EndChip(
                          icon: Icons.local_fire_department_rounded,
                          text: 'أعلى كومبو ×$_bestCombo',
                        ),
                        if (_won)
                          _EndChip(
                            icon: Icons.timer_outlined,
                            text:
                                'فضل $_secondsLeft ${arabicSeconds(_secondsLeft)}',
                          ),
                      ],
                    ),
                    const SizedBox(height: QsSpace.md),
                    _ServerLines(
                      won: _won,
                      awarding: _awarding,
                      play: _play,
                      claimNote: _claimNote,
                      starsAwarded: _starsAwarded,
                      totalStars: _totalStars,
                      starsNote: _starsNote,
                    ),
                    const SizedBox(height: QsSpace.lg),
                    SizedBox(
                      width: double.infinity,
                      child: QsGameButton(
                        label: hasNext
                            ? 'المستوى اللي بعده'
                            : _won
                                ? 'العّب المستوى تاني'
                                : 'حاول تاني',
                        onPressed: () => _deal(hasNext ? _level + 1 : _level),
                      ),
                    ),
                    if (hasNext) ...[
                      const SizedBox(height: QsSpace.sm),
                      SizedBox(
                        width: double.infinity,
                        child: QsGameGhostButton(
                          label: 'العّب المستوى ده تاني',
                          icon: const Icon(Icons.refresh_rounded),
                          onPressed: () => _deal(_level),
                        ),
                      ),
                    ],
                    const SizedBox(height: QsSpace.sm),
                    SizedBox(
                      width: double.infinity,
                      child: QsGameGhostButton(
                        label: 'اختار مستوى',
                        icon: const Icon(Icons.grid_view_rounded),
                        onPressed: _backToStart,
                      ),
                    ),
                    const SizedBox(height: QsSpace.sm),
                    SizedBox(
                      width: double.infinity,
                      child: QsGameGhostButton(
                        label: 'العودة للردهة',
                        icon: const Icon(Icons.arrow_back_rounded),
                        onPressed: _leave,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          if (_won)
            Positioned.fill(
              child: QsPaperConfetti(
                key: ValueKey('memory-confetti-$_deals'),
                seed: widget.seed ?? 7,
              ),
            ),
        ],
      ),
    );
  }
}

String _pairsWord(int count) =>
    arabicCount(count, one: 'زوج', two: 'زوجان', few: 'أزواج', many: 'زوج');

/// The ten rungs as stamped buttons: cleared carries a check, the next
/// rung is open, the rest show their lock. Locked rungs are not
/// selectable; cleared ones replay freely.
class _LevelSelect extends StatelessWidget {
  const _LevelSelect({
    required this.selected,
    required this.cleared,
    required this.unlocked,
    required this.onSelect,
  });

  final int selected;
  final int cleared;
  final int unlocked;
  final ValueChanged<int> onSelect;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    final g = t.game;
    return Column(
      children: [
        Text(
          'اختار المستوى',
          style: GameType.label(t, size: 13, color: g.inkSoft)
              .copyWith(fontWeight: FontWeight.w800),
        ),
        const SizedBox(height: QsSpace.sm),
        Wrap(
          alignment: WrapAlignment.center,
          spacing: QsSpace.sm,
          runSpacing: QsSpace.sm,
          children: [
            for (final spec in memoryLevels)
              _LevelButton(
                key: Key('memory-level-${spec.level}'),
                level: spec.level,
                selected: spec.level == selected,
                cleared: spec.level <= cleared,
                locked: spec.level > unlocked && spec.level != selected,
                onTap: () => onSelect(spec.level),
              ),
          ],
        ),
      ],
    );
  }
}

class _LevelButton extends StatelessWidget {
  const _LevelButton({
    super.key,
    required this.level,
    required this.selected,
    required this.cleared,
    required this.locked,
    required this.onTap,
  });

  final int level;
  final bool selected;
  final bool cleared;
  final bool locked;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    final g = t.game;
    final label = 'المستوى $level'
        '${cleared ? '، خلصته' : locked ? '، مقفول' : ''}';
    return Semantics(
      button: true,
      selected: selected,
      enabled: !locked,
      label: label,
      child: ExcludeSemantics(
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: locked ? null : onTap,
          child: Opacity(
            opacity: locked ? 0.55 : 1,
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: selected ? g.primaryFill : g.paperRaised,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(
                  color: selected ? g.brass : g.lineStrong,
                  width: selected ? 2 : 1,
                ),
              ),
              child: SizedBox(
                width: 52,
                height: 52,
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Text(
                      '$level',
                      style: GameType.number(t,
                          size: 18, color: selected ? g.onPrimary : g.ink),
                    ),
                    SizedBox(
                      height: 13,
                      child: cleared
                          ? Icon(Icons.check_rounded,
                              size: 13,
                              color: selected ? g.onPrimary : g.success)
                          : locked
                              ? Icon(Icons.lock_rounded,
                                  size: 12, color: g.inkFaint)
                              : null,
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

/// One HUD number on raised paper: icon and label over the rolling value.
class _HudStat extends StatelessWidget {
  const _HudStat(
      {required this.label, required this.icon, required this.child});

  final String label;
  final IconData icon;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    final g = t.game;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: g.paperRaised,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: g.line),
      ),
      // The card shrinks around the number, not the number with it: the
      // value is the only thing on the card that matters (main, 2026-12-27).
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
        child: Column(
          children: [
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(icon, size: 14, color: g.brass),
                const SizedBox(width: 4),
                Flexible(
                  child: Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: GameType.label(t, size: 11, color: g.inkFaint)
                        .copyWith(fontWeight: FontWeight.w700),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 1),
            child,
          ],
        ),
      ),
    );
  }
}

/// The clock as a brass rule that drains; brick once time runs short.
class _TimeBar extends StatelessWidget {
  const _TimeBar({required this.fraction, required this.urgent});

  final double fraction;
  final bool urgent;

  @override
  Widget build(BuildContext context) {
    final g = context.qsGame;
    return ExcludeSemantics(
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: g.paperDeep,
          borderRadius: BorderRadius.circular(999),
          border: Border.all(color: g.line),
        ),
        child: SizedBox(
          height: 8,
          child: FractionallySizedBox(
            alignment: AlignmentDirectional.centerStart,
            widthFactor: fraction.clamp(0, 1),
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: urgent ? g.brick : g.brass,
                borderRadius: BorderRadius.circular(999),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _EndChip extends StatelessWidget {
  const _EndChip({required this.icon, required this.text});

  final IconData icon;
  final String text;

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
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 15, color: g.brass),
            const SizedBox(width: 5),
            Text(text,
                style: GameType.label(t, size: 12, color: g.ink)
                    .copyWith(fontWeight: FontWeight.w700)),
          ],
        ),
      ),
    );
  }
}

/// The payout as the server reported it — coins, XP and stars only ever
/// appear with the numbers the response carried, and a refusal or a
/// failure says so in its own line without hiding the other half.
class _ServerLines extends StatelessWidget {
  const _ServerLines({
    required this.won,
    required this.awarding,
    required this.play,
    required this.claimNote,
    required this.starsAwarded,
    required this.totalStars,
    required this.starsNote,
  });

  final bool won;
  final bool awarding;
  final MiniGamePlay? play;
  final String? claimNote;
  final int? starsAwarded;
  final int? totalStars;
  final String? starsNote;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    final g = t.game;
    final body = GameType.body(t, size: 14, color: g.inkSoft)
        .copyWith(fontWeight: FontWeight.w600);
    if (!won) {
      return Text(
        'مفيش مكافأة في الجولة دي، بس تقدر تحاول تاني على طول.',
        textAlign: TextAlign.center,
        style: body,
      );
    }
    final lines = <Widget>[];
    if (awarding) {
      lines.add(Row(
        mainAxisSize: MainAxisSize.min,
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          SizedBox(
            width: 16,
            height: 16,
            child: CircularProgressIndicator(strokeWidth: 2, color: g.brass),
          ),
          const SizedBox(width: QsSpace.sm),
          Text('بنسجل مكافأتك…', style: body),
        ],
      ));
    }
    final play = this.play;
    if (play != null) {
      // Sign-aware: a negative award must never print as «+-5».
      String signed(int value) => value >= 0 ? '+$value' : '$value';
      lines.add(Text(
        '${signed(play.coinsAwarded)} ${arabicCoins(play.coinsAwarded.abs())} '
        'و${signed(play.xpAwarded)} ${arabicXp(play.xpAwarded.abs())}',
        textAlign: TextAlign.center,
        style: body.copyWith(color: g.ink, fontWeight: FontWeight.w800),
      ));
    }
    if (claimNote != null) {
      lines.add(Text(claimNote!, textAlign: TextAlign.center, style: body));
    }
    final awarded = starsAwarded;
    if (awarded != null) {
      final total = totalStars;
      lines.add(Text(
        awarded > 0
            ? '+$awarded ${arabicStars(awarded)}'
                '${total == null ? '' : '، رصيدك $total ${arabicStars(total)}'}'
            : 'مفيش نجوم جديدة المرة دي'
                '${total == null ? '' : '، رصيدك $total ${arabicStars(total)}'}',
        textAlign: TextAlign.center,
        style: body.copyWith(color: g.ink, fontWeight: FontWeight.w800),
      ));
    }
    if (starsNote != null) {
      lines.add(Text(starsNote!, textAlign: TextAlign.center, style: body));
    }
    return Column(
      children: [
        for (var i = 0; i < lines.length; i++) ...[
          if (i > 0) const SizedBox(height: 4),
          lines[i],
        ],
      ],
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
      button: true,
      label: label,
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
              child: Icon(icon, size: 20, color: g.ink),
            ),
          ),
        ),
      ),
    );
  }
}

/// A brass-rimmed coin card. Face down it is a stamped medallion; face up
/// the stamp is the pair's mark and name. The flip is a rotateY with the
/// front counter-rotated past halfway; reduced motion swaps at once.
class _MedallionCard extends StatefulWidget {
  const _MedallionCard({
    super.key,
    required this.card,
    required this.width,
    required this.height,
    required this.onTap,
  });

  final MemoryCard card;

  /// The board already sized this card exactly (see memoryCardWidth),
  /// so the faces size themselves from these instead of each running
  /// its own LayoutBuilder on every board rebuild.
  final double width;
  final double height;
  final VoidCallback onTap;

  @override
  State<_MedallionCard> createState() => _MedallionCardState();
}

class _MedallionCardState extends State<_MedallionCard> {
  bool _pressed = false;

  bool get _open => widget.card.faceUp || widget.card.matched;

  void _setPressed(bool value) {
    if (!mounted || value == _pressed) return;
    setState(() => _pressed = value);
  }

  @override
  Widget build(BuildContext context) {
    final card = widget.card;
    final label = card.matched
        ? '${card.label}، اتطابقت'
        : card.faceUp
            ? card.label
            : 'ميدالية مقلوبة';
    final reduced = qsReduceMotion(context);
    return Semantics(
      button: true,
      enabled: !card.matched,
      label: label,
      child: ExcludeSemantics(
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: widget.onTap,
          onTapDown: (_) => _setPressed(true),
          onTapUp: (_) => _setPressed(false),
          onTapCancel: () => _setPressed(false),
          child: AnimatedScale(
            scale: _pressed && !reduced ? 0.96 : 1,
            duration: QsMotion.press,
            curve: QsMotion.easeEnter,
            // Declarative flip: the tween's end is the card's face, so a
            // tap that mutates the deck card animates to the new face on
            // the rebuild it causes. Reduced motion swaps at once.
            child: TweenAnimationBuilder<double>(
              tween: Tween<double>(
                begin: _open ? 1 : 0,
                end: _open ? 1 : 0,
              ),
              duration:
                  reduced ? Duration.zero : const Duration(milliseconds: 340),
              curve: QsMotion.easeTravel,
              builder: (context, t, _) {
                final front = t >= 0.5;
                return Transform(
                  alignment: Alignment.center,
                  transform: Matrix4.identity()
                    ..setEntry(3, 2, 0.001)
                    ..rotateY(math.pi * t),
                  child: front
                      ? Transform(
                          alignment: Alignment.center,
                          transform: Matrix4.identity()..rotateY(math.pi),
                          child: _CardFront(
                            card: card,
                            width: widget.width,
                            height: widget.height,
                          ),
                        )
                      : _CardBack(width: widget.width, height: widget.height),
                );
              },
            ),
          ),
        ),
      ),
    );
  }
}

/// The coin's back: a brass rim, a stamped star, three rivets under it.
class _CardBack extends StatelessWidget {
  const _CardBack({required this.width, required this.height});

  final double width;
  final double height;

  @override
  Widget build(BuildContext context) {
    final g = context.qsGame;
    final medallion = (math.min(width, height) * 0.52).clamp(34.0, 58.0);
    return DecoratedBox(
      decoration: BoxDecoration(
        color: g.paperDeep,
        borderRadius: BorderRadius.circular(QsRadius.tile),
        border: Border.all(color: g.brass, width: 1.5),
      ),
      child: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            DecoratedBox(
              decoration: BoxDecoration(
                color: g.paperRaised,
                shape: BoxShape.circle,
                border: Border.all(color: g.brass, width: 2),
              ),
              child: SizedBox(
                width: medallion,
                height: medallion,
                child: Center(
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      border: Border.all(color: g.lineStrong),
                    ),
                    child: SizedBox(
                      width: medallion - 10,
                      height: medallion - 10,
                      child: Icon(Icons.auto_awesome_rounded,
                          size: medallion * 0.42, color: g.brass),
                    ),
                  ),
                ),
              ),
            ),
            const SizedBox(height: 6),
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                for (var i = 0; i < 3; i++) ...[
                  if (i > 0) const SizedBox(width: 5),
                  DecoratedBox(
                    decoration:
                        BoxDecoration(color: g.brass, shape: BoxShape.circle),
                    child: const SizedBox(width: 4, height: 4),
                  ),
                ],
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// The coin's face: the pair's mark stamped in the medallion, its name
/// under it. A matched pair firms its rim to success and wears a check.
class _CardFront extends StatelessWidget {
  const _CardFront({
    required this.card,
    required this.width,
    required this.height,
  });

  final MemoryCard card;
  final double width;
  final double height;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    final g = t.game;
    // The label is part of the card, so it is sized from the card and
    // given a fixed two-line box: the medallion takes what is left.
    // It used to get a Flexible box that the medallion's height had
    // already eaten, so on a 320 phone «كأس البطولة» drew one line and
    // the second was gone - a clip, not an ellipsis (main, 2026-12-27).
    final labelSize = (width * 0.155).clamp(9.0, 13.0);
    final labelBox = labelSize * 1.25 * 2;
    final forMedallion = height - 8 - 4 - labelBox;
    final medallion =
        math.min(math.min(width * 0.46, forMedallion), 52.0).clamp(18.0, 52.0);
    return DecoratedBox(
      decoration: BoxDecoration(
        color: g.paperRaised,
        borderRadius: BorderRadius.circular(QsRadius.tile),
        border: Border.all(
          color: card.matched ? g.success : g.brass,
          width: card.matched ? 2 : 1.5,
        ),
      ),
      child: Stack(
        children: [
          Center(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  DecoratedBox(
                    decoration: BoxDecoration(
                      color: g.paperDeep,
                      shape: BoxShape.circle,
                      border: Border.all(
                        color: card.matched ? g.success : g.brass,
                        width: 1.5,
                      ),
                    ),
                    child: SizedBox(
                      width: medallion,
                      height: medallion,
                      child:
                          Icon(card.icon, size: medallion * 0.52, color: g.ink),
                    ),
                  ),
                  const SizedBox(height: 4),
                  SizedBox(
                    height: labelBox,
                    child: Text(
                      card.label,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      textAlign: TextAlign.center,
                      style: GameType.label(t, size: labelSize, color: g.ink)
                          .copyWith(fontWeight: FontWeight.w800, height: 1.25),
                    ),
                  ),
                ],
              ),
            ),
          ),
          if (card.matched)
            PositionedDirectional(
              top: 5,
              end: 5,
              child: DecoratedBox(
                decoration:
                    BoxDecoration(color: g.success, shape: BoxShape.circle),
                child: SizedBox(
                  width: 18,
                  height: 18,
                  child:
                      Icon(Icons.check_rounded, size: 12, color: g.paperRaised),
                ),
              ),
            ),
        ],
      ),
    );
  }
}
