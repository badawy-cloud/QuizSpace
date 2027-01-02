// Inside one مادة: its محاضرات and سكاشن, and inside every material
// its own Cosmo explanations, its own linked quizzes and its
// مكتمل/غير مكتمل tick. Nothing here is shared between materials —
// that separation is the whole point of the structure.
import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../design/qs_motion.dart';
import '../design/qs_tokens.dart';
import '../design/qs_widgets.dart';
import '../models/profile_models.dart';
import '../models/study_subjects_models.dart';
import '../services/cosmo_attachments.dart';
import '../services/cosmo_pdf.dart';
import '../services/mobile_ai_service.dart';
import '../services/study_subjects_controller.dart';
import 'quiz_creator_screen.dart';
import 'study_subjects_section.dart';
import 'study_subjects_shared.dart';

/// Arabic-script detector for server error text, compiled once
/// instead of on every file error.
final RegExp _arabicPattern = RegExp(r'[\u0600-\u06FF]');

/// One pass over a subject's materials for everything the detail
/// screen prints: the lecture/section split, done counts per group,
/// overall completion and the saved-explanations count. The model
/// getters each re-filter the list, and this screen rebuilds on
/// every controller notify (including the 10s pending poll), so the
/// body used to walk the materials many times per rebuild. Returns
/// exactly what those getters returned.
@visibleForTesting
({
  List<StudyMaterial> lectures,
  List<StudyMaterial> sections,
  int lecturesDone,
  int sectionsDone,
  int completed,
  int explanations,
  int progressPercent,
}) studySubjectGroups(StudySubject subject) {
  final lectures = <StudyMaterial>[];
  final sections = <StudyMaterial>[];
  var lecturesDone = 0;
  var sectionsDone = 0;
  var explanations = 0;
  for (final material in subject.materials) {
    if (material.type == StudyMaterialType.lecture) {
      lectures.add(material);
      if (material.completed) lecturesDone++;
    } else {
      sections.add(material);
      if (material.completed) sectionsDone++;
    }
    for (final explanation in material.explanations) {
      if (explanation.isCompleted) explanations++;
    }
  }
  for (final explanation in subject.subjectExplanations) {
    if (explanation.isCompleted) explanations++;
  }
  final completed = lecturesDone + sectionsDone;
  final total = subject.materials.length;
  return (
    lectures: lectures,
    sections: sections,
    lecturesDone: lecturesDone,
    sectionsDone: sectionsDone,
    completed: completed,
    explanations: explanations,
    progressPercent: total == 0 ? 0 : (completed * 100 / total).round(),
  );
}

/// The two-line preview head of an explanation body. Capped before
/// flattening so a long شرح is not copied whole on every rebuild;
/// the visible head is unchanged.
@visibleForTesting
String studyExplanationPreview(String body) =>
    (body.length <= 400 ? body : body.substring(0, 400))
        .replaceAll('\n', ' ');

/// Upload ticks inside the same rounded percent paint the same bar,
/// so they are not worth a rebuild of the whole form sheet.
@visibleForTesting
bool studyUploadProgressWorthRebuild(double? current, double next) =>
    current == null || (current * 100).round() != (next * 100).round();

class StudySubjectDetailScreen extends StatefulWidget {
  const StudySubjectDetailScreen({
    super.key,
    required this.controller,
    required this.subjectId,
    required this.onOpenQuiz,
    this.cosmoAnswerer,
    this.ownQuizzes = const [],
    this.onUpgrade,
  });

  final StudySubjectsController controller;
  final String subjectId;
  final ValueChanged<String> onOpenQuiz;

  /// Injectable for tests; the app uses the real Cosmo route.
  final CosmoAnswerer? cosmoAnswerer;

  /// The member's own quizzes, for the link-existing picker.
  final List<QuizModel> ownQuizzes;
  final VoidCallback? onUpgrade;

  @override
  State<StudySubjectDetailScreen> createState() =>
      _StudySubjectDetailScreenState();
}

class _StudySubjectDetailScreenState extends State<StudySubjectDetailScreen> {
  ({String text, bool upgrade})? _notice;
  final Set<String> _expanded = {};
  final Set<String> _explaining = {};
  final Set<String> _retrying = {};
  final Set<String> _pdfBusy = {};
  final Set<String> _fileBusy = {};
  Timer? _pollTimer;

  StudySubjectsController get _controller => widget.controller;

  CosmoAnswerer get _answerer => widget.cosmoAnswerer ?? MobileAiService();

  @override
  void initState() {
    super.initState();
    _controller.addListener(_syncPolling);
    _syncPolling();
  }

  @override
  void dispose() {
    _pollTimer?.cancel();
    _controller.removeListener(_syncPolling);
    super.dispose();
  }

  /// While any explanation is pending, re-read the hub every 10s so
  /// the finished شرح appears on its own; stop the moment none is.
  /// The uid is captured per timer so an account switch never polls
  /// (or paints) the previous account's pending rows.
  void _syncPolling() {
    final pending = _controller.data?.hasPendingExplanation ?? false;
    if (!pending) {
      _pollTimer?.cancel();
      _pollTimer = null;
      return;
    }
    if (_pollTimer != null) return;
    final uid = _controller.uid;
    _pollTimer = Timer.periodic(const Duration(seconds: 10), (_) {
      if (!mounted || _controller.uid != uid) {
        _pollTimer?.cancel();
        _pollTimer = null;
        return;
      }
      unawaited(_controller.refresh());
    });
  }

  void _showNotice(String text, bool upgrade) {
    if (mounted) setState(() => _notice = (text: text, upgrade: upgrade));
  }

  StudySubject? get _subject => _controller.data?.subjectById(widget.subjectId);

  Future<void> _addMaterial(StudyMaterialType type) async {
    final subject = _subject;
    if (subject == null) return;
    await QsSheet.show<void>(
      context,
      builder: (_) => _MaterialFormSheet(
        controller: _controller,
        subject: subject,
        initialType: type,
        onNotice: _showNotice,
        onUpgrade: widget.onUpgrade,
      ),
    );
  }

  Future<void> _editMaterial(
      StudySubject subject, StudyMaterial material) async {
    await QsSheet.show<void>(
      context,
      builder: (_) => _MaterialFormSheet(
        controller: _controller,
        subject: subject,
        initialType: material.type,
        existing: material,
        onNotice: _showNotice,
        onUpgrade: widget.onUpgrade,
      ),
    );
  }

  Future<void> _toggle(StudyMaterial material) async {
    final result = await _controller.toggleCompleted(material);
    if (mounted) studyResultOk(result, _showNotice);
  }

  /// «اشرحلي بكوزمو» for one material: the server creates a pending
  /// explanation and Cosmo produces the شرح in the background (from
  /// the material's saved file itself). Nothing is downloaded or
  /// chatted here, and no ack text is ever saved as the explanation —
  /// the pending card below turns into the شرح when it lands.
  Future<void> _explain(StudySubject subject, StudyMaterial material) async {
    if (_explaining.contains(material.id)) return;
    setState(() => _explaining.add(material.id));
    try {
      final result =
          await _controller.requestExplanation(material, answerer: _answerer);
      if (!mounted) return;
      if (studyResultOk(result, _showNotice)) {
        setState(() => _expanded.add(material.id));
        final pending =
            _controller.data?.materialById(material.id)?.hasPendingExplanation ??
                true;
        _showNotice(
          pending
              ? 'الشرح بيتجهز عند كوزمو… هيظهر هنا لوحده، وتقدر تقفل وترجع.'
              : 'الشرح جاهز هنا في العنصر ده.',
          false,
        );
      }
    } finally {
      if (mounted) setState(() => _explaining.remove(material.id));
    }
  }

  /// «حاول تاني» on a failed explanation row.
  Future<void> _retryExplanation(
      StudyMaterial material, StudyExplanation explanation) async {
    if (_retrying.contains(explanation.id)) return;
    setState(() => _retrying.add(explanation.id));
    try {
      final result = await _controller.retryExplanation(explanation,
          answerer: _answerer);
      if (!mounted) return;
      if (studyResultOk(result, _showNotice)) {
        setState(() => _expanded.add(material.id));
        _showNotice(
          'الشرح بيتجهز عند كوزمو… هيظهر هنا لوحده، وتقدر تقفل وترجع.',
          false,
        );
      }
    } finally {
      if (mounted) setState(() => _retrying.remove(explanation.id));
    }
  }

  /// «افتح PDF» / «نزّل PDF» for a completed explanation: the styled
  /// Cosmo PDF (title + body) through the system save dialog, so the
  /// member picks where it lands and opens it from there.
  Future<void> _saveExplanationPdf(StudyExplanation explanation) async {
    if (_pdfBusy.contains(explanation.id)) return;
    setState(() => _pdfBusy.add(explanation.id));
    try {
      final saved = await saveCosmoStyledPdf(
        title: explanation.title.isEmpty ? 'شرح كوزمو' : explanation.title,
        markdown: explanation.bodyMd,
      );
      if (!mounted) return;
      _showNotice(
        saved == null
            ? 'مفيش ملف اتحفظ. اضغط تاني واختار مكان الحفظ.'
            : 'اتحفظ ملف PDF «${saved.split('/').last}» في المكان اللي اخترته.',
        false,
      );
    } catch (_) {
      if (mounted) {
        _showNotice('تعذر عمل ملف PDF دلوقتي. افتح الشرح وانسخ النص بدل كده.',
            false);
      }
    } finally {
      if (mounted) setState(() => _pdfBusy.remove(explanation.id));
    }
  }

  /// Create a quiz for this material through the existing create flow;
  /// when it publishes, it links itself back to the material.
  Future<void> _createQuiz(StudySubject subject, StudyMaterial material) async {
    if (_fileBusy.contains(material.id)) return;
    // A saved file opens in the creator already loaded, so its
    // questions come from the file itself; the created quiz still
    // links back below. A download refusal is said, not skipped.
    ({String name, Uint8List bytes})? document;
    if (material.hasReadyFile) {
      setState(() => _fileBusy.add(material.id));
      try {
        final downloaded =
            await _controller.downloadMaterialFileBytes(material);
        document = (
          name: downloaded.info.fileName.isNotEmpty
              ? downloaded.info.fileName
              : material.file!.name,
          bytes: Uint8List.fromList(downloaded.bytes),
        );
      } catch (error) {
        if (mounted) {
          _showNotice(_fileErrorText(error), false);
        }
        return;
      } finally {
        if (mounted) setState(() => _fileBusy.remove(material.id));
      }
      if (!mounted) return;
    }
    ({String id, String title})? created;
    await Navigator.of(context).push(
      QsRoute(
        builder: (_) => Scaffold(
          appBar: AppBar(title: Text('اختبار على ${material.title}')),
          body: QuizCreatorScreen(
            repository: _controller.repository,
            initialDocument: document,
            initialTitle: 'اختبار ${material.title}',
            initialCategory: subject.name,
            onQuizCreated: (quiz) => created = quiz,
          ),
        ),
      ),
    );
    if (!mounted || created == null) return;
    final result =
        await _controller.linkQuiz(material: material, quizId: created!.id);
    if (!mounted) return;
    if (studyResultOk(result, _showNotice)) {
      setState(() => _expanded.add(material.id));
      _showNotice(
          'اتنشر «${created!.title}» واتربط بـ${material.type.label} «${material.title}».',
          false);
    }
  }

  Future<void> _linkExisting(StudyMaterial material) async {
    final linkedIds = {for (final q in material.quizzes) q.quizId};
    final candidates = [
      for (final quiz in widget.ownQuizzes)
        if (!linkedIds.contains(quiz.id)) quiz,
    ];
    final picked = await QsSheet.show<QuizModel>(
      context,
      builder: (sheetContext) {
        final t = sheetContext.qs;
        return QsSheetSurface(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text('اربط اختبار من اختباراتك', style: QsType.cardTitle(t)),
              const SizedBox(height: QsSpace.sm),
              if (candidates.isEmpty)
                Text(
                  widget.ownQuizzes.isEmpty
                      ? 'لسه معملتش اختبارات، أو قائمتها مش محملة دلوقتي. '
                          '«اعمل اختبار» هيعمل واحد جديد ويربطه هنا على طول.'
                      : 'كل اختباراتك مربوطة بالعنصر ده أصلًا.',
                  style: QsType.small(t).copyWith(height: 1.6),
                )
              else
                Flexible(
                  child: ListView.builder(
                    shrinkWrap: true,
                    itemCount: candidates.length,
                    itemBuilder: (context, index) {
                      final quiz = candidates[index];
                      return InkWell(
                          onTap: () => Navigator.of(sheetContext).pop(quiz),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                                vertical: QsSpace.sm),
                            child: Row(
                              children: [
                                const QsIconTile(
                                    icon: Icons.quiz_rounded, size: 36),
                                const SizedBox(width: QsSpace.sm),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(quiz.title,
                                          maxLines: 2,
                                          overflow: TextOverflow.ellipsis,
                                          style: QsType.body(t)),
                                      Text(
                                        [
                                          quiz.category,
                                          if (quiz.questionsCount > 0)
                                            '${quiz.questionsCount} سؤال',
                                        ].join(' • '),
                                        style: QsType.micro(t),
                                      ),
                                    ],
                                  ),
                                ),
                                Icon(Icons.add_circle_outline_rounded,
                                    color: t.inkFaint),
                              ],
                            ),
                          ),
                      );
                    },
                  ),
                ),
              const SizedBox(height: QsSpace.sm),
              QsGhostButton(
                label: 'إلغاء',
                onPressed: () => Navigator.of(sheetContext).pop(),
              ),
            ],
          ),
        );
      },
    );
    if (!mounted || picked == null) return;
    final result =
        await _controller.linkQuiz(material: material, quizId: picked.id);
    if (mounted && studyResultOk(result, _showNotice)) {
      setState(() => _expanded.add(material.id));
    }
  }

  Future<void> _openMaterialRef(StudyMaterial material) async {
    final ref = (material.sourceRef ?? '').trim();
    if (material.kind == 'link' && ref.isNotEmpty) {
      final uri = Uri.tryParse(ref);
      var opened = false;
      if (uri != null && (uri.scheme == 'https' || uri.scheme == 'http')) {
        opened = await launchUrl(uri, mode: LaunchMode.externalApplication);
      }
      if (!opened && mounted) {
        _showNotice('مش قادرين نفتح الرابط ده دلوقتي: $ref', false);
      }
    }
  }

  String _fileErrorText(Object error) {
    final message = error.toString().replaceFirst('Exception: ', '');
    return _arabicPattern.hasMatch(message)
        ? message
        : 'تعذر الوصول للملف دلوقتي. اتأكد من الاتصال وجرّب تاني.';
  }

  /// «افتح/نزّل»: a fresh signed URL, opened externally — the browser
  /// or viewer app shows/downloads it; nothing is cached in the app.
  Future<void> _openFile(StudyMaterial material) async {
    if (_fileBusy.contains(material.id)) return;
    if (!material.hasReadyFile) {
      _showNotice(
        'الملف ده مش محفوظ هنا — العنصر اتسجل باسمه بس. '
        'عدّل العنصر وارفع الملف عشان يتحفظ ويتفتح من هنا.',
        false,
      );
      return;
    }
    setState(() => _fileBusy.add(material.id));
    try {
      final info = await _controller.studyFileDownloadUrl(material);
      final uri = Uri.tryParse(info.url);
      var opened = false;
      if (uri != null && (uri.scheme == 'https' || uri.scheme == 'http')) {
        opened = await launchUrl(uri, mode: LaunchMode.externalApplication);
      }
      if (!opened && mounted) {
        _showNotice('مش قادرين نفتح الملف دلوقتي. جرّب تاني بعد لحظة.', false);
      }
    } catch (error) {
      if (mounted) _showNotice(_fileErrorText(error), false);
    } finally {
      if (mounted) setState(() => _fileBusy.remove(material.id));
    }
  }

  Future<void> _deleteMaterial(StudyMaterial material) async {
    final confirmed = await confirmStudyDelete(
      context,
      title: 'تحذف ${material.type.label} «${material.title}»؟',
      body: 'هيتمسح العنصر بشروحاته وروابط اختباراته وعلامة إكماله. '
          'الاختبارات نفسها مش هتتمسح.',
    );
    if (!confirmed || !mounted) return;
    final result = await _controller.deleteMaterial(material);
    if (mounted) studyResultOk(result, _showNotice);
  }

  Future<void> _subjectMenu(StudySubject subject) async {
    final action = await QsSheet.show<String>(
      context,
      builder: (sheetContext) {
        final t = sheetContext.qs;
        Widget row(IconData icon, String label, String value) => InkWell(
              onTap: () => Navigator.of(sheetContext).pop(value),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: QsSpace.md),
                child: Row(
                  children: [
                    Icon(icon, size: 20, color: t.inkSoft),
                    const SizedBox(width: QsSpace.sm),
                    Text(label, style: QsType.body(t)),
                  ],
                ),
              ),
            );
        return QsSheetSurface(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(subject.name, style: QsType.cardTitle(t)),
              const SizedBox(height: QsSpace.sm),
              row(Icons.edit_rounded, 'عدّل المادة', 'edit'),
              row(
                subject.archived
                    ? Icons.unarchive_outlined
                    : Icons.archive_outlined,
                subject.archived ? 'رجّعها من الأرشيف' : 'أرشف المادة',
                'archive',
              ),
              row(Icons.delete_outline_rounded, 'احذف المادة', 'delete'),
            ],
          ),
        );
      },
    );
    if (!mounted || action == null) return;
    switch (action) {
      case 'edit':
        await showStudySubjectForm(
          context,
          controller: _controller,
          existing: subject,
          onNotice: _showNotice,
          onUpgrade: widget.onUpgrade,
        );
      case 'archive':
        final result =
            await _controller.setSubjectArchived(subject, !subject.archived);
        if (mounted) studyResultOk(result, _showNotice);
      case 'delete':
        final confirmed = await confirmStudyDelete(
          context,
          title: 'تحذف مادة «${subject.name}»؟',
          body:
              'هتتمسح المادة بمحاضراتها وسكاشنها وشروحاتها وروابط اختباراتها. الاختبارات نفسها في «اختباراتي» مش هتتمسح.',
        );
        if (!confirmed || !mounted) return;
        final result = await _controller.deleteSubject(subject);
        if (!mounted) return;
        if (studyResultOk(result, _showNotice)) {
          Navigator.of(context).pop();
        }
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    return QsPaper(
      child: AnimatedBuilder(
        animation: _controller,
        builder: (context, _) {
          final subject = _subject;
          return RefreshIndicator(
            onRefresh: _controller.refresh,
            color: t.accent,
            backgroundColor: t.paperRaised,
            child: ListView(
              physics: const AlwaysScrollableScrollPhysics(),
              padding: const EdgeInsets.fromLTRB(
                  QsSpace.page, QsSpace.lg, QsSpace.page, QsSpace.xl),
              children: [
                const QsBackButton(label: 'مذاكرتي'),
                const SizedBox(height: QsSpace.md),
                if (subject == null)
                  QsCard(
                    padding: const EdgeInsets.all(QsSpace.md),
                    child: Text(
                      _controller.loading
                          ? 'نجهّز المادة…'
                          : 'المادة دي مش موجودة دلوقتي — يمكن اتحذفت أو '
                              'اتأرشفت من جهاز تاني. ارجع لقائمة موادك.',
                      style: QsType.small(t),
                    ),
                  )
                else
                  ..._subjectBody(context, subject),
              ],
            ),
          );
        },
      ),
    );
  }

  List<Widget> _subjectBody(BuildContext context, StudySubject subject) {
    final t = context.qs;
    final limits = _controller.data?.limits;
    final groups = studySubjectGroups(subject);
    final now = DateTime.now();
    return [
      Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          QsIconTile(
            icon: studySubjectIcon(subject.iconKey),
            tone: studySubjectColor(subject.colorKey),
            size: 52,
          ),
          const SizedBox(width: QsSpace.sm),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(subject.name, style: QsType.title(t)),
                const SizedBox(height: 2),
                Text(
                  [
                    'محاضرات ${groups.lectures.length}',
                    'سكاشن ${groups.sections.length}',
                    if (subject.archived) 'مؤرشفة',
                    if (subject.examDate != null)
                      'الامتحان ${subject.examDate}',
                  ].join(' • '),
                  style: QsType.small(t),
                ),
              ],
            ),
          ),
          IconButton(
            onPressed: () => _subjectMenu(subject),
            icon: const Icon(Icons.more_vert_rounded),
            color: t.inkFaint,
            tooltip: 'خيارات المادة',
          ),
        ],
      ),
      const SizedBox(height: QsSpace.md),
      QsCard(
        padding: const EdgeInsets.all(QsSpace.md),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text('تقدم المادة', style: QsType.cardTitle(t)),
                ),
                QsPill(
                  label: subject.materials.isEmpty
                      ? 'لسه مفيش عناصر'
                      : '${groups.progressPercent}% مكتمل',
                ),
              ],
            ),
            const SizedBox(height: QsSpace.sm),
            QsProgressBar(
              value: groups.completed,
              total: subject.materials.length,
              remainingLabel: subject.materials.isEmpty
                  ? 'ضيف أول محاضرة أو سكشن'
                  : '${groups.completed} من ${subject.materials.length} عنصر مكتمل',
            ),
            if (limits != null) ...[
              const SizedBox(height: QsSpace.sm),
              Text(
                'عناصر المادة ${subject.materials.length}/${limits.materialsPerSubject} • '
                'شروحات محفوظة ${groups.explanations}/${limits.explanationsPerSubject} '
                'لمدة ${limits.retentionDays} يوم • كوزمو ${limits.cosmoPerDay}/يوم',
                style: QsType.micro(t),
              ),
            ],
          ],
        ),
      ),
      if (_notice != null) ...[
        const SizedBox(height: QsSpace.md),
        StudyNoticeBanner(
          text: _notice!.text,
          upgrade: _notice!.upgrade,
          onUpgrade: widget.onUpgrade,
          onClose: () => setState(() => _notice = null),
        ),
      ],
      const SizedBox(height: QsSpace.md),
      Row(
        children: [
          Expanded(
            child: QsPrimaryButton(
              label: 'ضيف محاضرة',
              icon: Icons.add_rounded,
              height: 48,
              onPressed: () => _addMaterial(StudyMaterialType.lecture),
            ),
          ),
          const SizedBox(width: QsSpace.sm),
          Expanded(
            child: QsQuietButton(
              label: 'ضيف سكشن',
              icon: Icons.add_rounded,
              height: 48,
              onPressed: () => _addMaterial(StudyMaterialType.section),
            ),
          ),
        ],
      ),
      for (final type in StudyMaterialType.values) ...[
        const SizedBox(height: QsSpace.lg),
        _groupHeader(
          context,
          type,
          type == StudyMaterialType.lecture
              ? groups.lectures
              : groups.sections,
          type == StudyMaterialType.lecture
              ? groups.lecturesDone
              : groups.sectionsDone,
        ),
        const SizedBox(height: QsSpace.sm),
        if ((type == StudyMaterialType.lecture
                ? groups.lectures
                : groups.sections)
            .isEmpty)
          QsCard(
            padding: const EdgeInsets.all(QsSpace.md),
            child: Text(
              type == StudyMaterialType.lecture
                  ? 'لسه مفيش محاضرات في المادة دي. ضيف أول محاضرة، '
                      'وكل محاضرة هيبقى ليها شرحها واختباراتها لوحدها.'
                  : 'لسه مفيش سكاشن في المادة دي. ضيف أول سكشن، '
                      'وكل سكشن هيبقى ليه شرحه واختباراته لوحده.',
              style: QsType.small(t).copyWith(height: 1.6),
            ),
          )
        else
          for (final material in (type == StudyMaterialType.lecture
              ? groups.lectures
              : groups.sections)) ...[
            _MaterialCard(
              key: ValueKey('material-${material.id}'),
              material: material,
              expanded: _expanded.contains(material.id),
              pending: _controller.isPending(material.id),
              explaining: _explaining.contains(material.id),
              fileBusy: _fileBusy.contains(material.id),
              fileExpired: material.fileExpiredAt(now),
              cosmoPerDay: limits?.cosmoPerDay,
              onToggleExpanded: () => setState(() {
                if (!_expanded.remove(material.id)) {
                  _expanded.add(material.id);
                }
              }),
              onToggleCompleted: () => _toggle(material),
              onExplain: () => _explain(subject, material),
              onCreateQuiz: () => _createQuiz(subject, material),
              onLinkExisting: () => _linkExisting(material),
              onOpenQuiz: widget.onOpenQuiz,
              onUnlinkQuiz: (quiz) async {
                final result = await _controller.unlinkQuiz(
                    material: material, quizId: quiz.quizId);
                if (mounted) studyResultOk(result, _showNotice);
              },
              onOpenRef: () => _openMaterialRef(material),
              onOpenFile: () => _openFile(material),
              onEdit: () => _editMaterial(subject, material),
              onDelete: () => _deleteMaterial(material),
              retryingIds: _retrying,
              pdfBusyIds: _pdfBusy,
              onRetryExplanation: (explanation) =>
                  _retryExplanation(material, explanation),
              onSaveExplanationPdf: _saveExplanationPdf,
              onDeleteExplanation: (explanation) async {
                final confirmed = await confirmStudyDelete(
                  context,
                  title: 'تحذف الشرح ده؟',
                  body: '«${explanation.title}» هيتمسح من العنصر ده.',
                );
                if (!confirmed || !mounted) return;
                final result = await _controller.deleteExplanation(explanation);
                if (mounted) studyResultOk(result, _showNotice);
              },
            ),
            const SizedBox(height: QsSpace.sm),
          ],
      ],
      if (subject.subjectExplanations.isNotEmpty) ...[
        const SizedBox(height: QsSpace.lg),
        Text('شروحات المادة العامة', style: QsType.section(t)),
        const SizedBox(height: 4),
        Text(
          'شروحات اتحفظت على المادة كلها قبل تقسيم المحاضرات والسكاشن.',
          style: QsType.small(t),
        ),
        const SizedBox(height: QsSpace.sm),
        for (final explanation in subject.subjectExplanations) ...[
          _ExplanationRow(
            key: ValueKey('explanation-${explanation.id}'),
            explanation: explanation,
            retrying: _retrying.contains(explanation.id),
            pdfBusy: _pdfBusy.contains(explanation.id),
            onRetry: () async {
              if (_retrying.contains(explanation.id)) return;
              setState(() => _retrying.add(explanation.id));
              try {
                final result = await _controller.retryExplanation(explanation,
                    answerer: _answerer);
                if (mounted && studyResultOk(result, _showNotice)) {
                  _showNotice(
                    'الشرح بيتجهز عند كوزمو… هيظهر هنا لوحده، وتقدر تقفل وترجع.',
                    false,
                  );
                }
              } finally {
                if (mounted) setState(() => _retrying.remove(explanation.id));
              }
            },
            onSavePdf: () => _saveExplanationPdf(explanation),
            onDelete: () async {
              final confirmed = await confirmStudyDelete(
                context,
                title: 'تحذف الشرح ده؟',
                body: '«${explanation.title}» هيتمسح.',
              );
              if (!confirmed || !mounted) return;
              final result = await _controller.deleteExplanation(explanation);
              if (mounted) studyResultOk(result, _showNotice);
            },
          ),
          const SizedBox(height: QsSpace.sm),
        ],
      ],
    ];
  }

  Widget _groupHeader(BuildContext context, StudyMaterialType type,
      List<StudyMaterial> items, int done) {
    final t = context.qs;
    return Row(
      children: [
        QsIconTile(
          icon: type == StudyMaterialType.lecture
              ? Icons.menu_book_rounded
              : Icons.assignment_rounded,
          tone:
              type == StudyMaterialType.lecture ? studyTurquoise : studyOrange,
          size: 36,
        ),
        const SizedBox(width: QsSpace.sm),
        Expanded(child: Text(type.pluralLabel, style: QsType.section(t))),
        QsPill(label: items.isEmpty ? '0' : '$done/${items.length} مكتمل'),
      ],
    );
  }
}

class _MaterialCard extends StatelessWidget {
  const _MaterialCard({
    super.key,
    required this.material,
    required this.expanded,
    required this.pending,
    required this.explaining,
    required this.fileBusy,
    required this.fileExpired,
    required this.cosmoPerDay,
    required this.onToggleExpanded,
    required this.onToggleCompleted,
    required this.onExplain,
    required this.onCreateQuiz,
    required this.onLinkExisting,
    required this.onOpenQuiz,
    required this.onUnlinkQuiz,
    required this.onOpenRef,
    required this.onOpenFile,
    required this.onEdit,
    required this.onDelete,
    required this.onDeleteExplanation,
    required this.retryingIds,
    required this.pdfBusyIds,
    required this.onRetryExplanation,
    required this.onSaveExplanationPdf,
  });

  final StudyMaterial material;
  final bool expanded;
  final bool pending;
  final bool explaining;
  final bool fileBusy;
  final bool fileExpired;
  final int? cosmoPerDay;
  final VoidCallback onToggleExpanded;
  final VoidCallback onToggleCompleted;
  final VoidCallback onExplain;
  final VoidCallback onCreateQuiz;
  final VoidCallback onLinkExisting;
  final ValueChanged<String> onOpenQuiz;
  final ValueChanged<StudyLinkedQuiz> onUnlinkQuiz;
  final VoidCallback onOpenRef;
  final VoidCallback onOpenFile;
  final VoidCallback onEdit;
  final VoidCallback onDelete;
  final ValueChanged<StudyExplanation> onDeleteExplanation;
  final Set<String> retryingIds;
  final Set<String> pdfBusyIds;
  final ValueChanged<StudyExplanation> onRetryExplanation;
  final ValueChanged<StudyExplanation> onSaveExplanationPdf;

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
              InkWell(
                onTap: onToggleCompleted,
                customBorder: const CircleBorder(),
                child: Padding(
                  padding: const EdgeInsets.all(4),
                  child: Icon(
                    material.completed
                        ? Icons.check_circle_rounded
                        : Icons.radio_button_unchecked_rounded,
                    size: 28,
                    color: material.completed ? studyTurquoise : t.inkFaint,
                    semanticLabel: material.completed
                        ? 'مكتمل — اضغط عشان ترجعه غير مكتمل'
                        : 'غير مكتمل — اضغط عشان تعلمه مكتمل',
                  ),
                ),
              ),
              const SizedBox(width: QsSpace.xs),
              Expanded(
                child: InkWell(
                  onTap: onToggleExpanded,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        material.title,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: QsType.body(t).copyWith(
                          fontWeight: FontWeight.w800,
                          color: material.completed ? t.inkSoft : t.ink,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Wrap(
                        spacing: 6,
                        runSpacing: 6,
                        children: [
                          QsPill(
                            label: material.completed ? 'مكتمل' : 'غير مكتمل',
                            icon: material.completed
                                ? Icons.check_rounded
                                : Icons.hourglass_empty_rounded,
                            tone: material.completed
                                ? QsPillTone.brass
                                : QsPillTone.neutral,
                          ),
                          QsPill(label: material.kindLabel),
                          QsPill(
                              label:
                                  'شروحات ${material.completedExplanationsCount}'),
                          if (material.hasPendingExplanation)
                            const QsPill(
                              label: 'شرح بيتجهز…',
                              icon: Icons.hourglass_top_rounded,
                            ),
                          QsPill(label: 'اختبارات ${material.quizzes.length}'),
                          if (pending)
                            const QsPill(
                              label: 'مستنية الاتصال',
                              icon: Icons.cloud_off_rounded,
                              tone: QsPillTone.brick,
                            ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
              IconButton(
                onPressed: onToggleExpanded,
                icon: Icon(expanded
                    ? Icons.expand_less_rounded
                    : Icons.expand_more_rounded),
                color: t.inkFaint,
                tooltip: expanded ? 'اقفل العنصر' : 'افتح العنصر',
              ),
            ],
          ),
          if (expanded) ...[
            const SizedBox(height: QsSpace.sm),
            const Divider(height: 1),
            const SizedBox(height: QsSpace.sm),
            if ((material.note ?? '').trim().isNotEmpty) ...[
              Text(material.note!.trim(),
                  style: QsType.small(t).copyWith(height: 1.6)),
              const SizedBox(height: QsSpace.sm),
            ],
            if (material.kind == 'file') ...[
              _MaterialFileBlock(
                material: material,
                busy: fileBusy,
                expired: fileExpired,
                onOpenFile: onOpenFile,
              ),
              const SizedBox(height: QsSpace.sm),
            ] else if ((material.sourceRef ?? '').trim().isNotEmpty &&
                material.kind == 'link') ...[
              InkWell(
                onTap: onOpenRef,
                child: Row(
                  children: [
                    Icon(Icons.link_rounded, size: 18, color: t.inkSoft),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        material.sourceRef!.trim(),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: QsType.small(t).copyWith(
                          color: studyTurquoise,
                          decoration: TextDecoration.underline,
                        ),
                      ),
                    ),
                    Icon(Icons.open_in_new_rounded,
                        size: 16, color: t.inkFaint),
                  ],
                ),
              ),
              const SizedBox(height: QsSpace.sm),
            ],
            Text('شرح ${material.type.label}', style: QsType.cardTitle(t)),
            const SizedBox(height: QsSpace.sm),
            if (material.explanations.isEmpty)
              Text(
                'لسه مفيش شرح محفوظ للعنصر ده. «اشرحلي بكوزمو» هيعمل '
                'شرح مخصوص ليه ويحفظه هنا.',
                style: QsType.small(t).copyWith(height: 1.6),
              )
            else
              for (final explanation in material.explanations) ...[
                _ExplanationRow(
                  key: ValueKey('explanation-${explanation.id}'),
                  explanation: explanation,
                  retrying: retryingIds.contains(explanation.id),
                  pdfBusy: pdfBusyIds.contains(explanation.id),
                  onRetry: () => onRetryExplanation(explanation),
                  onSavePdf: () => onSaveExplanationPdf(explanation),
                  onDelete: () => onDeleteExplanation(explanation),
                ),
                const SizedBox(height: QsSpace.sm),
              ],
            QsPrimaryButton(
              label: explaining
                  ? 'بنبعت الطلب لكوزمو…'
                  : material.hasPendingExplanation
                      ? 'في شرح بيتجهز… اطلب شرح تاني'
                      : 'اشرحلي بكوزمو',
              icon: Icons.auto_fix_high_rounded,
              height: 48,
              busy: explaining,
              onPressed: explaining ? null : onExplain,
            ),
            const SizedBox(height: 6),
            Text(
              'بيتحسب طلب كوزمو من حدّك اليومي (${cosmoPerDay ?? ''} طلب). '
              'الشرح بيتجهز عند كوزمو وبيظهر هنا لوحده مربوط بالعنصر ده بس.',
              textAlign: TextAlign.center,
              style: QsType.micro(t),
            ),
            const SizedBox(height: QsSpace.md),
            Text('اختبارات ${material.type.label}', style: QsType.cardTitle(t)),
            const SizedBox(height: QsSpace.sm),
            if (material.quizzes.isEmpty)
              Text(
                'لسه مفيش اختبارات مربوطة بالعنصر ده. اعمل اختبار '
                'عليه أو اربط اختبار من اختباراتك.',
                style: QsType.small(t).copyWith(height: 1.6),
              )
            else
              for (final quiz in material.quizzes) ...[
                Row(
                  children: [
                    const QsIconTile(icon: Icons.quiz_rounded, size: 36),
                    const SizedBox(width: QsSpace.sm),
                    Expanded(
                      child: InkWell(
                        onTap: () => onOpenQuiz(quiz.quizId),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(quiz.title,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: QsType.body(t)),
                            if (quiz.questionsCount > 0 ||
                                quiz.category.isNotEmpty)
                              Text(
                                [
                                  if (quiz.category.isNotEmpty) quiz.category,
                                  if (quiz.questionsCount > 0)
                                    '${quiz.questionsCount} سؤال',
                                ].join(' • '),
                                style: QsType.micro(t),
                              ),
                          ],
                        ),
                      ),
                    ),
                    IconButton(
                      onPressed: () => onOpenQuiz(quiz.quizId),
                      icon: const Icon(Icons.play_arrow_rounded),
                      color: studyTurquoise,
                      tooltip: 'حل الاختبار',
                    ),
                    IconButton(
                      onPressed: () => onUnlinkQuiz(quiz),
                      icon: const Icon(Icons.close_rounded, size: 20),
                      color: t.inkFaint,
                      tooltip: 'فك ارتباط الاختبار',
                    ),
                  ],
                ),
                const SizedBox(height: QsSpace.xs),
              ],
            const SizedBox(height: QsSpace.sm),
            Row(
              children: [
                Expanded(
                  child: QsQuietButton(
                    label: 'اعمل اختبار',
                    icon: Icons.add_rounded,
                    height: 46,
                    onPressed: onCreateQuiz,
                  ),
                ),
                const SizedBox(width: QsSpace.sm),
                Expanded(
                  child: QsGhostButton(
                    label: 'اربط اختبار موجود',
                    icon: Icons.link_rounded,
                    height: 46,
                    onPressed: onLinkExisting,
                  ),
                ),
              ],
            ),
            const SizedBox(height: QsSpace.sm),
            Row(
              children: [
                Expanded(
                  child: QsGhostButton(
                    label: 'عدّل العنصر',
                    icon: Icons.edit_rounded,
                    height: 44,
                    onPressed: onEdit,
                  ),
                ),
                const SizedBox(width: QsSpace.sm),
                Expanded(
                  child: QsGhostButton(
                    label: 'احذف ${material.type.label}',
                    icon: Icons.delete_outline_rounded,
                    height: 44,
                    onPressed: onDelete,
                  ),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

/// The saved-file row inside a material card: name/size, «محفوظ حتى»
/// and افتح/نزّل when the server holds the file; an honest notice
/// when it does not (legacy name-only row, not ready, or expired).
class _MaterialFileBlock extends StatelessWidget {
  const _MaterialFileBlock({
    required this.material,
    required this.busy,
    required this.expired,
    required this.onOpenFile,
  });

  final StudyMaterial material;
  final bool busy;
  final bool expired;
  final VoidCallback onOpenFile;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    final file = material.file;
    final name = (file?.name.isNotEmpty ?? false)
        ? file!.name
        : (material.sourceRef ?? '').trim();
    final until = material.visibleUntil?.toLocal();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        InkWell(
          onTap: material.hasReadyFile && !expired && !busy
              ? onOpenFile
              : null,
          child: Row(
            children: [
              Icon(Icons.attach_file_rounded, size: 18, color: t.inkSoft),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  [
                    if (name.isNotEmpty) name else 'ملف',
                    if (file != null && file.sizeLabel.isNotEmpty)
                      file.sizeLabel,
                  ].join(' • '),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: QsType.small(t).copyWith(
                    color: material.hasReadyFile && !expired
                        ? studyTurquoise
                        : t.ink,
                    decoration: material.hasReadyFile && !expired
                        ? TextDecoration.underline
                        : null,
                  ),
                ),
              ),
              if (material.hasReadyFile && !expired)
                Icon(Icons.open_in_new_rounded, size: 16, color: t.inkFaint),
            ],
          ),
        ),
        const SizedBox(height: 6),
        if (material.hasReadyFile && !expired) ...[
          Text(
            until == null
                ? 'الملف محفوظ مربوط بالعنصر ده.'
                : 'محفوظ حتى ${until.day}/${until.month}/${until.year}',
            style: QsType.micro(t),
          ),
          const SizedBox(height: QsSpace.sm),
          Row(
            children: [
              Expanded(
                child: QsQuietButton(
                  label: busy ? 'بنجهّز الملف…' : 'افتح',
                  icon: Icons.open_in_new_rounded,
                  height: 44,
                  onPressed: busy ? null : onOpenFile,
                ),
              ),
              const SizedBox(width: QsSpace.sm),
              Expanded(
                child: QsGhostButton(
                  label: 'نزّل',
                  icon: Icons.download_rounded,
                  height: 44,
                  onPressed: busy ? null : onOpenFile,
                ),
              ),
            ],
          ),
        ] else
          Text(
            expired
                ? 'مدة حفظ الملف خلصت، فمش متاح للفتح دلوقتي. '
                    'ارفعه تاني من «عدّل العنصر» عشان يرجع محفوظ.'
                : file != null
                    ? 'الملف لسه مش جاهز أو مش محفوظ دلوقتي. '
                        'ارفعه تاني من «عدّل العنصر».'
                    : 'العنصر ده اتسجل باسم ملف بس، والملف نفسه مش محفوظ هنا. '
                        'عدّل العنصر وارفع الملف عشان يتحفظ ويتفتح من هنا.',
            style: QsType.small(t).copyWith(color: t.brick, height: 1.6),
          ),
      ],
    );
  }
}

/// One explanation row, by its server status: pending (spinner,
/// appears on its own), failed (Arabic reason + «حاول تاني»), or
/// completed (text sheet + PDF buttons).
class _ExplanationRow extends StatelessWidget {
  const _ExplanationRow({
    super.key,
    required this.explanation,
    required this.onDelete,
    this.onRetry,
    this.retrying = false,
    this.onSavePdf,
    this.pdfBusy = false,
  });

  final StudyExplanation explanation;
  final VoidCallback onDelete;
  final VoidCallback? onRetry;
  final bool retrying;
  final VoidCallback? onSavePdf;
  final bool pdfBusy;

  void _openText(BuildContext context) {
    QsSheet.show<void>(
      context,
      builder: (sheetContext) => QsSheetSurface(
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  const QsIconTile(
                      icon: Icons.auto_fix_high_rounded, size: 40),
                  const SizedBox(width: QsSpace.sm),
                  Expanded(
                    child: Text(explanation.title,
                        style: QsType.cardTitle(sheetContext.qs)),
                  ),
                  IconButton(
                    onPressed: () => Navigator.of(sheetContext).pop(),
                    icon: const Icon(Icons.close_rounded),
                    tooltip: 'اقفل الشرح',
                  ),
                ],
              ),
              const SizedBox(height: QsSpace.sm),
              SelectableText(
                explanation.bodyMd,
                style: QsType.body(sheetContext.qs).copyWith(height: 1.8),
              ),
              if (onSavePdf != null) ...[
                const SizedBox(height: QsSpace.md),
                Row(
                  children: [
                    Expanded(
                      child: QsQuietButton(
                        label: pdfBusy ? 'بنجهّز PDF…' : 'افتح PDF',
                        icon: Icons.open_in_new_rounded,
                        height: 46,
                        onPressed: pdfBusy ? null : onSavePdf,
                      ),
                    ),
                    const SizedBox(width: QsSpace.sm),
                    Expanded(
                      child: QsGhostButton(
                        label: 'نزّل PDF',
                        icon: Icons.download_rounded,
                        height: 46,
                        onPressed: pdfBusy ? null : onSavePdf,
                      ),
                    ),
                  ],
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    final title = explanation.title.isEmpty
        ? (explanation.isPending
            ? 'شرح بيتجهز'
            : explanation.isFailed
                ? 'شرح ما كملش'
                : 'شرح كوزمو')
        : explanation.title;
    return QsCard(
      padding: const EdgeInsets.all(QsSpace.md),
      onTap: explanation.isCompleted ? () => _openText(context) : null,
      semanticLabel: title,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (explanation.isPending)
                const SizedBox(
                  width: 36,
                  height: 36,
                  child: Padding(
                    padding: EdgeInsets.all(8),
                    child: CircularProgressIndicator(strokeWidth: 2.5),
                  ),
                )
              else
                QsIconTile(
                  icon: explanation.isFailed
                      ? Icons.error_outline_rounded
                      : Icons.auto_fix_high_rounded,
                  size: 36,
                ),
              const SizedBox(width: QsSpace.sm),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(title,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: QsType.body(t)
                            .copyWith(fontWeight: FontWeight.w800)),
                    const SizedBox(height: 2),
                    if (explanation.isPending)
                      Text(
                        'الشرح بيتجهز عند كوزمو… هيظهر هنا لوحده، '
                        'وتقدر تقفل وترجع.',
                        style: QsType.small(t).copyWith(height: 1.6),
                      )
                    else if (explanation.isFailed)
                      Text(
                        explanation.failureMessage,
                        style: QsType.small(t)
                            .copyWith(color: t.brick, height: 1.6),
                      )
                    else ...[
                      Text(
                        studyExplanationPreview(explanation.bodyMd),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: QsType.micro(t),
                      ),
                      const SizedBox(height: 4),
                      QsPill(
                        label: explanation.sourceKind == 'cosmo'
                            ? 'شرح كوزمو'
                            : 'ملاحظتي',
                      ),
                    ],
                  ],
                ),
              ),
              IconButton(
                onPressed: onDelete,
                icon: const Icon(Icons.delete_outline_rounded, size: 20),
                color: t.inkFaint,
                tooltip: 'احذف الشرح',
              ),
            ],
          ),
          if (explanation.isFailed && onRetry != null) ...[
            const SizedBox(height: QsSpace.sm),
            QsQuietButton(
              label: retrying ? 'بنبعت الطلب لكوزمو…' : 'حاول تاني',
              icon: Icons.refresh_rounded,
              height: 46,
              onPressed: retrying ? null : onRetry,
            ),
          ],
          if (explanation.isCompleted && onSavePdf != null) ...[
            const SizedBox(height: QsSpace.sm),
            Row(
              children: [
                Expanded(
                  child: QsQuietButton(
                    label: pdfBusy ? 'بنجهّز PDF…' : 'افتح PDF',
                    icon: Icons.picture_as_pdf_rounded,
                    height: 46,
                    onPressed: pdfBusy ? null : onSavePdf,
                  ),
                ),
                const SizedBox(width: QsSpace.sm),
                Expanded(
                  child: QsGhostButton(
                    label: 'نزّل PDF',
                    icon: Icons.download_rounded,
                    height: 46,
                    onPressed: pdfBusy ? null : onSavePdf,
                  ),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

/// Add a محاضرة/سكشن: type, kind (ملف/ملاحظة/رابط), title, the file
/// name or link, and the member's note.
class _MaterialFormSheet extends StatefulWidget {
  const _MaterialFormSheet({
    required this.controller,
    required this.subject,
    required this.initialType,
    this.existing,
    required this.onNotice,
    this.onUpgrade,
  });

  final StudySubjectsController controller;
  final StudySubject subject;
  final StudyMaterialType initialType;
  final StudyMaterial? existing;
  final VoidCallback? onUpgrade;
  final void Function(String text, bool upgrade) onNotice;

  @override
  State<_MaterialFormSheet> createState() => _MaterialFormSheetState();
}

class _MaterialFormSheetState extends State<_MaterialFormSheet> {
  late StudyMaterialType _type = widget.initialType;
  late String _kind = switch (widget.existing?.kind) {
    'file' => 'file',
    'link' => 'link',
    _ => 'note',
  };
  late final _titleController =
      TextEditingController(text: widget.existing?.title ?? '');
  late final _refController =
      TextEditingController(text: widget.existing?.sourceRef ?? '');
  late final _noteController =
      TextEditingController(text: widget.existing?.note ?? '');
  String? _error;
  bool _errorUpgrade = false;
  bool _saving = false;
  bool _picking = false;
  CosmoAttachment? _picked;
  double? _uploadProgress;

  bool get _existingReadyFile => widget.existing?.hasReadyFile ?? false;
  bool get _legacyFile =>
      widget.existing != null &&
      widget.existing!.kind == 'file' &&
      !_existingReadyFile;

  @override
  void dispose() {
    _titleController.dispose();
    _refController.dispose();
    _noteController.dispose();
    super.dispose();
  }

  Future<void> _pickFile() async {
    if (_picking || _saving) return;
    setState(() => _picking = true);
    try {
      final picked = await CosmoAttachments.pick();
      if (!mounted || picked == null) return;
      final error =
          CosmoAttachments.studyFileError(picked.name, picked.sizeBytes);
      setState(() {
        _picked = error == null ? picked : null;
        _error = error;
        _errorUpgrade = false;
        // Title autofill from the file name, only over an empty field.
        if (error == null && _titleController.text.trim().isEmpty) {
          final dot = picked.name.lastIndexOf('.');
          final stem = dot > 0 ? picked.name.substring(0, dot) : picked.name;
          _titleController.text =
              stem.replaceAll(RegExp(r'[_-]+'), ' ').trim();
        }
      });
    } on CosmoAttachmentException catch (error) {
      if (mounted) setState(() => _error = error.message);
    } finally {
      if (mounted) setState(() => _picking = false);
    }
  }

  Future<void> _save() async {
    final title = _titleController.text.trim();
    final ref = _refController.text.trim();
    final note = _noteController.text.trim();
    if (title.isEmpty) {
      setState(() => _error = 'اكتب عنوان ${_type.label} الأول.');
      return;
    }
    if (_kind == 'link' && !ref.startsWith('https://')) {
      setState(() => _error = 'الرابط لازم يبدأ بـ https:// عشان يتفتح بأمان.');
      return;
    }
    if (_kind == 'file' && _picked == null && !_existingReadyFile) {
      setState(() => _error = _legacyFile
          ? 'العنصر ده كان متسجل باسم ملف بس. اختر الملف نفسه عشان يتحفظ هنا.'
          : 'اختر ملفًا الأول عشان يترفع ويتحفظ مربوط بالعنصر ده.');
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
      _uploadProgress = _kind == 'file' && _picked != null ? 0 : null;
    });
    final existing = widget.existing;
    final StudyWriteResult result;
    if (_kind == 'file' && _picked != null) {
      result = await widget.controller.uploadMaterialFile(
        subject: widget.subject,
        existing: existing,
        type: _type,
        title: title,
        note: note.isEmpty ? null : note,
        picked: _picked!,
        bytes: base64Decode(_picked!.data),
        onProgress: (fraction) {
          if (mounted &&
              studyUploadProgressWorthRebuild(_uploadProgress, fraction)) {
            setState(() => _uploadProgress = fraction);
          }
        },
      );
    } else if (existing == null) {
      result = await widget.controller.addMaterial(
        subject: widget.subject,
        type: _type,
        kind: _kind,
        title: title,
        sourceRef: _kind == 'link' ? ref : null,
        note: note.isEmpty ? null : note,
      );
    } else {
      result = await widget.controller.updateMaterial(
        material: existing,
        type: _type,
        kind: _kind,
        title: title,
        // Keeping the saved file: metadata only, its name stays the ref.
        sourceRef: switch (_kind) {
          'link' => ref,
          'file' => existing.file?.name ?? existing.sourceRef,
          _ => null,
        },
        note: note.isEmpty ? null : note,
      );
    }
    if (!mounted) return;
    setState(() {
      _saving = false;
      _uploadProgress = null;
    });
    if (studyResultOk(result, widget.onNotice)) {
      Navigator.of(context).pop();
    } else {
      setState(() {
        _error = result.error;
        _errorUpgrade = result.upgrade;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    return QsSheetSurface(
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
                widget.existing == null
                    ? 'ضيف عنصر في «${widget.subject.name}»'
                    : 'عدّل العنصر',
                style: QsType.cardTitle(t)),
            const SizedBox(height: QsSpace.md),
            QsSegmentedTabs(
              labels: const ['محاضرة', 'سكشن'],
              icons: const [Icons.menu_book_rounded, Icons.assignment_rounded],
              selectedIndex: _type == StudyMaterialType.lecture ? 0 : 1,
              onSelect: (index) => setState(() => _type = index == 0
                  ? StudyMaterialType.lecture
                  : StudyMaterialType.section),
            ),
            const SizedBox(height: QsSpace.md),
            QsFilterChips(
              labels: const ['ملاحظة', 'ملف', 'رابط'],
              selected: switch (_kind) {
                'file' => 'ملف',
                'link' => 'رابط',
                _ => 'ملاحظة',
              },
              onSelect: (label) => setState(() => _kind = switch (label) {
                    'ملف' => 'file',
                    'رابط' => 'link',
                    _ => 'note',
                  }),
            ),
            const SizedBox(height: QsSpace.md),
            StudyField(
              label: 'عنوان ${_type.label}',
              controller: _titleController,
              hint: _type == StudyMaterialType.lecture
                  ? 'مثال: المحاضرة 3 — الجهاز الهضمي'
                  : 'مثال: سكشن 2 — تشريح عملي',
              maxLength: 200,
              autofocus: widget.existing == null,
            ),
            if (_kind == 'file') ...[
              const SizedBox(height: QsSpace.md),
              if (_legacyFile && _picked == null) ...[
                Text(
                  'العنصر ده كان متسجل باسم «${widget.existing!.sourceRef ?? ''}» بس، '
                  'والملف نفسه مش محفوظ. اختر الملف عشان يتحفظ هنا ويتفتح '
                  'ويتبعت لكوزمو والاختبار.',
                  style:
                      QsType.small(t).copyWith(color: t.brick, height: 1.6),
                ),
                const SizedBox(height: QsSpace.sm),
              ],
              if (_picked != null)
                Row(
                  children: [
                    const QsIconTile(
                        icon: Icons.attach_file_rounded, size: 36),
                    const SizedBox(width: QsSpace.sm),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(_picked!.name,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: QsType.body(t)),
                          Text(_picked!.sizeLabel, style: QsType.micro(t)),
                        ],
                      ),
                    ),
                    IconButton(
                      onPressed: _saving
                          ? null
                          : () => setState(() => _picked = null),
                      icon: const Icon(Icons.close_rounded, size: 20),
                      color: t.inkFaint,
                      tooltip: 'شيل الملف المختار',
                    ),
                  ],
                )
              else if (_existingReadyFile)
                Row(
                  children: [
                    const QsIconTile(
                        icon: Icons.attach_file_rounded, size: 36),
                    const SizedBox(width: QsSpace.sm),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(widget.existing!.file!.name,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: QsType.body(t)),
                          Text(
                            [
                              if (widget.existing!.file!.sizeLabel.isNotEmpty)
                                widget.existing!.file!.sizeLabel,
                              'محفوظ — اختر ملفًا تاني لو عايز تستبدله',
                            ].join(' • '),
                            style: QsType.micro(t),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              const SizedBox(height: QsSpace.sm),
              QsQuietButton(
                label: _picking
                    ? 'بنفتح اختيار الملفات…'
                    : _picked != null || _existingReadyFile
                        ? 'استبدل الملف'
                        : 'اختر ملفًا',
                icon: Icons.upload_file_rounded,
                height: 46,
                onPressed: _picking || _saving ? null : _pickFile,
              ),
              const SizedBox(height: 6),
              Text(
                'الملف بيترفع ويتحفظ مربوط بالعنصر ده لحد نهاية مدة '
                'حفظ باقتك، وتقدر تفتحه وتنزّله وتشرحه بكوزمو وتعمل '
                'عليه اختبار. المدعوم: PDF وWord وExcel وPowerPoint '
                'ونص وصور، لحد 10 ميجابايت.',
                style: QsType.micro(t).copyWith(height: 1.6),
              ),
              if (_uploadProgress != null) ...[
                const SizedBox(height: QsSpace.sm),
                QsProgressBar(
                  value: (_uploadProgress! * 100).round(),
                  total: 100,
                  remainingLabel:
                      'بنرفع الملف… ${(_uploadProgress! * 100).round()}%',
                ),
              ],
            ],
            if (_kind == 'link') ...[
              const SizedBox(height: QsSpace.md),
              StudyField(
                label: 'الرابط',
                controller: _refController,
                hint: 'https://…',
                maxLength: 500,
                keyboardType: TextInputType.url,
              ),
            ],
            const SizedBox(height: QsSpace.md),
            StudyField(
              label: 'ملاحظتك (اختياري)',
              controller: _noteController,
              hint: 'إيه المهم في العنصر ده؟ كوزمو هيشوفها وهو بيشرح.',
              maxLength: 2000,
              maxLines: 3,
            ),
            if (_error != null) ...[
              const SizedBox(height: QsSpace.md),
              Text(_error!,
                  style: QsType.small(t).copyWith(color: t.brick, height: 1.6)),
              if (_errorUpgrade && widget.onUpgrade != null) ...[
                const SizedBox(height: QsSpace.sm),
                QsPrimaryButton(
                  label: 'شوف الباقات ورقّي',
                  icon: Icons.workspace_premium_rounded,
                  height: 46,
                  onPressed: () {
                    Navigator.of(context).pop();
                    widget.onUpgrade!();
                  },
                ),
              ],
            ],
            const SizedBox(height: QsSpace.lg),
            QsPrimaryButton(
              label: widget.existing == null
                  ? 'ضيف ${_type.label}'
                  : 'احفظ التعديل',
              icon: Icons.add_rounded,
              busy: _saving,
              onPressed: _saving || _picking ? null : _save,
            ),
            const SizedBox(height: QsSpace.sm),
            QsGhostButton(
              label: 'إلغاء',
              onPressed:
                  _saving ? null : () => Navigator.of(context).pop(),
            ),
          ],
        ),
      ),
    );
  }
}
