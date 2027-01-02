import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../data/quizspace_repository.dart';
import '../design/qs_motion.dart';
import '../design/qs_tokens.dart';
import '../design/qs_widgets.dart';
import '../models/admin_models.dart';
import 'admin_widgets.dart';

/// Essay grading queue: pending attempts, each opened to its essay
/// questions with the student's words, the model answer when the
/// server holds one, and an AI verdict only when one was stored.
/// The grade is the final total, awarded through the server wrapper
/// exactly as the web review modal awards it.
class AdminEssayQueueScreen extends StatefulWidget {
  const AdminEssayQueueScreen({super.key, required this.repository});

  final QuizSpaceRepository repository;

  @override
  State<AdminEssayQueueScreen> createState() => _AdminEssayQueueScreenState();
}

class _AdminEssayQueueScreenState extends State<AdminEssayQueueScreen> {
  List<AdminEssayAttempt> _attempts = const [];
  bool _loading = true;
  String? _error;

  /// A refresh failed over rows from the last good read: they stay for
  /// context, locked (see AdminStaleBanner).
  bool _stale = false;

  /// A detail route is already opening/open: a double tap used to
  /// stack two detail screens for the same attempt, each able to
  /// submit a grade.
  bool _opening = false;
  int _loadGeneration = 0;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final generation = ++_loadGeneration;
    final uid = widget.repository.currentUser?.uid ?? '';
    bool current() =>
        mounted &&
        generation == _loadGeneration &&
        (widget.repository.currentUser?.uid ?? '') == uid;
    if (_attempts.isEmpty) {
      setState(() {
        _loading = true;
        _error = null;
      });
    }
    try {
      final attempts = await widget.repository.loadAdminEssayQueue();
      if (current()) {
        setState(() {
          // Empty/duplicated completion ids cannot be graded safely.
          // Guest and registered completions live in different tables,
          // so the same id in both is two attempts, not a duplicate.
          final seen = <String>{};
          _attempts = attempts
              .where((row) =>
                  row.completionId.trim().isNotEmpty &&
                  seen.add(adminEssayAttemptKey(row.completionId, row.isGuest)))
              .toList(growable: false);
          _error = null;
          _stale = false;
        });
      }
    } catch (error) {
      if (current()) {
        setState(() {
          _error = adminErrorText(error,
              'تعذر تحميل قائمة التصحيح. اسحب لتحت أو اضغط إعادة المحاولة.');
          _stale = _attempts.isNotEmpty;
        });
      }
    } finally {
      if (current()) setState(() => _loading = false);
    }
  }

  Future<void> _open(AdminEssayAttempt attempt) async {
    if (_opening || _stale || attempt.completionId.trim().isEmpty) return;
    final uid = widget.repository.currentUser?.uid ?? '';
    setState(() => _opening = true);
    try {
      final graded = await Navigator.of(context).push<bool>(QsRoute<bool>(
        builder: (_) => AdminEssayDetailScreen(
            repository: widget.repository, attempt: attempt),
      ));
      // Account switched while grading: do not apply the result or
      // reload the queue under the new account from this screen.
      if (!mounted || (widget.repository.currentUser?.uid ?? '') != uid) {
        return;
      }
      if (graded == true) {
        // Only the graded row leaves: a guest attempt sharing the id
        // is a different student still waiting.
        setState(() => _attempts = _attempts
            .where((row) =>
                adminEssayAttemptKey(row.completionId, row.isGuest) !=
                adminEssayAttemptKey(attempt.completionId, attempt.isGuest))
            .toList(growable: false));
      }
      await _load();
    } finally {
      if (mounted) setState(() => _opening = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return AdminAccessGuard(
        repository: widget.repository, child: _buildQueue(context));
  }

  Widget _buildQueue(BuildContext context) {
    final t = context.qs;
    return AdminQueueScaffold(
      title: 'تصحيح المقالي',
      onRefresh: _load,
      child: _loading && _attempts.isEmpty
          ? const AdminQueueSkeleton(label: 'نجيب المحاولات المعلّقة…')
          : _error != null && _attempts.isEmpty
              ? Padding(
                  padding: const EdgeInsets.all(QsSpace.page),
                  child: QsErrorState(
                    title: 'قائمة التصحيح ما اتفتحتش',
                    body: _error!,
                    onRetry: _load,
                  ),
                )
              : RefreshIndicator(
                  color: t.accent,
                  backgroundColor: t.paperRaised,
                  onRefresh: _load,
                  child: ListView(
                    physics: const AlwaysScrollableScrollPhysics(),
                    padding: const EdgeInsetsDirectional.fromSTEB(
                        QsSpace.page, QsSpace.lg, QsSpace.page, 32),
                    children: [
                      QsRise(
                        index: 0,
                        child: AdminQueueHeader(
                          title: 'إجابات مستنية تصحيح',
                          body:
                              'محاولات فيها أسئلة مقالية لسه من غير درجة نهائية. افتح أي محاولة، اقرأ إجابة الطالب، وارصد الدرجة الكلية — الخادم يرفض رصدها مرتين.',
                          count: _attempts.length,
                        ),
                      ),
                      if (_stale) ...[
                        const SizedBox(height: QsSpace.md),
                        AdminStaleBanner(onRetry: _load),
                      ],
                      const SizedBox(height: QsSpace.md),
                      if (_attempts.isEmpty)
                        const QsRise(
                          index: 1,
                          child: QsEmptyState(
                            icon: Icons.task_alt_rounded,
                            title: 'كل المقالي اتصحح',
                            body:
                                'مفيش إجابات مقالية معلّقة دلوقتي. أول ما طالب يسلّم محاولة فيها سؤال مقالي يدوي هتظهر هنا.',
                          ),
                        )
                      else
                        for (var i = 0; i < _attempts.length; i++) ...[
                          QsRise(
                            index: i + 1,
                            child: _AttemptCard(
                              attempt: _attempts[i],
                              onTap: _stale ? null : () => _open(_attempts[i]),
                            ),
                          ),
                          if (i < _attempts.length - 1)
                            const SizedBox(height: QsSpace.sm),
                        ],
                    ],
                  ),
                ),
    );
  }
}

class _AttemptCard extends StatelessWidget {
  const _AttemptCard({required this.attempt, required this.onTap});

  final AdminEssayAttempt attempt;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    return QsCard(
      onTap: onTap,
      semanticLabel:
          'افتح محاولة ${adminEssayTakerLabel(attempt.takerName)} في ${adminEssayQuizTitleLabel(attempt.quizTitle)} للتصحيح',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              const QsIconTile(icon: Icons.rate_review_rounded, size: 40),
              const SizedBox(width: QsSpace.sm),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(adminEssayTakerLabel(attempt.takerName),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: QsType.cardTitle(t)),
                    Text(
                      adminEssayQuizTitleLabel(attempt.quizTitle),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: QsType.micro(t),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: QsSpace.sm),
              Icon(Icons.arrow_forward_rounded, size: 18, color: t.accent),
            ],
          ),
          const SizedBox(height: QsSpace.sm),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              QsPill(
                  label:
                      'الموضوعي ${adminEssayScoreLabel(attempt.score, attempt.totalQuestions)}',
                  tone: QsPillTone.neutral),
              QsPill(
                  label: adminEssayCountLabel(attempt.essayCount),
                  tone: QsPillTone.brass),
              if (attempt.isGuest)
                const QsPill(label: 'زائر', tone: QsPillTone.ink),
              if (attempt.attemptNumber != null && attempt.attemptNumber! > 0)
                QsPill(
                    label: 'المحاولة ${attempt.attemptNumber}',
                    tone: QsPillTone.neutral),
              if (adminRelativeTime(attempt.createdAt).isNotEmpty)
                QsPill(
                    label: adminRelativeTime(attempt.createdAt),
                    tone: QsPillTone.neutral),
            ],
          ),
        ],
      ),
    );
  }
}

/// One attempt opened: questions, answers, model answer, AI verdict
/// when stored, then the grade + feedback form.
class AdminEssayDetailScreen extends StatefulWidget {
  const AdminEssayDetailScreen({
    super.key,
    required this.repository,
    required this.attempt,
  });

  final QuizSpaceRepository repository;
  final AdminEssayAttempt attempt;

  @override
  State<AdminEssayDetailScreen> createState() => _AdminEssayDetailScreenState();
}

class _AdminEssayDetailScreenState extends State<AdminEssayDetailScreen> {
  final TextEditingController _scoreController = TextEditingController();
  final TextEditingController _feedbackController = TextEditingController();
  AdminEssayDetail? _detail;
  bool _loading = true;
  bool _submitting = false;
  String? _error;

  /// A refresh failed over the loaded attempt: the student's words stay
  /// readable, the grade form locks (see AdminStaleBanner).
  bool _stale = false;
  String? _scoreError;

  /// Confirm sheet up, claimed before it: _submitting alone claimed
  /// only after the sheet, so stacked confirms could grade twice.
  bool _confirming = false;
  int _loadGeneration = 0;

  /// The score field was seeded from the server once; a later
  /// refresh must not wipe a grade the admin already typed.
  bool _scoreSeeded = false;

  @override
  void initState() {
    super.initState();
    _scoreController.text = '${widget.attempt.score}';
    _load();
  }

  @override
  void dispose() {
    _scoreController.dispose();
    _feedbackController.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final generation = ++_loadGeneration;
    final uid = widget.repository.currentUser?.uid ?? '';
    bool current() =>
        mounted &&
        generation == _loadGeneration &&
        (widget.repository.currentUser?.uid ?? '') == uid;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final detail = await widget.repository.loadAdminEssayDetail(
          widget.attempt.completionId, widget.attempt.isGuest);
      // A detail naming another attempt (or the other guest/registered
      // table) must never render or be graded from this screen: the
      // admin would award a total to a student they never opened.
      if (!adminEssayDetailMatches(
        openedCompletionId: widget.attempt.completionId,
        openedIsGuest: widget.attempt.isGuest,
        detailCompletionId: detail.attempt.completionId,
        detailIsGuest: detail.attempt.isGuest,
      )) {
        throw const MobileSessionException(
            'بيانات المحاولة اللي وصلت مش مطابقة للمحاولة المفتوحة، فوقفنا قبل أي رصد. ارجع وحاول تاني.');
      }
      if (current()) {
        setState(() {
          _detail = detail;
          _stale = false;
          if (!_scoreSeeded) {
            _scoreSeeded = true;
            _scoreController.text =
                '${adminEssayClampedScore(detail.attempt.score, detail.attempt.totalQuestions)}';
          }
          if (_feedbackController.text.isEmpty) {
            _feedbackController.text = detail.creatorFeedback;
          }
        });
      }
    } catch (error) {
      if (current()) {
        setState(() {
          _error =
              adminErrorText(error, 'تعذر فتح المحاولة دي. ارجع وحاول تاني.');
          _stale = _detail != null;
        });
      }
    } finally {
      if (current()) setState(() => _loading = false);
    }
  }

  Future<void> _submit() async {
    final detail = _detail;
    // _loading: a refresh in flight may be about to reveal this
    // attempt already graded or changed; grading against the copy
    // it is replacing is how a stale total gets awarded.
    if (detail == null || _submitting || _confirming || _stale || _loading) {
      return;
    }
    if (!detail.isPending || detail.attempt.completionId.trim().isEmpty) {
      return;
    }
    // No visible essay questions means nothing was read: awarding a
    // final total blind is never the right tap.
    if (detail.questions.isEmpty) return;
    final total = detail.attempt.totalQuestions;
    final error = adminEssayGradeError(_scoreController.text, total);
    if (error != null) {
      setState(() => _scoreError = error);
      return;
    }
    final awarded = adminEssayParseGrade(_scoreController.text)!;
    // Captured with the grade, before the sheet: a refresh landing
    // while the confirm is up must not swap the feedback submitted.
    final feedback = _feedbackController.text.trim();
    final uid = widget.repository.currentUser?.uid ?? '';
    setState(() {
      _scoreError = null;
      _confirming = true;
    });
    try {
      final confirmed = await showAdminConfirm(
        context,
        title: 'رصد الدرجة النهائية؟',
        body:
            'درجة ${adminEssayTakerLabel(detail.attempt.takerName)} في «${adminEssayQuizTitleLabel(detail.attempt.quizTitle)}» هتبقى $awarded من $total، وهيوصله إشعار بالنتيجة. الرصد ده نهائي ومش هيتكرر.',
        confirmLabel: 'ارصد الدرجة',
        icon: Icons.rate_review_rounded,
      );
      // Re-check after the sheet: a refresh may have marked the
      // attempt graded/stale, changed its total (the confirmed
      // «$awarded من $total» would no longer be what was agreed),
      // emptied its questions, or the account may have switched,
      // while the confirm was up.
      if (!confirmed || !mounted) return;
      final fresh = _detail;
      if (_stale ||
          _loading ||
          fresh == null ||
          !fresh.isPending ||
          fresh.questions.isEmpty ||
          fresh.attempt.totalQuestions != total ||
          !adminEssayDetailMatches(
            openedCompletionId: detail.attempt.completionId,
            openedIsGuest: detail.attempt.isGuest,
            detailCompletionId: fresh.attempt.completionId,
            detailIsGuest: fresh.attempt.isGuest,
          ) ||
          (widget.repository.currentUser?.uid ?? '') != uid) {
        adminSnack(context,
            'بيانات المحاولة اتحدّثت أثناء التأكيد، فما رصدناش حاجة. راجعها وارصد من جديد.');
        return;
      }
      setState(() => _submitting = true);
      await widget.repository.gradeAdminEssay(
        completionId: detail.attempt.completionId,
        isGuest: detail.attempt.isGuest,
        awardedScore: awarded,
        feedback: feedback,
      );
      if (!mounted) return;
      adminSnack(context, 'اتصححت المحاولة واترصدت الدرجة $awarded من $total.');
      Navigator.of(context).pop(true);
    } catch (error) {
      if (mounted) {
        adminSnack(context,
            adminErrorText(error, 'تعذر رصد الدرجة دلوقتي. جرّب تاني.'));
      }
    } finally {
      if (mounted) {
        setState(() {
          _submitting = false;
          _confirming = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return AdminAccessGuard(
        repository: widget.repository, child: _buildDetail(context));
  }

  Widget _buildDetail(BuildContext context) {
    final t = context.qs;
    final detail = _detail;
    return AdminQueueScaffold(
      title: 'تصحيح محاولة',
      onRefresh: _loading ? null : _load,
      child: _loading && detail == null
          ? const AdminQueueSkeleton(label: 'نفتح المحاولة…')
          : detail == null
              ? Padding(
                  padding: const EdgeInsets.all(QsSpace.page),
                  child: QsErrorState(
                    title: 'المحاولة ما اتفتحتش',
                    body: _error ?? 'تعذر فتح المحاولة دي. ارجع وحاول تاني.',
                    onRetry: _load,
                  ),
                )
              : ListView(
                  padding: const EdgeInsetsDirectional.fromSTEB(
                      QsSpace.page, QsSpace.lg, QsSpace.page, 32),
                  children: [
                    QsRise(
                      index: 0,
                      child: AdminQueueHeader(
                        title: adminEssayTakerLabel(detail.attempt.takerName),
                        body:
                            '${adminEssayQuizTitleLabel(detail.attempt.quizTitle)} — إجابات مقالية مستنية درجة نهائية، والدرجة الموضوعية الحالية مكتوبة في نموذج الرصد تحت.',
                      ),
                    ),
                    if (_stale) ...[
                      const SizedBox(height: QsSpace.md),
                      AdminStaleBanner(onRetry: _load),
                    ],
                    const SizedBox(height: QsSpace.md),
                    if (!detail.isPending) ...[
                      QsCard(
                        borderColor: t.success,
                        child: Row(
                          children: [
                            QsIconTile(
                                icon: Icons.task_alt_rounded,
                                tone: t.success,
                                size: 40),
                            const SizedBox(width: QsSpace.sm),
                            Expanded(
                              child: Text(
                                'المحاولة دي اتراجعت خلاص، فمفيش رصد جديد هنا.',
                                style: QsType.small(t).copyWith(height: 1.5),
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: QsSpace.md),
                    ],
                    if (detail.questions.isEmpty)
                      const QsEmptyState(
                        icon: Icons.help_outline_rounded,
                        title: 'مفيش أسئلة مقالية في المحاولة دي',
                        body:
                            'الاختبار ده مفيهوش أسئلة مقالية ظاهرة. لو المحاولة لسه معلّقة، راجعها من الموقع.',
                      )
                    else
                      for (var i = 0; i < detail.questions.length; i++) ...[
                        QsRise(
                          index: i + 1,
                          child: _EssayQuestionCard(
                              order: i + 1, question: detail.questions[i]),
                        ),
                        const SizedBox(height: QsSpace.sm),
                      ],
                    if (detail.isPending) ...[
                      const SizedBox(height: QsSpace.sm),
                      QsRise(
                        index: detail.questions.length + 1,
                        child: _GradeForm(
                          total: detail.attempt.totalQuestions,
                          scoreController: _scoreController,
                          feedbackController: _feedbackController,
                          scoreError: _scoreError,
                          submitting: _submitting || _confirming || _loading,
                          locked: _stale ||
                              detail.attempt.totalQuestions <= 0 ||
                              detail.questions.isEmpty,
                          lockedReason: adminEssayGradeLockReason(
                            total: detail.attempt.totalQuestions,
                            questionCount: detail.questions.length,
                          ),
                          onSubmit: _submit,
                        ),
                      ),
                    ],
                  ],
                ),
    );
  }
}

class _EssayQuestionCard extends StatelessWidget {
  const _EssayQuestionCard({required this.order, required this.question});

  final int order;
  final AdminEssayQuestion question;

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
              QsIconTile(icon: Icons.help_outline_rounded, size: 34),
              const SizedBox(width: QsSpace.sm),
              Expanded(
                child: Text(
                  'السؤال المقالي $order: ${question.text}',
                  style: QsType.body(t)
                      .copyWith(fontWeight: FontWeight.w800, height: 1.55),
                ),
              ),
            ],
          ),
          const SizedBox(height: QsSpace.md),
          Text('إجابة الطالب',
              style: QsType.micro(t).copyWith(fontWeight: FontWeight.w900)),
          const SizedBox(height: 4),
          Container(
            padding: const EdgeInsets.all(QsSpace.md),
            decoration: BoxDecoration(
              color: t.paperDeep,
              borderRadius: BorderRadius.circular(QsRadius.tile),
              border: Border.all(color: t.line),
            ),
            child: Text(
              question.studentAnswer.trim().isEmpty
                  ? 'الطالب ما كتبش إجابة على السؤال ده.'
                  : question.studentAnswer,
              style: QsType.body(t).copyWith(height: 1.65),
            ),
          ),
          if (question.hasAiVerdict) ...[
            const SizedBox(height: QsSpace.md),
            Row(
              children: [
                Icon(Icons.smart_toy_outlined, size: 18, color: t.accent),
                const SizedBox(width: 6),
                Text('حكم الذكاء الاصطناعي المسجل',
                    style:
                        QsType.micro(t).copyWith(fontWeight: FontWeight.w900)),
                const SizedBox(width: QsSpace.sm),
                if (question.aiCorrect != null)
                  QsPill(
                    label: question.aiCorrect! ? 'اعتبرها صح' : 'اعتبرها غلط',
                    tone: question.aiCorrect!
                        ? QsPillTone.brass
                        : QsPillTone.brick,
                  ),
              ],
            ),
            if ((question.aiFeedback ?? '').isNotEmpty) ...[
              const SizedBox(height: 4),
              Text(question.aiFeedback!,
                  style: QsType.small(t).copyWith(height: 1.55)),
            ],
          ],
          if (question.modelAnswer != null) ...[
            const SizedBox(height: QsSpace.md),
            _ModelAnswer(text: question.modelAnswer!),
          ],
        ],
      ),
    );
  }
}

/// The model answer stays folded until asked for, like the web's
/// details element — the student's words get read first.
class _ModelAnswer extends StatefulWidget {
  const _ModelAnswer({required this.text});

  final String text;

  @override
  State<_ModelAnswer> createState() => _ModelAnswerState();
}

class _ModelAnswerState extends State<_ModelAnswer> {
  bool _open = false;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        QsPressable(
          borderRadius: QsRadius.tile,
          onTap: () => setState(() => _open = !_open),
          semanticLabel: _open
              ? 'اخفي الإجابة النموذجية'
              : 'اعرض الإجابة النموذجية الاسترشادية',
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 44),
            child: Row(
              children: [
                Icon(Icons.menu_book_rounded, size: 18, color: t.success),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    _open
                        ? 'اخفي الإجابة النموذجية'
                        : 'اعرض الإجابة النموذجية الاسترشادية',
                    style: QsType.small(t).copyWith(
                        color: t.success, fontWeight: FontWeight.w800),
                  ),
                ),
                Icon(
                    _open
                        ? Icons.expand_less_rounded
                        : Icons.expand_more_rounded,
                    size: 20,
                    color: t.success),
              ],
            ),
          ),
        ),
        if (_open)
          Container(
            padding: const EdgeInsets.all(QsSpace.md),
            decoration: BoxDecoration(
              color: t.success.withValues(alpha: t.isDark ? .14 : .08),
              borderRadius: BorderRadius.circular(QsRadius.tile),
              border: Border.all(color: t.success.withValues(alpha: .35)),
            ),
            child:
                Text(widget.text, style: QsType.body(t).copyWith(height: 1.65)),
          ),
      ],
    );
  }
}

class _GradeForm extends StatelessWidget {
  const _GradeForm({
    required this.total,
    required this.scoreController,
    required this.feedbackController,
    required this.scoreError,
    required this.submitting,
    this.locked = false,
    this.lockedReason,
    required this.onSubmit,
  });

  final int total;
  final TextEditingController scoreController;
  final TextEditingController feedbackController;
  final String? scoreError;
  final bool submitting;

  /// Stale detail (refresh failed): the form locks without pretending
  /// a submission is in flight.
  final bool locked;

  /// Why the form is locked for a malformed attempt (no total, no
  /// visible questions), shown in place of a silently dead button.
  /// Null when the lock is the stale banner's, which already explains.
  final String? lockedReason;
  final VoidCallback onSubmit;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    return QsCard(
      borderColor: t.brass,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              const QsIconTile(icon: Icons.star_rounded, size: 40),
              const SizedBox(width: QsSpace.sm),
              Expanded(
                child:
                    Text('الدرجة النهائية الكلية', style: QsType.cardTitle(t)),
              ),
            ],
          ),
          const SizedBox(height: QsSpace.sm),
          Text(
            'الدرجة دي بتحل محل الدرجة الموضوعية كلها، زي الموقع بالظبط. زوّد عليها نصيب المقالي اللي يستحقه الطالب.',
            style: QsType.small(t).copyWith(height: 1.5),
          ),
          const SizedBox(height: QsSpace.md),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox(
                width: 110,
                child: TextField(
                  controller: scoreController,
                  enabled: !locked,
                  keyboardType: TextInputType.number,
                  // Arabic-Indic digits too: an Arabic keyboard's
                  // ٠١٢ used to be swallowed whole by digitsOnly.
                  inputFormatters: [
                    FilteringTextInputFormatter.allow(RegExp(r'[0-9٠-٩۰-۹]')),
                  ],
                  textAlign: TextAlign.center,
                  style: QsType.metric(t).copyWith(fontSize: 22),
                  decoration: adminFieldDecoration(t,
                      label: 'الدرجة', error: scoreError),
                ),
              ),
              const SizedBox(width: QsSpace.sm),
              Padding(
                padding: const EdgeInsets.only(top: 14),
                child: Text('من $total درجة', style: QsType.body(t)),
              ),
            ],
          ),
          const SizedBox(height: QsSpace.md),
          TextField(
            controller: feedbackController,
            enabled: !locked,
            maxLines: 3,
            minLines: 2,
            maxLength: 2000,
            style: QsType.body(t).copyWith(height: 1.55),
            decoration: adminFieldDecoration(t,
                label: 'ملاحظة للطالب (اختياري)',
                hint: 'إيه اللي كان ناقص، وإيه اللي اتعمل صح؟'),
          ),
          if (locked && lockedReason != null) ...[
            const SizedBox(height: QsSpace.md),
            Text(lockedReason!,
                style: QsType.small(t).copyWith(color: t.brick, height: 1.5)),
          ],
          const SizedBox(height: QsSpace.md),
          QsPrimaryButton(
            label: 'اعتمد الدرجة',
            icon: Icons.rate_review_rounded,
            busy: submitting,
            onPressed: submitting || locked ? null : onSubmit,
          ),
        ],
      ),
    );
  }
}

/// Objective score clamped into its own total for display/seeding;
/// malformed payloads carried negative or over-total scores.
int adminEssayClampedScore(int score, int total) =>
    total <= 0 ? 0 : score.clamp(0, total);

String adminEssayScoreLabel(int score, int total) => total <= 0
    ? 'غير مسجلة'
    : '${adminEssayClampedScore(score, total)} من $total';

String adminEssayCountLabel(int count) => count == 1
    ? 'سؤال مقالي واحد'
    : count > 1
        ? '$count أسئلة مقالية'
        : 'أسئلة مقالية';

/// Identity of one queue row. Guest and registered completions are
/// separate tables, so the guest flag is part of the identity: the
/// same completion id in both is two different students.
String adminEssayAttemptKey(String completionId, bool isGuest) =>
    '${isGuest ? 'guest' : 'member'}:${completionId.trim()}';

/// Whether a loaded detail is the attempt that was opened. Anything
/// else — another id, or the same id from the other table — must not
/// render or be graded from the opened attempt's screen.
bool adminEssayDetailMatches({
  required String openedCompletionId,
  required bool openedIsGuest,
  required String detailCompletionId,
  required bool detailIsGuest,
}) =>
    openedCompletionId.trim().isNotEmpty &&
    openedCompletionId.trim() == detailCompletionId.trim() &&
    openedIsGuest == detailIsGuest;

/// Display name for a malformed row that arrived nameless.
String adminEssayTakerLabel(String takerName) =>
    takerName.trim().isEmpty ? 'طالب' : takerName.trim();

/// Display title for a malformed row that arrived titleless.
String adminEssayQuizTitleLabel(String quizTitle) =>
    quizTitle.trim().isEmpty ? 'اختبار من غير اسم' : quizTitle.trim();

/// Why the grade form locks for a malformed pending attempt, or null
/// when it may be used. No visible questions means the admin read
/// nothing, so a final total would be awarded blind.
String? adminEssayGradeLockReason({
  required int total,
  required int questionCount,
}) {
  if (questionCount <= 0) {
    return 'مفيش أسئلة مقالية ظاهرة في المحاولة دي، فالرصد مقفول هنا علشان ما ترصدش درجة من غير ما تقرأ إجابة. راجعها من الموقع.';
  }
  if (total <= 0) {
    return 'إجمالي درجات المحاولة مش مسجل، فمش هنقدر نرصد درجة من هنا. راجعها من الموقع.';
  }
  return null;
}

/// The grade as typed, accepting Arabic-Indic (٠١٢) and Eastern
/// Arabic (۰۱۲) digits beside Latin ones. Null when not a number.
int? adminEssayParseGrade(String text) {
  final normalized = text.trim().replaceAllMapped(
    RegExp(r'[٠-٩۰-۹]'),
    (match) {
      final code = match.group(0)!.codeUnitAt(0);
      final digit = code >= 0x06F0 ? code - 0x06F0 : code - 0x0660;
      return '$digit';
    },
  );
  return int.tryParse(normalized);
}

/// Arabic validation error for the grade field, or null when valid.
/// A non-positive total is a malformed attempt, not a 0/0 grade.
String? adminEssayGradeError(String text, int total) {
  if (total <= 0) {
    return 'إجمالي درجات المحاولة مش مسجل، فمش هنقدر نرصد درجة من هنا. راجعها من الموقع.';
  }
  final awarded = adminEssayParseGrade(text);
  if (awarded == null || awarded < 0 || awarded > total) {
    return 'الدرجة لازم تكون رقمًا من 0 إلى $total.';
  }
  return null;
}
