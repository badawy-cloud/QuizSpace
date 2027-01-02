// «الكلمة الناقصة»: fill the brass blanks from the letter bank.
//
// Thirty authored levels of five words (missing_letters_levels.dart), dealt
// by the pure engine (missing_letters_engine.dart). The screen owns phases
// — start, playing, finished, failed — the per-level clock from level 16,
// and the payout. Play and rewards are unlimited (QsGamePolicy.levelGames):
// nothing here counts daily attempts or locks a level for the day; the only
// locks are the honest ladder locks from cleared progress.
//
// Payout on a completed level is settle-once and split: the coins/XP claim
// and the stars award run in independent try blocks, so one refusing (the
// server still learning the game, a dropped connection) never costs the
// other. A timeout pays nothing and offers a retry. Every repository call
// fails soft — the board never waits on the network.

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../arcade/game_logos.dart';
import '../arcade/game_progress_cache.dart';
import '../arcade/missing_letters_engine.dart';
import '../arcade/missing_letters_levels.dart';
import '../data/quizspace_repository.dart';
import '../design/qs_game_type.dart';
import '../design/qs_game_widgets.dart';
import '../design/qs_motion.dart';
import '../design/qs_tokens.dart';

enum _Phase { start, playing, finished, failed }

enum _Feedback { none, correct, wrong, revealed }

class MissingLettersScreen extends StatefulWidget {
  const MissingLettersScreen({
    super.key,
    required this.repository,
    this.initialLevel,
    this.seed,
  });

  final QuizSpaceRepository repository;

  /// Level selected on the start screen. Null opens the first uncleared
  /// level once progress loads. A level beyond the unlock is still playable
  /// when named here (captures, deep links); the level grid itself only
  /// ever offers unlocked levels.
  final int? initialLevel;

  /// Shuffle seed for the letter banks; null deals the deterministic
  /// per-level bank every player sees.
  final int? seed;

  @override
  State<MissingLettersScreen> createState() => _MissingLettersScreenState();
}

class _MissingLettersScreenState extends State<MissingLettersScreen> {
  _Phase _phase = _Phase.start;

  // Progress: highest cleared level, from the device cache and the server
  // read, whichever knows more. Stats stay hidden until one of them answers.
  int _clearedLevels = 0;
  int? _serverStars;
  bool _progressKnown = false;
  late int _selectedLevel = widget.initialLevel ?? 1;

  // The current run.
  MissingLettersLevel _level = missingLettersLevels.first;
  int _wordIndex = 0;
  int _score = 0;
  int _mistakes = 0;
  int _hints = 0;
  int? _secondsLeft;

  // The current word.
  List<String> _bank = const [];
  List<String?> _filled = const [];
  List<int?> _slotBankTile = const [];
  final Set<int> _usedBankTiles = {};
  /// Hints spent on the current word, and the slots they filled. The
  /// hint works every press — each one fills the next wrong/empty
  /// slot and costs the penalty again — instead of once per word.
  int _hintsWord = 0;
  final Set<int> _hintSlots = {};
  int _mistakesWord = 0;
  _Feedback _feedback = _Feedback.none;
  int _lastPoints = 0;
  bool _locked = false;
  int _shakeKey = 0;

  // Payout, settle-once per completed level.
  GameRunTicket? _runTicket;
  bool _settled = false;
  bool _payoutPending = false;

  /// Round number: a slow settle must not write over a newer round.
  int _round = 0;
  int? _coinsAwarded;
  int? _xpAwarded;
  int? _starsAwarded;
  String? _claimNote;
  String? _starsNote;

  Timer? _clock;
  Timer? _advanceTimer;

  /// The member picked (or started) a level themselves: a progress load
  /// landing late may merge its unlocks in, but must never yank the
  /// selection away from the level they chose.
  bool _selectionTouched = false;

  /// A wrong confirm ignores an accidental double-tap for a beat, so one
  /// submission can never count as two mistakes (or reveal the word).
  bool _confirmCooldown = false;
  Timer? _cooldownTimer;

  String get _uid {
    try {
      return widget.repository.currentUser?.uid ?? '';
    } catch (_) {
      return '';
    }
  }

  /// This account's cache key for [base]; progress never crosses accounts.
  String _cacheKey(String base) {
    try {
      return gameProgressCacheKey(base, widget.repository.currentUser?.uid);
    } catch (_) {
      return gameProgressCacheKey(base, null);
    }
  }

  MissingLettersWord get _word => _level.words[_wordIndex];
  int get _unlockedLevel => missingLettersUnlockedLevel(_clearedLevels);
  int get _earnedStars =>
      missingLettersStars(mistakes: _mistakes, hints: _hints);
  bool get _allFilled => _filled.every((letter) => letter != null);

  @override
  void initState() {
    super.initState();
    // A deep link past either end of the ladder names the nearest real
    // level, so the start screen never labels a level that cannot open.
    _selectedLevel = _selectedLevel.clamp(1, missingLettersLevels.length);
    _loadProgress();
  }

  @override
  void didUpdateWidget(covariant MissingLettersScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.initialLevel != widget.initialLevel ||
        oldWidget.seed != widget.seed) {
      _clock?.cancel();
      _advanceTimer?.cancel();
      _cooldownTimer?.cancel();
      _confirmCooldown = false;
      _round++;
      _phase = _Phase.start;
      _selectionTouched = false;
      _selectedLevel =
          (widget.initialLevel ?? 1).clamp(1, missingLettersLevels.length);
      _loadProgress();
    }
  }

  @override
  void dispose() {
    _clock?.cancel();
    _advanceTimer?.cancel();
    _cooldownTimer?.cancel();
    super.dispose();
  }

  Future<void> _loadProgress() async {
    // Captured before any await: the cache slot and the server answer
    // belong to the account that asked, never to whoever is signed in
    // when they land.
    final owner = _uid;
    final cacheKey = _cacheKey(missingLettersClearedCacheKey);
    bool ownerChanged() => owner.isNotEmpty && _uid != owner;
    void apply(int cleared, int? stars, {required bool known}) {
      setState(() {
        _clearedLevels = math.max(
            _clearedLevels, cleared.clamp(0, missingLettersLevels.length));
        if (stars != null) _serverStars = stars < 0 ? null : stars;
        if (known) _progressKnown = true;
        if (widget.initialLevel == null &&
            !_selectionTouched &&
            _phase == _Phase.start) {
          _selectedLevel = _unlockedLevel;
        }
      });
    }

    try {
      final prefs = await SharedPreferences.getInstance();
      final cached = prefs.getInt(cacheKey) ?? 0;
      if (!mounted || ownerChanged()) return;
      // An account-scoped cache answering zero is still an answer; a
      // bare guest slot answering zero proves nothing about the member.
      if (cached > 0 || owner.isNotEmpty) {
        apply(cached, null, known: true);
      }
    } catch (_) {
      // No cache is not an error; the server read below may still answer.
    }
    try {
      final progress =
          await widget.repository.loadGameProgress(missingLettersGameId);
      if (!mounted || progress == null || ownerChanged()) return;
      apply(progress.clearedLevels, progress.stars, known: true);
    } catch (_) {
      // Fail soft: unlocks fall back to the device cache, stats stay hidden.
    }
  }

  void _startLevel(int number) {
    _selectionTouched = true;
    _runTicket = widget.repository.startMiniGameSession(missingLettersGameId);
    _clock?.cancel();
    _advanceTimer?.cancel();
    setState(() {
      _level = missingLettersLevel(number);
      _selectedLevel = _level.number;
      _phase = _Phase.playing;
      _wordIndex = 0;
      _score = 0;
      _mistakes = 0;
      _hints = 0;
      _secondsLeft = _level.seconds;
      _round++;
      _settled = false;
      _payoutPending = false;
      _coinsAwarded = null;
      _xpAwarded = null;
      _starsAwarded = null;
      _claimNote = null;
      _starsNote = null;
      _dealWord();
    });
    if (_level.seconds != null) {
      _clock = Timer.periodic(const Duration(seconds: 1), (_) => _tick());
    }
  }

  void _dealWord() {
    _cooldownTimer?.cancel();
    _confirmCooldown = false;
    _bank = missingLettersBankFor(
      _level,
      _wordIndex,
      seed: widget.seed == null ? null : widget.seed! + _wordIndex,
    );
    _filled = List<String?>.filled(_word.missing.length, null);
    _slotBankTile = List<int?>.filled(_word.missing.length, null);
    _usedBankTiles.clear();
    _hintsWord = 0;
    _hintSlots.clear();
    _mistakesWord = 0;
    _feedback = _Feedback.none;
    _lastPoints = 0;
    _locked = false;
  }

  void _tick() {
    if (!mounted || _phase != _Phase.playing) return;
    // The final word is already resolved and only the advance beat
    // remains: the clock must not fail a level that was completed.
    if (_locked && _wordIndex >= _level.words.length - 1) return;
    final seconds = _secondsLeft;
    if (seconds == null) return;
    final left = seconds - 1;
    if (left <= 0) {
      _clock?.cancel();
      _advanceTimer?.cancel();
      setState(() {
        _secondsLeft = 0;
        _phase = _Phase.failed;
        _locked = true;
      });
      return;
    }
    setState(() => _secondsLeft = left);
  }

  void _tapBankTile(int tile) {
    if (_locked || tile < 0 || tile >= _bank.length) return;
    if (_usedBankTiles.contains(tile)) return;
    final slot = _filled.indexOf(null);
    if (slot < 0) return;
    setState(() {
      _filled[slot] = _bank[tile];
      _slotBankTile[slot] = tile;
      _usedBankTiles.add(tile);
      if (_feedback == _Feedback.wrong) _feedback = _Feedback.none;
    });
  }

  void _tapSlot(int slot) {
    if (_locked || slot < 0 || slot >= _filled.length) return;
    if (_hintSlots.contains(slot) || _filled[slot] == null) return;
    setState(() {
      final tile = _slotBankTile[slot];
      if (tile != null) _usedBankTiles.remove(tile);
      _filled[slot] = null;
      _slotBankTile[slot] = null;
      if (_feedback == _Feedback.wrong) _feedback = _Feedback.none;
    });
  }

  void _useHint() {
    if (_locked) return;
    final answers = _word.answers;
    if (_filled.length != answers.length) return;
    var slot = -1;
    for (var i = 0; i < answers.length; i++) {
      if (_filled[i] != answers[i]) {
        slot = i;
        break;
      }
    }
    if (slot < 0) return;
    setState(() {
      // Return whatever wrong letter sits in the hinted slot.
      final sitting = _slotBankTile[slot];
      if (sitting != null) _usedBankTiles.remove(sitting);
      _filled[slot] = null;
      _slotBankTile[slot] = null;
      // Find the answer tile: unused in the bank, or placed in a wrong slot.
      var tile = -1;
      for (var i = 0; i < _bank.length; i++) {
        if (_bank[i] == answers[slot] && !_usedBankTiles.contains(i)) {
          tile = i;
          break;
        }
      }
      if (tile < 0) {
        for (var i = 0; i < _filled.length; i++) {
          // Only a wrongly-filled slot gives its tile up: stealing from
          // a slot that already holds its own answer would charge for
          // a hint and undo a correct letter in the same press.
          if (_filled[i] == answers[slot] &&
              _filled[i] != answers[i] &&
              _slotBankTile[i] != null &&
              !_hintSlots.contains(i)) {
            tile = _slotBankTile[i]!;
            _filled[i] = null;
            _slotBankTile[i] = null;
            break;
          }
        }
      }
      // No tile, no hint: charging and locking an empty slot here left the
      // word impossible to complete, because a hinted slot takes no taps.
      if (tile < 0) {
        if (sitting != null) {
          _filled[slot] = _bank[sitting];
          _slotBankTile[slot] = sitting;
          _usedBankTiles.add(sitting);
        }
        return;
      }
      _filled[slot] = _bank[tile];
      _slotBankTile[slot] = tile;
      _usedBankTiles.add(tile);
      _hintsWord++;
      _hintSlots.add(slot);
      _hints++;
      if (_feedback == _Feedback.wrong) _feedback = _Feedback.none;
    });
  }

  void _confirm() {
    if (_locked || _confirmCooldown || !_allFilled) return;
    if (missingLettersCheck(_word, _filled)) {
      final points = missingLettersWordScore(
        wordLength: _word.word.runes.length,
        firstTry: _mistakesWord == 0,
        hintUsed: _hintsWord > 0,
        hintCount: _hintsWord,
      );
      setState(() {
        _score += points;
        _lastPoints = points;
        _feedback = _Feedback.correct;
        _locked = true;
      });
      if (_wordIndex >= _level.words.length - 1) _clock?.cancel();
      _scheduleAdvance(const Duration(milliseconds: 750));
      return;
    }
    setState(() {
      _mistakesWord++;
      _mistakes++;
      _shakeKey++;
      if (_mistakesWord >= missingLettersMaxMistakesPerWord) {
        // Revealed for zero points; the level stays completable.
        _filled = List<String?>.of(_word.answers);
        _slotBankTile = List<int?>.filled(_word.missing.length, null);
        _usedBankTiles.clear();
        _lastPoints = 0;
        _feedback = _Feedback.revealed;
        _locked = true;
      } else {
        _feedback = _Feedback.wrong;
        _confirmCooldown = true;
        _cooldownTimer?.cancel();
        _cooldownTimer = Timer(const Duration(milliseconds: 350), () {
          _confirmCooldown = false;
        });
      }
    });
    if (_feedback == _Feedback.revealed) {
      if (_wordIndex >= _level.words.length - 1) _clock?.cancel();
      _scheduleAdvance(const Duration(milliseconds: 1200));
    }
  }

  void _scheduleAdvance(Duration delay) {
    _advanceTimer?.cancel();
    final round = _round;
    final wordIndex = _wordIndex;
    _advanceTimer = Timer(delay, () {
      if (!mounted || _phase != _Phase.playing) return;
      if (_round != round || _wordIndex != wordIndex) return;
      if (_wordIndex < _level.words.length - 1) {
        setState(() {
          _wordIndex++;
          _dealWord();
        });
      } else {
        _finishLevel();
      }
    });
  }

  void _finishLevel() {
    if (_phase != _Phase.playing) return;
    _clock?.cancel();
    setState(() {
      _phase = _Phase.finished;
      _locked = true;
      _clearedLevels = math.max(_clearedLevels, _level.number);
      _progressKnown = true;
    });
    _settlePayout();
  }

  Future<void> _settlePayout() async {
    if (_settled) return;
    _settled = true;
    final round = _round;
    bool current() => mounted && _round == round;
    final level = _level.number;
    final score = _score;
    final stars = _earnedStars;
    final ticket = _runTicket;
    // Captured before any await: the cleared-level cache slot is the
    // run owner's, so an account switch mid-settle cannot write this
    // level into the next account's unlocks.
    final owner = ticket?.ownerUid ?? _uid;
    final cacheKey = owner.isNotEmpty
        ? gameProgressCacheKey(missingLettersClearedCacheKey, owner)
        : _cacheKey(missingLettersClearedCacheKey);
    if (current()) setState(() => _payoutPending = true);
    try {
      final prefs = await SharedPreferences.getInstance();
      final cached = prefs.getInt(cacheKey) ?? 0;
      await prefs.setInt(cacheKey, math.max(cached, level));
    } catch (_) {
      // The cache is a convenience; the server ledger is the record.
    }
    // Coins/XP and stars settle concurrently, each write-ahead
    // queued under this run's owner: one refusing never costs the
    // other, and the snapshot above cannot be re-aimed by a new run.
    final GameRunSettlement settlement;
    try {
      settlement = await widget.repository.settleGameRun(
        game: missingLettersGameId,
        score: score,
        level: level,
        stars: stars,
        ticket: ticket,
      );
    } catch (_) {
      // The payout legs fail soft inside the repository; anything that
      // still throws must land as an honest note, not a stuck
      // «جاري تسجيل النتيجة» and an unhandled async error.
      if (!current()) return;
      setState(() {
        _claimNote = 'تعذر تسجيل مكافأة العملات دلوقتي.';
        _starsNote = 'تعذر تسجيل النجوم دلوقتي.';
        _payoutPending = false;
      });
      return;
    }
    if (!current()) return;
    // The awards belong to the run's owner; a different account now on
    // screen must not be shown (or credited with) this run's payout.
    if (owner.isNotEmpty && _uid != owner) {
      setState(() => _payoutPending = false);
      return;
    }
    setState(() {
      final play = settlement.play;
      if (play != null) {
        if (play.ok) {
          _coinsAwarded = math.max(0, play.coinsAwarded);
          _xpAwarded = math.max(0, play.xpAwarded);
        } else if (play.reason == 'daily_limit') {
          // Level games have no daily cap; never show attempts copy.
          _claimNote = 'تعذر تسجيل مكافأة العملات دلوقتي.';
        } else {
          _claimNote = play.refusalNote ?? 'تعذر تسجيل مكافأة العملات دلوقتي.';
        }
      } else {
        final error = settlement.playError;
        _claimNote = error is MobileSessionException &&
                error.message.trim() == 'اللعبة غير معروفة.'
            ? 'مكافأة العملات لسه بتتجهز على السيرفر، ونتيجتك ونجومك محفوظين.'
            : error is MobileSessionException && error.message.trim().isNotEmpty
                ? error.message
                : 'تعذر تسجيل مكافأة العملات دلوقتي.';
      }
      final award = settlement.award;
      if (award != null) {
        if (award['queued_offline'] == true) {
          _starsNote = 'نجومك محفوظة على الجهاز، وهتتزامن أول ما النت يرجع.';
        } else {
          // The award map is the server's raw payload: its number can
          // arrive as a string, and a NaN/Infinity/negative must land
          // as a failure note, never a cast crash or a «+-2 نجمة» chip.
          final raw = award['stars_awarded'];
          final asDouble = raw is num
              ? raw.toDouble()
              : double.tryParse('${raw ?? ''}'.trim());
          final parsed = (asDouble == null || !asDouble.isFinite)
              ? null
              : asDouble.toInt();
          if (parsed == null || parsed < 0) {
            _starsNote = 'تعذر تسجيل النجوم دلوقتي.';
          } else {
            _starsAwarded = parsed;
          }
        }
      } else if (settlement.awardError != null) {
        _starsNote = 'تعذر تسجيل النجوم دلوقتي.';
      }
      _payoutPending = false;
    });
  }

  void _backToStart() {
    _selectionTouched = true;
    _clock?.cancel();
    _advanceTimer?.cancel();
    _cooldownTimer?.cancel();
    _confirmCooldown = false;
    setState(() {
      _phase = _Phase.start;
      _selectedLevel = _level.number;
    });
  }

  @override
  Widget build(BuildContext context) {
    return switch (_phase) {
      _Phase.start => _buildStart(context),
      _Phase.playing => _buildPlaying(context),
      _Phase.finished => _buildEnd(context, failed: false),
      _Phase.failed => _buildEnd(context, failed: true),
    };
  }

  Widget _buildStart(BuildContext context) {
    final t = context.qs;
    final g = context.qsGame;
    return QsGameStartScreen(
      logo: const QsMissingWordLogo(size: 76),
      title: 'الكلمة الناقصة',
      howTo: 'كمل الحروف الناقصة من بنك الحروف واضغط تأكيد',
      playPolicy: QsGamePolicy.levelGames,
      stats: [
        if (_progressKnown)
          QsGameStartStat(
            label: 'مستويات مخلصة',
            value: Text('$_clearedLevels من ${missingLettersLevels.length}'),
          ),
        if (_serverStars != null)
          QsGameStartStat(
            label: 'نجوم اللعبة',
            value: QsOdometer(value: _serverStars!),
          ),
      ],
      onStart: () => _startLevel(_selectedLevel),
      extra: Column(
        children: [
          Text(
            'المستوى $_selectedLevel',
            style: GameType.label(t, size: 14, color: g.ink)
                .copyWith(fontWeight: FontWeight.w800),
          ),
          const SizedBox(height: 10),
          Wrap(
            alignment: WrapAlignment.center,
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final level in missingLettersLevels)
                _LevelChip(
                  number: level.number,
                  selected: level.number == _selectedLevel,
                  cleared: level.number <= _clearedLevels,
                  locked: level.number > _unlockedLevel,
                  onTap: level.number > _unlockedLevel
                      ? null
                      : () => setState(() {
                            _selectionTouched = true;
                            _selectedLevel = level.number;
                          }),
                ),
            ],
          ),
          const SizedBox(height: 16),
          QsGameGhostButton(
            label: 'العودة للردهة',
            icon: const Icon(Icons.arrow_back),
            onPressed: () => Navigator.maybePop(context),
          ),
        ],
      ),
    );
  }

  Widget _buildPlaying(BuildContext context) {
    final t = context.qs;
    final g = context.qsGame;
    final reduced = qsReduceMotion(context);
    return QsPaper(
      // Expand so the paper fills the room below the scroll content too.
      child: SizedBox.expand(
        child: SafeArea(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(QsSpace.page),
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 480),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      children: [
                        QsGameGhostButton(
                          label: 'رجوع',
                          icon: const Icon(Icons.arrow_back),
                          onPressed: _backToStart,
                        ),
                        const Spacer(),
                        Text(
                          'المستوى ${_level.number}',
                          style: GameType.heading(t, size: 20, color: g.ink)
                              .copyWith(fontWeight: FontWeight.w800),
                        ),
                        const Spacer(),
                        _ScoreChip(score: _score),
                      ],
                    ),
                    const SizedBox(height: 14),
                    _ProgressBar(
                      fraction: (_wordIndex +
                              (_feedback == _Feedback.correct ||
                                      _feedback == _Feedback.revealed
                                  ? 1
                                  : 0)) /
                          _level.words.length,
                      color: g.brass,
                    ),
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        Text(
                          'كلمة ${_wordIndex + 1} من ${_level.words.length}',
                          style: GameType.label(t, size: 13, color: g.inkSoft),
                        ),
                        const Spacer(),
                        if (_secondsLeft != null)
                          Text(
                            '$_secondsLeft ثانية',
                            style: GameType.number(
                              t,
                              size: 16,
                              color: _secondsLeft! <= 15 ? g.brick : g.ink,
                            ),
                          ),
                      ],
                    ),
                    if (_level.seconds != null) ...[
                      const SizedBox(height: 6),
                      _ProgressBar(
                        fraction: (_secondsLeft ?? 0) / _level.seconds!,
                        color: (_secondsLeft ?? 0) <= 15 ? g.brick : g.success,
                      ),
                    ],
                    const SizedBox(height: 20),
                    Center(child: _CategoryChip(label: _word.category)),
                    if (_level.number >= 6) ...[
                      const SizedBox(height: 10),
                      Text(
                        _word.clue,
                        textAlign: TextAlign.center,
                        style: GameType.body(t, size: 16, color: g.inkSoft)
                            .copyWith(fontWeight: FontWeight.w600),
                      ),
                    ],
                    const SizedBox(height: 22),
                    _ShakePop(
                      shakeKey: _shakeKey,
                      pop: _feedback == _Feedback.correct,
                      reduced: reduced,
                      child: _WordTiles(
                        word: _word,
                        filled: _filled,
                        hintSlots: _hintSlots,
                        feedback: _feedback,
                        onTapSlot: _tapSlot,
                      ),
                    ),
                    const SizedBox(height: 14),
                    SizedBox(
                      height: 30,
                      child: Center(
                          child: _FeedbackLine(
                        feedback: _feedback,
                        points: _lastPoints,
                        word: _word.word,
                        mistakesWord: _mistakesWord,
                      )),
                    ),
                    const SizedBox(height: 10),
                    Text(
                      'بنك الحروف',
                      textAlign: TextAlign.center,
                      style: GameType.label(t, size: 13, color: g.inkFaint)
                          .copyWith(fontWeight: FontWeight.w700),
                    ),
                    const SizedBox(height: 10),
                    Wrap(
                      alignment: WrapAlignment.center,
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        for (var i = 0; i < _bank.length; i++)
                          // The tile's Center would take the Wrap's full
                          // width; the box pins it to a letterpress square.
                          SizedBox(
                            width: 58,
                            height: 58,
                            child: QsGameTile(
                              key: Key('ml-bank-$i'),
                              used: _usedBankTiles.contains(i),
                              semanticLabel: 'حرف ${_bank[i]}',
                              onTap: () => _tapBankTile(i),
                              child: SizedBox(
                                width: 52,
                                height: 52,
                                child: Center(
                                  child: Text(
                                    _bank[i],
                                    style: GameType.letter(
                                      t,
                                      size: 25,
                                      color: g.ink,
                                      weight: FontWeight.w700,
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                      ],
                    ),
                    const SizedBox(height: 24),
                    Row(
                      children: [
                        Expanded(
                          child: QsGameGhostButton(
                            key: const Key('ml-hint'),
                            label:
                                'تلميح (خصم $missingLettersHintPenalty)',
                            icon: const Icon(Icons.lightbulb_outline),
                            onPressed: _locked ? null : _useHint,
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: QsGameButton(
                            key: const Key('ml-confirm'),
                            label: 'تأكيد',
                            icon: const Icon(Icons.check),
                            onPressed: _allFilled && !_locked ? _confirm : null,
                          ),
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
    );
  }

  Widget _buildEnd(BuildContext context, {required bool failed}) {
    final t = context.qs;
    final g = context.qsGame;
    final hasNext = _level.number < missingLettersLevels.length;
    return QsPaper(
      child: SizedBox.expand(
        child: SafeArea(
          child: Stack(
            children: [
              SingleChildScrollView(
                padding: const EdgeInsets.all(QsSpace.page),
                child: Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 420),
                    child: Column(
                      children: [
                        const SizedBox(height: 28),
                        QsGameStamp(
                          text: failed ? 'انتهى الوقت' : 'مستوى كامل',
                          brass: !failed,
                        ),
                        const SizedBox(height: 22),
                        Text(
                          failed
                              ? 'خلص الوقت قبل ما تكمل المستوى ${_level.number}'
                              : 'كملت المستوى ${_level.number}',
                          textAlign: TextAlign.center,
                          style: GameType.heading(t, size: 24, color: g.ink)
                              .copyWith(fontWeight: FontWeight.w800),
                        ),
                        const SizedBox(height: 16),
                        if (!failed) ...[
                          _StarsRow(stars: _earnedStars),
                          const SizedBox(height: 14),
                          QsOdometer(
                            value: _score,
                            style: GameType.number(t, size: 40, color: g.ink),
                            semanticsLabel: 'النقاط $_score',
                          ),
                          Text(
                            'نقطة',
                            style:
                                GameType.label(t, size: 13, color: g.inkSoft),
                          ),
                          const SizedBox(height: 12),
                          Text(
                            'أخطاء $_mistakes · تلميحات $_hints',
                            style: GameType.body(t, size: 14, color: g.inkSoft),
                          ),
                          const SizedBox(height: 16),
                          if (_payoutPending)
                            Text(
                              'جاري تسجيل النتيجة',
                              style:
                                  GameType.body(t, size: 14, color: g.inkSoft),
                            ),
                          Wrap(
                            alignment: WrapAlignment.center,
                            spacing: 8,
                            runSpacing: 8,
                            children: [
                              if (_coinsAwarded != null)
                                _AwardChip(
                                  icon: Icons.monetization_on_outlined,
                                  label: '+$_coinsAwarded عملة',
                                ),
                              if (_xpAwarded != null)
                                _AwardChip(
                                  icon: Icons.bolt_outlined,
                                  label: '+$_xpAwarded خبرة',
                                ),
                              if (_starsAwarded != null)
                                _AwardChip(
                                  icon: Icons.star_outline,
                                  label: '+$_starsAwarded نجمة',
                                ),
                            ],
                          ),
                          if (_claimNote != null) ...[
                            const SizedBox(height: 10),
                            Text(
                              _claimNote!,
                              textAlign: TextAlign.center,
                              style:
                                  GameType.body(t, size: 14, color: g.inkSoft),
                            ),
                          ],
                          if (_starsNote != null) ...[
                            const SizedBox(height: 6),
                            Text(
                              _starsNote!,
                              textAlign: TextAlign.center,
                              style:
                                  GameType.body(t, size: 14, color: g.inkSoft),
                            ),
                          ],
                        ] else
                          Text(
                            'جرب تاني، المستوى مفتوح ومفيش حاجة ضاعت',
                            textAlign: TextAlign.center,
                            style: GameType.body(t, size: 15, color: g.inkSoft),
                          ),
                        const SizedBox(height: 28),
                        if (!failed && hasNext)
                          SizedBox(
                            width: double.infinity,
                            child: QsGameButton(
                              label: 'المستوى اللي بعده',
                              onPressed: () => _startLevel(_level.number + 1),
                            ),
                          ),
                        if (failed)
                          SizedBox(
                            width: double.infinity,
                            child: QsGameButton(
                              label: 'حاول تاني',
                              onPressed: () => _startLevel(_level.number),
                            ),
                          ),
                        const SizedBox(height: 12),
                        Row(
                          children: [
                            if (!failed)
                              Expanded(
                                child: QsGameGhostButton(
                                  label: 'العب تاني',
                                  onPressed: () => _startLevel(_level.number),
                                ),
                              ),
                            if (!failed) const SizedBox(width: 12),
                            Expanded(
                              child: QsGameGhostButton(
                                label: 'اختر مستوى',
                                onPressed: _backToStart,
                              ),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: QsGameGhostButton(
                                label: 'العودة للردهة',
                                onPressed: () => Navigator.maybePop(context),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 28),
                      ],
                    ),
                  ),
                ),
              ),
              if (!failed)
                Positioned.fill(
                  child: QsPaperConfetti(seed: _level.number * 31 + _score),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// One level in the start-screen grid: number, a check once cleared, a lock
/// while the ladder has not opened it. Locked chips do not respond.
class _LevelChip extends StatelessWidget {
  const _LevelChip({
    required this.number,
    required this.selected,
    required this.cleared,
    required this.locked,
    required this.onTap,
  });

  final int number;
  final bool selected;
  final bool cleared;
  final bool locked;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    final g = context.qsGame;
    final chip = DecoratedBox(
      decoration: BoxDecoration(
        color: locked
            ? g.paperDeep
            : selected
                ? g.marker
                : g.paperRaised,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: selected ? g.brass : g.lineStrong,
          width: selected ? 2 : 1,
        ),
        boxShadow: locked ? const [] : g.hardShadow(dx: 0, dy: 2),
      ),
      child: SizedBox(
        width: 50,
        height: 50,
        child: Center(
          child: locked
              ? Icon(Icons.lock_outline, size: 20, color: g.inkFaint)
              : Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      '$number',
                      style: GameType.number(t, size: 16, color: g.ink),
                    ),
                    if (cleared) Icon(Icons.check, size: 13, color: g.success),
                  ],
                ),
        ),
      ),
    );
    return Semantics(
      container: true,
      button: true,
      enabled: !locked,
      label: 'المستوى $number${locked ? ' مقفل' : cleared ? ' مخلص' : ''}',
      onTap: onTap,
      child: ExcludeSemantics(
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: onTap,
          child: chip,
        ),
      ),
    );
  }
}

/// The running score, rolling as points land.
class _ScoreChip extends StatelessWidget {
  const _ScoreChip({required this.score});

  final int score;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    final g = context.qsGame;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: g.paperRaised,
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: g.lineStrong),
        boxShadow: g.hardShadow(dx: 2, dy: 2),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.stars_outlined, size: 18, color: g.brass),
            const SizedBox(width: 6),
            QsOdometer(
              value: score,
              style: GameType.number(t, size: 17, color: g.ink),
              semanticsLabel: 'النقاط $score',
            ),
          ],
        ),
      ),
    );
  }
}

/// A thin paper track with a brass (or brick, when time runs low) fill.
class _ProgressBar extends StatelessWidget {
  const _ProgressBar({required this.fraction, required this.color});

  final double fraction;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final g = context.qsGame;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: g.paperDeep,
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: g.line),
      ),
      child: SizedBox(
        height: 10,
        child: Align(
          alignment: AlignmentDirectional.centerStart,
          child: FractionallySizedBox(
            widthFactor: fraction.clamp(0.0, 1.0),
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: color,
                borderRadius: BorderRadius.circular(999),
              ),
              child: const SizedBox(height: 10),
            ),
          ),
        ),
      ),
    );
  }
}

class _CategoryChip extends StatelessWidget {
  const _CategoryChip({required this.label});

  final String label;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    final g = context.qsGame;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: g.marker,
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: g.brass),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 5),
        child: Text(
          label,
          style: GameType.label(t, size: 14, color: g.ink)
              .copyWith(fontWeight: FontWeight.w800),
        ),
      ),
    );
  }
}

/// The word as letterpress tiles, one rune per tile in reading order (the
/// RTL row puts the first letter rightmost). Blank tiles are brass-rimmed
/// wells with a drawn dash — never a text underscore, which would reorder
/// and break the joins. Tapping a filled blank returns its letter.
class _WordTiles extends StatelessWidget {
  const _WordTiles({
    required this.word,
    required this.filled,
    required this.hintSlots,
    required this.feedback,
    required this.onTapSlot,
  });

  final MissingLettersWord word;
  final List<String?> filled;
  final Set<int> hintSlots;
  final _Feedback feedback;
  final ValueChanged<int> onTapSlot;

  @override
  Widget build(BuildContext context) {
    final letters = [
      for (final rune in word.word.runes) String.fromCharCode(rune),
    ];
    return LayoutBuilder(
      builder: (context, constraints) {
        const gap = 6.0;
        final tile = math.min(
          58.0,
          (constraints.maxWidth - gap * (letters.length - 1)) / letters.length,
        );
        return Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            for (var i = 0; i < letters.length; i++) ...[
              if (i > 0) const SizedBox(width: gap),
              _WordTile(
                key: Key('ml-word-$i'),
                size: tile,
                letter: letters[i],
                slot: word.missing.indexOf(i),
                filled: filled,
                hintSlots: hintSlots,
                feedback: feedback,
                onTapSlot: onTapSlot,
              ),
            ],
          ],
        );
      },
    );
  }
}

class _WordTile extends StatelessWidget {
  const _WordTile({
    super.key,
    required this.size,
    required this.letter,
    required this.slot,
    required this.filled,
    required this.hintSlots,
    required this.feedback,
    required this.onTapSlot,
  });

  final double size;
  final String letter;

  /// Blank index, or -1 for a given letter.
  final int slot;
  final List<String?> filled;
  final Set<int> hintSlots;
  final _Feedback feedback;
  final ValueChanged<int> onTapSlot;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    final g = context.qsGame;
    final isBlank = slot >= 0;
    final shown = isBlank ? filled[slot] : letter;
    final isHint = isBlank && hintSlots.contains(slot);
    final border = switch (feedback) {
      _Feedback.correct || _Feedback.revealed when isBlank => g.success,
      _Feedback.wrong when isBlank && shown != null => g.brick,
      _ when isBlank => g.brass,
      _ => g.lineStrong,
    };
    final tile = DecoratedBox(
      decoration: BoxDecoration(
        color: isHint
            ? g.marker
            : isBlank && shown == null
                ? g.paperDeep
                : g.paperRaised,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: border, width: isBlank ? 1.8 : 1),
        boxShadow: g.hardShadow(dx: 0, dy: 3),
      ),
      child: SizedBox(
        width: size,
        height: math.max(size, 52),
        child: Center(
          child: shown == null
              ? DecoratedBox(
                  decoration: BoxDecoration(
                    color: g.brass,
                    borderRadius: BorderRadius.circular(2),
                  ),
                  child: const SizedBox(width: 18, height: 3.5),
                )
              : Text(
                  shown,
                  style: GameType.letter(
                    t,
                    size: 27,
                    color: g.ink,
                    weight: FontWeight.w700,
                  ),
                ),
        ),
      ),
    );
    if (!isBlank) {
      return Semantics(label: 'حرف $letter', child: tile);
    }
    return Semantics(
      container: true,
      button: true,
      label: shown == null
          ? 'مكان حرف ناقص'
          : 'حرف $shown${isHint ? ' من التلميح' : '، اضغط لإرجاعه'}',
      onTap: shown == null || isHint ? null : () => onTapSlot(slot),
      child: ExcludeSemantics(
        child: GestureDetector(
          key: Key('ml-slot-$slot'),
          behavior: HitTestBehavior.opaque,
          onTap: shown == null || isHint ? null : () => onTapSlot(slot),
          child: tile,
        ),
      ),
    );
  }
}

/// Wrong-answer shake and correct-answer pop, transform only. Reduced
/// motion keeps the colour feedback and drops the movement.
class _ShakePop extends StatelessWidget {
  const _ShakePop({
    required this.shakeKey,
    required this.pop,
    required this.reduced,
    required this.child,
  });

  final int shakeKey;
  final bool pop;
  final bool reduced;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    if (reduced) return child;
    Widget result = child;
    if (pop) {
      result = TweenAnimationBuilder<double>(
        key: const ValueKey('ml-pop'),
        tween: Tween(begin: 0, end: 1),
        duration: QsMotion.pop,
        builder: (context, value, child) => Transform.scale(
          scale: 1 + 0.1 * math.sin(value * math.pi),
          child: child,
        ),
        child: result,
      );
    }
    if (shakeKey > 0) {
      result = TweenAnimationBuilder<double>(
        key: ValueKey('ml-shake-$shakeKey'),
        tween: Tween(begin: 0, end: 1),
        duration: QsMotion.shake,
        builder: (context, value, child) => Transform.translate(
          offset: Offset(
            math.sin(value * math.pi * 3) * 7 * (1 - value),
            0,
          ),
          child: child,
        ),
        child: result,
      );
    }
    return result;
  }
}

class _FeedbackLine extends StatelessWidget {
  const _FeedbackLine({
    required this.feedback,
    required this.points,
    required this.word,
    required this.mistakesWord,
  });

  final _Feedback feedback;
  final int points;
  final String word;
  final int mistakesWord;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    final g = context.qsGame;
    return switch (feedback) {
      _Feedback.correct => Text(
          'أحسنت، +$points نقطة',
          style: GameType.label(t, size: 16, color: g.success)
              .copyWith(fontWeight: FontWeight.w800),
        ),
      _Feedback.wrong => Text(
          'مش صح، حاول تاني (غلطة $mistakesWord من '
          '$missingLettersMaxMistakesPerWord)',
          style: GameType.label(t, size: 15, color: g.brick)
              .copyWith(fontWeight: FontWeight.w800),
        ),
      _Feedback.revealed => Text(
          'الكلمة كانت $word',
          style: GameType.label(t, size: 16, color: g.ink)
              .copyWith(fontWeight: FontWeight.w800),
        ),
      _Feedback.none => Text(
          'اختر حرفا من البنك عشان تكمل الكلمة',
          style: GameType.body(t, size: 14, color: g.inkFaint),
        ),
    };
  }
}

class _StarsRow extends StatelessWidget {
  const _StarsRow({required this.stars});

  final int stars;

  @override
  Widget build(BuildContext context) {
    final g = context.qsGame;
    return Semantics(
      label: '$stars من 3 نجوم',
      child: ExcludeSemantics(
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (var i = 0; i < 3; i++)
              Icon(
                i < stars ? Icons.star : Icons.star_border,
                size: 38,
                color: i < stars ? g.brass : g.inkFaint,
              ),
          ],
        ),
      ),
    );
  }
}

/// One server-paid number on the end panel. Only numbers the server
/// actually returned are ever shown.
class _AwardChip extends StatelessWidget {
  const _AwardChip({required this.icon, required this.label});

  final IconData icon;
  final String label;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    final g = context.qsGame;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: g.paperRaised,
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: g.brass),
        boxShadow: g.hardShadow(dx: 2, dy: 2),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 18, color: g.brass),
            const SizedBox(width: 6),
            Text(
              label,
              style: GameType.label(t, size: 14, color: g.ink)
                  .copyWith(fontWeight: FontWeight.w800),
            ),
          ],
        ),
      ),
    );
  }
}
