import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../data/quizspace_repository.dart';
import '../design/qs_motion.dart';
import '../design/qs_tokens.dart';
import '../design/qs_widgets.dart';
import '../models/parity_depth3_models.dart';

/// «امتحان تجريبي»: the web MockExamPanel on the phone — pick a subject,
/// a size and a clock, answer under time, then read the scored review.
/// The questions are dealt and scored on the server (the app never holds
/// a key), so the review's correct answers arrive only at the finish,
/// exactly when the web shows them.
class MockExamScreen extends StatefulWidget {
  const MockExamScreen({super.key, required this.repository});

  final QuizSpaceRepository repository;

  @override
  State<MockExamScreen> createState() => _MockExamScreenState();
}

enum _Phase { setup, running, result }

class _MockExamScreenState extends State<MockExamScreen>
    with WidgetsBindingObserver {
  List<MockExamSubject> _subjects = const [];
  int _allCount = 0;
  bool _loading = true;
  String? _error;

  String _subject = '__all__';
  int _count = 10;
  int _minutes = 10;
  bool _minutesTouched = false;

  _Phase _phase = _Phase.setup;
  MockExamSession? _session;
  final Map<int, int> _answers = {};
  int _index = 0;
  int _secondsLeft = 0;
  Timer? _timer;

  /// Wall-clock deadline for the running exam. The old tick-counted
  /// clock paused whenever the app was backgrounded (timers stop), so
  /// leaving the app handed back free minutes; remaining time is now
  /// always derived from this instant, including on resume.
  DateTime? _deadline;

  /// Monotonic companion to [_deadline]: moving the device clock
  /// backwards must not hand back exam time, so the remaining time
  /// is the smaller of the wall-clock and stopwatch readings.
  final Stopwatch _clock = Stopwatch();
  int _examSeconds = 0;
  int _loadGeneration = 0;
  bool _starting = false;
  bool _scoring = false;

  /// Clock ran out: answers freeze; a failed scoring can only be
  /// retried as-is, never edited past the limit.
  bool _timeExpired = false;
  MockExamResult? _result;
  String? _runError;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _loadSubjects();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _timer?.cancel();
    _clock.stop();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // Timers do not run in the background; the deadline does. On the
    // way back, re-derive the clock at once instead of waiting for
    // the next tick — an exam whose time ran out while the app was
    // away expires (and submits) immediately on resume.
    if (state == AppLifecycleState.resumed) _syncClock();
  }

  int get _available => _subject == '__all__'
      ? _allCount
      : _subjects
          .where((subject) => subject.subject == _subject)
          .fold(0, (sum, subject) => sum + subject.questionCount);

  int get _effectiveCount => mockExamClampCount(_count, _available);

  Future<void> _loadSubjects() async {
    final generation = ++_loadGeneration;
    setState(() {
      _loading = _subjects.isEmpty && _allCount == 0;
      _error = null;
    });
    try {
      final loaded = await widget.repository.loadMockExamSubjects();
      if (!mounted || generation != _loadGeneration) return;
      final sanitized =
          mockExamSanitizeSubjects(loaded.subjects, loaded.allQuestionCount);
      setState(() {
        _subjects = sanitized.subjects;
        _allCount = sanitized.allCount;
        // A refresh can retire the picked subject (or empty it):
        // keeping it selected dead-ended setup on 0 available with
        // no chip lit, even while other subjects had questions.
        if (_phase == _Phase.setup) {
          _subject = mockExamResolveSubject(_subject, _subjects);
        }
        _loading = false;
        _error = null;
        if (!_minutesTouched && _phase == _Phase.setup) {
          _minutes = mockExamDefaultMinutes(_effectiveCount);
        }
      });
    } catch (error) {
      if (!mounted || generation != _loadGeneration) return;
      final message = error is MobileSessionException
          ? error.message
          : 'تعذر تحميل مواد الامتحان التجريبي دلوقتي. حاول مرة أخرى.';
      setState(() {
        _loading = false;
        // A failed refresh keeps the setup already on screen; only a
        // first load with nothing to show gets the full error state.
        if (_phase != _Phase.setup) {
          // A stale setup refresh must not paint its failure over a
          // running exam or its result.
        } else if (_subjects.isEmpty && _allCount == 0) {
          _error = message;
        } else {
          _runError = message;
        }
      });
    }
  }

  void _pickSubject(String subject) {
    if (_starting) return;
    setState(() {
      _subject = subject;
      if (!_minutesTouched) {
        _minutes = mockExamDefaultMinutes(_effectiveCount);
      }
    });
  }

  void _pickCount(int count) {
    if (_starting) return;
    setState(() {
      _count = count;
      if (!_minutesTouched) {
        _minutes = mockExamDefaultMinutes(_effectiveCount);
      }
    });
  }

  Future<void> _start() async {
    if (_starting || _effectiveCount == 0) return;
    // Capture the setup as tapped: a subjects refresh landing while
    // the exam is being dealt must not change its size or clock.
    final subject = _subject;
    final count = _effectiveCount;
    final capturedMinutes = _minutes < 1 ? 1 : _minutes;
    final minutesTouched = _minutesTouched;
    setState(() {
      _starting = true;
      _runError = null;
    });
    try {
      final session = await widget.repository.startMockExam(
        subject: subject,
        count: count,
      );
      if (!mounted) return;
      if (!mockExamSessionUsable(session)) {
        // A dealt-but-empty paper (pool emptied between setup and
        // dealing, or every question filtered as malformed) used to
        // enter «running» with nothing on screen and no way out but
        // the clock. Stay on setup and say so.
        setState(() {
          _starting = false;
          _runError =
              'الخادم ما بعتش أسئلة للامتحان ده، فما بدأش. جرّب مادة تانية أو حدّث القائمة.';
        });
        return;
      }
      // The pool can shrink between setup and dealing: an untouched
      // default clock rescales to the paper actually dealt (one
      // minute per question), a hand-set clock stays as set.
      final minutes = mockExamDealtMinutes(
        capturedMinutes: capturedMinutes,
        minutesTouched: minutesTouched,
        dealtCount: session.questions.length,
      );
      setState(() {
        _session = session;
        _minutes = minutes;
        _answers.clear();
        _index = 0;
        _result = null;
        _phase = _Phase.running;
        _secondsLeft = minutes * 60;
        _examSeconds = _secondsLeft;
        _deadline = DateTime.now().add(Duration(seconds: _secondsLeft));
        _timeExpired = false;
        _starting = false;
        // A setup refresh that failed while the paper was being
        // dealt must not paint its banner over the running exam.
        _runError = null;
      });
      _clock
        ..reset()
        ..start();
      _startTimer();
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _starting = false;
        _runError = error is MobileSessionException
            ? error.message
            : 'تعذر تجهيز الامتحان دلوقتي. حاول مرة أخرى.';
      });
    }
  }

  void _startTimer() {
    _timer?.cancel();
    if (_secondsLeft <= 0) return;
    _timer = Timer.periodic(const Duration(milliseconds: 250), (_) {
      _syncClock();
    });
  }

  /// Re-derive the remaining time from the deadline. Called by the
  /// ticker and on resume; expiry freezes answers and submits once
  /// (a scoring already in flight is left to land on its own).
  void _syncClock() {
    if (!mounted || _phase != _Phase.running) return;
    final deadline = _deadline;
    if (deadline == null) return;
    final left = mockExamSecondsLeft(
      deadline: deadline,
      now: DateTime.now(),
      elapsed: _clock.elapsed,
      durationSeconds: _examSeconds,
    );
    if (left > 0) {
      if (left != _secondsLeft) setState(() => _secondsLeft = left);
      return;
    }
    _timer?.cancel();
    if (!_timeExpired || _secondsLeft != 0) {
      setState(() {
        _secondsLeft = 0;
        _timeExpired = true;
      });
    }
    if (!_scoring) _finish();
  }

  Future<void> _finish() async {
    final session = _session;
    if (session == null || _scoring || _phase != _Phase.running) return;
    // The clock keeps running while scoring is in flight: cancelling
    // it here meant a failed scoring handed back unlimited time.
    setState(() {
      _scoring = true;
      _runError = null;
    });
    try {
      final result = await widget.repository.scoreMockExam(
        sessionId: session.sessionId,
        answers: mockExamAnswerPayload(session.questions, _answers),
      );
      if (!mounted) return;
      _timer?.cancel();
      _clock.stop();
      _deadline = null;
      setState(() {
        _result = result;
        _phase = _Phase.result;
        _scoring = false;
      });
    } catch (error) {
      if (!mounted) return;
      // If the deadline passed while scoring was in flight, the retry
      // is resubmit-as-is: answers stay frozen past the limit.
      final deadline = _deadline;
      final expired = deadline != null &&
          mockExamSecondsLeft(
                deadline: deadline,
                now: DateTime.now(),
                elapsed: _clock.elapsed,
                durationSeconds: _examSeconds,
              ) ==
              0;
      if (expired) {
        _timer?.cancel();
        _clock.stop();
      }
      setState(() {
        _scoring = false;
        if (expired) {
          _secondsLeft = 0;
          _timeExpired = true;
        }
        _runError = error is MobileSessionException
            ? error.message
            : 'تعذر تصحيح الامتحان دلوقتي. إجاباتك لسه هنا، دوس تسليم تاني.';
      });
    }
  }

  void _reset() {
    _timer?.cancel();
    _clock
      ..stop()
      ..reset();
    _deadline = null;
    _examSeconds = 0;
    setState(() {
      _phase = _Phase.setup;
      // A refresh that landed during the exam may have retired the
      // picked subject; setup must not reopen dead on 0 available.
      _subject = mockExamResolveSubject(_subject, _subjects);
      if (!_minutesTouched) {
        _minutes = mockExamDefaultMinutes(_effectiveCount);
      }
      _session = null;
      _result = null;
      _answers.clear();
      _index = 0;
      _secondsLeft = 0;
      _starting = false;
      _scoring = false;
      _timeExpired = false;
      _runError = null;
    });
  }

  @override
  Widget build(BuildContext context) {
    return MockExamView(
      loading: _loading,
      error: _error,
      subjects: _subjects,
      allCount: _allCount,
      subject: _subject,
      count: _count,
      minutes: _minutes,
      available: _available,
      effectiveCount: _effectiveCount,
      phase: switch (_phase) {
        _Phase.setup => MockExamPhase.setup,
        _Phase.running => MockExamPhase.running,
        _Phase.result => MockExamPhase.result,
      },
      questions: _session?.questions ?? const [],
      answers: _answers,
      index: _index,
      secondsLeft: _secondsLeft,
      starting: _starting,
      scoring: _scoring,
      result: _result,
      runError: _runError,
      timeExpired: _timeExpired,
      onRetryLoad: _loadSubjects,
      onRefreshLoad: _loadSubjects,
      onPickSubject: _pickSubject,
      onPickCount: _pickCount,
      onMinutesChanged: (minutes) {
        if (_starting) return;
        final clamped = minutes.clamp(1, 180);
        // Tapping past a bound changes nothing; marking the clock
        // hand-set there silently stopped the default tracking the
        // question count from then on.
        if (clamped == _minutes) return;
        setState(() {
          _minutes = clamped;
          _minutesTouched = true;
        });
      },
      onStart: _start,
      onAnswer: (questionIndex, optionIndex) {
        // Frozen while scoring is in flight (the snapshot already
        // left) and after the clock runs out.
        if (_phase != _Phase.running || _scoring || _timeExpired) return;
        final questions = _session?.questions ?? const [];
        if (questionIndex < 0 || questionIndex >= questions.length) return;
        if (optionIndex < 0 ||
            optionIndex >= questions[questionIndex].options.length) {
          return;
        }
        setState(() => _answers[questionIndex] = optionIndex);
      },
      onGoTo: (index) {
        final total = _session?.questions.length ?? 0;
        if (total == 0) return;
        setState(() => _index = index.clamp(0, total - 1));
      },
      onFinish: _finish,
      onReset: _reset,
    );
  }
}

enum MockExamPhase { setup, running, result }

/// Pure view for the capture harness and tests. Stateful only for
/// its own one-at-a-time guards (unanswered-submit confirmation,
/// paper copy); every exam fact still arrives from the screen.
class MockExamView extends StatefulWidget {
  const MockExamView({
    super.key,
    required this.loading,
    required this.error,
    required this.subjects,
    required this.allCount,
    required this.subject,
    required this.count,
    required this.minutes,
    required this.available,
    required this.effectiveCount,
    required this.phase,
    required this.questions,
    required this.answers,
    required this.index,
    required this.secondsLeft,
    required this.starting,
    required this.scoring,
    required this.result,
    required this.runError,
    this.timeExpired = false,
    required this.onRetryLoad,
    this.onRefreshLoad,
    required this.onPickSubject,
    required this.onPickCount,
    required this.onMinutesChanged,
    required this.onStart,
    required this.onAnswer,
    required this.onGoTo,
    required this.onFinish,
    required this.onReset,
  });

  final bool loading;
  final String? error;
  final List<MockExamSubject> subjects;
  final int allCount;
  final String subject;
  final int count;
  final int minutes;
  final int available;
  final int effectiveCount;
  final MockExamPhase phase;
  final List<MockExamQuestion> questions;
  final Map<int, int> answers;
  final int index;
  final int secondsLeft;
  final bool starting;
  final bool scoring;
  final MockExamResult? result;
  final String? runError;
  final bool timeExpired;
  final VoidCallback onRetryLoad;

  /// Awaited by pull-to-refresh so its spinner tracks the real load;
  /// without it the indicator vanished the instant the pull ended
  /// while the subjects were still in flight.
  final Future<void> Function()? onRefreshLoad;
  final ValueChanged<String> onPickSubject;
  final ValueChanged<int> onPickCount;
  final ValueChanged<int> onMinutesChanged;
  final VoidCallback onStart;
  final void Function(int questionIndex, int optionIndex) onAnswer;
  final ValueChanged<int> onGoTo;
  final VoidCallback onFinish;
  final VoidCallback onReset;

  static const _countChoices = [5, 10, 20, 30];

  @override
  State<MockExamView> createState() => _MockExamViewState();
}

class _MockExamViewState extends State<MockExamView> {
  bool _confirmOpen = false;
  bool _copying = false;

  // Field shorthands so the view body reads as it did when stateless.
  bool get loading => widget.loading;
  String? get error => widget.error;
  List<MockExamSubject> get subjects => widget.subjects;
  int get allCount => widget.allCount;
  String get subject => widget.subject;
  int get count => widget.count;
  int get minutes => widget.minutes;
  int get available => widget.available;
  int get effectiveCount => widget.effectiveCount;
  MockExamPhase get phase => widget.phase;
  List<MockExamQuestion> get questions => widget.questions;
  Map<int, int> get answers => widget.answers;
  int get index => widget.index;
  int get secondsLeft => widget.secondsLeft;
  bool get starting => widget.starting;
  bool get scoring => widget.scoring;
  MockExamResult? get result => widget.result;
  String? get runError => widget.runError;
  bool get timeExpired => widget.timeExpired;
  VoidCallback get onRetryLoad => widget.onRetryLoad;
  ValueChanged<String> get onPickSubject => widget.onPickSubject;
  ValueChanged<int> get onPickCount => widget.onPickCount;
  ValueChanged<int> get onMinutesChanged => widget.onMinutesChanged;
  VoidCallback get onStart => widget.onStart;
  void Function(int, int) get onAnswer => widget.onAnswer;
  ValueChanged<int> get onGoTo => widget.onGoTo;
  VoidCallback get onFinish => widget.onFinish;
  VoidCallback get onReset => widget.onReset;

  /// Manual submit with blanks left asks first — an accidental tap
  /// used to hand in a half-empty paper with no way back. The clock
  /// expiring (or a frozen resubmit after expiry) never asks.
  Future<void> _requestFinish() async {
    if (scoring || _confirmOpen) return;
    final unanswered = mockExamUnansweredCount(questions, answers);
    if (unanswered <= 0 || timeExpired) {
      onFinish();
      return;
    }
    _confirmOpen = true;
    try {
      final confirmed = await QsDialog.show<bool>(
        context,
        builder: (_) => _UnansweredSubmitDialog(unanswered: unanswered),
      );
      // The clock can expire (and auto-submit, even land the result)
      // while this dialog sits open; its «سلّم برضه» must not submit
      // a second time over that. But when that auto-submit failed,
      // the frozen paper still needs its resubmit — confirming here
      // is exactly that, not a second live submission.
      if (confirmed == true &&
          mounted &&
          phase == MockExamPhase.running &&
          !scoring) {
        onFinish();
      }
    } finally {
      _confirmOpen = false;
    }
  }

  Future<void> _copyPaper(MockExamResult scored) async {
    if (_copying) return;
    setState(() => _copying = true);
    try {
      await copyMockExamPaper(questions: questions, result: scored);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('اتنسخت النسخة الورقية')),
        );
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
              content: Text('تعذر نسخ النسخة الورقية دلوقتي. حاول مرة أخرى.')),
        );
      }
    } finally {
      if (mounted) setState(() => _copying = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final list = ListView(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsetsDirectional.fromSTEB(
          QsSpace.page, QsSpace.lg, QsSpace.page, QsSpace.xl),
      children: [
        if (Navigator.of(context).canPop()) const _BackRow(),
        const QsRise(
          child: QsSectionHeader(
            title: 'امتحان تجريبي',
            subtitle:
                'اختر مادة وعدد الأسئلة والوقت، ثم اختبر نفسك كأنه امتحان حقيقي.',
          ),
        ),
        const SizedBox(height: QsSpace.md),
        if (loading)
          const QsCatalogSkeleton(cards: 3, label: 'بنجهّز بنك الأسئلة…')
        else if (error != null)
          QsErrorState(
            title: 'تعذّر تحميل الامتحان التجريبي',
            body: error!,
            onRetry: onRetryLoad,
          )
        else
          switch (phase) {
            MockExamPhase.setup => _setup(context),
            MockExamPhase.running => _running(context),
            MockExamPhase.result => _resultView(context),
          },
      ],
    );
    return QsPaper(
      // Pull-to-refresh only on setup (stale subject counts); during
      // the exam a stray pull must never reload anything.
      child: phase == MockExamPhase.setup && !loading
          ? RefreshIndicator(
              onRefresh: widget.onRefreshLoad ??
                  () async => onRetryLoad(),
              child: list,
            )
          : list,
    );
  }

  Widget _setup(BuildContext context) {
    final t = context.qs;
    if (allCount == 0) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (runError != null) ...[
            _RunError(message: runError!),
            const SizedBox(height: QsSpace.md),
          ],
          const QsEmptyState(
            icon: Icons.fact_check_outlined,
            title: 'لا توجد أسئلة عامة كافية بعد',
            body:
                'الامتحان التجريبي بيتعمل من أسئلة الاختبارات العامة. حل أو انشر اختبارات، وارجع هنا.',
          ),
        ],
      );
    }
    final choices = [
      for (final choice in MockExamView._countChoices)
        if (choice <= available) choice,
      if (available > 0 &&
          available < 30 &&
          !MockExamView._countChoices.contains(available))
        available,
    ];
    return QsCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('المادة', style: QsType.cardTitle(t).copyWith(fontSize: 15)),
          const SizedBox(height: QsSpace.sm),
          // Two even columns. A free-wrap of chips of different widths made
          // every row start at a different place, so the block zigzagged.
          LayoutBuilder(builder: (context, constraints) {
            const gap = QsSpace.sm;
            final column = (constraints.maxWidth - gap) / 2;
            final chips = <(String, Widget)>[
              (
                'كل المواد',
                _ChoiceChip(
                  label: 'كل المواد',
                  detail: '$allCount سؤال',
                  selected: subject == '__all__',
                  onTap: () => onPickSubject('__all__'),
                )
              ),
              for (final entry in subjects)
                (
                  entry.label,
                  _ChoiceChip(
                    label: entry.label,
                    detail: '${entry.questionCount} سؤال',
                    selected: subject == entry.subject,
                    onTap: () => onPickSubject(entry.subject),
                  )
                ),
            ];
            return Wrap(
              spacing: gap,
              runSpacing: gap,
              children: [
                // A subject too long for half a row takes the whole row rather
                // than being cut to a stub.
                for (final (label, chip) in chips)
                  SizedBox(
                    width: label.characters.length > 14
                        ? constraints.maxWidth
                        : column,
                    child: chip,
                  ),
              ],
            );
          }),
          const SizedBox(height: QsSpace.lg),
          Text('عدد الأسئلة',
              style: QsType.cardTitle(t).copyWith(fontSize: 15)),
          const SizedBox(height: QsSpace.sm),
          Wrap(
            spacing: QsSpace.sm,
            runSpacing: QsSpace.sm,
            children: [
              for (final choice in choices)
                _ChoiceChip(
                  label: '$choice',
                  selected: effectiveCount == choice,
                  onTap: () => onPickCount(choice),
                ),
            ],
          ),
          const SizedBox(height: QsSpace.lg),
          Row(
            children: [
              Icon(Icons.schedule_rounded, size: 20, color: t.accent),
              const SizedBox(width: QsSpace.sm),
              Expanded(
                child: Text('الوقت بالدقائق',
                    style: QsType.cardTitle(t).copyWith(fontSize: 15)),
              ),
              _MinuteStepper(
                minutes: minutes,
                onChanged: onMinutesChanged,
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            'الافتراضي دقيقة لكل سؤال، زي الموقع بالظبط. لما الوقت يخلص الامتحان بيتسلّم لوحده.',
            style: QsType.small(t),
          ),
          if (runError != null) ...[
            const SizedBox(height: QsSpace.md),
            _RunError(message: runError!),
          ],
          const SizedBox(height: QsSpace.lg),
          QsPrimaryButton(
            label: starting
                ? 'بنجهّز الامتحان…'
                : 'ابدأ الامتحان ($effectiveCount سؤال)',
            icon: starting ? null : Icons.play_arrow_rounded,
            busy: starting,
            onPressed: effectiveCount == 0 || starting ? null : onStart,
          ),
        ],
      ),
    );
  }

  Widget _running(BuildContext context) {
    final t = context.qs;
    if (questions.isEmpty) return const SizedBox.shrink();
    final currentIndex = index.clamp(0, questions.length - 1);
    final current = questions[currentIndex];
    final answeredCount =
        questions.length - mockExamUnansweredCount(questions, answers);
    final urgent = secondsLeft <= 60;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                'سؤال ${currentIndex + 1} من ${questions.length}',
                style: QsType.cardTitle(t).copyWith(fontSize: 15),
              ),
            ),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
              decoration: BoxDecoration(
                color: urgent
                    ? t.brick.withValues(alpha: t.isDark ? .18 : .10)
                    : t.paperRaised,
                borderRadius: BorderRadius.circular(999),
                border: Border.all(color: urgent ? t.brick : t.lineStrong),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.schedule_rounded,
                      size: 16, color: urgent ? t.brick : t.inkSoft),
                  const SizedBox(width: 5),
                  Text(
                    mockExamClock(secondsLeft),
                    style: QsType.body(t).copyWith(
                      color: urgent ? t.brick : t.ink,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
        const SizedBox(height: QsSpace.sm),
        QsProgressBar(
          value: answeredCount,
          total: questions.length,
          remainingLabel: '$answeredCount من ${questions.length} تمت الإجابة',
        ),
        const SizedBox(height: QsSpace.md),
        QsCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (current.quizTitle.isNotEmpty) ...[
                Text(current.quizTitle,
                    style: QsType.micro(t).copyWith(
                        color: t.brassDeep, fontWeight: FontWeight.w800)),
                const SizedBox(height: 6),
              ],
              QsBidiText(
                current.text,
                style: QsType.body(t).copyWith(fontSize: 16, height: 1.7),
              ),
              const SizedBox(height: QsSpace.md),
              for (var optionIndex = 0;
                  optionIndex < current.options.length;
                  optionIndex++) ...[
                if (optionIndex > 0) const SizedBox(height: QsSpace.sm),
                _OptionTile(
                  label: current.options[optionIndex],
                  selected: answers[currentIndex] == optionIndex,
                  onTap: () => onAnswer(currentIndex, optionIndex),
                ),
              ],
            ],
          ),
        ),
        const SizedBox(height: QsSpace.md),
        Row(
          children: [
            Expanded(
              child: QsGhostButton(
                label: 'السابق',
                icon: Icons.arrow_forward_rounded,
                onPressed:
                    currentIndex == 0 ? null : () => onGoTo(currentIndex - 1),
              ),
            ),
            const SizedBox(width: QsSpace.sm),
            Expanded(
              child: currentIndex < questions.length - 1
                  ? QsGhostButton(
                      label: 'التالي',
                      icon: Icons.arrow_back_rounded,
                      onPressed: () => onGoTo(currentIndex + 1),
                    )
                  : QsPrimaryButton(
                      label: scoring ? 'بيتصحح…' : 'إنهاء وتسليم',
                      icon: scoring ? null : Icons.fact_check_rounded,
                      busy: scoring,
                      onPressed: scoring ? null : _requestFinish,
                    ),
            ),
          ],
        ),
        if (currentIndex < questions.length - 1) ...[
          const SizedBox(height: QsSpace.sm),
          QsGhostButton(
            label: scoring ? 'بيتصحح…' : 'إنهاء وتسليم دلوقتي',
            icon: Icons.fact_check_rounded,
            onPressed: scoring ? null : _requestFinish,
          ),
        ],
        const SizedBox(height: QsSpace.md),
        Wrap(
          spacing: 6,
          runSpacing: 6,
          children: [
            for (var i = 0; i < questions.length; i++)
              _QuestionDot(
                number: i + 1,
                current: i == currentIndex,
                answered: mockExamAnswerValid(questions, answers, i),
                onTap: () => onGoTo(i),
              ),
          ],
        ),
        if (runError != null) ...[
          const SizedBox(height: QsSpace.md),
          _RunError(message: runError!),
        ],
      ],
    );
  }

  Widget _resultView(BuildContext context) {
    final t = context.qs;
    final scored = result;
    if (scored == null) return const SizedBox.shrink();
    final counts = mockExamDisplayCounts(scored);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        QsCard(
          child: Row(
            children: [
              QsScoreRing(
                  percent: mockExamDisplayPercent(scored),
                  caption: 'نتيجتك',
                  size: 118),
              const SizedBox(width: QsSpace.md),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('نتيجة الامتحان التجريبي', style: QsType.cardTitle(t)),
                    const SizedBox(height: 4),
                    Text(
                      'صحيحة: ${counts.correct} من ${counts.total}',
                      style: QsType.small(t),
                    ),
                    Text(
                      'خاطئة: ${counts.wrong} · بدون إجابة: ${counts.unanswered}',
                      style: QsType.small(t),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: QsSpace.md),
        QsPrimaryButton(
          label: 'امتحان جديد',
          icon: Icons.refresh_rounded,
          onPressed: onReset,
        ),
        const SizedBox(height: QsSpace.sm),
        QsGhostButton(
          label: 'انسخ نسخة ورقية مع مفتاح الإجابات',
          icon: Icons.content_copy_rounded,
          onPressed: _copying ? null : () => _copyPaper(scored),
        ),
        const SizedBox(height: QsSpace.lg),
        const QsSectionHeader(
          title: 'مراجعة الأسئلة',
          subtitle: 'إجابتك والإجابة الصحيحة لكل سؤال.',
        ),
        const SizedBox(height: QsSpace.md),
        for (var i = 0; i < questions.length; i++) ...[
          if (i > 0) const SizedBox(height: QsSpace.sm),
          _ReviewTile(
            number: i + 1,
            question: questions[i],
            review: i < scored.review.length ? scored.review[i] : null,
          ),
        ],
      ],
    );
  }
}

class _BackRow extends StatelessWidget {
  const _BackRow();

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: QsSpace.md),
      child: Align(
        alignment: AlignmentDirectional.centerStart,
        child: const QsBackButton(),
      ),
    );
  }
}

class _ChoiceChip extends StatelessWidget {
  const _ChoiceChip({
    required this.label,
    required this.selected,
    required this.onTap,
    this.detail,
  });

  final String label;
  final String? detail;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    return Semantics(
      button: true,
      selected: selected,
      label: detail == null ? label : '$label، $detail',
      child: QsPressable(
        borderRadius: QsRadius.chip,
        semanticLabel: label,
        onTap: onTap,
        child: AnimatedContainer(
          duration: QsMotion.tabSwitch,
          constraints: const BoxConstraints(minHeight: 44, minWidth: 44),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
          decoration: BoxDecoration(
            color: selected ? t.primaryFill : t.paperRaised,
            borderRadius: BorderRadius.circular(QsRadius.chip),
            border: Border.all(color: selected ? t.brass : t.lineStrong),
            boxShadow: selected ? t.hardShadow(dx: 2, dy: 2) : null,
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Flexible(
                child: Text(
                  label,
                  // Two lines: a fixed column is narrow, and one line turned
                  // every long subject into «الطب والصـ...».
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: QsType.micro(t).copyWith(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w800,
                    color: selected ? t.onPrimary : t.ink,
                  ),
                ),
              ),
              if (detail != null) ...[
                const SizedBox(width: 6),
                Text(
                  detail!,
                  style: QsType.micro(t).copyWith(
                    color: selected
                        ? t.onPrimary.withValues(alpha: .8)
                        : t.inkFaint,
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _MinuteStepper extends StatelessWidget {
  const _MinuteStepper({required this.minutes, required this.onChanged});

  final int minutes;
  final ValueChanged<int> onChanged;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    Widget step(IconData icon, String label, int delta) {
      return QsPressable(
        borderRadius: 999,
        semanticLabel: label,
        onTap: () => onChanged(minutes + delta),
        child: Container(
          width: 44,
          height: 44,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: t.paperRaised,
            border: Border.all(color: t.lineStrong),
          ),
          child: Icon(icon, size: 20, color: t.inkSoft),
        ),
      );
    }

    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        step(Icons.remove_rounded, 'قلل دقيقة', -1),
        SizedBox(
          width: 64,
          child: Text(
            '$minutes دقيقة',
            textAlign: TextAlign.center,
            style: QsType.body(t).copyWith(fontWeight: FontWeight.w800),
          ),
        ),
        step(Icons.add_rounded, 'زوّد دقيقة', 1),
      ],
    );
  }
}

class _OptionTile extends StatelessWidget {
  const _OptionTile({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    return Semantics(
      button: true,
      selected: selected,
      label: label,
      child: QsPressable(
        borderRadius: QsRadius.tile,
        semanticLabel: label,
        onTap: onTap,
        child: AnimatedContainer(
          duration: QsMotion.tabSwitch,
          constraints: const BoxConstraints(minHeight: 52),
          padding: const EdgeInsets.symmetric(
              horizontal: QsSpace.md, vertical: QsSpace.sm),
          decoration: BoxDecoration(
            color: selected ? t.primaryFill : t.paper,
            borderRadius: BorderRadius.circular(QsRadius.tile),
            border: Border.all(color: selected ? t.brass : t.lineStrong),
            boxShadow: selected ? t.hardShadow(dx: 2, dy: 2) : null,
          ),
          child: Row(
            children: [
              Icon(
                selected ? Icons.check_circle_rounded : Icons.circle_outlined,
                size: 20,
                color: selected ? t.onPrimary : t.inkFaint,
              ),
              const SizedBox(width: QsSpace.sm),
              Expanded(
                child: QsBidiText(
                  label,
                  style: QsType.body(t).copyWith(
                    color: selected ? t.onPrimary : t.ink,
                    fontWeight: selected ? FontWeight.w800 : null,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _QuestionDot extends StatelessWidget {
  const _QuestionDot({
    required this.number,
    required this.current,
    required this.answered,
    required this.onTap,
  });

  final int number;
  final bool current;
  final bool answered;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    return Semantics(
      button: true,
      label: 'سؤال $number${answered ? '، تمت الإجابة' : ''}',
      child: QsPressable(
        borderRadius: 10,
        semanticLabel: 'سؤال $number',
        onTap: onTap,
        child: Container(
          width: 36,
          height: 36,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: current
                ? t.primaryFill
                : answered
                    ? t.paperDeep
                    : t.paperRaised,
            borderRadius: BorderRadius.circular(10),
            border:
                Border.all(color: current || answered ? t.brass : t.lineStrong),
          ),
          child: Text(
            '$number',
            style: QsType.micro(t).copyWith(
              fontWeight: FontWeight.w800,
              color: current ? t.onPrimary : t.inkSoft,
            ),
          ),
        ),
      ),
    );
  }
}

class _ReviewTile extends StatelessWidget {
  const _ReviewTile({
    required this.number,
    required this.question,
    required this.review,
  });

  final int number;
  final MockExamQuestion question;
  final MockExamReviewItem? review;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    final item = review;
    final verdict = mockExamReviewVerdict(question, item);
    final correct = verdict ?? false;
    final picked = item == null || item.pickedIndex < 0
        ? 'لم تُجب'
        : (item.pickedIndex < question.options.length
            ? question.options[item.pickedIndex]
            : 'لم تُجب');
    final correctAnswer = item?.correctIndex != null &&
            item!.correctIndex! >= 0 &&
            item.correctIndex! < question.options.length
        ? question.options[item.correctIndex!]
        : null;
    return QsCard(
      padding: const EdgeInsets.all(QsSpace.md),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(
                verdict == null
                    ? Icons.help_outline_rounded
                    : correct
                        ? Icons.check_circle_rounded
                        : Icons.cancel_rounded,
                size: 20,
                color: verdict == null
                    ? t.inkFaint
                    : correct
                        ? t.success
                        : t.brick,
              ),
              const SizedBox(width: QsSpace.sm),
              Expanded(
                child: QsBidiText(
                  '$number. ${question.text}',
                  style: QsType.body(t).copyWith(fontWeight: FontWeight.w800),
                ),
              ),
            ],
          ),
          if (verdict == null) ...[
            const SizedBox(height: 6),
            QsBidiText(
              'مراجعة السؤال ده ما وصلتش من الخادم، فمش معروف اتحسب إزاي.',
              style: QsType.small(t),
            ),
          ] else if (!correct) ...[
            const SizedBox(height: 6),
            QsBidiText(
              'إجابتك: $picked'
              '${correctAnswer == null ? '' : ' · الصحيحة: $correctAnswer'}',
              style: QsType.small(t),
            ),
          ],
          if (item != null && item.explanation.isNotEmpty) ...[
            const SizedBox(height: 6),
            QsBidiText(item.explanation, style: QsType.small(t)),
          ],
        ],
      ),
    );
  }
}

class _RunError extends StatelessWidget {
  const _RunError({required this.message});

  final String message;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    return Container(
      padding: const EdgeInsets.all(QsSpace.md),
      decoration: BoxDecoration(
        color: t.brick.withValues(alpha: t.isDark ? .16 : .10),
        borderRadius: BorderRadius.circular(QsRadius.tile),
        border: Border.all(color: t.brick.withValues(alpha: .45)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(Icons.error_outline_rounded, size: 19, color: t.brick),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              message,
              style: QsType.small(t).copyWith(
                  color: t.brick, fontWeight: FontWeight.w800, height: 1.6),
            ),
          ),
        ],
      ),
    );
  }
}

class _UnansweredSubmitDialog extends StatelessWidget {
  const _UnansweredSubmitDialog({required this.unanswered});

  final int unanswered;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text('لسه فيه أسئلة فاضية', style: QsType.title(t)),
        const SizedBox(height: QsSpace.sm),
        Text(
          'فيه $unanswered سؤال من غير إجابة. لو سلّمت دلوقتي هيتحسبوا بدون إجابة ومش هينفع ترجع تعدّل.',
          style: QsType.small(t).copyWith(height: 1.6),
        ),
        const SizedBox(height: QsSpace.lg),
        QsPrimaryButton(
          label: 'ارجع أكمل',
          onPressed: () => Navigator.of(context).pop(false),
        ),
        const SizedBox(height: QsSpace.sm),
        QsGhostButton(
          label: 'سلّم برضه',
          onPressed: () => Navigator.of(context).pop(true),
        ),
      ],
    );
  }
}

/// Seconds left until [deadline] at [now], rounded up so a fresh
/// minute reads as a full minute; never negative. The exam clock is
/// derived from the deadline, so background time counts against it.
int mockExamSecondsUntil(DateTime deadline, DateTime now) {
  final millis = deadline.difference(now).inMilliseconds;
  if (millis <= 0) return 0;
  return (millis + 999) ~/ 1000;
}

/// The exam as a paper sheet (questions, then the answer key when
/// scored). Options past the eight Arabic letters fall back to their
/// number, and an out-of-range correct index prints «—» instead of
/// crashing the copy (both happened with server-dealt papers).
String mockExamPaperText({
  required List<MockExamQuestion> questions,
  MockExamResult? result,
}) {
  const letters = ['أ', 'ب', 'ج', 'د', 'هـ', 'و', 'ز', 'ح'];
  String mark(int optionIndex) =>
      optionIndex >= 0 && optionIndex < letters.length
          ? letters[optionIndex]
          : '${optionIndex + 1}';
  final buffer = StringBuffer('امتحان تجريبي\n');
  for (var i = 0; i < questions.length; i++) {
    buffer.writeln('\n${i + 1}. ${questions[i].text}');
    for (var j = 0; j < questions[i].options.length; j++) {
      buffer.writeln('   ${mark(j)}) ${questions[i].options[j]}');
    }
  }
  if (result != null) {
    buffer.writeln('\nمفتاح الإجابات');
    // One row per question: a short review used to truncate the key
    // silently under a «مع مفتاح الإجابات» promise.
    for (var i = 0; i < questions.length; i++) {
      final correctIndex =
          i < result.review.length ? result.review[i].correctIndex : null;
      final inRange = correctIndex != null &&
          correctIndex >= 0 &&
          i < questions.length &&
          correctIndex < questions[i].options.length;
      buffer.writeln('${i + 1}: ${inRange ? mark(correctIndex) : '—'}');
    }
  }
  return buffer.toString();
}

/// Remaining exam seconds: the smaller of the wall-clock reading
/// (background time counts) and the monotonic stopwatch reading
/// (moving the device clock backwards gains nothing). Never negative.
int mockExamSecondsLeft({
  required DateTime deadline,
  required DateTime now,
  required Duration elapsed,
  required int durationSeconds,
}) {
  final wall = mockExamSecondsUntil(deadline, now);
  if (durationSeconds <= 0) return wall;
  final spentMillis = elapsed.inMilliseconds;
  final monoMillis = durationSeconds * 1000 - spentMillis;
  final mono = monoMillis <= 0 ? 0 : (monoMillis + 999) ~/ 1000;
  return wall < mono ? wall : mono;
}

/// Whether the stored answer for question [index] is a real option.
/// A stale/out-of-range index is a blank, never an answered question.
bool mockExamAnswerValid(
  List<MockExamQuestion> questions,
  Map<int, int> answers,
  int index,
) {
  if (index < 0 || index >= questions.length) return false;
  final picked = answers[index];
  return picked != null &&
      picked >= 0 &&
      picked < questions[index].options.length;
}

int mockExamUnansweredCount(
  List<MockExamQuestion> questions,
  Map<int, int> answers,
) =>
    [
      for (var i = 0; i < questions.length; i++)
        if (!mockExamAnswerValid(questions, answers, i)) i,
    ].length;

/// The scoring payload by position: valid picks as-is, everything
/// else (missing or out-of-range) as the server's blank marker -1.
List<int> mockExamAnswerPayload(
  List<MockExamQuestion> questions,
  Map<int, int> answers,
) =>
    [
      for (var i = 0; i < questions.length; i++)
        mockExamAnswerValid(questions, answers, i) ? answers[i]! : -1,
    ];

/// Subject rows as the setup can trust them: duplicates merged (the
/// larger count wins, never summed twice), the «كل المواد» sentinel
/// and empty names dropped, negative counts floored at zero, and an
/// all-count that contradicts its own subjects raised to their sum
/// instead of dead-ending the setup on «لا توجد أسئلة».
({List<MockExamSubject> subjects, int allCount}) mockExamSanitizeSubjects(
  List<MockExamSubject> subjects,
  int allCount,
) {
  final bySubject = <String, MockExamSubject>{};
  for (final entry in subjects) {
    final name = entry.subject.trim();
    if (name.isEmpty || name == '__all__') continue;
    final clean = MockExamSubject(
      subject: name,
      quizCount: entry.quizCount < 0 ? 0 : entry.quizCount,
      questionCount: entry.questionCount < 0 ? 0 : entry.questionCount,
    );
    final previous = bySubject[name];
    if (previous == null || clean.questionCount > previous.questionCount) {
      bySubject[name] = clean;
    }
  }
  final cleanSubjects = bySubject.values.toList(growable: false);
  final subjectSum =
      cleanSubjects.fold(0, (sum, entry) => sum + entry.questionCount);
  final cleanAll = allCount < 0 ? 0 : allCount;
  return (
    subjects: cleanSubjects,
    allCount: cleanAll < subjectSum ? subjectSum : cleanAll,
  );
}

/// Result counts that cannot contradict each other on screen even
/// when the payload does: each bucket is capped by what is left of
/// the total after the buckets before it.
({int total, int correct, int wrong, int unanswered}) mockExamDisplayCounts(
  MockExamResult result,
) {
  final total = result.total < 0 ? 0 : result.total;
  int cap(int value, int room) => value < 0 ? 0 : (value > room ? room : value);
  final correct = cap(result.correct, total);
  final wrong = cap(result.wrong, total - correct);
  final unanswered = cap(result.unanswered, total - correct - wrong);
  return (
    total: total,
    correct: correct,
    wrong: wrong,
    unanswered: unanswered,
  );
}

/// The subject setup may keep selected after a refresh: the pick
/// itself only while it still exists with questions to deal,
/// otherwise «كل المواد» instead of a dead 0-available setup.
String mockExamResolveSubject(
  String selected,
  List<MockExamSubject> subjects,
) {
  if (selected == '__all__') return selected;
  final alive = subjects
      .any((entry) => entry.subject == selected && entry.questionCount > 0);
  return alive ? selected : '__all__';
}

/// Clock for the paper actually dealt: a hand-set time is the
/// member's and stays; the untouched default is one minute per
/// question, so it rescales when the server deals fewer (or more)
/// than setup promised.
int mockExamDealtMinutes({
  required int capturedMinutes,
  required bool minutesTouched,
  required int dealtCount,
}) {
  final captured = capturedMinutes.clamp(1, 180);
  if (minutesTouched || dealtCount <= 0) return captured;
  return mockExamDefaultMinutes(dealtCount).clamp(1, 180);
}

/// Percent that agrees with the counts printed beside the ring: a
/// payload percent contradicting its own correct/total (100% over
/// 0 correct) must not be the headline.
int mockExamDisplayPercent(MockExamResult result) {
  final counts = mockExamDisplayCounts(result);
  if (counts.total <= 0) return 0;
  return (counts.correct * 100 / counts.total).round().clamp(0, 100);
}

/// Review verdict for one question, or null when no review row
/// arrived (unknown — never printed as wrong/unanswered). When both
/// indices are real options they decide, over a flag that
/// contradicts them; a blank/out-of-range pick is never correct.
bool? mockExamReviewVerdict(
  MockExamQuestion question,
  MockExamReviewItem? item,
) {
  if (item == null) return null;
  final pickedValid =
      item.pickedIndex >= 0 && item.pickedIndex < question.options.length;
  if (!pickedValid) return false;
  final correctIndex = item.correctIndex;
  if (correctIndex != null &&
      correctIndex >= 0 &&
      correctIndex < question.options.length) {
    return item.pickedIndex == correctIndex;
  }
  return item.correct;
}

/// Copies the exam as a paper sheet — the phone's stand-in for the
/// web's print button.
Future<void> copyMockExamPaper({
  required List<MockExamQuestion> questions,
  MockExamResult? result,
}) =>
    Clipboard.setData(ClipboardData(
        text: mockExamPaperText(questions: questions, result: result)));

/// A dealt session the exam can actually run: a real session id to
/// score against and at least one question to answer. Anything else
/// is a setup failure, never a blank running exam.
bool mockExamSessionUsable(MockExamSession session) =>
    session.sessionId.trim().isNotEmpty && session.questions.isNotEmpty;
