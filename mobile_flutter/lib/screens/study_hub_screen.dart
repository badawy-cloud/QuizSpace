// «مذاكرتي» — the student hub: «مواد الشهر» (مادة → محاضرات/سكاشن,
// each material with its own explanations and quizzes) above
// «جدول المذاكرة» and «ملفاتي», in one destination near «اختباراتي».
//
// The plan is deterministic (see study_planner.dart): built from the
// member's own + saved quizzes, the error-bank count and per-category
// accuracy, inside the minutes a day they picked. It is saved per
// account with its inputs and «خلصتها» ticks, so it survives restarts
// and opens offline from the last snapshot the server sent. Cosmo may
// reorder it — subjects and counts only, validated as a permutation,
// falling back to the deterministic plan with an honest note.
//
// «ملفاتي» groups what is actually the member's: their quizzes, the
// saved ones, recent results and the error bank. Uploaded creation /
// Cosmo files expire (3 hours / 3 days) and no list of them exists, so
// that section says exactly that instead of faking a file list.
import 'dart:async';

import 'package:flutter/material.dart';

import '../data/quizspace_repository.dart';
import '../design/qs_motion.dart';
import '../design/qs_tokens.dart';
import '../design/qs_widgets.dart';
import '../models/inbox_models.dart';
import '../models/parity_depth3_models.dart';
import '../models/parity_depth_models.dart';
import '../models/profile_models.dart';
import '../models/study_subjects_models.dart';
import '../services/mobile_ai_service.dart';
import '../services/study_plan_store.dart';
import '../services/study_planner.dart';
import '../services/study_subjects_controller.dart';
import '../widgets/parity_widgets.dart';
import 'billing_screen.dart';
import 'daily_tasks_screen.dart';
import 'error_bank_screen.dart';
import 'mock_exam_screen.dart';
import 'quiz_solve_screen.dart';
import 'study_subject_detail_screen.dart';
import 'study_subjects_section.dart';

final _arabicText = RegExp(r'[\u0600-\u06FF]');

/// Memoised «اختباراتي + المحفوظة» refs for the planner. build() asks
/// for these on every rebuild (tab switch, «خلصتها» tick, …) and the
/// lists behind them are unbounded, so rebuilding the merged map each
/// time is pure waste: the inputs are replaced wholesale on load,
/// never mutated in place, so identity is a sound cache key.
@visibleForTesting
class StudyQuizRefsCache {
  List<QuizModel>? _own;
  List<BookmarkedQuiz>? _bookmarks;
  List<StudyQuizRef>? _snapshot;
  List<StudyQuizRef>? _cached;

  /// [own] is null only when no profile has answered yet; an empty
  /// list means it answered with no quizzes (no snapshot fallback).
  List<StudyQuizRef> resolve({
    required List<QuizModel>? own,
    required List<BookmarkedQuiz>? bookmarks,
    required List<StudyQuizRef> snapshot,
  }) {
    final cached = _cached;
    if (cached != null &&
        identical(_own, own) &&
        identical(_bookmarks, bookmarks) &&
        identical(_snapshot, snapshot)) {
      return cached;
    }
    final List<StudyQuizRef> refs;
    if (own == null && bookmarks == null) {
      refs = snapshot;
    } else {
      final bookmarkedIds = {
        for (final item in bookmarks ?? const <BookmarkedQuiz>[]) item.quizId,
      };
      final merged = <String, StudyQuizRef>{};
      for (final quiz in own ?? const <QuizModel>[]) {
        merged[quiz.id] = StudyQuizRef(
          id: quiz.id,
          title: quiz.title,
          category: quiz.category,
          questionsCount: quiz.questionsCount,
          bookmarked: bookmarkedIds.contains(quiz.id),
          own: true,
        );
      }
      for (final item in bookmarks ?? const <BookmarkedQuiz>[]) {
        final quiz = item.quiz;
        if (quiz == null || merged.containsKey(item.quizId)) continue;
        merged[item.quizId] = StudyQuizRef(
          id: item.quizId,
          title: quiz.title,
          category: quiz.category,
          questionsCount: quiz.questionsCount,
          bookmarked: true,
        );
      }
      refs = merged.values.toList(growable: false);
    }
    _own = own;
    _bookmarks = bookmarks;
    _snapshot = snapshot;
    return _cached = refs;
  }
}

class StudyHubScreen extends StatefulWidget {
  const StudyHubScreen({
    super.key,
    required this.repository,
    this.onOpenQuiz,
    this.onNavigateTab,
    this.cosmoAnswerer,
    this.store,
    this.uidOverride,
    this.todayKeyOverride,
  });

  final QuizSpaceRepository repository;

  /// Shell hook for opening a quiz; without it the screen pushes the
  /// solve screen itself.
  final ValueChanged<String>? onOpenQuiz;

  /// Shell hook for jumping to another destination ('error-bank',
  /// 'mock-exam', 'daily-tasks'); without it those screens are pushed.
  final ValueChanged<String>? onNavigateTab;

  /// Injectable for tests; the app uses the real Cosmo route.
  final CosmoAnswerer? cosmoAnswerer;
  final StudyPlanStore? store;
  final String? uidOverride;
  final String? todayKeyOverride;

  @override
  State<StudyHubScreen> createState() => _StudyHubScreenState();
}

class _StudyHubScreenState extends State<StudyHubScreen> {
  late final StudyPlanStore _store = widget.store ?? StudyPlanStore();
  late final String _todayKey =
      widget.todayKeyOverride ?? cairoTodayKey(DateTime.now().toUtc());

  /// Subjects of the Cairo month the hub opened in; shared with the
  /// subject detail screen so both read the same tree.
  late final StudySubjectsController _subjects = StudySubjectsController(
    repository: widget.repository,
    uid: widget.uidOverride ?? widget.repository.currentUser?.uid ?? '',
    month: _todayKey.substring(0, 7),
  );

  String _uid = '';
  StudyHubState _state = const StudyHubState();
  bool _stateLoaded = false;

  ProfileModel? _profile;
  List<BookmarkedQuiz>? _bookmarks;
  List<ErrorBankItem>? _errors;
  AnalyticsDepth? _analytics;
  bool _profileFailed = false;
  bool _bookmarksFailed = false;
  bool _errorsFailed = false;
  bool _analyticsFailed = false;
  bool _loading = true;
  int _loadGeneration = 0;

  final _quizRefsCache = StudyQuizRefsCache();

  /// One identical widget instance for the subjects shelf: plan-tab
  /// setStates (ticks, tab switches) then skip rebuilding the whole
  /// shelf — it still rebuilds itself when its controller notifies.
  late final Widget _subjectsSection = StudySubjectsSection(
    controller: _subjects,
    onOpenSubject: _openSubject,
    onUpgrade: _openBilling,
  );

  int _tab = 0;
  bool _cosmoBusy = false;
  String? _cosmoNote;
  DateTime? _lastOpenAt;

  @override
  void initState() {
    super.initState();
    _uid = widget.uidOverride ?? widget.repository.currentUser?.uid ?? '';
    unawaited(_subjects.start());
    _bootstrap();
  }

  @override
  void dispose() {
    _subjects.dispose();
    super.dispose();
  }

  void _openSubject(StudySubject subject) {
    Navigator.of(context).push(
      QsRoute(
        builder: (_) => StudySubjectDetailScreen(
          controller: _subjects,
          subjectId: subject.id,
          onOpenQuiz: _openQuiz,
          cosmoAnswerer: widget.cosmoAnswerer,
          ownQuizzes: _profile?.createdQuizzes ?? const [],
          onUpgrade: _openBilling,
        ),
      ),
    );
  }

  void _openBilling() {
    final hook = widget.onNavigateTab;
    if (hook != null) {
      hook('billing');
      return;
    }
    Navigator.of(context).push(
      QsRoute(
        builder: (_) => Scaffold(
          appBar: AppBar(title: const Text('الباقات')),
          body: BillingScreen(repository: widget.repository),
        ),
      ),
    );
  }

  /// Polls briefly for the Firebase session to restore. Returns ''
  /// if it never settles in the window — the next load retries, and
  /// nothing is ever keyed by the app uid in the meantime.
  Future<String> _waitForFirebaseUid() async {
    for (var attempt = 0; attempt < 20; attempt++) {
      final uid =
          widget.uidOverride ?? widget.repository.currentUser?.uid ?? '';
      if (uid.trim().isNotEmpty) return uid.trim();
      if (!mounted) return '';
      await Future<void>.delayed(const Duration(milliseconds: 250));
    }
    return '';
  }

  Future<void> _bootstrap() async {
    final saved = await _store.load(_uid);
    if (!mounted) return;
    setState(() {
      _state = saved;
      _stateLoaded = true;
    });
    await _load();
  }

  Future<void> _load() async {
    final generation = ++_loadGeneration;
    if (mounted) setState(() => _loading = true);

    Future<T?> attempt<T>(Future<T> future) async {
      try {
        return await future;
      } catch (_) {
        return null;
      }
    }

    final results = await Future.wait<Object?>([
      attempt(widget.repository.loadOwnProfile()),
      attempt(widget.repository.loadBookmarks()),
      attempt(widget.repository.loadErrorBank()),
      attempt(widget.repository.loadAnalyticsDepth(limit: 30)),
    ]);
    if (!mounted || generation != _loadGeneration) return;

    final profile = results[0] as ProfileModel?;
    final bookmarks = results[1] as BookmarksResult?;
    final errors = results[2] as List<ErrorBankItem>?;
    final analytics = results[3] as AnalyticsDepth?;

    // The saved plan and subjects are keyed by the Firebase uid
    // only. This used to fall back to profile.id (the app uid) when
    // Firebase was not ready at first frame, splitting one account's
    // «مذاكرتي» across two namespaces depending on which uid won the
    // race. Wait for the Firebase uid instead; until it settles the
    // stores read and write nothing.
    if (_uid.isEmpty && profile != null) {
      final settled = await _waitForFirebaseUid();
      if (!mounted || generation != _loadGeneration) return;
      if (settled.isNotEmpty) {
        _uid = settled;
        unawaited(_subjects.setUid(_uid));
        final saved = await _store.load(_uid);
        if (!mounted || generation != _loadGeneration) return;
        if (saved.plan != null || saved.hasSnapshot) _state = saved;
      }
    }

    setState(() {
      _profile = profile ?? _profile;
      _bookmarks = bookmarks?.items ?? _bookmarks;
      _errors = errors ?? _errors;
      _analytics = analytics ?? _analytics;
      _profileFailed = profile == null;
      _bookmarksFailed = bookmarks == null;
      _errorsFailed = errors == null;
      _analyticsFailed = analytics == null;
      _loading = false;
    });

    // Refresh the offline snapshot from whatever actually answered.
    if (profile != null || bookmarks != null) {
      _state = _state.copyWith(
        snapshotQuizzes: _quizRefs(),
        snapshotErrorBankCount: errors?.length ?? _state.snapshotErrorBankCount,
        snapshotCategoryStats:
            analytics == null ? _state.snapshotCategoryStats : _stats(),
        snapshotAt: DateTime.now(),
      );
    } else if (errors != null || analytics != null) {
      _state = _state.copyWith(
        snapshotErrorBankCount: errors?.length ?? _state.snapshotErrorBankCount,
        snapshotCategoryStats:
            analytics == null ? _state.snapshotCategoryStats : _stats(),
        snapshotAt: DateTime.now(),
      );
    }

    // First visit (or a week that already passed): build the plan so
    // «النهاردة هتذاكر» is never an empty promise.
    final plan = _state.plan;
    if (plan == null || plan.isExpiredOn(_todayKey)) {
      _regenerate(keepDone: false);
    } else {
      _persist();
    }
  }

  /// Live data when it answered, the saved snapshot when it did not.
  bool get _usingSnapshot =>
      _profileFailed && _bookmarksFailed && _state.hasSnapshot;

  List<StudyQuizRef> _quizRefs() => _quizRefsCache.resolve(
        own: _profile?.createdQuizzes,
        bookmarks: _bookmarks,
        snapshot: _state.snapshotQuizzes,
      );

  List<StudyCategoryStat> _stats() {
    final analytics = _analytics;
    if (analytics == null) return _state.snapshotCategoryStats;
    return [
      for (final category in analytics.categories)
        StudyCategoryStat(
          category: category.category,
          attempts: category.attempts,
          accuracy: category.accuracy,
        ),
    ];
  }

  StudyPlannerInput _plannerInput() => StudyPlannerInput(
        minutesPerDay: _state.minutesPerDay,
        todayKey: _todayKey,
        examDateKey: _state.examDateKey,
        quizzes: _quizRefs(),
        errorBankCount: _errors?.length ?? _state.snapshotErrorBankCount,
        categoryStats: _stats(),
      );

  void _regenerate({bool keepDone = true}) {
    final plan = buildStudyPlan(_plannerInput());
    final validIds = plan.allItems.map((item) => item.id).toSet();
    setState(() {
      _state = _state.copyWith(
        plan: plan,
        doneItemIds:
            keepDone ? _state.doneItemIds.intersection(validIds) : const {},
      );
      _cosmoNote = null;
    });
    _persist();
  }

  void _persist() {
    unawaited(_store.save(_uid, _state));
  }

  void _toggleDone(StudyPlanItem item, bool done) {
    final next = {..._state.doneItemIds};
    if (done) {
      next.add(item.id);
    } else {
      next.remove(item.id);
    }
    setState(() => _state = _state.copyWith(doneItemIds: next));
    _persist();
  }

  void _openQuiz(String quizId) {
    final now = DateTime.now();
    if (_lastOpenAt != null &&
        now.difference(_lastOpenAt!) < const Duration(milliseconds: 800)) {
      return;
    }
    _lastOpenAt = now;
    final hook = widget.onOpenQuiz;
    if (hook != null) {
      hook(quizId);
      return;
    }
    Navigator.of(context).push(
      QsRoute(
        builder: (_) =>
            QuizSolveScreen(repository: widget.repository, quizId: quizId),
      ),
    );
  }

  void _openDestination(String tabId) {
    final hook = widget.onNavigateTab;
    if (hook != null) {
      hook(tabId);
      return;
    }
    final Widget page = switch (tabId) {
      'error-bank' => ErrorBankScreen(repository: widget.repository),
      'mock-exam' => MockExamScreen(repository: widget.repository),
      _ => DailyTasksScreen(repository: widget.repository),
    };
    Navigator.of(context).push(
      QsRoute(
        builder: (_) => Scaffold(
          appBar: AppBar(
            title: Text(switch (tabId) {
              'error-bank' => 'بنك الأخطاء',
              'mock-exam' => 'امتحان تجريبي',
              _ => 'مهامي اليومية',
            }),
          ),
          body: page,
        ),
      ),
    );
  }

  void _openItem(StudyPlanItem item) {
    switch (item.kind) {
      case StudyItemKind.quiz:
        final quizId = item.quizId;
        if (quizId != null && quizId.isNotEmpty) _openQuiz(quizId);
      case StudyItemKind.errorReview:
        _openDestination('error-bank');
      case StudyItemKind.mockExam:
        _openDestination('mock-exam');
      case StudyItemKind.dailyTasks:
        _openDestination('daily-tasks');
    }
  }

  Future<void> _pickExamDate() async {
    final today = parseStudyDateKey(_todayKey) ?? DateTime.now();
    final current = parseStudyDateKey(_state.examDateKey);
    final picked = await showDatePicker(
      context: context,
      initialDate: current ?? today.add(const Duration(days: 7)),
      firstDate: today,
      lastDate: today.add(const Duration(days: 365)),
      helpText: 'يوم الامتحان',
      cancelText: 'إلغاء',
      confirmText: 'تمام',
    );
    if (picked == null || !mounted) return;
    setState(() => _state = _state.copyWith(examDateKey: studyDateKey(picked)));
    _regenerate();
  }

  Future<void> _askCosmo() async {
    final plan = _state.plan;
    if (plan == null || _cosmoBusy) return;
    setState(() {
      _cosmoBusy = true;
      _cosmoNote = null;
    });
    try {
      final answerer = widget.cosmoAnswerer ?? MobileAiService();
      final reply = await answerer.ask(
        buildCosmoPlanPrompt(plan: plan, input: _plannerInput()),
        options: const CosmoChatOptions(mode: CosmoMode.instant),
      );
      if (!mounted) return;
      final reordered = applyCosmoOrder(plan, reply);
      if (reordered == null) {
        setState(() {
          _cosmoBusy = false;
          _cosmoNote =
              'كوزمو رد بترتيب مش سليم، فسبنا جدولك زي ما هو من غير تغيير.';
        });
        return;
      }
      setState(() {
        _cosmoBusy = false;
        _state = _state.copyWith(plan: reordered);
        _cosmoNote = 'كوزمو ظبط ترتيب الجلسات. علامات «خلصتها» زي ما هي.';
      });
      _persist();
    } catch (error) {
      if (!mounted) return;
      final message = error.toString().replaceFirst('Exception: ', '');
      final arabic = _arabicText.hasMatch(message);
      setState(() {
        _cosmoBusy = false;
        _cosmoNote = arabic
            ? 'كوزمو مقدرش يظبط الجدول دلوقتي: $message جدولك الحالي زي ما هو.'
            : 'كوزمو مقدرش يظبط الجدول دلوقتي — يمكن الحصة أو الاتصال. جدولك الحالي زي ما هو.';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    return QsPaper(
      child: RefreshIndicator(
        onRefresh: () async {
          await Future.wait([_load(), _subjects.refresh()]);
        },
        color: t.accent,
        backgroundColor: t.paperRaised,
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.fromLTRB(
            QsSpace.page,
            QsSpace.lg,
            QsSpace.page,
            QsSpace.xl,
          ),
          children: [
            const ParityHeader(
              icon: Icons.school_rounded,
              title: 'مذاكرتي',
              subtitle: 'مواد شهرك بمحاضراتها وسكاشنها، وجدول أسبوعك وملفاتك.',
            ),
            const SizedBox(height: QsSpace.md),
            _subjectsSection,
            const SizedBox(height: QsSpace.lg),
            QsSegmentedTabs(
              labels: const ['جدول المذاكرة', 'ملفاتي'],
              icons: const [Icons.calendar_month_rounded, Icons.folder_rounded],
              selectedIndex: _tab,
              onSelect: (index) => setState(() => _tab = index),
            ),
            const SizedBox(height: QsSpace.md),
            if (_usingSnapshot) ...[
              _NoteCard(
                icon: Icons.hourglass_empty_rounded,
                text:
                    'مش قادرين نوصل للسيرفر دلوقتي، فدي آخر بيانات محفوظة عندك على الجهاز. جدولك وعلاماتك شغالين عادي.',
              ),
              const SizedBox(height: QsSpace.md),
            ],
            if (!_stateLoaded || (_loading && _state.plan == null))
              const QsCatalogSkeleton(cards: 3, label: 'نجهّز مذاكرتك…')
            else if (_tab == 0)
              _PlanTab(
                state: _state,
                todayKey: _todayKey,
                cosmoBusy: _cosmoBusy,
                cosmoNote: _cosmoNote,
                hasQuizzes: _quizRefs().isNotEmpty,
                onMinutes: (minutes) {
                  setState(
                    () => _state = _state.copyWith(minutesPerDay: minutes),
                  );
                  _regenerate();
                },
                onPickExamDate: _pickExamDate,
                onClearExamDate: () {
                  setState(() => _state = _state.copyWith(clearExamDate: true));
                  _regenerate();
                },
                onRegenerate: () => _regenerate(),
                onAskCosmo: _askCosmo,
                onToggleDone: _toggleDone,
                onOpenItem: _openItem,
              )
            else
              _FilesTab(
                profile: _profile,
                bookmarks: _bookmarks,
                errors: _errors,
                analytics: _analytics,
                profileFailed: _profileFailed,
                bookmarksFailed: _bookmarksFailed,
                errorsFailed: _errorsFailed,
                analyticsFailed: _analyticsFailed,
                snapshotQuizzes:
                    _usingSnapshot ? _state.snapshotQuizzes : const [],
                snapshotErrorCount: _state.snapshotErrorBankCount,
                onOpenQuiz: _openQuiz,
                onOpenErrorBank: () => _openDestination('error-bank'),
                onRetry: _load,
              ),
          ],
        ),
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
    return QsCard(
      padding: const EdgeInsets.all(QsSpace.md),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 20, color: t.inkSoft),
          const SizedBox(width: QsSpace.sm),
          Expanded(child: Text(text, style: QsType.small(t))),
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------------
// جدول المذاكرة
// ---------------------------------------------------------------------

class _PlanTab extends StatelessWidget {
  const _PlanTab({
    required this.state,
    required this.todayKey,
    required this.cosmoBusy,
    required this.cosmoNote,
    required this.hasQuizzes,
    required this.onMinutes,
    required this.onPickExamDate,
    required this.onClearExamDate,
    required this.onRegenerate,
    required this.onAskCosmo,
    required this.onToggleDone,
    required this.onOpenItem,
  });

  final StudyHubState state;
  final String todayKey;
  final bool cosmoBusy;
  final String? cosmoNote;
  final bool hasQuizzes;
  final ValueChanged<int> onMinutes;
  final VoidCallback onPickExamDate;
  final VoidCallback onClearExamDate;
  final VoidCallback onRegenerate;
  final VoidCallback onAskCosmo;
  final void Function(StudyPlanItem item, bool done) onToggleDone;
  final ValueChanged<StudyPlanItem> onOpenItem;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    final plan = state.plan;
    final today = plan?.dayFor(todayKey);
    final exam = parseStudyDateKey(state.examDateKey);
    final todayDate = parseStudyDateKey(todayKey);
    final examInDays = (exam != null && todayDate != null)
        ? exam.difference(todayDate).inDays
        : null;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const QsSectionHeader(
          title: 'هتذاكر قد إيه في اليوم؟',
          subtitle: 'الجدول بيتبني من اختباراتك والمحفوظة وبنك أخطائك، '
              'والمواد الأضعف بتتقدم.',
        ),
        const SizedBox(height: QsSpace.sm),
        QsFilterChips(
          labels: const ['30 دقيقة', '60 دقيقة', '90 دقيقة'],
          selected: '${state.minutesPerDay} دقيقة',
          onSelect: (label) => onMinutes(int.parse(label.split(' ').first)),
        ),
        const SizedBox(height: QsSpace.sm),
        Row(
          children: [
            Expanded(
              child: QsQuietButton(
                label: examInDays == null
                    ? 'حدد يوم الامتحان (اختياري)'
                    : examInDays == 0
                        ? 'الامتحان النهاردة'
                        : 'الامتحان بعد $examInDays يوم',
                icon: Icons.event_rounded,
                onPressed: onPickExamDate,
              ),
            ),
            if (state.examDateKey != null) ...[
              const SizedBox(width: QsSpace.sm),
              SizedBox(
                width: 90,
                child: QsGhostButton(label: 'شيله', onPressed: onClearExamDate),
              ),
            ],
          ],
        ),
        const SizedBox(height: QsSpace.md),
        if (!hasQuizzes) ...[
          const _NoteCard(
            icon: Icons.menu_book_outlined,
            text: 'لسه مفيش اختبارات عندك ولا محفوظة، فالجدول دلوقتي '
                'مراجعة أخطاء ومهام وامتحان تجريبي بس. اعمل اختبار أو '
                'احفظ واحد وهيتوزع في جدولك.',
          ),
          const SizedBox(height: QsSpace.md),
        ],
        if (today != null) ...[
          Text('النهاردة هتذاكر:', style: QsType.section(t)),
          const SizedBox(height: 2),
          Text(
            '${studyWeekdayName(todayKey)} • حوالي ${today.totalMinutes} دقيقة',
            style: QsType.small(t),
          ),
          const SizedBox(height: QsSpace.sm),
          for (final item in today.items)
            Padding(
              padding: const EdgeInsets.only(bottom: QsSpace.sm),
              child: _PlanItemCard(
                item: item,
                done: state.doneItemIds.contains(item.id),
                onToggleDone: (done) => onToggleDone(item, done),
                onOpen: () => onOpenItem(item),
              ),
            ),
        ],
        const SizedBox(height: QsSpace.sm),
        QsPrimaryButton(
          label: 'خلي كوزمو يظبط الجدول',
          icon: Icons.auto_fix_high_rounded,
          busy: cosmoBusy,
          onPressed: plan == null ? null : onAskCosmo,
        ),
        const SizedBox(height: 6),
        Text(
          'بيتحسب طلب كوزمو عادي من حصتك، وبيبعتله المواد والأعداد بس — '
          'من غير أسئلة ولا إجابات.',
          textAlign: TextAlign.center,
          style: QsType.micro(t),
        ),
        if (plan != null && plan.cosmoRationale.isNotEmpty) ...[
          const SizedBox(height: QsSpace.md),
          _NoteCard(
            icon: Icons.auto_fix_high_rounded,
            text: 'كوزمو قال: ${plan.cosmoRationale}',
          ),
        ],
        if (cosmoNote != null) ...[
          const SizedBox(height: QsSpace.md),
          _NoteCard(icon: Icons.insights_rounded, text: cosmoNote!),
        ],
        const SizedBox(height: QsSpace.lg),
        Row(
          children: [
            Expanded(child: Text('جدول الأسبوع', style: QsType.section(t))),
            SizedBox(
              width: 160,
              child: QsGhostButton(
                label: 'ابنيه من جديد',
                icon: Icons.refresh_rounded,
                onPressed: onRegenerate,
              ),
            ),
          ],
        ),
        const SizedBox(height: QsSpace.sm),
        if (plan == null)
          const _NoteCard(
            icon: Icons.calendar_month_rounded,
            text: 'لسه مفيش جدول. اختار دقايقك وهيتبني على طول.',
          )
        else
          for (final day in plan.days)
            if (day.dateKey != todayKey)
              Padding(
                padding: const EdgeInsets.only(bottom: QsSpace.md),
                child: _PlanDayCard(
                  day: day,
                  doneItemIds: state.doneItemIds,
                  onToggleDone: onToggleDone,
                  onOpenItem: onOpenItem,
                ),
              ),
      ],
    );
  }
}

class _PlanDayCard extends StatelessWidget {
  const _PlanDayCard({
    required this.day,
    required this.doneItemIds,
    required this.onToggleDone,
    required this.onOpenItem,
  });

  final StudyPlanDay day;
  final Set<String> doneItemIds;
  final void Function(StudyPlanItem item, bool done) onToggleDone;
  final ValueChanged<StudyPlanItem> onOpenItem;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    final date = parseStudyDateKey(day.dateKey);
    return QsCard(
      padding: const EdgeInsets.all(QsSpace.md),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  date == null
                      ? studyWeekdayName(day.dateKey)
                      : '${studyWeekdayName(day.dateKey)} ${date.day}/${date.month}',
                  style: QsType.cardTitle(t),
                ),
              ),
              QsPill(label: '${day.totalMinutes} دقيقة'),
            ],
          ),
          const SizedBox(height: QsSpace.sm),
          for (final item in day.items)
            _PlanItemRow(
              item: item,
              done: doneItemIds.contains(item.id),
              onToggleDone: (done) => onToggleDone(item, done),
              onOpen: () => onOpenItem(item),
            ),
        ],
      ),
    );
  }
}

class _PlanItemCard extends StatelessWidget {
  const _PlanItemCard({
    required this.item,
    required this.done,
    required this.onToggleDone,
    required this.onOpen,
  });

  final StudyPlanItem item;
  final bool done;
  final ValueChanged<bool> onToggleDone;
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) {
    return QsCard(
      padding: const EdgeInsets.symmetric(
        horizontal: QsSpace.sm,
        vertical: QsSpace.xs,
      ),
      onTap: onOpen,
      semanticLabel: item.title,
      child: _PlanItemRow(
        item: item,
        done: done,
        onToggleDone: onToggleDone,
        onOpen: onOpen,
      ),
    );
  }
}

class _PlanItemRow extends StatelessWidget {
  const _PlanItemRow({
    required this.item,
    required this.done,
    required this.onToggleDone,
    required this.onOpen,
  });

  final StudyPlanItem item;
  final bool done;
  final ValueChanged<bool> onToggleDone;
  final VoidCallback onOpen;

  IconData get _icon => switch (item.kind) {
        StudyItemKind.errorReview => Icons.fact_check_rounded,
        StudyItemKind.quiz => Icons.play_arrow_rounded,
        StudyItemKind.mockExam => Icons.timer_rounded,
        StudyItemKind.dailyTasks => Icons.task_alt_rounded,
      };

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    return Row(
      children: [
        Checkbox(
          value: done,
          onChanged: (value) => onToggleDone(value ?? false),
          activeColor: t.primaryFill,
          checkColor: t.onPrimary,
          semanticLabel: 'خلصتها: ${item.title}',
        ),
        QsIconTile(icon: _icon, size: 36),
        const SizedBox(width: QsSpace.sm),
        Expanded(
          child: InkWell(
            onTap: onOpen,
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: QsSpace.xs),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    item.title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: QsType.body(t).copyWith(
                      color: done ? t.inkFaint : t.ink,
                      decoration: done ? TextDecoration.lineThrough : null,
                    ),
                  ),
                  if (item.subtitle.isNotEmpty)
                    Text(
                      item.subtitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: QsType.micro(t),
                    ),
                ],
              ),
            ),
          ),
        ),
        const SizedBox(width: QsSpace.xs),
        QsPill(label: '${item.minutes} د'),
      ],
    );
  }
}

// ---------------------------------------------------------------------
// ملفاتي
// ---------------------------------------------------------------------

class _FilesTab extends StatelessWidget {
  const _FilesTab({
    required this.profile,
    required this.bookmarks,
    required this.errors,
    required this.analytics,
    required this.profileFailed,
    required this.bookmarksFailed,
    required this.errorsFailed,
    required this.analyticsFailed,
    required this.snapshotQuizzes,
    required this.snapshotErrorCount,
    required this.onOpenQuiz,
    required this.onOpenErrorBank,
    required this.onRetry,
  });

  final ProfileModel? profile;
  final List<BookmarkedQuiz>? bookmarks;
  final List<ErrorBankItem>? errors;
  final AnalyticsDepth? analytics;
  final bool profileFailed;
  final bool bookmarksFailed;
  final bool errorsFailed;
  final bool analyticsFailed;
  final List<StudyQuizRef> snapshotQuizzes;
  final int snapshotErrorCount;
  final ValueChanged<String> onOpenQuiz;
  final VoidCallback onOpenErrorBank;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final own = profile?.createdQuizzes ?? const <QuizModel>[];
    final saved = bookmarks ?? const <BookmarkedQuiz>[];
    final attempts = analytics?.attempts ?? const <AnalyticsAttempt>[];
    final snapshotOwn = [
      for (final quiz in snapshotQuizzes)
        if (quiz.own) quiz,
    ];
    final snapshotSaved = [
      for (final quiz in snapshotQuizzes)
        if (!quiz.own && quiz.bookmarked) quiz,
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _FilesSection(
          title: 'اختباراتي',
          count: own.isNotEmpty ? own.length : snapshotOwn.length,
          failed: profileFailed && snapshotOwn.isEmpty,
          emptyText: 'لسه معملتش اختبارات. اللي هتعمله هيظهر هنا.',
          onRetry: onRetry,
          children: [
            for (final quiz in own.take(8))
              _QuizRow(
                title: quiz.title,
                subtitle: [
                  quiz.category,
                  if (quiz.questionsCount > 0) '${quiz.questionsCount} سؤال',
                ].join(' • '),
                onTap: () => onOpenQuiz(quiz.id),
              ),
            for (final quiz in snapshotOwn.take(8))
              _QuizRow(
                title: quiz.title,
                subtitle: quiz.category,
                onTap: () => onOpenQuiz(quiz.id),
              ),
            if (own.length > 8)
              _MoreNote(text: 'و${own.length - 8} كمان في «اختباراتي».'),
          ],
        ),
        _FilesSection(
          title: 'المحفوظة',
          count: saved.isNotEmpty ? saved.length : snapshotSaved.length,
          failed: bookmarksFailed && snapshotSaved.isEmpty,
          emptyText: 'لسه محفظتش حاجة. علامة الحفظ على أي اختبار '
              'هتجيبه هنا.',
          onRetry: onRetry,
          children: [
            for (final item in saved.take(8))
              if (item.quiz == null)
                _QuizRow(
                  title: 'اختبار اتحذف أو بقى خاص',
                  subtitle: 'لسه في المحفوظة عندك',
                  onTap: null,
                )
              else
                _QuizRow(
                  title: item.quiz!.title,
                  subtitle: [
                    item.quiz!.category,
                    if (item.quiz!.questionsCount > 0)
                      '${item.quiz!.questionsCount} سؤال',
                  ].join(' • '),
                  onTap: () => onOpenQuiz(item.quizId),
                ),
            for (final quiz in snapshotSaved.take(8))
              _QuizRow(
                title: quiz.title,
                subtitle: quiz.category,
                onTap: () => onOpenQuiz(quiz.id),
              ),
            if (saved.length > 8)
              _MoreNote(text: 'و${saved.length - 8} كمان في «المحفوظة».'),
          ],
        ),
        _FilesSection(
          title: 'آخر نتائجك',
          count: attempts.length,
          failed: analyticsFailed,
          emptyText: profile != null && profile!.completions.isNotEmpty
              ? 'حلّيت ${profile!.quizzesTaken} اختبار بدقة '
                  '${profile!.accuracy}%، بس تفاصيل آخر النتائج مش '
                  'متاحة دلوقتي.'
              : 'لسه مفيش نتائج. أول اختبار هتحله هيظهر هنا.',
          onRetry: onRetry,
          children: [
            for (final attempt in attempts.take(8))
              _QuizRow(
                title: attempt.quizTitle,
                subtitle: [
                  attempt.category,
                  '${attempt.score}/${attempt.totalQuestions}',
                  '${attempt.percent}%',
                ].join(' • '),
                onTap: attempt.quizId.isEmpty
                    ? null
                    : () => onOpenQuiz(attempt.quizId),
              ),
          ],
        ),
        const SizedBox(height: QsSpace.md),
        QsCard(
          onTap: onOpenErrorBank,
          semanticLabel: 'بنك الأخطاء',
          child: Row(
            children: [
              const QsIconTile(icon: Icons.fact_check_rounded, size: 44),
              const SizedBox(width: QsSpace.sm),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('بنك الأخطاء', style: QsType.cardTitle(context.qs)),
                    Text(
                      errorsFailed
                          ? 'تعذر تحميله دلوقتي — اضغط عشان تفتحه وتحاول من هناك.'
                          : (errors?.length ?? snapshotErrorCount) == 0
                              ? 'فاضي — مفيش أسئلة غلط مستنياك.'
                              : '${errors?.length ?? snapshotErrorCount} سؤال غلطت فيه ومستني مراجعة.',
                      style: QsType.small(context.qs),
                    ),
                  ],
                ),
              ),
              Icon(Icons.chevron_left_rounded, color: context.qs.inkFaint),
            ],
          ),
        ),
        const SizedBox(height: QsSpace.md),
        const QsSectionHeader(title: 'الملفات المرفوعة مؤقتة'),
        const SizedBox(height: QsSpace.sm),
        const _NoteCard(
          icon: Icons.folder_rounded,
          text: 'الملفات اللي بترفعها عشان تعمل منها اختبار بتتمسح '
              'بعد 3 ساعات، وملفات كوزمو بعد 3 أيام، فمش بتتخزن هنا '
              'ولا ليها قائمة. الاختبارات اللي اتعملت منها موجودة في '
              '«اختباراتي» فوق.',
        ),
      ],
    );
  }
}

class _FilesSection extends StatelessWidget {
  const _FilesSection({
    required this.title,
    required this.count,
    required this.failed,
    required this.emptyText,
    required this.onRetry,
    required this.children,
  });

  final String title;
  final int count;
  final bool failed;
  final String emptyText;
  final VoidCallback onRetry;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: QsSpace.md),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(child: QsSectionHeader(title: title)),
              if (count > 0) QsPill(label: '$count'),
            ],
          ),
          const SizedBox(height: QsSpace.sm),
          if (failed)
            _NoteCard(
              icon: Icons.error_outline_rounded,
              text: 'تعذر تحميل «$title» دلوقتي. اسحب لتحت عشان تحدّث.',
            )
          else if (children.isEmpty)
            _NoteCard(icon: Icons.menu_book_outlined, text: emptyText)
          else
            QsCard(
              padding: const EdgeInsets.symmetric(
                horizontal: QsSpace.md,
                vertical: QsSpace.xs,
              ),
              child: Column(children: children),
            ),
        ],
      ),
    );
  }
}

class _QuizRow extends StatelessWidget {
  const _QuizRow({
    required this.title,
    required this.subtitle,
    required this.onTap,
  });

  final String title;
  final String subtitle;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: QsSpace.sm),
        child: Row(
          children: [
            const QsIconTile(icon: Icons.menu_book_rounded, size: 36),
            const SizedBox(width: QsSpace.sm),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: QsType.body(t),
                  ),
                  if (subtitle.isNotEmpty)
                    Text(
                      subtitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: QsType.micro(t),
                    ),
                ],
              ),
            ),
            if (onTap != null)
              Icon(Icons.chevron_left_rounded, color: t.inkFaint),
          ],
        ),
      ),
    );
  }
}

class _MoreNote extends StatelessWidget {
  const _MoreNote({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: QsSpace.sm),
      child: Text(text, style: QsType.micro(context.qs)),
    );
  }
}
