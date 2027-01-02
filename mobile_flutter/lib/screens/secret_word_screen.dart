// «كلمة السر» — the app's word board, played by hand.
//
// The player drags a finger across a word's letters and the letters come away
// with it. No two words share a letter, so every letter on the board belongs to
// exactly one word. There is no clock: the level ends when the words are found
// and the riddle at the end is answered. The riddle only appears once every
// word is found, and its answer is spelled out of the letters the player
// collected, never typed.
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../arcade/game_logos.dart';
import '../arcade/secret_word_engine.dart';
import '../arcade/secret_word_progress.dart';
import '../arcade/secret_word_cards.dart';
import '../arcade/secret_word_ribbons.dart';
import '../arcade/secret_word_stages.dart';
import '../data/quizspace_repository.dart';
import '../design/qs_plural.dart';
import '../widgets/mascot/cosmo_mascot.dart';
import '../design/qs_game_type.dart';
import '../design/qs_experiments.dart';
import '../design/qs_game_widgets.dart';
import '../design/qs_motion.dart';
import '../design/qs_tokens.dart';

class SecretWordScreen extends StatefulWidget {
  const SecretWordScreen(
      {super.key,
      required this.repository,
      this.seed,
      this.level = 1,
      this.stageNumber});

  final QuizSpaceRepository repository;
  final int? seed;

  /// The level this board belongs to. It is what the star bank is asked to pay
  /// for, and what a later level starts from.
  final int level;

  /// Opens one stage directly, the way a link or a test does. Left null, the
  /// screen opens the stage the member's progress says comes next.
  final int? stageNumber;

  @override
  State<SecretWordScreen> createState() => _SecretWordScreenState();
}

class _SecretWordScreenState extends State<SecretWordScreen> {
  late SecretWordPuzzle _puzzle;

  /// The stage being played. The ladder is fixed, so this is the only thing
  /// that decides which board is on screen.
  late int _stage;

  /// The member's place in the ladder, as the device last knew it. The server's
  /// answer replaces it when it arrives.
  SecretWordProgress _progress = SecretWordProgress.empty;
  static const SecretWordProgressStore _progressStore =
      SecretWordProgressStore();
  bool _ladderOpen = false;

  /// The start envelope has been opened. It shows once per visit, over the
  /// board, and never in seed capture mode (a seeded board is not a stage
  /// and records nothing, so there is nothing to introduce).
  bool _startDismissed = false;

  /// The device's copy of the ladder has answered, so the start screen's
  /// numbers are the member's own and not a placeholder zero.
  bool _progressKnown = false;

  /// The member has touched this board (dragged, hinted, picked,
  /// opened a stage themselves): a progress load landing late may
  /// merge its ladder in, but must never yank the stage away.
  bool _touched = false;

  bool get _showStart => _onLadder && !_startDismissed;

  final Set<String> _found = {};

  /// The cells of each found word, kept in the order the words were found.
  final List<PlacedWord> _foundWords = [];
  final List<(int, int)> _selection = [];
  final List<int> _picked = [];
  (int, int)? _dragStart;
  Offset? _pointer;

  /// Bumped on every drag move instead of setState: a finger crossing the
  /// board used to rebuild the header, the word bank and every chip on
  /// every pan update, which is the lag the player feels as the trail
  /// stuttering. Only the board card listens to this.
  final ValueNotifier<int> _dragTick = ValueNotifier<int>(0);
  int _hints = 0;

  /// The word the last «كشف كلمة» hint pointed at, so the next press
  /// moves on to the following remaining word instead of repeating
  /// (and re-charging for) the same first word every time.
  String? _lastHintedWord;

  /// How many of the answer's slots the second hint has filled in. The player
  /// fills the rest, starting at this slot.
  int _secretLetters = 0;

  /// Bank tiles a revealed letter consumed. They stay spent even though
  /// they leave [_picked], or the same physical tile could be picked again
  /// and spell the answer with a letter the bank only held once.
  final Set<int> _revealedBankTiles = {};
  bool _riddleStage = false;
  bool _finished = false;
  bool _finishedOverlayClosed = false;
  bool _awarding = false;

  /// Bumped every time a fresh board replaces the old one. A clear or a
  /// drag that started on the previous board must not write its result
  /// (awarding flag, note, found word) onto the board now on screen.
  int _boardGeneration = 0;

  /// The account key the progress load resolved (live id, or the cached
  /// profile's on a cold start), reused to owner-bind a clear without
  /// another storage read in the payout path.
  String _progressOwnerKey = '';
  int _dragGeneration = -1;
  String? _note;
  String? _flash;
  String? _riddleFlash;

  @override
  void dispose() {
    _dragTick.dispose();
    super.dispose();
  }

  @override
  void initState() {
    super.initState();
    _stage = widget.stageNumber ?? 1;
    _newBoard();
    _loadProgress();
  }

  @override
  void didUpdateWidget(covariant SecretWordScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    // The same State reused for a different stage/seed (a route update,
    // a deep link) must not keep playing the previous board while the
    // header names the new one.
    if (oldWidget.stageNumber != widget.stageNumber ||
        oldWidget.seed != widget.seed) {
      _stage = widget.stageNumber ?? 1;
      _touched = false;
      _startDismissed = false;
      _ladderOpen = false;
      _resetBoard();
      _loadProgress();
    }
  }

  /// The signed-in member's id, or nothing. Reading the current user asks
  /// Firebase, which throws when it has not been initialised yet (a harness, a
  /// test, or the first frame after a cold start): the ladder still plays from
  /// the device's copy in that case, keyed by nothing, and the server's answer
  /// fills it in later.
  String get _uid {
    try {
      return widget.repository.currentUser?.uid ?? '';
    } catch (_) {
      return '';
    }
  }

  /// Whether this screen is playing the ladder. A caller that hands in a seed is
  /// playing a generated board, which is what the tests and the harness do, and
  /// that board is not a stage: it records nothing against the ladder and asks
  /// the server for nothing.
  bool get _onLadder => widget.seed == null || widget.stageNumber != null;

  /// Reads the member's place off the device first, so the ladder opens at once,
  /// then asks the server, which is the record both the site and the app keep.
  /// The key the device's copy is kept under.
  ///
  /// On the first frame of a cold start Firebase has not been initialised yet, so
  /// the live id is empty and the copy written under the real id could not be
  /// found: the ladder opened at stage one and the header read «تم حل 0» for a
  /// member who had cleared nine stages. The account's own id is already on disk
  /// from the last profile read, so that answers while Firebase catches up.
  Future<String> _progressKey() async {
    final live = _uid;
    if (live.isNotEmpty) return live;
    try {
      final cached = await widget.repository.cachedOwnProfile();
      return cached?.id ?? '';
    } catch (_) {
      return '';
    }
  }

  Future<void> _loadProgress() async {
    if (!_onLadder) return;
    // A copy written against a board this build no longer carries is not resumed
    // onto it: the cleared stages stay, and the stage it opens is drawn from the
    // data in hand. Nothing is cleared or paid by that.
    final key = await _progressKey();
    _progressOwnerKey = key;
    // The account switched while the key was being read: this load
    // belongs to the previous account and is discarded whole.
    bool ownerChanged() =>
        key.isNotEmpty && _uid.isNotEmpty && _uid != key;
    final local = (await _progressStore.load(key)).reconciled();
    if (!mounted || ownerChanged()) return;
    setState(() {
      // Merge, never replace: a stage cleared while the copy loaded
      // is further than the copy, and the ladder only moves forward.
      _progress = _progress.mergedWith(local);
      _progressKnown = true;
      if (widget.stageNumber == null && !_touched) {
        _openStage(_progress.openStage, rebuild: false);
      }
    });
    final ownerBeforeRemote = _uid;
    SecretWordProgress? remote;
    try {
      remote = await widget.repository.loadSecretWordProgress();
    } catch (_) {
      // The device's copy is enough to play: the server answers when it can.
      remote = null;
    }
    if (!mounted || ownerChanged()) return;
    // The account changed while the server read was in flight (the key
    // can be empty on a cold start, so ownerChanged alone misses it):
    // the answer belongs to the previous account, not this one.
    if (ownerBeforeRemote.isNotEmpty && _uid != ownerBeforeRemote) return;
    // A fresh final, so the null check holds where the closures below read it:
    // a nullable local assigned in a try is not promoted inside a closure.
    final fromServer = remote?.reconciled();
    if (fromServer == null) return;
    // A stale server read (taken before a queued clear flushed, or
    // before the stage just cleared here) merges monotonically
    // instead of moving the ladder backwards.
    final merged = _progress.mergedWith(fromServer);
    setState(() {
      _progress = merged;
      _progressKnown = true;
      if (widget.stageNumber == null && !_touched) {
        _openStage(merged.openStage, rebuild: false);
      }
    });
    await _progressStore.save(key, merged);
    // The live id answering late (cold start) names the same account
    // the empty key could not: save under it too, so the next frame
    // finds the same place. A different live id was discarded above.
    final live = _uid;
    if (live.isNotEmpty && live != key) {
      await _progressStore.save(live, merged);
    }
  }

  /// Opens a stage: the board is that stage's own, and a cleared stage can be
  /// replayed without paying again.
  void _openStage(int stage, {bool rebuild = true}) {
    if (stage < 1 || stage > secretWordStageCount) return;
    if (rebuild) _touched = true;
    _stage = stage;
    if (rebuild) {
      _newBoard();
    } else {
      _puzzle = _puzzleForStage(stage);
    }
  }

  SecretWordPuzzle _puzzleForStage(int stage) {
    if (!_onLadder) return buildSecretWordPuzzle(seed: widget.seed);
    for (final entry in secretWordStages) {
      if (entry.id == stage) return puzzleFromStage(entry);
    }
    return buildSecretWordPuzzle(seed: widget.seed);
  }

  SecretWordStage? get _stageData {
    for (final entry in secretWordStages) {
      if (entry.id == _stage) return entry;
    }
    return null;
  }

  void _newBoard() => setState(_resetBoard);

  void _resetBoard() {
    _boardGeneration++;
    _dragGeneration = -1;
    _puzzle = _puzzleForStage(_stage);
    _bank = [];
    _awarding = false;
    _found.clear();
    _foundWords.clear();
    _selection.clear();
    _picked.clear();
    _dragStart = null;
    _pointer = null;
    _hints = 0;
    _lastHintedWord = null;
    _secretLetters = 0;
    _revealedBankTiles.clear();
    _wrongTries = 0;
    _riddleStage = false;
    _finished = false;
    _finishedOverlayClosed = false;
    _note = null;
    _flash = null;
    _riddleFlash = null;
  }

  /// Both hints cost the same: twenty points and a star. A revealed letter of
  /// the secret is worth more to the player, which is why it exists, not why it
  /// would cost more.
  static const int hintScorePenalty = 20;

  /// A wrong password try is a penalty too, and never ends the stage.
  int _wrongTries = 0;

  /// A penalty is a hint used or a wrong password try: none is three stars, one
  /// is two, two or more is one.
  int get _penalties => _hints + _secretLetters + _wrongTries;

  int get _starsForBoard {
    if (_penalties == 0) return 3;
    if (_penalties == 1) return 2;
    return 1;
  }

  /// The level's score: 25 a word, 150 for the answer, 20 off a hint.
  int get _boardScore {
    final base = _foundWords.length * 25;
    final answerBonus = _finished ? 150 : 0;
    final hintPenalty = (_hints + _secretLetters) * hintScorePenalty;
    final total = base + answerBonus - hintPenalty;
    return total < 0 ? 0 : total;
  }

  /// The letters the answer is spelled from: the cells the words did not use,
  /// which is the answer's own letters plus a few decoys, exactly as the grid
  /// shows them once every word is crossed out.
  List<String> _bank = [];

  List<String> get _letterBank => _bank;

  /// The answer as it stands: the letters the second hint revealed, then the
  /// ones the player picked.
  String get _pickedWord =>
      _puzzle.answer.substring(0, _secretLetters) +
      _picked.map((index) => _letterBank[index]).join();

  /// The ribbon a word took when it was found, or null while it is still on the
  /// board: the chip in the bank wears the same colour as the line over it.
  RibbonColour? _ribbonForWord(String word) {
    for (var i = 0; i < _foundWords.length; i++) {
      if (_foundWords[i].word == word) return ribbonFor(i);
    }
    return null;
  }

  bool get _canRevealSecretLetter =>
      !_finished && _riddleStage && _secretLetters < _puzzle.answer.length - 1;

  void _revealSecretLetter() {
    if (!_canRevealSecretLetter) return;
    _touched = true;
    setState(() {
      // The revealed letter takes the first slot the player had filled, so
      // that pick leaves the row and every later pick keeps its slot.
      // Without this the row grew a letter longer than the answer and
      // could never check out, while the hint still charged.
      if (_picked.isNotEmpty) {
        final consumed = _picked.removeAt(0);
        if (_letterBank[consumed] == _puzzle.answer[_secretLetters]) {
          _revealedBankTiles.add(consumed);
        }
      }
      _secretLetters += 1;
      _riddleFlash = null;
    });
  }

  /// Records the clear on the device, then tells the server. The server
  /// decides what a stage pays and refuses a stage that was not open;
  /// when it answers it replaces the local ladder with its own. This one
  /// call is the whole payout — coins, XP and stars together, as on the
  /// web — so the screen asks for no separate claim and no separate
  /// star award, and a clear can never pay twice. Null when this board
  /// is not a ladder stage at all (a seeded board records nothing).
  Future<SecretWordClearResult?> _recordClear(int stars) async {
    if (!_onLadder) return null;
    // Captured once, before any await: leaving the screen, opening
    // another stage, or switching account mid-save must not re-aim
    // this clear — or its device copy — at a different board or
    // owner.
    final stage = _stage;
    final score = _boardScore;
    final hintsUsed = _hints + _secretLetters;
    final wrongAttempts = _wrongTries;
    // Firebase not up yet: the key the progress load resolved names the
    // account that played, so the clear queues under its owner instead
    // of being sent under whoever is signed in when it lands.
    final ownerUid = _uid.isNotEmpty ? _uid : _progressOwnerKey;
    final local = _progress.record(stage, stars);
    if (mounted) setState(() => _progress = local);
    await _progressStore.save(ownerUid, local);
    final SecretWordClearResult result;
    try {
      result = await widget.repository.clearSecretWordStage(
        stage: stage,
        score: score,
        hintsUsed: hintsUsed,
        wrongAttempts: wrongAttempts,
        expectedUid: ownerUid.isEmpty ? null : ownerUid,
      );
    } catch (_) {
      // A clear that could not reach the server is still a clear on the
      // device, and the next sync replaces the local ladder with the
      // server's. The note says so instead of promising a payout.
      return const SecretWordClearResult(ok: false, reason: 'unavailable');
    }
    final fromServer = result.progress;
    if (fromServer != null) {
      // Merge monotonically and save under the owner who cleared;
      // only show it if that owner is still the signed-in account.
      final merged = local.mergedWith(fromServer.reconciled());
      if (mounted && _uid == ownerUid) {
        setState(() => _progress = _progress.mergedWith(merged));
      }
      await _progressStore.save(ownerUid, merged);
    }
    return result;
  }

  /// One colour per found word, so a crossed-out word reads as one thing, the
  /// way the web draws it.

  Future<void> _finish() async {
    if (_finished) return;
    _touched = true;
    setState(() {
      _finished = true;
      _awarding = true;
    });
    // Captured before any await: the note belongs to the stage actually
    // played, and leaving or opening another stage mid-save must neither
    // drop the clear nor re-aim it at the new board.
    final stage = _stage;
    final generation = _boardGeneration;
    final stars = _starsForBoard;
    // The stage is cleared as soon as the answer is right: the ladder
    // opens the next stage whether or not the network answers, and the
    // device keeps the record until the server confirms it.
    final result = await _recordClear(stars);
    if (!mounted || generation != _boardGeneration) return;
    setState(() {
      _awarding = false;
      // The note belongs to the board that was cleared; a newer stage
      // already on screen keeps its own (empty) note.
      if (_stage == stage) _note = _clearNote(result);
    });
  }

  /// The one payout line, from the clear's own answer.
  String? _clearNote(SecretWordClearResult? result) {
    if (result == null) return null;
    if (result.queuedOffline) {
      return 'نتيجتك محفوظة على الجهاز، وهتتسجل مكافأتها أول ما الإنترنت يرجع.';
    }
    if (!result.ok) {
      return result.reason == 'locked'
          ? 'المرحلة دي مقفولة. خلّص اللي قبلها الأول.'
          : 'تعذر تسجيل المرحلة دلوقتي، ونتيجتك محفوظة على الجهاز.';
    }
    if (result.coinsAwarded <= 0 &&
        result.xpAwarded <= 0 &&
        result.starsAwarded <= 0) {
      return result.alreadyCleared
          ? 'المرحلة دي كانت مخلصة قبل كده، فمفيش مكافأة جديدة.'
          : null;
    }
    final parts = <String>[
      if (result.coinsAwarded > 0)
        '+${result.coinsAwarded} ${arabicCoins(result.coinsAwarded)}',
      if (result.xpAwarded > 0)
        '+${result.xpAwarded} ${arabicXp(result.xpAwarded)}',
      if (result.starsAwarded > 0)
        '+${result.starsAwarded} ${arabicStars(result.starsAwarded)}',
    ];
    final line = parts.join(' و');
    return result.totalStars > 0
        ? '$line. رصيدك ${result.totalStars} ${arabicStars(result.totalStars)}.'
        : '$line.';
  }

  // ---- the drag ----------------------------------------------------------

  /// The cell under a point on the board, snapping to the nearest letter so a
  /// finger that lands between two letters still picks one.
  (int, int) _cellAt(Offset point, double size, double gap) {
    final pitch = size + gap;
    // The board reads right to left, so the leftmost cell on screen is the last
    // column of the stage's data. The finger's x is mirrored into that column
    // here, which keeps the data, the trail and the letters on one convention.
    final drawn = (point.dx / pitch).floor().clamp(0, _puzzle.columns - 1);
    final column = _puzzle.columns - 1 - drawn;
    final row = (point.dy / pitch).floor().clamp(0, _puzzle.rows - 1);
    return (row, column);
  }

  void _onDragStart(Offset point, double size, double gap) {
    _touched = true;
    if (_riddleStage || _finished) return;
    if (!point.isFinite || !size.isFinite || size <= 0) return;
    _dragGeneration = _boardGeneration;
    final cell = _cellAt(point, size, gap);
    if (!_puzzle.isWordCell(cell.$1, cell.$2)) return;
    HapticFeedback.selectionClick();
    _dragStart = cell;
    _pointer = point;
    _selection
      ..clear()
      ..add(cell);
    _flash = null;
    _dragTick.value++;
  }

  void _onDragUpdate(Offset point, double size, double gap) {
    final start = _dragStart;
    if (start == null || _dragGeneration != _boardGeneration) return;
    if (!point.isFinite || !size.isFinite || size <= 0) return;
    final cell = _cellAt(point, size, gap);
    final path = cellsBetween(start, cell);
    // A finger that wanders off the line keeps the last straight run it drew
    // instead of flickering the selection away.
    var changed = false;
    if (path != null && path.length >= 2) {
      final same = _selection.length == path.length &&
          _selection.every((c) => path.contains(c));
      if (!same) {
        HapticFeedback.selectionClick();
        _selection
          ..clear()
          ..addAll(path);
        changed = true;
      }
    }
    // The pulled-letters tag follows the finger, but a sub-pixel move does
    // not need a repaint of the board.
    if (_pointer == null || (point - _pointer!).distance >= 2) {
      _pointer = point;
      changed = true;
    }
    if (changed) _dragTick.value++;
  }

  /// A cancelled drag (system interrupt, a second finger, the route
  /// changing under it) submits nothing: the selection is dropped,
  /// not scored as a word the player never finished drawing.
  void _onDragCancel() {
    if (_dragStart == null) return;
    _dragStart = null;
    _pointer = null;
    _selection.clear();
    _dragTick.value++;
  }

  void _onDragEnd() {
    if (_dragStart == null) return;
    if (_dragGeneration != _boardGeneration || _riddleStage || _finished) {
      _onDragCancel();
      return;
    }
    final path = [..._selection];
    _dragStart = null;
    _pointer = null;
    if (path.length < 3) {
      _selection.clear();
      _dragTick.value++;
      return;
    }
    // Both sides are normalised, so a haa and a taa marbuta, or an alef with a
    // hamza and a bare alef, can never stop a word being found.
    final word = normaliseArabicWord(
        path.map((cell) => _puzzle.letterAt(cell.$1, cell.$2)).join());
    final reversed = word.split('').reversed.join();
    PlacedWord? match;
    for (final placed in _puzzle.words) {
      if (_found.contains(placed.word)) continue;
      final candidate = normaliseArabicWord(placed.word);
      if (candidate == word || candidate == reversed) {
        match = placed;
        break;
      }
    }
    if (match == null) {
      setState(() {
        _selection.clear();
        _flash = 'دي مش كلمة من كلمات اللوحة.';
      });
      return;
    }
    final found = match;
    HapticFeedback.mediumImpact();
    setState(() {
      _found.add(found.word);
      _foundWords.add(found);
      _selection.clear();
      _flash = null;
    });
    if (_found.length == _puzzle.words.length) {
      setState(() {
        _riddleStage = true;
        _bank = [..._puzzle.leftoverLetters];
        _picked.clear();
        _riddleFlash = null;
      });
    }
  }

  // ---- the riddle --------------------------------------------------------

  void _pickLetter(int index) {
    if (_finished || !_riddleStage) return;
    if (index < 0 || index >= _letterBank.length) return;
    _touched = true;
    if (_picked.contains(index) || _revealedBankTiles.contains(index)) return;
    if (_picked.length >= _puzzle.answer.length - _secretLetters) return;
    HapticFeedback.selectionClick();
    setState(() {
      _picked.add(index);
      _riddleFlash = null;
    });
  }

  void _undoPick() {
    if (_finished || !_riddleStage || _picked.isEmpty) return;
    setState(() => _picked.removeLast());
  }

  void _clearPicks() {
    if (_finished || !_riddleStage) return;
    setState(() => _picked.clear());
  }

  void _checkAnswer() {
    if (_finished || !_riddleStage) return;
    if (_picked.length < _puzzle.answer.length - _secretLetters) {
      setState(() => _riddleFlash = 'لسه فيه حروف ناقصة.');
      return;
    }
    if (_pickedWord == _puzzle.answer) {
      _finish();
      return;
    }
    setState(() {
      // A wrong try costs a star and clears the row; the stage goes on.
      _wrongTries += 1;
      _riddleFlash = 'الحروف دي مش بتكوّن الكلمة. جرّب تاني.';
      _picked.clear();
    });
  }

  void _hint() {
    if (_finished || _riddleStage) return;
    _touched = true;
    final remaining =
        _puzzle.words.where((placed) => !_found.contains(placed.word)).toList();
    if (remaining.isEmpty) return;
    final lastIndex =
        remaining.indexWhere((placed) => placed.word == _lastHintedWord);
    final pick = remaining[(lastIndex + 1) % remaining.length];
    setState(() {
      _hints += 1;
      _lastHintedWord = pick.word;
      _flash =
          'الكلمة دي بتبدأ من (${pick.cells.first.$1 + 1}، ${pick.cells.first.$2 + 1}) '
          'وفيها ${pick.cells.length} ${arabicLetters(pick.cells.length)}.';
    });
  }

  /// Whether this room was pushed onto a stack it can leave. A harness or a
  /// test pumps the screen as the root; there is nowhere to go back to, so
  /// no back door is drawn rather than a dead one.
  bool _canGoBack(BuildContext context) =>
      Navigator.maybeOf(context)?.canPop() ?? false;

  void _goBack(BuildContext context) => Navigator.maybeOf(context)?.maybePop();

  /// The start envelope: logo, decoding title, one how-to line, the
  /// member's own ladder numbers once they are known, and the one hero
  /// action. It is an overlay over the already-built board and the progress
  /// load started in [initState] runs behind it, so opening the envelope
  /// never waits on the network and the board never waits on the envelope.
  /// Play and rewards stay open all the time; nothing here counts days.
  Widget _startOverlay(BuildContext context) {
    final totalStars =
        _progress.cleared.values.fold<int>(0, (sum, stars) => sum + stars);
    return Positioned.fill(
      child: QsGameStartScreen(
        logo: const QsSecretWordLogo(size: 96),
        title: 'كلمة السر',
        howTo:
            'اسحب على حروف الكلمات في اللوحة، وبعدها كوّن كلمة السر من الحروف اللي فضلت.',
        stats: _progressKnown
            ? [
                QsGameStartStat(
                  label: 'المرحلة الحالية',
                  value: Text('$_stage من $secretWordStageCount'),
                ),
                QsGameStartStat(
                  label: 'مراحل خلصتها',
                  value: QsOdometer(
                    value: _progress.cleared.length,
                    semanticsLabel: 'خلصت ${_progress.cleared.length} مرحلة',
                  ),
                ),
                QsGameStartStat(
                  label: 'نجومك من المراحل',
                  value: QsOdometer(
                    value: totalStars,
                    semanticsLabel: 'نجومك $totalStars',
                  ),
                ),
              ]
            : const [],
        onStart: () => setState(() => _startDismissed = true),
        extra: Wrap(
          alignment: WrapAlignment.center,
          spacing: QsSpace.sm,
          runSpacing: QsSpace.sm,
          children: [
            QsGameGhostButton(
              label: 'المراحل',
              icon: const Icon(Icons.grid_view_rounded),
              onPressed: () => setState(() => _ladderOpen = true),
            ),
            if (_canGoBack(context))
              QsGameGhostButton(
                label: 'رجوع',
                icon: const Icon(Icons.arrow_back_rounded),
                onPressed: () => _goBack(context),
              ),
          ],
        ),
      ),
    );
  }

  Widget _ladderOverlay() {
    return _LadderSheet(
      progress: _progress,
      current: _stage,
      onOpen: (stage) => setState(() {
        _ladderOpen = false;
        _startDismissed = true;
        _openStage(stage);
      }),
      onClose: () => setState(() => _ladderOpen = false),
    );
  }

  Widget _finishedOverlay() {
    final next = _stage + 1;
    final hasNext = _progress.isUnlocked(next) && next <= secretWordStageCount;
    return Positioned.fill(
      child: _FinishedOverlay(
        stage: _stage,
        answer: _puzzle.answer,
        stars: _starsForBoard,
        score: _boardScore,
        awarding: _awarding,
        note: _note,
        hasNext: hasNext,
        onNext: hasNext ? () => _openStage(next) : null,
        onRestart: _newBoard,
        onClose: () => setState(() => _finishedOverlayClosed = true),
      ),
    );
  }

  /// The room's layers, back to front: the page, the start envelope over
  /// it, then the ladder and the finished stamp over either. The page is
  /// inert and out of the semantics tree while the envelope is sealed, so
  /// neither a finger nor a screen reader reaches the board early.
  Widget _roomStack(BuildContext context, Widget page) {
    return Stack(
      children: [
        Positioned.fill(
          child: _showStart
              ? IgnorePointer(child: ExcludeSemantics(child: page))
              : page,
        ),
        if (_showStart) _startOverlay(context),
        if (_ladderOpen) _ladderOverlay(),
        if (_finished && !_finishedOverlayClosed) _finishedOverlay(),
      ],
    );
  }

  /// The envelope page, fitted to one phone screen: compact header, the
  /// board sized from the height that is actually left, and the words being
  /// solved pinned at the bottom where the thumb already is. Nothing in
  /// core play scrolls — the player asked for the words under the board
  /// without a scroll down to reach them. Only a screen too short for a
  /// playable board (a small landscape phone) lets the bank scroll, and
  /// even then the board itself never sits in the scroll view: a vertical
  /// drag inside one belongs to the scroll, not to the word being drawn.
  Widget _referenceBody(BuildContext context) {
    final t = context.qs;
    final stage = _stageData;
    return QsPaper(
      child: LayoutBuilder(
        builder: (context, constraints) {
          final width = constraints.maxWidth;
          final height = constraints.maxHeight;
          final bankRows = _wordBankRows(width, context);
          // Everything that is not the board: top pad, compact header, the
          // board card's chrome, the bank card (title, chip rows, hint row)
          // and the bottom pad. The board takes what remains, capped by
          // width, so the bank is always fully on screen at phone sizes.
          final reserved = 8 + // top pad
              64 + // compact header
              8 +
              92 + // board card chrome around the square
              8 +
              (20 +
                  26 +
                  6 +
                  bankRows * 32 +
                  (bankRows - 1) * 6 +
                  6 +
                  1 +
                  6 +
                  48) +
              10 + // bottom pad
              12; // safety: chip text measures wider than estimated
          final byWidth = width - QsSpace.page * 2 - 20;
          var side = height - reserved;
          if (side > byWidth) side = byWidth;
          if (side > SwDesign.boardMaxSide) side = SwDesign.boardMaxSide;
          final fits = side >= 190;
          if (!fits) side = byWidth < 240 ? byWidth : 240;

          final header = Padding(
            padding:
                const EdgeInsets.fromLTRB(QsSpace.page, 8, QsSpace.page, 0),
            child: SwHeaderCard(
              compact: true,
              title: 'كلمة السر',
              subtitle: 'المرحلة $_stage من $secretWordStageCount',
              hintsUsed: _hints + _secretLetters,
              clearedCount: _progress.cleared.length,
              stageCount: secretWordStageCount,
              onStages: () => setState(() => _ladderOpen = true),
              onSound: () {},
              onBack: _canGoBack(context) ? () => _goBack(context) : null,
            ),
          );
          // Only this card rebuilds while a finger drags (see _dragTick).
          final boardCard = Padding(
            padding:
                const EdgeInsets.fromLTRB(QsSpace.page, 8, QsSpace.page, 0),
            child: ValueListenableBuilder<int>(
              valueListenable: _dragTick,
              builder: (context, _, __) => SwBoardCard(
                compact: true,
                stageName: stage?.title ?? 'كلمة السر',
                typeLabel: stage?.type ?? '',
                difficulty: stage?.difficulty ?? '',
                foundCount: _foundWords.length,
                wordCount: _puzzle.words.length,
                liveLabel: _flash ??
                    (_selection.isEmpty
                        ? null
                        : _selection
                            .map((cell) => _puzzle.letterAt(cell.$1, cell.$2))
                            .join()),
                accent: swAccent(t),
                board: SizedBox(
                    width: side,
                    height: side,
                    child: _boardWidget(gridLines: true)),
              ),
            ),
          );
          final bank = Padding(
            padding:
                const EdgeInsets.fromLTRB(QsSpace.page, 8, QsSpace.page, 10),
            child: SwWordBankCard(
              remaining: _puzzle.words.length - _foundWords.length,
              chips: [
                for (final placed in _puzzle.words)
                  _WordChip(
                      label: placed.word, ribbon: _ribbonForWord(placed.word)),
              ],
              accent: swAccent(t),
              onRevealWord: _hint,
              onRevealLetter: _revealSecretLetter,
              canRevealLetter: _canRevealSecretLetter,
              onRestart: _newBoard,
            ),
          );
          // The board is capped by width, so on a tall phone the leftover
          // height all landed below the words. The board takes the middle of
          // that space instead, and the words stay at the bottom where the
          // thumb already is (main, 2026-12-27). Spacers, not Expanded: the
          // card keeps its natural height, because stretching it overflowed
          // by 87px on the shorter viewports the drag suite uses.
          if (fits) {
            return Column(children: [
              header,
              const Spacer(),
              boardCard,
              bank,
            ]);
          }
          return Column(
            children: [
              header,
              const Spacer(),
              boardCard,
              Expanded(child: SingleChildScrollView(child: bank)),
            ],
          );
        },
      ),
    );
  }

  /// How many rows the word bank's chips wrap into at [width], estimated
  /// from the words themselves so the board can be sized before layout.
  /// The estimate errs wide: a board a few pixels smaller beats a bank
  /// pushed off the bottom of the screen.
  int _wordBankRows(double width, BuildContext context) {
    final inner = width - QsSpace.page * 2 - 20;
    final style =
        GameType.body(context.qs, size: 13.5, color: context.qs.game.ink)
            .copyWith(fontWeight: FontWeight.w600);
    final scaler = MediaQuery.textScalerOf(context);
    var rows = 1;
    var used = 0.0;
    for (final placed in _puzzle.words) {
      // Measured, not guessed from letter count: Arabic letter widths vary
      // enough that a count-based estimate under-counted rows on the
      // largest stage and pushed the bank off the bottom.
      final painter = TextPainter(
        text: TextSpan(text: placed.word, style: style),
        textDirection: TextDirection.rtl,
        textScaler: scaler,
      )..layout();
      final chip = painter.width + 20; // chip padding
      painter.dispose();
      if (used > 0 && used + 6 + chip > inner) {
        rows++;
        used = chip;
      } else {
        used += (used > 0 ? 6 : 0) + chip;
      }
    }
    return rows;
  }

  /// The reveal: every word found, the page cleared away, and only the
  /// remaining letters left on the sheet with their cubes above them.
  Widget _revealBody(BuildContext context) {
    final t = context.qs;
    final g = t.game;
    final answer = _puzzle.answer;
    return QsPaper(
      child: SwSecretReveal(
        clue: _puzzle.riddle.question,
        slots: [
          for (var i = 0; i < answer.length; i++)
            i < _secretLetters
                ? answer[i]
                : (i - _secretLetters < _picked.length
                    ? _letterBank[_picked[i - _secretLetters]]
                    : null),
        ],
        hintSlots: _secretLetters,
        tray: [
          for (var i = 0; i < _letterBank.length; i++)
            (letter: _letterBank[i], spent: _picked.contains(i) || _revealedBankTiles.contains(i)),
        ],
        accent: swAccent(t),
        flash: _riddleFlash,
        finished: _finished,
        canRevealLetter: _canRevealSecretLetter,
        onRevealLetter: _revealSecretLetter,
        onPick: _pickLetter,
        onUndo: _undoPick,
        onClear: _clearPicks,
        onCheck: _checkAnswer,
        footer: _finished && _finishedOverlayClosed
            ? Column(
                children: [
                  Text(_awarding ? 'بنسجّل نجومك…' : (_note ?? ''),
                      textAlign: TextAlign.center,
                      style: GameType.body(t, size: 13, color: g.inkSoft)),
                  const SizedBox(height: QsSpace.sm),
                  if (_progress.isUnlocked(_stage + 1) &&
                      _stage < secretWordStageCount) ...[
                    SizedBox(
                      width: double.infinity,
                      child: QsGameButton(
                          label: 'المرحلة اللي بعدها',
                          icon: const Icon(Icons.arrow_forward_rounded),
                          onPressed: () => _openStage(_stage + 1)),
                    ),
                    const SizedBox(height: QsSpace.sm),
                  ],
                  SizedBox(
                    width: double.infinity,
                    child: QsGameGhostButton(
                        label: 'من الأول',
                        icon: const Icon(Icons.refresh_rounded),
                        onPressed: _newBoard),
                  ),
                ],
              )
            : null,
      ),
    );
  }

  /// The board, with the ribbons the found words wear and the leftovers
  /// outlined once every word is off it.
  Widget _boardWidget({double scale = 1, bool gridLines = false}) {
    return Center(
      child: RepaintBoundary(
        child: _Board(
          gridLines: gridLines,
          key: const Key('secret-word-board'),
          puzzle: _puzzle,
          ribbons: [
            for (var i = 0; i < _foundWords.length; i++)
              (
                start: _foundWords[i].cells.first,
                end: _foundWords[i].cells.last,
                colour: ribbonFor(i),
              ),
          ],
          leftovers: _riddleStage || _found.length == _puzzle.words.length
              ? {for (final cell in _puzzle.leftoverCells) cell}
              : const <(int, int)>{},
          leftoversShown: _found.length == _puzzle.words.length,
          selection: _selection,
          pointer: _pointer,
          onDragStart: _onDragStart,
          onDragUpdate: _onDragUpdate,
          onDragEnd: _onDragEnd,
          onDragCancel: _onDragCancel,
          scale: scale,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    // The screen carries its own Material: the arcade gives it a Scaffold,
    // but a harness or a test can pump the screen on its own, and an InkWell
    // with no Material above it throws rather than drawing.
    //
    // Two pages, one switch: the board page, and — the moment the last word
    // is found — the reveal, where the whole page fades and settles away
    // and only the remaining letters stand on the sheet with their cubes
    // above them. Transform and opacity only, interruptible, and under
    // reduced motion it is the house 120ms fade with no scale at all.
    final reduced = qsReduceMotion(context);
    final page = _riddleStage
        ? KeyedSubtree(
            key: const ValueKey('secret-word-reveal'),
            child: _revealBody(context))
        : KeyedSubtree(
            key: const ValueKey('secret-word-board-page'),
            child: kSecretWordReferenceLayout
                ? _referenceBody(context)
                : _olderBody(context));
    return Material(
      type: MaterialType.transparency,
      child: _roomStack(
        context,
        AnimatedSwitcher(
          duration: reduced
              ? QsMotion.reducedFade
              : const Duration(milliseconds: 450),
          reverseDuration: reduced
              ? QsMotion.reducedFade
              : const Duration(milliseconds: 300),
          switchInCurve: QsMotion.easeEnter,
          switchOutCurve: QsMotion.easeExit,
          layoutBuilder: (current, previous) => Stack(
            fit: StackFit.expand,
            children: [...previous, if (current != null) current],
          ),
          transitionBuilder: (child, animation) {
            if (reduced) {
              return FadeTransition(opacity: animation, child: child);
            }
            return FadeTransition(
              opacity: animation,
              child: ScaleTransition(
                scale: Tween<double>(begin: .94, end: 1).animate(animation),
                child: RepaintBoundary(child: child),
              ),
            );
          },
          child: page,
        ),
      ),
    );
  }

  /// The older layout, kept behind the flag. Same rules as the reference
  /// page: the board is outside any scroll view (a drag across the letters
  /// must never read as a page scroll), it is sized from the height left
  /// over, and the words sit under it without scrolling at phone sizes.
  Widget _olderBody(BuildContext context) {
    final t = context.qs;
    final g = t.game;
    return QsPaper(
      child: LayoutBuilder(
        builder: (context, constraints) {
          final width = constraints.maxWidth;
          final rows = _wordBankRows(width, context);
          final reserved = QsSpace.lg +
              76 + // title block
              QsSpace.md +
              62 + // stat row
              QsSpace.md +
              (rows * 32 + (rows - 1) * 6 + QsSpace.md + 48) +
              QsSpace.md;
          final byWidth = width - QsSpace.page * 2;
          var side = constraints.maxHeight - reserved;
          if (side > byWidth) side = byWidth;
          final fits = side >= 190;
          if (!fits) side = byWidth < 240 ? byWidth : 240;

          final bank = Padding(
            padding: const EdgeInsets.fromLTRB(
                QsSpace.page, QsSpace.md, QsSpace.page, QsSpace.md),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                ValueListenableBuilder<int>(
                  valueListenable: _dragTick,
                  builder: (context, _, __) => _flash == null
                      ? const SizedBox.shrink()
                      : Padding(
                          padding: const EdgeInsets.only(bottom: QsSpace.sm),
                          child: Text(_flash!,
                              style:
                                  GameType.label(t, size: 12, color: g.brick)),
                        ),
                ),
                Wrap(
                  spacing: QsSpace.xs,
                  runSpacing: QsSpace.xs,
                  children: [
                    for (final placed in _puzzle.words)
                      _WordChip(
                        label: placed.word,
                        ribbon: _ribbonForWord(placed.word),
                      ),
                  ],
                ),
                const SizedBox(height: QsSpace.md),
                Row(
                  children: [
                    Expanded(
                        child: QsGameGhostButton(
                            label: 'كشف كلمة',
                            icon: const Icon(Icons.lightbulb_outline_rounded),
                            onPressed: _hint)),
                    const SizedBox(width: QsSpace.sm),
                    Expanded(
                        child: QsGameGhostButton(
                            label: 'من الأول',
                            icon: const Icon(Icons.refresh_rounded),
                            onPressed: _newBoard)),
                  ],
                ),
              ],
            ),
          );

          final head = Padding(
            padding: const EdgeInsets.fromLTRB(
                QsSpace.page, QsSpace.lg, QsSpace.page, 0),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  children: [
                    if (_canGoBack(context)) ...[
                      SwIconButton(
                        icon: Icons.arrow_back_rounded,
                        label: 'رجوع',
                        onTap: () => _goBack(context),
                      ),
                      const SizedBox(width: QsSpace.sm),
                    ],
                    const QsSecretWordLogo(size: 48),
                    const SizedBox(width: QsSpace.sm),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text('كلمة السر',
                              style: GameType.heading(t,
                                  size: 20,
                                  color: g.ink,
                                  weight: FontWeight.w800)),
                          Text(
                            _onLadder
                                ? 'المرحلة $_stage من $secretWordStageCount'
                                    '${_stageData == null ? '' : ' · ${_stageData!.title}'}'
                                    ' — اسحب صباعك على حروف الكلمة عشان تلاقيها. مفيش حرف بيتشارك بين كلمتين.'
                                : 'اسحب صباعك على حروف الكلمة عشان تلاقيها. مفيش حرف بيتشارك بين كلمتين.',
                            style:
                                GameType.body(t, size: 12.5, color: g.inkSoft),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: QsSpace.sm),
                    _LadderButton(
                      key: const Key('secret-word-ladder-button'),
                      cleared: _progress.cleared.length,
                      onPressed: () => setState(() => _ladderOpen = true),
                    ),
                  ],
                ),
                const SizedBox(height: QsSpace.md),
                Row(
                  children: [
                    Expanded(
                        child: _SwStat(
                            value:
                                '${_foundWords.length}/${_puzzle.words.length}',
                            label: 'كلمة لقيتها',
                            icon: Icons.search_rounded)),
                    const SizedBox(width: QsSpace.sm),
                    Expanded(
                        child: _SwStat(
                            value: '${_finished ? _starsForBoard : 0}',
                            label: 'نجوم الجولة',
                            icon: Icons.star_rounded)),
                  ],
                ),
                const SizedBox(height: QsSpace.md),
                ValueListenableBuilder<int>(
                  valueListenable: _dragTick,
                  builder: (context, _, __) => SizedBox(
                    width: side,
                    height: side,
                    child: _boardWidget(),
                  ),
                ),
              ],
            ),
          );

          if (fits) return Column(children: [head, bank]);
          return Column(
            children: [
              head,
              Expanded(child: SingleChildScrollView(child: bank)),
            ],
          );
        },
      ),
    );
  }
}

/// One honest number on the older layout: raised paper, brass glyph, ink.
class _SwStat extends StatelessWidget {
  const _SwStat({required this.value, required this.label, required this.icon});

  final String value;
  final String label;
  final IconData icon;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    final g = t.game;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: g.paperRaised,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: g.lineStrong),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        child: Row(
          children: [
            Icon(icon, size: 20, color: g.brass),
            const SizedBox(width: QsSpace.sm),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(value,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: GameType.number(t, size: 18, color: g.ink)),
                  Text(label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: GameType.label(t, size: 11.5, color: g.inkSoft)),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// The way into the ladder: every stage, the ones that are open, and the
/// stars each cleared stage paid. A sheet of the same paper, sealed with
/// the logo, its progress ruled in brass.
class _LadderSheet extends StatelessWidget {
  const _LadderSheet({
    required this.progress,
    required this.current,
    required this.onOpen,
    required this.onClose,
  });

  final SecretWordProgress progress;
  final int current;
  final ValueChanged<int> onOpen;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    final g = t.game;
    final fraction = secretWordStageCount == 0
        ? 0.0
        : (progress.cleared.length / secretWordStageCount).clamp(0.0, 1.0);
    return Positioned.fill(
      child: ColoredBox(
        color: g.scrim,
        child: Center(
          child: Padding(
            padding: const EdgeInsets.all(QsSpace.page),
            child: ConstrainedBox(
              constraints: BoxConstraints(
                maxWidth: 420,
                maxHeight: MediaQuery.sizeOf(context).height * .82,
              ),
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: g.paperRaised,
                  borderRadius: BorderRadius.circular(24),
                  border: Border.all(color: g.lineStrong),
                ),
                child: Padding(
                  padding: const EdgeInsets.all(QsSpace.md),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          const QsSecretWordLogo(size: 44),
                          const SizedBox(width: QsSpace.sm),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text('المراحل',
                                    style: GameType.heading(t,
                                        size: 19, color: g.ink)),
                                Text(
                                  'خلصت ${progress.cleared.length} من $secretWordStageCount مرحلة',
                                  style: GameType.label(t,
                                      size: 12.5, color: g.inkSoft),
                                ),
                              ],
                            ),
                          ),
                          SwIconButton(
                            key: const Key('secret-word-ladder-close'),
                            icon: Icons.close_rounded,
                            label: 'إغلاق',
                            onTap: onClose,
                          ),
                        ],
                      ),
                      const SizedBox(height: QsSpace.sm),
                      ClipRRect(
                        borderRadius: BorderRadius.circular(999),
                        child: SizedBox(
                          height: 7,
                          child: Stack(
                            children: [
                              Positioned.fill(child: ColoredBox(color: g.line)),
                              FractionallySizedBox(
                                alignment: AlignmentDirectional.centerStart,
                                widthFactor: fraction,
                                child: ColoredBox(color: g.brass),
                              ),
                            ],
                          ),
                        ),
                      ),
                      const SizedBox(height: QsSpace.md),
                      Flexible(
                        child: ListView.separated(
                          shrinkWrap: true,
                          itemCount: secretWordStages.length,
                          separatorBuilder: (_, __) =>
                              const SizedBox(height: QsSpace.xs),
                          itemBuilder: (context, index) {
                            final stage = secretWordStages[index];
                            final cleared = progress.isCleared(stage.id);
                            final open = progress.isUnlocked(stage.id);
                            return _LadderRow(
                              key: Key('secret-word-stage-${stage.id}'),
                              stage: stage,
                              cleared: cleared,
                              open: open,
                              stars: progress.starsFor(stage.id),
                              current: stage.id == current,
                              onPressed: open ? () => onOpen(stage.id) : null,
                            );
                          },
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _LadderRow extends StatelessWidget {
  const _LadderRow({
    super.key,
    required this.stage,
    required this.cleared,
    required this.open,
    required this.stars,
    required this.current,
    required this.onPressed,
  });

  final SecretWordStage stage;
  final bool cleared;
  final bool open;
  final int stars;
  final bool current;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    final g = t.game;
    // The stage's medallion: a wax seal once cleared, brass-rimmed paper
    // while open, pressed paper with a lock while still sealed shut.
    final medallionFill =
        cleared ? g.brass : (open ? g.paperRaised : g.paperDeep);
    final medallionInk = cleared ? g.onBrass : (open ? g.ink : g.inkFaint);
    return Semantics(
      button: true,
      enabled: open,
      label: 'المرحلة ${stage.id} ${stage.title}'
          '${cleared ? '، خلصتها' : (open ? '' : '، مقفولة')}',
      child: Opacity(
        opacity: open ? 1 : .62,
        child: InkWell(
          onTap: onPressed,
          borderRadius: BorderRadius.circular(16),
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: current ? g.marker : g.paper,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(
                color: current ? g.brass : g.line,
                width: current ? 1.5 : 1,
              ),
            ),
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 56),
              child: Padding(
                padding: const EdgeInsets.symmetric(
                    horizontal: QsSpace.sm, vertical: QsSpace.xs),
                child: Row(
                  children: [
                    DecoratedBox(
                      decoration: BoxDecoration(
                        color: medallionFill,
                        shape: BoxShape.circle,
                        border: Border.all(
                            color: cleared || open ? g.brass : g.lineStrong,
                            width: 1.5),
                      ),
                      child: SizedBox(
                        width: 40,
                        height: 40,
                        child: Center(
                          child: cleared
                              ? Icon(Icons.check_rounded,
                                  size: 19, color: medallionInk)
                              : (open
                                  ? Text('${stage.id}',
                                      style: GameType.number(t,
                                          size: 15, color: medallionInk))
                                  : Icon(Icons.lock_rounded,
                                      size: 16, color: medallionInk)),
                        ),
                      ),
                    ),
                    const SizedBox(width: QsSpace.sm),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text('${stage.id}. ${stage.title}',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: GameType.label(t, size: 13.5, color: g.ink)
                                  .copyWith(
                                      fontWeight: current
                                          ? FontWeight.w800
                                          : FontWeight.w600)),
                          Text(
                            '${stage.difficulty} · ${stage.words.length} كلمات',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style:
                                GameType.label(t, size: 11.5, color: g.inkSoft),
                          ),
                        ],
                      ),
                    ),
                    if (current)
                      DecoratedBox(
                        decoration: BoxDecoration(
                          border: Border.all(color: g.brick, width: 1.5),
                          borderRadius: BorderRadius.circular(6),
                        ),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 7, vertical: 2),
                          child: Text('الحالية',
                              style: GameType.label(t, size: 11, color: g.brick)
                                  .copyWith(fontWeight: FontWeight.w800)),
                        ),
                      ),
                    if (cleared) ...[
                      const SizedBox(width: QsSpace.xs),
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          for (var i = 0; i < 3; i++)
                            Icon(
                              i < stars
                                  ? Icons.star_rounded
                                  : Icons.star_outline_rounded,
                              size: 16,
                              color: i < stars ? g.brass : g.inkFaint,
                            ),
                        ],
                      ),
                    ],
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

/// The stage count and a way into the ladder, beside the title.
class _LadderButton extends StatelessWidget {
  const _LadderButton(
      {super.key, required this.cleared, required this.onPressed});

  final int cleared;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    final g = t.game;
    return Semantics(
      button: true,
      label: 'المراحل، خلصت $cleared من $secretWordStageCount',
      child: InkWell(
        onTap: onPressed,
        borderRadius: BorderRadius.circular(14),
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: g.paperRaised,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: g.lineStrong),
          ),
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 48, minWidth: 48),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(Icons.grid_view_rounded, size: 16, color: g.ink),
                  const SizedBox(width: 4),
                  Text('$cleared/$secretWordStageCount',
                      style: GameType.label(t, size: 12, color: g.ink)
                          .copyWith(fontWeight: FontWeight.w800)),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// The grid, and the drag that pulls letters off it.
class _Board extends StatelessWidget {
  const _Board({
    super.key,
    required this.puzzle,
    required this.ribbons,
    required this.leftovers,
    required this.leftoversShown,
    required this.selection,
    required this.pointer,
    required this.onDragStart,
    required this.onDragUpdate,
    required this.onDragEnd,
    required this.onDragCancel,
    this.scale = 1,
    this.gridLines = false,
  });

  final SecretWordPuzzle puzzle;

  /// One ribbon for each found word: the line runs between the centres of the
  /// word's two end cells, at 0.68 of a cell, under the letters.
  final List<({(int, int) start, (int, int) end, RibbonColour colour})> ribbons;
  final Set<(int, int)> leftovers;
  final bool leftoversShown;
  final List<(int, int)> selection;
  final Offset? pointer;
  final void Function(Offset point, double size, double gap) onDragStart;
  final void Function(Offset point, double size, double gap) onDragUpdate;
  final VoidCallback onDragEnd;
  final VoidCallback onDragCancel;

  /// Below 1 the board draws smaller than the width it is given, so the riddle
  /// can sit under it without the two scrolling apart.
  final double scale;

  /// The design file's board: one square, its cells separated only by a hairline
  /// rather than drawn as plates with a gap between them.
  final bool gridLines;

  static const double _plateGap = 6;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth * scale;
        final selected = selection.toSet();
        final gap = gridLines ? 0.0 : _plateGap;
        final size = (width - gap * (puzzle.columns - 1)) / puzzle.columns;
        final height = size * puzzle.rows + gap * (puzzle.rows - 1);
        return GestureDetector(
          behavior: HitTestBehavior.opaque,
          onPanStart: (details) =>
              onDragStart(details.localPosition, size, gap),
          onPanUpdate: (details) =>
              onDragUpdate(details.localPosition, size, gap),
          onPanEnd: (_) => onDragEnd(),
          onPanCancel: onDragCancel,
          // The board is a spatial grid, not a line of text: its widget tree is
          // laid out left to right whatever the page direction, so the cell
          // under a finger, the cell the trail is drawn over and the cell the
          // letter belongs to are the same cell. The mirroring that makes it
          // read right to left is in the column each cell is drawn for.
          child: Directionality(
            textDirection: TextDirection.ltr,
            child: SizedBox(
              width: width,
              height: height,
              child: Stack(
                children: [
                  // Three layers, in this order on purpose: the plates the
                  // letters sit on, then the trail the finger draws, then the
                  // letters themselves. The line therefore runs over the plates
                  // and under the letters, so the connection is the first thing
                  // the eye catches and no letter is ever covered by it.
                  if (gridLines)
                    Positioned.fill(
                      child: IgnorePointer(
                        child: CustomPaint(
                          painter: _GridPainter(
                            rows: puzzle.rows,
                            columns: puzzle.columns,
                            size: size,
                            line: SwPalette.of(context).cellHairline,
                          ),
                        ),
                      ),
                    ),
                  Column(
                    children: [
                      for (var row = 0; row < puzzle.rows; row++)
                        Padding(
                          padding: EdgeInsets.only(
                              bottom: row == puzzle.rows - 1 ? 0 : gap),
                          child: Row(
                            children: [
                              for (var column = 0;
                                  column < puzzle.columns;
                                  column++) ...[
                                if (column > 0) SizedBox(width: gap),
                                _CellPlate(
                                  size: size,
                                  flat: gridLines,
                                  lifted: selected.contains(
                                      (row, puzzle.columns - 1 - column)),
                                  leftover: leftoversShown &&
                                      leftovers.contains(
                                          (row, puzzle.columns - 1 - column)),
                                ),
                              ],
                            ],
                          ),
                        ),
                    ],
                  ),
                  Positioned.fill(
                    child: IgnorePointer(
                      child: CustomPaint(
                        painter: _RibbonPainter(
                          ribbons: ribbons,
                          size: size,
                          gap: gap,
                          columns: puzzle.columns,
                          dark: t.isDark,
                        ),
                      ),
                    ),
                  ),
                  Positioned.fill(
                    child: IgnorePointer(
                      child: CustomPaint(
                        painter: _TrailPainter(
                          cells: selection,
                          size: size,
                          gap: gap,
                          columns: puzzle.columns,
                          color: context.qsGame.brass,
                        ),
                      ),
                    ),
                  ),
                  Positioned.fill(
                    child: IgnorePointer(
                      child: Column(
                        children: [
                          for (var row = 0; row < puzzle.rows; row++)
                            Padding(
                              padding: EdgeInsets.only(
                                  bottom: row == puzzle.rows - 1 ? 0 : gap),
                              child: Row(
                                children: [
                                  for (var column = 0;
                                      column < puzzle.columns;
                                      column++) ...[
                                    if (column > 0) SizedBox(width: gap),
                                    _CellLetter(
                                      size: size,
                                      letter: puzzle.letterAt(
                                          row, puzzle.columns - 1 - column),
                                      lifted: selected.contains(
                                          (row, puzzle.columns - 1 - column)),
                                    ),
                                  ],
                                ],
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
                  if (pointer != null && selection.length > 1)
                    Positioned(
                      left: (pointer!.dx - 22)
                          .clamp(0.0, constraints.maxWidth - 44),
                      top: (pointer!.dy - 84).clamp(0.0, height - 34),
                      child: _PulledLetters(
                        letters: selection
                            .map((cell) => puzzle.letterAt(cell.$1, cell.$2))
                            .join(),
                      ),
                    ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

/// The file's board: one square divided by a hairline between cells, drawn
/// behind the letters so the grid reads as ruled paper rather than tiles.
class _GridPainter extends CustomPainter {
  const _GridPainter(
      {required this.rows,
      required this.columns,
      required this.size,
      required this.line});

  final int rows;
  final int columns;
  final double size;

  /// The hairline between two cells: the file's on the light board, the app's
  /// teal border on the dark one.
  final Color line;

  @override
  void paint(Canvas canvas, Size canvasSize) {
    final line = Paint()
      ..color = this.line
      ..strokeWidth = 0.5
      ..style = PaintingStyle.stroke;
    for (var column = 1; column < columns; column++) {
      final x = column * size;
      canvas.drawLine(Offset(x, 0), Offset(x, size * rows), line);
    }
    for (var row = 1; row < rows; row++) {
      final y = row * size;
      canvas.drawLine(Offset(0, y), Offset(size * columns, y), line);
    }
  }

  @override
  bool shouldRepaint(_GridPainter old) =>
      old.rows != rows ||
      old.columns != columns ||
      old.size != size ||
      old.line != line;
}

/// The ribbons: one line per found word, between the centres of its two end
/// cells, at 0.68 of a cell with round caps, drawn under the letters.
class _RibbonPainter extends CustomPainter {
  const _RibbonPainter(
      {required this.ribbons,
      required this.size,
      required this.gap,
      required this.columns,
      required this.dark});

  final List<({(int, int) start, (int, int) end, RibbonColour colour})> ribbons;
  final double size;
  final double gap;
  final int columns;
  final bool dark;

  @override
  void paint(Canvas canvas, Size canvasSize) {
    if (ribbons.isEmpty) return;
    final pitch = size + gap;
    Offset centre((int, int) cell) => Offset(
        (columns - 1 - cell.$2) * pitch + size / 2, cell.$1 * pitch + size / 2);
    for (final ribbon in ribbons) {
      final paint = Paint()
        ..color = ribbon.colour.strokeFor(dark)
        ..strokeWidth = ribbonWidth(size)
        ..strokeCap = StrokeCap.round
        ..style = PaintingStyle.stroke;
      canvas.drawLine(centre(ribbon.start), centre(ribbon.end), paint);
    }
  }

  @override
  bool shouldRepaint(_RibbonPainter old) =>
      old.ribbons.length != ribbons.length ||
      old.size != size ||
      old.columns != columns ||
      old.dark != dark;
}

class _TrailPainter extends CustomPainter {
  const _TrailPainter(
      {required this.cells,
      required this.size,
      required this.gap,
      required this.columns,
      required this.color});

  final List<(int, int)> cells;
  final double size;
  final double gap;

  /// The board reads right to left, so a cell's drawn x is its column counted
  /// from the right edge. The trail follows the same convention as the letters.
  final int columns;
  final Color color;

  @override
  void paint(Canvas canvas, Size canvasSize) {
    if (cells.isEmpty) return;
    final pitch = size + gap;
    final points = [
      for (final cell in cells)
        Offset((columns - 1 - cell.$2) * pitch + size / 2,
            cell.$1 * pitch + size / 2),
    ];
    // The lane's spec for the finger's line: the accent at 0.32, 0.72 of a cell
    // wide, round caps, so it reads as a highlighter drawn over the letters.
    final line = Paint()
      ..color = color.withValues(alpha: .32)
      ..strokeWidth = dragLineWidth(size)
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..style = PaintingStyle.stroke;
    if (points.length == 1) {
      canvas.drawCircle(points.first, dragLineWidth(size) / 2,
          Paint()..color = color.withValues(alpha: .32));
      return;
    }
    final path = Path()..moveTo(points.first.dx, points.first.dy);
    for (final point in points.skip(1)) {
      path.lineTo(point.dx, point.dy);
    }
    canvas.drawPath(path, line);
  }

  @override
  bool shouldRepaint(_TrailPainter old) =>
      old.cells.length != cells.length ||
      old.color != color ||
      old.size != size ||
      old.columns != columns;
}

/// The letters the finger has pulled so far, riding just above it.
class _PulledLetters extends StatelessWidget {
  const _PulledLetters({required this.letters});

  final String letters;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    final g = t.game;
    return IgnorePointer(
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: g.primaryFill,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: g.brass),
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
          child: Text(
            letters,
            style: GameType.label(t, size: 15, color: g.onPrimary)
                .copyWith(fontWeight: FontWeight.w800, letterSpacing: 1.5),
          ),
        ),
      ),
    );
  }
}

/// A word in the bank. Found words wear their ribbon's chip colours with a
/// line through the word at 0.65, so the bank and the board read as one thing.
class _WordChip extends StatelessWidget {
  const _WordChip({required this.label, required this.ribbon});

  final String label;
  final RibbonColour? ribbon;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    final g = t.game;
    final dark = t.isDark;
    final chip = ribbon;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: chip == null ? g.paper : chip.chipFor(dark),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(
            color: chip == null ? g.lineStrong : chip.borderFor(dark)),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        child: Text(
          label,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: GameType.body(t, size: 13.5, color: g.ink).copyWith(
            fontWeight: FontWeight.w600,
            color: chip == null ? g.ink : chip.textFor(dark),
            decoration: chip == null ? null : TextDecoration.lineThrough,
            decorationColor: chip?.textFor(dark).withValues(alpha: .65),
            decorationThickness: 1.5,
          ),
        ),
      ),
    );
  }
}

class _CellPlate extends StatelessWidget {
  const _CellPlate(
      {required this.size,
      required this.lifted,
      required this.leftover,
      this.flat = false});

  final double size;
  final bool lifted;

  /// On the envelope board a cell is not a plate: the square is one sheet,
  /// its cells divided by a hairline drawn behind them, so a cell only
  /// shows when it is lifted by the finger or marked as a leftover.
  final bool flat;

  /// A cell no word uses, once every word is found: the letters the answer
  /// is worked out of, marked so the leftovers read as one set on the board.
  final bool leftover;

  @override
  Widget build(BuildContext context) {
    final g = context.qsGame;
    final reduced = qsReduceMotion(context);
    return AnimatedScale(
      duration: reduced ? Duration.zero : const Duration(milliseconds: 110),
      curve: QsMotion.easeEnter,
      scale: lifted && !reduced ? 1.06 : 1,
      // Not an AnimatedContainer: the plate size changes when the board
      // shrinks for the riddle, and animating width through that change
      // overflows the row for a frame. The lift is animated by the scale
      // above instead.
      child: DecoratedBox(
        decoration: BoxDecoration(
          // A leftover cell is the answer's own cell: it takes the brass
          // marker fill, with the letter left in ink, so the answer reads
          // without turning a solved board into outlined boxes. A lifted
          // cell is stamped in the hero fill.
          color: lifted
              ? g.primaryFill
              : (flat
                  ? (leftover ? g.marker : g.paper.withValues(alpha: 0))
                  : (leftover ? g.marker : g.paperRaised)),
          borderRadius: flat ? null : BorderRadius.circular(8),
          border: flat
              ? null
              : Border.all(
                  color: leftover ? g.brass : g.lineStrong,
                  width: leftover ? 1.5 : 1,
                ),
          boxShadow: lifted ? g.hardShadow(dx: 0, dy: 3) : null,
        ),
        child: SizedBox(width: size, height: size),
      ),
    );
  }
}

/// The letter, drawn above the trail so the line never covers it.
class _CellLetter extends StatelessWidget {
  const _CellLetter(
      {required this.size, required this.letter, required this.lifted});

  final double size;
  final String letter;
  final bool lifted;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    final g = t.game;
    return SizedBox(
      width: size,
      height: size,
      child: Center(
        child: Text(
          letter,
          // A letter on the board is read, not displayed: the arcade's body
          // face at 700, sized with the cell and held inside the file's
          // 1.12rem to 1.52rem.
          style: GameType.letter(
            t,
            size: (size * .42).clamp(17.92, 24.32).toDouble(),
            color: lifted ? g.onPrimary : g.ink,
            weight: FontWeight.w700,
          ),
        ),
      ),
    );
  }
}

/// What a finished stage says: the seal broken, the answer, the stars it
/// earned, what the server paid for it, and the way on.
///
/// It covers the page rather than sitting under it, because the moment a
/// stage ends is the one moment the player is not looking at the board.
/// Paper confetti falls over the sheet and the ink stamp lands on it;
/// closing it leaves the finished board where it is, so a player can look
/// at the words again before moving on.
class _FinishedOverlay extends StatelessWidget {
  const _FinishedOverlay({
    required this.stage,
    required this.answer,
    required this.stars,
    required this.score,
    required this.awarding,
    required this.note,
    required this.hasNext,
    required this.onNext,
    required this.onRestart,
    required this.onClose,
  });

  final int stage;
  final String answer;
  final int stars;
  final int score;
  final bool awarding;
  final String? note;
  final bool hasNext;
  final VoidCallback? onNext;
  final VoidCallback onRestart;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    final g = t.game;
    return ColoredBox(
      color: g.scrim,
      child: Stack(
        children: [
          Center(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(QsSpace.page),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 360),
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: g.paperRaised,
                    borderRadius: BorderRadius.circular(SwDesign.cardRadius),
                    border: Border.all(color: g.lineStrong),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.all(QsSpace.lg),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Row(
                          children: [
                            Expanded(
                              child: Text('خلصت المرحلة $stage',
                                  style: GameType.heading(t,
                                      size: 20, color: g.ink)),
                            ),
                            SwIconButton(
                              icon: Icons.close_rounded,
                              label: 'إغلاق',
                              onTap: onClose,
                            ),
                          ],
                        ),
                        const SizedBox(height: QsSpace.sm),
                        QsPop(
                          trigger: stars,
                          playOnMount: true,
                          child: CosmoMascot(
                            state: stars >= 3
                                ? MascotState.success
                                : MascotState.win,
                            size: 140,
                          ),
                        ),
                        const SizedBox(height: QsSpace.sm),
                        const QsGameStamp(text: 'انفتح السر'),
                        const SizedBox(height: QsSpace.md),
                        Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            for (var i = 0; i < 3; i++)
                              Padding(
                                padding:
                                    const EdgeInsets.symmetric(horizontal: 3),
                                child: Icon(
                                  i < stars
                                      ? Icons.star_rounded
                                      : Icons.star_outline_rounded,
                                  size: 34,
                                  color: i < stars ? g.brass : g.inkFaint,
                                ),
                              ),
                          ],
                        ),
                        const SizedBox(height: QsSpace.sm),
                        Text('كلمة السر',
                            style: GameType.label(t,
                                size: 12.5, color: g.inkSoft)),
                        const SizedBox(height: 4),
                        Wrap(
                          spacing: 6,
                          runSpacing: 6,
                          alignment: WrapAlignment.center,
                          children: [
                            for (final letter in answer.split(''))
                              DecoratedBox(
                                decoration: BoxDecoration(
                                  color: g.marker,
                                  borderRadius: BorderRadius.circular(11),
                                  border:
                                      Border.all(color: g.brass, width: 1.5),
                                ),
                                child: SizedBox(
                                  width: 40,
                                  height: 48,
                                  child: Center(
                                    child: Text(letter,
                                        style: GameType.letter(t,
                                            size: 19,
                                            color: g.ink,
                                            weight: FontWeight.w700)),
                                  ),
                                ),
                              ),
                          ],
                        ),
                        const SizedBox(height: QsSpace.md),
                        _FinishedScore(score: score),
                        const SizedBox(height: QsSpace.sm),
                        Text(
                          awarding ? 'بنسجّل نجومك…' : (note ?? ''),
                          textAlign: TextAlign.center,
                          style: GameType.body(t, size: 13, color: g.inkSoft),
                        ),
                        const SizedBox(height: QsSpace.md),
                        if (hasNext) ...[
                          SizedBox(
                            width: double.infinity,
                            child: QsGameButton(
                              label: 'المرحلة اللي بعدها',
                              icon: const Icon(Icons.arrow_forward_rounded),
                              onPressed: onNext,
                            ),
                          ),
                          const SizedBox(height: QsSpace.sm),
                        ],
                        SizedBox(
                          width: double.infinity,
                          child: QsGameGhostButton(
                            label: hasNext ? 'من الأول' : 'العب تاني',
                            icon: const Icon(Icons.refresh_rounded),
                            onPressed: onRestart,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
          // Over the panel, never under it: the burst is the peak of the
          // moment, and it takes no touches.
          Positioned.fill(child: QsPaperConfetti(seed: stage * 31 + 7)),
        ],
      ),
    );
  }
}

/// The stage's score, counted up on the odometer once the panel lands.
/// Reduced motion shows the final number at once (the odometer's own rule).
class _FinishedScore extends StatefulWidget {
  const _FinishedScore({required this.score});

  final int score;

  @override
  State<_FinishedScore> createState() => _FinishedScoreState();
}

class _FinishedScoreState extends State<_FinishedScore> {
  int _shown = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) setState(() => _shown = widget.score);
    });
  }

  @override
  void didUpdateWidget(covariant _FinishedScore oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.score != widget.score) _shown = widget.score;
  }

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    final g = t.game;
    return Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        Text('نقاط المرحلة',
            style: GameType.label(t, size: 13, color: g.inkSoft)),
        const SizedBox(width: QsSpace.sm),
        QsOdometer(
          value: _shown,
          style: GameType.number(t, size: 24, color: g.ink),
          semanticsLabel: 'نقاط المرحلة ${widget.score}',
        ),
      ],
    );
  }
}
