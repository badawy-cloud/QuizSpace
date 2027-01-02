// «صياد الكلمات» — the paper-and-ink hunt, native twin of the web's
// WordHunterGame.tsx. A category hint, a shuffled row of letterpress tiles,
// answer slots: tap tiles to build the word before the bar drains. Three
// hearts; a wrong full word or an empty bar costs one. Points grow with the
// word, the time left and the streak; a hint stamps the first letter in for
// points. Every five solved words is a level and the words lengthen with it
// (the ladder and the bank live in lib/arcade/word_hunter_*.dart).
//
// A level game under the unlimited policy (QsGamePolicy.levelGames): play
// and rewards stay open all the time, so there is no allowance read, no
// attempts stat and no lockout anywhere on this screen. Both payouts fail
// soft and independently — coins/XP through claimMiniGamePlay, stars
// through awardGameStars at the server's existing cap and idempotency — so
// a refused claim never takes the stars down with it. Progress is honest
// numbers only: the local best on this device and the server's cleared
// levels when that read answers.

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../arcade/game_logos.dart';
import '../arcade/game_progress_cache.dart';
import '../arcade/word_hunter_engine.dart';
import '../arcade/word_hunter_words.dart';
import '../data/quizspace_repository.dart';
import '../design/qs_game_type.dart';
import '../design/qs_game_widgets.dart';
import '../design/qs_motion.dart';
import '../design/qs_tokens.dart';
import '../widgets/mascot/cosmo_mascot.dart';

/// The local best's key, the same name the web keeps it under.
const String _bestKey = 'qs_word_hunter_best';

enum _Phase { start, playing, over }

/// The letters sitting in [slots], in slot order ('' for an empty or
/// unknown slot), resolved through the deal's id map. The screen used
/// to linear-scan the tile row for every slot on every build, hint
/// and word check; the map is built once per deal/shuffle instead.
@visibleForTesting
List<String> wordHunterPlacedLetters(
        List<int?> slots, Map<int, WordHunterTile> tilesById) =>
    [
      for (final tileId in slots)
        tileId == null ? '' : tilesById[tileId]?.letter ?? '',
    ];

class WordHunterScreen extends StatefulWidget {
  const WordHunterScreen({super.key, required this.repository, this.seed});

  final QuizSpaceRepository repository;

  /// Deals the same hunt every time when set; captures and tests only.
  final int? seed;

  @override
  State<WordHunterScreen> createState() => _WordHunterScreenState();
}

class _WordHunterScreenState extends State<WordHunterScreen>
    with TickerProviderStateMixin {
  late final WordHunterDealer _dealer = WordHunterDealer(
      random: widget.seed == null ? null : math.Random(widget.seed));

  _Phase _phase = _Phase.start;
  WordHunterRun _run = WordHunterRun();
  WordHunterEntry? _entry;
  List<WordHunterTile> _tiles = const [];

  /// Id lookup for [_tiles], rebuilt only when the row is dealt or
  /// shuffled — never per build.
  Map<int, WordHunterTile> _tilesById = const {};
  List<int?> _slots = const [];

  /// Who started this run, captured at the start door: the best-score
  /// cache write at the end belongs to that account even if the
  /// sign-in changed mid-hunt.
  String? _runUid;

  /// The draining bar's value, kept out of setState: the tick runs every
  /// 100ms, and rebuilding the whole hunt (tiles, slots, header) ten times
  /// a second for one bar is the lag. Only the bar listens.
  final ValueNotifier<double> _timeLeft = ValueNotifier<double>(0);
  int _timeTotal = 1;

  /// True while a solved or wrong word is being shown: the bar does not
  /// bite and the board does not take taps until the next word is dealt.
  bool _busy = false;
  bool _shaking = false;
  int? _lastGain;

  int _best = 0;
  bool _newRecord = false;
  int? _serverClearedLevels;
  ({int coins, int xp})? _earned;
  String? _rewardNote;
  int _confettiSeed = 0;

  GameRunTicket? _runTicket;
  Timer? _tick;
  Timer? _dealTimer;
  Timer? _heartTimer;
  Timer? _shakeTimer;

  // Created in initState, not lazily: a run that never shakes or pops must
  // still dispose real controllers, not create them on the way out.
  late final AnimationController _shakeController;
  late final AnimationController _popController;

  @override
  void initState() {
    super.initState();
    _shakeController = AnimationController(
      vsync: this,
      duration: QsMotion.shake,
    );
    _popController = AnimationController(
      vsync: this,
      duration: QsMotion.pop,
    );
    unawaited(_loadBest().catchError((Object _) {}));
    unawaited(_loadProgress().catchError((Object _) {}));
  }

  String? get _uid {
    try {
      return widget.repository.currentUser?.uid;
    } catch (_) {
      return null;
    }
  }

  @override
  void didUpdateWidget(WordHunterScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (identical(oldWidget.repository, widget.repository)) return;
    // A new repository is a new session: the old account's hunt, best
    // and progress must not sit under the new one, and its timers
    // must not deal into it. Fields only — this rebuild shows them.
    _tick?.cancel();
    _dealTimer?.cancel();
    _heartTimer?.cancel();
    _shakeTimer?.cancel();
    _phase = _Phase.start;
    _run = WordHunterRun();
    _entry = null;
    _tiles = const [];
    _tilesById = const {};
    _slots = const [];
    _busy = false;
    _shaking = false;
    _lastGain = null;
    _best = 0;
    _newRecord = false;
    _serverClearedLevels = null;
    _earned = null;
    _rewardNote = null;
    _runTicket = null;
    _runUid = null;
    unawaited(_loadBest().catchError((Object _) {}));
    unawaited(_loadProgress().catchError((Object _) {}));
  }

  @override
  void dispose() {
    _tick?.cancel();
    _dealTimer?.cancel();
    _heartTimer?.cancel();
    _shakeTimer?.cancel();
    _shakeController.dispose();
    _popController.dispose();
    _timeLeft.dispose();
    super.dispose();
  }

  /// The cache key for a [uid] captured earlier; progress never
  /// crosses accounts, and a captured guest stays the guest key.
  String _cacheKey(String base, String? uid) => gameProgressCacheKey(base, uid);

  Future<void> _loadBest() async {
    // Whose best this is, captured before the await: an account
    // switch mid-read must not land the old best on the new screen
    // (or read the new account's copy into the old visit).
    final uid = _uid;
    final prefs = await SharedPreferences.getInstance();
    if (!mounted || _uid != uid) return;
    final best = math.max(0, prefs.getInt(_cacheKey(_bestKey, uid)) ?? 0);
    if (best == _best) return;
    setState(() => _best = best);
  }

  /// What the account already holds, for the start screen. Fails soft: a
  /// signed-out player or a server without the progress read simply sees
  /// no number rather than an invented one.
  Future<void> _loadProgress() async {
    final uid = _uid;
    try {
      final progress =
          await widget.repository.loadGameProgress(wordHunterGameId);
      if (!mounted || _uid != uid) return;
      if (progress != null && progress.clearedLevels > 0) {
        setState(() => _serverClearedLevels = progress.clearedLevels);
      }
    } catch (_) {
      // No progress line; the hunt itself never waits on this read.
    }
  }

  void _startRun() {
    // No door restarts a hunt in play: a double-tap on start/play-again
    // must not mint a second session and orphan the first ticket.
    if (_phase == _Phase.playing) return;
    _runUid = _uid;
    _runTicket = widget.repository.startMiniGameSession(wordHunterGameId);
    _dealTimer?.cancel();
    _heartTimer?.cancel();
    _shakeTimer?.cancel();
    _dealer.reset();
    setState(() {
      _run = WordHunterRun();
      _newRecord = false;
      _earned = null;
      _rewardNote = null;
      _phase = _Phase.playing;
    });
    _dealWord(0);
    _tick?.cancel();
    // The bar drains in tenth-second steps so it moves like a bar, not a
    // clock. While a word is being shown (_busy) it freezes entirely.
    _tick = Timer.periodic(const Duration(milliseconds: 100), (_) {
      if (!mounted || _phase != _Phase.playing || _busy) return;
      _timeLeft.value =
          math.max(0, ((_timeLeft.value - 0.1) * 10).round() / 10);
      if (_timeLeft.value <= 0 && _entry != null) _loseHeart();
    });
  }

  void _dealWord(int forSolved) {
    final deal = _dealer.deal(forSolved);
    setState(() {
      _entry = deal.entry;
      _tiles = deal.tiles;
      _tilesById = {for (final tile in deal.tiles) tile.id: tile};
      _slots = List<int?>.filled(deal.tiles.length, null);
      _timeTotal = deal.seconds;
      _timeLeft.value = deal.seconds.toDouble();
      _lastGain = null;
      _shaking = false;
      _busy = false;
    });
  }

  List<String> get _placedLetters =>
      wordHunterPlacedLetters(_slots, _tilesById);

  void _placeTile(WordHunterTile tile) {
    if (_phase != _Phase.playing || _busy || _slots.contains(tile.id)) return;
    final emptyIndex = _slots.indexOf(null);
    if (emptyIndex == -1) return;
    final nextSlots = [..._slots];
    nextSlots[emptyIndex] = tile.id;
    setState(() => _slots = nextSlots);
    _checkWord(nextSlots);
  }

  void _liftSlot(int index) {
    if (_phase != _Phase.playing || _busy || _slots[index] == null) return;
    final nextSlots = [..._slots];
    nextSlots[index] = null;
    setState(() => _slots = nextSlots);
  }

  void _clearSlots() {
    if (_phase != _Phase.playing || _busy) return;
    setState(() => _slots = List<int?>.filled(_slots.length, null));
  }

  void _shuffleTiles() {
    if (_phase != _Phase.playing || _busy) return;
    final placed = {
      for (final id in _slots)
        if (id != null) id
    };
    final shuffled = _dealer.shuffleLoose(_tiles, placed);
    setState(() {
      _tiles = shuffled;
      _tilesById = {for (final tile in shuffled) tile.id: tile};
    });
  }

  /// The hint stamps the next wrong/empty slot's letter in for points,
  /// every press — it used to stop after the first letter, so a second
  /// press did nothing. The tile comes from the loose tiles first, then
  /// from a wrong slot; a tile already sitting correctly is never
  /// stolen, and the slot a moved tile left empties.
  void _useHint() {
    final entry = _entry;
    if (_phase != _Phase.playing || _busy || entry == null) return;
    final letters = [
      for (final rune in entry.word.runes) String.fromCharCode(rune),
    ];
    final placed = _placedLetters;
    var slot = -1;
    for (var i = 0; i < letters.length && i < placed.length; i++) {
      if (placed[i] != letters[i]) {
        slot = i;
        break;
      }
    }
    if (slot < 0) return;
    final wanted = letters[slot];
    final placedIds = {
      for (final id in _slots)
        if (id != null) id,
    };
    var tile = _tiles
        .where((t) => t.letter == wanted && !placedIds.contains(t.id))
        .firstOrNull;
    if (tile == null) {
      for (var i = 0; i < _slots.length; i++) {
        if (i == slot || placed[i] == letters[i]) continue;
        final candidate = _tilesById[_slots[i]];
        if (candidate != null && candidate.letter == wanted) {
          tile = candidate;
          break;
        }
      }
    }
    if (tile == null) return;
    final nextSlots = [for (final id in _slots) id == tile.id ? null : id];
    nextSlots[slot] = tile.id;
    setState(() {
      _run.deductHint();
      _slots = nextSlots;
    });
    _checkWord(nextSlots);
  }

  void _checkWord(List<int?> nextSlots) {
    final entry = _entry;
    if (entry == null || nextSlots.contains(null)) return;
    final built = wordHunterPlacedLetters(nextSlots, _tilesById).join();
    _busy = true;
    if (built == entry.word) {
      final gain = _run.solve(
        wordLength: entry.word.runes.length,
        timeLeft: _timeLeft.value,
      );
      setState(() => _lastGain = gain);
      if (!qsReduceMotion(context)) _popController.forward(from: 0);
      final nextSolved = _run.solved;
      _dealTimer?.cancel();
      _dealTimer = Timer(const Duration(milliseconds: 420), () {
        if (!mounted || _phase != _Phase.playing) return;
        _dealWord(nextSolved);
      });
    } else {
      setState(() => _shaking = true);
      if (!qsReduceMotion(context)) _shakeController.forward(from: 0);
      _shakeTimer?.cancel();
      _shakeTimer = Timer(const Duration(milliseconds: 340), () {
        if (!mounted) return;
        setState(() => _shaking = false);
      });
      _heartTimer?.cancel();
      _heartTimer = Timer(const Duration(milliseconds: 360), () {
        if (!mounted || _phase != _Phase.playing) return;
        _loseHeart();
      });
    }
  }

  void _loseHeart() {
    final over = _run.loseHeart();
    if (over) {
      _finishRun();
    } else {
      _dealWord(_run.solved);
    }
  }

  void _finishRun() {
    _tick?.cancel();
    final finalScore = _run.score;
    final record = finalScore > _best && finalScore > 0;
    setState(() {
      _phase = _Phase.over;
      _busy = false;
      _newRecord = record;
      _confettiSeed += 1;
      if (record) _best = finalScore;
    });
    if (record) {
      unawaited(_saveBest(finalScore, _runUid).catchError((Object _) {}));
    }
    if (!_run.trySettle()) return;
    final ticket = _runTicket;
    unawaited(
      _settle(finalScore, _run.solved, ticket).catchError((Object _) {}),
    );
  }

  Future<void> _saveBest(int score, String? uid) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt(_cacheKey(_bestKey, uid), score);
  }

  /// The two payouts settle concurrently, each write-ahead queued
  /// under this run's owner, so a claim that throws or refuses never
  /// stops the stars being attempted. Every finished run settles —
  /// playing again pays again.
  Future<void> _settle(
      int finalScore, int finalSolved, GameRunTicket? ticket) async {
    final run = _run;
    bool current() => mounted && identical(_run, run);
    final settlement = await widget.repository.settleGameRun(
      game: wordHunterGameId,
      score: finalScore,
      level: wordHunterLevel(finalSolved),
      stars: wordHunterStars(finalSolved),
      ticket: ticket,
    );
    if (!current()) return;
    setState(() {
      final play = settlement.play;
      if (play != null) {
        if (play.ok) {
          _earned = (coins: play.coinsAwarded, xp: play.xpAwarded);
          _rewardNote = null;
        } else {
          _rewardNote =
              play.refusalNote ?? 'تعذر تسجيل الجولة دلوقتي، ونتيجتك محفوظة.';
        }
      } else {
        final error = settlement.playError;
        // The edge function refuses an unmigrated game id with this line;
        // it means the same as the web's unknown_game note.
        if (error is MobileSessionException &&
            error.message.trim() == 'اللعبة غير معروفة.') {
          _rewardNote =
              'مكافأة العملات لسه بتتجهز على السيرفر، ونتيجتك ونجومك محفوظين.';
        } else if (error is MobileSessionException &&
            error.message.trim().isNotEmpty) {
          _rewardNote = error.message;
        } else {
          _rewardNote = 'تعذر تسجيل الجولة دلوقتي، ونتيجتك محفوظة.';
        }
      }
      // Fail soft in words only when nothing else already explained the
      // run; an earned-coins panel is not overwritten by a stars hiccup.
      final award = settlement.award;
      if (award != null &&
          award['queued_offline'] == true &&
          _rewardNote == null &&
          _earned == null) {
        _rewardNote = 'نجومك محفوظة على الجهاز، وهتتزامن أول ما النت يرجع.';
      } else if (settlement.awardError != null &&
          _rewardNote == null &&
          _earned == null) {
        _rewardNote = 'تعذر تسجيل النجوم دلوقتي.';
      }
    });
  }

  void _backToLobby() => Navigator.maybePop(context);

  @override
  Widget build(BuildContext context) {
    if (_phase == _Phase.start) {
      return QsGameStartScreen(
        logo: const QsWordHunterLogo(size: 84),
        title: 'صياد الكلمات',
        // Shorter on purpose: the longer line ended with a single word on
        // its own, and it was saying the same thing twice (main, 2026-12-27).
        howTo:
            'رتب الحروف المبعثرة وكون الكلمة من فئتها قبل ما الوقت يخلص. عندك ثلاثة قلوب، والعب براحتك.',
        stats: [
          if (_best > 0)
            QsGameStartStat(
              label: 'أفضل نتيجة',
              value: QsOdometer(value: _best),
            ),
          if (_serverClearedLevels != null)
            QsGameStartStat(
              label: 'أعلى مستوى',
              value: Text('$_serverClearedLevels'),
            ),
        ],
        onStart: _startRun,
        playPolicy: QsGamePolicy.levelGames,
        extra: QsGameGhostButton(
          label: 'العودة للردهة',
          onPressed: _backToLobby,
        ),
      );
    }

    final entry = _entry;
    final t = context.qs;
    return QsPaper(
      child: SafeArea(
        child: Stack(
          children: [
            Positioned.fill(
              // Centred, not top-heavy: the board used to end two thirds
              // down and leave the rest of a timed game as an empty field
              // (main, 2026-12-27). A long board still scrolls.
              child: Center(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.all(QsSpace.page),
                  child: Center(
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 560),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          _Header(
                            level: _run.level,
                            solved: _run.solved,
                            onBack: _backToLobby,
                          ),
                          const SizedBox(height: 14),
                          _StatRow(
                            score: _run.score,
                            multiplier: _run.multiplier,
                            hearts: _run.hearts,
                          ),
                          if (_run.streak >= 3) ...[
                            const SizedBox(height: 10),
                            Row(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                const CosmoMascot(
                                    state: MascotState.streak, size: 68),
                                const SizedBox(width: 8),
                                Text(
                                  'سلسلة ${_run.streak} صح ورا بعض، النقاط ×${_run.multiplier}',
                                  style: GameType.body(t,
                                          size: 13.5, color: t.game.ink)
                                      .copyWith(fontWeight: FontWeight.w700),
                                ),
                              ],
                            ),
                          ],
                          const SizedBox(height: 14),
                          ValueListenableBuilder<double>(
                            valueListenable: _timeLeft,
                            // Ten ticks a second repaint the bar alone,
                            // never the tiles/slots sharing its layer.
                            builder: (context, timeLeft, _) => RepaintBoundary(
                              child: _TimerBar(
                                fraction:
                                    _timeTotal > 0 ? timeLeft / _timeTotal : 0,
                                low: timeLeft <= 5,
                                secondsLeft: timeLeft.ceil(),
                              ),
                            ),
                          ),
                          if (entry != null) ...[
                            const SizedBox(height: 18),
                            _CategoryLine(
                              category: entry.category,
                              lastGain: _lastGain,
                            ),
                            const SizedBox(height: 16),
                            _SlotsRow(
                              letters: _placedLetters,
                              shaking: _shaking,
                              shake: _shakeController,
                              pop: _popController,
                              onLift: _liftSlot,
                            ),
                            const SizedBox(height: 18),
                            _TilesRow(
                              tiles: _tiles,
                              placedIds: {
                                for (final id in _slots)
                                  if (id != null) id,
                              },
                              onPlace: _placeTile,
                            ),
                            const SizedBox(height: 18),
                            _ToolsRow(
                              onHint: _useHint,
                              onShuffle: _shuffleTiles,
                              onClear: _clearSlots,
                            ),
                          ],
                          const SizedBox(height: 12),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
            if (_phase == _Phase.over)
              _EndOverlay(
                newRecord: _newRecord,
                score: _run.score,
                solved: _run.solved,
                level: _run.level,
                best: _best,
                earned: _earned,
                rewardNote: _rewardNote,
                confettiSeed: _confettiSeed,
                onPlayAgain: _startRun,
                onBack: _backToLobby,
              ),
          ],
        ),
      ),
    );
  }
}

/// Logo, name and where the hunt stands, with the quiet door back.
class _Header extends StatelessWidget {
  const _Header({
    required this.level,
    required this.solved,
    required this.onBack,
  });

  final int level;
  final int solved;
  final VoidCallback onBack;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    final g = t.game;
    return Row(
      children: [
        const QsWordHunterLogo(size: 44),
        const SizedBox(width: 10),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'صياد الكلمات',
                style: GameType.heading(t, size: 20, color: g.ink)
                    .copyWith(fontWeight: FontWeight.w800),
              ),
              Text(
                'المستوى $level · حللت $solved كلمة',
                style: GameType.label(t, size: 12, color: g.inkSoft)
                    .copyWith(fontWeight: FontWeight.w700),
              ),
            ],
          ),
        ),
        QsGameGhostButton(label: 'العودة للردهة', onPressed: onBack),
      ],
    );
  }
}

/// Score, streak multiplier and hearts — the web's three stat boxes.
class _StatRow extends StatelessWidget {
  const _StatRow({
    required this.score,
    required this.multiplier,
    required this.hearts,
  });

  final int score;
  final int multiplier;
  final int hearts;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    final g = t.game;
    return Row(
      children: [
        Expanded(
          child: _StatBox(
            label: 'النقاط',
            child: QsOdometer(
              value: score,
              style: GameType.number(t, size: 19, color: g.ink),
            ),
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: _StatBox(
            label: 'سلسلة الصيد',
            child: Directionality(
              textDirection: TextDirection.ltr,
              child: Text(
                '×$multiplier',
                style: GameType.number(t, size: 19, color: g.ink),
              ),
            ),
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: _StatBox(
            label: 'القلوب',
            child: Semantics(
              container: true,
              label: 'القلوب المتبقية $hearts',
              child: ExcludeSemantics(
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    for (var i = 0; i < wordHunterMaxHearts; i++)
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 1),
                        child: Icon(
                          Icons.favorite,
                          size: 20,
                          color: i < hearts
                              ? g.brick
                              : g.brick.withValues(alpha: 0.25),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _StatBox extends StatelessWidget {
  const _StatBox({required this.label, required this.child});

  final String label;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    final g = t.game;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: g.paperRaised,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: g.line),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              label,
              style: GameType.label(t, size: 11, color: g.inkFaint)
                  .copyWith(fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 2),
            SizedBox(height: 24, child: Center(child: child)),
          ],
        ),
      ),
    );
  }
}

/// The draining bar: brass, brick when five seconds or less remain, drawn
/// from the start side so it empties the way the web's scaleX does in RTL.
class _TimerBar extends StatelessWidget {
  const _TimerBar({
    required this.fraction,
    required this.low,
    required this.secondsLeft,
  });

  final double fraction;
  final bool low;
  final int secondsLeft;

  @override
  Widget build(BuildContext context) {
    final g = context.qsGame;
    return Semantics(
      container: true,
      label: 'الوقت المتبقي $secondsLeft ثانية',
      child: ExcludeSemantics(
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: g.paperDeep,
            borderRadius: BorderRadius.circular(999),
            border: Border.all(color: g.lineStrong),
          ),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(999),
            child: SizedBox(
              height: 10,
              child: FractionallySizedBox(
                alignment: AlignmentDirectional.centerStart,
                widthFactor: fraction.clamp(0.0, 1.0),
                child: ColoredBox(color: low ? g.brick : g.brass),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// «الكلمة من فئة …» with the hand-drawn brass squiggle under the category,
/// and the caught word's +gain beside it.
class _CategoryLine extends StatelessWidget {
  const _CategoryLine({required this.category, required this.lastGain});

  final String category;
  final int? lastGain;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    final g = t.game;
    final style = GameType.body(t, size: 15, color: g.ink)
        .copyWith(fontWeight: FontWeight.w700);
    return Wrap(
      alignment: WrapAlignment.center,
      crossAxisAlignment: WrapCrossAlignment.center,
      spacing: 6,
      children: [
        Text('الكلمة من فئة', style: style),
        IntrinsicWidth(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                category,
                style: style.copyWith(fontWeight: FontWeight.w900),
              ),
              // Air under the baseline: the squiggle used to sit on the
              // descenders of «مهن» and cross the letter instead of
              // underlining it (main, 2026-12-27). The gap scales with the
              // text, so the smallest scale still clears.
              const SizedBox(height: 3),
              CustomPaint(
                size: const Size(double.infinity, 6),
                painter: _SquigglePainter(g.brass),
              ),
              const SizedBox(height: 2),
            ],
          ),
        ),
        if (lastGain != null)
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.check, size: 18, color: g.success),
              Text(
                '+$lastGain',
                style: GameType.number(t, size: 16, color: g.success),
              ),
            ],
          ),
      ],
    );
  }
}

class _SquigglePainter extends CustomPainter {
  const _SquigglePainter(this.color);

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.4
      ..strokeCap = StrokeCap.round;
    final path = Path()..moveTo(1, size.height * 0.66);
    const humps = 4;
    for (var i = 0; i < humps; i++) {
      final x0 = size.width * i / humps;
      final x1 = size.width * (i + 1) / humps;
      path.quadraticBezierTo(
        (x0 + x1) / 2,
        i.isEven ? 0 : size.height,
        x1,
        size.height * 0.58,
      );
    }
    canvas.drawPath(path, paint);
  }

  @override
  bool shouldRepaint(_SquigglePainter oldDelegate) =>
      oldDelegate.color != color;
}

/// The answer slots in logical (word) order; RTL lays the first slot at the
/// right. Shakes on a wrong word, pops on a caught one — transform only,
/// and neither runs under reduced motion (the controllers stay at rest).
class _SlotsRow extends StatelessWidget {
  const _SlotsRow({
    required this.letters,
    required this.shaking,
    required this.shake,
    required this.pop,
    required this.onLift,
  });

  final List<String> letters;
  final bool shaking;
  final AnimationController shake;
  final AnimationController pop;
  final ValueChanged<int> onLift;

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: Listenable.merge([shake, pop]),
      builder: (context, child) {
        final shakeT = shake.value;
        final dx = shakeT == 0 || shakeT == 1
            ? 0.0
            : math.sin(shakeT * math.pi * 6) * 8 * (1 - shakeT);
        final popT = pop.value;
        final scale =
            popT == 0 || popT == 1 ? 1.0 : 1 + 0.12 * math.sin(popT * math.pi);
        return Transform.translate(
          offset: Offset(dx, 0),
          child: Transform.scale(scale: scale, child: child),
        );
      },
      child: Wrap(
        alignment: WrapAlignment.center,
        spacing: 8,
        runSpacing: 8,
        children: [
          for (var i = 0; i < letters.length; i++)
            _Slot(
              key: ValueKey('wh-slot-$i'),
              letter: letters[i],
              shaking: shaking,
              onTap: () => onLift(i),
            ),
        ],
      ),
    );
  }
}

/// One slot: a dashed-feeling well when empty (deep paper, quiet edge),
/// raised paper with a brass edge once a letter sits in it, brick while
/// the wrong word shakes. At least 48dp both ways.
class _Slot extends StatelessWidget {
  const _Slot({
    super.key,
    required this.letter,
    required this.shaking,
    required this.onTap,
  });

  final String letter;
  final bool shaking;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    final g = t.game;
    final filled = letter.isNotEmpty;
    final edge = shaking
        ? g.brick
        : filled
            ? g.brass
            : g.lineStrong;
    return Semantics(
      container: true,
      button: filled,
      label: filled ? 'حرف $letter، اضغط للإرجاع' : 'خانة فاضية',
      onTap: filled ? onTap : null,
      child: ExcludeSemantics(
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: onTap,
          child: Container(
            width: 50,
            height: 58,
            decoration: BoxDecoration(
              color: filled ? g.paperRaised : g.paperDeep,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: edge, width: filled ? 1.5 : 1),
            ),
            child: Center(
              child: Text(
                letter,
                style: GameType.letter(
                  t,
                  size: 26,
                  color: shaking ? g.brick : g.ink,
                  weight: FontWeight.w800,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// The shuffled letterpress tiles. Each letter is its own text, so it
/// renders in isolated form; used tiles fade out of play.
class _TilesRow extends StatelessWidget {
  const _TilesRow({
    required this.tiles,
    required this.placedIds,
    required this.onPlace,
  });

  final List<WordHunterTile> tiles;
  final Set<int> placedIds;
  final ValueChanged<WordHunterTile> onPlace;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    final g = t.game;
    return Wrap(
      alignment: WrapAlignment.center,
      spacing: 8,
      runSpacing: 8,
      children: [
        for (var i = 0; i < tiles.length; i++)
          QsRise(
            index: math.min(i, 8),
            child: SizedBox(
              width: 56,
              height: 64,
              child: QsGameTile(
                key: ValueKey('wh-tile-${tiles[i].id}'),
                used: placedIds.contains(tiles[i].id),
                semanticLabel: 'حرف ${tiles[i].letter}',
                onTap: () => onPlace(tiles[i]),
                child: SizedBox(
                  width: 50,
                  height: 58,
                  child: Center(
                    child: Text(
                      tiles[i].letter,
                      style: GameType.letter(
                        t,
                        size: 26,
                        color: g.ink,
                        weight: FontWeight.w800,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }
}

/// Hint, shuffle, clear — the web's three quiet tools.
class _ToolsRow extends StatelessWidget {
  const _ToolsRow({
    required this.onHint,
    required this.onShuffle,
    required this.onClear,
  });

  final VoidCallback onHint;
  final VoidCallback onShuffle;
  final VoidCallback onClear;

  @override
  Widget build(BuildContext context) {
    return Wrap(
      alignment: WrapAlignment.center,
      spacing: 8,
      runSpacing: 8,
      children: [
        QsGameGhostButton(
          key: const ValueKey('wh-hint'),
          label: 'تلميح حرف ($wordHunterHintCost نقطة)',
          icon: const Icon(Icons.lightbulb_outline),
          onPressed: onHint,
        ),
        QsGameGhostButton(
          key: const ValueKey('wh-shuffle'),
          label: 'خلط الحروف',
          icon: const Icon(Icons.shuffle),
          onPressed: onShuffle,
        ),
        QsGameGhostButton(
          key: const ValueKey('wh-clear'),
          label: 'مسح',
          icon: const Icon(Icons.delete_outline),
          onPressed: onClear,
        ),
      ],
    );
  }
}

/// The end of the hunt: stamp, odometer score, what the server paid (or
/// why it has not yet), confetti, and the one primary door — play again.
class _EndOverlay extends StatelessWidget {
  const _EndOverlay({
    required this.newRecord,
    required this.score,
    required this.solved,
    required this.level,
    required this.best,
    required this.earned,
    required this.rewardNote,
    required this.confettiSeed,
    required this.onPlayAgain,
    required this.onBack,
  });

  final bool newRecord;
  final int score;
  final int solved;
  final int level;
  final int best;
  final ({int coins, int xp})? earned;
  final String? rewardNote;
  final int confettiSeed;
  final VoidCallback onPlayAgain;
  final VoidCallback onBack;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    final g = t.game;
    return Positioned.fill(
      child: Stack(
        children: [
          ColoredBox(color: g.scrim),
          Center(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(QsSpace.page),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 384),
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: g.paperRaised,
                    borderRadius: BorderRadius.circular(24),
                    border: Border.all(color: g.brass),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Center(
                          child: QsPop(
                            trigger: score,
                            playOnMount: true,
                            child: CosmoMascot(
                              state: newRecord
                                  ? MascotState.success
                                  : score > 0
                                      ? MascotState.win
                                      : MascotState.lose,
                              size: 140,
                            ),
                          ),
                        ),
                        const SizedBox(height: 8),
                        Center(
                          child: newRecord
                              ? const QsGameStamp(text: 'رقم قياسي جديد')
                              : const QsGameStamp(
                                  text: 'انتهى الصيد', brass: true),
                        ),
                        const SizedBox(height: 16),
                        Text(
                          'نتيجتك',
                          textAlign: TextAlign.center,
                          style: GameType.heading(t, size: 24, color: g.ink)
                              .copyWith(fontWeight: FontWeight.w800),
                        ),
                        Center(
                          child: QsOdometer(
                            value: score,
                            style: GameType.number(t, size: 40, color: g.ink),
                          ),
                        ),
                        const SizedBox(height: 6),
                        Text(
                          'حللت $solved كلمة ووصلت للمستوى $level'
                          '${best > 0 ? ' · أفضل نتيجة $best' : ''}',
                          textAlign: TextAlign.center,
                          style: GameType.body(t, size: 14, color: g.inkSoft)
                              .copyWith(fontWeight: FontWeight.w600),
                        ),
                        if (earned != null) ...[
                          const SizedBox(height: 16),
                          Row(
                            children: [
                              Expanded(
                                child: _StatBox(
                                  label: 'عملات',
                                  child: Directionality(
                                    textDirection: TextDirection.ltr,
                                    child: Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        Text(
                                          '+',
                                          style: GameType.number(t,
                                              size: 19, color: g.ink),
                                        ),
                                        QsOdometer(
                                          value: earned!.coins,
                                          style: GameType.number(t,
                                              size: 19, color: g.ink),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: _StatBox(
                                  label: 'خبرة',
                                  child: Directionality(
                                    textDirection: TextDirection.ltr,
                                    child: Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        Text(
                                          '+',
                                          style: GameType.number(t,
                                              size: 19, color: g.ink),
                                        ),
                                        QsOdometer(
                                          value: earned!.xp,
                                          style: GameType.number(t,
                                              size: 19, color: g.ink),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ],
                        if (rewardNote != null) ...[
                          const SizedBox(height: 12),
                          Text(
                            rewardNote!,
                            textAlign: TextAlign.center,
                            style:
                                GameType.body(t, size: 12.5, color: g.inkSoft)
                                    .copyWith(fontWeight: FontWeight.w700),
                          ),
                        ],
                        const SizedBox(height: 20),
                        QsGameButton(
                          key: const ValueKey('wh-again'),
                          label: 'العب مرة أخرى',
                          icon: const Icon(Icons.restart_alt),
                          onPressed: onPlayAgain,
                        ),
                        const SizedBox(height: 10),
                        QsGameGhostButton(
                          label: 'العودة للردهة',
                          onPressed: onBack,
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
          Positioned.fill(
            child: IgnorePointer(
              child: QsPaperConfetti(
                key: ValueKey('wh-confetti-$confettiSeed'),
                particleCount: newRecord ? 130 : 70,
                seed: confettiSeed,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
