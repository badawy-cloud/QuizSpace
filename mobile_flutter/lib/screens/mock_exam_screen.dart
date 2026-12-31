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

class _MockExamScreenState extends State<MockExamScreen> {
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
    _loadSubjects();
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  int get _available => _subject == '__all__'
      ? _allCount
      : _subjects
          .where((subject) => subject.subject == _subject)
          .fold(0, (sum, subject) => sum + subject.questionCount);

  int get _effectiveCount => mockExamClampCount(_count, _available);

  Future<void> _loadSubjects() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final loaded = await widget.repository.loadMockExamSubjects();
      if (!mounted) return;
      setState(() {
        _subjects = loaded.subjects;
        _allCount = loaded.allQuestionCount;
        _loading = false;
        if (!_minutesTouched) {
          _minutes = mockExamDefaultMinutes(_effectiveCount);
        }
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = error is MobileSessionException
            ? error.message
            : 'تعذر تحميل مواد الامتحان التجريبي. تحقق من الاتصال وحاول مرة أخرى.';
      });
    }
  }

  void _pickSubject(String subject) {
    setState(() {
      _subject = subject;
      if (!_minutesTouched) {
        _minutes = mockExamDefaultMinutes(_effectiveCount);
      }
    });
  }

  void _pickCount(int count) {
    setState(() {
      _count = count;
      if (!_minutesTouched) {
        _minutes = mockExamDefaultMinutes(_effectiveCount);
      }
    });
  }

  Future<void> _start() async {
    if (_starting || _effectiveCount == 0) return;
    setState(() {
      _starting = true;
      _runError = null;
    });
    try {
      final session = await widget.repository.startMockExam(
        subject: _subject,
        count: _effectiveCount,
      );
      if (!mounted) return;
      setState(() {
        _session = session;
        _answers.clear();
        _index = 0;
        _result = null;
        _phase = _Phase.running;
        _secondsLeft = (_minutes < 1 ? 1 : _minutes) * 60;
        _timeExpired = false;
        _starting = false;
      });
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
    _timer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!mounted) return;
      if (_secondsLeft <= 1) {
        _timer?.cancel();
        setState(() {
          _secondsLeft = 0;
          _timeExpired = true;
        });
        _finish();
      } else {
        setState(() => _secondsLeft--);
      }
    });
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
        answers: [
          for (var i = 0; i < session.questions.length; i++) _answers[i] ?? -1,
        ],
      );
      if (!mounted) return;
      _timer?.cancel();
      setState(() {
        _result = result;
        _phase = _Phase.result;
        _scoring = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _scoring = false;
        _runError = error is MobileSessionException
            ? error.message
            : 'تعذر تصحيح الامتحان دلوقتي. إجاباتك لسه هنا، دوس تسليم تاني.';
      });
    }
  }

  void _reset() {
    _timer?.cancel();
    setState(() {
      _phase = _Phase.setup;
      _session = null;
      _result = null;
      _answers.clear();
      _index = 0;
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
      onRetryLoad: _loadSubjects,
      onPickSubject: _pickSubject,
      onPickCount: _pickCount,
      onMinutesChanged: (minutes) => setState(() {
        _minutes = minutes.clamp(1, 180);
        _minutesTouched = true;
      }),
      onStart: _start,
      onAnswer: (questionIndex, optionIndex) {
        // Frozen while scoring is in flight (the snapshot already
        // left) and after the clock runs out.
        if (_phase != _Phase.running || _scoring || _timeExpired) return;
        setState(() => _answers[questionIndex] = optionIndex);
      },
      onGoTo: (index) => setState(() => _index = index),
      onFinish: _finish,
      onReset: _reset,
    );
  }
}

enum MockExamPhase { setup, running, result }

/// Pure view for the capture harness and tests.
class MockExamView extends StatelessWidget {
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
    required this.onRetryLoad,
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
  final VoidCallback onRetryLoad;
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
  Widget build(BuildContext context) {
    return QsPaper(
      child: ListView(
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
      ),
    );
  }

  Widget _setup(BuildContext context) {
    final t = context.qs;
    if (allCount == 0) {
      return const QsEmptyState(
        icon: Icons.fact_check_outlined,
        title: 'لا توجد أسئلة عامة كافية بعد',
        body:
            'الامتحان التجريبي بيتعمل من أسئلة الاختبارات العامة. حل أو انشر اختبارات، وارجع هنا.',
      );
    }
    final choices = [
      for (final choice in _countChoices)
        if (choice <= available) choice,
      if (available > 0 && available < 30 && !_countChoices.contains(available))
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
    final answeredCount = answers.length;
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
                      onPressed: scoring ? null : onFinish,
                    ),
            ),
          ],
        ),
        if (currentIndex < questions.length - 1) ...[
          const SizedBox(height: QsSpace.sm),
          QsGhostButton(
            label: scoring ? 'بيتصحح…' : 'إنهاء وتسليم دلوقتي',
            icon: Icons.fact_check_rounded,
            onPressed: scoring ? null : onFinish,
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
                answered: answers.containsKey(i),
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
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        QsCard(
          child: Row(
            children: [
              QsScoreRing(percent: scored.percent, caption: 'نتيجتك', size: 118),
              const SizedBox(width: QsSpace.md),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('نتيجة الامتحان التجريبي', style: QsType.cardTitle(t)),
                    const SizedBox(height: 4),
                    Text(
                      'صحيحة: ${scored.correct} من ${scored.total}',
                      style: QsType.small(t),
                    ),
                    Text(
                      'خاطئة: ${scored.wrong} · بدون إجابة: ${scored.unanswered}',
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
          onPressed: () async {
            await copyMockExamPaper(questions: questions, result: scored);
            if (context.mounted) {
              ScaffoldMessenger.of(context).showSnackBar(
                const SnackBar(content: Text('اتنسخت النسخة الورقية')),
              );
            }
          },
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
    final correct = item?.correct ?? false;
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
                correct ? Icons.check_circle_rounded : Icons.cancel_rounded,
                size: 20,
                color: correct ? t.success : t.brick,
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
          if (!correct) ...[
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

/// Copies the exam as a paper sheet (questions, then the answer key when
/// scored) — the phone's stand-in for the web's print button.
Future<void> copyMockExamPaper({
  required List<MockExamQuestion> questions,
  MockExamResult? result,
}) async {
  const letters = ['أ', 'ب', 'ج', 'د', 'هـ', 'و', 'ز', 'ح'];
  final buffer = StringBuffer('امتحان تجريبي\n');
  for (var i = 0; i < questions.length; i++) {
    buffer.writeln('\n${i + 1}. ${questions[i].text}');
    for (var j = 0; j < questions[i].options.length; j++) {
      buffer.writeln('   ${letters[j]}) ${questions[i].options[j]}');
    }
  }
  if (result != null) {
    buffer.writeln('\nمفتاح الإجابات');
    for (var i = 0; i < result.review.length; i++) {
      final correctIndex = result.review[i].correctIndex;
      buffer.writeln(
          '${i + 1}: ${correctIndex == null ? '—' : letters[correctIndex]}');
    }
  }
  await Clipboard.setData(ClipboardData(text: buffer.toString()));
}
