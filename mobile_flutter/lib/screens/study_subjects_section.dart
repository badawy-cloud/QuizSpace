// «مواد الشهر» — the subjects shelf at the top of «مذاكرتي», above the
// timetable: monthly focus, plan usage x/N with retention, the subject
// cards with their completion progress, and add/edit/archive/delete.
// Inside a subject (study_subject_detail_screen.dart) live its
// محاضرات and سكاشن, each with its own explanations and quizzes.
import 'package:flutter/material.dart';

import '../design/qs_tokens.dart';
import '../design/qs_widgets.dart';
import '../models/study_subjects_models.dart';
import '../services/study_subjects_controller.dart';
import 'study_subjects_shared.dart';

const List<String> _suggestions = [
  'تشريح',
  'فسيولوجي',
  'باثولوجي',
  'فارماكولوجي',
  'ميكروبيولوجي',
  'تغذية',
];

/// Every count a subject card prints, in one pass over its materials.
/// The model getters each re-filter/re-fold the list (lectures,
/// sections, completed — again inside progressPercent — explanations,
/// quizzes), and the shelf rebuilds on every controller notify, so a
/// card used to walk its materials ~7 times per rebuild.
@visibleForTesting
({
  int lectures,
  int sections,
  int explanations,
  int quizzes,
  int completed,
  int progressPercent,
}) studySubjectCardStats(StudySubject subject) {
  var lectures = 0;
  var sections = 0;
  var explanations = 0;
  var quizzes = 0;
  var completed = 0;
  for (final material in subject.materials) {
    if (material.type == StudyMaterialType.lecture) {
      lectures++;
    } else {
      sections++;
    }
    if (material.completed) completed++;
    quizzes += material.quizzes.length;
    for (final explanation in material.explanations) {
      if (explanation.isCompleted) explanations++;
    }
  }
  for (final explanation in subject.subjectExplanations) {
    if (explanation.isCompleted) explanations++;
  }
  final total = subject.materials.length;
  return (
    lectures: lectures,
    sections: sections,
    explanations: explanations,
    quizzes: quizzes,
    completed: completed,
    progressPercent: total == 0 ? 0 : (completed * 100 / total).round(),
  );
}

class StudySubjectsSection extends StatefulWidget {
  const StudySubjectsSection({
    super.key,
    required this.controller,
    required this.onOpenSubject,
    this.onUpgrade,
  });

  final StudySubjectsController controller;
  final ValueChanged<StudySubject> onOpenSubject;

  /// Shell hook to the billing destination; without it the upgrade
  /// door is not drawn (the refusal copy still says to upgrade).
  final VoidCallback? onUpgrade;

  @override
  State<StudySubjectsSection> createState() => _StudySubjectsSectionState();
}

class _StudySubjectsSectionState extends State<StudySubjectsSection> {
  ({String text, bool upgrade})? _notice;
  bool _archivedOpen = false;
  bool _editingFocus = false;
  final _focusController = TextEditingController();

  StudySubjectsController get _controller => widget.controller;

  @override
  void dispose() {
    _focusController.dispose();
    super.dispose();
  }

  void _showNotice(String text, bool upgrade) {
    if (mounted) setState(() => _notice = (text: text, upgrade: upgrade));
  }

  Future<void> _addSubject([String initialName = '']) async {
    await showStudySubjectForm(
      context,
      controller: _controller,
      initialName: initialName,
      onNotice: _showNotice,
      onUpgrade: widget.onUpgrade,
    );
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
        if (mounted) studyResultOk(result, _showNotice);
    }
  }

  Future<void> _saveFocus() async {
    final result = await _controller.setMonthFocus(_focusController.text);
    if (!mounted) return;
    if (studyResultOk(result, _showNotice)) {
      setState(() => _editingFocus = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    return AnimatedBuilder(
      animation: _controller,
      builder: (context, _) {
        final data = _controller.data;
        return Container(
          padding: const EdgeInsets.all(QsSpace.md),
          decoration: BoxDecoration(
            // The web v2 cream panel (#FCF6EE) is the app paper; the
            // cards inside stay raised white like the web's.
            color: t.isDark ? t.paperDeep : t.paper,
            borderRadius: BorderRadius.circular(QsRadius.cardLarge),
            border: Border.all(color: t.lineStrong),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text('هتذاكر إيه الشهر ده؟', style: QsType.title(t)),
              const SizedBox(height: 4),
              Text(
                'مواد ${studyMonthLabel(_controller.month)} — اختار موادك، '
                'ضيف محاضراتك وسكاشنها، وكل عنصر ليه شرحه واختباراته.',
                style: QsType.small(t),
              ),
              const SizedBox(height: QsSpace.md),
              if (_notice != null) ...[
                StudyNoticeBanner(
                  text: _notice!.text,
                  upgrade: _notice!.upgrade,
                  onUpgrade: widget.onUpgrade,
                  onClose: () => setState(() => _notice = null),
                ),
                const SizedBox(height: QsSpace.md),
              ],
              if (data == null && _controller.loading)
                const QsCatalogSkeleton(cards: 2, label: 'نجهّز موادك…')
              else if (data == null)
                _LoadFailed(
                  message: _controller.loadError ??
                      'تعذر تحميل موادك دلوقتي. جرّب تاني.',
                  onRetry: _controller.refresh,
                )
              else
                ..._loaded(context, data),
            ],
          ),
        );
      },
    );
  }

  List<Widget> _loaded(BuildContext context, StudyHubData data) {
    final t = context.qs;
    final limits = data.limits;
    // One pass instead of the two filtering getters, per rebuild.
    final active = <StudySubject>[];
    final archived = <StudySubject>[];
    for (final subject in data.subjects) {
      (subject.archived ? archived : active).add(subject);
    }
    return [
      _UsageCard(
        data: data,
        editingFocus: _editingFocus,
        focusController: _focusController,
        focusBusy: _controller.isBusy('month-focus'),
        onUpgrade: widget.onUpgrade,
        onEditFocus: () => setState(() {
          _focusController.text = data.monthFocus;
          _editingFocus = true;
        }),
        onCancelFocus: () => setState(() => _editingFocus = false),
        onSaveFocus: _saveFocus,
      ),
      if (_controller.fromCache) ...[
        const SizedBox(height: QsSpace.sm),
        Row(
          children: [
            Icon(Icons.cloud_off_rounded, size: 16, color: t.inkFaint),
            const SizedBox(width: 6),
            Expanded(
              child: Text(
                'مش قادرين نوصل للسيرفر دلوقتي، فدي آخر نسخة محفوظة من موادك على الجهاز.',
                style: QsType.micro(t),
              ),
            ),
          ],
        ),
      ],
      if (_controller.pendingCount > 0) ...[
        const SizedBox(height: QsSpace.sm),
        Row(
          children: [
            Icon(Icons.hourglass_empty_rounded, size: 16, color: t.inkFaint),
            const SizedBox(width: 6),
            Expanded(
              child: Text(
                '${_controller.pendingCount} علامة إكمال مستنية الاتصال عشان تتبعت للسيرفر.',
                style: QsType.micro(t),
              ),
            ),
          ],
        ),
      ],
      const SizedBox(height: QsSpace.md),
      if (active.isEmpty && archived.isEmpty) ...[
        QsCard(
          padding: const EdgeInsets.all(QsSpace.lg),
          child: Column(
            children: [
              const QsIconTile(
                  icon: Icons.menu_book_rounded,
                  tone: studyTurquoise,
                  size: 52),
              const SizedBox(height: QsSpace.sm),
              Text('اختار أول مادة للشهر ده', style: QsType.cardTitle(t)),
              const SizedBox(height: 6),
              Text(
                'المادة هي بيت كل حاجة: محاضراتك وسكاشنها، وكل عنصر ليه '
                'شرح كوزمو واختباراته وعلامة إكماله. باقتك ${limits.tierLabel} '
                'بتسمح بـ${limits.subjectsPerMonth} مادة في الشهر، وكل مادة '
                'فيها لحد ${limits.materialsPerSubject} عنصر '
                'و${limits.explanationsPerSubject} شرح محفوظ '
                '${limits.retentionDays} يوم.',
                textAlign: TextAlign.center,
                style: QsType.small(t).copyWith(height: 1.6),
              ),
              const SizedBox(height: QsSpace.md),
              Wrap(
                spacing: QsSpace.sm,
                runSpacing: QsSpace.sm,
                alignment: WrapAlignment.center,
                children: [
                  for (final name in _suggestions)
                    SizedBox(
                      width: 104,
                      child: QsGhostButton(
                        label: name,
                        height: 40,
                        onPressed: () => _addSubject(name),
                      ),
                    ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: QsSpace.md),
      ],
      for (final subject in active) ...[
        _SubjectCard(
          key: ValueKey(subject.id),
          subject: subject,
          onTap: () => widget.onOpenSubject(subject),
          onMenu: () => _subjectMenu(subject),
        ),
        const SizedBox(height: QsSpace.sm),
      ],
      QsPrimaryButton(
        label: 'ضيف مادة (${data.usageSubjects}/${limits.subjectsPerMonth})',
        icon: Icons.add_rounded,
        busy: _controller.isBusy('subject-save'),
        onPressed: () => _addSubject(),
      ),
      if (archived.isNotEmpty) ...[
        const SizedBox(height: QsSpace.md),
        InkWell(
          onTap: () => setState(() => _archivedOpen = !_archivedOpen),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: QsSpace.sm),
            child: Row(
              children: [
                Expanded(
                  child: Text('مواد مؤرشفة (${archived.length})',
                      style: QsType.small(t)
                          .copyWith(fontWeight: FontWeight.w800)),
                ),
                Icon(
                  _archivedOpen
                      ? Icons.expand_less_rounded
                      : Icons.expand_more_rounded,
                  color: t.inkFaint,
                ),
              ],
            ),
          ),
        ),
        if (_archivedOpen)
          for (final subject in archived) ...[
            _SubjectCard(
              key: ValueKey(subject.id),
              subject: subject,
              onTap: () => widget.onOpenSubject(subject),
              onMenu: () => _subjectMenu(subject),
            ),
            const SizedBox(height: QsSpace.sm),
          ],
      ],
    ];
  }
}

class _LoadFailed extends StatelessWidget {
  const _LoadFailed({required this.message, required this.onRetry});

  final String message;
  final VoidCallback onRetry;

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
              Icon(Icons.error_outline_rounded, size: 20, color: t.brick),
              const SizedBox(width: QsSpace.sm),
              Expanded(child: Text(message, style: QsType.small(t))),
            ],
          ),
          const SizedBox(height: QsSpace.sm),
          QsGhostButton(
            label: 'جرّب تاني',
            icon: Icons.refresh_rounded,
            onPressed: onRetry,
          ),
        ],
      ),
    );
  }
}

/// Plan usage x/N, retention, Cosmo daily cap and the month focus —
/// the web v2 header card.
class _UsageCard extends StatelessWidget {
  const _UsageCard({
    required this.data,
    required this.editingFocus,
    required this.focusController,
    required this.focusBusy,
    required this.onUpgrade,
    required this.onEditFocus,
    required this.onCancelFocus,
    required this.onSaveFocus,
  });

  final StudyHubData data;
  final bool editingFocus;
  final TextEditingController focusController;
  final bool focusBusy;
  final VoidCallback? onUpgrade;
  final VoidCallback onEditFocus;
  final VoidCallback onCancelFocus;
  final VoidCallback onSaveFocus;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    final limits = data.limits;
    final full = data.usageSubjects >= limits.subjectsPerMonth;
    final fraction = limits.subjectsPerMonth <= 0
        ? 0.0
        : (data.usageSubjects / limits.subjectsPerMonth).clamp(0.0, 1.0);
    return QsCard(
      padding: const EdgeInsets.all(QsSpace.md),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            spacing: 6,
            runSpacing: 6,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              QsPill(
                label: 'باقة ${limits.tierLabel}',
                icon: Icons.workspace_premium_rounded,
              ),
              QsPill(
                  label:
                      'مواد الشهر ${data.usageSubjects}/${limits.subjectsPerMonth}'),
              QsPill(label: 'الاحتفاظ ${limits.retentionDays} يوم'),
              QsPill(label: 'كوزمو ${limits.cosmoPerDay}/يوم'),
            ],
          ),
          const SizedBox(height: QsSpace.sm),
          Semantics(
            label:
                'استخدام مواد الشهر ${data.usageSubjects} من ${limits.subjectsPerMonth}',
            child: Container(
              height: 10,
              decoration: BoxDecoration(
                color: t.paperDeep,
                borderRadius: BorderRadius.circular(QsRadius.chip),
                border: Border.all(color: t.line),
              ),
              child: FractionallySizedBox(
                alignment: AlignmentDirectional.centerStart,
                widthFactor: fraction,
                child: Container(
                  decoration: BoxDecoration(
                    color: full ? studyOrange : studyTurquoise,
                    borderRadius: BorderRadius.circular(QsRadius.chip),
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(height: QsSpace.sm),
          if (editingFocus) ...[
            StudyField(
              label: 'تركيز الشهر',
              controller: focusController,
              hint: 'مثال: أخلّص التشريح والفسيولوجي قبل امتحان آخر الشهر',
              maxLength: 500,
              autofocus: true,
            ),
            const SizedBox(height: QsSpace.sm),
            Row(
              children: [
                Expanded(
                  child: QsPrimaryButton(
                    label: 'احفظ',
                    height: 44,
                    busy: focusBusy,
                    onPressed: onSaveFocus,
                  ),
                ),
                const SizedBox(width: QsSpace.sm),
                Expanded(
                  child: QsGhostButton(
                    label: 'إلغاء',
                    height: 44,
                    onPressed: onCancelFocus,
                  ),
                ),
              ],
            ),
          ] else
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Text(
                    data.monthFocus.isNotEmpty
                        ? 'تركيز الشهر: ${data.monthFocus}'
                        : 'لسه ما كتبتش تركيز الشهر — جملة واحدة بتقول هتركز على إيه بتفرق.',
                    style: QsType.small(t).copyWith(height: 1.6),
                  ),
                ),
                const SizedBox(width: QsSpace.sm),
                SizedBox(
                  width: 120,
                  child: QsGhostButton(
                    label: data.monthFocus.isNotEmpty
                        ? 'عدّل'
                        : 'اكتب تركيز الشهر',
                    height: 40,
                    onPressed: onEditFocus,
                  ),
                ),
              ],
            ),
          if (onUpgrade != null) ...[
            const SizedBox(height: QsSpace.sm),
            QsGhostButton(
              label: 'رقّي باقتك',
              icon: Icons.workspace_premium_rounded,
              height: 44,
              onPressed: onUpgrade,
            ),
          ],
        ],
      ),
    );
  }
}

class _SubjectCard extends StatelessWidget {
  const _SubjectCard({
    super.key,
    required this.subject,
    required this.onTap,
    required this.onMenu,
  });

  final StudySubject subject;
  final VoidCallback onTap;
  final VoidCallback onMenu;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    final color = studySubjectColor(subject.colorKey);
    final stats = studySubjectCardStats(subject);
    return QsCard(
      padding: const EdgeInsets.all(QsSpace.md),
      onTap: onTap,
      semanticLabel: 'مادة ${subject.name}',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              QsIconTile(
                  icon: studySubjectIcon(subject.iconKey),
                  tone: color,
                  size: 48),
              const SizedBox(width: QsSpace.sm),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(subject.name,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: QsType.cardTitle(t)),
                    const SizedBox(height: 2),
                    Text(
                      [
                        'محاضرات ${stats.lectures}',
                        'سكاشن ${stats.sections}',
                        'شروحات ${stats.explanations}',
                        'اختبارات ${stats.quizzes}',
                        if (subject.archived) 'مؤرشفة',
                        if (subject.examDate != null)
                          'الامتحان ${subject.examDate}',
                      ].join(' • '),
                      style: QsType.micro(t),
                    ),
                  ],
                ),
              ),
              IconButton(
                onPressed: onMenu,
                icon: const Icon(Icons.more_vert_rounded, size: 20),
                color: t.inkFaint,
                tooltip: 'خيارات المادة',
              ),
              Icon(Icons.chevron_left_rounded, color: t.inkFaint),
            ],
          ),
          const SizedBox(height: QsSpace.sm),
          Row(
            children: [
              Expanded(
                child: QsProgressBar(
                  value: stats.completed,
                  total: subject.materials.length,
                  showLabel: false,
                  height: 8,
                ),
              ),
              const SizedBox(width: QsSpace.sm),
              Text(
                subject.materials.isEmpty
                    ? 'لسه مفيش عناصر'
                    : '${stats.progressPercent}% • ${stats.completed}/${subject.materials.length} مكتمل',
                style: QsType.micro(t).copyWith(fontWeight: FontWeight.w800),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// Add/edit subject sheet: name, optional exam date, colour and icon
/// from the server's fixed keys.
Future<void> showStudySubjectForm(
  BuildContext context, {
  required StudySubjectsController controller,
  StudySubject? existing,
  String initialName = '',
  required void Function(String text, bool upgrade) onNotice,
  VoidCallback? onUpgrade,
}) {
  return QsSheet.show<void>(
    context,
    builder: (_) => _SubjectFormSheet(
      controller: controller,
      existing: existing,
      initialName: initialName,
      onNotice: onNotice,
      onUpgrade: onUpgrade,
    ),
  );
}

class _SubjectFormSheet extends StatefulWidget {
  const _SubjectFormSheet({
    required this.controller,
    required this.existing,
    required this.initialName,
    required this.onNotice,
    this.onUpgrade,
  });

  final StudySubjectsController controller;
  final StudySubject? existing;
  final String initialName;
  final void Function(String text, bool upgrade) onNotice;
  final VoidCallback? onUpgrade;

  @override
  State<_SubjectFormSheet> createState() => _SubjectFormSheetState();
}

class _SubjectFormSheetState extends State<_SubjectFormSheet> {
  late final _nameController =
      TextEditingController(text: widget.existing?.name ?? widget.initialName);
  late String _colorKey = widget.existing?.colorKey ?? 'turquoise';
  late String _iconKey = widget.existing?.iconKey ?? 'book';
  late String? _examDate = widget.existing?.examDate;
  String? _error;
  bool _errorUpgrade = false;
  bool _saving = false;

  @override
  void dispose() {
    _nameController.dispose();
    super.dispose();
  }

  Future<void> _pickExamDate() async {
    final now = DateTime.now();
    final current = _examDate == null ? null : DateTime.tryParse(_examDate!);
    final picked = await showDatePicker(
      context: context,
      initialDate: current ?? now.add(const Duration(days: 14)),
      firstDate: now.subtract(const Duration(days: 365)),
      lastDate: now.add(const Duration(days: 730)),
      helpText: 'يوم الامتحان',
      cancelText: 'إلغاء',
      confirmText: 'تمام',
    );
    if (picked == null || !mounted) return;
    setState(() => _examDate =
        '${picked.year}-${picked.month.toString().padLeft(2, '0')}-${picked.day.toString().padLeft(2, '0')}');
  }

  Future<void> _save() async {
    final name = _nameController.text.trim();
    if (name.isEmpty) {
      setState(() => _error = 'اكتب اسم المادة الأول.');
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    final result = await widget.controller.upsertSubject(
      existing: widget.existing,
      name: name,
      examDate: _examDate,
      colorKey: _colorKey,
      iconKey: _iconKey,
    );
    if (!mounted) return;
    setState(() => _saving = false);
    if (studyResultOk(result, widget.onNotice)) {
      Navigator.of(context).pop();
    } else {
      // Keep the sheet open with the refusal in front of the member,
      // upgrade door included; the banner behind it says the same.
      setState(() {
        _error = result.error;
        _errorUpgrade = result.upgrade;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    final editing = widget.existing != null;
    return QsSheetSurface(
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(editing ? 'عدّل المادة' : 'ضيف مادة للشهر',
                style: QsType.cardTitle(t)),
            const SizedBox(height: QsSpace.md),
            StudyField(
              label: 'اسم المادة',
              controller: _nameController,
              hint: 'مثال: تشريح',
              maxLength: 120,
              autofocus: !editing,
            ),
            const SizedBox(height: QsSpace.md),
            Text('تاريخ الامتحان (اختياري)',
                style: QsType.small(t).copyWith(fontWeight: FontWeight.w800)),
            const SizedBox(height: 6),
            Row(
              children: [
                Expanded(
                  child: QsQuietButton(
                    label: _examDate == null
                        ? 'حدد يوم الامتحان'
                        : 'الامتحان $_examDate',
                    icon: Icons.event_rounded,
                    height: 44,
                    onPressed: _pickExamDate,
                  ),
                ),
                if (_examDate != null) ...[
                  const SizedBox(width: QsSpace.sm),
                  SizedBox(
                    width: 90,
                    child: QsGhostButton(
                      label: 'شيله',
                      height: 44,
                      onPressed: () => setState(() => _examDate = null),
                    ),
                  ),
                ],
              ],
            ),
            const SizedBox(height: QsSpace.md),
            Text('لون المادة',
                style: QsType.small(t).copyWith(fontWeight: FontWeight.w800)),
            const SizedBox(height: QsSpace.sm),
            Wrap(
              spacing: QsSpace.sm,
              runSpacing: QsSpace.sm,
              children: [
                for (final key in studyColorKeys)
                  InkWell(
                    onTap: () => setState(() => _colorKey = key),
                    customBorder: const CircleBorder(),
                    child: Container(
                      width: 40,
                      height: 40,
                      decoration: BoxDecoration(
                        color: studySubjectColor(key),
                        shape: BoxShape.circle,
                        border: Border.all(
                          color: _colorKey == key ? t.ink : t.lineStrong,
                          width: _colorKey == key ? 3 : 1,
                        ),
                      ),
                      child: _colorKey == key
                          ? const Icon(Icons.check_rounded,
                              size: 18, color: Colors.white)
                          : null,
                    ),
                  ),
              ],
            ),
            const SizedBox(height: QsSpace.md),
            Text('أيقونة المادة',
                style: QsType.small(t).copyWith(fontWeight: FontWeight.w800)),
            const SizedBox(height: QsSpace.sm),
            Wrap(
              spacing: QsSpace.sm,
              runSpacing: QsSpace.sm,
              children: [
                for (final key in studyIconKeys)
                  InkWell(
                    onTap: () => setState(() => _iconKey = key),
                    borderRadius: BorderRadius.circular(QsRadius.tile),
                    child: Container(
                      width: 48,
                      height: 48,
                      decoration: BoxDecoration(
                        color: _iconKey == key
                            ? studySubjectColor(_colorKey)
                                .withValues(alpha: .16)
                            : t.paperRaised,
                        borderRadius: BorderRadius.circular(QsRadius.tile),
                        border: Border.all(
                          color: _iconKey == key
                              ? studySubjectColor(_colorKey)
                              : t.lineStrong,
                          width: _iconKey == key ? 2 : 1,
                        ),
                      ),
                      child: Icon(studySubjectIcon(key),
                          size: 22, color: t.inkSoft),
                    ),
                  ),
              ],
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
              label: editing ? 'احفظ التعديل' : 'ضيف المادة',
              icon: Icons.check_rounded,
              busy: _saving,
              onPressed: _save,
            ),
            const SizedBox(height: QsSpace.sm),
            QsGhostButton(
              label: 'إلغاء',
              onPressed: () => Navigator.of(context).pop(),
            ),
          ],
        ),
      ),
    );
  }
}
