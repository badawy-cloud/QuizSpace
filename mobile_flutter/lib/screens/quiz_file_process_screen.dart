import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../data/quizspace_repository.dart' show MobileSessionException;
import '../design/qs_motion.dart';
import '../design/qs_tokens.dart';
import '../design/qs_widgets.dart';
import '../services/extraction_errors.dart';
import '../services/extraction_service.dart';
import '../widgets/ai_depth_widgets.dart' show AiTitleLockCard;

/// Picks one document. Null means the maker backed out of the picker; a
/// thrown [MobileSessionException] carries a member-facing reason.
typedef QuizFilePicker = Future<({String name, Uint8List bytes})?> Function();

/// Runs one file job end to end (upload, worker job, polling) and reports
/// its progress. The creator owns the service and the stored job id; this
/// page owns only what the maker sees while it runs.
typedef QuizFileJobRunner = Future<ExtractionJob> Function({
  required String fileName,
  required Uint8List bytes,
  required String mode,
  required int questionCount,
  required void Function(double fraction) onUploadProgress,
  required void Function(ExtractionJob job) onJob,
});

enum QuizFileProcessPhase {
  idle,
  picking,
  uploading,
  processing,
  done,
  error,
  background,
}

/// What the file page hands back to the creator draft.
///
/// A completed [job] is applied to the draft by the creator. A plain back
/// returns the chosen file name and count so reopening the door keeps them,
/// and [background] says the job is still running on the worker, so the
/// creator keeps watching it instead of losing it. [failed] tells the
/// creator the stored job is finished failing and must not resurface.
class QuizFileProcessResult {
  const QuizFileProcessResult({
    required this.mode,
    required this.fileName,
    required this.questionCount,
    this.job,
    this.background = false,
    this.failed = false,
  });

  final String mode;
  final String fileName;
  final int questionCount;
  final ExtractionJob? job;
  final bool background;
  final bool failed;

  bool get completed => job != null;
}

/// «استخراج الأسئلة الموجودة من ملف» — its own screen, and only that:
/// the questions and answers come from the file itself, with no
/// generation UI anywhere on it. The app opens this screen, never the
/// shared process core below with a mode to switch.
class QuizFileExtractionScreen extends StatelessWidget {
  const QuizFileExtractionScreen({
    super.key,
    required this.pickFile,
    required this.runJob,
    this.initialFileName = '',
    this.aiTitleLocked = false,
    this.onToggleAiTitle,
    this.readAiTitleLocked,
  });

  final QuizFilePicker pickFile;
  final QuizFileJobRunner runJob;
  final String initialFileName;
  final bool aiTitleLocked;
  final VoidCallback? onToggleAiTitle;
  final bool Function()? readAiTitleLocked;

  @override
  Widget build(BuildContext context) => QuizFileProcessScreen(
        mode: 'literal',
        pickFile: pickFile,
        runJob: runJob,
        initialFileName: initialFileName,
        aiTitleLocked: aiTitleLocked,
        onToggleAiTitle: onToggleAiTitle,
        readAiTitleLocked: readAiTitleLocked,
      );
}

/// «توليد أسئلة جديدة من ملف» — its own screen, and only that: new
/// questions written from the file's explanation, with its count
/// setting here and no extraction UI anywhere on it.
class QuizFileGenerationScreen extends StatelessWidget {
  const QuizFileGenerationScreen({
    super.key,
    required this.pickFile,
    required this.runJob,
    this.initialFileName = '',
    this.initialQuestionCount = 10,
    this.aiTitleLocked = false,
    this.onToggleAiTitle,
    this.readAiTitleLocked,
  });

  final QuizFilePicker pickFile;
  final QuizFileJobRunner runJob;
  final String initialFileName;
  final int initialQuestionCount;
  final bool aiTitleLocked;
  final VoidCallback? onToggleAiTitle;
  final bool Function()? readAiTitleLocked;

  @override
  Widget build(BuildContext context) => QuizFileProcessScreen(
        mode: 'generate',
        pickFile: pickFile,
        runJob: runJob,
        initialFileName: initialFileName,
        initialQuestionCount: initialQuestionCount,
        aiTitleLocked: aiTitleLocked,
        onToggleAiTitle: onToggleAiTitle,
        readAiTitleLocked: readAiTitleLocked,
      );
}

/// The whole file process on its own full page (Youssef, 2026-12-28:
/// «كل العملية ملهاش صفحه لواحدها و دا لما اعمل توليد من ملف»).
///
/// The shared core behind [QuizFileExtractionScreen] and
/// [QuizFileGenerationScreen]: one door, one page, and the page is only
/// ever the door it was opened through — there is no mode switch on it.
/// The file's name stands first at the top, generation gets its count
/// here and nowhere else, progress walks its stages in the open, and
/// the result is summarised for review before it lands in the creator
/// draft. Backing out at any point leaves the draft exactly as it was;
/// backing out mid-job leaves the job running on the worker and says so.
class QuizFileProcessScreen extends StatefulWidget {
  const QuizFileProcessScreen({
    super.key,
    required this.mode,
    required this.pickFile,
    required this.runJob,
    this.initialFileName = '',
    this.initialQuestionCount = 10,
    this.aiTitleLocked = false,
    this.onToggleAiTitle,
    this.readAiTitleLocked,
  });

  /// `literal` extracts the questions already in the file; `generate`
  /// writes new questions from its explanation. Separate doors, and this
  /// page is only ever one of them.
  final String mode;
  final QuizFilePicker pickFile;
  final QuizFileJobRunner runJob;
  final String initialFileName;
  final int initialQuestionCount;

  /// «ولّد الاسم بالذكاء الاصطناعي»: the lock lives in the creator draft,
  /// so it is shown and toggled here without moving ownership. The reader
  /// lets the page notice the AI naming the quiz while it is open.
  final bool aiTitleLocked;
  final VoidCallback? onToggleAiTitle;
  final bool Function()? readAiTitleLocked;

  @override
  State<QuizFileProcessScreen> createState() => _QuizFileProcessScreenState();
}

class _QuizFileProcessScreenState extends State<QuizFileProcessScreen> {
  QuizFileProcessPhase _phase = QuizFileProcessPhase.idle;
  String _fileName = '';
  Uint8List? _bytes;
  int _questionCount = 10;
  double _uploadFraction = 0;
  int _jobPercent = 0;
  String? _note;
  String? _error;
  ExtractionJob? _job;
  _JobSummary? _summary;
  List<String> _preview = const [];
  bool _aiTitleLocked = false;
  bool _leaving = false;

  bool get _generate => widget.mode == 'generate';
  bool get _running =>
      _phase == QuizFileProcessPhase.uploading ||
      _phase == QuizFileProcessPhase.processing;
  bool get _hasFile => _bytes != null && _bytes!.isNotEmpty;

  String get _title =>
      _generate ? 'توليد أسئلة جديدة من ملف' : 'استخراج الأسئلة الموجودة';
  String get _subtitle => _generate
      ? 'أسئلة جديدة مكتوبة من شرح الملف، بإجاباتها. مش منقولة من الملف، '
          'ومش هنستخرج الأسئلة الموجودة فيه بدلها.'
      : 'الأسئلة والإجابات من الملف نفسه، زي ما هي مكتوبة فيه. '
          'من غير توليد، ومش هنولّد أسئلة جديدة بدلها.';
  String get _verb => _generate ? 'التوليد' : 'الاستخراج';
  String get _startLabel =>
      _generate ? 'ابدأ توليد الأسئلة' : 'ابدأ استخراج الأسئلة';

  @override
  void initState() {
    super.initState();
    _fileName = widget.initialFileName.trim();
    _questionCount = const [5, 10, 20, 50].contains(widget.initialQuestionCount)
        ? widget.initialQuestionCount
        : 10;
    _aiTitleLocked = widget.aiTitleLocked;
  }

  bool get _lockedNow => widget.readAiTitleLocked?.call() ?? _aiTitleLocked;

  QuizFileProcessResult _result({bool background = false}) =>
      QuizFileProcessResult(
        mode: widget.mode,
        fileName: _fileName,
        questionCount: _questionCount,
        job: _phase == QuizFileProcessPhase.done ? _job : null,
        background: background || _phase == QuizFileProcessPhase.background,
        failed: _phase == QuizFileProcessPhase.error,
      );

  /// Back, cancel and the system gesture all land here: the draft behind
  /// this page is untouched, and a running job keeps running on the worker.
  void _leave() {
    if (_leaving) return;
    _leaving = true;
    Navigator.of(context).pop(_result(background: _running));
  }

  Future<void> _pick() async {
    if (_running || _phase == QuizFileProcessPhase.picking) return;
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() {
      _phase = QuizFileProcessPhase.picking;
      _error = null;
    });
    try {
      final picked = await widget.pickFile();
      if (!mounted || _leaving) return;
      if (picked == null) {
        setState(() => _phase = QuizFileProcessPhase.idle);
        return;
      }
      setState(() {
        _fileName = picked.name;
        _bytes = picked.bytes;
        _job = null;
        _note = null;
        _phase = QuizFileProcessPhase.idle;
      });
    } catch (error) {
      if (!mounted || _leaving) return;
      setState(() {
        _phase = QuizFileProcessPhase.error;
        _error = error is MobileSessionException
            ? error.message
            : 'تعذر قراءة الملف من الجهاز. جرّب ملفًا آخر.';
      });
    }
  }

  Future<void> _start() async {
    final bytes = _bytes;
    if (bytes == null || bytes.isEmpty || _running) return;
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() {
      _phase = QuizFileProcessPhase.uploading;
      _uploadFraction = 0;
      _jobPercent = 0;
      _job = null;
      _error = null;
      _note = 'بيتم رفع «$_fileName»...';
    });
    try {
      final job = await widget.runJob(
        fileName: _fileName,
        bytes: bytes,
        mode: widget.mode,
        questionCount: _questionCount,
        onUploadProgress: (fraction) {
          if (!mounted || _leaving) return;
          setState(() {
            _uploadFraction = fraction.clamp(0.0, 1.0);
            if (fraction >= 1) {
              _phase = QuizFileProcessPhase.processing;
              _note = _generate
                  ? 'اترفع الملف. بيتم توليد أسئلة جديدة من شرحه...'
                  : 'اترفع الملف. بيتم استخراج الأسئلة الموجودة فيه...';
            }
          });
        },
        onJob: (current) {
          if (!mounted || _leaving) return;
          setState(() {
            _phase = QuizFileProcessPhase.processing;
            if (current.progress > 0 && current.progress <= 100) {
              _jobPercent = current.progress;
            }
            final message = (current.message ?? '').trim();
            if (message.isNotEmpty) _note = message;
          });
        },
      );
      if (!mounted || _leaving) return;
      if (_summarizeJob(job).usable == 0) {
        setState(() {
          _phase = QuizFileProcessPhase.error;
          _note = null;
          _error = fileJobFailureMessage(
            mode: widget.mode,
            raw: _generate
                ? 'مفيش أسئلة جديدة اتولّدت من شرح الملف ده. جرّب ملفًا أوضح أو عددًا أقل.'
                : 'مفيش أسئلة صالحة اتقرأت من الملف ده. جرّب ملفًا أوضح.',
          );
        });
        return;
      }
      setState(() {
        _job = job;
        _summary = _summarizeJob(job);
        _preview = [
          for (final raw in job.questions)
            if ((raw['text'] ?? raw['question'] ?? '')
                .toString()
                .trim()
                .isNotEmpty)
              (raw['text'] ?? raw['question']).toString().trim(),
        ].take(3).toList(growable: false);
        _phase = QuizFileProcessPhase.done;
        _note = null;
        _error = null;
        _aiTitleLocked = _lockedNow;
      });
    } on ExtractionStillRunning {
      if (!mounted || _leaving) return;
      setState(() {
        _phase = QuizFileProcessPhase.background;
        _error = null;
        _note = extractionKeepsRunningMessage;
      });
    } catch (error) {
      if (!mounted || _leaving) return;
      setState(() {
        _phase = QuizFileProcessPhase.error;
        _note = null;
        // Mode-specific copy, always: a generation failure never reads as
        // an extraction failure, whatever words the job came back with.
        _error = fileJobFailureMessage(
          mode: widget.mode,
          raw: error is MobileSessionException
              ? error.message
              : _generate
                  ? 'تعذر توليد أسئلة جديدة من شرح الملف. حاول مرة أخرى.'
                  : 'تعذر استخراج الأسئلة من الملف. حاول مرة أخرى.',
        );
      });
    }
  }

  void _anotherFile() {
    setState(() {
      _phase = QuizFileProcessPhase.idle;
      _bytes = null;
      _fileName = '';
      _job = null;
      _note = null;
      _error = null;
      _uploadFraction = 0;
      _jobPercent = 0;
    });
  }

  void _toggleAiTitle() {
    widget.onToggleAiTitle?.call();
    if (mounted) setState(() => _aiTitleLocked = _lockedNow);
  }

  String get _fileMeta {
    if (!_hasFile) {
      return _fileName.isEmpty
          ? 'PDF أو Word أو نص، لحد 12 ميجابايت.'
          : 'ده آخر ملف اخترته. ارفقه تاني عشان نبدأ $_verb.';
    }
    final size = _bytes!.length;
    final label = size >= 1024 * 1024
        ? '${(size / (1024 * 1024)).toStringAsFixed(1)} ميجابايت'
        : '${math.max(1, (size / 1024).round())} كيلوبايت';
    return 'جاهز للرفع — $label.';
  }

  /// Which stage the process honestly stands on: 0 choose, 1 upload,
  /// 2 read + extract/generate, 3 review. The server reads and writes in
  /// one job, so they share a stage instead of faking a boundary.
  int get _stage => switch (_phase) {
        QuizFileProcessPhase.idle ||
        QuizFileProcessPhase.picking =>
          _hasFile ? 1 : 0,
        QuizFileProcessPhase.uploading => 1,
        QuizFileProcessPhase.processing || QuizFileProcessPhase.background => 2,
        QuizFileProcessPhase.done => 3,
        QuizFileProcessPhase.error => _hasFile ? 2 : 0,
      };

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    return PopScope<QuizFileProcessResult>(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _leave();
      },
      child: Scaffold(
        backgroundColor: t.paper,
        body: QsPaper(
          child: SafeArea(
            bottom: false,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: const EdgeInsetsDirectional.fromSTEB(
                    QsSpace.page,
                    QsSpace.sm,
                    QsSpace.page,
                    0,
                  ),
                  child: Row(
                    children: [
                      QsBackButton(onPressed: _leave),
                      const Spacer(),
                      QsPill(
                        label: _generate ? 'توليد من ملف' : 'استخراج من ملف',
                        icon: _generate
                            ? Icons.auto_awesome_rounded
                            : Icons.fact_check_outlined,
                        tone: QsPillTone.brass,
                      ),
                    ],
                  ),
                ),
                Expanded(
                  child: SingleChildScrollView(
                    key: const PageStorageKey('quiz-file-process'),
                    padding: const EdgeInsetsDirectional.fromSTEB(
                      QsSpace.page,
                      QsSpace.md,
                      QsSpace.page,
                      QsSpace.lg,
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        // The file's name first, at the very top of its
                        // screen, before the title that explains the
                        // process: what will be read is the first thing
                        // the maker checks.
                        QsRise(
                          child: _FileCard(
                            generate: _generate,
                            fileName: _fileName,
                            fileMeta: _fileMeta,
                            hasFile: _hasFile,
                            running: _running,
                          ),
                        ),
                        const SizedBox(height: QsSpace.lg),
                        QsRise(
                          index: 1,
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              Text(
                                _title,
                                style: QsType.title(t).copyWith(fontSize: 24),
                              ),
                              const SizedBox(height: 6),
                              Text(
                                _subtitle,
                                style: QsType.small(t).copyWith(height: 1.65),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(height: QsSpace.md),
                        QsRise(
                          index: 2,
                          child: _SettingsCard(
                            generate: _generate,
                            questionCount: _questionCount,
                            running: _running,
                            onCountChanged: (count) =>
                                setState(() => _questionCount = count),
                          ),
                        ),
                        if (widget.onToggleAiTitle != null) ...[
                          const SizedBox(height: QsSpace.md),
                          QsRise(
                            index: 3,
                            child: AiTitleLockCard(
                              locked: _lockedNow,
                              verb: _verb,
                              onToggle: _toggleAiTitle,
                            ),
                          ),
                        ],
                        const SizedBox(height: QsSpace.md),
                        QsRise(
                          index: 4,
                          child: _StagesCard(
                            generate: _generate,
                            phase: _phase,
                            stage: _stage,
                            uploadFraction: _uploadFraction,
                            jobPercent: _jobPercent,
                            note: _note,
                          ),
                        ),
                        AnimatedSwitcher(
                          duration: qsReduceMotion(context)
                              ? QsMotion.reducedFade
                              : QsMotion.fadeIn,
                          child: switch (_phase) {
                            QuizFileProcessPhase.done => Padding(
                                key: const ValueKey('file-done'),
                                padding: const EdgeInsets.only(top: QsSpace.md),
                                child: _DoneCard(
                                  generate: _generate,
                                  fileName: _fileName,
                                  job: _job!,
                                  summary: _summary!,
                                  preview: _preview,
                                  aiTitleLocked: _lockedNow,
                                ),
                              ),
                            QuizFileProcessPhase.error => Padding(
                                key: const ValueKey('file-error'),
                                padding: const EdgeInsets.only(top: QsSpace.md),
                                child: _ErrorCard(
                                  generate: _generate,
                                  error: _error ?? '',
                                ),
                              ),
                            QuizFileProcessPhase.background => Padding(
                                key: const ValueKey('file-background'),
                                padding: const EdgeInsets.only(top: QsSpace.md),
                                child: _BackgroundCard(note: _note),
                              ),
                            _ => const SizedBox.shrink(
                                key: ValueKey('file-none'),
                              ),
                          },
                        ),
                      ],
                    ),
                  ),
                ),
                _BottomBar(
                  phase: _phase,
                  generate: _generate,
                  hasFile: _hasFile,
                  startLabel: _startLabel,
                  onPick: _pick,
                  onStart: _start,
                  onLeave: _leave,
                  onAnotherFile: _anotherFile,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

typedef _JobSummary = ({int usable, int essays, int needsReview, int unusable});

/// The same usability rule the creator applies when the job lands, so the
/// summary on this page never promises questions the draft will drop.
_JobSummary _summarizeJob(ExtractionJob job) {
  var usable = 0;
  var essays = 0;
  var needsReview = 0;
  var unusable = 0;
  for (final raw in job.questions.take(200)) {
    final text = (raw['text'] ?? raw['question'] ?? '').toString().trim();
    if (text.isEmpty) {
      unusable++;
      continue;
    }
    if ((raw['type'] ?? '').toString().toLowerCase() == 'essay') {
      usable++;
      essays++;
      continue;
    }
    final rawOptions = raw['options'];
    final options = rawOptions is List
        ? rawOptions
            .map((item) => item.toString().trim())
            .where((item) => item.isNotEmpty)
            .length
        : 0;
    if (options < 2) {
      unusable++;
      continue;
    }
    usable++;
    final key =
        raw['correctIndex'] is num ? (raw['correctIndex'] as num).round() : -1;
    if (key < 0 || key >= options) needsReview++;
  }
  return (
    usable: usable,
    essays: essays,
    needsReview: needsReview,
    unusable: unusable,
  );
}

/// The file itself, named first: what will be read, how big it is, and how
/// long the upload is kept.
class _FileCard extends StatelessWidget {
  const _FileCard({
    required this.generate,
    required this.fileName,
    required this.fileMeta,
    required this.hasFile,
    required this.running,
  });

  final bool generate;
  final String fileName;
  final String fileMeta;
  final bool hasFile;
  final bool running;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    return QsCard(
      padding: const EdgeInsets.all(QsSpace.md),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              QsIconTile(
                icon: generate
                    ? Icons.auto_awesome_rounded
                    : Icons.upload_file_rounded,
                size: 42,
              ),
              const SizedBox(width: QsSpace.sm),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      fileName.isEmpty ? 'لسه مفيش ملف مختار' : fileName,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: QsType.cardTitle(t),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      fileMeta,
                      style: QsType.small(t).copyWith(height: 1.55),
                    ),
                  ],
                ),
              ),
              if (hasFile && !running)
                QsPill(
                  label: 'مرفق',
                  icon: Icons.check_rounded,
                  tone: QsPillTone.brass,
                  filled: true,
                ),
            ],
          ),
          const SizedBox(height: QsSpace.sm),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(Icons.schedule_rounded, size: 15, color: t.accent),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  extractionRetentionNote,
                  style: QsType.micro(t).copyWith(height: 1.5),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// Generation's count, or extraction's no-count promise. The chips exist
/// only on the generation page.
class _SettingsCard extends StatelessWidget {
  const _SettingsCard({
    required this.generate,
    required this.questionCount,
    required this.running,
    required this.onCountChanged,
  });

  final bool generate;
  final int questionCount;
  final bool running;
  final ValueChanged<int> onCountChanged;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    if (!generate) {
      return QsCard(
        padding: const EdgeInsets.all(QsSpace.md),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text('إعدادات الاستخراج', style: QsType.cardTitle(t)),
            const SizedBox(height: 6),
            Text(
              'هناخد كل الأسئلة الموجودة في الملف بإجاباتها، من غير عدد '
              'محدد ومن غير ما نكتب أسئلة جديدة. اللي إجابته مش واضحة '
              'هنعلّمه لك للمراجعة بدل ما نخمّنها.',
              style: QsType.small(t).copyWith(height: 1.65),
            ),
          ],
        ),
      );
    }
    return QsCard(
      padding: const EdgeInsets.all(QsSpace.md),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('عدد الأسئلة الجديدة', style: QsType.cardTitle(t)),
          const SizedBox(height: 4),
          Text(
            'هنطلب $questionCount سؤال جديد من شرح الملف. العدد النهائي '
            'ممكن يقل لو الشرح قصير، وهنقولك اللي وصل فعلًا.',
            style: QsType.small(t).copyWith(height: 1.6),
          ),
          const SizedBox(height: QsSpace.md),
          Wrap(
            spacing: QsSpace.sm,
            runSpacing: QsSpace.sm,
            children: [
              for (final count in const [5, 10, 20, 50])
                _CountChip(
                  key: ValueKey('file-count-$count'),
                  count: count,
                  selected: questionCount == count,
                  onTap: running ? null : () => onCountChanged(count),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

/// The process stages, the live note and the skeleton while it runs.
class _StagesCard extends StatelessWidget {
  const _StagesCard({
    required this.generate,
    required this.phase,
    required this.stage,
    required this.uploadFraction,
    required this.jobPercent,
    required this.note,
  });

  final bool generate;
  final QuizFileProcessPhase phase;
  final int stage;
  final double uploadFraction;
  final int jobPercent;
  final String? note;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    final running = phase == QuizFileProcessPhase.uploading ||
        phase == QuizFileProcessPhase.processing;
    final labels = [
      'اختيار الملف',
      'رفع الملف',
      generate ? 'قراءة الشرح وتوليد الأسئلة' : 'قراءة الملف واستخراج الأسئلة',
      'مراجعة الأسئلة قبل النشر',
    ];
    final failed = phase == QuizFileProcessPhase.error;
    return QsCard(
      padding: const EdgeInsets.all(QsSpace.md),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('العملية ماشية إزاي', style: QsType.cardTitle(t)),
          const SizedBox(height: QsSpace.md),
          for (var i = 0; i < labels.length; i++) ...[
            if (i > 0) const SizedBox(height: QsSpace.sm),
            _StageRow(
              index: i,
              label: labels[i],
              state: failed && i == stage
                  ? _StageState.failed
                  : i < stage || phase == QuizFileProcessPhase.done
                      ? _StageState.done
                      : i == stage
                          ? _StageState.current
                          : _StageState.pending,
            ),
          ],
          if (running || phase == QuizFileProcessPhase.background) ...[
            const SizedBox(height: QsSpace.md),
            if (phase == QuizFileProcessPhase.uploading)
              QsProgressBar(
                value: (uploadFraction * 100).round(),
                total: 100,
                remainingLabel: 'بيترفع الملف',
              )
            else if (jobPercent > 0)
              QsProgressBar(
                value: jobPercent,
                total: 100,
                remainingLabel: generate ? 'بيتولّد دلوقتي' : 'بيتستخرج دلوقتي',
              ),
            if (note != null) ...[
              const SizedBox(height: QsSpace.sm),
              Semantics(
                liveRegion: true,
                child: Text(
                  note!,
                  style: QsType.small(t).copyWith(height: 1.6),
                ),
              ),
            ],
            const SizedBox(height: QsSpace.md),
            const _ProcessSkeleton(),
          ],
        ],
      ),
    );
  }
}

/// The result, summarised for review before it lands in the draft.
class _DoneCard extends StatelessWidget {
  const _DoneCard({
    required this.generate,
    required this.fileName,
    required this.job,
    required this.summary,
    required this.preview,
    required this.aiTitleLocked,
  });

  final bool generate;
  final String fileName;
  final ExtractionJob job;
  final _JobSummary summary;
  final List<String> preview;
  final bool aiTitleLocked;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    return QsCard(
      padding: const EdgeInsets.all(QsSpace.md),
      borderColor: t.accent.withValues(alpha: .45),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              const QsIconTile(icon: Icons.fact_check_outlined, size: 38),
              const SizedBox(width: QsSpace.sm),
              Expanded(
                child: Text(
                  generate
                      ? 'اتولّد ${summary.usable} سؤال جديد'
                      : 'اتستخرج ${summary.usable} سؤال',
                  style: QsType.cardTitle(t),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            generate
                ? 'من شرح «$fileName» — أسئلة جديدة مكتوبة من المحتوى، '
                    'مش منقولة من الملف. راجعها وعدّلها قبل النشر.'
                : 'من «$fileName» — الأسئلة والإجابات من الملف نفسه، '
                    'من غير توليد. راجعها وعدّلها قبل النشر.',
            style: QsType.small(t).copyWith(height: 1.65),
          ),
          const SizedBox(height: QsSpace.md),
          Wrap(
            spacing: QsSpace.sm,
            runSpacing: QsSpace.sm,
            children: [
              QsPill(
                label: '${summary.usable} سؤال جاهز للمراجعة',
                tone: QsPillTone.brass,
              ),
              if (summary.essays > 0)
                QsPill(
                  label: '${summary.essays} مقالي',
                  tone: QsPillTone.neutral,
                ),
              if (summary.needsReview > 0)
                QsPill(
                  label: '${summary.needsReview} محتاج مراجعة الإجابة',
                  tone: QsPillTone.brick,
                ),
              if (summary.unusable > 0)
                QsPill(
                  label: '${summary.unusable} ما نفعش يتحفظ',
                  tone: QsPillTone.neutral,
                ),
            ],
          ),
          if (preview.isNotEmpty) ...[
            const SizedBox(height: QsSpace.md),
            const Divider(height: 1),
            for (var i = 0; i < preview.length; i++) ...[
              const SizedBox(height: QsSpace.sm),
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  QsPill(
                    label: qsIsolate('${i + 1}'),
                    tone: QsPillTone.brass,
                    filled: true,
                  ),
                  const SizedBox(width: QsSpace.sm),
                  Expanded(
                    child: Text(
                      preview[i],
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: QsType.small(t).copyWith(height: 1.55),
                    ),
                  ),
                ],
              ),
            ],
          ],
          if (job.warnings.isNotEmpty) ...[
            const SizedBox(height: QsSpace.md),
            Text(
              job.warnings.join(' '),
              style: QsType.small(t).copyWith(height: 1.6),
            ),
          ],
          if (aiTitleLocked) ...[
            const SizedBox(height: QsSpace.md),
            Text(
              'الاسم لسه مقفول للذكاء الاصطناعي، وهيتسمّى الاختبار من '
              'الأسئلة دي أول ما ترجع للمسودة.',
              style: QsType.small(t).copyWith(height: 1.6),
            ),
          ],
        ],
      ),
    );
  }
}

class _ErrorCard extends StatelessWidget {
  const _ErrorCard({required this.generate, required this.error});

  final bool generate;
  final String error;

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
          const SizedBox(width: QsSpace.sm),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  generate ? 'التوليد ما كملش' : 'الاستخراج ما كملش',
                  style: QsType.small(t).copyWith(
                    color: t.brick,
                    fontWeight: FontWeight.w900,
                    height: 1.5,
                  ),
                ),
                const SizedBox(height: 4),
                Text(error, style: QsType.small(t).copyWith(height: 1.65)),
                const SizedBox(height: 4),
                Text(
                  'مسودة الاختبار زي ما هي ما ضاعتش. جرّب تاني، أو غيّر '
                  'الملف، أو ارجع واكتب الأسئلة يدويًا.',
                  style: QsType.small(t).copyWith(height: 1.6),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _BackgroundCard extends StatelessWidget {
  const _BackgroundCard({required this.note});

  final String? note;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    return QsCard(
      padding: const EdgeInsets.all(QsSpace.md),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('العملية شغالة في الخلفية', style: QsType.cardTitle(t)),
          const SizedBox(height: 6),
          Text(
            note ?? extractionKeepsRunningMessage,
            style: QsType.small(t).copyWith(height: 1.65),
          ),
          const SizedBox(height: 6),
          Text(
            'الملف نفسه بيتحفظ 3 ساعات بالكتير وبعدين بيتحذف، فارجع '
            'للشاشة قبل ما المدة تخلص عشان الأسئلة توصلك.',
            style: QsType.small(t).copyWith(height: 1.65),
          ),
        ],
      ),
    );
  }
}

/// The page's one hero action for the phase it stands in, with the quiet
/// second door under it. Organised here, never scattered through the cards.
class _BottomBar extends StatelessWidget {
  const _BottomBar({
    required this.phase,
    required this.generate,
    required this.hasFile,
    required this.startLabel,
    required this.onPick,
    required this.onStart,
    required this.onLeave,
    required this.onAnotherFile,
  });

  final QuizFileProcessPhase phase;
  final bool generate;
  final bool hasFile;
  final String startLabel;
  final VoidCallback onPick;
  final VoidCallback onStart;
  final VoidCallback onLeave;
  final VoidCallback onAnotherFile;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    final (primaryLabel, primaryIcon, primaryAction, busy) = switch (phase) {
      QuizFileProcessPhase.idle => hasFile
          ? (startLabel, Icons.play_arrow_rounded, onStart, false)
          : ('إرفاق ملف', Icons.upload_file_rounded, onPick, false),
      QuizFileProcessPhase.picking => (
          'بيتفتح اختيار الملف...',
          null,
          null,
          true,
        ),
      QuizFileProcessPhase.uploading => ('بيترفع الملف...', null, null, true),
      QuizFileProcessPhase.processing => (
          generate ? 'بيتم توليد الأسئلة...' : 'بيتم استخراج الأسئلة...',
          null,
          null,
          true,
        ),
      QuizFileProcessPhase.done => (
          'راجع الأسئلة في الاختبار',
          Icons.fact_check_outlined,
          onLeave,
          false,
        ),
      QuizFileProcessPhase.error => hasFile
          ? ('حاول تاني', Icons.refresh_rounded, onStart, false)
          : ('إرفاق ملف تاني', Icons.upload_file_rounded, onPick, false),
      QuizFileProcessPhase.background => (
          'ارجع للاختبار',
          Icons.arrow_forward_rounded,
          onLeave,
          false,
        ),
    };
    final secondary = switch (phase) {
      QuizFileProcessPhase.idle when hasFile => (
          'تغيير الملف',
          Icons.swap_horiz_rounded,
          onPick,
        ),
      QuizFileProcessPhase.uploading || QuizFileProcessPhase.processing => (
          'رجوع وسيبها تكمّل في الخلفية',
          Icons.schedule_rounded,
          onLeave,
        ),
      QuizFileProcessPhase.done => (
          'اعمل ملف تاني',
          Icons.upload_file_rounded,
          onAnotherFile,
        ),
      QuizFileProcessPhase.error when hasFile => (
          'تغيير الملف',
          Icons.swap_horiz_rounded,
          onPick,
        ),
      _ => null,
    };
    return Container(
      padding: EdgeInsetsDirectional.fromSTEB(
        QsSpace.page,
        QsSpace.sm,
        QsSpace.page,
        QsSpace.sm + MediaQuery.paddingOf(context).bottom,
      ),
      decoration: BoxDecoration(
        color: t.paperRaised,
        border: Border(top: BorderSide(color: t.line)),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          QsPrimaryButton(
            label: primaryLabel,
            icon: primaryIcon,
            busy: busy,
            onPressed: primaryAction,
          ),
          if (secondary != null) ...[
            const SizedBox(height: QsSpace.sm),
            QsGhostButton(
              height: 46,
              label: secondary.$1,
              icon: secondary.$2,
              onPressed: secondary.$3,
            ),
          ],
        ],
      ),
    );
  }
}

enum _StageState { pending, current, done, failed }

class _StageRow extends StatelessWidget {
  const _StageRow({
    required this.index,
    required this.label,
    required this.state,
  });

  final int index;
  final String label;
  final _StageState state;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    final reduceMotion = qsReduceMotion(context);
    // The done fill belongs to the check disc alone; the row stays on
    // paper so its label keeps reading.
    final (icon, fg, bg, border) = switch (state) {
      _StageState.done => (
          Icons.check_rounded,
          t.onPrimary,
          t.accent.withValues(alpha: t.isDark ? .16 : .09),
          t.brass,
        ),
      _StageState.current => (
          Icons.hourglass_top_rounded,
          t.accent,
          t.accent.withValues(alpha: t.isDark ? .16 : .09),
          t.accent,
        ),
      _StageState.failed => (
          Icons.error_outline_rounded,
          t.brick,
          t.brick.withValues(alpha: t.isDark ? .16 : .10),
          t.brick,
        ),
      _StageState.pending => (null, t.inkFaint, t.paperRaised, t.lineStrong),
    };
    return AnimatedContainer(
      duration: reduceMotion ? QsMotion.reducedFade : QsMotion.tabSwitch,
      curve: QsMotion.easeEnter,
      padding: const EdgeInsets.symmetric(
        horizontal: QsSpace.sm,
        vertical: QsSpace.sm,
      ),
      decoration: BoxDecoration(
        color: state == _StageState.pending ? t.paper : bg,
        borderRadius: BorderRadius.circular(QsRadius.tile),
        border: Border.all(
          color: border,
          width: state == _StageState.current ? 1.6 : 1,
        ),
      ),
      child: Row(
        children: [
          Container(
            width: 28,
            height: 28,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: switch (state) {
                _StageState.done => t.primaryFill,
                _StageState.pending => t.paperDeep,
                _ => bg,
              },
              shape: BoxShape.circle,
              border: Border.all(color: border),
            ),
            child: icon == null
                ? Text(
                    qsIsolate('${index + 1}'),
                    style: QsType.micro(
                      t,
                    ).copyWith(color: fg, fontWeight: FontWeight.w900),
                  )
                : Icon(icon, size: 15, color: fg),
          ),
          const SizedBox(width: QsSpace.sm),
          Expanded(
            child: Text(
              label,
              style: QsType.small(t).copyWith(
                color: state == _StageState.pending ? t.inkFaint : t.ink,
                fontWeight:
                    state == _StageState.current || state == _StageState.failed
                        ? FontWeight.w900
                        : FontWeight.w700,
                height: 1.45,
              ),
            ),
          ),
          if (state == _StageState.current)
            Text(
              'دلوقتي',
              style: QsType.micro(
                t,
              ).copyWith(color: t.accent, fontWeight: FontWeight.w900),
            ),
        ],
      ),
    );
  }
}

class _CountChip extends StatelessWidget {
  const _CountChip({
    super.key,
    required this.count,
    required this.selected,
    required this.onTap,
  });

  final int count;
  final bool selected;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    final reduceMotion = qsReduceMotion(context);
    return QsPressable(
      borderRadius: QsRadius.chip,
      onTap: onTap,
      semanticLabel: '$count سؤال',
      minHitSize: 44,
      child: AnimatedContainer(
        duration: reduceMotion ? QsMotion.reducedFade : QsMotion.tabSwitch,
        curve: QsMotion.easeEnter,
        padding: const EdgeInsets.symmetric(
          horizontal: QsSpace.md,
          vertical: 9,
        ),
        decoration: BoxDecoration(
          color: selected ? t.primaryFill : t.paperRaised,
          borderRadius: BorderRadius.circular(QsRadius.chip),
          border: Border.all(color: selected ? t.brass : t.lineStrong),
        ),
        child: Text(
          qsIsolate('$count'),
          style: QsType.small(t).copyWith(
            fontWeight: FontWeight.w900,
            color: selected ? t.onPrimary : t.ink,
          ),
        ),
      ),
    );
  }
}

/// Question-shaped skeleton while the server works; the shared shimmer is
/// static under reduced motion.
class _ProcessSkeleton extends StatelessWidget {
  const _ProcessSkeleton();

  @override
  Widget build(BuildContext context) {
    return QsShimmer(
      delay: Duration.zero,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (var i = 0; i < 2; i++) ...[
            if (i > 0) const SizedBox(height: QsSpace.sm),
            const QsSkeleton(height: 18, width: 180, radius: 8),
            const SizedBox(height: 8),
            const QsSkeleton(height: 44, radius: QsRadius.tile),
            const SizedBox(height: 8),
            const Row(
              children: [
                Expanded(child: QsSkeleton(height: 36, radius: QsRadius.tile)),
                SizedBox(width: QsSpace.sm),
                Expanded(child: QsSkeleton(height: 36, radius: QsRadius.tile)),
              ],
            ),
          ],
        ],
      ),
    );
  }
}
