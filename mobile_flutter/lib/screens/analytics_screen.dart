// «التحليلات» — the numbers behind the profile, drawn on the paper/ink/
// brass family. The charts are hand-painted CustomPainters (no chart
// package): an accuracy trend over the latest attempts and the spread of
// scores, both reading the saved completions the account already loads.
//
// Completions arrive newest-first (the list below reads «أحدث محاولة»
// first), so the trend reverses its slice to run oldest → newest; in RTL
// that is right → left, the direction the eye already travels.
import 'dart:math' as math;

import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/material.dart';

import '../data/quizspace_repository.dart';
import '../design/qs_motion.dart';
import '../design/qs_plural.dart';
import '../design/qs_tokens.dart';
import '../design/qs_widgets.dart';
import '../models/parity_depth3_models.dart';
import '../models/profile_models.dart';

/// Percent of one attempt, 0 when it somehow has no questions.
/// Clamped: a stored score above its question count (a re-graded or
/// partially migrated row) must never print over 100%.
int analyticsPercent(CompletionModel item) => item.totalQuestions > 0
    ? (item.score / item.totalQuestions * 100).round().clamp(0, 100)
    : 0;

/// The trend line's points: the latest [count] attempts, oldest first.
List<int> analyticsTrendPercents(List<CompletionModel> completions,
    {int count = 12}) {
  final latest = completions.take(count).toList().reversed;
  return [for (final item in latest) analyticsPercent(item)];
}

/// «محاولة» counted the Arabic way for [count] (never negative).
String analyticsAttemptsLabel(int count) {
  final n = count < 0 ? 0 : count;
  return '$n ${arabicCount(n, one: 'محاولة', two: 'محاولتان', few: 'محاولات', many: 'محاولة')}';
}

/// «طالب» counted the Arabic way for [count] (never negative).
String analyticsStudentsLabel(int count) {
  final n = count < 0 ? 0 : count;
  return '$n ${arabicCount(n, one: 'طالب', two: 'طالبان', few: 'طلاب', many: 'طالب')}';
}

/// «سؤال» counted the Arabic way for [count] (never negative).
String analyticsQuestionsLabel(int count) {
  final n = count < 0 ? 0 : count;
  return '$n ${arabicCount(n, one: 'سؤال', two: 'سؤالان', few: 'أسئلة', many: 'سؤالًا')}';
}

/// A score as it may honestly print: the correct count never exceeds
/// its question count and neither side is negative, so «15 / 10» and
/// «-2 / 10» from a malformed row read as the attempt they clamp to.
String analyticsScoreLabel(int score, int totalQuestions) {
  final total = totalQuestions < 0 ? 0 : totalQuestions;
  final correct = score < 0 ? 0 : (score > total ? total : score);
  return '$correct / $total';
}

/// The stat-tile totals, normalised per attempt the same way
/// [analyticsPercent] clamps, so the printed correct/question counts
/// always produce the printed overall percent.
({int correct, int questions, int percent}) analyticsTotals(
    List<CompletionModel> completions) {
  var correct = 0;
  var questions = 0;
  for (final item in completions) {
    if (item.totalQuestions <= 0) continue;
    questions += item.totalQuestions;
    correct += item.score < 0
        ? 0
        : (item.score > item.totalQuestions ? item.totalQuestions : item.score);
  }
  return (
    correct: correct,
    questions: questions,
    percent:
        questions > 0 ? (correct / questions * 100).round().clamp(0, 100) : 0,
  );
}

/// A stored instant as a local calendar day. Server stamps arrive in
/// UTC; printing the UTC day put late-evening attempts on yesterday.
String analyticsDateLabel(DateTime? date) {
  if (date == null) return 'محاولة محفوظة';
  final local = date.toLocal();
  return qsIsolate('${local.day}/${local.month}/${local.year}');
}

/// The teacher picker with duplicate quiz ids folded to their first
/// row: the same quiz twice read as two quizzes and both chips
/// selected together.
List<TeacherQuiz> analyticsTeacherQuizzesDeduped(List<TeacherQuiz> quizzes) {
  final seen = <String>{};
  return [
    for (final quiz in quizzes)
      if (quiz.id.isEmpty || seen.add(quiz.id)) quiz,
  ];
}

/// Category rows merged by name: a duplicated category printed twice
/// with two accuracies; merged, attempts/questions add up and the
/// accuracy is weighted by the questions behind each copy.
List<AnalyticsCategory> analyticsCategoriesMerged(
    List<AnalyticsCategory> categories) {
  final order = <String>[];
  final merged = <String, AnalyticsCategory>{};
  final weight = <String, int>{};
  for (final row in categories) {
    final name = row.category.trim().isEmpty ? 'عام' : row.category.trim();
    final attempts = row.attempts < 0 ? 0 : row.attempts;
    final questions = row.questions < 0 ? 0 : row.questions;
    final accuracy = row.accuracy.clamp(0, 100);
    final w = questions > 0 ? questions : attempts;
    final previous = merged[name];
    if (previous == null) {
      order.add(name);
      merged[name] = AnalyticsCategory(
        category: name,
        attempts: attempts,
        accuracy: accuracy,
        questions: questions,
      );
      weight[name] = w;
    } else {
      final totalWeight = weight[name]! + w;
      merged[name] = AnalyticsCategory(
        category: name,
        attempts: previous.attempts + attempts,
        accuracy: totalWeight > 0
            ? ((previous.accuracy * weight[name]! + accuracy * w) / totalWeight)
                .round()
                .clamp(0, 100)
            : previous.accuracy,
        questions: previous.questions + questions,
      );
      weight[name] = totalWeight;
    }
  }
  return [for (final name in order) merged[name]!];
}

/// One row per student: a duplicated roster row counted the same
/// student twice in the list under the summary pills.
List<TeacherStudentProgress> analyticsStudentsDeduped(
    List<TeacherStudentProgress> students) {
  final seen = <String>{};
  return [
    for (final student in students)
      if (student.studentId.isEmpty || seen.add(student.studentId)) student,
  ];
}

/// A student's percent from the score printed beside it, so the pill
/// can never disagree with «score / total» on the same row.
int analyticsStudentPercent(TeacherStudentProgress student) {
  final total = student.totalQuestions ?? 0;
  if (total > 0) {
    final score = student.score ?? 0;
    final correct = score < 0 ? 0 : (score > total ? total : score);
    return (correct / total * 100).round().clamp(0, 100);
  }
  return (student.percent ?? 0).clamp(0, 100);
}

/// An attempts-table percent from its own printed score, likewise.
int analyticsAttemptPercent(AnalyticsAttempt attempt) {
  if (attempt.totalQuestions > 0) {
    final correct = attempt.score < 0
        ? 0
        : (attempt.score > attempt.totalQuestions
            ? attempt.totalQuestions
            : attempt.score);
    return (correct / attempt.totalQuestions * 100).round().clamp(0, 100);
  }
  return attempt.percent.clamp(0, 100);
}

/// Score spread in four bands: under 50, 50–69, 70–84, 85 and up.
List<int> analyticsScoreBuckets(List<CompletionModel> completions) {
  final buckets = [0, 0, 0, 0];
  for (final item in completions) {
    final percent = analyticsPercent(item);
    buckets[percent < 50
        ? 0
        : percent < 70
            ? 1
            : percent < 85
                ? 2
                : 3]++;
  }
  return buckets;
}

class AnalyticsScreen extends StatefulWidget {
  const AnalyticsScreen({super.key, required this.repository});

  final QuizSpaceRepository repository;

  @override
  State<AnalyticsScreen> createState() => _AnalyticsScreenState();
}

class _AnalyticsScreenState extends State<AnalyticsScreen> {
  ProfileModel? _profile;
  bool _loading = true;
  bool _failed = false;
  String? _failedMessage;

  /// Generation guard: pull-refresh/retry while an earlier load is in
  /// flight must not let the older answer land last.
  int _loadGeneration = 0;

  /// Depth reads fail soft beside the summary: a refused category table
  /// never takes the trend and buckets down with it.
  AnalyticsDepth? _depth;
  bool _depthFailed = false;
  List<TeacherQuiz> _teacherQuizzes = const [];
  bool _teacherHasMore = false;
  bool _loadingMoreTeacher = false;

  /// Raw server offset for the teacher list: advances by each page as
  /// fetched, before dedupe. Offsetting by the deduped length instead
  /// re-read the same window forever when a page held duplicates.
  int _teacherNextOffset = 0;

  /// Why the teacher list could not be read, shown with a retry
  /// instead of the section silently vanishing.
  String? _teacherListError;

  /// A refresh that failed while numbers were already on screen: the
  /// old numbers stay, but the member is told they may be stale
  /// instead of the pull silently doing nothing.
  String? _refreshNotice;
  TeacherQuizProgress? _teacherProgress;
  String? _teacherQuizId;
  bool _teacherLoading = false;
  String? _teacherError;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(AnalyticsScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.repository != widget.repository) {
      // Account switch reusing this State: the previous account's
      // numbers, teacher quizzes and student progress must not show
      // for the new account, and in-flight reads must not land.
      _loadGeneration++;
      _teacherProgressGeneration++;
      _profile = null;
      _depth = null;
      _depthFailed = false;
      _teacherQuizzes = const [];
      _teacherHasMore = false;
      _loadingMoreTeacher = false;
      _teacherNextOffset = 0;
      _teacherListError = null;
      _teacherProgress = null;
      _teacherQuizId = null;
      _teacherLoading = false;
      _teacherError = null;
      _refreshNotice = null;
      _failed = false;
      _failedMessage = null;
      _loading = true;
      _load();
    }
  }

  Future<void> _load() async {
    final generation = ++_loadGeneration;
    if (mounted) {
      setState(() {
        _loading = _profile == null;
        _failed = false;
        _failedMessage = null;
        _refreshNotice = null;
        // This load invalidates any in-flight «عرض المزيد»; its
        // answer will be dropped by generation, so the flag it set
        // must clear here or pagination wedges on «جاري التحميل…».
        _loadingMoreTeacher = false;
      });
    }
    // Depth and teacher reads are independent of the profile, so they
    // start now instead of after it; both fail soft on their own.
    _loadDepth(generation);
    try {
      final profile = await widget.repository.loadOwnProfile();
      if (!mounted || generation != _loadGeneration) return;
      setState(() {
        _profile = profile;
        _loading = false;
        _refreshNotice = null;
      });
    } catch (error) {
      if (!mounted || generation != _loadGeneration) return;
      setState(() {
        // Keep the last good numbers on a failed refresh; only a
        // first load with nothing to show becomes the error page.
        _failed = _profile == null;
        _failedMessage = error is MobileSessionException
            ? error.message
            : 'مش قادرين نجيب أرقامك دلوقتي. اتأكد من الاتصال وجرّب تاني.';
        _refreshNotice = _profile == null
            ? null
            : 'التحديث ما كملش، والأرقام اللي شايفها ممكن تكون قديمة. $_failedMessage';
        _loading = false;
      });
    }
  }

  Future<void> _loadDepth(int generation) async {
    bool current() => mounted && generation == _loadGeneration;
    Future<void> depth() async {
      try {
        final result = await widget.repository.loadAnalyticsDepth();
        if (!current()) return;
        setState(() {
          _depth = result;
          _depthFailed = false;
        });
      } catch (_) {
        if (current()) setState(() => _depthFailed = true);
      }
    }

    Future<void> teacher() async {
      try {
        final quizzes = await widget.repository.loadTeacherQuizzes();
        if (!current()) return;
        setState(() {
          _teacherQuizzes = analyticsTeacherQuizzesDeduped(quizzes);
          _teacherNextOffset = quizzes.length;
          _teacherHasMore = quizzes.length >= 100;
          _teacherListError = null;
          // A progress card whose quiz left the refreshed list (or
          // fell past the first page) would sit orphaned under chips
          // with none selected; drop it with its selection.
          if (_teacherQuizId != null &&
              !_teacherQuizzes.any((quiz) => quiz.id == _teacherQuizId)) {
            _teacherQuizId = null;
            _teacherProgress = null;
            _teacherError = null;
            _teacherProgressGeneration++;
            _teacherLoading = false;
          }
        });
      } catch (error) {
        if (!current()) return;
        setState(() => _teacherListError = error is MobileSessionException
            ? error.message
            : 'تعذر تحميل اختباراتك دلوقتي. اتأكد من الاتصال وجرّب تاني.');
      }
    }

    await Future.wait([depth(), teacher()]);
  }

  Future<void> _loadMoreTeacherQuizzes() async {
    if (_loadingMoreTeacher) return;
    final generation = _loadGeneration;
    setState(() => _loadingMoreTeacher = true);
    try {
      final page = await widget.repository
          .loadTeacherQuizzes(offset: _teacherNextOffset);
      if (!mounted || generation != _loadGeneration) return;
      setState(() {
        _teacherQuizzes =
            analyticsTeacherQuizzesDeduped([..._teacherQuizzes, ...page]);
        _teacherNextOffset += page.length;
        _teacherHasMore = page.length >= 100;
        _teacherListError = null;
        _loadingMoreTeacher = false;
      });
    } catch (error) {
      if (!mounted || generation != _loadGeneration) return;
      setState(() {
        _loadingMoreTeacher = false;
        _teacherListError = error is MobileSessionException
            ? error.message
            : 'تعذر تحميل باقي اختباراتك دلوقتي. جرّب تاني.';
      });
    }
  }

  int _teacherProgressGeneration = 0;

  Future<void> _openTeacherQuiz(String quizId) async {
    // A second tap on the quiz already loading is a duplicate; a tap
    // on a different quiz is a switch and must not be swallowed —
    // the generation guard drops the older answer.
    if (_teacherLoading && _teacherQuizId == quizId) return;
    final generation = ++_teacherProgressGeneration;
    setState(() {
      _teacherQuizId = quizId;
      _teacherLoading = true;
      _teacherError = null;
    });
    try {
      final progress = await widget.repository.loadTeacherQuizProgress(quizId);
      if (!mounted || generation != _teacherProgressGeneration) return;
      setState(() {
        _teacherProgress = progress;
        _teacherLoading = false;
      });
    } catch (error) {
      if (!mounted || generation != _teacherProgressGeneration) return;
      setState(() {
        _teacherLoading = false;
        _teacherError = error is MobileSessionException
            ? error.message
            : 'تعذر تحميل تقدم الطلاب دلوقتي. حاول مرة أخرى.';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return AnalyticsView(
      profile: _profile,
      loading: _loading,
      failed: _failed,
      onRetry: _load,
      depth: _depth,
      depthFailed: _depthFailed,
      teacherQuizzes: _teacherQuizzes,
      teacherProgress: _teacherProgress,
      teacherQuizId: _teacherQuizId,
      teacherLoading: _teacherLoading,
      teacherError: _teacherError,
      onOpenTeacherQuiz: _openTeacherQuiz,
      teacherHasMore: _teacherHasMore,
      loadingMoreTeacher: _loadingMoreTeacher,
      onLoadMoreTeacher: _loadMoreTeacherQuizzes,
      teacherListError: _teacherListError,
      noticeMessage: _refreshNotice,
      failedMessage: _failedMessage,
      onRefresh: _load,
    );
  }
}

/// Pure view for the capture harness and tests. Also opens as a route from
/// «حسابي», so the back affordance appears only when there is a pop.
class AnalyticsView extends StatelessWidget {
  const AnalyticsView({
    super.key,
    required this.profile,
    required this.loading,
    required this.failed,
    required this.onRetry,
    this.depth,
    this.depthFailed = false,
    this.teacherQuizzes = const [],
    this.teacherProgress,
    this.teacherQuizId,
    this.teacherLoading = false,
    this.teacherError,
    this.onOpenTeacherQuiz,
    this.teacherHasMore = false,
    this.loadingMoreTeacher = false,
    this.onLoadMoreTeacher,
    this.teacherListError,
    this.noticeMessage,
    this.failedMessage,
    this.onRefresh,
  });

  final ProfileModel? profile;
  final bool loading;
  final bool failed;
  final VoidCallback onRetry;

  /// Category breakdown + attempts table; null while loading or refused.
  final AnalyticsDepth? depth;
  final bool depthFailed;

  /// The teacher view: own quizzes, and the opened one's student progress.
  final List<TeacherQuiz> teacherQuizzes;
  final TeacherQuizProgress? teacherProgress;
  final String? teacherQuizId;
  final bool teacherLoading;
  final String? teacherError;
  final ValueChanged<String>? onOpenTeacherQuiz;
  final bool teacherHasMore;
  final bool loadingMoreTeacher;
  final VoidCallback? onLoadMoreTeacher;

  /// Why the teacher list failed to load; shown with a retry.
  final String? teacherListError;

  /// Why the numbers on screen may be stale (a failed refresh).
  final String? noticeMessage;

  /// The real cause behind [failed], when the server named one.
  final String? failedMessage;

  /// Pull-to-refresh; null in captures, which render one fixed state.
  final Future<void> Function()? onRefresh;

  static const _padding = EdgeInsetsDirectional.fromSTEB(
      QsSpace.page, QsSpace.lg, QsSpace.page, QsSpace.xl);

  @override
  Widget build(BuildContext context) {
    // The view prints its own sheet: as a shell tab the shell's paper is
    // already there, but pushed as a route there was nothing behind the
    // list and the heading sat ink-on-black.
    return QsPaper(child: _content(context));
  }

  /// Kept-alive tab: numbers go stale while the member solves
  /// elsewhere, so the page answers pull-to-refresh like its siblings.
  Widget _refreshable(BuildContext context, Widget list) {
    final refresh = onRefresh;
    if (refresh == null) return list;
    final t = context.qs;
    return RefreshIndicator(
      onRefresh: refresh,
      color: t.accent,
      backgroundColor: t.paperRaised,
      child: list,
    );
  }

  Widget _content(BuildContext context) {
    if (loading) {
      return ListView(
        padding: _padding,
        children: [QsCatalogSkeleton(cards: 4, label: 'بنجهّز تحليلاتك…')],
      );
    }
    if (failed) {
      return _refreshable(
        context,
        ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: _padding,
          children: [
            QsErrorState(
              title: 'تعذّر تحميل التحليلات',
              body: failedMessage ??
                  'مش قادرين نجيب أرقامك دلوقتي. اتأكد من الاتصال وجرّب تاني.',
              onRetry: onRetry,
            ),
          ],
        ),
      );
    }
    final me = profile;
    if (me == null || me.completions.isEmpty) {
      if (teacherQuizzes.isNotEmpty || teacherListError != null) {
        return _refreshable(
          context,
          ListView(
            physics: const AlwaysScrollableScrollPhysics(),
            padding: _padding,
            children: [
              if (Navigator.of(context).canPop()) const _BackRow(),
              if (noticeMessage != null) ...[
                _NoticeCard(message: noticeMessage!),
                const SizedBox(height: QsSpace.md),
              ],
              const QsSectionHeader(
                title: 'ملخص الأداء',
                subtitle:
                    'حل اختبار واحد على الأقل، وهتلاقي دقتك واتجاه مستواك هنا.',
              ),
              const SizedBox(height: QsSpace.lg),
              _TeacherSection(
                quizzes: teacherQuizzes,
                progress: teacherProgress,
                selectedQuizId: teacherQuizId,
                loading: teacherLoading,
                error: teacherError,
                onOpen: onOpenTeacherQuiz,
                hasMore: teacherHasMore,
                loadingMore: loadingMoreTeacher,
                onLoadMore: onLoadMoreTeacher,
                listError: teacherListError,
                onRetryList: onRetry,
              ),
            ],
          ),
        );
      }
      return _refreshable(
        context,
        ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: _padding,
          children: [
            if (Navigator.of(context).canPop()) const _BackRow(),
            if (noticeMessage != null) ...[
              _NoticeCard(message: noticeMessage!),
              const SizedBox(height: QsSpace.md),
            ],
            QsEmptyState(
              icon: Icons.insights_rounded,
              title: 'لسه مفيش أرقام نقرأها',
              body:
                  'حل اختبار واحد على الأقل، وهتلاقي دقتك واتجاه مستواك وتوزيع درجاتك مرسومين هنا.',
              action: QsPrimaryButton(
                label: 'حدّث التحليلات',
                icon: Icons.refresh_rounded,
                expand: false,
                onPressed: onRetry,
              ),
            ),
          ],
        ),
      );
    }
    return _refreshable(
      context,
      _AnalyticsBody(
        profile: me,
        depth: depth,
        depthFailed: depthFailed,
        teacherQuizzes: teacherQuizzes,
        teacherProgress: teacherProgress,
        teacherQuizId: teacherQuizId,
        teacherLoading: teacherLoading,
        teacherError: teacherError,
        onOpenTeacherQuiz: onOpenTeacherQuiz,
        teacherHasMore: teacherHasMore,
        loadingMoreTeacher: loadingMoreTeacher,
        onLoadMoreTeacher: onLoadMoreTeacher,
        teacherListError: teacherListError,
        noticeMessage: noticeMessage,
        onRetry: onRetry,
      ),
    );
  }
}

/// The stale-numbers note: what failed, in Arabic, above the numbers
/// it could not refresh.
class _NoticeCard extends StatelessWidget {
  const _NoticeCard({required this.message});

  final String message;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    return QsCard(
      padding: const EdgeInsets.all(QsSpace.md),
      child: Row(
        children: [
          Icon(Icons.cloud_off_rounded, size: 20, color: t.brick),
          const SizedBox(width: QsSpace.sm),
          Expanded(child: Text(message, style: QsType.small(t))),
        ],
      ),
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

class _AnalyticsBody extends StatelessWidget {
  const _AnalyticsBody({
    required this.profile,
    this.depth,
    this.depthFailed = false,
    this.teacherQuizzes = const [],
    this.teacherProgress,
    this.teacherQuizId,
    this.teacherLoading = false,
    this.teacherError,
    this.onOpenTeacherQuiz,
    this.teacherHasMore = false,
    this.loadingMoreTeacher = false,
    this.onLoadMoreTeacher,
    this.teacherListError,
    this.noticeMessage,
    this.onRetry,
  });

  final ProfileModel profile;
  final AnalyticsDepth? depth;
  final bool depthFailed;
  final List<TeacherQuiz> teacherQuizzes;
  final TeacherQuizProgress? teacherProgress;
  final String? teacherQuizId;
  final bool teacherLoading;
  final String? teacherError;
  final ValueChanged<String>? onOpenTeacherQuiz;
  final bool teacherHasMore;
  final bool loadingMoreTeacher;
  final VoidCallback? onLoadMoreTeacher;
  final String? teacherListError;
  final String? noticeMessage;
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) {
    final completions = profile.completions;
    // One pass for both totals, normalised per attempt so the
    // printed counts produce the printed percent.
    final totals = analyticsTotals(completions);
    final totalQuestions = totals.questions;
    final totalCorrect = totals.correct;
    final overall = totals.percent;
    final trend = analyticsTrendPercents(completions);
    final buckets = analyticsScoreBuckets(completions);

    final attempts = depth?.attempts ?? const <AnalyticsAttempt>[];
    final showAttempts = attempts.isNotEmpty;
    // The old loop re-evaluated completions.take(30).length on every
    // iteration; the count is computed once here.
    final tileCount = showAttempts
        ? attempts.length
        : (completions.length < 30 ? completions.length : 30);
    // Header widgets are cheap; the attempt tiles build lazily near
    // the viewport. The old ListView(children:) built every tile —
    // up to 100 depth attempts, each with a QsRise animation
    // controller — on the first frame.
    final header = <Widget>[
      if (Navigator.of(context).canPop()) const _BackRow(),
      if (noticeMessage != null) ...[
        _NoticeCard(message: noticeMessage!),
        const SizedBox(height: QsSpace.md),
      ],
      const QsRise(
        child: QsSectionHeader(
          title: 'ملخص الأداء',
          subtitle: 'قراءة مباشرة من محاولاتك المحفوظة في حسابك.',
        ),
      ),
      const SizedBox(height: QsSpace.md),
      QsRise(
        index: 1,
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: _StatTile(
                icon: Icons.track_changes_rounded,
                label: 'الدقة الإجمالية',
                value: overall,
                suffix: '%',
              ),
            ),
            const SizedBox(width: QsSpace.sm),
            Expanded(
              child: _StatTile(
                icon: Icons.assignment_turned_in_outlined,
                label: 'عدد المحاولات المحفوظة',
                value: completions.length,
              ),
            ),
          ],
        ),
      ),
      const SizedBox(height: QsSpace.sm),
      QsRise(
        index: 2,
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: _StatTile(
                icon: Icons.check_circle_outline_rounded,
                label: 'إجابات صحيحة',
                value: totalCorrect,
                tone: context.qs.success,
              ),
            ),
            const SizedBox(width: QsSpace.sm),
            Expanded(
              child: _StatTile(
                icon: Icons.quiz_outlined,
                label: 'أسئلة تمت رؤيتها',
                value: totalQuestions,
              ),
            ),
          ],
        ),
      ),
      const SizedBox(height: QsSpace.lg),
      QsRise(index: 3, child: _TrendCard(trend: trend)),
      const SizedBox(height: QsSpace.sm),
      QsRise(index: 4, child: _BucketsCard(buckets: buckets)),
      if (depth != null && depth!.categories.isNotEmpty) ...[
        const SizedBox(height: QsSpace.lg),
        _CategorySection(categories: depth!.categories),
      ],
      // Also when old categories are still showing: they may be
      // stale, and the member should know the refresh failed.
      if (depthFailed) ...[
        const SizedBox(height: QsSpace.lg),
        _DepthFailedNote(onRetry: onRetry),
      ],
      if (teacherQuizzes.isNotEmpty || teacherListError != null) ...[
        const SizedBox(height: QsSpace.lg),
        _TeacherSection(
          quizzes: teacherQuizzes,
          progress: teacherProgress,
          selectedQuizId: teacherQuizId,
          loading: teacherLoading,
          error: teacherError,
          onOpen: onOpenTeacherQuiz,
          hasMore: teacherHasMore,
          loadingMore: loadingMoreTeacher,
          onLoadMore: onLoadMoreTeacher,
          listError: teacherListError,
          onRetryList: onRetry,
        ),
      ],
      const SizedBox(height: QsSpace.lg),
      if (showAttempts) ...[
        QsSectionHeader(
          title: 'جدول المحاولات',
          subtitle:
              'أحدث ${analyticsAttemptsLabel(attempts.length)} محفوظة، الأحدث الأول، بالمادة والنتيجة.',
        ),
        const SizedBox(height: QsSpace.md),
      ] else ...[
        QsSectionHeader(
          title: 'آخر المحاولات',
          subtitle:
              'أحدث ${analyticsAttemptsLabel(tileCount)} محفوظة، الأحدث الأول.',
        ),
        const SizedBox(height: QsSpace.md),
      ],
    ];
    return ListView.builder(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: AnalyticsView._padding,
      itemCount: header.length + tileCount,
      itemBuilder: (context, index) {
        if (index < header.length) return header[index];
        final i = index - header.length;
        return QsRise(
          index: 5 + i,
          child: Padding(
            padding: const EdgeInsets.only(bottom: QsSpace.sm),
            child: showAttempts
                ? _AttemptTile(attempt: attempts[i])
                : _CompletionTile(item: completions[i]),
          ),
        );
      },
    );
  }
}

/// One honest number on a stamped tile; the digits roll, never jump.
class _StatTile extends StatelessWidget {
  const _StatTile({
    required this.icon,
    required this.label,
    required this.value,
    this.suffix = '',
    this.tone,
  });

  final IconData icon;
  final String label;
  final int value;
  final String suffix;
  final Color? tone;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    return QsCard(
      padding: const EdgeInsets.all(QsSpace.md),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          QsIconTile(icon: icon, tone: tone),
          const SizedBox(width: QsSpace.sm),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Flexible(
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        alignment: AlignmentDirectional.centerStart,
                        child: QsOdometer(
                          value: value,
                          semanticsLabel: '$label $value$suffix',
                        ),
                      ),
                    ),
                    if (suffix.isNotEmpty) ...[
                      const SizedBox(width: 3),
                      Text(suffix,
                          style: QsType.micro(t).copyWith(
                              color: t.accent, fontWeight: FontWeight.w800)),
                    ],
                  ],
                ),
                const SizedBox(height: 2),
                Text(label,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: QsType.micro(t)),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Accuracy over the latest attempts, ink line on paper with brass points.
class _TrendCard extends StatelessWidget {
  const _TrendCard({required this.trend});

  /// Oldest first, percents 0–100.
  final List<int> trend;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    final rtl = Directionality.of(context) == TextDirection.rtl;
    final summary = trend.isEmpty
        ? 'مفيش محاولات بعد'
        : 'اتجاه الدقة في آخر ${analyticsAttemptsLabel(trend.length)}: '
            'بدأت ${trend.first}% ووصلت ${trend.last}%، '
            'وأعلى نقطة ${trend.reduce(math.max)}%';
    return QsCard(
      padding: const EdgeInsets.all(QsSpace.md),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text('اتجاه الدقة',
                    style: QsType.small(t)
                        .copyWith(color: t.ink, fontWeight: FontWeight.w800)),
              ),
              QsPill(
                label: qsIsolate('آخر ${analyticsAttemptsLabel(trend.length)}'),
                tone: QsPillTone.neutral,
              ),
            ],
          ),
          const SizedBox(height: 4),
          Text('كل نقطة محاولة، والأحدث عند الطرف الأخير من الخط.',
              style: QsType.micro(t)),
          const SizedBox(height: QsSpace.sm),
          Semantics(
            label: summary,
            child: ExcludeSemantics(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  // The scale, as real text so it follows the theme and the
                  // text size instead of being baked into the painting.
                  SizedBox(
                    width: 34,
                    height: 132,
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: [
                        for (final mark in const ['100%', '50%', '0%'])
                          QsBidiText(mark,
                              style: QsType.micro(t)
                                  .copyWith(color: t.inkFaint, fontSize: 10.5)),
                      ],
                    ),
                  ),
                  const SizedBox(width: QsSpace.sm),
                  Expanded(
                    child: TweenAnimationBuilder<double>(
                      tween: Tween(begin: 0, end: 1),
                      duration: qsReduceMotion(context)
                          ? Duration.zero
                          : QsMotion.scramble,
                      curve: QsMotion.easeEnter,
                      builder: (context, progress, _) => CustomPaint(
                        key: const Key('analytics-trend-chart'),
                        size: const Size(double.infinity, 132),
                        painter: _TrendPainter(
                          percents: trend,
                          progress: progress,
                          rtl: rtl,
                          ink: t.ink,
                          brass: t.brass,
                          accent: t.accent,
                          grid: t.line,
                          paper: t.paperRaised,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 6),
          Row(
            children: [
              Expanded(
                child: Text('الأقدم',
                    style: QsType.micro(t).copyWith(color: t.inkFaint)),
              ),
              Text('الأحدث',
                  style: QsType.micro(t)
                      .copyWith(color: t.accent, fontWeight: FontWeight.w800)),
            ],
          ),
        ],
      ),
    );
  }
}

class _TrendPainter extends CustomPainter {
  const _TrendPainter({
    required this.percents,
    required this.progress,
    required this.rtl,
    required this.ink,
    required this.brass,
    required this.accent,
    required this.grid,
    required this.paper,
  });

  final List<int> percents;
  final double progress;
  final bool rtl;
  final Color ink;
  final Color brass;
  final Color accent;
  final Color grid;
  final Color paper;

  @override
  void paint(Canvas canvas, Size size) {
    const padTop = 8.0;
    const padBottom = 8.0;
    const padSide = 8.0;
    final plotW = size.width - padSide * 2;
    final plotH = size.height - padTop - padBottom;

    // Gridlines at 0 / 50 / 100, hairlines on the sheet.
    final gridPaint = Paint()
      ..color = grid
      ..strokeWidth = 1;
    for (final fraction in const [0.0, 0.5, 1.0]) {
      final y = padTop + plotH * (1 - fraction);
      canvas.drawLine(
          Offset(padSide, y), Offset(size.width - padSide, y), gridPaint);
    }
    if (percents.isEmpty) return;

    Offset pointAt(int index) {
      final step = percents.length == 1 ? 0.0 : index / (percents.length - 1);
      // Oldest at the start side: right in RTL, left in LTR.
      final x =
          rtl ? size.width - padSide - plotW * step : padSide + plotW * step;
      final y = padTop + plotH * (1 - percents[index].clamp(0, 100) / 100);
      return Offset(x, y);
    }

    final points = [for (var i = 0; i < percents.length; i++) pointAt(i)];

    // The wash under the line, revealed with the same progress.
    if (points.length > 1) {
      final line = Path()..moveTo(points.first.dx, points.first.dy);
      for (final point in points.skip(1)) {
        line.lineTo(point.dx, point.dy);
      }
      final revealed = _reveal(line, progress);
      final wash = Path.from(revealed)
        ..lineTo(points.last.dx, padTop + plotH)
        ..lineTo(points.first.dx, padTop + plotH)
        ..close();
      canvas.drawPath(wash, Paint()..color = accent.withValues(alpha: .14));
      canvas.drawPath(
        revealed,
        Paint()
          ..color = ink
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2.4
          ..strokeCap = StrokeCap.round
          ..strokeJoin = StrokeJoin.round,
      );
    }

    // Brass points, the newest one stamped larger.
    final shown = (points.length * progress).ceil().clamp(1, points.length);
    for (var i = 0; i < shown; i++) {
      final newest = i == points.length - 1;
      canvas.drawCircle(
        points[i],
        newest ? 5.5 : 3.6,
        Paint()..color = newest ? brass : paper,
      );
      canvas.drawCircle(
        points[i],
        newest ? 5.5 : 3.6,
        Paint()
          ..color = newest ? accent : ink
          ..style = PaintingStyle.stroke
          ..strokeWidth = newest ? 2 : 1.6,
      );
    }
  }

  /// The first [progress] of [path] by length — the line draws itself in
  /// the direction time runs, never sideways.
  Path _reveal(Path path, double progress) {
    if (progress >= 1) return path;
    final metric = path.computeMetrics().first;
    return metric.extractPath(0, metric.length * progress.clamp(0, 1));
  }

  @override
  bool shouldRepaint(_TrendPainter old) =>
      !listEquals(old.percents, percents) ||
      old.progress != progress ||
      old.rtl != rtl ||
      old.ink != ink ||
      old.brass != brass ||
      old.accent != accent ||
      old.grid != grid ||
      old.paper != paper;
}

/// How the scores spread: four stamped bars, counts on top, bands below.
class _BucketsCard extends StatelessWidget {
  const _BucketsCard({required this.buckets});

  final List<int> buckets;

  static const _labels = ['أقل من 50%', '50–69%', '70–84%', '85% فأكثر'];

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    // A malformed negative count must not print or paint below zero.
    final counts = [for (final count in buckets) count < 0 ? 0 : count];
    final total = counts.fold<int>(0, (sum, count) => sum + count);
    final summary = [
      for (var i = 0; i < counts.length; i++)
        '${_labels[i]}: ${analyticsAttemptsLabel(counts[i])}',
    ].join('، ');
    return QsCard(
      padding: const EdgeInsets.all(QsSpace.md),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text('توزيع الدرجات',
                    style: QsType.small(t)
                        .copyWith(color: t.ink, fontWeight: FontWeight.w800)),
              ),
              QsPill(
                label: qsIsolate(analyticsAttemptsLabel(total)),
                tone: QsPillTone.neutral,
              ),
            ],
          ),
          const SizedBox(height: 4),
          Text('محاولاتك متقسمة حسب الدرجة، من الأقل للأعلى.',
              style: QsType.micro(t)),
          const SizedBox(height: QsSpace.sm),
          Semantics(
            label: 'توزيع الدرجات: $summary',
            child: ExcludeSemantics(
              child: Column(
                children: [
                  TweenAnimationBuilder<double>(
                    tween: Tween(begin: 0, end: 1),
                    duration: qsReduceMotion(context)
                        ? Duration.zero
                        : QsMotion.scramble,
                    curve: QsMotion.easeEnter,
                    builder: (context, progress, _) => CustomPaint(
                      key: const Key('analytics-buckets-chart'),
                      size: const Size(double.infinity, 118),
                      painter: _BucketsPainter(
                        buckets: counts,
                        progress: progress,
                        rtl: Directionality.of(context) == TextDirection.rtl,
                        fills: [t.brick, t.brass, t.accent, t.success],
                        edge: t.lineStrong,
                        baseline: t.line,
                      ),
                    ),
                  ),
                  const SizedBox(height: 6),
                  Row(
                    children: [
                      for (var i = 0; i < counts.length; i++)
                        Expanded(
                          child: Column(
                            children: [
                              QsBidiText(
                                '${counts[i]}',
                                textAlign: TextAlign.center,
                                style: QsType.small(t).copyWith(
                                    color: t.ink, fontWeight: FontWeight.w900),
                              ),
                              QsBidiText(
                                _labels[i],
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                textAlign: TextAlign.center,
                                style: QsType.micro(t).copyWith(fontSize: 10.5),
                              ),
                            ],
                          ),
                        ),
                    ],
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

class _BucketsPainter extends CustomPainter {
  const _BucketsPainter({
    required this.buckets,
    required this.progress,
    required this.rtl,
    required this.fills,
    required this.edge,
    required this.baseline,
  });

  final List<int> buckets;
  final double progress;
  final bool rtl;
  final List<Color> fills;
  final Color edge;
  final Color baseline;

  @override
  void paint(Canvas canvas, Size size) {
    const padTop = 10.0;
    final plotH = size.height - padTop;
    final slot = size.width / buckets.length;
    final barW = math.min(46.0, slot * .58);
    final peak = buckets.fold<int>(0, math.max);

    canvas.drawLine(
      Offset(0, size.height - .5),
      Offset(size.width, size.height - .5),
      Paint()
        ..color = baseline
        ..strokeWidth = 1,
    );

    for (var i = 0; i < buckets.length; i++) {
      // Lowest band at the start side, highest at the end: in RTL the
      // bars climb toward the left, the way the trend line runs.
      final order = rtl ? buckets.length - 1 - i : i;
      final centerX = slot * order + slot / 2;
      final fraction = peak == 0 ? 0.0 : buckets[i] / peak;
      // A band with attempts never shrinks to an invisible sliver; an
      // empty band is a pressed-in slot, honest about the zero.
      final height =
          buckets[i] == 0 ? 5.0 : math.max(14.0, plotH * fraction) * progress;
      final rect = Rect.fromLTWH(
        centerX - barW / 2,
        size.height - height,
        barW,
        height,
      );
      final rrect = RRect.fromRectAndCorners(
        rect,
        topLeft: const Radius.circular(7),
        topRight: const Radius.circular(7),
      );
      canvas.drawRRect(
        rrect,
        Paint()
          ..color = buckets[i] == 0
              ? edge.withValues(alpha: .25)
              : fills[i].withValues(alpha: .88),
      );
      canvas.drawRRect(
        rrect,
        Paint()
          ..color = edge
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1,
      );
    }
  }

  @override
  bool shouldRepaint(_BucketsPainter old) =>
      !listEquals(old.buckets, buckets) ||
      old.progress != progress ||
      old.rtl != rtl ||
      !listEquals(old.fills, fills) ||
      old.edge != edge ||
      old.baseline != baseline;
}

class _CompletionTile extends StatelessWidget {
  const _CompletionTile({required this.item});

  final CompletionModel item;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    final percentage = analyticsPercent(item);
    final strong = percentage >= 80;
    return QsCard(
      padding: const EdgeInsetsDirectional.fromSTEB(
          QsSpace.md, QsSpace.sm, QsSpace.md, QsSpace.sm),
      radius: QsRadius.panel,
      child: Row(
        children: [
          QsIconTile(
            icon: strong ? Icons.check_rounded : Icons.trending_up_rounded,
            tone: strong ? t.success : null,
          ),
          const SizedBox(width: QsSpace.sm),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    QsBidiText(
                      analyticsScoreLabel(item.score, item.totalQuestions),
                      style: QsType.cardTitle(t).copyWith(fontSize: 15.5),
                    ),
                    const SizedBox(width: QsSpace.sm),
                    Expanded(
                      child: Text(
                        analyticsDateLabel(item.createdAt),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: QsType.micro(t),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                QsProgressBar(
                  value: percentage,
                  total: 100,
                  showLabel: false,
                  height: 6,
                ),
              ],
            ),
          ),
          const SizedBox(width: QsSpace.sm),
          QsPill(
            label: qsIsolate('$percentage%'),
            tone: strong ? QsPillTone.ink : QsPillTone.brass,
          ),
        ],
      ),
    );
  }
}

/// The category breakdown: accuracy per subject with its attempt count,
/// so a weak subject reads at a glance instead of hiding in the average.
class _CategorySection extends StatelessWidget {
  const _CategorySection({required this.categories});

  final List<AnalyticsCategory> categories;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    final rows = analyticsCategoriesMerged(categories);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const QsSectionHeader(
          title: 'مستواك في كل مادة',
          subtitle: 'دقتك في كل تصنيف من محاولاتك المحفوظة، الأنشط الأول.',
        ),
        const SizedBox(height: QsSpace.md),
        QsCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (var i = 0; i < rows.length; i++) ...[
                if (i > 0) Divider(color: t.line, height: QsSpace.lg),
                Row(
                  children: [
                    Expanded(
                      child: Text(rows[i].category,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: QsType.cardTitle(t).copyWith(fontSize: 15)),
                    ),
                    QsPill(
                      label: qsIsolate('${rows[i].accuracy}%'),
                      tone: rows[i].accuracy >= 80
                          ? QsPillTone.ink
                          : QsPillTone.brass,
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                QsProgressBar(
                  value: rows[i].accuracy,
                  total: 100,
                  showLabel: false,
                  height: 7,
                ),
                const SizedBox(height: 4),
                Text(
                  '${analyticsQuestionsLabel(rows[i].questions)} في ${analyticsAttemptsLabel(rows[i].attempts)}',
                  style: QsType.micro(t),
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }
}

class _DepthFailedNote extends StatelessWidget {
  const _DepthFailedNote({this.onRetry});

  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    return QsCard(
      child: Row(
        children: [
          const QsIconTile(icon: Icons.insights_rounded),
          const SizedBox(width: QsSpace.sm),
          Expanded(
            child: Text(
              'تفاصيل المواد والمحاولات مش متاحة دلوقتي، والملخص اللي فوق شغال.',
              style: QsType.small(t).copyWith(height: 1.6),
            ),
          ),
          if (onRetry != null)
            SizedBox(
              width: 120,
              child: QsGhostButton(label: 'حاول تاني', onPressed: onRetry),
            ),
        ],
      ),
    );
  }
}

/// One attempts-table row: quiz title, subject, score, percent, date.
class _AttemptTile extends StatelessWidget {
  const _AttemptTile({required this.attempt});

  final AnalyticsAttempt attempt;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    final percent = analyticsAttemptPercent(attempt);
    final strong = percent >= 80;
    return QsCard(
      padding: const EdgeInsetsDirectional.fromSTEB(
          QsSpace.md, QsSpace.sm, QsSpace.md, QsSpace.sm),
      radius: QsRadius.panel,
      child: Row(
        children: [
          QsIconTile(
            icon: strong ? Icons.check_rounded : Icons.trending_up_rounded,
            tone: strong ? t.success : null,
          ),
          const SizedBox(width: QsSpace.sm),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  attempt.quizTitle.trim().isEmpty
                      ? 'اختبار محفوظ'
                      : attempt.quizTitle.trim(),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: QsType.cardTitle(t).copyWith(fontSize: 15),
                ),
                const SizedBox(height: 2),
                Text(
                  '${attempt.category.trim().isEmpty ? 'عام' : attempt.category.trim()} · ${qsIsolate(analyticsScoreLabel(attempt.score, attempt.totalQuestions))} · ${analyticsDateLabel(attempt.createdAt)}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: QsType.micro(t),
                ),
              ],
            ),
          ),
          const SizedBox(width: QsSpace.sm),
          QsPill(
            label: qsIsolate('$percent%'),
            tone: strong ? QsPillTone.ink : QsPillTone.brass,
          ),
        ],
      ),
    );
  }
}

/// The teacher view: your quizzes, and for the opened one each student's
/// progress — the classroom roster when the quiz belongs to a class, the
/// students who actually sat it otherwise.
class _TeacherSection extends StatelessWidget {
  const _TeacherSection({
    required this.quizzes,
    required this.progress,
    required this.selectedQuizId,
    required this.loading,
    required this.error,
    required this.onOpen,
    this.hasMore = false,
    this.loadingMore = false,
    this.onLoadMore,
    this.listError,
    this.onRetryList,
  });

  final List<TeacherQuiz> quizzes;
  final TeacherQuizProgress? progress;
  final String? selectedQuizId;
  final bool loading;
  final String? error;
  final ValueChanged<String>? onOpen;
  final bool hasMore;
  final bool loadingMore;
  final VoidCallback? onLoadMore;

  /// The teacher list itself failed: say why, offer the retry, and
  /// keep any rows already loaded below the note.
  final String? listError;
  final VoidCallback? onRetryList;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const QsSectionHeader(
          title: 'تقدم طلابك',
          subtitle:
              'اختر اختبارًا من اختباراتك عشان تشوف مين خلّص ونتيجة كل طالب.',
        ),
        const SizedBox(height: QsSpace.md),
        if (listError != null) ...[
          QsCard(
            padding: const EdgeInsets.all(QsSpace.md),
            child: Row(
              children: [
                Icon(Icons.cloud_off_rounded, size: 20, color: t.brick),
                const SizedBox(width: QsSpace.sm),
                Expanded(child: Text(listError!, style: QsType.small(t))),
                if (onRetryList != null)
                  SizedBox(
                    width: 120,
                    child: QsGhostButton(
                        label: 'حاول تاني', onPressed: onRetryList),
                  ),
              ],
            ),
          ),
          const SizedBox(height: QsSpace.md),
        ],
        Wrap(
          spacing: QsSpace.sm,
          runSpacing: QsSpace.sm,
          children: [
            for (final quiz in quizzes)
              _TeacherQuizChip(
                quiz: quiz,
                selected: quiz.id == selectedQuizId,
                onTap: onOpen == null ? null : () => onOpen!(quiz.id),
              ),
          ],
        ),
        if (onLoadMore != null) ...[
          const SizedBox(height: QsSpace.md),
          QsShowMoreButton(
            hasMore: hasMore,
            loading: loadingMore,
            onPressed: onLoadMore,
            label: 'عرض المزيد من اختباراتك',
            endLabel: 'دي كل اختباراتك',
          ),
        ],
        if (loading) ...[
          const SizedBox(height: QsSpace.md),
          Row(
            children: [
              SizedBox(
                width: 16,
                height: 16,
                child:
                    CircularProgressIndicator(strokeWidth: 2, color: t.accent),
              ),
              const SizedBox(width: QsSpace.sm),
              Text('بنحمّل تقدم الطلاب…', style: QsType.small(t)),
            ],
          ),
        ] else if (error != null) ...[
          const SizedBox(height: QsSpace.md),
          Text(error!,
              style: QsType.small(t)
                  .copyWith(color: t.brick, fontWeight: FontWeight.w800)),
        ] else if (progress != null) ...[
          const SizedBox(height: QsSpace.md),
          _TeacherProgressCard(progress: progress!),
        ],
      ],
    );
  }
}

class _TeacherQuizChip extends StatelessWidget {
  const _TeacherQuizChip({
    required this.quiz,
    required this.selected,
    required this.onTap,
  });

  final TeacherQuiz quiz;
  final bool selected;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    return QsPressable(
      borderRadius: QsRadius.chip,
      semanticLabel: quiz.title.trim().isEmpty ? 'اختبار' : quiz.title.trim(),
      onTap: onTap,
      child: Container(
        constraints: const BoxConstraints(minHeight: 44, maxWidth: 300),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        decoration: BoxDecoration(
          color: selected ? t.primaryFill : t.paperRaised,
          borderRadius: BorderRadius.circular(QsRadius.chip),
          border: Border.all(color: selected ? t.brass : t.lineStrong),
          boxShadow: selected ? t.hardShadow(dx: 2, dy: 2) : null,
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              quiz.inClassroom ? Icons.groups_rounded : Icons.quiz_outlined,
              size: 17,
              color: selected ? t.onPrimary : t.brass,
            ),
            const SizedBox(width: 6),
            Flexible(
              child: Text(
                quiz.title.trim().isEmpty ? 'اختبار' : quiz.title.trim(),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: QsType.micro(t).copyWith(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w800,
                  color: selected ? t.onPrimary : t.ink,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _TeacherProgressCard extends StatelessWidget {
  const _TeacherProgressCard({required this.progress});

  final TeacherQuizProgress progress;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    final students = analyticsStudentsDeduped(progress.students);
    // The summary must agree with the list under it: a completed
    // count past the roster (or below zero) reads as broken maths.
    final completed = progress.completedCount < 0
        ? 0
        : (progress.completedCount > students.length
            ? students.length
            : progress.completedCount);
    final attempts = progress.attemptsCount < 0 ? 0 : progress.attemptsCount;
    return QsCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            progress.quizTitle.trim().isEmpty
                ? 'اختبار'
                : progress.quizTitle.trim(),
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: QsType.cardTitle(t).copyWith(fontSize: 16),
          ),
          const SizedBox(height: 4),
          Text(
            progress.inClassroom
                ? 'قائمة الفصل وحالة كل طالب في الاختبار.'
                : 'الطلاب اللي حلّوا الاختبار ده فعليًا، بأحدث نتيجة لكل طالب.',
            style: QsType.small(t).copyWith(height: 1.6),
          ),
          const SizedBox(height: QsSpace.sm),
          Wrap(
            spacing: QsSpace.sm,
            runSpacing: QsSpace.sm,
            children: [
              QsPill(label: completed == 1 ? '1 خلّص' : '$completed خلّصوا'),
              QsPill(
                  label: analyticsStudentsLabel(students.length),
                  tone: QsPillTone.neutral),
              if (progress.averagePercent != null)
                QsPill(
                    label:
                        'متوسط ${qsIsolate('${progress.averagePercent!.clamp(0, 100)}%')}',
                    tone: QsPillTone.brass),
              QsPill(
                  label: analyticsAttemptsLabel(attempts),
                  tone: QsPillTone.neutral),
            ],
          ),
          const SizedBox(height: QsSpace.sm),
          if (students.isEmpty)
            Text(
              progress.inClassroom
                  ? 'الفصل لسه مفيهوش طلاب مسجلين.'
                  : 'لسه محدش حل الاختبار ده. شاركه وهيظهر هنا تقدم كل طالب.',
              style: QsType.small(t).copyWith(height: 1.6),
            )
          else
            for (var i = 0; i < students.length; i++) ...[
              if (i > 0) Divider(color: t.line, height: QsSpace.lg),
              _StudentRow(student: students[i]),
            ],
        ],
      ),
    );
  }
}

class _StudentRow extends StatelessWidget {
  const _StudentRow({required this.student});

  final TeacherStudentProgress student;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    final done = student.completed;
    final percent = analyticsStudentPercent(student);
    // A completed student has sat it at least once, whatever a
    // malformed attempts count claims.
    final attempts = student.attemptsCount < (done ? 1 : 0)
        ? (done ? 1 : 0)
        : student.attemptsCount;
    return Row(
      children: [
        QsIconTile(
          icon: done ? Icons.check_rounded : Icons.hourglass_empty_rounded,
          tone: done ? t.success : null,
          size: 38,
        ),
        const SizedBox(width: QsSpace.sm),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                student.studentName.trim().isEmpty
                    ? 'طالب'
                    : student.studentName.trim(),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: QsType.cardTitle(t)
                    .copyWith(fontSize: 14.5, color: done ? t.ink : t.inkSoft),
              ),
              const SizedBox(height: 2),
              Text(
                done
                    ? '${qsIsolate(analyticsScoreLabel(student.score ?? 0, student.totalQuestions ?? 0))} · ${analyticsAttemptsLabel(attempts)} · ${analyticsDateLabel(student.completedAt)}'
                    : 'لسه مابدأش الاختبار',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: QsType.micro(t),
              ),
            ],
          ),
        ),
        const SizedBox(width: QsSpace.sm),
        if (done)
          QsPill(
            label: qsIsolate('$percent%'),
            tone: percent >= 80 ? QsPillTone.ink : QsPillTone.brass,
          )
        else
          const QsPill(label: 'في الانتظار', tone: QsPillTone.neutral),
      ],
    );
  }
}
