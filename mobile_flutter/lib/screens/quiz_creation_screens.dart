import 'dart:async';

import 'package:flutter/material.dart';

import '../design/qs_motion.dart';
import '../design/qs_tokens.dart';
import '../design/qs_widgets.dart';
import '../services/mobile_ai_service.dart';
import '../widgets/ai_depth_widgets.dart';

/// Every way a quiz's questions can come to exist in the app. Each one
/// is its own screen (Youssef, 2026-12-28: «من ملف و من نص و من كذا كل
/// واحد ليه صفحه لواحدها»): the chooser below only lists them, and no
/// screen carries a tab or a mode switch into another one.
///
/// There is no image source: the file doors accept PDF/Word/text only
/// (see `ExtractionService.mimeTypes`), and the cover picker is a cover,
/// not a question source.
enum QuizCreationMethod {
  fileExtraction,
  fileGeneration,
  topic,
  pastedText,
  voice,
  manual,
}

extension QuizCreationMethodCopy on QuizCreationMethod {
  String get title => switch (this) {
        QuizCreationMethod.fileExtraction => 'استخراج الأسئلة الموجودة من ملف',
        QuizCreationMethod.fileGeneration => 'توليد أسئلة جديدة من ملف',
        QuizCreationMethod.topic => 'توليد أسئلة من موضوع',
        QuizCreationMethod.pastedText => 'توليد أسئلة من نص ملصق',
        QuizCreationMethod.voice => 'توليد أسئلة من الصوت',
        QuizCreationMethod.manual => 'كتابة الأسئلة بنفسي',
      };

  String get subtitle => switch (this) {
        QuizCreationMethod.fileExtraction =>
          'الأسئلة والإجابات من الملف نفسه، زي ما هي مكتوبة فيه، من غير توليد.',
        QuizCreationMethod.fileGeneration =>
          'أسئلة جديدة مكتوبة من شرح الملف، بالعدد اللي تختاره.',
        QuizCreationMethod.topic =>
          'اكتب الموضوع التعليمي، والذكاء الاصطناعي يكتب أسئلة جديدة عنه.',
        QuizCreationMethod.pastedText =>
          'الصق فقرات من الكتاب أو الشرح، والأسئلة هتتولّد منها.',
        QuizCreationMethod.voice =>
          'اشرح بصوتك أو اختر تسجيلًا، والأسئلة هتتولّد من شرحك.',
        QuizCreationMethod.manual =>
          'اكتب كل سؤال واختياراته وإجابته الصح بنفسك، سؤال سؤال.',
      };

  IconData get icon => switch (this) {
        QuizCreationMethod.fileExtraction => Icons.fact_check_outlined,
        QuizCreationMethod.fileGeneration => Icons.auto_awesome_rounded,
        QuizCreationMethod.topic => Icons.lightbulb_outline_rounded,
        QuizCreationMethod.pastedText => Icons.content_paste_rounded,
        QuizCreationMethod.voice => Icons.mic_rounded,
        QuizCreationMethod.manual => Icons.edit_note_rounded,
      };

  /// The chooser's group heading for this method.
  String get group => switch (this) {
        QuizCreationMethod.fileExtraction ||
        QuizCreationMethod.fileGeneration =>
          'من ملف',
        QuizCreationMethod.topic ||
        QuizCreationMethod.pastedText ||
        QuizCreationMethod.voice =>
          'بالذكاء الاصطناعي',
        QuizCreationMethod.manual => 'بنفسك',
      };
}

/// How long the chooser ignores a second tap after accepting one.
/// A double-tap on a method card used to call the creator twice
/// before the pushed route covered the chooser, stacking two source
/// screens; the same fumble on restore/discard could fire both.
/// Returning from a source screen and tapping again takes longer
/// than this, so a deliberate tap is never eaten.
const Duration quizCreationTapGuardWindow = Duration(milliseconds: 400);

/// The restorable-draft question count in honest Arabic: clamped so
/// a bad count never renders negative, and pluralised (سؤال واحد /
/// سؤالين / ٣ أسئلة / ١١ سؤال) instead of «$n سؤال» for every n.
String quizRestorableDraftCountLabel(int questions) {
  final count = questions < 0 ? 0 : questions;
  return switch (count) {
    0 => 'من غير أسئلة',
    1 => 'سؤال واحد',
    2 => 'سؤالين',
    >= 3 && <= 10 => '$count أسئلة',
    _ => '$count سؤال',
  };
}

bool _isArabicLetter(int rune) =>
    (rune >= 0x0621 && rune <= 0x064A) ||
    (rune >= 0x066E && rune <= 0x06D3) ||
    (rune >= 0x06FA && rune <= 0x06FC) ||
    (rune >= 0x06FF && rune <= 0x08FF) ||
    (rune >= 0xFB50 && rune <= 0xFDFF) ||
    (rune >= 0xFE70 && rune <= 0xFEFF);

/// Drops characters that can spoof what a label says — bidi overrides
/// and isolates, direction marks, zero-width joiners and raw control
/// codes — while keeping the visible words exactly as written.
String _stripSpoofingChars(String raw) {
  final kept = <int>[];
  for (final rune in raw.runes) {
    if ((rune >= 0x202A && rune <= 0x202E) ||
        (rune >= 0x2066 && rune <= 0x2069) ||
        rune == 0x200E ||
        rune == 0x200F ||
        rune == 0x061C ||
        rune == 0xFEFF ||
        rune == 0x2060 ||
        (rune < 0x20 && rune != 0x0A && rune != 0x09) ||
        (rune >= 0x7F && rune <= 0x9F)) {
      continue;
    }
    kept.add(rune);
  }
  return String.fromCharCodes(kept);
}

String _capRunes(String text, int maxRunes) {
  final runes = text.runes.toList(growable: false);
  if (runes.length <= maxRunes) return text;
  return '${String.fromCharCodes(runes.take(maxRunes - 1))}…';
}

/// A name shown on the chooser — a classroom, a file, a saved draft's
/// title. Latin names stay (they are the maker's own words), but the
/// label is one clean line: no embedded newlines pushing the card
/// apart, no bidi override reordering it into a different name, and
/// bounded so a megabyte title cannot bloat the semantics tree.
String quizCreationLabelText(String raw, {int maxRunes = 120}) {
  final oneLine =
      _stripSpoofingChars(raw).replaceAll(RegExp(r'[\s\u00A0]+'), ' ').trim();
  return _capRunes(oneLine, maxRunes < 2 ? 2 : maxRunes);
}

/// A sentence the chooser says to the maker — an error or a note that
/// arrived from the creator/worker. It is shown only when it actually
/// reads as Arabic addressed to a member: a raw English exception, a
/// link, a stack fragment or a bare code is replaced by [fallback]
/// instead of reaching the screen verbatim, and an Arabic sentence
/// with a raw exception tail is cut where the tail starts. Length is
/// bounded so one runaway message cannot bury the method list.
String quizCreationMemberText(String? raw, {required String fallback}) {
  if (raw == null) return fallback;
  var text = _stripSpoofingChars(raw)
      .replaceAll(RegExp(r'(https?://|www\.)\S+', caseSensitive: false), ' ');
  var cut = text.length;
  for (final marker in const [
    'Exception',
    'Stack trace',
    'stack trace',
    '#0 ',
    'Socket',
    'Handshake',
    'CERTIFICATE',
    'null check operator',
    'errno',
  ]) {
    final at = text.indexOf(marker);
    if (at >= 0 && at < cut) cut = at;
  }
  text = text
      .substring(0, cut)
      .replaceAll(RegExp(r'[ \t]+'), ' ')
      .replaceAll(RegExp(r'\n{3,}'), '\n\n')
      .trim()
      .replaceAll(RegExp(r'[\s:،\-–(]+$'), '');
  if (!text.runes.any(_isArabicLetter)) return fallback;
  return _capRunes(text, 600);
}

/// The entry to creating a quiz: a list of the methods, and nothing
/// else. Tapping one opens that method's own screen; no method's form,
/// settings or progress lives here. What does live here is the state of
/// the draft behind it — a saved draft offered back, a file job still
/// running on the worker, a failure said in words — so returning here
/// never hides work in progress.
class QuizCreationChooserScreen extends StatefulWidget {
  const QuizCreationChooserScreen({
    super.key,
    required this.onSelect,
    this.classroomName,
    this.sourceFileName = '',
    this.extracting = false,
    this.uploadProgress = 0,
    this.extractionNote,
    this.error,
    this.onResumeJob,
    this.hasDraft = false,
    this.onContinueDraft,
    this.restorableDraftTitle,
    this.restorableDraftQuestions = 0,
    this.onRestoreDraft,
    this.onDiscardDraft,
  });

  final ValueChanged<QuizCreationMethod> onSelect;

  /// Create-for-class destination, named before any method is chosen so
  /// the maker knows where the quiz will land.
  final String? classroomName;

  /// The last file chosen, named here so reopening a file method is a
  /// continuation, not a fresh start.
  final String sourceFileName;

  /// A file job is still running on the worker. The other source
  /// methods wait for it (its questions would land over a second
  /// source's work); the draft and manual writing stay open.
  final bool extracting;
  final double uploadProgress;
  final String? extractionNote;
  final String? error;
  final VoidCallback? onResumeJob;

  /// The draft behind this chooser already holds work (a title or a
  /// complete question): offer it back before any new method replaces
  /// its questions.
  final bool hasDraft;
  final VoidCallback? onContinueDraft;

  /// A local autosave from a previous opening, offered before typing.
  final String? restorableDraftTitle;
  final int restorableDraftQuestions;
  final VoidCallback? onRestoreDraft;
  final Future<void> Function()? onDiscardDraft;

  @override
  State<QuizCreationChooserScreen> createState() =>
      _QuizCreationChooserScreenState();
}

class _QuizCreationChooserScreenState extends State<QuizCreationChooserScreen> {
  Timer? _tapGuardTimer;
  bool _tapGuarded = false;

  /// A discard is in flight: restore must not race it, and a second
  /// discard must not queue behind the first.
  bool _discardingDraft = false;

  /// Said out loud when discarding the saved draft fails; the
  /// discarded future used to be dropped, so the failure was silent
  /// and the draft simply reappeared next opening.
  String? _discardError;

  /// Which saved-draft offer the state above belongs to. A discard
  /// still in flight when a different draft is offered (the maker
  /// typed a new one, the account switched) must not label the new
  /// card with the old delete's failure, nor keep its doors shut.
  int _draftOfferGeneration = 0;

  @override
  void didUpdateWidget(QuizCreationChooserScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    // A different draft offered is a new offer: a previous discard
    // failure no longer describes what is on screen.
    if (oldWidget.restorableDraftTitle != widget.restorableDraftTitle ||
        oldWidget.restorableDraftQuestions != widget.restorableDraftQuestions) {
      _discardError = null;
      _draftOfferGeneration++;
      _discardingDraft = false;
      // The new offer's first tap is deliberate, not the tail of a
      // fumble on the previous card.
      _tapGuarded = false;
      _tapGuardTimer?.cancel();
    }
  }

  @override
  void dispose() {
    _tapGuardTimer?.cancel();
    super.dispose();
  }

  /// Accepts one tap and ignores the rest for
  /// [quizCreationTapGuardWindow]: method selection, continuing,
  /// restoring and resuming all leave this screen or replace the
  /// draft, so a second tap in the same fumble must not repeat or
  /// contradict the first.
  bool _acceptTap() {
    if (_tapGuarded || _discardingDraft) return false;
    _tapGuarded = true;
    _tapGuardTimer?.cancel();
    _tapGuardTimer = Timer(quizCreationTapGuardWindow, () {
      _tapGuarded = false;
    });
    return true;
  }

  Future<void> _discardDraft() async {
    final onDiscard = widget.onDiscardDraft;
    if (onDiscard == null || !_acceptTap()) return;
    final generation = _draftOfferGeneration;
    setState(() {
      _discardingDraft = true;
      _discardError = null;
    });
    try {
      await onDiscard();
    } catch (_) {
      if (mounted && generation == _draftOfferGeneration) {
        setState(() =>
            _discardError = 'ما عرفناش نمسح المسودة المحفوظة من الجهاز، فممكن '
                'تظهر لك تاني لما تفتح إنشاء اختبار.');
      }
    } finally {
      if (mounted && generation == _draftOfferGeneration) {
        setState(() => _discardingDraft = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    final classroom = quizCreationLabelText(widget.classroomName ?? '');
    final errorText = quizCreationMemberText(
      widget.error,
      fallback: 'حصلت مشكلة وإحنا بنجهّز الاختبار.',
    );
    final noteText =
        quizCreationMemberText(widget.extractionNote, fallback: '');
    var riseIndex = 0;
    return QsPaper(
      child: SafeArea(
        bottom: false,
        child: ListView(
          key: const PageStorageKey('quiz-creation-chooser'),
          padding: EdgeInsetsDirectional.fromSTEB(
            QsSpace.page,
            QsSpace.md,
            QsSpace.page,
            QsSpace.bottomBarClearanceFor(context),
          ),
          children: [
            QsRise(
              index: riseIndex++,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    'إنشاء اختبار',
                    style: QsType.title(t).copyWith(fontSize: 24),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    'الأسئلة هتيجي منين؟ اختر طريقة، وكل طريقة ليها '
                    'صفحتها لوحدها من أولها لآخرها. الأسئلة هترجع '
                    'تراجعها وتعدلها قبل النشر في كل الحالات.',
                    style: QsType.small(t).copyWith(height: 1.65),
                  ),
                  if (classroom.isNotEmpty) ...[
                    const SizedBox(height: QsSpace.sm),
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Icon(Icons.school_rounded, size: 17, color: t.accent),
                        const SizedBox(width: 7),
                        Expanded(
                          child: Text(
                            'الاختبار ده هيتنشر لفصل «$classroom» بس، مش في الكتالوج العام.',
                            maxLines: 3,
                            overflow: TextOverflow.ellipsis,
                            style: QsType.small(t).copyWith(height: 1.55),
                          ),
                        ),
                      ],
                    ),
                  ],
                ],
              ),
            ),
            if (widget.extracting) ...[
              const SizedBox(height: QsSpace.lg),
              QsRise(
                index: riseIndex++,
                child: _RunningFileCard(
                  fileName: widget.sourceFileName,
                  progress: widget.uploadProgress,
                  note: widget.extractionNote,
                  onResumeJob: widget.onResumeJob == null
                      ? null
                      : () {
                          if (_acceptTap()) widget.onResumeJob!();
                        },
                ),
              ),
            ] else if (noteText.isNotEmpty) ...[
              const SizedBox(height: QsSpace.lg),
              QsRise(
                index: riseIndex++,
                child: _NoteCard(
                  icon: Icons.fact_check_outlined,
                  text: noteText,
                ),
              ),
            ],
            if (widget.error != null && widget.error!.trim().isNotEmpty) ...[
              const SizedBox(height: QsSpace.md),
              QsRise(
                index: riseIndex++,
                child:
                    _ErrorCard(text: errorText, extracting: widget.extracting),
              ),
            ],
            if (_discardError != null) ...[
              const SizedBox(height: QsSpace.md),
              QsRise(
                index: riseIndex++,
                child: _ErrorCard(text: _discardError!, extracting: false),
              ),
            ],
            // A saved draft with neither action wired is a dead card
            // asking a question it cannot act on; offer it only when
            // at least one of restore/discard can actually run.
            if (widget.restorableDraftTitle != null &&
                (widget.onRestoreDraft != null ||
                    widget.onDiscardDraft != null)) ...[
              const SizedBox(height: QsSpace.lg),
              QsRise(
                index: riseIndex++,
                child: _RestorableDraftCard(
                  title: widget.restorableDraftTitle!,
                  questions: widget.restorableDraftQuestions,
                  busy: _discardingDraft,
                  onRestore: widget.onRestoreDraft == null
                      ? null
                      : () {
                          if (_acceptTap()) widget.onRestoreDraft!();
                        },
                  onDiscard:
                      widget.onDiscardDraft == null ? null : _discardDraft,
                ),
              ),
            ],
            if (widget.hasDraft) ...[
              const SizedBox(height: QsSpace.lg),
              QsRise(
                index: riseIndex++,
                child: QsCard(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text('عندك مسودة شغالة', style: QsType.cardTitle(t)),
                      const SizedBox(height: 6),
                      Text(
                        'رجوعك هنا ما ضيّعش حاجة. كمّل المسودة زي ما '
                        'هي، أو اختر طريقة جديدة — وخلي بالك إن '
                        'الاستخراج أو التوليد بيستبدل أسئلة المسودة '
                        'الحالية.',
                        style: QsType.small(t).copyWith(height: 1.65),
                      ),
                      const SizedBox(height: QsSpace.md),
                      // The warning above is owed even when no
                      // continue door is wired: picking a source
                      // still replaces the draft's questions.
                      if (widget.onContinueDraft != null)
                        QsPrimaryButton(
                          label: 'كمّل المسودة',
                          icon: Icons.edit_note_rounded,
                          onPressed: () {
                            if (_acceptTap()) widget.onContinueDraft!();
                          },
                        ),
                    ],
                  ),
                ),
              ),
            ],
            for (final group in const [
              'من ملف',
              'بالذكاء الاصطناعي',
              'بنفسك',
            ]) ...[
              const SizedBox(height: QsSpace.xl),
              QsRise(
                index: riseIndex++,
                child: Text(group, style: QsType.section(t)),
              ),
              const SizedBox(height: QsSpace.sm),
              for (final method in QuizCreationMethod.values.where(
                (method) => method.group == group,
              )) ...[
                QsRise(
                  index: riseIndex++,
                  child: _MethodCard(
                    method: method,
                    fileName: method == QuizCreationMethod.fileExtraction ||
                            method == QuizCreationMethod.fileGeneration
                        ? widget.sourceFileName
                        : '',
                    // While a file job runs, the other sources wait so
                    // its questions cannot land over a second source's
                    // work; writing by hand stays open.
                    onTap:
                        widget.extracting && method != QuizCreationMethod.manual
                            ? null
                            : () {
                                if (_acceptTap()) widget.onSelect(method);
                              },
                  ),
                ),
                const SizedBox(height: QsSpace.sm),
              ],
            ],
            if (widget.extracting) ...[
              const SizedBox(height: QsSpace.xs),
              Text(
                'طرق الاستخراج والتوليد مقفولة لحد ما شغل الملف يخلص، '
                'عشان أسئلته ما تنزلش فوق شغل بدأته في طريقة تانية. '
                '${widget.restorableDraftTitle != null && widget.onRestoreDraft != null ? 'تقدر تكمّل المسودة أو تستعيد المحفوظة أو تكتب يدويًا' : 'تقدر تكمّل المسودة أو تكتب يدويًا'}'
                '، وخلي بالك إن أسئلة الملف هتنزل مكان الأسئلة '
                'الحالية لما تخلص.',
                style: QsType.micro(t).copyWith(height: 1.55),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// One method on the chooser: a full-width card that opens that
/// method's own screen. Selection feedback is the press squash and the
/// route's own transition; nothing expands in place.
class _MethodCard extends StatelessWidget {
  const _MethodCard({
    required this.method,
    required this.fileName,
    required this.onTap,
  });

  final QuizCreationMethod method;
  final String fileName;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    final enabled = onTap != null;
    final shownFileName = quizCreationLabelText(fileName);
    return QsPressable(
      borderRadius: QsRadius.tile,
      onTap: onTap,
      semanticLabel: method.title,
      child: AnimatedOpacity(
        duration:
            qsReduceMotion(context) ? QsMotion.reducedFade : QsMotion.tabSwitch,
        opacity: enabled ? 1 : .55,
        child: Container(
          padding: const EdgeInsets.all(QsSpace.md),
          decoration: BoxDecoration(
            color: t.paperRaised,
            borderRadius: BorderRadius.circular(QsRadius.tile),
            border: Border.all(color: t.lineStrong),
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              QsIconTile(icon: method.icon, size: 42),
              const SizedBox(width: QsSpace.sm),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      method.title,
                      style: QsType.small(t).copyWith(
                        fontSize: 15,
                        fontWeight: FontWeight.w900,
                        color: t.ink,
                        height: 1.4,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      method.subtitle,
                      style: QsType.micro(t).copyWith(height: 1.55),
                    ),
                    if (shownFileName.isNotEmpty) ...[
                      const SizedBox(height: 5),
                      Text(
                        'آخر ملف: $shownFileName',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: QsType.micro(t).copyWith(
                          color: t.accent,
                          fontWeight: FontWeight.w800,
                          height: 1.45,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(width: QsSpace.sm),
              // Forward in RTL points to the end side: the left.
              Padding(
                padding: const EdgeInsets.only(top: 10),
                child: Icon(
                  Icons.arrow_back_rounded,
                  size: 18,
                  color: enabled ? t.accent : t.inkFaint,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// A file job still running on the worker, on the chooser where the
/// maker lands when they walk back in.
class _RunningFileCard extends StatelessWidget {
  const _RunningFileCard({
    required this.fileName,
    required this.progress,
    required this.note,
    required this.onResumeJob,
  });

  final String fileName;
  final double progress;
  final String? note;
  final VoidCallback? onResumeJob;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    // A non-finite fraction (a zero-byte total upstream) must not take
    // the chooser down with it.
    final percent =
        progress.isFinite ? (progress.clamp(0.0, 1.0) * 100).round() : 0;
    final shownFileName = quizCreationLabelText(fileName);
    final shownNote = quizCreationMemberText(note, fallback: '');
    return QsCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const QsIconTile(icon: Icons.hourglass_top_rounded, size: 38),
              const SizedBox(width: QsSpace.sm),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      shownFileName.isEmpty
                          ? 'بيتقرأ الملف دلوقتي'
                          : shownFileName,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: QsType.cardTitle(t),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      shownNote.isNotEmpty
                          ? shownNote
                          : 'الشغل شغال على الخادم، والأسئلة هتنزل في '
                              'المسودة أول ما تخلص.',
                      style: QsType.small(t).copyWith(height: 1.6),
                    ),
                  ],
                ),
              ),
            ],
          ),
          if (percent > 0) ...[
            const SizedBox(height: QsSpace.md),
            QsProgressBar(
              value: percent,
              total: 100,
              remainingLabel: 'بيتقرأ الملف دلوقتي',
            ),
          ],
          if (onResumeJob != null) ...[
            const SizedBox(height: QsSpace.md),
            QsGhostButton(
              label: 'حدّث حالة القراءة',
              icon: Icons.refresh_rounded,
              onPressed: onResumeJob,
            ),
          ],
        ],
      ),
    );
  }
}

class _NoteCard extends StatelessWidget {
  const _NoteCard({required this.icon, required this.text});

  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    return Container(
      padding: const EdgeInsets.all(QsSpace.md),
      decoration: BoxDecoration(
        color: t.accent.withValues(alpha: t.isDark ? .14 : .08),
        borderRadius: BorderRadius.circular(QsRadius.tile),
        border: Border.all(
          color: t.accent.withValues(alpha: t.isDark ? .4 : .3),
        ),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 18, color: t.accent),
          const SizedBox(width: 8),
          Expanded(
            child: Text(text, style: QsType.small(t).copyWith(height: 1.65)),
          ),
        ],
      ),
    );
  }
}

class _ErrorCard extends StatelessWidget {
  const _ErrorCard({required this.text, required this.extracting});

  final String text;

  /// While a file job runs the source methods are closed, so the
  /// reassurance must not tell the maker to just try one again.
  final bool extracting;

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
                Text(text, style: QsType.small(t).copyWith(height: 1.65)),
                const SizedBox(height: 4),
                Text(
                  extracting
                      ? 'مسودتك زي ما هي ما ضاعتش. طرق الاستخراج '
                          'والتوليد مقفولة لحد ما شغل الملف يخلص، '
                          'وبعدها تقدر تجرّب تاني.'
                      : 'مسودتك زي ما هي ما ضاعتش. جرّب الطريقة تاني، أو '
                          'اختر طريقة تانية من اللي تحت.',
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

class _RestorableDraftCard extends StatelessWidget {
  const _RestorableDraftCard({
    required this.title,
    required this.questions,
    required this.busy,
    required this.onRestore,
    required this.onDiscard,
  });

  final String title;
  final int questions;

  /// A discard is in flight: both doors close until it settles, so
  /// restore cannot race the delete it contradicts.
  final bool busy;
  final VoidCallback? onRestore;
  final Future<void> Function()? onDiscard;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    final cleanTitle = quizCreationLabelText(title);
    final shown = cleanTitle.isEmpty ? 'مسودة من غير اسم' : cleanTitle;
    return QsCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const QsIconTile(icon: Icons.history_rounded, size: 38),
              const SizedBox(width: QsSpace.sm),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'فيه مسودة محفوظة على الجهاز',
                      style: QsType.cardTitle(t).copyWith(fontSize: 15),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      '«$shown» — '
                      '${quizRestorableDraftCountLabel(questions)}.'
                      '${onRestore != null ? ' تكمّل من مكان ما وقفت؟' : ' لو بدأت من جديد هتتمسح من الجهاز.'}',
                      maxLines: 3,
                      overflow: TextOverflow.ellipsis,
                      style: QsType.small(t).copyWith(height: 1.6),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: QsSpace.md),
          Row(
            children: [
              if (onRestore != null)
                Expanded(
                  // No spinner here: restore is not the work in
                  // flight, the discard beside it is. It only closes.
                  child: QsPrimaryButton(
                    label: 'استعدها',
                    icon: Icons.restore_rounded,
                    onPressed: busy ? null : onRestore,
                  ),
                ),
              if (onRestore != null && onDiscard != null)
                const SizedBox(width: QsSpace.sm),
              if (onDiscard != null)
                Expanded(
                  child: QsGhostButton(
                    label: busy ? 'بيتمسح...' : 'ابدأ من جديد',
                    icon: Icons.delete_outline_rounded,
                    onPressed: busy ? null : () => onDiscard!(),
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

/// What an AI source screen hands back when its questions are ready:
/// the generated quiz and which source made it. A plain back hands
/// back nothing, and the typed input stays in the creator's draft.
typedef QuizAiGenerationResult = ({
  GeneratedQuizResult result,
  String sourceLabel,
});

/// The shared frame of the three AI source screens: back row with the
/// source's own pill, the source's panel and nothing of any other
/// source, then the AI-name lock. Each concrete screen below fixes its
/// source; there is no switch between them here.
class _AiSourceScreenFrame extends StatefulWidget {
  const _AiSourceScreenFrame({
    required this.source,
    required this.pillLabel,
    required this.generator,
    required this.draft,
    required this.aiTitleLocked,
    required this.onToggleAiTitle,
    required this.readAiTitleLocked,
  });

  final CreatorAiSource source;
  final String pillLabel;
  final QuizAiGenerator generator;
  final CreatorAiDraft draft;
  final bool aiTitleLocked;
  final VoidCallback? onToggleAiTitle;

  /// The lock lives in the creator draft behind this route; the reader
  /// lets the page show its current state after a toggle, the same way
  /// the file screens do.
  final bool Function()? readAiTitleLocked;

  @override
  State<_AiSourceScreenFrame> createState() => _AiSourceScreenFrameState();
}

class _AiSourceScreenFrameState extends State<_AiSourceScreenFrame> {
  late bool _aiTitleLocked = widget.aiTitleLocked;

  /// The result leaves this page exactly once. A duplicate or late
  /// generation callback after the first pop (or after the maker
  /// backed out and another route is current) must not pop whatever
  /// route happens to be on top then.
  bool _handedBack = false;

  /// A result that arrived while another route (a dialog, a picker)
  /// sat on top of this page. It used to be dropped on the floor:
  /// the panel calls back exactly once, so the questions vanished
  /// and the maker was left on a finished page with nothing landed.
  /// It is held here and handed back the moment this route is the
  /// current one again.
  QuizAiGenerationResult? _pendingHandBack;
  Timer? _pendingHandBackTimer;

  @override
  void didUpdateWidget(_AiSourceScreenFrame oldWidget) {
    super.didUpdateWidget(oldWidget);
    // Without a reader the local copy is what shows; a parent rebuild
    // carrying a new lock state (draft reset, account switch) must
    // not leave the card showing the previous draft's lock.
    if (oldWidget.aiTitleLocked != widget.aiTitleLocked) {
      _aiTitleLocked = widget.aiTitleLocked;
    }
    // A different source reusing this frame's state is a new page in
    // everything but identity: the previous source's handed-back
    // latch (and any result still held for it) must not swallow the
    // new source's questions.
    if (oldWidget.source != widget.source) {
      _handedBack = false;
      _pendingHandBack = null;
      _pendingHandBackTimer?.cancel();
      _pendingHandBackTimer = null;
      _aiTitleLocked = widget.aiTitleLocked;
    }
  }

  @override
  void dispose() {
    _pendingHandBackTimer?.cancel();
    super.dispose();
  }

  bool get _lockedNow => widget.readAiTitleLocked?.call() ?? _aiTitleLocked;

  void _handBack(GeneratedQuizResult result, String sourceLabel) {
    if (_handedBack || !mounted) return;
    // First result wins; a duplicate callback cannot replace the
    // questions already waiting to land.
    _pendingHandBack ??= (result: result, sourceLabel: sourceLabel);
    _tryHandBack();
    if (!_handedBack && _pendingHandBack != null) {
      _pendingHandBackTimer ??=
          Timer.periodic(const Duration(milliseconds: 250), (_) {
        _tryHandBack();
      });
    }
  }

  void _tryHandBack() {
    if (_handedBack || !mounted) return;
    final pending = _pendingHandBack;
    if (pending == null) return;
    if (!(ModalRoute.of(context)?.isCurrent ?? false)) return;
    _handedBack = true;
    _pendingHandBack = null;
    _pendingHandBackTimer?.cancel();
    _pendingHandBackTimer = null;
    Navigator.of(context).pop<QuizAiGenerationResult>(pending);
  }

  void _toggleAiTitle() {
    widget.onToggleAiTitle?.call();
    if (mounted) setState(() => _aiTitleLocked = _lockedNow);
  }

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    return Scaffold(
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
                    const QsBackButton(),
                    const Spacer(),
                    QsPill(
                      label: widget.pillLabel,
                      icon: Icons.auto_awesome_rounded,
                      tone: QsPillTone.brass,
                    ),
                  ],
                ),
              ),
              Expanded(
                child: ListView(
                  key: PageStorageKey('quiz-ai-source-${widget.source.name}'),
                  padding: EdgeInsetsDirectional.fromSTEB(
                    QsSpace.page,
                    QsSpace.md,
                    QsSpace.page,
                    QsSpace.bottomBarClearanceFor(context),
                  ),
                  children: [
                    QsRise(
                      child: CreatorAiPanel(
                        source: widget.source,
                        generator: widget.generator,
                        draft: widget.draft,
                        onGenerated: _handBack,
                      ),
                    ),
                    if (widget.onToggleAiTitle != null) ...[
                      const SizedBox(height: QsSpace.md),
                      QsRise(
                        index: 1,
                        child: AiTitleLockCard(
                          locked: _lockedNow,
                          verb: 'التوليد',
                          onToggle: _toggleAiTitle,
                        ),
                      ),
                    ],
                    const SizedBox(height: QsSpace.md),
                    QsRise(
                      index: 2,
                      child: Text(
                        'الرجوع من الصفحة دي ما بيضيّعش اللي كتبته: '
                        'هتلاقيه زي ما هو لو فتحتها تاني، ومسودة '
                        'الاختبار نفسها ما بتتغيرش غير لما الأسئلة '
                        'توصل.',
                        style: QsType.micro(t).copyWith(height: 1.6),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// «توليد أسئلة من موضوع» — its own screen: a topic, its difficulty
/// and language, and no pasted-text or voice field anywhere on it.
class QuizTopicGenerationScreen extends StatelessWidget {
  const QuizTopicGenerationScreen({
    super.key,
    required this.generator,
    required this.draft,
    this.aiTitleLocked = false,
    this.onToggleAiTitle,
    this.readAiTitleLocked,
  });

  final QuizAiGenerator generator;
  final CreatorAiDraft draft;
  final bool aiTitleLocked;
  final VoidCallback? onToggleAiTitle;
  final bool Function()? readAiTitleLocked;

  @override
  Widget build(BuildContext context) => _AiSourceScreenFrame(
        source: CreatorAiSource.topic,
        pillLabel: 'توليد من موضوع',
        generator: generator,
        draft: draft,
        aiTitleLocked: aiTitleLocked,
        onToggleAiTitle: onToggleAiTitle,
        readAiTitleLocked: readAiTitleLocked,
      );
}

/// «توليد أسئلة من نص ملصق» — its own screen: the pasted text and
/// nothing of the topic or voice sources.
class QuizTextGenerationScreen extends StatelessWidget {
  const QuizTextGenerationScreen({
    super.key,
    required this.generator,
    required this.draft,
    this.aiTitleLocked = false,
    this.onToggleAiTitle,
    this.readAiTitleLocked,
  });

  final QuizAiGenerator generator;
  final CreatorAiDraft draft;
  final bool aiTitleLocked;
  final VoidCallback? onToggleAiTitle;
  final bool Function()? readAiTitleLocked;

  @override
  Widget build(BuildContext context) => _AiSourceScreenFrame(
        source: CreatorAiSource.pastedText,
        pillLabel: 'توليد من نص',
        generator: generator,
        draft: draft,
        aiTitleLocked: aiTitleLocked,
        onToggleAiTitle: onToggleAiTitle,
        readAiTitleLocked: readAiTitleLocked,
      );
}

/// «توليد أسئلة من الصوت» — its own screen: dictation, a picked
/// recording and its transcript, and nothing of the topic or
/// pasted-text sources.
class QuizVoiceGenerationScreen extends StatelessWidget {
  const QuizVoiceGenerationScreen({
    super.key,
    required this.generator,
    required this.draft,
    this.aiTitleLocked = false,
    this.onToggleAiTitle,
    this.readAiTitleLocked,
  });

  final QuizAiGenerator generator;
  final CreatorAiDraft draft;
  final bool aiTitleLocked;
  final VoidCallback? onToggleAiTitle;
  final bool Function()? readAiTitleLocked;

  @override
  Widget build(BuildContext context) => _AiSourceScreenFrame(
        source: CreatorAiSource.voice,
        pillLabel: 'توليد من الصوت',
        generator: generator,
        draft: draft,
        aiTitleLocked: aiTitleLocked,
        onToggleAiTitle: onToggleAiTitle,
        readAiTitleLocked: readAiTitleLocked,
      );
}

/// «كتابة الأسئلة بنفسي» — the manual screen, and also where every
/// other method's questions land for review: basics, the editable
/// question list, settings, review and publish, with no source form of
/// any other method on it. Back — the header's arrow or the system
/// gesture — returns to the method chooser with the draft preserved,
/// instead of leaving the creator altogether.
class QuizManualCreatorScreen extends StatefulWidget {
  const QuizManualCreatorScreen({
    super.key,
    required this.onBackToChooser,
    required this.child,
  });

  final VoidCallback onBackToChooser;
  final Widget child;

  @override
  State<QuizManualCreatorScreen> createState() =>
      _QuizManualCreatorScreenState();
}

class _QuizManualCreatorScreenState extends State<QuizManualCreatorScreen> {
  Timer? _backGuardTimer;
  bool _backGuarded = false;

  @override
  void dispose() {
    _backGuardTimer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return PopScope<void>(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop || _backGuarded) return;
        // One back fumble, one trip to the chooser: a second system
        // back landing during the switch used to invoke the return
        // again on a screen that was already leaving. The guard is
        // the chooser's own tap window, so a refused return (the
        // creator is mid-save and says so) can be retried at once
        // after it, never trapped.
        _backGuarded = true;
        _backGuardTimer?.cancel();
        _backGuardTimer = Timer(quizCreationTapGuardWindow, () {
          _backGuarded = false;
        });
        widget.onBackToChooser();
      },
      child: widget.child,
    );
  }
}
