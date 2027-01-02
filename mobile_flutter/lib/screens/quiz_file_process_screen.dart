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

  /// The error on screen came from picking, not from a job. The file
  /// already attached (if any) survived the failed pick, so the hero
  /// action must offer picking again — never silently start (and pay
  /// for) a job on the old file as if that were the retry.
  bool _pickFailed = false;

  /// True only when a job that actually ran finished failing. A pick or
  /// validation error never ran a job, so leaving after one must not
  /// tell the creator to clear a stored job it may still resume.
  bool _jobFailed = false;

  /// Which start attempt the callbacks on screen belong to. A late
  /// callback from an earlier attempt (a retry superseded it) must not
  /// repaint this attempt's progress or note.
  int _runSeq = 0;

  /// The door this page is, normalised: anything that is not exactly
  /// `generate` is the extraction door, and the result, the runner and
  /// the failure copy all say that same door instead of echoing a
  /// stray mode string back to the creator.
  String get _mode => widget.mode == 'generate' ? 'generate' : 'literal';
  bool get _generate => _mode == 'generate';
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
    _fileName = _cappedFileName(widget.initialFileName.trim());
    // A count the chips do not offer (a resumed job asked for 30)
    // is still the maker's count: resetting it to 10 silently
    // changed what a retry would ask — and pay — for. Only a
    // nonsensical count falls back to the default.
    _questionCount =
        widget.initialQuestionCount >= 1 && widget.initialQuestionCount <= 500
            ? widget.initialQuestionCount
            : 10;
    _aiTitleLocked = widget.aiTitleLocked;
  }

  bool get _lockedNow => widget.readAiTitleLocked?.call() ?? _aiTitleLocked;

  QuizFileProcessResult _result({bool background = false}) =>
      QuizFileProcessResult(
        mode: _mode,
        fileName: _fileName,
        questionCount: _questionCount,
        job: _phase == QuizFileProcessPhase.done ? _job : null,
        background: background || _phase == QuizFileProcessPhase.background,
        failed: _jobFailed,
      );

  /// Back, cancel and the system gesture all land here: the draft behind
  /// this page is untouched, and a running job keeps running on the worker.
  void _leave() {
    if (_leaving) return;
    _leaving = true;
    Navigator.of(context).pop(_result(background: _running));
  }

  Future<void> _pick() async {
    // Only from a page at rest: picking over a running, finished or
    // background job would swap the file under work already submitted.
    if (_phase != QuizFileProcessPhase.idle &&
        _phase != QuizFileProcessPhase.error) {
      return;
    }
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() {
      _phase = QuizFileProcessPhase.picking;
      _error = null;
      _pickFailed = false;
    });
    try {
      final picked = await widget.pickFile();
      if (!mounted || _leaving) return;
      if (picked == null) {
        setState(() => _phase = QuizFileProcessPhase.idle);
        return;
      }
      // The same gate the service applies before any upload or quota
      // spend, said here at pick time: an oversize or unsupported file
      // is refused now instead of being shown «جاهز للرفع» and then
      // offered a retry that can never succeed.
      final refusal = picked.bytes.isEmpty
          ? (_generate
              ? 'الملف فاضي. اختر ملفًا فيه شرح.'
              : 'الملف فاضي. اختر ملفًا فيه أسئلة.')
          : picked.bytes.length > ExtractionService.maxBytes
              ? 'حجم الملف لازم يكون 12 ميجابايت أو أقل. '
                  'اختر ملفًا أصغر أو قسّمه.'
              : ExtractionService.mimeFor(picked.name) == null
                  ? 'الملفات المدعومة: PDF أو Word أو نص. '
                      'اختر ملفًا من الأنواع دي.'
                  : null;
      if (refusal != null) {
        // A refused replacement must not discard the valid file already
        // attached: it stays, named in the error, and the maker can
        // still start with it or pick again. _jobFailed is likewise
        // left as the earlier job left it.
        setState(() {
          _phase = QuizFileProcessPhase.error;
          _pickFailed = true;
          _error = _hasFile
              ? '$refusal الملف الحالي «$_fileName» لسه مرفق زي ما هو.'
              : refusal;
          _note = null;
        });
        return;
      }
      // Re-picking the same file (same name, same bytes) keeps the
      // original byte instance: the creator recognises a retry of the
      // same attempt by that instance and reuses its job/idempotency
      // key instead of uploading and paying for a duplicate.
      final previous = _bytes;
      final sameFile = previous != null &&
          _fileName == _cappedFileName(picked.name) &&
          quizFileBytesEqual(previous, picked.bytes);
      setState(() {
        _fileName = _cappedFileName(picked.name);
        _bytes = sameFile ? previous : picked.bytes;
        _job = null;
        _summary = null;
        _preview = const [];
        _note = null;
        _error = null;
        _jobFailed = false;
        _uploadFraction = 0;
        _jobPercent = 0;
        _phase = QuizFileProcessPhase.idle;
      });
    } catch (error) {
      if (!mounted || _leaving) return;
      setState(() {
        _phase = QuizFileProcessPhase.error;
        _pickFailed = true;
        // The picker's own words reach the screen only when they
        // are already member Arabic; platform English never does.
        _error = memberFacingFilePickError(
            error is MobileSessionException ? error.message : null);
      });
    }
  }

  Future<void> _start() async {
    final bytes = _bytes;
    // One job per tap, and only from rest or a failed attempt: a second
    // tap while running, picking, done or background must never start
    // (and pay for) another job.
    if (bytes == null ||
        bytes.isEmpty ||
        (_phase != QuizFileProcessPhase.idle &&
            _phase != QuizFileProcessPhase.error)) {
      return;
    }
    FocusManager.instance.primaryFocus?.unfocus();
    final seq = ++_runSeq;
    bool stale() => !mounted || _leaving || seq != _runSeq;
    setState(() {
      _phase = QuizFileProcessPhase.uploading;
      _uploadFraction = 0;
      _jobPercent = 0;
      _job = null;
      _summary = null;
      _preview = const [];
      _error = null;
      _jobFailed = false;
      _pickFailed = false;
      _note = 'بيتم رفع «$_fileName»...';
    });
    try {
      final job = await widget.runJob(
        fileName: _fileName,
        bytes: bytes,
        mode: _mode,
        questionCount: _questionCount,
        onUploadProgress: (fraction) {
          if (stale() || !fraction.isFinite) return;
          setState(() {
            // Progress only moves forward on screen.
            _uploadFraction =
                math.max(_uploadFraction, fraction.clamp(0.0, 1.0));
            if (fraction >= 1 && _phase == QuizFileProcessPhase.uploading) {
              _phase = QuizFileProcessPhase.processing;
              _note = _generate
                  ? 'اترفع الملف. بيتم توليد أسئلة جديدة من شرحه...'
                  : 'اترفع الملف. بيتم استخراج الأسئلة الموجودة فيه...';
            }
          });
        },
        onJob: (current) {
          if (stale()) return;
          // A terminal job reported on the way to a retry (the creator
          // fetches the old job first, then re-uploads if it failed)
          // must not flip this page to processing or lend its message
          // to the new attempt: the upload that follows is the truth.
          if (current.isComplete || current.isFailed) return;
          setState(() {
            _phase = QuizFileProcessPhase.processing;
            if (current.progress > 0 && current.progress <= 100) {
              _jobPercent = math.max(_jobPercent, current.progress);
            }
            // The worker's progress words reach the screen only when
            // they are member Arabic for this door; a code, a link or
            // the other door's vocabulary keeps our own note instead.
            final message =
                quizFileMemberNote(generate: _generate, raw: current.message);
            if (message != null) _note = message;
          });
        },
      );
      if (stale()) return;
      final summary = _summarizeJob(job);
      if (summary.usable == 0) {
        setState(() {
          _phase = QuizFileProcessPhase.error;
          _note = null;
          _jobFailed = true;
          // Zero usable questions is what the service returned, not
          // proof the file is at fault: say that, offer the retry
          // first, and only then another file.
          _error = fileJobFailureMessage(
            mode: _mode,
            raw: _generate
                ? 'الخدمة ما رجّعتش أسئلة جديدة صالحة المرة دي. '
                    'حاول تاني، ولو اتكررت جرّب عددًا أقل أو ملفًا أوضح.'
                : 'الخدمة ما رجّعتش أسئلة صالحة المرة دي. '
                    'حاول تاني، ولو اتكررت جرّب نسخة أوضح من الملف.',
          );
        });
        return;
      }
      setState(() {
        _job = job;
        _summary = summary;
        // Only questions that will actually land in the draft are
        // previewed; an unusable one must not be shown as arriving.
        _preview = [
          for (final raw in job.questions.take(200))
            if (_isUsableQuestion(raw))
              _storedQuestionText(raw['text'] ?? raw['question']),
        ].take(3).toList(growable: false);
        _phase = QuizFileProcessPhase.done;
        _note = null;
        _error = null;
        _aiTitleLocked = _lockedNow;
      });
    } on ExtractionStillRunning {
      if (stale()) return;
      setState(() {
        _phase = QuizFileProcessPhase.background;
        _error = null;
        _note = extractionKeepsRunningMessage;
      });
    } catch (error) {
      if (stale()) return;
      setState(() {
        _phase = QuizFileProcessPhase.error;
        _note = null;
        _jobFailed = true;
        // Mode-specific copy, always: a generation failure never reads as
        // an extraction failure, whatever words the job came back with.
        _error = fileJobFailureMessage(
          mode: _mode,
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
    // Only off a finished job: clearing the file under a running or
    // background job would strand its result with no name to land by.
    if (_phase != QuizFileProcessPhase.done) return;
    _runSeq++;
    setState(() {
      _phase = QuizFileProcessPhase.idle;
      _bytes = null;
      _fileName = '';
      _job = null;
      _summary = null;
      _preview = const [];
      _note = null;
      _error = null;
      _jobFailed = false;
      _pickFailed = false;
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
        // A failed pick failed at choosing, not at reading: the
        // reading stage must not wear the failure.
        QuizFileProcessPhase.error =>
          _pickFailed ? (_hasFile ? 1 : 0) : (_hasFile ? 2 : 0),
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
                            // Locked once a job is submitted, not only
                            // while it runs: changing the count on the
                            // done/background page would hand the
                            // creator a requested count the job never
                            // asked for. A failed attempt may still
                            // change it before retrying.
                            running: _running ||
                                _phase == QuizFileProcessPhase.done ||
                                _phase == QuizFileProcessPhase.background,
                            onCountChanged: (count) {
                              if (_running ||
                                  _phase == QuizFileProcessPhase.done ||
                                  _phase == QuizFileProcessPhase.background) {
                                return;
                              }
                              setState(() => _questionCount = count);
                            },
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
                            fileBytes: _bytes?.length ?? 0,
                            questionCount: _questionCount,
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
                                  requestedCount: _questionCount,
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
                  pickFailed: _pickFailed,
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

typedef _JobSummary = ({
  int usable,
  int essays,
  int needsReview,
  int unusable,

  /// Questions past the 200 the draft can hold: returned by the job
  /// but never landing, so the summary must not silently drop them.
  int dropped,
});

/// Whether one returned question will land in the draft: the creator
/// keeps a titled essay, or a titled question with at least two
/// non-blank options, and drops the rest.
/// A wire text field as the creator reads it: a nested map
/// contributes its own text/label/value, a list contributes
/// nothing, and a non-finite number is absent — never the Dart
/// spelling `"{...}"` counted as a filled option or previewed as
/// a question. Mirrors the creator's stored-text rule so this
/// page's summary promises exactly what the draft will keep.
String _storedQuestionText(Object? raw, [int depth = 0]) {
  if (raw == null || depth > 8) return '';
  if (raw is Map) {
    return _storedQuestionText(
        raw['text'] ?? raw['label'] ?? raw['value'], depth + 1);
  }
  if (raw is List) return '';
  if (raw is num && !raw.isFinite) return '';
  return raw.toString().trim();
}

/// The file name as it will travel: capped by runes at the same
/// 255 the worker request and the job store apply, so the name on
/// screen, in the result and on the job are one name.
String _cappedFileName(String name) =>
    name.runes.length > 255 ? String.fromCharCodes(name.runes.take(255)) : name;

bool _isUsableQuestion(Map<String, dynamic> raw) {
  if (_storedQuestionText(raw['text'] ?? raw['question']).isEmpty) {
    return false;
  }
  if (_storedQuestionText(raw['type']).toLowerCase() == 'essay') return true;
  final rawOptions = raw['options'];
  if (rawOptions is! List) return false;
  return rawOptions
          .where((item) => _storedQuestionText(item).isNotEmpty)
          .length >=
      2;
}

/// The same usability and answer-key rule the creator applies when the
/// job lands, so the summary on this page never promises questions the
/// draft will drop, nor flags a key the draft resolves (or clears one
/// it flags). The key counts raw option positions, blanks included; it
/// may arrive as `correct_index` or as answer text alone; a key on a
/// blank slot, past the options the card shows (8, or 2 for true/false),
/// or naming something that is not صح/خطأ on a true/false question is
/// unresolved however tidy its number looks.
_JobSummary _summarizeJob(ExtractionJob job) {
  var usable = 0;
  var essays = 0;
  var needsReview = 0;
  var unusable = 0;
  for (final raw in job.questions.take(200)) {
    if (!_isUsableQuestion(raw)) {
      unusable++;
      continue;
    }
    usable++;
    final type = _storedQuestionText(raw['type']).toLowerCase();
    if (type == 'essay') {
      essays++;
      continue;
    }
    final rawOptions = raw['options'];
    final rawTexts = rawOptions is List
        ? rawOptions.map(_storedQuestionText).toList()
        : const <String>[];
    final options = rawTexts.where((item) => item.isNotEmpty).toList();
    final rawKey = raw['correctIndex'] ?? raw['correct_index'];
    // Finite and clamped before rounding: a key arriving as 1e999
    // decodes to Infinity, whose round() throws — crashing the
    // summary of a job the member already paid for.
    final key = rawKey is num
        ? (rawKey.isFinite ? rawKey.clamp(-1000000, 1000000).round() : -1)
        : int.tryParse(_storedQuestionText(rawKey)) ?? -1;
    final answerText =
        _storedQuestionText(raw['correctAnswer'] ?? raw['correct_answer']);
    final cap = type == 'tf' ? 2 : 8;
    // Where the keyed option sits once blanks are compacted out; past
    // the shown cap the creator flags it even when the raw position
    // names a real option.
    var compactedKey = -1;
    if (key >= 0 && key < rawTexts.length && rawTexts[key].isNotEmpty) {
      compactedKey = rawTexts.take(key).where((item) => item.isNotEmpty).length;
    }
    final keyResolves = compactedKey >= 0 &&
        compactedKey < cap &&
        (answerText.isEmpty || rawTexts[key] == answerText);
    // A true/false card always shows صح/خطأ (the creator synthesises
    // the pair when the file's options are something else), so naming
    // one of them resolves there even if the file never listed it.
    final answerResolves = answerText.isNotEmpty &&
        (type == 'tf'
            ? answerText == 'صح' || answerText == 'خطأ'
            : options.take(cap).contains(answerText));
    var resolved = keyResolves || answerResolves;
    if (type == 'tf') {
      final marked = key >= 0 && key < rawTexts.length ? rawTexts[key] : '';
      final named = answerText.isNotEmpty ? answerText : marked;
      final namedLower = named.toLowerCase();
      if (named.isNotEmpty &&
          named != 'صح' &&
          named != 'خطأ' &&
          namedLower != 'true' &&
          namedLower != 'false') {
        resolved = false;
      }
    }
    if (!resolved) needsReview++;
  }
  return (
    usable: usable,
    essays: essays,
    needsReview: needsReview,
    unusable: unusable,
    dropped: job.questions.length > 200 ? job.questions.length - 200 : 0,
  );
}

/// Whether two picks carry the same file content, byte for byte.
bool quizFileBytesEqual(Uint8List a, Uint8List b) {
  if (identical(a, b)) return true;
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}

/// A worker progress/warning line fit for the member, or null to keep
/// the page's own words instead: it must be Arabic, carry no code or
/// link, and speak this door's vocabulary — a generation page never
/// reports an extraction, and vice versa.
String? quizFileMemberNote({required bool generate, required String? raw}) {
  // Arabic, code/secret-free and capped, through the same gate the
  // job parse applies to warnings — a bearer token or a page-long
  // note is dropped here too, not only a bare link.
  final message = memberFacingExtractionWarning(raw);
  if (message == null) return null;
  if (generate &&
      (message.contains('استخراج') ||
          message.contains('اتستخرج') ||
          message.contains('المستخرج'))) {
    return null;
  }
  if (!generate &&
      (message.contains('توليد') ||
          message.contains('اتولّد') ||
          message.contains('اتولد'))) {
    return null;
  }
  return message;
}

/// The waiting reassurance under the stages: a bigger file (and, for
/// generation, a bigger count) honestly takes longer, and leaving is
/// safe because the job keeps running in the background.
String quizFileWaitingNote({
  required bool generate,
  required int fileBytes,
  required int questionCount,
}) {
  final bigFile = fileBytes >= 5 * 1024 * 1024;
  final manyQuestions = generate && questionCount >= 20;
  final scale = bigFile && manyQuestions
      ? 'الملف كبير والعدد المطلوب كبير، فالوقت هيطول شوية وده طبيعي.'
      : bigFile
          ? 'الملف كبير، فكل ما حجمه أكبر الوقت بيطول شوية وده طبيعي.'
          : manyQuestions
              ? 'العدد المطلوب كبير، فالوقت هيطول شوية وده طبيعي.'
              : 'ممكن تاخد شوية وقت، وكل ما الملف أكبر الوقت بيطول.';
  return '$scale تقدر ترجع وسيبها تكمّل في الخلفية.';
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
    required this.fileBytes,
    required this.questionCount,
  });

  final bool generate;
  final QuizFileProcessPhase phase;
  final int stage;
  final double uploadFraction;
  final int jobPercent;
  final String? note;
  final int fileBytes;
  final int questionCount;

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
            if (running) ...[
              const SizedBox(height: QsSpace.sm),
              Text(
                quizFileWaitingNote(
                  generate: generate,
                  fileBytes: fileBytes,
                  questionCount: questionCount,
                ),
                style: QsType.small(t).copyWith(height: 1.6),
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
    required this.requestedCount,
  });

  final bool generate;
  final String fileName;
  final ExtractionJob job;
  final _JobSummary summary;
  final List<String> preview;
  final bool aiTitleLocked;

  /// What the maker asked generation for, so a result that lands
  /// short of — or past — that count says so before it reaches the
  /// draft, not only after.
  final int requestedCount;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    // Only warnings written for a member in this door's words are
    // shown; a code or the other door's vocabulary is dropped.
    final warnings = [
      for (final warning in job.warnings)
        if (quizFileMemberNote(generate: generate, raw: warning)
            case final note?)
          note,
    ];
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
              if (summary.dropped > 0)
                QsPill(
                  label: '${summary.dropped} زيادة عن حد 200 ما اتحطش',
                  tone: QsPillTone.neutral,
                ),
            ],
          ),
          if (generate && summary.usable != requestedCount) ...[
            const SizedBox(height: QsSpace.sm),
            Text(
              'طلبت $requestedCount سؤال، واللي وصل صالح '
              '${summary.usable} بس. راجع العدد ده قبل ما تعتمده.',
              style: QsType.small(t).copyWith(height: 1.65),
            ),
          ],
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
          if (warnings.isNotEmpty) ...[
            const SizedBox(height: QsSpace.md),
            Text(
              warnings.join(' '),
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
    required this.pickFailed,
    required this.startLabel,
    required this.onPick,
    required this.onStart,
    required this.onLeave,
    required this.onAnotherFile,
  });

  final QuizFileProcessPhase phase;
  final bool generate;
  final bool hasFile;

  /// The error was a failed pick: retrying means picking again, and
  /// starting with the file that survived is the explicit second door.
  final bool pickFailed;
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
      QuizFileProcessPhase.error => pickFailed || !hasFile
          ? ('إرفاق ملف تاني', Icons.upload_file_rounded, onPick, false)
          : ('حاول تاني', Icons.refresh_rounded, onStart, false),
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
      QuizFileProcessPhase.error when hasFile && pickFailed => (
          '$startLabel بالملف الحالي',
          Icons.play_arrow_rounded,
          onStart,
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
