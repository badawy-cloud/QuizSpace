// The nine later workspace tabs: quizzes, assignments, challenges +
// season, files, attendance, grades, calendar, analytics, lessons.
//
// Each tab loads its own data and fails soft on its own (retry inside
// the tab, never a blank workspace), matching the web's contracts:
// teacher-only writes are the creator's, students hand work in and
// read their own marks, files are the web's metadata registry labelled
// as such, challenges show only my contribution (no peer ranking),
// the season has no leaderboard, and calendar/analytics are read
// models over real rows where the web printed a mockup and hardcoded
// charts. Paper/ink/brass through the shared tokens, light and dark.
import 'dart:math' as math;

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../data/photo_cache.dart';
import '../data/quizspace_repository.dart';
import '../design/qs_motion.dart';
import '../design/qs_tokens.dart';
import '../design/qs_widgets.dart';
import '../models/classroom_models.dart';
import '../widgets/parity_widgets.dart';
import 'quiz_creator_screen.dart';

typedef ClassroomTabNotice = ValueChanged<String>;

/// Shared tab frame: pull-to-refresh list, or the tab's own error with
/// its own retry. Loading is a page skeleton, never a bare spinner.
class _TabFrame extends StatelessWidget {
  const _TabFrame({
    required this.loading,
    required this.error,
    required this.onRetry,
    required this.children,
  });

  final bool loading;
  final String? error;
  final Future<void> Function() onRetry;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    if (loading && error == null && children.isEmpty) {
      return const Padding(
        padding: EdgeInsets.all(QsSpace.page),
        child: QsPageSkeleton(),
      );
    }
    if (error != null && children.isEmpty) {
      return ListView(
        padding: const EdgeInsets.fromLTRB(
            QsSpace.page, QsSpace.sm, QsSpace.page, QsSpace.xl),
        children: [
          QsErrorState(
            title: 'تعذر تحميل التبويب ده',
            body: error!,
            onRetry: onRetry,
          ),
        ],
      );
    }
    final t = context.qs;
    return RefreshIndicator(
      onRefresh: onRetry,
      color: t.accent,
      backgroundColor: t.paperRaised,
      child: ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(
            QsSpace.page, QsSpace.sm, QsSpace.page, QsSpace.xl),
        children: children,
      ),
    );
  }
}

String _errorText(Object error, String fallback) =>
    error is MobileSessionException ? error.message : fallback;

Future<void> _openExternal(BuildContext context, String url,
    ClassroomTabNotice onNotice, String failure) async {
  final uri = Uri.tryParse(url);
  var opened = false;
  if (uri != null && (uri.scheme == 'http' || uri.scheme == 'https')) {
    opened = await launchUrl(uri, mode: LaunchMode.externalApplication);
  }
  if (!opened) onNotice(failure);
}

/// A labelled text field in the sheet style the announcements use.
class _SheetField extends StatelessWidget {
  const _SheetField({
    required this.controller,
    required this.label,
    this.hint,
    this.minLines = 1,
    this.maxLines = 1,
    this.maxLength,
    this.keyboardType,
    this.autofocus = false,
  });

  final TextEditingController controller;
  final String label;
  final String? hint;
  final int minLines;
  final int maxLines;
  final int? maxLength;
  final TextInputType? keyboardType;
  final bool autofocus;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(label,
            style: QsType.small(t).copyWith(fontWeight: FontWeight.w800)),
        const SizedBox(height: QsSpace.xs),
        TextField(
          controller: controller,
          autofocus: autofocus,
          minLines: minLines,
          maxLines: maxLines,
          maxLength: maxLength,
          keyboardType: keyboardType,
          style: QsType.body(t),
          decoration: InputDecoration(hintText: hint, counterText: ''),
        ),
      ],
    );
  }
}

class _SheetError extends StatelessWidget {
  const _SheetError(this.message);

  final String? message;

  @override
  Widget build(BuildContext context) {
    if (message == null) return const SizedBox.shrink();
    final t = context.qs;
    return Padding(
      padding: const EdgeInsets.only(top: QsSpace.sm),
      child: Text(message!, style: QsType.small(t).copyWith(color: t.brick)),
    );
  }
}

/// Confirm door for destructive rows, naming what goes.
Future<bool> _confirm(
  BuildContext context, {
  required String title,
  required String body,
  required String action,
}) async {
  final result = await QsDialog.show<bool>(
    context,
    builder: (dialogContext) {
      final t = dialogContext.qs;
      return Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(title, style: QsType.title(t)),
          const SizedBox(height: QsSpace.sm),
          Text(body, style: QsType.body(t)),
          const SizedBox(height: QsSpace.md),
          QsPrimaryButton(
            label: action,
            icon: Icons.delete_outline_rounded,
            onPressed: () => Navigator.of(dialogContext).pop(true),
          ),
          const SizedBox(height: QsSpace.sm),
          QsGhostButton(
            label: 'إلغاء',
            onPressed: () => Navigator.of(dialogContext).pop(false),
          ),
        ],
      );
    },
  );
  return result ?? false;
}

// ---------------------------------------------------------------------------
// Quizzes
// ---------------------------------------------------------------------------

class ClassroomQuizzesTab extends StatefulWidget {
  const ClassroomQuizzesTab({
    super.key,
    required this.repository,
    required this.workspace,
    required this.onOpenQuiz,
    required this.onNotice,
  });

  final QuizSpaceRepository repository;
  final ClassroomWorkspace workspace;
  final ValueChanged<String> onOpenQuiz;
  final ClassroomTabNotice onNotice;

  @override
  State<ClassroomQuizzesTab> createState() => _ClassroomQuizzesTabState();
}

class _ClassroomQuizzesTabState extends State<ClassroomQuizzesTab> {
  ClassroomQuizzesData? _data;
  bool _loading = true;
  String? _error;
  String? _expandedQuizId;
  final Set<String> _assigning = {};
  bool _sheetOpen = false;

  ClassroomSummary get _classroom => widget.workspace.classroom;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final data = await widget.repository.loadClassroomQuizzes(_classroom.id);
      if (!mounted) return;
      setState(() {
        _data = data;
        _error = null;
      });
    } catch (error) {
      if (mounted) {
        setState(() => _error =
            _errorText(error, 'تعذر تحميل اختبارات الفصل دلوقتي. جرّب تاني.'));
      }
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _createForClass() async {
    if (!_classroom.isCreator || _sheetOpen) return;
    _sheetOpen = true;
    try {
      await _createForClassPushed();
    } finally {
      _sheetOpen = false;
    }
  }

  Future<void> _createForClassPushed() async {
    await Navigator.of(context).push(QsRoute(
      builder: (_) => Scaffold(
        body: SafeArea(
          child: QuizCreatorScreen(
            repository: widget.repository,
            classroomId: _classroom.id,
            classroomName: _classroom.name,
          ),
        ),
      ),
    ));
    if (mounted) await _load();
  }

  Future<void> _assign(ClassroomQuiz quiz) async {
    if (!_classroom.isCreator || !_assigning.add(quiz.id)) return;
    try {
      await widget.repository.assignQuizToClassroom(_classroom.id, quiz.id);
      if (!mounted) return;
      widget.onNotice('اتعيّن «${quiz.title}» للفصل.');
      await _load();
    } catch (error) {
      if (mounted) {
        widget.onNotice(
            _errorText(error, 'تعذر تعيين الاختبار للفصل دلوقتي. جرّب تاني.'));
      }
    } finally {
      _assigning.remove(quiz.id);
    }
  }

  Future<void> _assignSheet(List<ClassroomQuiz> assignable) async {
    if (!_classroom.isCreator || _sheetOpen) return;
    _sheetOpen = true;
    final ClassroomQuiz? picked;
    try {
      picked = await _assignSheetShown(assignable);
    } finally {
      _sheetOpen = false;
    }
    if (picked != null && mounted) await _assign(picked);
  }

  Future<ClassroomQuiz?> _assignSheetShown(
      List<ClassroomQuiz> assignable) async {
    final picked = await QsSheet.show<ClassroomQuiz>(
      context,
      builder: (sheetContext) {
        final t = sheetContext.qs;
        return QsSheetSurface(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text('تعيين اختبار موجود', style: QsType.title(t)),
              const SizedBox(height: QsSpace.xs),
              Text(
                'اختار من اختباراتك، وهيتنقل للفصل ده بدل الكتالوج العام.',
                style: QsType.small(t),
              ),
              const SizedBox(height: QsSpace.md),
              if (assignable.isEmpty)
                const QsEmptyState(
                  icon: Icons.diamond_outlined,
                  title: 'مفيش اختبارات تانية عندك',
                  body: 'كل اختباراتك مربوطة بالفصل ده، أو لسه ماعملتش اختبار.',
                )
              else
                Flexible(
                  child: ListView.separated(
                    shrinkWrap: true,
                    itemCount: assignable.length,
                    separatorBuilder: (_, __) =>
                        const SizedBox(height: QsSpace.sm),
                    itemBuilder: (_, index) {
                      final quiz = assignable[index];
                      return QsCard(
                        onTap: () => Navigator.of(sheetContext).pop(quiz),
                        semanticLabel: 'تعيين ${quiz.title}',
                        child: Row(
                          children: [
                            const QsIconTile(
                                icon: Icons.diamond_rounded, size: 40),
                            const SizedBox(width: QsSpace.sm),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(quiz.title,
                                      style: QsType.cardTitle(t),
                                      maxLines: 2,
                                      overflow: TextOverflow.ellipsis),
                                  Text(
                                    '${quiz.questionCount} سؤال · ${quiz.category}',
                                    style: QsType.micro(t),
                                  ),
                                ],
                              ),
                            ),
                            Icon(Icons.chevron_left_rounded, color: t.inkFaint),
                          ],
                        ),
                      );
                    },
                  ),
                ),
            ],
          ),
        );
      },
    );
    return picked;
  }

  @override
  Widget build(BuildContext context) {
    final data = _data;
    final isCreator = _classroom.isCreator;
    return _TabFrame(
      loading: _loading,
      error: _error,
      onRetry: _load,
      children: data == null
          ? const []
          : [
              if (isCreator) ...[
                Row(
                  children: [
                    Expanded(
                      child: QsPrimaryButton(
                        label: 'اختبار للفصل',
                        icon: Icons.add_rounded,
                        height: 50,
                        onPressed: _createForClass,
                      ),
                    ),
                    const SizedBox(width: QsSpace.sm),
                    Expanded(
                      child: QsGhostButton(
                        label: 'تعيين موجود',
                        icon: Icons.assignment_turned_in_rounded,
                        height: 50,
                        onPressed: () => _assignSheet(data.assignable),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: QsSpace.md),
                _QuizTeacherStats(data: data, workspace: widget.workspace),
                const SizedBox(height: QsSpace.md),
              ],
              if (data.quizzes.isEmpty)
                QsEmptyState(
                  icon: Icons.diamond_outlined,
                  title: 'لسه مفيش اختبارات للفصل',
                  body: isCreator
                      ? 'انشر اختبار من «إنشاء اختبار للفصل» أو عيّن واحد من اختباراتك.'
                      : 'لا توجد اختبارات منشورة لهذا الفصل بعد.',
                )
              else
                for (final quiz in data.quizzes) ...[
                  _ClassroomQuizCard(
                    quiz: quiz,
                    progress: data.progress[quiz.id],
                    expanded: _expandedQuizId == quiz.id,
                    onToggleProgress: data.progress.containsKey(quiz.id)
                        ? () => setState(() => _expandedQuizId =
                            _expandedQuizId == quiz.id ? null : quiz.id)
                        : null,
                    onSolve: () => widget.onOpenQuiz(quiz.id),
                  ),
                  const SizedBox(height: QsSpace.sm),
                ],
            ],
    );
  }
}

/// The web teacher report's four numbers, from the same rows.
class _QuizTeacherStats extends StatelessWidget {
  const _QuizTeacherStats({required this.data, required this.workspace});

  final ClassroomQuizzesData data;
  final ClassroomWorkspace workspace;

  @override
  Widget build(BuildContext context) {
    final studentCount =
        workspace.members.where((member) => member.role != 'creator').length;
    final assigned = studentCount * data.quizzes.length;
    final rows = data.progress.values.expand((rows) => rows).toList();
    final completed = rows.where((row) => row.completed).toList();
    final completionRate =
        assigned == 0 ? 0 : (completed.length / assigned * 100).round();
    final percents = completed
        .where((row) => (row.totalQuestions ?? 0) > 0)
        .map((row) => (row.score ?? 0) / row.totalQuestions! * 100)
        .toList();
    final average = percents.isEmpty
        ? 0
        : (percents.reduce((a, b) => a + b) / percents.length).round();
    final passRate = percents.isEmpty
        ? 0
        : (percents.where((value) => value >= 50).length /
                percents.length *
                100)
            .round();
    return Column(
      children: [
        Row(
          children: [
            Expanded(
              child: QsStatCard(
                value: '$completionRate%',
                label: 'نسبة الحل ${completed.length}/$assigned',
                icon: Icons.check_circle_rounded,
              ),
            ),
            const SizedBox(width: QsSpace.sm),
            Expanded(
              child: QsStatCard(
                value: '${math.max(0, assigned - completed.length)}',
                label: 'بانتظار الحل',
                icon: Icons.schedule_rounded,
              ),
            ),
          ],
        ),
        const SizedBox(height: QsSpace.sm),
        Row(
          children: [
            Expanded(
              child: QsStatCard(
                value: '$average%',
                label: 'متوسط الدرجات',
                icon: Icons.track_changes_rounded,
              ),
            ),
            const SizedBox(width: QsSpace.sm),
            Expanded(
              child: QsStatCard(
                value: '$passRate%',
                label: 'نسبة النجاح',
                icon: Icons.workspace_premium_rounded,
              ),
            ),
          ],
        ),
      ],
    );
  }
}

class _ClassroomQuizCard extends StatelessWidget {
  const _ClassroomQuizCard({
    required this.quiz,
    required this.progress,
    required this.expanded,
    required this.onToggleProgress,
    required this.onSolve,
  });

  final ClassroomQuiz quiz;
  final List<ClassroomQuizProgressRow>? progress;
  final bool expanded;
  final VoidCallback? onToggleProgress;
  final VoidCallback onSolve;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    final rows = progress ?? const <ClassroomQuizProgressRow>[];
    final solved = rows.where((row) => row.completed).length;
    return QsCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const QsIconTile(icon: Icons.diamond_rounded, size: 44),
              const SizedBox(width: QsSpace.sm),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(quiz.title,
                        style: QsType.cardTitle(t),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis),
                    const SizedBox(height: 2),
                    Text(
                      '${quiz.questionCount} سؤال · '
                      '${quiz.timeLimit > 0 ? '${quiz.timeLimit} دقيقة' : 'بلا وقت'}'
                      '${quiz.category.isEmpty ? '' : ' · ${quiz.category}'}',
                      style: QsType.small(t),
                    ),
                  ],
                ),
              ),
              if (quiz.solvedByMe)
                QsPill(
                  label: 'حليته ${quiz.myScore}/${quiz.myTotal}',
                  icon: Icons.check_rounded,
                  tone: QsPillTone.brass,
                )
              else
                const QsPill(label: 'لسه ما اتحلش', tone: QsPillTone.neutral),
            ],
          ),
          if (quiz.description.isNotEmpty) ...[
            const SizedBox(height: QsSpace.xs),
            Text(quiz.description,
                style: QsType.small(t),
                maxLines: 2,
                overflow: TextOverflow.ellipsis),
          ],
          const SizedBox(height: QsSpace.md),
          Row(
            children: [
              Expanded(
                child: QsPrimaryButton(
                  label: quiz.solvedByMe ? 'حلّه تاني' : 'ابدأ الحل',
                  icon: Icons.play_arrow_rounded,
                  height: 48,
                  onPressed: onSolve,
                ),
              ),
              if (onToggleProgress != null) ...[
                const SizedBox(width: QsSpace.sm),
                Expanded(
                  child: QsGhostButton(
                    label: expanded
                        ? 'إخفاء تقرير الحل'
                        : 'تقرير الحل $solved/${rows.length}',
                    icon: Icons.fact_check_rounded,
                    height: 48,
                    onPressed: onToggleProgress,
                  ),
                ),
              ],
            ],
          ),
          if (expanded && rows.isNotEmpty) ...[
            const SizedBox(height: QsSpace.md),
            for (final row in rows)
              Padding(
                padding: const EdgeInsets.only(bottom: QsSpace.xs),
                child: Row(
                  children: [
                    Icon(
                      row.completed
                          ? Icons.check_circle_rounded
                          : Icons.schedule_rounded,
                      size: 18,
                      color: row.completed ? t.success : t.inkFaint,
                    ),
                    const SizedBox(width: QsSpace.xs),
                    Expanded(
                      child: Text(row.studentName,
                          style: QsType.small(t),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis),
                    ),
                    Text(
                      row.completed
                          ? '${row.score ?? 0}/${row.totalQuestions ?? quiz.questionCount}'
                              '${row.attemptsCount > 1 ? ' · ${row.attemptsCount} محاولات' : ''}'
                          : 'لم يحل',
                      style:
                          QsType.small(t).copyWith(fontWeight: FontWeight.w800),
                    ),
                  ],
                ),
              ),
          ],
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Assignments
// ---------------------------------------------------------------------------

class ClassroomAssignmentsTab extends StatefulWidget {
  const ClassroomAssignmentsTab({
    super.key,
    required this.repository,
    required this.workspace,
    required this.onNotice,
  });

  final QuizSpaceRepository repository;
  final ClassroomWorkspace workspace;
  final ClassroomTabNotice onNotice;

  @override
  State<ClassroomAssignmentsTab> createState() =>
      _ClassroomAssignmentsTabState();
}

class _ClassroomAssignmentsTabState extends State<ClassroomAssignmentsTab> {
  ClassroomAssignmentsData? _data;
  bool _loading = true;
  String? _error;
  bool _sheetOpen = false;

  ClassroomSummary get _classroom => widget.workspace.classroom;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final data =
          await widget.repository.loadClassroomAssignments(_classroom.id);
      if (!mounted) return;
      setState(() {
        _data = data;
        _error = null;
      });
    } catch (error) {
      if (mounted) {
        setState(() => _error =
            _errorText(error, 'تعذر تحميل تكليفات الفصل دلوقتي. جرّب تاني.'));
      }
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _create() async {
    if (!_classroom.isCreator || _sheetOpen) return;
    _sheetOpen = true;
    final ClassroomAssignment? created;
    try {
      created = await _createShown();
    } finally {
      _sheetOpen = false;
    }
    if (created == null || !mounted) return;
    widget.onNotice('اتنشر التكليف «${created.title}».');
    await _load();
  }

  Future<ClassroomAssignment?> _createShown() async {
    final created = await QsSheet.show<ClassroomAssignment>(
      context,
      builder: (_) => _CreateAssignmentSheet(
        repository: widget.repository,
        classId: _classroom.id,
      ),
    );
    return created;
  }

  Future<void> _submit(
      ClassroomAssignment assignment, ClassroomSubmission? mine) async {
    // Students hand work in; the creator grades. A stale submit
    // door must not let the teacher (or a second sheet) submit.
    if (_classroom.isCreator || _sheetOpen) return;
    _sheetOpen = true;
    final ClassroomSubmission? saved;
    try {
      saved = await _submitShown(assignment, mine);
    } finally {
      _sheetOpen = false;
    }
    if (saved == null || !mounted) return;
    widget.onNotice(mine == null
        ? 'اتسلم الحل، بانتظار تقييم المعلم.'
        : 'اتعدل الحل واتسلم من جديد.');
    await _load();
  }

  Future<ClassroomSubmission?> _submitShown(
      ClassroomAssignment assignment, ClassroomSubmission? mine) async {
    final saved = await QsSheet.show<ClassroomSubmission>(
      context,
      builder: (_) => _SubmitAssignmentSheet(
        repository: widget.repository,
        assignment: assignment,
        existing: mine,
      ),
    );
    return saved;
  }

  Future<void> _grade(
      ClassroomAssignment assignment, ClassroomSubmission submission) async {
    if (!_classroom.isCreator || _sheetOpen) return;
    _sheetOpen = true;
    final ClassroomSubmission? saved;
    try {
      saved = await _gradeShown(assignment, submission);
    } finally {
      _sheetOpen = false;
    }
    if (saved == null || !mounted) return;
    widget.onNotice(
        'اترصدت درجة ${submission.studentName}: ${saved.grade}/${assignment.maxPoints}.');
    await _load();
  }

  Future<ClassroomSubmission?> _gradeShown(
      ClassroomAssignment assignment, ClassroomSubmission submission) async {
    final saved = await QsSheet.show<ClassroomSubmission>(
      context,
      builder: (_) => _GradeSubmissionSheet(
        repository: widget.repository,
        assignment: assignment,
        submission: submission,
      ),
    );
    return saved;
  }

  @override
  Widget build(BuildContext context) {
    final data = _data;
    final isCreator = _classroom.isCreator;
    final now = DateTime.now();
    return _TabFrame(
      loading: _loading,
      error: _error,
      onRetry: _load,
      children: data == null
          ? const []
          : [
              if (isCreator) ...[
                QsPrimaryButton(
                  label: 'إضافة تكليف دراسي',
                  icon: Icons.assignment_add,
                  height: 50,
                  onPressed: _create,
                ),
                const SizedBox(height: QsSpace.md),
              ],
              if (data.assignments.isEmpty)
                QsEmptyState(
                  icon: Icons.assignment_outlined,
                  title: 'لسه مفيش تكليفات',
                  body: isCreator
                      ? 'انشر أول تكليف وهيوصل إشعار لكل طلاب الفصل.'
                      : 'تكليفات المعلم هتظهر هنا أول ما تتنشر.',
                )
              else
                for (final assignment in data.assignments) ...[
                  _AssignmentCard(
                    assignment: assignment,
                    submissions: data.forAssignment(assignment.id),
                    isCreator: isCreator,
                    now: now,
                    onSubmit: (mine) => _submit(assignment, mine),
                    onGrade: (submission) => _grade(assignment, submission),
                  ),
                  const SizedBox(height: QsSpace.sm),
                ],
            ],
    );
  }
}

class _AssignmentCard extends StatelessWidget {
  const _AssignmentCard({
    required this.assignment,
    required this.submissions,
    required this.isCreator,
    required this.now,
    required this.onSubmit,
    required this.onGrade,
  });

  final ClassroomAssignment assignment;

  /// Teacher: everyone's. Student: at most mine (server-scoped).
  final List<ClassroomSubmission> submissions;
  final bool isCreator;
  final DateTime now;
  final ValueChanged<ClassroomSubmission?> onSubmit;
  final ValueChanged<ClassroomSubmission> onGrade;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    final mine = isCreator || submissions.isEmpty ? null : submissions.first;
    final overdue = assignment.isOverdue(now);
    final gradedCount = submissions.where((s) => s.graded).length;
    return QsCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const QsIconTile(icon: Icons.assignment_rounded, size: 44),
              const SizedBox(width: QsSpace.sm),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(assignment.title,
                        style: QsType.cardTitle(t),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis),
                    const SizedBox(height: 2),
                    Text(
                      'التسليم ${parityDateLabel(assignment.dueDate)} · '
                      'من ${assignment.maxPoints} درجة',
                      style: QsType.small(t),
                    ),
                  ],
                ),
              ),
              QsPill(
                label: assignment.dueLabel(now),
                tone: overdue && mine == null && !isCreator
                    ? QsPillTone.brick
                    : QsPillTone.neutral,
              ),
            ],
          ),
          if (assignment.description.isNotEmpty) ...[
            const SizedBox(height: QsSpace.sm),
            SelectableText(assignment.description, style: QsType.body(t)),
          ],
          const SizedBox(height: QsSpace.md),
          if (isCreator) ...[
            Text(
              submissions.isEmpty
                  ? 'لسه مفيش تسليمات.'
                  : '${submissions.length} تسليم · $gradedCount اتصحح · '
                      '${submissions.length - gradedCount} بانتظار التصحيح',
              style: QsType.small(t).copyWith(fontWeight: FontWeight.w800),
            ),
            for (final submission in submissions) ...[
              const SizedBox(height: QsSpace.sm),
              _SubmissionRow(
                submission: submission,
                assignment: assignment,
                onGrade: () => onGrade(submission),
              ),
            ],
          ] else if (mine == null)
            QsPrimaryButton(
              label: overdue ? 'قدّم الحل (فات الميعاد)' : 'تقديم الحل الآن',
              icon: Icons.upload_file_rounded,
              height: 48,
              onPressed: () => onSubmit(null),
            )
          else ...[
            Row(
              children: [
                Icon(
                  mine.graded
                      ? Icons.workspace_premium_rounded
                      : Icons.hourglass_top_rounded,
                  size: 20,
                  color: mine.graded ? t.accent : t.inkSoft,
                ),
                const SizedBox(width: QsSpace.xs),
                Expanded(
                  child: Text(
                    mine.graded
                        ? 'تم التصحيح: ${mine.grade}/${assignment.maxPoints}'
                        : 'تم التسليم - بانتظار التقييم',
                    style: QsType.body(t).copyWith(fontWeight: FontWeight.w800),
                  ),
                ),
              ],
            ),
            if (mine.feedback.isNotEmpty) ...[
              const SizedBox(height: QsSpace.xs),
              Text('ملاحظة المعلم: ${mine.feedback}', style: QsType.small(t)),
            ],
            const SizedBox(height: QsSpace.sm),
            QsGhostButton(
              label: 'تعديل الحل وتسليمه تاني',
              icon: Icons.edit_rounded,
              height: 46,
              onPressed: () => onSubmit(mine),
            ),
          ],
        ],
      ),
    );
  }
}

class _SubmissionRow extends StatelessWidget {
  const _SubmissionRow({
    required this.submission,
    required this.assignment,
    required this.onGrade,
  });

  final ClassroomSubmission submission;
  final ClassroomAssignment assignment;
  final VoidCallback onGrade;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    return Container(
      padding: const EdgeInsets.all(QsSpace.md),
      decoration: BoxDecoration(
        color: t.paperDeep.withValues(alpha: t.isDark ? .45 : .65),
        borderRadius: BorderRadius.circular(QsRadius.card),
        border: Border.all(color: t.line),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(submission.studentName,
                    style: QsType.body(t).copyWith(fontWeight: FontWeight.w800),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis),
              ),
              Text(parityDateLabel(submission.submittedAt),
                  style: QsType.micro(t)),
            ],
          ),
          const SizedBox(height: QsSpace.xs),
          SelectableText(submission.content,
              style: QsType.small(t), maxLines: 6),
          const SizedBox(height: QsSpace.sm),
          if (submission.graded)
            Row(
              children: [
                QsPill(
                  label: '${submission.grade}/${assignment.maxPoints}',
                  icon: Icons.workspace_premium_rounded,
                ),
                const SizedBox(width: QsSpace.sm),
                Expanded(
                  child: Text(
                    submission.feedback.isEmpty
                        ? 'اتصحح من غير ملاحظة.'
                        : submission.feedback,
                    style: QsType.small(t),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                TextButton(onPressed: onGrade, child: const Text('تعديل')),
              ],
            )
          else
            QsPrimaryButton(
              label: 'تصحيح ورصد',
              icon: Icons.rate_review_rounded,
              height: 44,
              onPressed: onGrade,
            ),
        ],
      ),
    );
  }
}

class _CreateAssignmentSheet extends StatefulWidget {
  const _CreateAssignmentSheet(
      {required this.repository, required this.classId});

  final QuizSpaceRepository repository;
  final String classId;

  @override
  State<_CreateAssignmentSheet> createState() => _CreateAssignmentSheetState();
}

class _CreateAssignmentSheetState extends State<_CreateAssignmentSheet> {
  final _title = TextEditingController();
  final _description = TextEditingController();
  final _points = TextEditingController(text: '100');
  DateTime _dueDate = DateTime.now().add(const Duration(days: 7));
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _title.dispose();
    _description.dispose();
    _points.dispose();
    super.dispose();
  }

  Future<void> _pickDate() async {
    final picked = await showDatePicker(
      context: context,
      initialDate: _dueDate,
      firstDate: DateTime.now().subtract(const Duration(days: 365)),
      lastDate: DateTime.now().add(const Duration(days: 730)),
    );
    if (picked != null && mounted) setState(() => _dueDate = picked);
  }

  Future<void> _submit() async {
    if (_busy) return;
    final title = _title.text.trim();
    final points = int.tryParse(_points.text.trim()) ?? 0;
    if (title.isEmpty) {
      setState(() => _error = 'اكتب عنوان التكليف الأول.');
      return;
    }
    if (points < 1 || points > 10000) {
      setState(() => _error = 'الدرجة العظمى لازم تكون من 1 لـ 10000.');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final created = await widget.repository.createClassroomAssignment(
        widget.classId,
        title: title,
        description: _description.text,
        dueDate: _dueDate,
        maxPoints: points,
      );
      if (mounted) Navigator.of(context).pop(created);
    } catch (error) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = _errorText(error, 'تعذر نشر التكليف دلوقتي. جرّب تاني.');
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    return QsSheetSurface(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('إضافة تكليف دراسي', style: QsType.title(t)),
          const SizedBox(height: QsSpace.md),
          _SheetField(
            controller: _title,
            label: 'عنوان التكليف',
            hint: 'مثال: واجب درس الخلية',
            maxLength: 200,
            autofocus: true,
          ),
          const SizedBox(height: QsSpace.md),
          _SheetField(
            controller: _description,
            label: 'وصف التكليف والتعليمات',
            hint: 'اكتب المطلوب بالتفصيل…',
            minLines: 3,
            maxLines: 6,
            maxLength: 4000,
          ),
          const SizedBox(height: QsSpace.md),
          Row(
            children: [
              Expanded(
                child: QsGhostButton(
                  label: 'التسليم ${parityDateLabel(_dueDate)}',
                  icon: Icons.calendar_month_rounded,
                  height: 50,
                  onPressed: _busy ? null : _pickDate,
                ),
              ),
              const SizedBox(width: QsSpace.sm),
              Expanded(
                child: _SheetField(
                  controller: _points,
                  label: 'الدرجة العظمى',
                  keyboardType: TextInputType.number,
                ),
              ),
            ],
          ),
          _SheetError(_error),
          const SizedBox(height: QsSpace.md),
          QsPrimaryButton(
            label: 'نشر التكليف',
            icon: Icons.assignment_turned_in_rounded,
            busy: _busy,
            onPressed: _busy ? null : _submit,
          ),
        ],
      ),
    );
  }
}

class _SubmitAssignmentSheet extends StatefulWidget {
  const _SubmitAssignmentSheet({
    required this.repository,
    required this.assignment,
    required this.existing,
  });

  final QuizSpaceRepository repository;
  final ClassroomAssignment assignment;
  final ClassroomSubmission? existing;

  @override
  State<_SubmitAssignmentSheet> createState() => _SubmitAssignmentSheetState();
}

class _SubmitAssignmentSheetState extends State<_SubmitAssignmentSheet> {
  late final _content =
      TextEditingController(text: widget.existing?.content ?? '');
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _content.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_busy) return;
    final content = _content.text.trim();
    if (content.isEmpty) {
      setState(() => _error = 'اكتب حلك الأول قبل التسليم.');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final saved = await widget.repository
          .submitClassroomAssignment(widget.assignment.id, content);
      if (mounted) Navigator.of(context).pop(saved);
    } catch (error) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = _errorText(error, 'تعذر تسليم الحل دلوقتي. جرّب تاني.');
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    return QsSheetSurface(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(widget.assignment.title, style: QsType.title(t)),
          const SizedBox(height: QsSpace.xs),
          Text(
            widget.existing == null
                ? 'اكتب حلك وهيوصل للمعلم للمراجعة والتقييم.'
                : 'تعديل الحل بيستبدل التسليم القديم، والدرجة لو اترصدت بتفضل زي ما هي.',
            style: QsType.small(t),
          ),
          const SizedBox(height: QsSpace.md),
          _SheetField(
            controller: _content,
            label: 'الحل',
            hint: 'اكتب تقريرك أو حلك بالتفصيل هنا…',
            minLines: 5,
            maxLines: 10,
            maxLength: 10000,
            autofocus: true,
          ),
          _SheetError(_error),
          const SizedBox(height: QsSpace.md),
          QsPrimaryButton(
            label: widget.existing == null ? 'تسليم الحل' : 'تسليم التعديل',
            icon: Icons.upload_file_rounded,
            busy: _busy,
            onPressed: _busy ? null : _submit,
          ),
        ],
      ),
    );
  }
}

class _GradeSubmissionSheet extends StatefulWidget {
  const _GradeSubmissionSheet({
    required this.repository,
    required this.assignment,
    required this.submission,
  });

  final QuizSpaceRepository repository;
  final ClassroomAssignment assignment;
  final ClassroomSubmission submission;

  @override
  State<_GradeSubmissionSheet> createState() => _GradeSubmissionSheetState();
}

class _GradeSubmissionSheetState extends State<_GradeSubmissionSheet> {
  late final _grade = TextEditingController(
      text: '${widget.submission.grade ?? widget.assignment.maxPoints}');
  late final _feedback =
      TextEditingController(text: widget.submission.feedback);
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _grade.dispose();
    _feedback.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_busy) return;
    final grade = int.tryParse(_grade.text.trim());
    if (grade == null || grade < 0 || grade > widget.assignment.maxPoints) {
      setState(() =>
          _error = 'الدرجة لازم تكون من 0 لـ ${widget.assignment.maxPoints}.');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final saved = await widget.repository.gradeClassroomSubmission(
        widget.submission.id,
        grade: grade,
        feedback: _feedback.text,
      );
      if (mounted) Navigator.of(context).pop(saved);
    } catch (error) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = _errorText(error, 'تعذر حفظ التقييم دلوقتي. جرّب تاني.');
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    return QsSheetSurface(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('تصحيح حل ${widget.submission.studentName}',
              style: QsType.title(t)),
          const SizedBox(height: QsSpace.sm),
          Container(
            padding: const EdgeInsets.all(QsSpace.md),
            decoration: BoxDecoration(
              color: t.paperDeep.withValues(alpha: t.isDark ? .45 : .65),
              borderRadius: BorderRadius.circular(QsRadius.card),
              border: Border.all(color: t.line),
            ),
            child: SelectableText(widget.submission.content,
                style: QsType.small(t), maxLines: 6),
          ),
          const SizedBox(height: QsSpace.md),
          _SheetField(
            controller: _grade,
            label: 'الدرجة من ${widget.assignment.maxPoints}',
            keyboardType: TextInputType.number,
            autofocus: true,
          ),
          const SizedBox(height: QsSpace.md),
          _SheetField(
            controller: _feedback,
            label: 'ملاحظة للطالب',
            hint: 'توجيهات لتحفيز الطالب…',
            minLines: 2,
            maxLines: 4,
            maxLength: 2000,
          ),
          _SheetError(_error),
          const SizedBox(height: QsSpace.md),
          QsPrimaryButton(
            label: 'رصد الدرجة',
            icon: Icons.rate_review_rounded,
            busy: _busy,
            onPressed: _busy ? null : _submit,
          ),
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Challenges + season
// ---------------------------------------------------------------------------

class ClassroomChallengesTab extends StatefulWidget {
  const ClassroomChallengesTab({
    super.key,
    required this.repository,
    required this.workspace,
    required this.onNotice,
  });

  final QuizSpaceRepository repository;
  final ClassroomWorkspace workspace;
  final ClassroomTabNotice onNotice;

  @override
  State<ClassroomChallengesTab> createState() => _ClassroomChallengesTabState();
}

class _ClassroomChallengesTabState extends State<ClassroomChallengesTab> {
  List<ClassroomChallenge>? _challenges;
  ActiveSeason? _season;
  bool _seasonLoaded = false;
  bool _loading = true;
  String? _error;
  String? _busyId;

  ClassroomSummary get _classroom => widget.workspace.classroom;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    // Fail-soft per section: a season failure never hides challenges
    // and the other way round.
    final results = await Future.wait<Object?>([
      widget.repository
          .loadClassroomChallenges(_classroom.id)
          .then<Object?>((value) => value)
          .catchError((Object error) => error),
      widget.repository
          .loadActiveSeason()
          .then<Object?>((value) => value)
          .catchError((Object error) => error),
    ]);
    if (!mounted) return;
    setState(() {
      final challenges = results[0];
      if (challenges is List<ClassroomChallenge>) {
        _challenges = challenges;
        _error = null;
      } else if (_challenges == null) {
        _error = _errorText(
            challenges!, 'تعذر تحميل تحديات الفصل دلوقتي. جرّب تاني.');
      }
      final season = results[1];
      if (season is ActiveSeason?) {
        _season = season;
        _seasonLoaded = true;
      }
      _loading = false;
    });
  }

  bool _creating = false;

  Future<void> _create() async {
    if (!_classroom.isCreator || _creating) return;
    _creating = true;
    final ClassroomChallenge? created;
    try {
      created = await _createShown();
    } finally {
      _creating = false;
    }
    if (created == null || !mounted) return;
    widget.onNotice('اتعمل التحدي «${created.title}».');
    await _load();
  }

  Future<ClassroomChallenge?> _createShown() async {
    final created = await QsSheet.show<ClassroomChallenge>(
      context,
      builder: (_) => _CreateChallengeSheet(
        repository: widget.repository,
        classId: _classroom.id,
      ),
    );
    return created;
  }

  Future<void> _claim(ClassroomChallenge challenge) async {
    // One claim in flight across challenges and season alike: two
    // season choices tapped together must not both claim (the
    // per-row busy flag alone left the other choices tappable).
    if (_busyId != null || challenge.claimed || !challenge.completed) return;
    setState(() => _busyId = challenge.id);
    try {
      final points =
          await widget.repository.claimClassroomChallenge(challenge.id);
      if (!mounted) return;
      widget.onNotice('استلمت $points نقطة من مكافأة التحدي.');
      await _load();
    } catch (error) {
      if (mounted) {
        widget.onNotice(
            _errorText(error, 'تعذر استلام مكافأة التحدي دلوقتي. جرّب تاني.'));
      }
    } finally {
      if (mounted) setState(() => _busyId = null);
    }
  }

  Future<void> _claimSeason(SeasonRewardChoice choice) async {
    final season = _season;
    if (season == null ||
        _busyId != null ||
        season.claimedChoice.isNotEmpty ||
        season.completedQuizzes < choice.requiredQuizzes) {
      return;
    }
    setState(() => _busyId = 'season-${choice.key}');
    try {
      await widget.repository.claimSeasonReward(season.id, choice.key);
      if (!mounted) return;
      widget.onNotice('اتحفظ اختيارك: ${choice.label}.');
      await _load();
    } catch (error) {
      if (mounted) {
        widget.onNotice(_errorText(
            error, 'تعذر حفظ اختيار مكافأة الموسم دلوقتي. جرّب تاني.'));
      }
    } finally {
      if (mounted) setState(() => _busyId = null);
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    final challenges = _challenges;
    final isCreator = _classroom.isCreator;
    return _TabFrame(
      loading: _loading,
      error: _error,
      onRetry: _load,
      children: challenges == null
          ? const []
          : [
              Text('تحديات الفصل التعاونية', style: QsType.section(t)),
              const SizedBox(height: QsSpace.xs),
              Text(
                'بيتقدم الفصل بإنجاز الاختبارات داخل الفصل. بيظهر لك مساهمتك '
                'أنت بس، لا درجات ولا ترتيب زمايلك.',
                style: QsType.small(t),
              ),
              const SizedBox(height: QsSpace.md),
              if (isCreator) ...[
                QsPrimaryButton(
                  label: 'إنشاء تحدٍ',
                  icon: Icons.track_changes_rounded,
                  height: 50,
                  onPressed: _create,
                ),
                const SizedBox(height: QsSpace.md),
              ],
              if (challenges.isEmpty)
                const QsEmptyState(
                  icon: Icons.track_changes_outlined,
                  title: 'لا توجد تحديات نشطة',
                  body: 'لا توجد تحديات نشطة في هذا الفصل حالياً.',
                )
              else
                for (final challenge in challenges) ...[
                  _ChallengeCard(
                    challenge: challenge,
                    busy: _busyId == challenge.id,
                    onClaim: () => _claim(challenge),
                  ),
                  const SizedBox(height: QsSpace.sm),
                ],
              const SizedBox(height: QsSpace.lg),
              _SeasonSection(
                season: _season,
                loaded: _seasonLoaded,
                busyKey: _busyId,
                onClaim: _claimSeason,
              ),
            ],
    );
  }
}

class _ChallengeCard extends StatelessWidget {
  const _ChallengeCard({
    required this.challenge,
    required this.busy,
    required this.onClaim,
  });

  final ClassroomChallenge challenge;
  final bool busy;
  final VoidCallback onClaim;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    return QsCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const QsIconTile(icon: Icons.track_changes_rounded, size: 44),
              const SizedBox(width: QsSpace.sm),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(challenge.title,
                        style: QsType.cardTitle(t),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis),
                    if (challenge.description.isNotEmpty)
                      Text(challenge.description,
                          style: QsType.small(t),
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis),
                  ],
                ),
              ),
              QsPill(
                label: challenge.completed
                    ? 'اكتمل التحدي'
                    : '${challenge.currentCount}/${challenge.targetCount}',
                tone:
                    challenge.completed ? QsPillTone.brass : QsPillTone.neutral,
              ),
            ],
          ),
          const SizedBox(height: QsSpace.md),
          QsProgressBar(
            value: challenge.currentCount,
            total: math.max(1, challenge.targetCount),
            remainingLabel: challenge.completed
                ? 'الهدف اتحقق'
                : 'متبقي ${challenge.remaining}',
          ),
          const SizedBox(height: QsSpace.md),
          Row(
            children: [
              Expanded(
                child: QsStatCard(
                  value: '${challenge.myContributions}',
                  label: 'مساهماتك',
                  icon: Icons.person_rounded,
                ),
              ),
              const SizedBox(width: QsSpace.sm),
              Expanded(
                child: QsStatCard(
                  value: '+${challenge.rewardPoints}',
                  label: 'مكافأة الإنجاز',
                  icon: Icons.emoji_events_rounded,
                ),
              ),
            ],
          ),
          const SizedBox(height: QsSpace.md),
          Row(
            children: [
              Icon(Icons.event_rounded, size: 18, color: t.inkSoft),
              const SizedBox(width: QsSpace.xs),
              Expanded(
                child: Text(
                  'ينتهي ${parityDateLabel(challenge.endsAt)}',
                  style: QsType.small(t),
                ),
              ),
              if (challenge.completed)
                SizedBox(
                  width: 170,
                  child: QsPrimaryButton(
                    label: challenge.claimed ? 'تم الاستلام' : 'استلم المكافأة',
                    icon: Icons.emoji_events_rounded,
                    height: 46,
                    busy: busy,
                    onPressed: challenge.claimed || busy ? null : onClaim,
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

class _SeasonSection extends StatelessWidget {
  const _SeasonSection({
    required this.season,
    required this.loaded,
    required this.busyKey,
    required this.onClaim,
  });

  final ActiveSeason? season;
  final bool loaded;
  final String? busyKey;
  final ValueChanged<SeasonRewardChoice> onClaim;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    final active = season;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text('الموسم التعليمي', style: QsType.section(t)),
        const SizedBox(height: QsSpace.sm),
        if (!loaded)
          const QsEmptyState(
            icon: Icons.eco_outlined,
            title: 'الموسم بيتحمل',
            body: 'لو فضل كده، اسحب لتحت للتحديث.',
          )
        else if (active == null)
          const QsEmptyState(
            icon: Icons.eco_outlined,
            title: 'لا يوجد موسم نشط',
            body:
                'لا يوجد موسم تعليمي نشط حالياً. سيظهر الموسم القادم هنا تلقائياً.',
          )
        else
          QsCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const QsIconTile(icon: Icons.eco_rounded, size: 44),
                    const SizedBox(width: QsSpace.sm),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(active.name, style: QsType.cardTitle(t)),
                          if (active.description.isNotEmpty)
                            Text(active.description, style: QsType.small(t)),
                        ],
                      ),
                    ),
                    QsPill(
                      label: 'ينتهي ${parityDateLabel(active.endsAt)}',
                      tone: QsPillTone.neutral,
                    ),
                  ],
                ),
                const SizedBox(height: QsSpace.md),
                Text(
                  'تقدمك في الموسم: ${active.completedQuizzes} اختبار مكتمل '
                  'من ${active.requiredQuizzes} مطلوب لمكافأة واحدة',
                  style: QsType.small(t).copyWith(fontWeight: FontWeight.w800),
                ),
                const SizedBox(height: QsSpace.xs),
                QsProgressBar(
                  value:
                      math.min(active.completedQuizzes, active.requiredQuizzes),
                  total: math.max(1, active.requiredQuizzes),
                  remainingLabel: active.completedQuizzes >=
                          active.requiredQuizzes
                      ? 'اكتمل المطلوب'
                      : 'متبقي ${active.requiredQuizzes - active.completedQuizzes}',
                ),
                const SizedBox(height: QsSpace.md),
                for (final choice in active.choices) ...[
                  _SeasonChoiceRow(
                    choice: choice,
                    ready: active.completedQuizzes >= choice.requiredQuizzes,
                    selected: active.claimedChoice == choice.key,
                    claimed: active.claimedChoice.isNotEmpty,
                    busy: busyKey == 'season-${choice.key}',
                    locked: busyKey != null,
                    onClaim: () => onClaim(choice),
                  ),
                  const SizedBox(height: QsSpace.sm),
                ],
                Text(
                  'لا توجد جائزة مدفوعة أو ترتيب عام هنا؛ لكل متعلم اختيار '
                  'واحد بعد استيفاء المتطلب.',
                  style: QsType.micro(t),
                ),
              ],
            ),
          ),
      ],
    );
  }
}

class _SeasonChoiceRow extends StatelessWidget {
  const _SeasonChoiceRow({
    required this.choice,
    required this.ready,
    required this.selected,
    required this.claimed,
    required this.busy,
    required this.locked,
    required this.onClaim,
  });

  final SeasonRewardChoice choice;
  final bool ready;
  final bool selected;
  final bool claimed;
  final bool busy;

  /// Another claim (challenge or season) is in flight.
  final bool locked;
  final VoidCallback onClaim;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    final icon = switch (choice.type) {
      'coins' => Icons.monetization_on_rounded,
      'badge' => Icons.workspace_premium_rounded,
      _ => Icons.stars_rounded,
    };
    return Container(
      padding: const EdgeInsets.all(QsSpace.md),
      decoration: BoxDecoration(
        color: selected
            ? t.brass.withValues(alpha: t.isDark ? .18 : .14)
            : t.paperDeep.withValues(alpha: t.isDark ? .45 : .65),
        borderRadius: BorderRadius.circular(QsRadius.card),
        border: Border.all(color: selected ? t.brass : t.line),
      ),
      child: Row(
        children: [
          QsIconTile(icon: icon, size: 40),
          const SizedBox(width: QsSpace.sm),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(choice.label,
                    style:
                        QsType.body(t).copyWith(fontWeight: FontWeight.w800)),
                Text('المطلوب ${choice.requiredQuizzes} اختبار',
                    style: QsType.micro(t)),
              ],
            ),
          ),
          if (selected)
            const QsPill(label: 'تم اختيار مكافأتك', icon: Icons.check_rounded)
          else
            SizedBox(
              width: 150,
              child: QsPrimaryButton(
                label: claimed ? 'اخترت مكافأة' : 'اختر هذه المكافأة',
                height: 44,
                busy: busy,
                onPressed:
                    ready && !claimed && !busy && !locked ? onClaim : null,
              ),
            ),
        ],
      ),
    );
  }
}

class _CreateChallengeSheet extends StatefulWidget {
  const _CreateChallengeSheet(
      {required this.repository, required this.classId});

  final QuizSpaceRepository repository;
  final String classId;

  @override
  State<_CreateChallengeSheet> createState() => _CreateChallengeSheetState();
}

class _CreateChallengeSheetState extends State<_CreateChallengeSheet> {
  final _title = TextEditingController();
  final _description = TextEditingController();
  final _target = TextEditingController(text: '20');
  DateTime _endsAt = DateTime.now().add(const Duration(days: 7));
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _title.dispose();
    _description.dispose();
    _target.dispose();
    super.dispose();
  }

  Future<void> _pickEnd() async {
    final picked = await showDatePicker(
      context: context,
      initialDate: _endsAt,
      firstDate: DateTime.now().add(const Duration(days: 1)),
      lastDate: DateTime.now().add(const Duration(days: 31)),
    );
    if (picked != null && mounted) {
      setState(() =>
          _endsAt = DateTime(picked.year, picked.month, picked.day, 23, 59));
    }
  }

  Future<void> _submit() async {
    if (_busy) return;
    final title = _title.text.trim();
    final target = int.tryParse(_target.text.trim()) ?? 0;
    if (title.length < 3 || title.length > 80) {
      setState(() => _error = 'اسم التحدي لازم يكون من 3 لـ 80 حرف.');
      return;
    }
    if (target < 3 || target > 500) {
      setState(() => _error = 'عدد الاختبارات المطلوب من 3 لـ 500.');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final created = await widget.repository.createClassroomChallenge(
        widget.classId,
        title: title,
        description: _description.text,
        targetCount: target,
        endsAt: _endsAt,
      );
      if (mounted) Navigator.of(context).pop(created);
    } catch (error) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = _errorText(error, 'تعذر إنشاء التحدي دلوقتي. جرّب تاني.');
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    return QsSheetSurface(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('إنشاء تحدٍ', style: QsType.title(t)),
          const SizedBox(height: QsSpace.md),
          _SheetField(
            controller: _title,
            label: 'اسم التحدي',
            hint: 'مثال: نكمل 20 اختبار أحياء',
            maxLength: 80,
            autofocus: true,
          ),
          const SizedBox(height: QsSpace.md),
          _SheetField(
            controller: _description,
            label: 'وصف مختصر',
            minLines: 2,
            maxLines: 3,
            maxLength: 280,
          ),
          const SizedBox(height: QsSpace.md),
          Row(
            children: [
              Expanded(
                child: _SheetField(
                  controller: _target,
                  label: 'عدد الاختبارات المطلوب',
                  keyboardType: TextInputType.number,
                ),
              ),
              const SizedBox(width: QsSpace.sm),
              Expanded(
                child: QsGhostButton(
                  label: 'ينتهي ${parityDateLabel(_endsAt)}',
                  icon: Icons.event_rounded,
                  height: 50,
                  onPressed: _busy ? null : _pickEnd,
                ),
              ),
            ],
          ),
          _SheetError(_error),
          const SizedBox(height: QsSpace.md),
          QsPrimaryButton(
            label: 'إنشاء التحدي',
            icon: Icons.track_changes_rounded,
            busy: _busy,
            onPressed: _busy ? null : _submit,
          ),
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Files
// ---------------------------------------------------------------------------

class ClassroomFilesTab extends StatefulWidget {
  const ClassroomFilesTab({
    super.key,
    required this.repository,
    required this.workspace,
    required this.onNotice,
  });

  final QuizSpaceRepository repository;
  final ClassroomWorkspace workspace;
  final ClassroomTabNotice onNotice;

  @override
  State<ClassroomFilesTab> createState() => _ClassroomFilesTabState();
}

class _ClassroomFilesTabState extends State<ClassroomFilesTab> {
  List<ClassroomSharedFile>? _files;
  bool _loading = true;
  bool _busy = false;
  final Set<String> _deleting = {};
  String? _error;

  ClassroomSummary get _classroom => widget.workspace.classroom;

  bool get _canShare =>
      _classroom.isCreator ||
      _classroom.isCoModerator ||
      _classroom.allowStudentMedia;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final files = await widget.repository.loadClassroomFiles(_classroom.id);
      if (!mounted) return;
      setState(() {
        _files = files;
        _error = null;
      });
    } catch (error) {
      if (mounted) {
        setState(() => _error =
            _errorText(error, 'تعذر تحميل ملفات الفصل دلوقتي. جرّب تاني.'));
      }
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  /// The web's own mapping from extension to registry type.
  String _typeFor(String name) {
    final ext = name.split('.').last.toLowerCase();
    if (ext == 'pdf') return 'pdf';
    if (['png', 'jpg', 'jpeg', 'gif'].contains(ext)) return 'image';
    return 'docx';
  }

  Future<void> _pickFile() async {
    if (_busy || !_canShare) return;
    // Busy from the tap, not from the pick: a double tap must not
    // open two pickers and register the file twice.
    setState(() => _busy = true);
    try {
      await _pickFileShown();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _pickFileShown() async {
    final picked = await FilePicker.pickFiles(
      type: FileType.custom,
      allowedExtensions: const ['pdf', 'png', 'jpg', 'jpeg', 'gif', 'docx'],
    );
    if (picked == null || picked.files.isEmpty || !mounted) return;
    final file = picked.files.first;
    try {
      await widget.repository.addClassroomFile(
        _classroom.id,
        name: file.name,
        fileType: _typeFor(file.name),
        sizeBytes: file.size,
      );
      if (!mounted) return;
      widget.onNotice('اتسجل «${file.name}» في حقيبة ملفات الفصل.');
      await _load();
    } catch (error) {
      if (mounted) {
        widget.onNotice(
            _errorText(error, 'تعذر مشاركة الملف دلوقتي. جرّب تاني.'));
      }
    }
  }

  Future<void> _addLink() async {
    if (_busy || !_canShare) return;
    _busy = true;
    final ClassroomSharedFile? added;
    try {
      added = await _addLinkShown();
    } finally {
      _busy = false;
    }
    if (added == null || !mounted) return;
    widget.onNotice('اتشارك الرابط «${added.name}» في الفصل.');
    await _load();
  }

  Future<ClassroomSharedFile?> _addLinkShown() async {
    final added = await QsSheet.show<ClassroomSharedFile>(
      context,
      builder: (_) => _AddFileLinkSheet(
        repository: widget.repository,
        classId: _classroom.id,
      ),
    );
    return added;
  }

  Future<void> _delete(ClassroomSharedFile file) async {
    // Owner or creator only, checked at action time, once per file.
    if (!(file.isMine || _classroom.isCreator) || !_deleting.add(file.id)) {
      return;
    }
    try {
      await _deleteConfirmed(file);
    } finally {
      _deleting.remove(file.id);
    }
  }

  Future<void> _deleteConfirmed(ClassroomSharedFile file) async {
    final confirmed = await _confirm(
      context,
      title: 'حذف الملف من الحقيبة؟',
      body: 'هيتشال «${file.name}» من سجل ملفات الفصل لكل الأعضاء.',
      action: 'حذف الملف',
    );
    if (!confirmed || !mounted) return;
    try {
      await widget.repository.deleteClassroomFile(file.id);
      if (!mounted) return;
      widget.onNotice('اتحذف «${file.name}» من حقيبة الملفات.');
      await _load();
    } catch (error) {
      if (mounted) {
        widget.onNotice(_errorText(error, 'تعذر حذف الملف دلوقتي. جرّب تاني.'));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    final files = _files;
    return _TabFrame(
      loading: _loading,
      error: _error,
      onRetry: _load,
      children: files == null
          ? const []
          : [
              QsCard(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const QsIconTile(icon: Icons.folder_rounded, size: 44),
                    const SizedBox(width: QsSpace.sm),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text('حقيبة الملفات', style: QsType.cardTitle(t)),
                          const SizedBox(height: 2),
                          Text(
                            'سجل الملفات المشتركة في الفصل: الاسم والحجم '
                            'والنوع، زي الموقع بالظبط — الملف نفسه مش '
                            'بيترفع هنا. الروابط المشتركة بتتفتح مباشرة.',
                            style: QsType.small(t),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: QsSpace.md),
              if (_canShare) ...[
                Row(
                  children: [
                    Expanded(
                      child: QsPrimaryButton(
                        label: 'تسجيل ملف',
                        icon: Icons.upload_file_rounded,
                        height: 50,
                        busy: _busy,
                        onPressed: _busy ? null : _pickFile,
                      ),
                    ),
                    const SizedBox(width: QsSpace.sm),
                    Expanded(
                      child: QsGhostButton(
                        label: 'مشاركة رابط',
                        icon: Icons.link_rounded,
                        height: 50,
                        onPressed: _busy ? null : _addLink,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: QsSpace.md),
              ] else ...[
                Text('المعلم قافل مشاركة الملفات على الطلاب دلوقتي.',
                    style: QsType.small(t)),
                const SizedBox(height: QsSpace.md),
              ],
              if (files.isEmpty)
                const QsEmptyState(
                  icon: Icons.folder_outlined,
                  title: 'لسه مفيش ملفات مشتركة',
                  body: 'الملفات والروابط اللي تتشارك في الفصل هتظهر هنا.',
                )
              else
                for (final file in files) ...[
                  _SharedFileCard(
                    file: file,
                    canDelete: file.isMine || _classroom.isCreator,
                    onOpen: file.hasUrl
                        ? () => _openExternal(context, file.url,
                            widget.onNotice, 'تعذر فتح الرابط دلوقتي.')
                        : null,
                    onDelete: () => _delete(file),
                  ),
                  const SizedBox(height: QsSpace.sm),
                ],
            ],
    );
  }
}

class _SharedFileCard extends StatelessWidget {
  const _SharedFileCard({
    required this.file,
    required this.canDelete,
    required this.onOpen,
    required this.onDelete,
  });

  final ClassroomSharedFile file;
  final bool canDelete;
  final VoidCallback? onOpen;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    final icon = switch (file.fileType) {
      'pdf' => Icons.picture_as_pdf_rounded,
      'image' => Icons.image_rounded,
      'docx' => Icons.description_rounded,
      _ => Icons.link_rounded,
    };
    final meta = [
      file.typeLabel,
      if (file.sizeLabel.isNotEmpty) file.sizeLabel,
      if (file.sharedByName.isNotEmpty) file.sharedByName,
      parityDateLabel(file.sharedAt),
    ].join(' · ');
    return QsCard(
      child: Row(
        children: [
          QsIconTile(icon: icon, size: 44),
          const SizedBox(width: QsSpace.sm),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                QsBidiText(file.name,
                    style: QsType.cardTitle(t),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis),
                const SizedBox(height: 2),
                Text(meta, style: QsType.micro(t)),
                if (!file.hasUrl)
                  Text('سجل بس — مفيش نسخة مرفوعة للتنزيل.',
                      style: QsType.micro(t)),
              ],
            ),
          ),
          if (onOpen != null)
            IconButton(
              tooltip: 'فتح الرابط',
              onPressed: onOpen,
              icon: Icon(Icons.open_in_new_rounded, color: t.accent),
            ),
          if (canDelete)
            IconButton(
              tooltip: 'حذف من الحقيبة',
              onPressed: onDelete,
              icon: Icon(Icons.delete_outline_rounded, color: t.brick),
            ),
        ],
      ),
    );
  }
}

class _AddFileLinkSheet extends StatefulWidget {
  const _AddFileLinkSheet({required this.repository, required this.classId});

  final QuizSpaceRepository repository;
  final String classId;

  @override
  State<_AddFileLinkSheet> createState() => _AddFileLinkSheetState();
}

class _AddFileLinkSheetState extends State<_AddFileLinkSheet> {
  final _name = TextEditingController();
  final _url = TextEditingController();
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _name.dispose();
    _url.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_busy) return;
    final name = _name.text.trim();
    final url = _url.text.trim();
    if (name.isEmpty) {
      setState(() => _error = 'اكتب اسم للرابط الأول.');
      return;
    }
    if (!RegExp(r'^https?://\S+$').hasMatch(url)) {
      setState(() => _error = 'الرابط لازم يبدأ بـ http أو https.');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final added = await widget.repository.addClassroomFile(
        widget.classId,
        name: name,
        fileType: 'link',
        url: url,
      );
      if (mounted) Navigator.of(context).pop(added);
    } catch (error) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = _errorText(error, 'تعذر مشاركة الرابط دلوقتي. جرّب تاني.');
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    return QsSheetSurface(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('مشاركة رابط', style: QsType.title(t)),
          const SizedBox(height: QsSpace.md),
          _SheetField(
            controller: _name,
            label: 'اسم الرابط',
            hint: 'مثال: ملخص الفصل التالت',
            maxLength: 200,
            autofocus: true,
          ),
          const SizedBox(height: QsSpace.md),
          _SheetField(
            controller: _url,
            label: 'الرابط',
            hint: 'https://…',
            keyboardType: TextInputType.url,
          ),
          _SheetError(_error),
          const SizedBox(height: QsSpace.md),
          QsPrimaryButton(
            label: 'مشاركة في الفصل',
            icon: Icons.link_rounded,
            busy: _busy,
            onPressed: _busy ? null : _submit,
          ),
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Attendance
// ---------------------------------------------------------------------------

class ClassroomAttendanceTab extends StatefulWidget {
  const ClassroomAttendanceTab({
    super.key,
    required this.repository,
    required this.workspace,
    required this.onNotice,
  });

  final QuizSpaceRepository repository;
  final ClassroomWorkspace workspace;
  final ClassroomTabNotice onNotice;

  @override
  State<ClassroomAttendanceTab> createState() => _ClassroomAttendanceTabState();
}

class _ClassroomAttendanceTabState extends State<ClassroomAttendanceTab> {
  DateTime _date = DateTime.now();
  ClassroomAttendanceData? _data;
  bool _loading = true;
  String? _error;
  String? _busyStudentId;

  ClassroomSummary get _classroom => widget.workspace.classroom;

  List<ClassroomMember> get _students => widget.workspace.members
      .where((member) => member.role != 'creator')
      .toList(growable: false);

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final requestedDate = _date;
    try {
      final data = await widget.repository
          .loadClassroomAttendance(_classroom.id, requestedDate);
      // A slow earlier day must not overwrite the day now on screen
      // (marking would then write against the wrong register).
      if (!mounted || requestedDate != _date) return;
      setState(() {
        _data = data;
        _error = null;
      });
    } catch (error) {
      if (mounted) {
        setState(() => _error =
            _errorText(error, 'تعذر تحميل سجل الحضور دلوقتي. جرّب تاني.'));
      }
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _pickDate() async {
    final picked = await showDatePicker(
      context: context,
      initialDate: _date,
      firstDate: DateTime.now().subtract(const Duration(days: 730)),
      lastDate: DateTime.now().add(const Duration(days: 365)),
    );
    if (picked == null || !mounted) return;
    setState(() {
      _date = picked;
      _loading = true;
    });
    await _load();
  }

  void _shiftDay(int days) {
    setState(() {
      _date = _date.add(Duration(days: days));
      _loading = true;
    });
    _load();
  }

  Future<void> _mark(ClassroomMember student, String status) async {
    if (_busyStudentId != null || !_classroom.isCreator) return;
    setState(() => _busyStudentId = student.studentId);
    try {
      final record = await widget.repository.markClassroomAttendance(
        _classroom.id,
        studentId: student.studentId,
        date: _date,
        status: status,
      );
      if (!mounted) return;
      final data = _data;
      if (data != null) {
        setState(() {
          _data = ClassroomAttendanceData(
            date: data.date,
            records: [
              for (final item in data.records)
                if (item.studentId != student.studentId) item,
              record,
            ],
            monthSummary: data.monthSummary,
            monthRecords: data.monthRecords,
          );
        });
      }
      widget.onNotice('اتحفظ حضور ${student.name}: ${record.statusLabel}.');
    } catch (error) {
      if (mounted) {
        widget
            .onNotice(_errorText(error, 'تعذر حفظ الحضور دلوقتي. جرّب تاني.'));
      }
    } finally {
      if (mounted) setState(() => _busyStudentId = null);
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    final data = _data;
    final isCreator = _classroom.isCreator;
    final visible = isCreator
        ? _students
        : _students.where((member) => member.isMe).toList(growable: false);
    return _TabFrame(
      loading: _loading,
      error: _error,
      onRetry: _load,
      children: data == null
          ? const []
          : [
              Text('سجل الحضور اليومي', style: QsType.section(t)),
              const SizedBox(height: QsSpace.xs),
              Text(
                isCreator
                    ? 'حدّد حالة كل طالب. النجاح بيظهر بس بعد حفظ السجل.'
                    : 'حالات حضورك المسجلة في الفصل.',
                style: QsType.small(t),
              ),
              const SizedBox(height: QsSpace.md),
              Row(
                children: [
                  IconButton(
                    tooltip: 'اليوم اللي قبله',
                    onPressed: () => _shiftDay(-1),
                    icon: const Icon(Icons.chevron_right_rounded),
                  ),
                  Expanded(
                    child: QsGhostButton(
                      label: parityDateLabel(_date),
                      icon: Icons.calendar_month_rounded,
                      height: 50,
                      onPressed: _pickDate,
                    ),
                  ),
                  IconButton(
                    tooltip: 'اليوم اللي بعده',
                    onPressed: () => _shiftDay(1),
                    icon: const Icon(Icons.chevron_left_rounded),
                  ),
                ],
              ),
              const SizedBox(height: QsSpace.md),
              _AttendanceSummary(
                summary: {
                  for (final status in ClassroomAttendanceRecord.statuses)
                    status: data.records
                        .where((record) => record.status == status)
                        .length,
                },
                title: isCreator ? 'ملخص اليوم' : 'حضورك في اليوم ده',
              ),
              const SizedBox(height: QsSpace.sm),
              _AttendanceSummary(
                summary: data.monthSummary,
                title:
                    '${isCreator ? 'ملخص الشهر للفصل' : 'ملخص شهرك'} · ${data.monthRecords} سجل',
              ),
              const SizedBox(height: QsSpace.md),
              if (visible.isEmpty)
                QsEmptyState(
                  icon: Icons.fact_check_outlined,
                  title: isCreator
                      ? 'لسه مفيش طلاب في الفصل'
                      : 'لسه مفيش سجل حضور ليك',
                  body: isCreator
                      ? 'شارك كود الفصل مع طلابك عشان يظهروا هنا.'
                      : 'حضورك هيظهر هنا أول ما المعلم يسجله.',
                )
              else
                for (final student in visible) ...[
                  _AttendanceRow(
                    student: student,
                    record: data.forStudent(student.studentId),
                    canMark: isCreator,
                    busy: _busyStudentId == student.studentId,
                    onMark: (status) => _mark(student, status),
                  ),
                  const SizedBox(height: QsSpace.sm),
                ],
            ],
    );
  }
}

class _AttendanceSummary extends StatelessWidget {
  const _AttendanceSummary({required this.summary, required this.title});

  final Map<String, int> summary;
  final String title;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    return QsCard(
      padding: const EdgeInsets.all(QsSpace.md),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(title,
              style: QsType.small(t).copyWith(fontWeight: FontWeight.w800)),
          const SizedBox(height: QsSpace.sm),
          Row(
            children: [
              for (final status in ClassroomAttendanceRecord.statuses) ...[
                Expanded(
                  child: Column(
                    children: [
                      Text('${summary[status] ?? 0}', style: QsType.metric(t)),
                      Text(ClassroomAttendanceRecord.labelOf(status),
                          style: QsType.micro(t)),
                    ],
                  ),
                ),
              ],
            ],
          ),
        ],
      ),
    );
  }
}

class _AttendanceRow extends StatelessWidget {
  const _AttendanceRow({
    required this.student,
    required this.record,
    required this.canMark,
    required this.busy,
    required this.onMark,
  });

  final ClassroomMember student;
  final ClassroomAttendanceRecord? record;
  final bool canMark;
  final bool busy;
  final ValueChanged<String> onMark;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    return QsCard(
      padding: const EdgeInsets.all(QsSpace.md),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              QsAvatar(
                  name: student.name, photoUrl: student.photoUrl, radius: 20),
              const SizedBox(width: QsSpace.sm),
              Expanded(
                child: Text(student.name,
                    style: QsType.body(t).copyWith(fontWeight: FontWeight.w800),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis),
              ),
              if (!canMark)
                QsPill(
                  label: record?.statusLabel ?? 'بانتظار المعلم',
                  tone: record == null ? QsPillTone.neutral : QsPillTone.brass,
                ),
            ],
          ),
          if (canMark) ...[
            const SizedBox(height: QsSpace.sm),
            Wrap(
              spacing: QsSpace.xs,
              runSpacing: QsSpace.xs,
              children: [
                for (final status in ClassroomAttendanceRecord.statuses)
                  ChoiceChip(
                    label: Text(busy && record?.status == status
                        ? 'جارٍ الحفظ'
                        : ClassroomAttendanceRecord.labelOf(status)),
                    selected: record?.status == status,
                    onSelected: busy ? null : (_) => onMark(status),
                  ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Grades
// ---------------------------------------------------------------------------

class ClassroomGradesTab extends StatefulWidget {
  const ClassroomGradesTab({
    super.key,
    required this.repository,
    required this.workspace,
    required this.onNotice,
  });

  final QuizSpaceRepository repository;
  final ClassroomWorkspace workspace;
  final ClassroomTabNotice onNotice;

  @override
  State<ClassroomGradesTab> createState() => _ClassroomGradesTabState();
}

class _ClassroomGradesTabState extends State<ClassroomGradesTab> {
  ClassroomGradesData? _data;
  bool _loading = true;
  String? _error;

  ClassroomSummary get _classroom => widget.workspace.classroom;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final data = await widget.repository.loadClassroomGrades(_classroom.id);
      if (!mounted) return;
      setState(() {
        _data = data;
        _error = null;
      });
    } catch (error) {
      if (mounted) {
        setState(() => _error =
            _errorText(error, 'تعذر تحميل دفتر الدرجات دلوقتي. جرّب تاني.'));
      }
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    final data = _data;
    final isCreator = _classroom.isCreator;
    return _TabFrame(
      loading: _loading,
      error: _error,
      onRetry: _load,
      children: data == null
          ? const []
          : [
              Text('دفتر درجات الطلاب', style: QsType.section(t)),
              const SizedBox(height: QsSpace.xs),
              Text(
                isCreator
                    ? 'متوسط الكويزات ودرجات التكليفات لكل طالب في الفصل.'
                    : 'درجاتك أنت، ومعدل الفصل للمقارنة — درجات زمايلك مش بتظهر.',
                style: QsType.small(t),
              ),
              const SizedBox(height: QsSpace.md),
              Row(
                children: [
                  Expanded(
                    child: QsStatCard(
                      value: data.classAvgScore == null
                          ? '—'
                          : '${data.classAvgScore!.round()}%',
                      label: 'معدل الفصل',
                      icon: Icons.workspace_premium_rounded,
                    ),
                  ),
                  const SizedBox(width: QsSpace.sm),
                  Expanded(
                    child: QsStatCard(
                      value: '${data.assignmentCount}',
                      label: 'تكليف منشور',
                      icon: Icons.assignment_rounded,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: QsSpace.md),
              if (data.rows.isEmpty)
                QsEmptyState(
                  icon: Icons.workspace_premium_outlined,
                  title: isCreator
                      ? 'لسه مفيش طلاب في الفصل'
                      : 'لسه مفيش درجات ليك',
                  body: isCreator
                      ? 'درجات الطلاب هتظهر هنا أول ما ينضموا ويحلوا.'
                      : 'حل اختبار أو سلّم تكليف ودرجاتك هتظهر هنا.',
                )
              else ...[
                _GradeTable(rows: data.rows, ranked: isCreator),
                const SizedBox(height: QsSpace.md),
              ],
              if (!isCreator && data.myDetail.isNotEmpty) ...[
                const QsSectionHeader(title: 'تفاصيل تكليفاتي'),
                const SizedBox(height: QsSpace.sm),
                for (final detail in data.myDetail) ...[
                  QsCard(
                    padding: const EdgeInsets.all(QsSpace.md),
                    child: Row(
                      children: [
                        const QsIconTile(
                            icon: Icons.assignment_rounded, size: 40),
                        const SizedBox(width: QsSpace.sm),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(detail.title,
                                  style: QsType.body(t)
                                      .copyWith(fontWeight: FontWeight.w800),
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis),
                              if (detail.feedback.isNotEmpty)
                                Text('ملاحظة المعلم: ${detail.feedback}',
                                    style: QsType.micro(t)),
                            ],
                          ),
                        ),
                        QsPill(
                          label: detail.grade == null
                              ? 'بانتظار التقييم'
                              : '${detail.grade}/${detail.maxPoints}',
                          tone: detail.grade == null
                              ? QsPillTone.neutral
                              : QsPillTone.brass,
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: QsSpace.sm),
                ],
              ],
            ],
    );
  }
}

/// The gradebook as a stamped table: student, quiz average, assignment
/// marks. Teacher rows rank by quiz average, like the web's order of
/// merit, with the web's Master/Scholar/Explorer badges on the top
/// three — but only where the teacher is the reader.
class _GradeTable extends StatelessWidget {
  const _GradeTable({required this.rows, required this.ranked});

  final List<ClassroomGradeRow> rows;
  final bool ranked;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    final sorted = [...rows]..sort((a, b) => b.avgScore.compareTo(a.avgScore));
    Widget headerCell(String label, {bool start = false}) => Expanded(
          flex: start ? 3 : 2,
          child: Text(
            label,
            textAlign: start ? TextAlign.start : TextAlign.center,
            style: QsType.micro(t).copyWith(fontWeight: FontWeight.w800),
          ),
        );
    return QsCard(
      padding: const EdgeInsets.all(QsSpace.md),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              headerCell('اسم الطالب', start: true),
              headerCell('متوسط الكويزات'),
              headerCell('درجات التكليفات'),
              if (ranked) headerCell('الترتيب'),
            ],
          ),
          const SizedBox(height: QsSpace.sm),
          Divider(color: t.line, height: 1),
          for (var index = 0; index < sorted.length; index++) ...[
            Padding(
              padding: const EdgeInsets.symmetric(vertical: QsSpace.sm),
              child: Row(
                children: [
                  Expanded(
                    flex: 3,
                    child: Text(
                      sorted[index].isMe
                          ? '${sorted[index].studentName} (أنت)'
                          : sorted[index].studentName,
                      style:
                          QsType.body(t).copyWith(fontWeight: FontWeight.w800),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  Expanded(
                    flex: 2,
                    child: Text(
                      sorted[index].avgScore > 0
                          ? '${sorted[index].avgScore.round()}%'
                          : '—',
                      textAlign: TextAlign.center,
                      style: QsType.body(t).copyWith(
                          color: t.accent, fontWeight: FontWeight.w800),
                    ),
                  ),
                  Expanded(
                    flex: 2,
                    child: Text(
                      sorted[index].gradedCount == 0
                          ? '—'
                          : '${sorted[index].assignmentPoints}/${sorted[index].assignmentMax}',
                      textAlign: TextAlign.center,
                      style:
                          QsType.body(t).copyWith(fontWeight: FontWeight.w800),
                    ),
                  ),
                  if (ranked)
                    Expanded(
                      flex: 2,
                      child: Center(
                        child: QsPill(
                          label: switch (index) {
                            0 => 'Master',
                            1 => 'Scholar',
                            2 => 'Explorer',
                            _ => '${index + 1}',
                          },
                          tone:
                              index < 3 ? QsPillTone.brass : QsPillTone.neutral,
                        ),
                      ),
                    ),
                ],
              ),
            ),
            if (index < sorted.length - 1) Divider(color: t.line, height: 1),
          ],
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Calendar
// ---------------------------------------------------------------------------

class ClassroomCalendarTab extends StatefulWidget {
  const ClassroomCalendarTab({
    super.key,
    required this.repository,
    required this.workspace,
    required this.onNotice,
  });

  final QuizSpaceRepository repository;
  final ClassroomWorkspace workspace;
  final ClassroomTabNotice onNotice;

  @override
  State<ClassroomCalendarTab> createState() => _ClassroomCalendarTabState();
}

class _ClassroomCalendarTabState extends State<ClassroomCalendarTab> {
  List<ClassroomCalendarEvent>? _events;
  DateTime _month = DateTime(DateTime.now().year, DateTime.now().month);
  DateTime _selectedDay = DateTime.now();
  bool _loading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final events = await widget.repository
          .loadClassroomCalendar(widget.workspace.classroom.id);
      if (!mounted) return;
      setState(() {
        _events = events;
        _error = null;
      });
    } catch (error) {
      if (mounted) {
        setState(() => _error =
            _errorText(error, 'تعذر تحميل تقويم الفصل دلوقتي. جرّب تاني.'));
      }
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  bool _sameDay(DateTime a, DateTime b) =>
      a.year == b.year && a.month == b.month && a.day == b.day;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    final events = _events;
    final monthEvents = (events ?? const <ClassroomCalendarEvent>[])
        .where((event) =>
            event.date.year == _month.year && event.date.month == _month.month)
        .toList(growable: false);
    final dayEvents = monthEvents
        .where((event) => _sameDay(event.date, _selectedDay))
        .toList(growable: false);
    final now = DateTime.now();
    final upcoming = (events ?? const <ClassroomCalendarEvent>[])
        .where((event) =>
            !event.date.isBefore(DateTime(now.year, now.month, now.day)))
        .take(5)
        .toList(growable: false);
    const months = [
      'يناير',
      'فبراير',
      'مارس',
      'أبريل',
      'مايو',
      'يونيو',
      'يوليو',
      'أغسطس',
      'سبتمبر',
      'أكتوبر',
      'نوفمبر',
      'ديسمبر',
    ];
    return _TabFrame(
      loading: _loading,
      error: _error,
      onRetry: _load,
      children: events == null
          ? const []
          : [
              Text('التقويم الدراسي للفصل', style: QsType.section(t)),
              const SizedBox(height: QsSpace.xs),
              Text(
                'مواعيد تسليم التكليفات والحصص ونهايات التحديات، من بيانات '
                'الفصل الحقيقية.',
                style: QsType.small(t),
              ),
              const SizedBox(height: QsSpace.md),
              QsCard(
                padding: const EdgeInsets.all(QsSpace.md),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      children: [
                        IconButton(
                          tooltip: 'الشهر اللي قبله',
                          onPressed: () => setState(() =>
                              _month = DateTime(_month.year, _month.month - 1)),
                          icon: const Icon(Icons.chevron_right_rounded),
                        ),
                        Expanded(
                          child: Text(
                            '${months[_month.month - 1]} ${_month.year}',
                            textAlign: TextAlign.center,
                            style: QsType.cardTitle(t),
                          ),
                        ),
                        IconButton(
                          tooltip: 'الشهر اللي بعده',
                          onPressed: () => setState(() =>
                              _month = DateTime(_month.year, _month.month + 1)),
                          icon: const Icon(Icons.chevron_left_rounded),
                        ),
                      ],
                    ),
                    const SizedBox(height: QsSpace.sm),
                    _MonthGrid(
                      month: _month,
                      selectedDay: _selectedDay,
                      eventDays: {
                        for (final event in monthEvents) event.date.day,
                      },
                      onSelect: (day) => setState(() => _selectedDay = day),
                    ),
                    const SizedBox(height: QsSpace.sm),
                    Wrap(
                      spacing: QsSpace.md,
                      children: [
                        for (final (kind, label) in const [
                          ('assignment', 'تكليف'),
                          ('lesson', 'حصة'),
                          ('challenge', 'تحدي'),
                        ])
                          Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Container(
                                width: 10,
                                height: 10,
                                decoration: BoxDecoration(
                                  color: _eventColor(t, kind),
                                  shape: BoxShape.circle,
                                ),
                              ),
                              const SizedBox(width: QsSpace.xs),
                              Text(label, style: QsType.micro(t)),
                            ],
                          ),
                      ],
                    ),
                  ],
                ),
              ),
              const SizedBox(height: QsSpace.md),
              QsSectionHeader(title: 'يوم ${parityDateLabel(_selectedDay)}'),
              const SizedBox(height: QsSpace.sm),
              if (dayEvents.isEmpty)
                const QsEmptyState(
                  icon: Icons.calendar_month_outlined,
                  title: 'مفيش مواعيد في اليوم ده',
                  body: 'اختار يوم عليه علامة عشان تشوف مواعيده.',
                )
              else
                for (final event in dayEvents) ...[
                  _CalendarEventCard(event: event),
                  const SizedBox(height: QsSpace.sm),
                ],
              if (upcoming.isNotEmpty) ...[
                const SizedBox(height: QsSpace.md),
                const QsSectionHeader(title: 'المواعيد الجاية'),
                const SizedBox(height: QsSpace.sm),
                for (final event in upcoming) ...[
                  _CalendarEventCard(event: event, showDate: true),
                  const SizedBox(height: QsSpace.sm),
                ],
              ],
            ],
    );
  }
}

Color _eventColor(QsTokens t, String kind) => switch (kind) {
      'assignment' => t.brick,
      'lesson' => t.success,
      _ => t.brass,
    };

/// A real month: weekday offset, day cells, event dots, today ring.
class _MonthGrid extends StatelessWidget {
  const _MonthGrid({
    required this.month,
    required this.selectedDay,
    required this.eventDays,
    required this.onSelect,
  });

  final DateTime month;
  final DateTime selectedDay;
  final Set<int> eventDays;
  final ValueChanged<DateTime> onSelect;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    final first = DateTime(month.year, month.month, 1);
    final daysInMonth = DateTime(month.year, month.month + 1, 0).day;
    // Saturday-first week, as Egypt reads it: Sat=6 .. Fri=5.
    final leading = (first.weekday + 1) % 7;
    final now = DateTime.now();
    const weekdays = [
      'السبت',
      'الأحد',
      'الاثنين',
      'الثلاثاء',
      'الأربعاء',
      'الخميس',
      'الجمعة'
    ];
    return Column(
      children: [
        Row(
          children: [
            for (final day in weekdays)
              Expanded(
                child: Text(
                  day,
                  textAlign: TextAlign.center,
                  style: QsType.micro(t).copyWith(fontWeight: FontWeight.w800),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
          ],
        ),
        const SizedBox(height: QsSpace.xs),
        GridView.builder(
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: 7,
            mainAxisSpacing: 4,
            crossAxisSpacing: 4,
          ),
          itemCount: leading + daysInMonth,
          itemBuilder: (context, index) {
            if (index < leading) return const SizedBox.shrink();
            final day = index - leading + 1;
            final date = DateTime(month.year, month.month, day);
            final selected = date.year == selectedDay.year &&
                date.month == selectedDay.month &&
                date.day == selectedDay.day;
            final today = date.year == now.year &&
                date.month == now.month &&
                date.day == now.day;
            final hasEvent = eventDays.contains(day);
            return Semantics(
              button: true,
              selected: selected,
              label: 'يوم $day${hasEvent ? '، فيه مواعيد' : ''}',
              child: InkWell(
                borderRadius: BorderRadius.circular(12),
                onTap: () => onSelect(date),
                child: Container(
                  decoration: BoxDecoration(
                    color: selected
                        ? t.primaryFill
                        : hasEvent
                            ? t.brass.withValues(alpha: t.isDark ? .2 : .16)
                            : null,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(
                      color: today
                          ? t.brass
                          : selected
                              ? t.brass
                              : t.line,
                      width: today || selected ? 1.6 : 1,
                    ),
                  ),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Text(
                        '$day',
                        style: QsType.small(t).copyWith(
                          color: selected ? t.onPrimary : t.ink,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                      Container(
                        width: 6,
                        height: 6,
                        decoration: BoxDecoration(
                          color: hasEvent
                              ? (selected ? t.onPrimary : t.brass)
                              : Colors.transparent,
                          shape: BoxShape.circle,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            );
          },
        ),
      ],
    );
  }
}

class _CalendarEventCard extends StatelessWidget {
  const _CalendarEventCard({required this.event, this.showDate = false});

  final ClassroomCalendarEvent event;
  final bool showDate;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    final icon = switch (event.kind) {
      'assignment' => Icons.assignment_rounded,
      'lesson' => Icons.play_circle_rounded,
      _ => Icons.track_changes_rounded,
    };
    return QsCard(
      padding: const EdgeInsets.all(QsSpace.md),
      child: Row(
        children: [
          QsIconTile(icon: icon, tone: _eventColor(t, event.kind), size: 40),
          const SizedBox(width: QsSpace.sm),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(event.title,
                    style: QsType.body(t).copyWith(fontWeight: FontWeight.w800),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis),
                Text(
                  [
                    event.kindLabel,
                    if (event.detail.isNotEmpty) event.detail,
                    if (showDate) parityDateLabel(event.date),
                  ].join(' · '),
                  style: QsType.micro(t),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Analytics — hand-painted paper charts, no chart package
// ---------------------------------------------------------------------------

class ClassroomAnalyticsTab extends StatefulWidget {
  const ClassroomAnalyticsTab({
    super.key,
    required this.repository,
    required this.workspace,
    required this.onNotice,
  });

  final QuizSpaceRepository repository;
  final ClassroomWorkspace workspace;
  final ClassroomTabNotice onNotice;

  @override
  State<ClassroomAnalyticsTab> createState() => _ClassroomAnalyticsTabState();
}

class _ClassroomAnalyticsTabState extends State<ClassroomAnalyticsTab> {
  ClassroomAnalytics? _data;
  bool _loading = true;
  String? _error;

  ClassroomSummary get _classroom => widget.workspace.classroom;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final data =
          await widget.repository.loadClassroomAnalytics(_classroom.id);
      if (!mounted) return;
      setState(() {
        _data = data;
        _error = null;
      });
    } catch (error) {
      if (mounted) {
        setState(() => _error =
            _errorText(error, 'تعذر تحميل إحصائيات الفصل دلوقتي. جرّب تاني.'));
      }
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  String _percent(double? value) => value == null ? '—' : '${value.round()}%';

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    final data = _data;
    final isCreator = _classroom.isCreator;
    final hasActivity =
        data != null && (data.completionCount > 0 || data.submittedCount > 0);
    return _TabFrame(
      loading: _loading,
      error: _error,
      onRetry: _load,
      children: data == null
          ? const []
          : [
              Text('تحليلات أداء الفصل', style: QsType.section(t)),
              const SizedBox(height: QsSpace.xs),
              Text(
                'من حلول وتسليمات وحضور الفصل الحقيقية، مش أرقام جاهزة.',
                style: QsType.small(t),
              ),
              const SizedBox(height: QsSpace.md),
              Row(
                children: [
                  Expanded(
                    child: QsStatCard(
                      value: '${data.studentCount}',
                      label: 'طالب في الفصل',
                      icon: Icons.groups_rounded,
                    ),
                  ),
                  const SizedBox(width: QsSpace.sm),
                  Expanded(
                    child: QsStatCard(
                      value: '${data.quizCount}',
                      label: 'اختبار للفصل',
                      icon: Icons.diamond_rounded,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: QsSpace.sm),
              Row(
                children: [
                  Expanded(
                    child: QsStatCard(
                      value: _percent(data.avgPercent),
                      label: 'متوسط الحلول',
                      icon: Icons.track_changes_rounded,
                    ),
                  ),
                  const SizedBox(width: QsSpace.sm),
                  Expanded(
                    child: QsStatCard(
                      value: _percent(data.passPercent),
                      label: 'نسبة النجاح',
                      icon: Icons.workspace_premium_rounded,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: QsSpace.md),
              if (!hasActivity)
                const QsEmptyState(
                  icon: Icons.bar_chart_outlined,
                  title: 'لسه مفيش نشاط يتحلل',
                  body:
                      'أول ما الطلاب يحلوا اختبارات الفصل أو يسلموا تكليفات، الرسوم هتظهر هنا.',
                )
              else ...[
                _ChartCard(
                  title: 'الحلول في آخر 8 أسابيع',
                  subtitle:
                      'مرات حل اختبارات الفصل كل أسبوع، من الأقدم لدلوقتي',
                  child: _BarChart(
                    values: data.weeklyCompletions,
                    labels: [
                      for (var i = 0; i < data.weeklyCompletions.length; i++)
                        i == data.weeklyCompletions.length - 1
                            ? 'دلوقتي'
                            : '${data.weeklyCompletions.length - 1 - i}',
                    ],
                  ),
                ),
                const SizedBox(height: QsSpace.md),
                _ChartCard(
                  title: 'توزيع الدرجات',
                  subtitle: 'المحاولات حسب نسبة الدرجة',
                  child: _BarChart(
                    values: data.scoreBuckets,
                    labels: const ['أقل 50%', '50-69%', '70-84%', '85%+'],
                    highlightLast: true,
                  ),
                ),
                const SizedBox(height: QsSpace.md),
                if (data.perQuiz.isNotEmpty) ...[
                  _ChartCard(
                    title: 'متوسط كل اختبار',
                    subtitle: 'نسبة الدرجة وعدد اللي حلوا',
                    child: Column(
                      children: [
                        for (final quiz in data.perQuiz)
                          Padding(
                            padding: const EdgeInsets.only(bottom: QsSpace.sm),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                Row(
                                  children: [
                                    Expanded(
                                      child: Text(quiz.title,
                                          style: QsType.small(t),
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis),
                                    ),
                                    Text(
                                      '${_percent(quiz.avgPercent)} · ${quiz.solved} حل',
                                      style: QsType.small(t).copyWith(
                                          fontWeight: FontWeight.w800),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: QsSpace.xs),
                                QsProgressBar(
                                  value: (quiz.avgPercent ?? 0).round(),
                                  total: 100,
                                  showLabel: false,
                                  height: 8,
                                ),
                              ],
                            ),
                          ),
                      ],
                    ),
                  ),
                  const SizedBox(height: QsSpace.md),
                ],
                _ChartCard(
                  title: 'التكليفات',
                  subtitle:
                      '${data.assignmentCount} تكليف · ${data.submittedCount} تسليم · ${data.gradedCount} اتصحح',
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      QsProgressBar(
                        value: data.gradedCount,
                        total: math.max(1, data.submittedCount),
                        remainingLabel: data.submittedCount == 0
                            ? 'لسه مفيش تسليمات'
                            : 'اتصحح ${data.gradedCount} من ${data.submittedCount}',
                      ),
                      const SizedBox(height: QsSpace.sm),
                      Text(
                        'متوسط درجة التكليفات المصححة: ${_percent(data.avgGradePercent)}',
                        style: QsType.small(t),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: QsSpace.md),
                _ChartCard(
                  title:
                      isCreator ? 'حضور الفصل آخر 30 يوم' : 'حضورك آخر 30 يوم',
                  subtitle: 'من سجل الحضور اليومي',
                  child: _BarChart(
                    values: [
                      for (final status in ClassroomAttendanceRecord.statuses)
                        data.attendance30d[status] ?? 0,
                    ],
                    labels: [
                      for (final status in ClassroomAttendanceRecord.statuses)
                        ClassroomAttendanceRecord.labelOf(status),
                    ],
                  ),
                ),
                const SizedBox(height: QsSpace.md),
                if (isCreator && data.topStudents.isNotEmpty) ...[
                  const QsSectionHeader(title: 'الأعلى متوسطًا'),
                  const SizedBox(height: QsSpace.sm),
                  for (var i = 0; i < data.topStudents.length; i++) ...[
                    QsCard(
                      padding: const EdgeInsets.all(QsSpace.md),
                      child: Row(
                        children: [
                          QsPill(label: '${i + 1}'),
                          const SizedBox(width: QsSpace.sm),
                          Expanded(
                            child: Text(data.topStudents[i].studentName,
                                style: QsType.body(t)
                                    .copyWith(fontWeight: FontWeight.w800),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis),
                          ),
                          Text(
                            '${data.topStudents[i].avgScore.round()}% · '
                            '${data.topStudents[i].completedQuizzes} اختبار',
                            style: QsType.small(t),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: QsSpace.sm),
                  ],
                ],
                if (!isCreator)
                  QsCard(
                    child: Row(
                      children: [
                        const QsIconTile(icon: Icons.person_rounded, size: 44),
                        const SizedBox(width: QsSpace.sm),
                        Expanded(
                          child: Text(
                            data.myCompletionCount == 0
                                ? 'لسه ما حلتش اختبار من اختبارات الفصل.'
                                : 'متوسطك ${_percent(data.myAvgPercent)} من '
                                    '${data.myCompletionCount} حل، ومتوسط الفصل '
                                    '${_percent(data.avgPercent)}.',
                            style: QsType.body(t),
                          ),
                        ),
                      ],
                    ),
                  ),
              ],
            ],
    );
  }
}

class _ChartCard extends StatelessWidget {
  const _ChartCard({
    required this.title,
    required this.subtitle,
    required this.child,
  });

  final String title;
  final String subtitle;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    return QsCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(title, style: QsType.cardTitle(t)),
          const SizedBox(height: 2),
          Text(subtitle, style: QsType.micro(t)),
          const SizedBox(height: QsSpace.md),
          child,
        ],
      ),
    );
  }
}

/// Hand-painted letterpress bars: ink columns with a brass cap on the
/// tallest (or the last, for score bands), value stamped over each,
/// baseline rule under. No chart package, tokens only.
class _BarChart extends StatelessWidget {
  const _BarChart({
    required this.values,
    required this.labels,
    this.highlightLast = false,
  });

  final List<int> values;
  final List<String> labels;
  final bool highlightLast;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    if (values.isEmpty) return const SizedBox.shrink();
    return Semantics(
      label: [
        for (var i = 0; i < values.length; i++)
          '${i < labels.length ? labels[i] : ''}: ${values[i]}',
      ].join('، '),
      child: SizedBox(
        height: 150,
        child: CustomPaint(
          painter: _BarChartPainter(
            values: values,
            labels: labels,
            highlightLast: highlightLast,
            ink: t.ink,
            brass: t.brass,
            accent: t.accent,
            line: t.lineStrong,
            muted: t.inkSoft,
            textDirection: Directionality.of(context),
          ),
          size: Size.infinite,
        ),
      ),
    );
  }
}

class _BarChartPainter extends CustomPainter {
  const _BarChartPainter({
    required this.values,
    required this.labels,
    required this.highlightLast,
    required this.ink,
    required this.brass,
    required this.accent,
    required this.line,
    required this.muted,
    required this.textDirection,
  });

  final List<int> values;
  final List<String> labels;
  final bool highlightLast;
  final Color ink;
  final Color brass;
  final Color accent;
  final Color line;
  final Color muted;
  final TextDirection textDirection;

  @override
  void paint(Canvas canvas, Size size) {
    final maxValue = values.fold(0, math.max);
    const labelHeight = 22.0;
    const valueHeight = 20.0;
    final chartHeight = size.height - labelHeight - valueHeight;
    final baseline = valueHeight + chartHeight;
    final slot = size.width / values.length;
    final barWidth = math.min(38.0, slot * 0.58);
    final rtl = textDirection == TextDirection.rtl;
    final tallest = values.indexOf(maxValue);

    final baselinePaint = Paint()
      ..color = line
      ..strokeWidth = 1.4;
    canvas.drawLine(
        Offset(0, baseline), Offset(size.width, baseline), baselinePaint);

    for (var i = 0; i < values.length; i++) {
      final centerX = rtl ? size.width - slot * (i + 0.5) : slot * (i + 0.5);
      final fraction = maxValue == 0 ? 0.0 : values[i] / maxValue;
      final height = math.max(3.0, chartHeight * fraction);
      final highlighted = highlightLast ? i == values.length - 1 : i == tallest;
      final rect = RRect.fromRectAndCorners(
        Rect.fromLTWH(
            centerX - barWidth / 2, baseline - height, barWidth, height),
        topLeft: const Radius.circular(6),
        topRight: const Radius.circular(6),
      );
      canvas.drawRRect(
        rect.shift(const Offset(2, 2)),
        Paint()..color = ink.withValues(alpha: .18),
      );
      canvas.drawRRect(
        rect,
        Paint()..color = highlighted ? brass : ink.withValues(alpha: .82),
      );
      canvas.drawRRect(
        rect,
        Paint()
          ..color = highlighted ? accent : ink
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.2,
      );
      _drawText(
        canvas,
        '${values[i]}',
        Offset(centerX, baseline - height - valueHeight + 2),
        color: ink,
        fontSize: 13,
        bold: true,
      );
      if (i < labels.length) {
        _drawText(
          canvas,
          labels[i],
          Offset(centerX, baseline + 5),
          color: muted,
          fontSize: 11,
          bold: false,
        );
      }
    }
  }

  void _drawText(
    Canvas canvas,
    String text,
    Offset topCenter, {
    required Color color,
    required double fontSize,
    required bool bold,
  }) {
    final painter = TextPainter(
      text: TextSpan(
        text: text,
        style: TextStyle(
          color: color,
          fontSize: fontSize,
          fontWeight: bold ? FontWeight.w800 : FontWeight.w600,
          fontFamily: QsType.family,
        ),
      ),
      textDirection: textDirection,
      maxLines: 1,
    )..layout();
    painter.paint(
        canvas, Offset(topCenter.dx - painter.width / 2, topCenter.dy));
  }

  @override
  bool shouldRepaint(_BarChartPainter oldDelegate) =>
      oldDelegate.values != values ||
      oldDelegate.labels != labels ||
      oldDelegate.ink != ink ||
      oldDelegate.brass != brass;
}

// ---------------------------------------------------------------------------
// Lessons
// ---------------------------------------------------------------------------

class ClassroomLessonsTab extends StatefulWidget {
  const ClassroomLessonsTab({
    super.key,
    required this.repository,
    required this.workspace,
    required this.onNotice,
  });

  final QuizSpaceRepository repository;
  final ClassroomWorkspace workspace;
  final ClassroomTabNotice onNotice;

  @override
  State<ClassroomLessonsTab> createState() => _ClassroomLessonsTabState();
}

class _ClassroomLessonsTabState extends State<ClassroomLessonsTab> {
  List<ClassroomLesson>? _lessons;
  bool _loading = true;
  String? _error;
  bool _adding = false;
  final Set<String> _deleting = {};

  ClassroomSummary get _classroom => widget.workspace.classroom;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final lessons =
          await widget.repository.loadClassroomLessons(_classroom.id);
      if (!mounted) return;
      setState(() {
        _lessons = lessons;
        _error = null;
      });
    } catch (error) {
      if (mounted) {
        setState(() => _error =
            _errorText(error, 'تعذر تحميل حصص الفصل دلوقتي. جرّب تاني.'));
      }
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _add() async {
    if (!_classroom.isCreator || _adding) return;
    _adding = true;
    final ClassroomLesson? added;
    try {
      added = await _addShown();
    } finally {
      _adding = false;
    }
    if (added == null || !mounted) return;
    widget.onNotice('اتضافت الحصة «${added.title}».');
    await _load();
  }

  Future<ClassroomLesson?> _addShown() async {
    final added = await QsSheet.show<ClassroomLesson>(
      context,
      builder: (_) => _AddLessonSheet(
        repository: widget.repository,
        classId: _classroom.id,
      ),
    );
    return added;
  }

  Future<void> _open(ClassroomLesson lesson) async {
    // Count the opening like the web, best-effort beside the open.
    widget.repository.viewClassroomLesson(lesson.id).then((count) {
      if (!mounted) return;
      setState(() {
        _lessons = [
          for (final item in _lessons ?? const <ClassroomLesson>[])
            if (item.id == lesson.id) item.withViewCount(count) else item,
        ];
      });
    }).catchError((_) {});
    await _openExternal(
        context, lesson.openUrl, widget.onNotice, 'تعذر فتح الحصة دلوقتي.');
  }

  Future<void> _delete(ClassroomLesson lesson) async {
    if (!_classroom.isCreator || !_deleting.add(lesson.id)) return;
    try {
      await _deleteConfirmed(lesson);
    } finally {
      _deleting.remove(lesson.id);
    }
  }

  Future<void> _deleteConfirmed(ClassroomLesson lesson) async {
    final confirmed = await _confirm(
      context,
      title: 'حذف الحصة؟',
      body: 'هتتشال «${lesson.title}» من حصص الفصل لكل الطلاب.',
      action: 'حذف الحصة',
    );
    if (!confirmed || !mounted) return;
    try {
      await widget.repository.deleteClassroomLesson(lesson.id);
      if (!mounted) return;
      widget.onNotice('اتحذفت الحصة «${lesson.title}».');
      await _load();
    } catch (error) {
      if (mounted) {
        widget.onNotice(_errorText(error, 'تعذر حذف الحصة دلوقتي. جرّب تاني.'));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    final lessons = _lessons;
    final isCreator = _classroom.isCreator;
    return _TabFrame(
      loading: _loading,
      error: _error,
      onRetry: _load,
      children: lessons == null
          ? const []
          : [
              Text('الحصص المباشرة والفيديوهات', style: QsType.section(t)),
              const SizedBox(height: QsSpace.xs),
              Text(
                'شاهد حصصك مباشرة أو الفيديوهات المسجلة.',
                style: QsType.small(t),
              ),
              const SizedBox(height: QsSpace.md),
              if (isCreator) ...[
                QsPrimaryButton(
                  label: 'إضافة حصة',
                  icon: Icons.play_circle_rounded,
                  height: 50,
                  onPressed: _add,
                ),
                const SizedBox(height: QsSpace.md),
              ],
              if (lessons.isEmpty)
                QsEmptyState(
                  icon: Icons.play_circle_outlined,
                  title: 'لسه مفيش حصص',
                  body: isCreator
                      ? 'ضيف رابط حصة يوتيوب أو بث مباشر وهيظهر للطلاب هنا.'
                      : 'حصص المعلم هتظهر هنا أول ما تتنشر.',
                )
              else
                for (final lesson in lessons) ...[
                  _LessonCard(
                    lesson: lesson,
                    canDelete: isCreator,
                    onOpen: () => _open(lesson),
                    onDelete: () => _delete(lesson),
                  ),
                  const SizedBox(height: QsSpace.sm),
                ],
            ],
    );
  }
}

class _LessonCard extends StatelessWidget {
  const _LessonCard({
    required this.lesson,
    required this.canDelete,
    required this.onOpen,
    required this.onDelete,
  });

  final ClassroomLesson lesson;
  final bool canDelete;
  final VoidCallback onOpen;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    return QsCard(
      padding: EdgeInsets.zero,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Semantics(
            button: true,
            label: 'فتح حصة ${lesson.title}',
            child: InkWell(
              onTap: onOpen,
              child: Stack(
                children: [
                  ClipRRect(
                    borderRadius: const BorderRadius.vertical(
                        top: Radius.circular(QsRadius.card)),
                    child: AspectRatio(
                      aspectRatio: 16 / 8,
                      child: lesson.thumbnailUrl.isEmpty
                          ? Container(
                              color: t.paperDeep,
                              child: Icon(Icons.play_circle_rounded,
                                  size: 56, color: t.accent),
                            )
                          : Image(
                              image: ResizeImage(
                                  CachedPhoto(lesson.thumbnailUrl),
                                  width: (MediaQuery.sizeOf(context).width *
                                          MediaQuery.devicePixelRatioOf(
                                              context))
                                      .ceil()),
                              fit: BoxFit.cover,
                              errorBuilder: (_, __, ___) => Container(
                                color: t.paperDeep,
                                child: Icon(Icons.play_circle_rounded,
                                    size: 56, color: t.accent),
                              ),
                            ),
                    ),
                  ),
                  PositionedDirectional(
                    top: QsSpace.sm,
                    start: QsSpace.sm,
                    child: QsPill(
                      label: lesson.isLive ? 'بث مباشر' : 'مسجلة',
                      icon: lesson.isLive
                          ? Icons.sensors_rounded
                          : Icons.play_arrow_rounded,
                      tone:
                          lesson.isLive ? QsPillTone.brick : QsPillTone.neutral,
                    ),
                  ),
                  Positioned.fill(
                    child: Center(
                      child: Container(
                        width: 58,
                        height: 58,
                        decoration: BoxDecoration(
                          color: t.primaryFill.withValues(alpha: .92),
                          shape: BoxShape.circle,
                          border: Border.all(color: t.brass, width: 1.6),
                          boxShadow: t.hardShadow(dx: 2, dy: 2),
                        ),
                        child: Icon(Icons.play_arrow_rounded,
                            size: 32, color: t.onPrimary),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.all(QsSpace.md),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(lesson.title,
                          style: QsType.cardTitle(t),
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis),
                      if (lesson.description.isNotEmpty)
                        Text(lesson.description,
                            style: QsType.small(t),
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis),
                      const SizedBox(height: 2),
                      Text(
                        '${lesson.creatorName} · ${lesson.viewCount} مشاهدة · '
                        '${parityDateLabel(lesson.createdAt)}',
                        style: QsType.micro(t),
                      ),
                    ],
                  ),
                ),
                if (canDelete)
                  IconButton(
                    tooltip: 'حذف الحصة',
                    onPressed: onDelete,
                    icon: Icon(Icons.delete_outline_rounded, color: t.brick),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _AddLessonSheet extends StatefulWidget {
  const _AddLessonSheet({required this.repository, required this.classId});

  final QuizSpaceRepository repository;
  final String classId;

  @override
  State<_AddLessonSheet> createState() => _AddLessonSheetState();
}

class _AddLessonSheetState extends State<_AddLessonSheet> {
  final _url = TextEditingController();
  final _title = TextEditingController();
  final _description = TextEditingController();
  bool _isLive = false;
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _url.dispose();
    _title.dispose();
    _description.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_busy) return;
    final url = _url.text.trim();
    final title = _title.text.trim();
    if (url.isEmpty || title.isEmpty) {
      setState(() => _error = 'أدخل الرابط والعنوان.');
      return;
    }
    final youtube = RegExp(
          r'(?:youtube\.com/(?:watch\?v=|embed/|shorts/|live/)|youtu\.be/)([A-Za-z0-9_-]{11})',
        ).hasMatch(url) ||
        RegExp(r'^[A-Za-z0-9_-]{11}$').hasMatch(url);
    if (!youtube && !RegExp(r'^https?://\S+$').hasMatch(url)) {
      setState(() => _error = 'رابط الفيديو غير صالح.');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final added = await widget.repository.addClassroomLesson(
        widget.classId,
        title: title,
        videoUrl: url,
        description: _description.text,
        isLive: _isLive,
      );
      if (mounted) Navigator.of(context).pop(added);
    } catch (error) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = _errorText(error, 'تعذر إضافة الحصة دلوقتي. جرّب تاني.');
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    return QsSheetSurface(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('إضافة حصة', style: QsType.title(t)),
          const SizedBox(height: QsSpace.md),
          _SheetField(
            controller: _url,
            label: 'رابط يوتيوب أو البث المباشر',
            hint: 'https://www.youtube.com/watch?v=…',
            keyboardType: TextInputType.url,
            autofocus: true,
          ),
          const SizedBox(height: QsSpace.md),
          _SheetField(
            controller: _title,
            label: 'عنوان الحصة',
            hint: 'مثال: حصة 1 - الكسور',
            maxLength: 200,
          ),
          const SizedBox(height: QsSpace.md),
          _SheetField(
            controller: _description,
            label: 'وصف اختياري',
            minLines: 2,
            maxLines: 3,
            maxLength: 1000,
          ),
          const SizedBox(height: QsSpace.sm),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: Text('بث مباشر', style: QsType.body(t)),
            value: _isLive,
            onChanged:
                _busy ? null : (value) => setState(() => _isLive = value),
          ),
          _SheetError(_error),
          const SizedBox(height: QsSpace.md),
          QsPrimaryButton(
            label: 'حفظ الحصة',
            icon: Icons.play_circle_rounded,
            busy: _busy,
            onPressed: _busy ? null : _submit,
          ),
        ],
      ),
    );
  }
}
