import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';

import '../data/quizspace_repository.dart';
import 'package:flutter/physics.dart';

import '../design/qs_motion.dart';
import '../design/qs_tokens.dart';
import '../design/qs_widgets.dart';
import '../models/quiz_models.dart';
import '../services/mobile_ai_service.dart';
import '../widgets/ai_depth_widgets.dart';
import '../widgets/mascot/cosmo_mascot.dart';
import '../widgets/mascot/quiz_companion.dart';
import 'error_bank_screen.dart';

/// Quiz solving on the paper/ink/brass sheet: publisher bar, «حل»/«كروت»
/// segmented tabs, goal-gradient progress, the question card with its timer
/// ring, lettered options, and a fixed bottom bar. «كروت» is a study mode
/// over the same questions — it never touches answers, scoring or the timer
/// semantics; the clock keeps running and the card says so.

/// English/numeric lines inside the RTL page keep their own order:
/// «500 kg / 1,000 kg» must not render reversed. Majority script wins,
/// digits/units with no Arabic read LTR.
final _arabicScript = RegExp(r'[\u0600-\u06FF]');
final _latinScript = RegExp(r'[A-Za-z]');
final _digitScript = RegExp(r'[0-9]');

TextDirection quizTextDirection(String text) {
  final arabic = _arabicScript.allMatches(text).length;
  final latin = _latinScript.allMatches(text).length;
  if (arabic == 0 && (latin > 0 || _digitScript.hasMatch(text))) {
    return TextDirection.ltr;
  }
  return latin > arabic ? TextDirection.ltr : TextDirection.rtl;
}

/// Daily quizzes are server-only: no local verdict, no flashcard key, no
/// offline queue. One spelling of the test, so a payload id with stray
/// spaces or capitals cannot slip past one door and not another.
bool isDailyQuizId(String quizId) =>
    quizId.trim().toLowerCase().startsWith('daily-');

/// The id every door of this attempt must agree on. Checks already speak
/// the requested id; submit/review/ratings spoke the payload id, so an
/// empty payload id made a valid quiz unsubmittable and a payload id
/// that lost its `daily-` prefix would have queued a daily attempt
/// offline. The requested daily id wins; otherwise a non-empty payload
/// id (the server's canonical spelling) wins over the request.
String effectiveQuizId(String requestedId, String payloadId) {
  final requested = requestedId.trim();
  final payload = payloadId.trim();
  if (isDailyQuizId(requested)) return requested;
  return payload.isNotEmpty ? payload : requested;
}

/// A time limit is minutes on the payload. Negative means untimed (the
/// existing convention); an absurd value (a malformed 10^9) must not
/// build a deadline years out or a timer ring with a seven-digit clock.
/// A week is beyond any real paper and keeps the arithmetic honest.
int quizTimeLimitSeconds(int timeLimitMinutes) {
  if (timeLimitMinutes <= 0) return 0;
  const maxMinutes = 7 * 24 * 60;
  return (timeLimitMinutes > maxMinutes ? maxMinutes : timeLimitMinutes) * 60;
}

/// Result numbers arrive as ints, doubles or strings ('7.0' included).
/// NaN/Infinity spellings parse as doubles in Dart and `.round()` on
/// them throws, which would crash the result screen on a malformed
/// payload; huge magnitudes are clamped to something printable.
int quizResultInt(Object? value) {
  final parsed = value is num
      ? value.toDouble()
      : double.tryParse('${value ?? ''}'.trim());
  if (parsed == null || !parsed.isFinite) return 0;
  return parsed.round().clamp(-1000000, 1000000);
}

/// Boolean result flags (`queued_offline`, `essays_stored`) spelled as
/// 1/'true' by a non-Dart door still mean true.
bool quizResultFlag(Object? value) =>
    value == true ||
    value == 1 ||
    (value is String &&
        const {'true', '1'}.contains(value.trim().toLowerCase()));

/// Whether a flag is explicitly false, in any spelling a server door
/// might use. Absent is not false: only a stored attempt that reports
/// its essays missing keeps the resubmit door open.
bool quizResultFlagIsFalse(Object? value) =>
    value == false ||
    value == 0 ||
    (value is String &&
        const {'false', '0'}.contains(value.trim().toLowerCase()));

/// One unique, sane server position per local question. A negative or
/// absurd `serverIndex`, or two questions claiming the same slot, used
/// to crash the submit (`serverAnswers[-1]`) or silently overwrite a
/// neighbour's answer/essay. Valid claims keep their slot; the rest
/// fall back to their local index, then to the next free slot.
List<int> resolvedServerPositions(List<int?> serverIndexes) {
  const maxPosition = 100000;
  final used = <int>{};
  final positions = List<int?>.filled(serverIndexes.length, null);
  for (var i = 0; i < serverIndexes.length; i++) {
    final claim = serverIndexes[i];
    if (claim != null &&
        claim >= 0 &&
        claim < maxPosition &&
        used.add(claim)) {
      positions[i] = claim;
    }
  }
  for (var i = 0; i < positions.length; i++) {
    if (positions[i] != null) continue;
    var slot = i;
    while (used.contains(slot)) {
      slot++;
    }
    used.add(slot);
    positions[i] = slot;
  }
  return [for (final position in positions) position!];
}

/// The local (compacted) option position for a server option position,
/// or null when that option was filtered out locally. An empty
/// [QuizQuestionModel.originalOptionIndexes] means no compaction ever
/// happened, so server and local positions are the same list — reading
/// it with indexOf turned every reveal position into null.
int? localOptionIndexForServer(
  QuizQuestionModel question,
  int? serverIndex,
) {
  if (serverIndex == null || serverIndex < 0) return null;
  if (question.originalOptionIndexes.isEmpty) {
    return serverIndex < question.options.length ? serverIndex : null;
  }
  final local = question.originalOptionIndexes.indexOf(serverIndex);
  return local >= 0 ? local : null;
}

/// The local question a server review row (1-based [position] in the
/// stored list) belongs to. Malformed questions are filtered locally,
/// so position-1 is not the local page whenever one was dropped;
/// painting that row on the wrong question flipped verdicts. Falls
/// back to position-1 only when no question carries a server index.
int? reviewLocalQuestionIndex(
  List<QuizQuestionModel> questions,
  int position,
) {
  final serverIndex = position - 1;
  if (serverIndex < 0) return null;
  var anyServerIndex = false;
  for (var i = 0; i < questions.length; i++) {
    final claim = questions[i].serverIndex;
    if (claim == null) continue;
    anyServerIndex = true;
    if (claim == serverIndex) return i;
  }
  if (anyServerIndex) return null;
  return serverIndex < questions.length ? serverIndex : null;
}

/// The tapped option position, validated against the options actually
/// on screen. A recorded index that no longer points at the recorded
/// answer (stale state, shrunk options) falls back to a text lookup
/// instead of highlighting a stranger or crashing a tile.
int resolveSelectedOptionIndex(
  List<String> options,
  String? answer,
  int? recordedIndex,
) {
  if (answer == null) return -1;
  if (recordedIndex != null &&
      recordedIndex >= 0 &&
      recordedIndex < options.length &&
      options[recordedIndex] == answer) {
    return recordedIndex;
  }
  return options.indexOf(answer);
}

/// A page/card index kept inside the paper that exists. A shrunk quiz
/// (or a stale page from a previous paper) must render the last
/// question, not throw a RangeError mid-solve.
int clampSolvePage(int page, int total) {
  if (total <= 0) return 0;
  if (page < 0) return 0;
  return page >= total ? total - 1 : page;
}

/// Whether «التالي»/«إنهاء وحفظ» may leave this question. A multiple-choice
/// pick is required, but a blank essay is a real submission state (the
/// review already reports it as unanswered, not pending): requiring text
/// trapped an untimed paper whose last question was an essay the learner
/// chose to leave blank, with no submit door at all.
bool canAdvancePastQuestion({required bool isEssay, required String? answer}) =>
    isEssay || (answer != null && answer.trim().isNotEmpty);

/// How this paper's essays are graded, as an adverb for the copy that
/// promises it. The payload carries the creator's choice (`manual`/`ai`);
/// telling an AI-graded learner a person will mark it by hand is a lie
/// the solve, card and result copy all used to tell.
String essayGradingAdverb(String essayGradingMode) =>
    essayGradingMode.trim().toLowerCase() == 'ai'
        ? 'بالذكاء الاصطناعي'
        : 'يدويًا';

/// The Arabic cause a transport failure can honestly name, or null when
/// the error is not one of those: a dropped connection and a slow
/// server ask different things of the learner, and neither is the
/// generic «تعذر» line.
String? solveTransportFailureNote(Object error) => error is SocketException
    ? 'مفيش اتصال بالخادم'
    : error is TimeoutException
        ? 'الخادم اتأخر في الرد'
        : null;

/// What a failed per-question check keeps for its banner. The server's
/// stable refusal code rides on the exception, not in its Arabic
/// message, so reading `error.toString()` alone lost the two codes
/// the banner words precisely; a session refusal keeps its own Arabic
/// cause instead of collapsing into the generic line.
String checkFailureReasonText(Object error) {
  if (error is MobileSessionException) {
    final code = error.code?.trim() ?? '';
    if (code == 'answer_key_unavailable' ||
        code == 'check_budget_exhausted') {
      return code;
    }
    if (error.message.trim().isNotEmpty) return error.message.trim();
  }
  return solveTransportFailureNote(error) ?? '';
}

class QuizSolveScreen extends StatefulWidget {
  const QuizSolveScreen({
    super.key,
      required this.repository,
      required this.quizId,
    this.challenge = false,
  });

  final QuizSpaceRepository repository;
  final String quizId;

  /// Opened from a `?challenge=true` share link: the solve is framed as
  /// a friend's challenge and the result offers the share-back door.
  final bool challenge;

  @override
  State<QuizSolveScreen> createState() => _QuizSolveScreenState();
}

class _QuizSolveScreenState extends State<QuizSolveScreen>
    with WidgetsBindingObserver {
  QuizDetailModel? _quiz;
  List<String?> _answers = const [];

  /// The option position actually tapped per page. Answers travel as
  /// text, but two options can carry the same text: deriving the pick
  /// back with indexOf then highlights (and checks) the first twin
  /// instead of the one the learner pressed.
  final Map<int, int> _selectedIndexes = <int, int>{};
  Object? _error;
  bool _loading = true;
  bool _submitting = false;

  /// The clock ran out. From here answers are frozen as they stand:
  /// if the automatic submit fails, the only move left is retrying
  /// the submit, never answering past the limit.
  bool _timeExpired = false;

  /// Questions the server says are essays, so the review can say «في انتظار
  /// التصحيح» instead of leaving them looking unanswered.
  final Set<int> _essayQuestions = <int>{};
  int _page = 0;
  Map<String, dynamic>? _result;
  Timer? _ticker;
  int _remainingSeconds = 0;

  /// The wall-clock moment the paper closes. The countdown is derived
  /// from this deadline, never counted tick by tick: Android suspends
  /// timers while the app sits in the background, and a tick counter
  /// would hand that background time back as free solving time.
  DateTime? _deadline;

  /// Ticks left, counted alongside the deadline: whichever runs out
  /// first closes the paper. The deadline catches background time the
  /// ticker never saw; the tick count keeps the clock honest when the
  /// wall clock itself is what moved.
  int _ticksLeft = 0;

  /// The attempt stored but its written answers did not
  /// (`essays_stored == false`): the result screen keeps a resubmit
  /// door open, reusing [_attemptKey] so nothing double-counts.
  bool _essaysNotStored = false;

  /// One exit dialog at a time: the «خروج» button and the system back
  /// both land in [_confirmExit], and a double tap stacked two dialogs.
  bool _exitDialogOpen = false;
  // One key per solve attempt. A retry of this attempt reuses it, so a save that
  // landed on the server but timed out here returns the stored completion
  // instead of writing a second one and paying the points twice.
  String _attemptKey = newQuizAttemptKey();

  /// Bumped whenever the screen is re-pointed at another quiz, so a
  /// load/check/submit still in flight for the old paper cannot land
  /// its verdicts or result on the new one.
  int _generation = 0;
  // The server's verdict per question page. The key is not in the payload, so
  // right and wrong come from check_answer, one question at a time.
  final Map<int, bool> _verdicts = <int, bool>{};
  // The reveal that comes back with a verdict: the right option's position,
  // its text and the explanation, for the question just answered. Held per
  // page so a wrong pick can show the right one at once, without a second
  // load, and so the review keeps it after the sheet moves on.
  final Map<int, QuizAnswerCheck> _reveals = <int, QuizAnswerCheck>{};
  final Set<int> _checking = <int>{};
  // لحظة ما المستخدم اختار، لكل سؤال. كوزمو بيوقف عليها، والتحليل بياخد
  // وقته منها — توقيت حقيقي مش عدد فريمات.
  final Map<int, DateTime> _pickedAt = <int, DateTime>{};
  // Questions whose verdict never arrived. The answer stays frozen and the
  // screen says it could not check, with a retry, instead of leaving the learner
  // looking at "your answer was recorded" with no right or wrong.
  final Set<int> _checkFailed = <int>{};
  final Map<int, String> _checkFailureReasons = <int, String>{};

  /// The server review's own rows by question index, kept from the
  /// post-submit read: the correct answer in each row is what the review's
  /// «اشرح لي الإجابة» sends to the worker. It only exists after the attempt
  /// is stored, so no key can leak into the solving screen.
  final Map<int, QuizReviewItem> _reviewItems = <int, QuizReviewItem>{};

  /// This account's like/dislike per question id, for the review cards.
  Map<String, String> _ratings = const {};

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _load();
  }

  @override
  void didUpdateWidget(covariant QuizSolveScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.quizId == widget.quizId) return;
    // Re-pointed at another paper: nothing from the old attempt — answers,
    // verdicts, clock, result, or its attempt key — may carry over.
    _generation++;
    _ticker?.cancel();
    _quiz = null;
    _answers = const [];
    _selectedIndexes.clear();
    _error = null;
    _loading = true;
    _submitting = false;
    _timeExpired = false;
    _essayQuestions.clear();
    _page = 0;
    _result = null;
    _remainingSeconds = 0;
    _deadline = null;
    _ticksLeft = 0;
    _essaysNotStored = false;
    _attemptKey = newQuizAttemptKey();
    _verdicts.clear();
    _reveals.clear();
    _checking.clear();
    _pickedAt.clear();
    _checkFailed.clear();
    _checkFailureReasons.clear();
    _reviewItems.clear();
    _ratings = const {};
    _load();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _ticker?.cancel();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // Back from the background: the ticker may have been suspended the
    // whole time, so settle the clock against the deadline at once —
    // including expiring (and auto-submitting) if it passed out there.
    if (state == AppLifecycleState.resumed) _syncClock();
  }

  Future<void> _load() async {
    final generation = _generation;
    try {
      final loaded = await widget.repository.loadQuizDetails(widget.quizId);
      if (!mounted || generation != _generation) return;
      // One id for every door of this attempt (see [effectiveQuizId]).
      final quizId = effectiveQuizId(widget.quizId, loaded.id);
      final quiz = quizId == loaded.id
          ? loaded
          : QuizDetailModel(
              id: quizId,
              title: loaded.title,
              description: loaded.description,
              questions: loaded.questions,
              category: loaded.category,
              timeLimit: loaded.timeLimit,
              creatorName: loaded.creatorName,
              totalPlays: loaded.totalPlays,
              averageRating: loaded.averageRating,
              coverUrl: loaded.coverUrl,
              essayGradingMode: loaded.essayGradingMode,
            );
      setState(() {
        _quiz = quiz;
        _answers = List<String?>.filled(quiz.questions.length, null);
        _loading = false;
        _remainingSeconds = quizTimeLimitSeconds(quiz.timeLimit);
        // Which questions are written answers is the payload's own knowledge and
        // the person just typed them here. It is settled now, so the review says
        // «في انتظار التصحيح» even when the review read never answers.
        _essayQuestions
          ..clear()
          ..addAll(<int>{
            for (var index = 0; index < quiz.questions.length; index++)
              if (quiz.questions[index].isEssay) index,
          });
      });
      // An empty paper has nothing to time out or prime: starting the
      // clock here auto-submitted an empty attempt at the limit.
      if (quiz.questions.isNotEmpty) {
        _startTimer();
        // The paper is open, so the server warms its answer sheet once for
        // the whole set: the first tap is a cache hit and the next member
        // to open this paper finds it ready. Best effort — a failure
        // changes nothing. Daily papers stay server-only, unprimed.
        if (!isDailyQuizId(quiz.id)) {
          unawaited(widget.repository.primeAnswers(quiz.id));
        }
      }
    } catch (error) {
      if (mounted && generation == _generation) {
        setState(() {
          _error = error;
          _loading = false;
        });
      }
    }
  }

  void _startTimer() {
    _ticker?.cancel();
    if (_remainingSeconds <= 0) {
      _deadline = null;
      return;
    }
    _deadline = DateTime.now().add(Duration(seconds: _remainingSeconds));
    _ticksLeft = _remainingSeconds;
    _ticker = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (!mounted) {
        timer.cancel();
        return;
      }
      if (_ticksLeft > 0) _ticksLeft--;
      _syncClock();
    });
  }

  /// Recomputes the remaining time from the deadline. Called every tick,
  /// on resume, and before any answer is accepted, so time spent in the
  /// background counts against the paper exactly like foreground time.
  void _syncClock() {
    final deadline = _deadline;
    if (deadline == null || _timeExpired || _result != null) return;
    final left = deadline.difference(DateTime.now());
    if (left <= Duration.zero || _ticksLeft <= 0) {
      _expire();
      return;
    }
    // Round up: 0:01 stays on the ring until the deadline itself, so the
    // display never reads zero while an answer is still accepted.
    final deadlineSeconds = (left.inMilliseconds + 999) ~/ 1000;
    final seconds =
        deadlineSeconds < _ticksLeft ? deadlineSeconds : _ticksLeft;
    if (mounted && seconds != _remainingSeconds) {
      setState(() => _remainingSeconds = seconds);
    }
  }

  void _expire() {
    if (_timeExpired) return;
    _ticker?.cancel();
    if (mounted) {
      setState(() {
        _remainingSeconds = 0;
        _timeExpired = true;
      });
    } else {
      _remainingSeconds = 0;
      _timeExpired = true;
    }
    _submit();
  }

  void _selectAnswer(String answer, [int? tappedIndex]) {
    // One tap commits the answer and freezes that question, the way the site
    // behaves: the choice is fixed, the feedback is fixed with it, and a later
    // tap cannot change either. Daily quizzes are the exception on the site and
    // are handled where the option colours are drawn.
    _syncClock();
    if (_timeExpired || _submitting || _result != null) return;
    final quiz = _quiz;
    if (quiz == null ||
        _page < 0 ||
        _page >= _answers.length ||
        _page >= quiz.questions.length) {
      return;
    }
    if (_answers[_page] != null) return;
    final question = quiz.questions[_page];
    if (question.isEssay) return;
    // The tapped position wins over a text lookup: duplicate option
    // texts would otherwise check and highlight the first twin.
    final selectedIndex = tappedIndex != null &&
            tappedIndex >= 0 &&
            tappedIndex < question.options.length &&
            question.options[tappedIndex] == answer
        ? tappedIndex
        : question.options.indexOf(answer);
    // An answer that is not one of this question's options (a stale tile
    // from a previous paper) is not recorded: freezing it would send a
    // stranger's text to the server as this question's answer.
    if (selectedIndex < 0) return;
    // Daily papers are never checked per-question: the key stays private
    // until the server verifies the submission, and asking check_answer
    // would spend the check budget to learn what must stay hidden.
    final willCheck = !isDailyQuizId(quiz.id) &&
        !_checking.contains(_page);
    _pickedAt[_page] = DateTime.now();
    // The pick and the «جارٍ التحقق» mark land in one setState: two
    // back-to-back rebuilds of the whole solve screen per tap bought
    // nothing — no frame is drawn between them either way.
    setState(() {
      _answers[_page] = answer;
      if (selectedIndex >= 0) _selectedIndexes[_page] = selectedIndex;
      if (willCheck) {
        _checking.add(_page);
        _checkFailed.remove(_page);
        _checkFailureReasons.remove(_page);
      }
    });
    if (!willCheck) return;
    _checkAnswer(_page, selectedIndex, checkingMarked: true);
  }

  /// Asks the server whether one committed answer is right. A refusal or a
  /// failure leaves the question unmarked rather than guessing, and the stored
  /// attempt still scores on the server.
  Future<void> _checkAnswer(
    int page,
    int selectedIndex, {
    bool checkingMarked = false,
  }) async {
    final generation = _generation;
    // A fresh pick marks itself checking inside the selection
    // setState; a retry arrives unmarked and marks itself here.
    if (!checkingMarked) {
    if (_checking.contains(page)) return;
    setState(() {
      _checking.add(page);
      _checkFailed.remove(page);
      _checkFailureReasons.remove(page);
    });
    }
    var answered = false;
    try {
      final quiz = _quiz;
      final question = quiz != null && page >= 0 && page < quiz.questions.length
          ? quiz.questions[page]
          : null;
      final claimedIndex = question?.serverIndex;
      final claimedOption = question?.serverOptionIndex(selectedIndex);
      final check = await widget.repository.checkAnswer(
        // The effective id every other door uses: the raw request id
        // could name a different (or no) paper than the one loaded.
        quizId: quiz?.id ?? widget.quizId.trim(),
        // Server positions: a filtered-out malformed question or a
        // compacted blank option shifts local pages/options, and the
        // server must be asked about the row it actually stored. A
        // malformed claim (negative/absurd) falls back to the local
        // position instead of asking the server about row -1.
        questionIndex:
            claimedIndex != null && claimedIndex >= 0 && claimedIndex < 100000
                ? claimedIndex
                : page,
        selectedIndex:
            claimedOption != null && claimedOption >= 0 && claimedOption < 100000
                ? claimedOption
                : selectedIndex,
      );
      if (generation != _generation) return;
      if (check != null) {
        answered = true;
        if (mounted) {
          setState(() {
            _verdicts[page] = check.correct;
            if (check.hasReveal) {
              // The reveal index counts server option positions; the
              // screen paints local (compacted) positions.
              _reveals[page] = QuizAnswerCheck(
                correct: check.correct,
                correctIndex: question == null
                    ? null
                    : localOptionIndexForServer(
                        question,
                        check.correctIndex,
                      ),
                correctAnswer: check.correctAnswer,
                explanation: check.explanation,
              );
            }
          });
        }
      }
    } catch (error) {
      // A refusal or a failure is not a verdict. Keep the real cause so
      // the banner can name it instead of a generic failure — but only
      // on the paper that asked: a late failure from the previous
      // quiz must not word this one's banner.
      if (generation == _generation) {
        _checkFailureReasons[page] = checkFailureReasonText(error);
      }
    } finally {
      if (mounted && generation == _generation) {
        setState(() {
          _checking.remove(page);
          if (!answered) _checkFailed.add(page);
        });
      }
    }
  }

  /// Asks again for a verdict on an answer that was committed but never marked.
  Future<void> _retryCheck(int page) async {
    if (_submitting || _result != null) return;
    final quiz = _quiz;
    if (quiz == null || isDailyQuizId(quiz.id)) return;
    if (page < 0 || page >= quiz.questions.length) return;
    final question = quiz.questions[page];
    final answer = page < _answers.length ? _answers[page] : null;
    if (answer == null) return;
    final selectedIndex = resolveSelectedOptionIndex(
      question.options,
      answer,
      _selectedIndexes[page],
    );
    if (selectedIndex < 0) return;
    await _checkAnswer(page, selectedIndex);
  }

  Future<void> _next() async {
    final quiz = _quiz;
    if (quiz == null || quiz.questions.isEmpty || _submitting) return;
    if (_page < 0 || _page >= quiz.questions.length) {
      _page = clampSolvePage(_page, quiz.questions.length);
    }
    _syncClock();
    // Time is out and the automatic submit did not land: this button
    // is the retry, from whichever page the clock stopped on — an
    // unanswered page must not trap the attempt with no way to save.
    if (_timeExpired) {
      await _submit();
      return;
    }
    if (!canAdvancePastQuestion(
      isEssay: quiz.questions[_page].isEssay,
      answer: _page < _answers.length ? _answers[_page] : null,
    )) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('اختار إجابة الأول عشان تكمل.')),
      );
      return;
    }
    if (_page < quiz.questions.length - 1) {
      setState(() => _page += 1);
      return;
    }
    await _submit();
  }

  void _previous() {
    final quiz = _quiz;
    if (quiz == null || quiz.questions.isEmpty) return;
    final page = clampSolvePage(_page, quiz.questions.length);
    if (page <= 0) return;
    setState(() => _page = page - 1);
  }

  void _answerEssay(int page, String text) {
    _syncClock();
    if (_timeExpired || _submitting || _result != null) return;
    if (page < 0 || page >= _answers.length) return;
    // A stale essay field must not overwrite a committed MCQ pick.
    final quiz = _quiz;
    if (quiz == null ||
        page >= quiz.questions.length ||
        !quiz.questions[page].isEssay) {
      return;
    }
    final wasAnswered = _answers[page] != null;
    // The text itself is always recorded — submit, next, a tab switch
    // and the timer all read it from here — but nothing on screen
    // depends on its content: the status line and the companion only
    // read answered-or-not, and progress counts pages, not answers.
    // So only the empty<->nonempty crossing rebuilds; typing into an
    // already-answered essay no longer rebuilds the whole screen (and
    // the companion with it) on every keystroke.
    _answers[page] = text.trim().isEmpty ? null : text;
    if ((_answers[page] != null) != wasAnswered && mounted) {
      setState(() {});
    }
  }

  /// The written answers on this attempt, keyed by question position, taken from
  /// the questions the server calls essays.
  Map<int, String> _essayAnswers() {
    final quiz = _quiz;
    if (quiz == null) return const {};
    final positions = resolvedServerPositions([
      for (final question in quiz.questions) question.serverIndex,
    ]);
    final essays = <int, String>{};
    for (var index = 0;
        index < quiz.questions.length && index < _answers.length;
        index++) {
      if (!quiz.questions[index].isEssay) continue;
      final written = (_answers[index] ?? '').trim();
      if (written.isNotEmpty) {
        essays[positions[index]] = written;
      }
    }
    return essays;
  }

  Future<void> _submit() async {
    final quiz = _quiz;
    if (quiz == null || quiz.questions.isEmpty || _submitting || !mounted) {
      return;
    }
    final generation = _generation;
    setState(() => _submitting = true);
    try {
      // Answers in server positions: filtered-out malformed questions
      // keep their slot as null so every later answer stays on its row.
      final alignedAnswers = <String?>[
        for (var i = 0; i < quiz.questions.length; i++)
          i < _answers.length ? _answers[i] : null,
      ];
      final positions = resolvedServerPositions([
        for (final question in quiz.questions) question.serverIndex,
      ]);
      var serverLength = quiz.questions.length;
      for (final position in positions) {
        if (position + 1 > serverLength) serverLength = position + 1;
      }
      final serverAnswers = List<String?>.filled(serverLength, null);
      for (var i = 0; i < quiz.questions.length; i++) {
        serverAnswers[positions[i]] = alignedAnswers[i];
      }
      final result = await widget.repository.submitQuizAttempt(
        quizId: quiz.id,
        answers: serverAnswers,
        clientAttemptKey: _attemptKey,
        essayAnswers: _essayAnswers(),
      );
      if (!mounted || generation != _generation) return;
      _ticker?.cancel();
      setState(() {
        _result = result;
        _submitting = false;
        // A queued offline attempt carries its essay answers in the
        // outbox with it, so only a stored attempt that reports the
        // essays missing keeps the resubmit door open — and only when
        // something was actually written.
        _essaysNotStored = !quizResultFlag(result['queued_offline']) &&
            quizResultFlagIsFalse(result['essays_stored']) &&
            _essayAnswers().isNotEmpty;
      });
      if (quizResultFlag(result['queued_offline'])) {
        // Solved with no connection: the score above is the phone's
        // provisional count from the entered quiz's pack, and the
        // attempt itself syncs (and is graded by the server) when the
        // internet returns. The review read would only fail offline.
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'حليت بدون إنترنت. نتيجتك محفوظة على الجهاز وهتتزامن أول ما الاتصال يرجع.',
            ),
          ),
        );
        return;
      }
      if (_essaysNotStored) {
        // The attempt landed, the written answers did not. Say so instead of
        // showing a review that looks like the student wrote nothing, and
        // point at the resubmit door the result screen now keeps open.
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'المحاولة اتحفظت، بس الإجابة المقالية مش متسجلة. دوس «ابعت الإجابة المقالية تاني» تحت النتيجة.',
            ),
          ),
        );
      }
      await _loadReview(quiz, generation: generation);
      // Ratings fail soft: the review stands without them.
      try {
        final ratings = await widget.repository.loadMyQuestionRatings(
          quizId: quiz.id,
        );
        if (mounted && generation == _generation) {
          setState(() => _ratings = ratings);
        }
      } catch (_) {}
    } catch (error) {
      if (!mounted || generation != _generation) return;
      setState(() => _submitting = false);
      // A failed essay resubmit stands on the result screen, where
      // there is no «إنهاء وحفظ» button to name: point at the door
      // that is actually on screen.
      final resubmitting = _result != null;
      final retryDoor =
          resubmitting ? '«ابعت الإجابة المقالية تاني»' : 'إنهاء وحفظ';
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            error is MobileSessionException
                ? error.message
                : error is TimeoutException
                    ? 'الخادم اتأخر في الرد وحفظ المحاولة ما اتأكدش. دوس $retryDoor تاني، نفس المحاولة مش هتتحسب مرتين.'
                    : error is SocketException
                        ? 'مفيش اتصال بالخادم. إجاباتك لسه هنا، وصّل النت ودوس $retryDoor تاني.'
                        : 'تعذر حفظ المحاولة. إجاباتك لسه هنا، حاول مرة أخرى.',
          ),
        ),
      );
    }
  }

  /// The site's own review of the attempt that was just stored. It carries the
  /// key for every question, so the review is scored against the server rather
  /// than against a payload the phone no longer gets one from. A question the
  /// review cannot settle stays unknown: it is never turned into "wrong".
  Future<void> _loadReview(QuizDetailModel quiz, {int? generation}) async {
    // The quiz payload already says which questions are essays, and the person
    // just typed those answers on this device. Knowing that must not depend on a
    // server row existing, or on the review read succeeding: an essay whose
    // answer could not be stored is still an essay waiting for a person, never a
    // question with no key. So it is applied before the read, not inside it.
    final deviceEssays = <int>{
      for (var index = 0; index < quiz.questions.length; index++)
        if (quiz.questions[index].isEssay) index,
    };
    if (mounted && deviceEssays.isNotEmpty) {
      setState(() {
        _essayQuestions
          ..clear()
          ..addAll(deviceEssays);
      });
    }
    try {
      final review = await widget.repository.loadQuizReview(quiz.id);
      if (!mounted || (generation != null && generation != _generation)) {
        return;
      }
      final verdicts = <int, bool>{..._verdicts};
      final reveals = <int, QuizAnswerCheck>{..._reveals};
      final essays = <int>{...deviceEssays};
      final items = <int, QuizReviewItem>{};
      for (final item in review.items) {
        // Review rows speak server positions; the screen paints local
        // pages. Mapping position-1 straight onto the page put the
        // verdict/reveal on the wrong question whenever a malformed
        // question had been filtered out before it.
        final index = reviewLocalQuestionIndex(quiz.questions, item.position);
        if (index == null || items.containsKey(index)) continue;
        items[index] = item;
        if (item.isEssay) {
          essays.add(index);
          continue;
        }
        final key = item.keyIndex;
        if (key == null) continue;
        final chosen = index < _answers.length ? _answers[index] : null;
        // An unanswered question still earns its reveal in the review:
        // the attempt is stored, so withholding the right answer only
        // punishes the learner who ran out of time. Only the verdict
        // needs a pick.
        final chosenIndex = resolveSelectedOptionIndex(
          quiz.questions[index].options,
          chosen,
          _selectedIndexes[index],
        );
        // Judge in server option space: the key counts stored options
        // (blank ones included), the pick counts compacted ones.
        final chosenServerIndex = chosenIndex < 0
            ? -1
            : quiz.questions[index].serverOptionIndex(chosenIndex);
        if (chosenIndex >= 0) verdicts[index] = chosenServerIndex == key;
        // The review carries the same reveal the check does; keeping it here
        // means a question answered before a check could land still shows its
        // right answer and explanation in the report.
        final earlier = reveals[index];
        reveals[index] = QuizAnswerCheck(
          correct: chosenServerIndex == key,
          correctIndex:
              localOptionIndexForServer(quiz.questions[index], key),
          correctAnswer: item.correctAnswer.isNotEmpty
              ? item.correctAnswer
              : (earlier?.correctAnswer ?? ''),
          explanation: item.explanation.isNotEmpty
              ? item.explanation
              : (earlier?.explanation ?? ''),
        );
      }
      setState(() {
        _verdicts
          ..clear()
          ..addAll(verdicts);
        _reveals
          ..clear()
          ..addAll(reveals);
        _essayQuestions
          ..clear()
          ..addAll(essays);
        _reviewItems
          ..clear()
          ..addAll(items);
      });
    } catch (_) {
      // No review: the verdicts from the checks stand, and anything they never
      // settled is shown as unknown rather than as a wrong answer.
    }
  }

  bool get _hasUnsavedAnswers =>
      _result == null && _answers.any((answer) => answer != null);

  /// Leaving mid-attempt throws the answers away — there is no resume
  /// draft — so a stray tap on «خروج» or the system back asks first
  /// once anything is answered. An untouched paper exits silently.
  Future<void> _confirmExit() async {
    if (_exitDialogOpen) return;
    final generation = _generation;
    if (_submitting) {
      // Leaving mid-save would claim the answers were thrown away while
      // the attempt is in fact landing on the server.
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('المحاولة بتتحفظ دلوقتي، استنى لحظة.')),
      );
      return;
    }
    if (!_hasUnsavedAnswers) {
      Navigator.of(context).pop();
      return;
    }
    _exitDialogOpen = true;
    final bool? leave;
    try {
      leave = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('تخرج من الاختبار؟'),
        content: const Text(
          'إجاباتك لسه ما اتحفظتش، ولو خرجت دلوقتي هتضيع وهتبدأ من الأول.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('كمّل الحل'),
          ),
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('اخرج وامسح إجاباتي'),
          ),
        ],
      ),
      );
    } finally {
      _exitDialogOpen = false;
    }
    // The clock may have expired (and auto-submitted) while the dialog
    // stood open; then there is a result to show, not a paper to drop.
    if (leave == true &&
        mounted &&
        generation == _generation &&
        !_submitting &&
        _result == null) {
      Navigator.of(context).pop();
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    if (_loading) {
      return Scaffold(
        backgroundColor: t.paper,
        appBar: AppBar(
            backgroundColor: t.paperRaised,
          title: const Text('جارٍ فتح الاختبار'),
        ),
        body: QsPaper(
          child: const Padding(
            padding: EdgeInsets.all(QsSpace.page),
            child: SingleChildScrollView(
              child: QsPageSkeleton(label: 'بنجهّز الأسئلة…'),
            ),
          ),
        ),
      );
    }
    if (_error != null || _quiz == null) {
      return Scaffold(
        backgroundColor: t.paper,
        appBar: AppBar(backgroundColor: t.paperRaised),
        body: QsPaper(
          child: Padding(
            padding: const EdgeInsets.all(QsSpace.page),
            child: Center(
              child: QsErrorState(
                title: 'تعذر فتح الاختبار',
                // The real cause, not a blanket «no internet»: a deleted
                // quiz or an expired session reads differently and the
                // member's next move differs with it.
                body: _error is MobileSessionException
                    ? (_error as MobileSessionException).message
                    : solveTransportFailureNote(_error!) != null
                        ? '${solveTransportFailureNote(_error!)}. وصّل النت وجرّب تفتح الاختبار تاني، إجاباتك مش هتضيع لأنك لسه ما بدأتش.'
                        : 'تعذر فتح الاختبار دلوقتي. جرّب تفتحه تاني، ولو المشكلة فضلت موجودة اختار اختبارًا تاني.',
                onRetry: () {
                  // A double tap before the rebuild started two loads;
                  // the second reset the clock the first had started.
                  if (_loading) return;
                  setState(() {
                    _loading = true;
                    _error = null;
                  });
                  _load();
                },
              ),
            ),
          ),
        ),
      );
    }

    final quiz = _quiz!;
    if (_result != null) {
      return PopScope(
        // Back during an essay resubmit must not walk away from a save
        // that is still landing (the solve screen's PopScope is gone
        // once the result replaces it).
        canPop: !_submitting,
        onPopInvokedWithResult: (didPop, _) {
          if (!didPop) _confirmExit();
        },
        child: QuizResultView(
        quiz: quiz,
        answers: _answers,
        selectedIndexes: _selectedIndexes,
        verdicts: _verdicts,
        reveals: _reveals,
        essayQuestions: _essayQuestions,
        result: _result!,
        correctAnswers: {
          for (final entry in _reviewItems.entries)
            if (entry.value.correctAnswer.isNotEmpty)
              entry.key: entry.value.correctAnswer,
        },
        ratings: _ratings,
        onRateQuestion: (questionId, rating) async {
          final generation = _generation;
          await widget.repository.rateQuestion(
            quizId: quiz.id,
            questionId: questionId,
            rating: rating,
          );
          if (mounted && generation == _generation) {
            setState(() => _ratings = {..._ratings, questionId: rating});
          }
        },
        onOpenErrorBank: () => Navigator.of(context).push(
          QsRoute(
          builder: (_) => ErrorBankScreen(repository: widget.repository),
          ),
        ),
        challenge: widget.challenge,
        essaysNotStored: _essaysNotStored,
        resubmitting: _submitting,
        // Same attempt, same key: the server returns the stored
        // completion and stores the written answers with it instead
        // of writing a second attempt.
        onResubmitEssays: _submit,
        onExit: () {
          if (_submitting) {
            _confirmExit();
            return;
          }
          Navigator.of(context).pop();
        },
        ),
      );
    }
    if (quiz.questions.isEmpty) {
      return Scaffold(
        backgroundColor: t.paper,
        appBar: AppBar(backgroundColor: t.paperRaised),
        body: QsPaper(
          child: const Padding(
            padding: EdgeInsets.all(QsSpace.page),
            child: Center(
              child: QsEmptyState(
                icon: Icons.description_outlined,
                title: 'الاختبار لا يحتوي أسئلة صالحة',
                body: 'ارجع واختار اختبارًا تاني من الاستكشاف.',
              ),
            ),
          ),
        ),
      );
    }

    return PopScope(
      canPop: !_hasUnsavedAnswers && !_submitting,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _confirmExit();
      },
      child: QuizSolveView(
        challenge: widget.challenge,
        quiz: quiz,
        page: _page,
        answers: _answers,
        selectedIndexes: _selectedIndexes,
        verdicts: _verdicts,
        reveals: _reveals,
        checking: _checking,
        failedChecks: _checkFailed,
        checkFailureReasons: _checkFailureReasons,
        pickedAt: _pickedAt,
        remainingSeconds: _remainingSeconds,
        submitting: _submitting,
        timeExpired: _timeExpired,
        onSelect: (answer) => _selectAnswer(answer),
        onSelectOption: _selectAnswer,
        onEssayChanged: _answerEssay,
        onNext: _next,
        onPrevious: _previous,
        onRetryCheck: _retryCheck,
        onExit: _confirmExit,
      ),
    );
  }
}

/// Pure solver UI so the layout can be rendered and compared without network.
///
/// Owns only presentation state: which tab («حل» or «كروت») is showing and,
/// in cards mode, which card is up and whether it is flipped. Answers,
/// verdicts, page and clock all arrive from the screen and are never
/// mutated here, so studying cannot change a score.
class QuizSolveView extends StatefulWidget {
  const QuizSolveView({
    super.key,
    required this.quiz,
    required this.page,
    required this.answers,
    this.selectedIndexes = const <int, int>{},
    required this.verdicts,
    this.reveals = const <int, QuizAnswerCheck>{},
    required this.checking,
    this.failedChecks = const <int>{},
    this.checkFailureReasons = const <int, String>{},
    this.pickedAt = const <int, DateTime>{},
    required this.remainingSeconds,
    required this.onSelect,
    this.onSelectOption,
    this.onEssayChanged,
    required this.onNext,
    required this.onPrevious,
    required this.onExit,
    this.onRetryCheck,
    this.submitting = false,
    this.timeExpired = false,
    this.challenge = false,
  });

  /// A friend's challenge link brought the member here; the banner
  /// under the publisher bar says so before the first question.
  final bool challenge;

  final QuizDetailModel quiz;
  final int page;
  final List<String?> answers;

  /// Tapped option position per page, so duplicate option texts
  /// highlight the tile that was actually pressed.
  final Map<int, int> selectedIndexes;

  /// Server verdict per question page; empty until check_answer answers.
  final Map<int, bool> verdicts;

  /// What the server sent with each verdict: the right option's position, its
  /// text and the explanation. Empty for a page whose check carried none, and
  /// never filled from the payload — the key stays the server's.
  final Map<int, QuizAnswerCheck> reveals;
  final Set<int> checking;

  /// Questions where the verdict never arrived, so the screen can say so.
  final Set<int> failedChecks;
  final Map<int, String> checkFailureReasons;

  /// When the answer on each question was committed, so the companion can
  /// stop on that instant and hold its analysing beat from real elapsed time.
  final Map<int, DateTime> pickedAt;

  /// Asks the server again for an answer that was committed but never marked.
  final ValueChanged<int>? onRetryCheck;
  final int remainingSeconds;
  final ValueChanged<String> onSelect;

  /// Same pick with its option position. Preferred when present.
  final void Function(String answer, int optionIndex)? onSelectOption;

  /// A written answer, as the player types it. Null in the capture-only views,
  /// where nothing is being answered.
  final void Function(int page, String text)? onEssayChanged;
  final Future<void> Function() onNext;
  final VoidCallback onPrevious;
  final VoidCallback onExit;
  final bool submitting;

  /// Clock at zero: the bottom button is a submit retry from any page.
  final bool timeExpired;

  static const letters = ['أ', 'ب', 'ج', 'د', 'هـ', 'و', 'ز', 'ح'];

  @override
  State<QuizSolveView> createState() => _QuizSolveViewState();
}

class _QuizSolveViewState extends State<QuizSolveView> {
  /// 0 = «حل», 1 = «كروت». The solve tab is the honest default: it is the
  /// mode that records answers, and cards never pretend to.
  int _mode = 0;
  late int _cardIndex = widget.page;
  bool _flipped = false;

  void _setMode(int mode) {
    if (mode == _mode) return;
    setState(() {
      _mode = mode;
      if (mode == 1) {
        // Open the deck at the question being solved, face up.
        _cardIndex = clampSolvePage(
          widget.page,
          widget.quiz.questions.length,
        );
        _flipped = false;
      }
    });
  }

  @override
  void didUpdateWidget(covariant QuizSolveView oldWidget) {
    super.didUpdateWidget(oldWidget);
    // The clock ran out while studying the deck: cards mode hides the
    // bottom bar, so an auto-submit that failed would trap the attempt
    // with no retry door. Land back on «حل», where the bar is the
    // submit retry from any page.
    if (widget.timeExpired && !oldWidget.timeExpired && _mode == 1) {
      _mode = 0;
      _flipped = false;
    }
    if (widget.quiz.id != oldWidget.quiz.id) {
      // A different paper in the same slot starts on «حل», face up.
      _mode = 0;
      _flipped = false;
      _cardIndex = clampSolvePage(widget.page, widget.quiz.questions.length);
    } else {
      _cardIndex = clampSolvePage(_cardIndex, widget.quiz.questions.length);
    }
  }

  void _moveCard(int delta) {
    final next = clampSolvePage(
      _cardIndex + delta,
      widget.quiz.questions.length,
    );
    if (next == _cardIndex) return;
    setState(() {
      _cardIndex = next;
      _flipped = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    final quiz = widget.quiz;
    final total = quiz.questions.length;
    if (total == 0) {
      return Scaffold(
        backgroundColor: t.paper,
        body: QsPaper(
          child: const Padding(
            padding: EdgeInsets.all(QsSpace.page),
            child: Center(
              child: QsEmptyState(
                icon: Icons.description_outlined,
                title: 'الاختبار لا يحتوي أسئلة صالحة',
                body: 'ارجع واختار اختبارًا تاني من الاستكشاف.',
              ),
            ),
          ),
        ),
      );
    }
    final inCards = _mode == 1;
    final shownIndex = clampSolvePage(
      inCards ? _cardIndex : widget.page,
      total,
    );

    return Scaffold(
      backgroundColor: t.paper,
      body: QsPaper(
        child: SafeArea(
          bottom: false,
          child: Column(
            children: [
              Container(
                padding: const EdgeInsets.fromLTRB(
                  QsSpace.page,
                  8,
                  QsSpace.page,
                  8,
                ),
                decoration: BoxDecoration(
                  color: t.paperRaised,
                  border: Border(bottom: BorderSide(color: t.lineStrong)),
                ),
                child: Row(
                  children: [
                    QsPressable(
                      borderRadius: QsRadius.chip,
                      onTap: widget.onExit,
                      semanticLabel: 'خروج',
                      child: Container(
                        height: 44,
                        padding: const EdgeInsets.symmetric(horizontal: 14),
                        decoration: BoxDecoration(
                          color: t.paperDeep,
                          borderRadius: BorderRadius.circular(QsRadius.chip),
                          border: Border.all(color: t.lineStrong),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(Icons.logout_rounded, size: 16, color: t.ink),
                            const SizedBox(width: 6),
                            Text(
                              'خروج',
                                style: QsType.micro(t).copyWith(
                                    color: t.ink,
                                    fontSize: 12.5,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(width: QsSpace.sm),
                    Expanded(
                      child: Align(
                        alignment: AlignmentDirectional.centerEnd,
                        child: QsPill(
                          label:
                              'الناشر: ${qsIsolate(quiz.creatorName.isEmpty ? 'Quiz Space' : quiz.creatorName)}',
                          tone: QsPillTone.neutral,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              if (widget.challenge)
                Padding(
                  padding: const EdgeInsets.fromLTRB(
                    QsSpace.page,
                    QsSpace.md,
                    QsSpace.page,
                    0,
                  ),
                  child: Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(QsSpace.md),
                    decoration: BoxDecoration(
                      color: t.primaryFill.withValues(
                        alpha: t.isDark ? .22 : .14,
                      ),
                      borderRadius: BorderRadius.circular(QsRadius.tile),
                      border: Border.all(color: t.brass),
                    ),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Icon(
                          Icons.sports_kabaddi_rounded,
                          size: 22,
                          color: t.accent,
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(
                            'ده تحدي من صاحبك. حل الاختبار، وفي النتيجة هتلاقي زر يبعت له نتيجتك وتحديه يجيب أعلى منك.',
                            style: QsType.small(t).copyWith(
                              color: t.ink,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              Padding(
                padding: const EdgeInsets.fromLTRB(
                  QsSpace.page,
                  QsSpace.md,
                  QsSpace.page,
                  0,
                ),
                child: Row(
                  children: [
                    Expanded(
                      flex: 3,
                      child: QsSegmentedTabs(
                        labels: const ['حل', 'كروت'],
                        icons: const [
                          Icons.description_outlined,
                          Icons.style_outlined,
                        ],
                        selectedIndex: _mode,
                        onSelect: _setMode,
                      ),
                    ),
                    const SizedBox(width: QsSpace.sm),
                    QsPill(
                      label: qsIsolate('${shownIndex + 1}/$total'),
                      icon: Icons.view_agenda_outlined,
                      tone: QsPillTone.brass,
                    ),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(
                  QsSpace.page,
                  QsSpace.md,
                  QsSpace.page,
                  0,
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            inCards
                                ? 'الكارت ${shownIndex + 1} من $total'
                                : 'السؤال ${shownIndex + 1} من $total',
                            style: QsType.micro(t).copyWith(
                                color: t.ink,
                                fontSize: 12.5,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                        ),
                        if (inCards)
                          Text(
                            'وضع مذاكرة — مش بيتحسب',
                              style: QsType.micro(t).copyWith(
                                  color: t.accent,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                      ],
                    ),
                    const SizedBox(height: 7),
                    QsProgressBar(
                      value: shownIndex + 1,
                      total: total,
                      showLabel: false,
                      height: 8,
                    ),
                  ],
                ),
              ),
              Expanded(
                child: AnimatedSwitcher(
                  duration: qsReduceMotion(context)
                      ? Duration.zero
                      : QsMotion.tabSwitch,
                  switchInCurve: QsMotion.easeEnter,
                  switchOutCurve: QsMotion.easeExit,
                  transitionBuilder: (child, animation) => FadeTransition(
                    opacity: animation,
                    child: SlideTransition(
                      position: Tween<Offset>(
                        begin: const Offset(0, .02),
                        end: Offset.zero,
                      ).animate(animation),
                      child: child,
                    ),
                  ),
                  child: inCards
                      ? _FlashcardsDeck(
                          key: const ValueKey('cards'),
                          quiz: quiz,
                          index: shownIndex,
                          flipped: _flipped,
                          answers: widget.answers,
                          verdicts: widget.verdicts,
                          reveals: widget.reveals,
                          remainingSeconds: widget.remainingSeconds,
                          onFlip: () => setState(() => _flipped = !_flipped),
                          onMove: _moveCard,
                        )
                      : _SolveBody(key: const ValueKey('solve'), view: widget),
                ),
              ),
              // Expired time keeps the bar even in cards mode: it is the
              // submit retry, and hiding it traps a failed auto-submit.
              if (!inCards || widget.timeExpired)
                _SolveBottomBar(view: widget),
            ],
          ),
        ),
      ),
    );
  }
}

/// The «حل» body: timer ring, status, question, lettered options.
class _SolveBody extends StatelessWidget {
  const _SolveBody({super.key, required this.view});

  final QuizSolveView view;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    final quiz = view.quiz;
    final page = clampSolvePage(view.page, quiz.questions.length);
    final question = quiz.questions[page];
    final selected = view.answers.length > page ? view.answers[page] : null;
    final selectedIndex = resolveSelectedOptionIndex(
      question.options,
      selected,
      view.selectedIndexes[page],
    );
    // The site shows right or wrong the moment an answer is committed, in every
    // mode except the daily quiz: there the key stays private until the server
    // has verified the submission, so the pick is highlighted and nothing is
    // revealed. Essays are graded after submit and never reach this path.
    final isDaily = isDailyQuizId(quiz.id);
    final verdict = view.verdicts[page];
    final revealed = selectedIndex >= 0 && !isDaily && verdict != null;
    final pickedRight = verdict == true;
    // The right option the server sent back with the verdict. Only a reveal the
    // server handed over can paint it: the payload carries no key, and a page
    // whose check returned none simply keeps the verdict's colour.
    final reveal = view.reveals[page];
    final rawRevealedIndex = reveal?.correctIndex;
    final revealedIndex = rawRevealedIndex != null &&
            rawRevealedIndex >= 0 &&
            rawRevealedIndex < question.options.length
        ? rawRevealedIndex
        : null;
    final revealText = revealed && verdict == false
        ? (reveal?.correctAnswer ??
            (revealedIndex != null ? question.options[revealedIndex] : ''))
        : '';
    final revealExplanation =
        revealed && verdict == false ? (reveal?.explanation ?? '') : '';
    final checking = view.checking.contains(page);
    final checkFailed = selectedIndex >= 0 &&
        !isDaily &&
        verdict == null &&
        view.failedChecks.contains(page);
    final status = question.isEssay
        ? (selected == null
            ? 'اكتب إجابتك، وهتتصحح ${essayGradingAdverb(quiz.essayGradingMode)}'
            : 'اتسجلت إجابتك، وفي انتظار التصحيح')
        : selected == null
            ? 'بانتظار إجابتك'
            : revealed
                ? (pickedRight ? 'الإجابة صحيحة' : 'الإجابة خاطئة')
                : checking
                    ? 'جارٍ التحقق من إجابتك…'
                    : checkFailed
                        ? ((view.checkFailureReasons[page] ?? '').contains(
                            'answer_key_unavailable',
                          )
                            ? 'السؤال ده ملوش إجابة مسجلة، اختيارك محفوظ وهيتحسب عند التسليم'
                            : (view.checkFailureReasons[page] ?? '').contains(
                                'check_budget_exhausted',
                              )
                                ? 'وصلت لحد التحقق الفوري، اختيارك محفوظ والنتيجة عند التسليم'
                                // The real Arabic cause the check kept
                                // (an expired session, no connection…),
                                // never a raw English exception string.
                                : _arabicScript.hasMatch(
                                    view.checkFailureReasons[page] ?? '',
                                  )
                                    ? '${view.checkFailureReasons[page]} — اختيارك محفوظ وهيتحسب عند التسليم'
                                    : 'تعذر التحقق من الإجابة الآن، اختيارك محفوظ')
                        : 'تم تسجيل إجابتك';
    final statusColor = revealed
        ? (pickedRight ? t.success : t.brick)
        : checkFailed
            ? t.brick
            : t.accent;
    // كوزمو بيعلّق على الإجابة: بيفكّر وقت التحقق، بيسقّف للصح (وبيولّع
    // لو دي تالت إجابة صح ورا بعض)، وبيزعل للغلط، ومستني قبل الاختيار.
    var correctStreak = 0;
    for (var i = page; i >= 0 && view.verdicts[i] == true; i--) {
      correctStreak++;
    }
    // نفس ترتيب الحالات اللي كان الماسكوت بيمشي عليه، بس بقى ليه مراحل:
    // بيشتغل، بيقف على الاختيار، بيحلّل، وبعدين يرد.
    final companionOutcome = checking
        ? QuizCompanionOutcome.pending
        : revealed
            ? (pickedRight
                ? QuizCompanionOutcome.correct
                : QuizCompanionOutcome.wrong)
            : checkFailed
                ? QuizCompanionOutcome.failed
                : selected == null
                    ? QuizCompanionOutcome.none
                    : QuizCompanionOutcome.recorded;

      // The state row (companion, verdict, retry, timer) is pinned above the
      // paper, not inside the card. Inside it, scrolling to the options pushed
      // it off the top: the member lost the timer, the «couldn't verify» line
      // and the «جرّب تاني» button, and a tap where the button was drawn landed
      // on the page behind it. State belongs where it can always be read.
    //
    // The row also stands outside the page AnimatedSwitcher below, and the
    // companion carries no per-page key: keying the whole column by page
    // recreated the companion — video controller and all — on every
    // question change, so the working clip re-initialised (poster flash,
    // decoder churn) per question. Unkeyed here its State survives the
    // change and didUpdateWidget resets the phase from questionKey; only
    // the question card animates between pages.
    return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(
            QsSpace.page,
            QsSpace.md,
            QsSpace.page,
            0,
          ),
            child: Row(
                              crossAxisAlignment: CrossAxisAlignment.center,
                              children: [
                                QuizCompanion(
                                  outcome: companionOutcome,
                                  pickedAt: view.pickedAt[page],
                                  questionKey: page,
                                  pickLabel: selectedIndex >= 0 &&
                                          selectedIndex < QuizSolveView.letters.length
                                      ? QuizSolveView.letters[selectedIndex]
                                      : null,
                                  streak: correctStreak >= 3,
                                  size: MediaQuery.sizeOf(context).width >= 430 ? 104 : 92,
                                ),
                                const SizedBox(width: QsSpace.sm),
                                Expanded(
                                  child: Wrap(
                                    spacing: 6,
                                    runSpacing: 6,
                                    crossAxisAlignment: WrapCrossAlignment.center,
                                    children: [
                                      Text(
                                        status,
                                        style: QsType.micro(t).copyWith(
                                            color: statusColor,
                                            fontSize: 12.5,
                        fontWeight: FontWeight.w800,
                      ),
                                      ),
                                      if (checkFailed)
                                        QsPressable(
                                          borderRadius: QsRadius.chip,
                                          onTap: () => view.onRetryCheck?.call(page),
                                          semanticLabel: 'جرّب تاني',
                                          child: Container(
                          constraints: const BoxConstraints(minHeight: 44),
                          padding: const EdgeInsets.symmetric(horizontal: 12),
                                            alignment: Alignment.center,
                                            decoration: BoxDecoration(
                                              color: t.paperDeep,
                            borderRadius: BorderRadius.circular(QsRadius.chip),
                                              border: Border.all(color: t.lineStrong),
                                            ),
                                            child: Text(
                                              'جرّب تاني',
                                              style: QsType.micro(t).copyWith(
                                                  color: t.ink,
                                                  fontSize: 11.5,
                              fontWeight: FontWeight.w800,
                            ),
                                            ),
                                          ),
                                        ),
                                    ],
                                  ),
                                ),
                                const SizedBox(width: QsSpace.sm),
                                _TimerRing(
                                  remainingSeconds: view.remainingSeconds,
                totalSeconds: quizTimeLimitSeconds(quiz.timeLimit),
                                ),
                              ],
                            ),
          ),
          Expanded(
          child: AnimatedSwitcher(
            duration: qsReduceMotion(context) ? Duration.zero : QsMotion.route,
            switchInCurve: QsMotion.easeEnter,
            switchOutCurve: QsMotion.easeExit,
            transitionBuilder: (child, animation) => FadeTransition(
              opacity: animation,
              child: SlideTransition(
                position: Tween<Offset>(
                  begin: const Offset(0, .03),
                  end: Offset.zero,
                ).animate(animation),
                child: child,
              ),
            ),
            // The card area is a fixed slot: outgoing and incoming
            // pages both fill it instead of shrinking to the taller
            // one's height mid-transition.
            layoutBuilder: (currentChild, previousChildren) => Stack(
              fit: StackFit.expand,
              children: [
                ...previousChildren,
                if (currentChild != null) currentChild,
              ],
            ),
            child: LayoutBuilder(
              key: ValueKey(page),
              builder: (context, viewport) {
              // The card takes the room it has, not just the room its text
              // needs: a short question used to end two thirds down and leave
              // a dead field above the strip, which reads as a page still
              // loading in the middle of a timed question (main, 2026-12-27).
              // A long one still scrolls.
              final slack = viewport.maxHeight - QsSpace.md - QsSpace.lg;
              return SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(
                    QsSpace.page,
                    QsSpace.md,
                    QsSpace.page,
                    QsSpace.lg,
                  ),
        child: ConstrainedBox(
                    constraints: BoxConstraints(
                      minHeight: slack < 0 ? 0 : slack,
                    ),
          child: Hero(
          // Solve-side destination for a Discover card flight; the tag is
          // the quiz's own id, unique per route. From other doors (home,
          // library) there is no source hero and this is a safe no-op.
          tag: 'qs-quiz-card-${quiz.id}',
          child: QsCard(
            padding: const EdgeInsets.all(QsSpace.lg),
            child: IntrinsicHeight(
              child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  question.text,
                  textDirection: quizTextDirection(question.text),
                  textAlign: TextAlign.center,
                                style: QsType.cardTitle(
                                  t,
                                ).copyWith(fontSize: 19, height: 1.5),
                ),
                if (question.imageUrl.trim().isNotEmpty) ...[
                  const SizedBox(height: QsSpace.md),
                  _QuestionImage(imageUrl: question.imageUrl),
                ],
                const SizedBox(height: QsSpace.lg),
                if (question.isEssay)
                  _EssayField(
                    page: page,
                    initialText: page < view.answers.length
                        ? (view.answers[page] ?? '')
                        : '',
                    onChanged: view.onEssayChanged,
                    // After expiry (or while saving) keystrokes would be
                    // discarded by the screen; the field must say so by
                    // refusing them, not by silently eating them.
                    enabled: !view.timeExpired && !view.submitting,
                    essayGradingMode: quiz.essayGradingMode,
                  ),
                // An essay that also carries options (malformed payload)
                // must not draw tappable tiles the screen then refuses.
                if (!question.isEssay)
                  for (var i = 0; i < question.options.length; i++)
                    Padding(
                                  padding: const EdgeInsets.only(
                                    bottom: QsSpace.sm,
                                  ),
                    child: QsShake(
                                    trigger: revealed &&
                                            i == selectedIndex &&
                                            verdict == false
                              ? 'wrong-$page'
                              : null,
                      child: QsPop(
                                      trigger: revealed &&
                                              i == selectedIndex &&
                                              verdict == true
                                ? 'right-$page'
                                : null,
                        child: _OptionTile(
                          letter: i < QuizSolveView.letters.length
                              ? QuizSolveView.letters[i]
                              : '${i + 1}',
                          label: question.options[i],
                          selected: i == selectedIndex,
                                        unverified:
                                            checkFailed && i == selectedIndex,
                          // The right option, from the reveal; and the picked
                          // one when the server said the pick was right (a
                          // check with no reveal still marks its own answer).
                          correct: revealed &&
                                            ((revealedIndex != null &&
                                                    i == revealedIndex) ||
                                                (verdict == true &&
                                                    i == selectedIndex)),
                                        wrong: revealed &&
                                            verdict == false &&
                                            i == selectedIndex,
                          dimmed: revealed &&
                              i != selectedIndex &&
                              i != revealedIndex,
                                        // Frozen paper (expired/saving): tiles refuse
                          // the tap instead of silently eating it.
                          onTap: view.timeExpired || view.submitting
                              ? null
                              : () => view.onSelectOption != null
                                  ? view.onSelectOption!(
                                      question.options[i], i)
                                    : view.onSelect(question.options[i]),
                        ),
                      ),
                    ),
                  ),
                              if (revealText.isNotEmpty ||
                                  revealExplanation.isNotEmpty)
                  Padding(
                                  padding: const EdgeInsets.only(
                                    top: QsSpace.xs,
                                  ),
                    child: _AnswerRevealNote(
                      correctAnswer: revealText,
                      explanation: revealExplanation,
                    ),
                  ),
              ],
              ),
            ),
          ),
        ),
          ),
              );
              },
            ),
          ),
      ),
      ],
    );
  }
}

/// The picture a question carries (`imageUrl` from the creator), drawn
/// wherever the question itself is drawn. The solve, card and review
/// surfaces all used to drop it, so a question that asks about its
/// image was unanswerable on the phone. Uploads arrive as an http(s)
/// URL, a site-relative path, or an inline data URI; anything else —
/// or a load that fails — says so instead of silently vanishing.
class _QuestionImage extends StatelessWidget {
  const _QuestionImage({required this.imageUrl});

  final String imageUrl;

  static final _dataUri = RegExp(
    r'^data:image/[^;,]+;base64,(.+)$',
    dotAll: true,
  );

  Widget _unavailable(BuildContext context) {
    final t = context.qs;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(QsSpace.md),
      decoration: BoxDecoration(
        color: t.paperDeep,
        borderRadius: BorderRadius.circular(QsRadius.tile),
        border: Border.all(color: t.lineStrong),
      ),
      child: Text(
        'صورة السؤال ما اتحمّلتش. لو السؤال معتمد عليها، جرّب تفتح الاختبار تاني على اتصال أحسن.',
        textAlign: TextAlign.center,
        style: QsType.small(t).copyWith(color: t.ink, height: 1.6),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final url = imageUrl.trim();
    if (url.isEmpty) return const SizedBox.shrink();
    final Widget image;
    final data = _dataUri.firstMatch(url);
    if (data != null) {
      try {
        image = Image.memory(
          base64Decode(data.group(1)!.replaceAll(RegExp(r'\s'), '')),
          fit: BoxFit.contain,
          semanticLabel: 'صورة السؤال',
          errorBuilder: (context, error, stackTrace) =>
              _unavailable(context),
        );
      } catch (_) {
        return _unavailable(context);
      }
    } else if (url.startsWith('http://') ||
        url.startsWith('https://') ||
        url.startsWith('/')) {
      image = Image.network(
        url.startsWith('/') ? 'https://quiz-space.live$url' : url,
        fit: BoxFit.contain,
        semanticLabel: 'صورة السؤال',
        loadingBuilder: (context, child, progress) => progress == null
            ? child
            : const SizedBox(
                height: 140,
                child: Center(child: CircularProgressIndicator()),
              ),
        errorBuilder: (context, error, stackTrace) => _unavailable(context),
      );
    } else {
      return _unavailable(context);
    }
    return ConstrainedBox(
      constraints: const BoxConstraints(maxHeight: 280),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(QsRadius.tile),
        child: image,
      ),
    );
  }
}

/// «الإجابة الصحيحة: …» under a wrong pick, with the explanation beneath it.
///
/// The answer here is the one the server sent back with the verdict. The quiz
/// payload carries no key and this never reads one: a check that returned the
/// verdict without a reveal draws nothing rather than guessing at the answer.
class _AnswerRevealNote extends StatelessWidget {
  const _AnswerRevealNote({
    required this.correctAnswer,
    required this.explanation,
  });

  final String correctAnswer;
  final String explanation;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (correctAnswer.isNotEmpty)
          Container(
            padding: const EdgeInsets.symmetric(
              horizontal: QsSpace.md,
              vertical: QsSpace.sm,
            ),
            decoration: BoxDecoration(
              color: t.success.withValues(alpha: t.isDark ? .16 : .10),
              borderRadius: BorderRadius.circular(QsRadius.tile),
              border: Border.all(color: t.success.withValues(alpha: .45)),
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(Icons.check_circle_rounded, size: 18, color: t.success),
                const SizedBox(width: 8),
                Expanded(
                  child: QsBidiText(
                    'الإجابة الصحيحة: $correctAnswer',
                    style: QsType.small(t).copyWith(
                        color: t.success,
                        fontWeight: FontWeight.w800,
                      height: 1.6,
                    ),
                  ),
                ),
              ],
            ),
          ),
        if (explanation.isNotEmpty) ...[
          const SizedBox(height: QsSpace.sm),
          Container(
            padding: const EdgeInsets.all(QsSpace.md),
            decoration: BoxDecoration(
              color: t.paperDeep,
              borderRadius: BorderRadius.circular(QsRadius.tile),
              border: Border.all(color: t.line),
            ),
            child: QsBidiText(
              explanation,
              style: QsType.small(t).copyWith(color: t.ink, height: 1.6),
            ),
          ),
        ],
      ],
    );
  }
}

class _SolveBottomBar extends StatelessWidget {
  const _SolveBottomBar({required this.view});

  final QuizSolveView view;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    final total = view.quiz.questions.length;
    final page = clampSolvePage(view.page, total);
    // Expired time turns the button into the submit retry on any page.
    final last = page == total - 1 || view.timeExpired;
    return Container(
      padding: EdgeInsets.fromLTRB(
        QsSpace.page,
        QsSpace.sm,
        QsSpace.page,
        QsSpace.md + MediaQuery.paddingOf(context).bottom,
      ),
      decoration: BoxDecoration(
        color: t.paperRaised,
        border: Border(top: BorderSide(color: t.lineStrong)),
      ),
      child: Row(
        children: [
          if (page > 0)
            QsPressable(
              borderRadius: QsRadius.chip,
              onTap: view.onPrevious,
              semanticLabel: 'السابق',
              child: Container(
                height: 48,
                padding: const EdgeInsets.symmetric(horizontal: 16),
                decoration: BoxDecoration(
                  color: t.paperDeep,
                  borderRadius: BorderRadius.circular(QsRadius.chip),
                  border: Border.all(color: t.lineStrong),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.arrow_forward_rounded, size: 17, color: t.ink),
                    const SizedBox(width: 5),
                    Text(
                      'السابق',
                      style: QsType.button(t).copyWith(fontSize: 13),
                    ),
                  ],
                ),
              ),
            ),
          const SizedBox(width: QsSpace.sm),
          Expanded(
            child: QsBidiText(
              qsIsolate('${page + 1} / $total'),
              textAlign: TextAlign.center,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: QsType.micro(t).copyWith(
                color: t.ink,
                fontSize: 12.5,
                fontWeight: FontWeight.w800,
              ),
            ),
          ),
          const SizedBox(width: QsSpace.sm),
          QsPressable(
            borderRadius: QsRadius.chip,
            onTap: view.submitting ? null : () => view.onNext(),
            semanticLabel:
                view.submitting ? 'بيتحفظ' : (last ? 'إنهاء وحفظ' : 'التالي'),
            child: Container(
              height: 48,
              padding: const EdgeInsets.symmetric(horizontal: 18),
              decoration: BoxDecoration(
                color: t.primaryFill,
                borderRadius: BorderRadius.circular(QsRadius.chip),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (view.submitting)
                    SizedBox(
                        width: 15,
                        height: 15,
                        child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: t.onPrimary,
                      ),
                    )
                  else
                    Icon(
                      last ? Icons.check_rounded : Icons.arrow_back_rounded,
                      size: 17,
                      color: t.onPrimary,
                    ),
                  const SizedBox(width: 6),
                  Text(
                    view.submitting
                        ? 'بيتحفظ…'
                        : (last ? 'إنهاء وحفظ' : 'التالي'),
                    style: QsType.button(
                      t,
                      color: t.onPrimary,
                    ).copyWith(fontSize: 13.5),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// The clock as a drawn ring: the arc is the share of the quiz's own time
/// still left, animated between seconds, brick in the last half minute.
/// Untimed quizzes draw a full brass ring and say so — no invented deadline.
class _TimerRing extends StatelessWidget {
  const _TimerRing({
    required this.remainingSeconds,
    required this.totalSeconds,
  });

  final int remainingSeconds;
  final int totalSeconds;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    final timed = totalSeconds > 0;
    // A negative remainder rendered as «-1:59»; the clock floors at zero.
    final remaining = remainingSeconds < 0 ? 0 : remainingSeconds;
    final minutes = remaining ~/ 60;
    final seconds = remaining % 60;
    final clock = '$minutes:${seconds.toString().padLeft(2, '0')}';
    final low = timed && remaining > 0 && remaining <= 30;
    final fraction =
        timed ? (remaining / totalSeconds).clamp(0.0, 1.0) : 1.0;
    final ringColor = low ? t.brick : t.accent;
    return Semantics(
      label: timed ? 'الوقت المتبقي $clock' : 'بدون وقت محدد',
      child: ExcludeSemantics(
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Text(
                  timed ? 'الوقت المتبقي' : 'بدون وقت محدد',
                  style: QsType.micro(t).copyWith(fontSize: 10.5),
                ),
                QsBidiText(
                  timed ? clock : '∞',
                  style: QsType.cardTitle(t).copyWith(
                    fontFamily: QsType.displayFamily,
                    fontSize: 16,
                    color: low ? t.brick : t.ink,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ],
            ),
            const SizedBox(width: 9),
            SizedBox(
              width: 40,
              height: 40,
              child: TweenAnimationBuilder<double>(
                tween: Tween<double>(end: fraction),
                duration: qsReduceMotion(context)
                    ? Duration.zero
                    : const Duration(milliseconds: 600),
                curve: QsMotion.easeTravel,
                builder: (context, value, _) => CustomPaint(
                  painter: _TimerRingPainter(
                    fraction: value,
                    track: t.paperDeep,
                    arc: ringColor,
                  ),
                  child: Center(
                    child: Icon(
                      Icons.schedule_rounded,
                      size: 17,
                      color: ringColor,
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _TimerRingPainter extends CustomPainter {
  const _TimerRingPainter({
    required this.fraction,
    required this.track,
    required this.arc,
  });

  final double fraction;
  final Color track;
  final Color arc;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    final trackPaint = Paint()
      ..color = track
      ..style = PaintingStyle.stroke
      ..strokeWidth = 4;
    final arcPaint = Paint()
      ..color = arc
      ..style = PaintingStyle.stroke
      ..strokeWidth = 4
      ..strokeCap = StrokeCap.round;
    canvas.drawArc(rect.deflate(2), 0, math.pi * 2, false, trackPaint);
    if (fraction > 0) {
      canvas.drawArc(
        rect.deflate(2),
        -math.pi / 2,
        math.pi * 2 * fraction,
        false,
        arcPaint,
      );
    }
  }

  @override
  bool shouldRepaint(_TimerRingPainter oldDelegate) =>
      oldDelegate.fraction != fraction ||
      oldDelegate.track != track ||
      oldDelegate.arc != arc;
}

class _OptionTile extends StatelessWidget {
  const _OptionTile({
    required this.letter,
    required this.label,
    required this.selected,
    required this.onTap,
    this.unverified = false,
    this.correct = false,
    this.wrong = false,
    this.dimmed = false,
  });

  final String letter;
  final String label;
  final bool selected;

  /// Picked, but the server never said whether it is right. Drawn neutral:
  /// the pick is kept and nothing is claimed about it.
  final bool unverified;
  final VoidCallback? onTap;
  final bool correct;
  final bool wrong;
  final bool dimmed;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    final accent = correct ? t.success : (wrong ? t.brick : t.primaryFill);
    final marked = correct || wrong || (selected && !unverified);
    final letterFill = correct
        ? t.success
        : wrong
            ? t.brick
            : marked
                ? t.primaryFill
                : t.paperDeep;
    final letterInk = correct || wrong
        ? (t.isDark ? t.paper : t.paperRaised)
        : marked
            ? t.onPrimary
            : t.inkSoft;
    final labelDirection = quizTextDirection(label);
    return QsPressable(
      borderRadius: QsRadius.tile,
      onTap: onTap,
      // Letter and state, not just the text: a screen-reader learner
      // otherwise hears four options with no way to tell which one they
      // picked or which one the server marked.
      semanticLabel: '$letter: $label'
          '${selected ? '، اختيارك' : ''}'
          '${correct ? '، الإجابة الصحيحة' : ''}'
          '${wrong ? '، إجابة خاطئة' : ''}',
      child: AnimatedContainer(
        duration: QsMotion.press,
        curve: QsMotion.easeEnter,
        constraints: const BoxConstraints(minHeight: 52),
        padding: const EdgeInsets.symmetric(
          horizontal: QsSpace.md,
          vertical: 13,
        ),
        decoration: BoxDecoration(
          color: correct
              ? t.success.withValues(alpha: t.isDark ? .18 : .12)
              : wrong
                  ? t.brick.withValues(alpha: t.isDark ? .18 : .12)
                  : unverified
                      ? t.paperDeep
                      : selected
                          ? t.accent.withValues(alpha: t.isDark ? .16 : .12)
                          : t.paperRaised,
          borderRadius: BorderRadius.circular(QsRadius.tile),
          border: Border.all(
            color: unverified ? t.inkFaint : (marked ? accent : t.lineStrong),
            width: marked || unverified ? 1.5 : 1,
          ),
        ),
        child: Opacity(
          opacity: dimmed ? .45 : 1,
          child: Row(
            children: [
              Container(
                width: 28,
                height: 28,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: letterFill,
                  shape: BoxShape.circle,
                  border: Border.all(
                    color:
                        marked || correct || wrong ? letterFill : t.lineStrong,
                  ),
                ),
                child: Text(
                  letter,
                  style: QsType.micro(t).copyWith(
                      color: letterInk,
                      fontSize: 12,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
              const SizedBox(width: QsSpace.md),
              Expanded(
                child: Text(
                  label,
                  textDirection: labelDirection,
                  textAlign: labelDirection == TextDirection.ltr
                      ? TextAlign.left
                      : TextAlign.start,
                  style: QsType.body(t).copyWith(
                      fontWeight: marked ? FontWeight.w800 : FontWeight.w600,
                    fontSize: 14.5,
                  ),
                ),
              ),
              // Only a verdict draws a mark. A pick that has not been checked,
              // or could not be, keeps its letter so nothing reads as correct.
              if (correct)
                Icon(Icons.check_circle_rounded, size: 20, color: t.success)
              else if (wrong)
                Icon(Icons.cancel_rounded, size: 20, color: t.brick),
            ],
          ),
        ),
      ),
    );
  }
}

/// «كروت»: the same questions as study flashcards. Front is the question
/// with its choices to recall from; back is the answer — but only an answer
/// the app honestly holds. The server strips the key from the quiz payload
/// before an attempt is stored, so before submission the back can show the
/// answer only when the data carries it or the learner's own pick was
/// already marked correct; otherwise it says the answer unlocks after
/// submitting, exactly as the web flashcards do. Nothing here writes an
/// answer, asks the server, or pauses the clock.
class _FlashcardsDeck extends StatelessWidget {
  const _FlashcardsDeck({
    super.key,
    required this.quiz,
    required this.index,
    required this.flipped,
    required this.answers,
    required this.verdicts,
    this.reveals = const <int, QuizAnswerCheck>{},
    required this.remainingSeconds,
    required this.onFlip,
    required this.onMove,
  });

  final QuizDetailModel quiz;
  final int index;
  final bool flipped;
  final List<String?> answers;
  final Map<int, bool> verdicts;

  /// The reveal that came back with each verdict, when the server sent one.
  final Map<int, QuizAnswerCheck> reveals;
  final int remainingSeconds;
  final VoidCallback onFlip;
  final ValueChanged<int> onMove;

  /// The answer this device may honestly print, or null when the key is
  /// still the server's alone.
  String? _revealedAnswer(QuizQuestionModel question) {
    if (question.isEssay) return null;
    final index = clampSolvePage(this.index, quiz.questions.length);
    if (quiz.questions.isEmpty) return null;
    // The entered quiz's offline pack carries the key on the device, so
    // the model here may hold correctIndex/correctAnswer before the
    // learner has answered anything. Flipping the card must not print
    // that key for an unanswered question — the reveal is earned by
    // answering first, in «حل», and only then may the deck show it.
    if (index >= answers.length || answers[index] == null) return null;
    // Daily quizzes are server-only until the submission is verified:
    // the deck must not become a side door to the key.
    if (isDailyQuizId(quiz.id)) return null;
    final key = question.correctIndex;
    if (key != null && key >= 0 && key < question.options.length) {
      return question.options[key];
    }
    if (question.correctAnswer.trim().isNotEmpty) {
      return question.correctAnswer.trim();
    }
    // A pick the server already marked correct is the answer, revealed by
    // the verdict the learner earned — not by leaking the key.
    if (verdicts[index] == true && index < answers.length) {
      return answers[index];
    }
    // The answer the server itself sent with the verdict: one question, for
    // someone who has already answered it.
    final revealed = reveals[index]?.correctAnswer ?? '';
    if (revealed.trim().isNotEmpty) return revealed.trim();
    return null;
  }

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    final total = quiz.questions.length;
    final index = clampSolvePage(this.index, total);
    final question = quiz.questions[index];
    final timed = quizTimeLimitSeconds(quiz.timeLimit) > 0;
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(
        QsSpace.page,
        QsSpace.md,
        QsSpace.page,
        QsSpace.lg,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  'اقلب الكارت عشان تشوف الإجابة، واسحب أو استخدم الأسهم للتنقل.',
                  style: QsType.small(t),
                ),
              ),
              const SizedBox(width: QsSpace.sm),
              _TimerRing(
                remainingSeconds: remainingSeconds,
                totalSeconds: quizTimeLimitSeconds(quiz.timeLimit),
              ),
            ],
          ),
          const SizedBox(height: QsSpace.md),
          _Flashcard(
            flipped: flipped,
            onFlip: onFlip,
            onSwipe: onMove,
            front: _CardFace(
              stamp: 'السؤال',
              stampIcon: Icons.help_outline_rounded,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    question.text,
                    textDirection: quizTextDirection(question.text),
                    textAlign: TextAlign.center,
                    style: QsType.cardTitle(
                      t,
                    ).copyWith(fontSize: 19, height: 1.5),
                  ),
                  if (question.imageUrl.trim().isNotEmpty) ...[
                    const SizedBox(height: QsSpace.md),
                    _QuestionImage(imageUrl: question.imageUrl),
                  ],
                  if (!question.isEssay && question.options.isNotEmpty) ...[
                    const SizedBox(height: QsSpace.lg),
                    for (var i = 0; i < question.options.length; i++)
                      Padding(
                        padding: const EdgeInsets.only(bottom: QsSpace.sm),
                        child: Row(
                          children: [
                            Container(
                              width: 26,
                              height: 26,
                              alignment: Alignment.center,
                              decoration: BoxDecoration(
                                color: t.paperDeep,
                                shape: BoxShape.circle,
                                border: Border.all(color: t.lineStrong),
                              ),
                              child: Text(
                                i < QuizSolveView.letters.length
                                    ? QuizSolveView.letters[i]
                                    : '${i + 1}',
                                style: QsType.micro(t).copyWith(
                                    color: t.inkSoft,
                                  fontWeight: FontWeight.w800,
                                ),
                              ),
                            ),
                            const SizedBox(width: QsSpace.sm),
                            Expanded(
                              child: Text(
                                question.options[i],
                                textDirection: quizTextDirection(
                                  question.options[i],
                                ),
                                style: QsType.body(t).copyWith(fontSize: 14.5),
                              ),
                            ),
                          ],
                        ),
                      ),
                  ],
                  if (question.isEssay) ...[
                    const SizedBox(height: QsSpace.md),
                    Text(
                      'سؤال مقالي — فكّر في إجابتك قبل ما تقلب الكارت.',
                      textAlign: TextAlign.center,
                      style: QsType.small(t),
                    ),
                  ],
                ],
              ),
            ),
            back: _CardBack(
              question: question,
              answer: _revealedAnswer(question),
              written: index < answers.length ? answers[index] : null,
              essayGradingMode: quiz.essayGradingMode,
            ),
          ),
          const SizedBox(height: QsSpace.md),
          Row(
            children: [
              _DeckButton(
                label: 'السابق',
                icon: Icons.arrow_forward_rounded,
                onTap: index > 0 ? () => onMove(-1) : null,
              ),
              const SizedBox(width: QsSpace.sm),
              Expanded(
                child: QsPrimaryButton(
                  label: flipped ? 'اعرض السؤال' : 'اقلب الإجابة',
                  icon: Icons.autorenew_rounded,
                  height: 48,
                  onPressed: onFlip,
                ),
              ),
              const SizedBox(width: QsSpace.sm),
              _DeckButton(
                label: 'التالي',
                icon: Icons.arrow_back_rounded,
                onTap: index < total - 1 ? () => onMove(1) : null,
              ),
            ],
          ),
          const SizedBox(height: QsSpace.md),
          QsProgressBar(
            value: index + 1,
            total: total,
            remainingLabel: index + 1 >= total
                ? 'آخر كارت'
                : 'باقي ${total - index - 1} كارت',
          ),
          const SizedBox(height: QsSpace.sm),
          Text(
            timed
                ? 'الكروت للمذاكرة بس: مش بتغيّر إجاباتك ولا نتيجتك، والوقت بيعدّي وانت فيها.'
                : 'الكروت للمذاكرة بس: مش بتغيّر إجاباتك ولا نتيجتك.',
            textAlign: TextAlign.center,
            style: QsType.micro(t),
          ),
        ],
      ),
    );
  }
}

class _DeckButton extends StatelessWidget {
  const _DeckButton({
    required this.label,
    required this.icon,
    required this.onTap,
  });

  final String label;
  final IconData icon;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    final enabled = onTap != null;
    return QsPressable(
      borderRadius: QsRadius.chip,
      onTap: onTap,
      semanticLabel: label,
      child: Container(
        height: 48,
        padding: const EdgeInsets.symmetric(horizontal: 10),
        decoration: BoxDecoration(
          color: enabled ? t.paperRaised : t.paperDeep,
          borderRadius: BorderRadius.circular(QsRadius.chip),
          border: Border.all(color: t.lineStrong),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 16, color: enabled ? t.ink : t.inkFaint),
            const SizedBox(width: 5),
            Text(
              label,
              style: QsType.button(
                t,
                color: enabled ? t.ink : t.inkFaint,
              ).copyWith(fontSize: 13),
            ),
          ],
        ),
      ),
    );
  }
}

/// One card, flipping on the shared soft spring. Tap flips; a horizontal
/// swipe moves through the deck (left for next in RTL, as the web arrows
/// do). Reduced motion swaps faces without the turn.
class _Flashcard extends StatefulWidget {
  const _Flashcard({
    required this.flipped,
    required this.onFlip,
    required this.onSwipe,
    required this.front,
    required this.back,
  });

  final bool flipped;
  final VoidCallback onFlip;
  final ValueChanged<int> onSwipe;
  final Widget front;
  final Widget back;

  @override
  State<_Flashcard> createState() => _FlashcardState();
}

class _FlashcardState extends State<_Flashcard>
    with SingleTickerProviderStateMixin {
  late final AnimationController _turn = AnimationController.unbounded(
    vsync: this,
    value: widget.flipped ? 1 : 0,
  );

  @override
  void didUpdateWidget(covariant _Flashcard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.flipped == widget.flipped) return;
    final target = widget.flipped ? 1.0 : 0.0;
    if (qsReduceMotion(context)) {
      _turn.value = target;
      return;
    }
    _turn.animateWith(
      SpringSimulation(
        QsMotion.springSoft,
        _turn.value,
        target,
        _turn.velocity,
      ),
    );
  }

  @override
  void dispose() {
    _turn.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: widget.flipped
          ? 'الكارت مقلوب على الإجابة. اضغط للرجوع للسؤال'
          : 'كارت السؤال. اضغط لقلب الإجابة',
      child: GestureDetector(
        onTap: widget.onFlip,
        onHorizontalDragEnd: (details) {
          final velocity = details.primaryVelocity ?? 0;
          if (velocity < -220) {
            widget.onSwipe(1);
          } else if (velocity > 220) {
            widget.onSwipe(-1);
          }
        },
        child: AnimatedBuilder(
          animation: _turn,
          builder: (context, _) {
            final value = _turn.value.clamp(0.0, 1.0);
            final showBack = value >= .5;
            final angle = value * math.pi;
            return Transform(
              alignment: Alignment.center,
              transform: Matrix4.identity()
                ..setEntry(3, 2, 0.0012)
                ..rotateY(angle),
              child: showBack
                  ? Transform(
                      alignment: Alignment.center,
                      transform: Matrix4.identity()..rotateY(math.pi),
                      child: widget.back,
                    )
                  : widget.front,
            );
          },
        ),
      ),
    );
  }
}

/// A card face on raised paper with a brass edge and the letterpress offset.
/// Content scrolls inside a fixed-height face so long questions and
/// textScale 1.3 never push the deck controls off the screen.
class _CardFace extends StatelessWidget {
  const _CardFace({
    required this.stamp,
    required this.stampIcon,
    required this.child,
  });

  final String stamp;
  final IconData stampIcon;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    return Container(
      height: 380,
      padding: const EdgeInsets.all(QsSpace.lg),
      decoration: BoxDecoration(
        color: t.paperRaised,
        borderRadius: BorderRadius.circular(QsRadius.card),
        border: Border.all(color: t.line),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Flexible(
                child: Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: QsPill(
                    label: stamp,
                    icon: stampIcon,
                    tone: QsPillTone.brass,
                  ),
                ),
              ),
              const SizedBox(width: QsSpace.sm),
              Icon(Icons.autorenew_rounded, size: 16, color: t.accent),
              const SizedBox(width: 5),
              Flexible(
                child: Text(
                  'اضغط للقلب',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: QsType.micro(
                    t,
                  ).copyWith(color: t.accent, fontWeight: FontWeight.w800),
                ),
              ),
            ],
          ),
          const SizedBox(height: QsSpace.md),
          Expanded(child: SingleChildScrollView(child: child)),
        ],
      ),
    );
  }
}

class _CardBack extends StatelessWidget {
  const _CardBack({
    required this.question,
    required this.answer,
    required this.written,
    this.essayGradingMode = 'manual',
  });

  final QuizQuestionModel question;
  final String? answer;
  final String? written;
  final String essayGradingMode;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    if (question.isEssay) {
      final text = (written ?? '').trim();
      return _CardFace(
        stamp: 'سؤال مقالي',
        stampIcon: Icons.edit_note_rounded,
        child: Column(
          children: [
            const SizedBox(height: QsSpace.md),
            Text(
              text.isEmpty ? 'لسه ما كتبتش إجابة.' : 'إجابتك اللي كتبتها:',
              textAlign: TextAlign.center,
              style: QsType.cardTitle(t).copyWith(fontSize: 17, height: 1.5),
            ),
            if (text.isNotEmpty) ...[
              const SizedBox(height: QsSpace.md),
              Text(
                text,
                textDirection: quizTextDirection(text),
                textAlign: TextAlign.center,
                style: QsType.body(t),
              ),
            ],
            const SizedBox(height: QsSpace.md),
            Text(
              'الأسئلة المقالية بتتصحح ${essayGradingAdverb(essayGradingMode)} بعد التسليم، فمفيش إجابة جاهزة على ضهر الكارت.',
              textAlign: TextAlign.center,
              style: QsType.small(t),
            ),
          ],
        ),
      );
    }
    final revealed = answer != null && answer!.trim().isNotEmpty;
    return _CardFace(
      stamp: revealed ? 'الإجابة الصحيحة' : 'الإجابة بعد التسليم',
      stampIcon: revealed
          ? Icons.check_circle_outline_rounded
          : Icons.lock_outline_rounded,
      child: Column(
        children: [
          const SizedBox(height: QsSpace.lg),
          if (revealed) ...[
            Icon(Icons.verified_rounded, size: 34, color: t.success),
            const SizedBox(height: QsSpace.md),
            Text(
              answer!,
              textDirection: quizTextDirection(answer!),
              textAlign: TextAlign.center,
              style: QsType.title(t).copyWith(fontSize: 24, height: 1.45),
            ),
            if (question.explanation.trim().isNotEmpty) ...[
              const SizedBox(height: QsSpace.lg),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(QsSpace.md),
                decoration: BoxDecoration(
                  color: t.paperDeep,
                  borderRadius: BorderRadius.circular(QsRadius.tile),
                  border: Border.all(color: t.line),
                ),
                child: Text(
                  question.explanation,
                  textDirection: quizTextDirection(question.explanation),
                  style: QsType.small(
                    t,
                  ).copyWith(color: t.inkSoft, height: 1.6),
                ),
              ),
            ],
          ] else ...[
            Icon(Icons.lock_outline_rounded, size: 34, color: t.accent),
            const SizedBox(height: QsSpace.md),
            Text(
              'الإجابة تظهر بعد ما تسلّم الاختبار',
              textAlign: TextAlign.center,
              style: QsType.cardTitle(t).copyWith(fontSize: 18, height: 1.5),
            ),
            const SizedBox(height: QsSpace.sm),
            Text(
              'فكّر في الاختيارات اللي على وش الكارت، وبعد التسليم هتلاقي الإجابة والشرح في مراجعة الإجابات.',
              textAlign: TextAlign.center,
              style: QsType.small(t),
            ),
          ],
        ],
      ),
    );
  }
}

/// Result screen: the peak-end moment — paper confetti, the ink stamp, the
/// score ring with an odometer count, then the read-only review under
/// «مراجعة الإجابات» (it reviews; it never edits, and the label says so).
class QuizResultView extends StatefulWidget {
  const QuizResultView({
    super.key,
    required this.quiz,
    required this.answers,
    this.selectedIndexes = const <int, int>{},
    required this.verdicts,
    this.reveals = const <int, QuizAnswerCheck>{},
    required this.result,
    required this.onExit,
    this.essayQuestions = const <int>{},
    this.correctAnswers = const <int, String>{},
    this.explainer,
    this.ratings = const {},
    this.onRateQuestion,
    this.onOpenErrorBank,
    this.challenge = false,
    this.essaysNotStored = false,
    this.resubmitting = false,
    this.onResubmitEssays,
  });

  /// The attempt answered a friend's challenge link; the share text
  /// carries the challenge back and a dedicated door copies it.
  final bool challenge;

  final QuizDetailModel quiz;
  final List<String?> answers;

  /// Tapped option position per question (duplicate texts stay honest).
  final Map<int, int> selectedIndexes;
  final Map<int, bool> verdicts;

  /// What the server sent with each verdict: the right option's position, its
  /// text and the explanation. The report paints the right option from this,
  /// never from the payload, and the explain button reads its answer here when
  /// the post-submit review read did not land.
  final Map<int, QuizAnswerCheck> reveals;
  final Map<String, dynamic> result;
  final VoidCallback onExit;

  /// Question indexes the server reports as essays: written answers waiting for
  /// a person, not unanswered questions.
  final Set<int> essayQuestions;

  /// The correct answer per question index, from the server review of the
  /// stored attempt. Empty until that read lands; the explain button only
  /// stands where a correct answer is known, and only here, after submit.
  final Map<int, String> correctAnswers;

  /// Who explains. Null in the app, where the worker service answers; a test
  /// hands in its own.
  final QuestionExplainer? explainer;

  /// Like/dislike per question id, and where a new rating goes. Null
  /// callback hides the rating row (captures, daily mode).
  final Map<String, String> ratings;
  final Future<void> Function(String questionId, String rating)? onRateQuestion;

  /// Door to the error bank + smart review, where this attempt's wrong
  /// questions were just filed.
  final VoidCallback? onOpenErrorBank;

  /// The attempt stored but its written answers did not. The result
  /// keeps a resubmit door instead of telling the learner to resend
  /// from a screen that no longer exists.
  final bool essaysNotStored;

  /// A resubmit is in flight; the door shows it and refuses a second tap.
  final bool resubmitting;

  /// Resends the same attempt (same client attempt key upstream), so
  /// the written answers land on the stored completion.
  final Future<void> Function()? onResubmitEssays;

  @override
  State<QuizResultView> createState() => _QuizResultViewState();
}

class _QuizResultViewState extends State<QuizResultView> {
  bool _reviewOpen = false;

  /// The review opens below the verdict, out of sight on a phone: without this
  /// the button looked like it did nothing (the frame taken six seconds after
  /// the tap showed the verdict, unchanged, with the button still saying
  /// «مراجعة الإجابات»).
  final GlobalKey _reviewSectionKey = GlobalKey();

  void _toggleReview() {
    setState(() => _reviewOpen = !_reviewOpen);
    if (!_reviewOpen) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final context = _reviewSectionKey.currentContext;
      if (context == null) return;
      Scrollable.ensureVisible(
        context,
        duration: const Duration(milliseconds: 420),
        curve: Curves.easeOutCubic,
        alignment: 0.0,
      );
    });
  }

  /// Result numbers arrive as ints, doubles or strings depending on the
  /// door they came through ('7.0' included): parse through double so a
  /// decimal spelling never reads as zero.
  static int _resultInt(Object? value) => quizResultInt(value);

  int get _score {
    final raw = _resultInt(widget.result['score']);
    if (raw < 0) return 0;
    // A score above its own denominator is a counting bug upstream,
    // never something to print («8 من أصل 6»). While essays are pending
    // the printed denominator is the objective part, so clamp to that.
    final total = _hasPendingEssay ? _objectiveTotal : _total;
    // A zero denominator (all essays pending, or a malformed total)
    // cannot carry a positive score: «5 من أصل 0» is not a result.
    if (total <= 0) return 0;
    return raw > total ? total : raw;
  }

  int get _reportedTotal => _resultInt(widget.result['total_questions']);

  int get _total {
    final parsed = _reportedTotal;
    return parsed > 0 ? parsed : widget.quiz.questions.length;
  }

  /// A written answer nobody has graded yet. While one exists there is no final
  /// score to print, so the screen says that instead of a number the person
  /// would read as their mark. A blank essay is not pending anything:
  /// nobody will ever grade an empty page, so it must not hold the
  /// result at «بانتظار التصحيح» forever.
  bool get _hasPendingEssay => widget.essayQuestions.any(
        (index) =>
            index >= 0 &&
            index < widget.answers.length &&
            // A verdict already settled this one (AI grading, or a
            // review row that graded it): it is not still waiting.
            widget.verdicts[index] == null &&
            (widget.answers[index] ?? '').trim().isNotEmpty,
      );

  /// Essay indexes that name a real question of this paper. A stray
  /// index in the set must not shrink the objective denominator.
  int get _essayCount => widget.essayQuestions
      .where(
        (index) => index >= 0 && index < widget.quiz.questions.length,
      )
      .length;

  /// What the objective part can honestly claim: the questions that had a key.
  int get _objectiveTotal {
    // A queued offline result already reports the objective count as
    // its total (the pack's local score excludes essays); subtracting
    // the essays again printed «8 من أصل 6». Only a server total,
    // which counts every question, needs the subtraction.
    if (quizResultFlag(widget.result['queued_offline']) &&
        _reportedTotal > 0) {
      return _reportedTotal;
    }
    final objective = _total - _essayCount;
    return objective < 0 ? 0 : objective;
  }

  String get _verdict {
    if (_hasPendingEssay) {
      return widget.quiz.essayGradingMode.trim().toLowerCase() == 'ai'
          ? 'الأسئلة المقالية بانتظار التصحيح بالذكاء الاصطناعي. الدرجة النهائية هتظهر بعد التصحيح.'
          : 'الأسئلة المقالية بانتظار تصحيح صاحب الاختبار. الدرجة النهائية هتظهر بعد التصحيح.';
    }
    final percent = qsPercent(_score, _total);
    if (percent >= 90) {
      return 'علامة كاملة وممتازة! أنت خبير ومتقن لهذا الموضوع بالكامل.';
    }
    if (percent >= 70) {
      return 'أداء قوي! راجع الإجابات اللي فاتتك وهتوصل للكامل.';
    }
    if (percent >= 50) {
      return 'بداية كويسة. راجع الشرح تحت كل سؤال وهتلاقي الفرق.';
    }
    return 'محاولة أولى، وده طبيعي. راجع الإجابات والشرح وكرّر الاختبار.';
  }

  String get _shareText => resultShareText(
        quizTitle: widget.quiz.title,
        score: _score,
        // The pending-essay line speaks of the objective part; its
        // denominator is the objective count, not every question.
        total: _hasPendingEssay ? _objectiveTotal : _total,
        pendingEssay: _hasPendingEssay,
        quizId: widget.quiz.id,
        challenge: widget.challenge,
      );

  /// Clipboard writes can be refused (no focus, platform error): an
  /// unhandled throw left the tap looking dead and said nothing.
  Future<void> _copyText(String text, String successNote) async {
    try {
      await Clipboard.setData(ClipboardData(text: text));
    } catch (_) {
      _note('تعذر النسخ على الجهاز ده. جرّب تاني.');
      return;
    }
    _note(successNote);
  }

  Future<void> _copyChallengeBack() => _copyText(
        _shareText,
        'اتنسخ رد التحدي. ابعته لصاحبك وخليه يجرّب يجيب أعلى منك.',
      );

  void _note(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _copyShareText() => _copyText(
        _shareText,
        'اتنسخ نص نتيجتك. الصقه في أي مكان تحب تشاركه فيه.',
      );

  /// The printable copy: an honest HTML document on the clipboard, named
  /// as what it is. There is no PDF package in the app, so this never
  /// claims to be a PDF; pasted into a file or a mail it prints clean.
  Future<void> _copyPrintable() async {
    final html = printableResultHtml(
      quiz: widget.quiz,
      answers: widget.answers,
      verdicts: widget.verdicts,
      correctAnswers: widget.correctAnswers,
      reveals: widget.reveals,
      essayQuestions: widget.essayQuestions,
      score: _score,
      // Same denominator the screen and share text print: while essays
      // are pending the score is the objective part only.
      total: _hasPendingEssay ? _objectiveTotal : _total,
      pendingEssay: _hasPendingEssay,
    );
    await _copyText(
      html,
      'اتنسخت نسخة الطباعة (HTML). الصقها في ملف أو إيميل واطبعها، فيها الأسئلة وإجاباتك والصح.',
    );
  }

  void _openShareCard() {
    QsSheet.show<void>(
      context,
      builder: (_) => _ResultShareSheet(
        quizTitle: widget.quiz.title,
        score: _score,
        total: _hasPendingEssay ? _objectiveTotal : _total,
        pendingEssay: _hasPendingEssay,
        onCopyText: _copyShareText,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    final percent = qsPercent(_score, _total);
    return Scaffold(
      backgroundColor: t.paper,
      body: QsPaper(
        child: SafeArea(
          child: Stack(
            children: [
              // Builder, not a children list: opening the review used to
              // construct every review card up front. Items: 0 the
              // verdict card, then (review open) spacer, section header,
              // spacer, and one card per question.
              ListView.builder(
                padding: const EdgeInsets.fromLTRB(
                  QsSpace.page,
                  QsSpace.md,
                  QsSpace.page,
                  QsSpace.xl,
                ),
                itemCount: _reviewOpen ? widget.quiz.questions.length + 4 : 1,
                itemBuilder: (context, itemIndex) {
                  if (itemIndex == 0) {
                    return QsRise(
                    child: QsCard(
                      padding: const EdgeInsets.symmetric(
                          horizontal: QsSpace.md,
                          vertical: QsSpace.lg,
                        ),
                      child: Column(
                        children: [
                          CosmoMascot(
                            state: _hasPendingEssay
                                ? MascotState.sleep
                                : percent >= 90
                                    ? MascotState.success
                                    : percent >= 70
                                        ? MascotState.win
                                        : percent >= 50
                                            ? MascotState.welcome
                                            : MascotState.lose,
                            size: 112,
                          ),
                          const SizedBox(height: QsSpace.sm),
                          QsStamp(
                            text: _hasPendingEssay
                                ? 'بانتظار التصحيح'
                                : 'أكملت الاختبار',
                            brass: true,
                          ),
                          const SizedBox(height: QsSpace.lg),
                          Text(
                              // Congratulating him on a result that does not
                              // exist yet: the panel under this line says the
                              // essay answers are still being marked (main,
                              // 2026-12-27).
                              _hasPendingEssay
                                  ? 'سلّمت الاختبار، وإجاباتك محفوظة'
                                  : 'تهانينا! لقد أكملت الاختبار بنجاح',
                              textAlign: TextAlign.center,
                              style: QsType.title(t),
                            ),
                          const SizedBox(height: 6),
                            QsBidiText(
                              widget.quiz.title,
                              textAlign: TextAlign.center,
                              style: QsType.small(t),
                            ),
                          const SizedBox(height: QsSpace.lg),
                          if (_hasPendingEssay)
                            Container(
                              width: double.infinity,
                              padding: const EdgeInsets.all(QsSpace.md),
                              decoration: BoxDecoration(
                                color: t.paperDeep,
                                  borderRadius: BorderRadius.circular(
                                    QsRadius.tile,
                                  ),
                                border: Border.all(color: t.lineStrong),
                              ),
                              child: Column(
                                children: [
                                    Text(
                                      'النتيجة بانتظار تصحيح الأسئلة المقالية',
                                      textAlign: TextAlign.center,
                                      style: QsType.cardTitle(
                                        t,
                                      ).copyWith(fontSize: 16),
                                    ),
                                  if (_objectiveTotal > 0) ...[
                                  const SizedBox(height: 6),
                                  Row(
                                      mainAxisAlignment:
                                          MainAxisAlignment.center,
                                    children: [
                                      QsOdometer(
                                        value: _score,
                                          style: QsType.metric(
                                            t,
                                          ).copyWith(fontSize: 20),
                                        semanticsLabel: '$_score',
                                      ),
                                      const SizedBox(width: 6),
                                      Flexible(
                                        child: Text(
                                          'من أصل $_objectiveTotal صحيح في الجزء الموضوعي',
                                          textAlign: TextAlign.center,
                                          style: QsType.small(t),
                                        ),
                                      ),
                                    ],
                                  ),
                                  ],
                                ],
                              ),
                            )
                          else ...[
                            QsScoreRing(
                                percent: percent,
                                caption: '$_score من أصل $_total صحيح',
                              ),
                            const SizedBox(height: QsSpace.md),
                            Row(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                  Text(
                                    'درجتك',
                                    style: QsType.small(
                                      t,
                                    ).copyWith(fontWeight: FontWeight.w800),
                                  ),
                                const SizedBox(width: 8),
                                QsOdometer(
                                  value: _score,
                                    style: QsType.metric(
                                      t,
                                    ).copyWith(fontSize: 26, color: t.accent),
                                  semanticsLabel: 'درجتك $_score',
                                ),
                                const SizedBox(width: 6),
                                  QsBidiText(
                                    '/ $_total',
                                    style: QsType.small(t),
                                  ),
                              ],
                            ),
                          ],
                          const SizedBox(height: QsSpace.lg),
                          Container(
                            width: double.infinity,
                            padding: const EdgeInsets.all(QsSpace.md),
                            decoration: BoxDecoration(
                                color: t.success.withValues(
                                  alpha: t.isDark ? .16 : .10,
                                ),
                                borderRadius: BorderRadius.circular(
                                  QsRadius.tile,
                                ),
                              border: Border.all(
                                  color: t.success.withValues(alpha: .35),
                                ),
                            ),
                            child: Text(
                              _verdict,
                              textAlign: TextAlign.center,
                              style: QsType.small(t).copyWith(
                                  color: t.success,
                                  fontWeight: FontWeight.w800,
                                  height: 1.6,
                                ),
                            ),
                          ),
                          if (widget.essaysNotStored &&
                              widget.onResubmitEssays != null) ...[
                            const SizedBox(height: QsSpace.lg),
                            Container(
                              width: double.infinity,
                              padding: const EdgeInsets.all(QsSpace.md),
                              decoration: BoxDecoration(
                                color: t.brick.withValues(
                                  alpha: t.isDark ? .18 : .10,
                                ),
                                borderRadius:
                                    BorderRadius.circular(QsRadius.tile),
                                border: Border.all(
                                  color: t.brick.withValues(alpha: .4),
                                ),
                              ),
                              child: Column(
                                crossAxisAlignment:
                                    CrossAxisAlignment.stretch,
                                children: [
                                  Text(
                                    'المحاولة اتحفظت، بس إجابتك المقالية لسه مش متسجلة. ابعتها تاني من هنا — نفس المحاولة، مش هتتحسب مرتين.',
                                    textAlign: TextAlign.center,
                                    style: QsType.small(t).copyWith(
                                      color: t.ink,
                                      fontWeight: FontWeight.w700,
                                      height: 1.6,
                                    ),
                                  ),
                                  const SizedBox(height: QsSpace.sm),
                                  QsPrimaryButton(
                                    label: widget.resubmitting
                                        ? 'بيتبعت…'
                                        : 'ابعت الإجابة المقالية تاني',
                                    icon: Icons.send_rounded,
                                    busy: widget.resubmitting,
                                    onPressed: widget.resubmitting
                                        ? null
                                        : () => widget.onResubmitEssays!(),
                                  ),
                                ],
                              ),
                            ),
                          ],
                          const SizedBox(height: QsSpace.lg),
                          QsGhostButton(
                            label: _reviewOpen
                                ? 'إخفاء مراجعة الإجابات'
                                : 'مراجعة الإجابات',
                            icon: Icons.fact_check_outlined,
                            onPressed: _toggleReview,
                          ),
                          const SizedBox(height: QsSpace.sm),
                          Row(
                            children: [
                              Expanded(
                                child: QsGhostButton(
                                  label: 'شارك نتيجتك',
                                  icon: Icons.share_rounded,
                                  onPressed: _openShareCard,
                                ),
                              ),
                              const SizedBox(width: QsSpace.sm),
                              Expanded(
                                child: QsGhostButton(
                                  label: 'نسخة للطباعة',
                                  icon: Icons.print_outlined,
                                  onPressed: _copyPrintable,
                                ),
                              ),
                            ],
                          ),
                          if (widget.challenge) ...[
                            const SizedBox(height: QsSpace.sm),
                            QsPrimaryButton(
                              label: 'ابعت نتيجتك وتحدي صاحبك',
                              icon: Icons.sports_kabaddi_rounded,
                              onPressed: _copyChallengeBack,
                            ),
                          ],
                          if (widget.onOpenErrorBank != null) ...[
                            const SizedBox(height: QsSpace.sm),
                            QsGhostButton(
                              label: 'بنك الأخطاء والمراجعة الذكية',
                              icon: Icons.insights_rounded,
                              onPressed: widget.onOpenErrorBank,
                            ),
                          ],
                          const SizedBox(height: QsSpace.sm),
                          QsPrimaryButton(
                            label: 'خروج والعودة للاختبارات',
                            icon: Icons.arrow_forward_rounded,
                            onPressed: widget.onExit,
                          ),
                        ],
                      ),
                    ),
                    );
                  }
                  if (itemIndex == 1) {
                    return const SizedBox(height: QsSpace.lg);
                  }
                  if (itemIndex == 2) {
                    return QsRise(
                      key: _reviewSectionKey,
                      child: const QsSectionHeader(
                          title: 'التقرير المفصل للإجابات',
                        subtitle: 'كل الأسئلة مع الإجابة اللي سجلتها والشرح.',
                    ),
                    );
                  }
                  if (itemIndex == 3) {
                    return const SizedBox(height: QsSpace.md);
                  }
                  final i = itemIndex - 4;
                  final card = Padding(
                          padding: const EdgeInsets.only(bottom: QsSpace.md),
                          child: _ReviewCard(
                            index: i,
                            question: widget.quiz.questions[i],
                      answer:
                          i < widget.answers.length ? widget.answers[i] : null,
                            chosenIndex: widget.selectedIndexes[i],
                            verdict: widget.verdicts[i],
                            reveal: widget.reveals[i],
                            essay: widget.essayQuestions.contains(i),
                            correctAnswer: widget.correctAnswers[i],
                      explainer:
                          widget.explainer ?? MobileAiService().explainQuestion,
                            rating: widget.ratings[widget.quiz.questions[i].id],
                            onRate: widget.onRateQuestion == null ||
                                    widget.quiz.questions[i].id.isEmpty
                                ? null
                                : (rating) => widget.onRateQuestion!(
                                widget.quiz.questions[i].id,
                                rating,
                          ),
                        ),
                  );
                  // Only the first screenful rises. With a builder, a
                  // card deep in the list is first built when scrolled
                  // to — a rise there would play long after the review
                  // opened, on every card, forever.
                  return i < 8 ? QsRise(index: i, child: card) : card;
                },
              ),
              if (!_hasPendingEssay)
                const Positioned.fill(child: QsPaperConfetti(seed: 13)),
            ],
          ),
        ),
      ),
    );
  }
}

class _ReviewCard extends StatelessWidget {
  const _ReviewCard({
    required this.index,
    required this.question,
    required this.answer,
    this.chosenIndex,
    this.verdict,
    this.reveal,
    this.essay = false,
    this.correctAnswer,
    this.explainer,
    this.rating,
    this.onRate,
  });

  final int index;
  final QuizQuestionModel question;
  final String? answer;

  /// Tapped option position, when the solve screen recorded it.
  final int? chosenIndex;

  /// The server's verdict for this question, or null when nothing settled it.
  /// Null means unknown, never "wrong".
  final bool? verdict;

  /// The reveal the server sent with that verdict: the right option's position,
  /// its text and the explanation. This is what paints the right option green
  /// in the report; the quiz payload carries no key.
  final QuizAnswerCheck? reveal;

  /// The server says this question is a written answer: it waits for a person.
  final bool essay;

  /// The key from the server review, when it arrived. The explain button
  /// needs it; without it there is nothing honest to send the worker.
  final String? correctAnswer;
  final QuestionExplainer? explainer;

  /// This account's like/dislike on the question, and where a tap goes.
  final String? rating;
  final Future<void> Function(String rating)? onRate;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    final chosen = answer;
    final correctIndex = resolveSelectedOptionIndex(
      question.options,
      chosen,
      chosenIndex,
    );
    final correct = verdict == true;
    final wroteEssay = (answer ?? '').trim().isNotEmpty;
    // A blank essay waits for nobody: it is unanswered, not pending.
    final pending = essay && verdict == null && wroteEssay;
    final blankEssay = essay && verdict == null && !wroteEssay;
    final unanswered = !essay && chosen == null;
    final unknown = verdict == null && !essay && !unanswered;
    // The right option, from the server's reveal only.
    final rawRevealed = reveal?.correctIndex;
    final revealedIndex = rawRevealed != null &&
            rawRevealed >= 0 &&
            rawRevealed < question.options.length
        ? rawRevealed
        : null;
    final revealText = (reveal?.correctAnswer ?? '').isNotEmpty
        ? reveal!.correctAnswer
        : (revealedIndex != null ? question.options[revealedIndex] : '');
    // The report explains with the quiz's own note when it has one, and with
    // the explanation that came back with the verdict when it does not.
    final explanationText = question.explanation.isNotEmpty
        ? question.explanation
        : (reveal?.explanation ?? '');
    // What «اشرح لي الإجابة» sends: the review's answer when that read landed,
    // else the answer the server revealed with the verdict.
    final explainAnswer =
        (correctAnswer ?? '').isNotEmpty ? correctAnswer! : revealText;
    final label = pending
        ? 'في انتظار التصحيح'
        : blankEssay || unanswered
            ? 'مفيش إجابة'
            : unknown
                ? 'مش متأكدين من الإجابة'
                : correct
                    ? 'إجابة صحيحة'
                    : 'إجابة غير صحيحة';
    final tone = pending
        ? t.accent
        : blankEssay || unanswered || unknown
            ? t.inkSoft
            : correct
                ? t.success
                : t.brick;
    final icon = pending
        ? Icons.hourglass_top_rounded
        : blankEssay || unanswered
            ? Icons.cancel_rounded
            : unknown
                ? Icons.help_outline_rounded
                : correct
                    ? Icons.check_circle_rounded
                    : Icons.cancel_rounded;
    return QsCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              QsPill(
                label: qsIsolate('${index + 1}'),
                tone: QsPillTone.neutral,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  label,
                  style: QsType.micro(t).copyWith(
                    color: tone,
                    fontSize: 12.5,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
              Icon(icon, size: 18, color: tone),
            ],
          ),
          const SizedBox(height: QsSpace.sm),
          Text(
            question.text,
            textDirection: quizTextDirection(question.text),
            style: QsType.cardTitle(t).copyWith(fontSize: 15.5),
          ),
          if (question.imageUrl.trim().isNotEmpty) ...[
            const SizedBox(height: QsSpace.sm),
            _QuestionImage(imageUrl: question.imageUrl),
          ],
          const SizedBox(height: QsSpace.sm),
          if (essay) ...[
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(QsSpace.sm),
              decoration: BoxDecoration(
                color: t.paperDeep,
                borderRadius: BorderRadius.circular(QsRadius.tile),
                border: Border.all(color: t.line),
              ),
              child: Text(
                (answer ?? '').trim().isEmpty ? 'مفيش إجابة مكتوبة' : answer!,
                textDirection: quizTextDirection(answer ?? ''),
                style: QsType.small(t).copyWith(color: t.ink, height: 1.6),
              ),
            ),
            const SizedBox(height: QsSpace.sm),
          ],
          if (!essay)
            for (final row in [
              for (var i = 0; i < question.options.length; i++)
              (
                index: i,
                // The right option when the server revealed one; and the pick
                // itself when the verdict said it was right, so a check with
                // no reveal still marks what the learner got.
                right: i == revealedIndex ||
                    (verdict == true && i == correctIndex),
                chosenWrong: verdict == false && i == correctIndex,
              ),
          ])
            Padding(
              padding: const EdgeInsets.only(bottom: 5),
              child: Row(
                children: [
                  Icon(
                    row.right
                        ? Icons.check_circle_rounded
                        : (row.chosenWrong
                            ? Icons.cancel_rounded
                            : Icons.remove_rounded),
                    size: 15,
                    color: row.right
                        ? t.success
                        : (row.chosenWrong
                            ? t.brick
                            : t.inkFaint.withValues(alpha: .6)),
                  ),
                  const SizedBox(width: 7),
                  Expanded(
                    child: Text(
                      question.options[row.index],
                      textDirection:
                          quizTextDirection(question.options[row.index]),
                      style: QsType.small(t).copyWith(
                        color: row.right || row.chosenWrong ? t.ink : t.inkSoft,
                        fontWeight: row.right || row.chosenWrong
                            ? FontWeight.w800
                            : FontWeight.w600,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          // Wrong or never answered: after submit the right answer is
          // the learner's to read either way.
          if (verdict != true && revealText.isNotEmpty) ...[
            const SizedBox(height: QsSpace.sm),
            _AnswerRevealNote(correctAnswer: revealText, explanation: ''),
          ],
          if (explanationText.isNotEmpty) ...[
            const SizedBox(height: QsSpace.sm),
            Container(
              padding: const EdgeInsets.all(QsSpace.md),
              decoration: BoxDecoration(
                color: t.paperDeep,
                borderRadius: BorderRadius.circular(QsRadius.tile),
                border: Border.all(color: t.line),
              ),
              child: Text(
                explanationText,
                style: QsType.small(t).copyWith(height: 1.6),
              ),
            ),
          ],
          if (onRate != null) ...[
            const SizedBox(height: QsSpace.sm),
            _QuestionRatingRow(rating: rating, onRate: onRate!),
          ],
          if (!essay && explainer != null && explainAnswer.isNotEmpty) ...[
            const SizedBox(height: QsSpace.sm),
            AiExplainCard(
              questionText: question.text,
              options: question.options,
              correctAnswer: explainAnswer,
              explainer: explainer!,
            ),
          ],
        ],
      ),
    );
  }
}

/// A written answer. No options, no key, and no server verdict while the player
/// writes: the answer travels with the attempt and waits for a person.
class _EssayField extends StatefulWidget {
  const _EssayField({
    required this.page,
    required this.initialText,
    this.onChanged,
    this.enabled = true,
    this.essayGradingMode = 'manual',
  });

  final int page;
  final String initialText;
  final void Function(int page, String text)? onChanged;

  /// False once the clock ran out or the attempt is saving: the text
  /// stays readable, but nothing typed here could be kept.
  final bool enabled;
  final String essayGradingMode;

  @override
  State<_EssayField> createState() => _EssayFieldState();
}

class _EssayFieldState extends State<_EssayField> {
  late final TextEditingController _controller = TextEditingController(
    text: widget.initialText,
  );

  /// An English written answer typed into a fixed-RTL field renders
  /// its punctuation and numbers in the wrong order; the field
  /// follows the script actually being written.
  late TextDirection _direction = quizTextDirection(widget.initialText);

  @override
  void didUpdateWidget(covariant _EssayField oldWidget) {
    super.didUpdateWidget(oldWidget);
    // The answer changed outside the field (a reset, another paper in
    // the same slot) while the controller still shows the old text:
    // follow it. Typing is untouched — while the learner writes, the
    // controller no longer equals the previous initial text.
    if (widget.initialText != oldWidget.initialText &&
        _controller.text == oldWidget.initialText) {
      _controller.value = TextEditingValue(
        text: widget.initialText,
        selection: TextSelection.collapsed(offset: widget.initialText.length),
      );
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Align(
          alignment: AlignmentDirectional.centerStart,
          child: QsPill(
              label: 'سؤال مقالي — بيتصحح ${essayGradingAdverb(widget.essayGradingMode)}',
              icon: Icons.edit_note_rounded,
            tone: QsPillTone.brass,
          ),
        ),
        const SizedBox(height: QsSpace.sm),
        TextField(
          controller: _controller,
          enabled: widget.enabled,
          minLines: 4,
          maxLines: 10,
          maxLength: 4000,
          textDirection: _direction,
          onChanged: (value) {
            widget.onChanged?.call(widget.page, value);
            final direction = quizTextDirection(value);
            if (direction != _direction && mounted) {
              setState(() => _direction = direction);
            }
          },
          decoration: InputDecoration(
            hintText: 'اكتب إجابتك هنا…',
            alignLabelWithHint: true,
            // Disabled also while saving, when time has not run out:
            // say the answer is locked, not invent a reason.
            helperText: widget.enabled
                ? null
                : 'الإجابة اتقفلت على اللي اتكتب.',
          ),
        ),
      ],
    );
  }
}

/// Like/dislike one reviewed question. Optimistic: the tap lights at
/// once, a refused save puts the old mark back and says so.
class _QuestionRatingRow extends StatefulWidget {
  const _QuestionRatingRow({required this.rating, required this.onRate});

  final String? rating;
  final Future<void> Function(String rating) onRate;

  @override
  State<_QuestionRatingRow> createState() => _QuestionRatingRowState();
}

class _QuestionRatingRowState extends State<_QuestionRatingRow> {
  String? _rating;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _rating = widget.rating;
  }

  @override
  void didUpdateWidget(covariant _QuestionRatingRow oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!_busy) _rating = widget.rating;
  }

  Future<void> _tap(String rating) async {
    if (_busy || _rating == rating) return;
    final previous = _rating;
    setState(() {
      _rating = rating;
      _busy = true;
    });
    try {
      await widget.onRate(rating);
    } catch (error) {
      if (!mounted) return;
      setState(() => _rating = previous);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            error is MobileSessionException
              ? error.message
                : solveTransportFailureNote(error) != null
                    ? '${solveTransportFailureNote(error)}. تقييمك ما اتحفظش، وصّل النت وحاول مرة أخرى.'
                    : 'تعذر حفظ تقييمك للسؤال. حاول مرة أخرى.',
          ),
        ),
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    Widget choice(String value, IconData icon, String label) {
      final selected = _rating == value;
      return QsPressable(
        borderRadius: QsRadius.tile,
        onTap: () => _tap(value),
        semanticLabel: selected ? '$label، مختار' : label,
        child: AnimatedContainer(
          duration: QsMotion.press,
          curve: QsMotion.easeEnter,
          constraints: const BoxConstraints(minWidth: 72, minHeight: 44),
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
          decoration: BoxDecoration(
            color: selected ? t.primaryFill : t.paperDeep,
            borderRadius: BorderRadius.circular(QsRadius.tile),
            border: Border.all(color: selected ? t.brass : t.lineStrong),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(icon, size: 17, color: selected ? t.onPrimary : t.inkSoft),
              const SizedBox(width: 6),
              Text(
                label,
                  style: QsType.micro(t).copyWith(
                    color: selected ? t.onPrimary : t.inkSoft,
                    fontWeight: FontWeight.w800,
                ),
              ),
            ],
          ),
        ),
      );
    }

    return Row(
      children: [
        Expanded(
          child: Text(
            'السؤال ده كان كويس؟',
            style: QsType.small(t).copyWith(fontWeight: FontWeight.w800),
          ),
        ),
        choice('like', Icons.thumb_up_alt_outlined, 'عجبني'),
        const SizedBox(width: QsSpace.sm),
        choice('dislike', Icons.thumb_down_alt_outlined, 'مش عجبني'),
      ],
    );
  }
}

/// The quiz's share link; [challenge] carries the web's
/// `&challenge=true` framing so the next opener lands in the challenge.
String quizChallengeUrl(String quizId, {bool challenge = true}) =>
    'https://quiz-space.live/?quiz=${Uri.encodeQueryComponent(quizId.trim())}'
    '${challenge ? '&challenge=true' : ''}';

/// The shareable result text: the honest line, the quiz name, and —
/// when the quiz id is known — the link back, framed as a challenge
/// when this attempt answered one.
String resultShareText({
  required String quizTitle,
  required int score,
  required int total,
  required bool pendingEssay,
  String quizId = '',
  bool challenge = false,
}) {
  final safeTotal = total < 0 ? 0 : total;
  final safeScore = score < 0 || safeTotal == 0
      ? 0
      : (score > safeTotal ? safeTotal : score);
  final percent =
      safeTotal > 0 ? (safeScore * 100 / safeTotal).round().clamp(0, 100) : 0;
  final link = quizId.trim().isEmpty
      ? ''
      : ' ${quizChallengeUrl(quizId, challenge: challenge)}';
  if (pendingEssay) {
    // An all-essay paper has no objective part to quote «0 من 0» from.
    if (safeTotal == 0) {
      return 'خلصت اختبار «$quizTitle» على QuizSpace، والأسئلة المقالية بانتظار التصحيح.$link';
    }
    return 'خلصت اختبار «$quizTitle» على QuizSpace، والأسئلة المقالية بانتظار التصحيح. '
        'في الجزء الموضوعي جبت $safeScore من $safeTotal.$link';
  }
  if (challenge) {
    return 'قبلت التحدي وجبت $safeScore من $safeTotal ($percent%) في اختبار «$quizTitle» على QuizSpace. '
        'دورك تجيب أعلى مني${link.isEmpty ? '.' : ':$link'}';
  }
  return 'جبت $safeScore من $safeTotal ($percent%) في اختبار «$quizTitle» على QuizSpace. جرّبه وقولّي جبت كام.$link';
}

String _escapeHtml(String value) => value
    .replaceAll('&', '&amp;')
    .replaceAll('<', '&lt;')
    .replaceAll('>', '&gt;')
    .replaceAll('"', '&quot;');

/// A printable HTML copy of the result and review. Named HTML wherever
/// it is offered; the app has no PDF package and does not pretend.
String printableResultHtml({
  required QuizDetailModel quiz,
  required List<String?> answers,
  required Map<int, bool> verdicts,
  required Map<int, String> correctAnswers,
  Map<int, QuizAnswerCheck> reveals = const {},
  required Set<int> essayQuestions,
  required int score,
  required int total,
  bool pendingEssay = false,
}) {
  final safeTotal = total < 0 ? 0 : total;
  final safeScore = score < 0 || safeTotal == 0
      ? 0
      : (score > safeTotal ? safeTotal : score);
  final buffer = StringBuffer()
    ..writeln('<!DOCTYPE html>')
    ..writeln('<html lang="ar" dir="rtl"><head><meta charset="utf-8">')
    ..writeln('<title>${_escapeHtml(quiz.title)} — نتيجتي</title>')
    ..writeln(
        '<style>body{font-family:sans-serif;background:#F7F0DF;color:#123B2F;'
        'max-width:720px;margin:24px auto;padding:0 16px;line-height:1.8}'
        'h1{font-size:22px}.q{background:#FCF7EA;border:1px solid #A87F33;'
        'border-radius:12px;padding:14px 16px;margin:12px 0}'
        '.ok{color:#1E7A4F;font-weight:700}.bad{color:#B3402A;font-weight:700}'
      '.wait{color:#A87F33;font-weight:700}</style></head><body>',
    )
    ..writeln('<h1>${_escapeHtml(quiz.title)}</h1>')
    ..writeln(
      pendingEssay
          ? (safeTotal > 0
              ? '<p>النتيجة في الجزء الموضوعي: $safeScore من $safeTotal — والأسئلة المقالية بانتظار التصحيح</p>'
              : '<p>الأسئلة المقالية بانتظار التصحيح</p>')
          : '<p>النتيجة: $safeScore من $safeTotal</p>',
    );
  for (var index = 0; index < quiz.questions.length; index++) {
    final question = quiz.questions[index];
    final answer = index < answers.length ? answers[index] : null;
    final essay = essayQuestions.contains(index) || question.isEssay;
    final verdict = verdicts[index];
    // A graded essay carries a verdict like any other question: the
    // printable copy must not keep it «في انتظار التصحيح» forever.
    final state = essay && verdict == null
        ? ((answer ?? '').trim().isEmpty
            ? 'مفيش إجابة مكتوبة'
            : '<span class="wait">في انتظار التصحيح</span>')
        : verdict == null
            ? (answer == null ? 'مفيش إجابة' : 'مش متأكدين من الإجابة')
            : verdict
                ? '<span class="ok">إجابة صحيحة</span>'
                : '<span class="bad">إجابة غير صحيحة</span>';
    buffer
      ..writeln('<div class="q">')
      ..writeln(
        '<p><strong>${index + 1}. ${_escapeHtml(question.text)}</strong> — $state</p>',
      );
    final image = question.imageUrl.trim();
    if (image.startsWith('http://') || image.startsWith('https://')) {
      buffer.writeln(
        '<p><img src="${_escapeHtml(image)}" alt="صورة السؤال" '
        'style="max-width:100%"></p>',
      );
    }
    if ((answer ?? '').trim().isNotEmpty) {
      buffer.writeln('<p>إجابتي: ${_escapeHtml(answer!.trim())}</p>');
    }
    // The review read may never have landed; the reveal the check
    // already handed over is the same right answer the screen shows.
    final revealed = reveals[index]?.correctAnswer ?? '';
    final correct = (correctAnswers[index] ?? '').isNotEmpty
        ? correctAnswers[index]!
        : revealed;
    if (!essay && correct.isNotEmpty && verdict != true) {
      buffer.writeln('<p>الإجابة الصحيحة: ${_escapeHtml(correct)}</p>');
    }
    if (question.explanation.isNotEmpty) {
      buffer.writeln('<p>الشرح: ${_escapeHtml(question.explanation)}</p>');
    }
    buffer.writeln('</div>');
  }
  buffer.writeln('<p>QuizSpace — quiz-space.live</p></body></html>');
  return buffer.toString();
}

/// The story card: rendered locally on the paper sheet, saved as a PNG
/// to the app documents, with the share text one tap away. No share
/// package exists in the app, so saving + copying is the honest pair.
class _ResultShareSheet extends StatefulWidget {
  const _ResultShareSheet({
    required this.quizTitle,
    required this.score,
    required this.total,
    required this.pendingEssay,
    required this.onCopyText,
  });

  final String quizTitle;
  final int score;
  final int total;
  final bool pendingEssay;
  final Future<void> Function() onCopyText;

  @override
  State<_ResultShareSheet> createState() => _ResultShareSheetState();
}

class _ResultShareSheetState extends State<_ResultShareSheet> {
  final GlobalKey _cardKey = GlobalKey();
  bool _saving = false;
  String? _savedNote;

  Future<void> _saveImage() async {
    if (_saving) return;
    setState(() {
      _saving = true;
      _savedNote = null;
    });
    try {
      final boundary =
          _cardKey.currentContext?.findRenderObject() as RenderRepaintBoundary?;
      if (boundary == null) throw StateError('no boundary');
      final image = await boundary.toImage(pixelRatio: 3);
      final ByteData? data;
      try {
        data = await image.toByteData(format: ui.ImageByteFormat.png);
      } finally {
        image.dispose();
      }
      if (data == null) throw StateError('no png');
      final directory = await getApplicationDocumentsDirectory();
      final file = File(
        '${directory.path}/quizspace-result-${DateTime.now().millisecondsSinceEpoch}.png',
      );
      await file.writeAsBytes(data.buffer.asUint8List(), flush: true);
      if (!mounted) return;
      setState(
        () => _savedNote =
            'اتحفظت بطاقة النتيجة كصورة في ملفات التطبيق. انسخ النص كمان والصقه معاها في أي مكان تشاركه فيه.',
      );
    } catch (_) {
      if (mounted) {
        setState(
          () => _savedNote =
              'تعذر حفظ الصورة على الجهاز. انسخ نص النتيجة وشاركه بيه.',
        );
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    final safeTotal = widget.total < 0 ? 0 : widget.total;
    final safeScore = widget.score < 0 || safeTotal == 0
        ? 0
        : (widget.score > safeTotal ? safeTotal : widget.score);
    final percent = safeTotal > 0
        ? (safeScore * 100 / safeTotal).round().clamp(0, 100)
        : 0;
    return SingleChildScrollView(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('بطاقة نتيجتك', style: QsType.title(t)),
          const SizedBox(height: QsSpace.md),
          Center(
            child: RepaintBoundary(
              key: _cardKey,
              child: Container(
                width: 300,
                padding: const EdgeInsets.all(QsSpace.lg),
                decoration: BoxDecoration(
                  color: t.paper,
                  borderRadius: BorderRadius.circular(QsRadius.card),
                  border: Border.all(color: t.brass, width: 1.6),
                  boxShadow: t.hardShadow(dx: 3, dy: 3),
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    QsStamp(
                      text: widget.pendingEssay
                          ? 'بانتظار التصحيح'
                          : 'أكملت الاختبار',
                      brass: true,
                    ),
                    const SizedBox(height: QsSpace.md),
                    Text(
                      widget.quizTitle,
                      textAlign: TextAlign.center,
                      style: QsType.cardTitle(t).copyWith(height: 1.6),
                    ),
                    const SizedBox(height: QsSpace.md),
                    // All-essay paper still being marked: a 0% card
                    // would read as a failing mark that does not exist.
                    if (widget.pendingEssay && safeTotal == 0)
                      Text(
                        'بانتظار التصحيح',
                        style: QsType.metric(
                          t,
                        ).copyWith(fontSize: 28, color: t.accent),
                      )
                    else ...[
                      Text(
                        qsIsolate('$percent%'),
                        style: QsType.metric(
                          t,
                        ).copyWith(fontSize: 44, color: t.accent),
                      ),
                      Text(
                        '$safeScore من أصل $safeTotal صحيح',
                        style: QsType.small(
                          t,
                        ).copyWith(fontWeight: FontWeight.w800),
                      ),
                    ],
                    const SizedBox(height: QsSpace.md),
                    Text(
                      'QuizSpace',
                      style: QsType.micro(
                        t,
                      ).copyWith(fontWeight: FontWeight.w800),
                    ),
                  ],
                ),
              ),
            ),
          ),
          const SizedBox(height: QsSpace.lg),
          QsPrimaryButton(
            label: _saving ? 'بيتحفظ...' : 'احفظ البطاقة كصورة',
            icon: Icons.image_rounded,
            busy: _saving,
            onPressed: _saving ? null : _saveImage,
          ),
          const SizedBox(height: QsSpace.sm),
          QsGhostButton(
            label: 'انسخ نص النتيجة',
            icon: Icons.copy_rounded,
            onPressed: () => widget.onCopyText(),
          ),
          if (_savedNote != null) ...[
            const SizedBox(height: QsSpace.md),
            Text(_savedNote!, style: QsType.small(t).copyWith(height: 1.6)),
          ],
        ],
      ),
    );
  }
}
