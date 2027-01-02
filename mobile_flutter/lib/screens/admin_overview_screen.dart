import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../data/quizspace_repository.dart';
import '../design/qs_motion.dart';
import '../design/qs_tokens.dart';
import '../design/qs_widgets.dart';
import '../models/admin_models.dart';
import 'admin_broadcast_screen.dart';
import 'admin_essay_screen.dart';
import 'admin_payments_screen.dart';
import 'admin_quiz_editor_screen.dart';
import 'admin_reports_screen.dart';
import 'admin_widgets.dart';

/// How many keyless questions one page of the worklist shows. The server
/// returns up to fifty; the rest wait behind «عرض المزيد» instead of
/// making the overview a mile long.
const int _problemsPageSize = 8;

/// What stays on the website, named exactly with its reason. The
/// phone now carries the daily queues (essay grading, payment and
/// store approvals, content reports, broadcast, maintenance); these
/// are the desks that need a wide screen, bulk tools, or a permission
/// contract of their own before they can live here honestly.
const List<(String, String)> _webOnlyAreas = [
  ('إدارة المستخدمين والحظر', 'بحث وتصفية وإيقاف حسابات على نطاق واسع'),
  (
    'خطط الاشتراك والكوبونات والعروض',
    'تحرير أسعار ومدد وأكواد، مش قرار قبول/رفض'
  ),
  ('مراقبة الفصول الدراسية', 'تتبع فصول وأعضاء من غير ما تكون معلمها'),
  ('مراقبة الذكاء الاصطناعي', 'سجلات ورسوم أداء محتاجة شاشة واسعة'),
  ('كتالوج المكافآت والإطارات', 'تحرير منتجات وأسعار وصور'),
  ('شارات التحقق', 'مراجعة طلبات توثيق بمرفقات'),
  ('بوابة تسجيل الأعضاء', 'معروضة هنا للقراءة، والتبديل من الموقع'),
  ('إصدارات التطبيق', 'نشر ومتابعة نسخ الأندرويد'),
];

/// The admin's home screen (the server has one admin flag,
/// `users.is_admin` — no super-admin tier to name): the platform
/// numbers, and the work that is
/// actually waiting. A keyless objective question is the one admin job the
/// server cannot settle by itself, so the list sits here and opens the editor
/// on the quiz it belongs to.
class AdminOverviewScreen extends StatefulWidget {
  const AdminOverviewScreen({super.key, required this.repository});

  final QuizSpaceRepository repository;

  @override
  State<AdminOverviewScreen> createState() => _AdminOverviewScreenState();
}

class _AdminOverviewScreenState extends State<AdminOverviewScreen> {
  AdminOverview? _overview;
  AdminQueueCounts? _queues;
  List<Map<String, dynamic>> _problems = const [];
  bool _loading = true;
  String? _error;

  /// A refresh failed over the last good numbers: they stay, labelled
  /// stale, instead of silently posing as current.
  bool _stale = false;
  String? _problemsError;
  int _visibleProblems = _problemsPageSize;

  /// Bumped by every load: overlapping refreshes (pull, button,
  /// returning from a queue) used to land in network order, so an
  /// older answer could overwrite newer numbers — or the previous
  /// account's, after a switch.
  int _loadGeneration = 0;

  /// One pushed desk at a time: a double tap stacked two copies of
  /// the same queue, each with its own loaded rows.
  bool _opening = false;

  /// The load currently running, and whether another was asked for
  /// while it ran. A double tap on refresh (or pull-plus-button)
  /// used to start a second full load beside the first — three more
  /// admin requests racing the same numbers. Now the extra ask is
  /// remembered and runs once, after the current load lands, so a
  /// return-from-queue reload asked for mid-refresh is not lost.
  Future<void>? _loadInFlight;
  bool _loadQueued = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() {
    final inFlight = _loadInFlight;
    if (inFlight != null) {
      _loadQueued = true;
      return inFlight;
    }
    final future = _loadLoop();
    _loadInFlight = future;
    return future.whenComplete(() {
      if (identical(_loadInFlight, future)) _loadInFlight = null;
    });
  }

  Future<void> _loadLoop() async {
    // A queued rerun belongs to the account that asked for it: after
    // a switch it must not fire admin reads as whoever holds the
    // phone now (the guard closes the screen, but the request would
    // still go out under the new account).
    final uid = widget.repository.currentUser?.uid ?? '';
    do {
      _loadQueued = false;
      await _loadOnce();
    } while (_loadQueued &&
        mounted &&
        (widget.repository.currentUser?.uid ?? '') == uid);
  }

  /// First load shows the skeleton; a refresh (pull or button) keeps the
  /// numbers on screen and rolls the odometers to the new values.
  Future<void> _loadOnce() async {
    final generation = ++_loadGeneration;
    final uid = widget.repository.currentUser?.uid ?? '';
    bool current() =>
        mounted &&
        generation == _loadGeneration &&
        (widget.repository.currentUser?.uid ?? '') == uid;
    if (_overview == null) {
      setState(() {
        _loading = true;
        _error = null;
      });
    }
    try {
      final overview = await widget.repository.loadAdminOverview();
      if (current()) {
        setState(() {
          _overview = overview;
          _error = null;
          _stale = false;
        });
      }
    } catch (error) {
      if (current()) {
        setState(() {
          // Through adminErrorText like every queue: the raw
          // exception message could be a bare server code or an
          // untranslated English sentence on the panel's front door.
          _error = adminErrorText(error,
              'تعذر تحميل لوحة الإدارة. اسحب لتحت أو اضغط إعادة المحاولة.');
          _stale = _overview != null;
        });
      }
    } finally {
      if (current()) setState(() => _loading = false);
    }
    if (!current()) return;
    try {
      final problems = await widget.repository.loadAdminQuizKeyProblems();
      if (current()) {
        setState(() {
          _problems = problems;
          _problemsError = null;
          // Clamp to what is left instead of snapping back to the
          // first page: fixing questions in the editor shrinks the
          // list, and the admin returning to it lost their place.
          if (_visibleProblems > problems.length) {
            _visibleProblems = problems.length < _problemsPageSize
                ? _problemsPageSize
                : problems.length;
          }
        });
      }
    } catch (error) {
      if (current()) {
        setState(() => _problemsError = adminErrorText(
            error, 'تعذر تحميل الأسئلة الناقصة. اسحب لتحت للمحاولة تاني.'));
      }
    }
    // Queue counters fail soft on their own: a queue whose table or
    // migration is not there yet shows no badge, not a broken panel.
    if (!current()) return;
    try {
      final queues = await widget.repository.loadAdminQueues();
      if (current()) setState(() => _queues = queues);
    } catch (_) {
      if (current()) {
        setState(() {
          if (_queues == null) {
            _queues = const AdminQueueCounts();
          } else {
            // Old waiting counters stay, but labelled stale: they
            // used to pose as current after a failed refresh while
            // the overview numbers beside them were fresh.
            _stale = true;
          }
        });
      }
    }
  }

  /// The reload after a desk closes belongs to the account that
  /// opened it. If the account switched (or signed out) while the
  /// queue was up, the guard is already closing this screen; firing
  /// the reload anyway sent admin reads under the new holder.
  bool _sameAccount(String uid) =>
      mounted && (widget.repository.currentUser?.uid ?? '') == uid;

  Future<void> _openQueue(Widget screen) async {
    if (_opening) return;
    _opening = true;
    final uid = widget.repository.currentUser?.uid ?? '';
    try {
      await Navigator.of(context).push(QsRoute<void>(builder: (_) => screen));
    } finally {
      _opening = false;
    }
    if (_sameAccount(uid)) await _load();
  }

  Future<void> _openEditor({String? quizId}) async {
    if (_opening) return;
    _opening = true;
    final uid = widget.repository.currentUser?.uid ?? '';
    try {
      await Navigator.of(context).push(QsRoute<void>(
        builder: (_) => AdminQuizEditorScreen(
            repository: widget.repository, initialQuizId: quizId),
      ));
    } finally {
      _opening = false;
    }
    // Keys fixed (or a quiz deleted) in the editor change this list, so
    // the worklist re-reads instead of showing yesterday's problems.
    if (_sameAccount(uid)) await _load();
  }

  Future<void> _openWebsite() async {
    if (_opening) return;
    _opening = true;
    var opened = false;
    try {
      opened = await launchUrl(Uri.parse('https://quiz-space.live/#/admin'),
          mode: LaunchMode.externalApplication);
    } catch (_) {
      opened = false;
    } finally {
      _opening = false;
    }
    if (!opened && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(
            'مقدرناش نفتح الموقع. افتح ${qsIsolate('quiz-space.live')} من المتصفح وسجّل دخولك كأدمن.'),
      ));
    }
  }

  @override
  Widget build(BuildContext context) {
    return AdminAccessGuard(
        repository: widget.repository, child: _buildOverview(context));
  }

  Widget _buildOverview(BuildContext context) {
    final t = context.qs;
    return Scaffold(
      appBar: AppBar(
        title: const Text('لوحة الإدارة'),
        leading: IconButton(
          onPressed: () => Navigator.of(context).maybePop(),
          tooltip: 'رجوع',
          // Back points at the start side. The icon mirrors itself in
          // RTL, so arrow_back is the one that lands pointing right.
          icon: const Icon(Icons.arrow_back_rounded),
        ),
        actions: [
          IconButton(
              onPressed: _load,
              tooltip: 'تحديث',
              icon: const Icon(Icons.refresh_rounded)),
        ],
      ),
      body: QsPaper(
        child: _loading && _overview == null
            ? const _AdminOverviewSkeleton()
            : _error != null && _overview == null
                ? Padding(
                    padding: const EdgeInsets.all(QsSpace.page),
                    child: QsErrorState(
                      title: 'لوحة الإدارة ما اتفتحتش',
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
                        QsRise(index: 0, child: _OverviewHeader()),
                        if (_stale) ...[
                          const SizedBox(height: QsSpace.md),
                          // This screen's rows stay tappable (the
                          // queues re-read on open), so the banner
                          // must not claim locked buttons here.
                          AdminStaleBanner(
                            onRetry: _load,
                            message:
                                'جزء من التحديث فشل، فبعض الأرقام اللي شايفها من آخر قراءة ناجحة. حدّث قبل ما تعتمد عليها.',
                          ),
                        ],
                        const SizedBox(height: QsSpace.md),
                        QsRise(
                            index: 1, child: _MetricRow(overview: _overview)),
                        const SizedBox(height: QsSpace.md),
                        QsRise(
                          index: 2,
                          child: _KeyProblemsCard(
                            problems: _problems,
                            error: _problemsError,
                            visibleCount: _visibleProblems,
                            onShowMore: () => setState(
                                () => _visibleProblems += _problemsPageSize),
                            onRetry: _load,
                            onOpenQuiz: (quizId) => _openEditor(quizId: quizId),
                          ),
                        ),
                        const SizedBox(height: QsSpace.md),
                        QsRise(
                          index: 3,
                          child: _QueuesCard(
                            queues: _queues,
                            onOpenEssay: () => _openQueue(AdminEssayQueueScreen(
                                repository: widget.repository)),
                            onOpenPayments: () => _openQueue(
                                AdminPaymentsScreen(
                                    repository: widget.repository)),
                            onOpenReports: () => _openQueue(AdminReportsScreen(
                                repository: widget.repository)),
                            onOpenBroadcast: () => _openQueue(
                                AdminBroadcastScreen(
                                    repository: widget.repository)),
                          ),
                        ),
                        const SizedBox(height: QsSpace.md),
                        QsRise(
                            index: 4,
                            child:
                                _EditorEntryCard(onOpen: () => _openEditor())),
                        const SizedBox(height: QsSpace.md),
                        QsRise(
                            index: 5,
                            child: _WebOnlyCard(onOpenWebsite: _openWebsite)),
                      ],
                    ),
                  ),
      ),
    );
  }
}

/// The page's one big line, plus the honest rule under it.
class _OverviewHeader extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('مؤشرات المنصة', style: QsType.hero(t)),
        const SizedBox(height: 6),
        Text(
          'الأرقام من الخادم، وكل صلاحية إدارية يتم تأكيدها على الخادم قبل التنفيذ.',
          style: QsType.small(t).copyWith(height: 1.5),
        ),
      ],
    );
  }
}

/// The three counters, odometer-rolled, in one row of stamped tiles.
/// The row is delta-ready: a future «+N النهارده» line slots under the
/// label without moving the number.
class _MetricRow extends StatelessWidget {
  const _MetricRow({required this.overview});

  final AdminOverview? overview;

  @override
  Widget build(BuildContext context) {
    // IntrinsicHeight, not stretch: the row lives in a ListView, where
    // the height is unbounded and stretch would force infinity.
    return IntrinsicHeight(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(
            child: _AdminMetric(
              label: 'المستخدمون',
              value: overview?.users ?? 0,
              icon: Icons.people_alt_outlined,
            ),
          ),
          const SizedBox(width: QsSpace.sm),
          Expanded(
            child: _AdminMetric(
              label: 'الاختبارات',
              value: overview?.quizzes ?? 0,
              icon: Icons.library_books_outlined,
            ),
          ),
          const SizedBox(width: QsSpace.sm),
          Expanded(
            child: _AdminMetric(
              label: 'المحاولات المحفوظة',
              value: overview?.completions ?? 0,
              icon: Icons.task_alt_rounded,
            ),
          ),
        ],
      ),
    );
  }
}

class _AdminMetric extends StatelessWidget {
  const _AdminMetric(
      {required this.label, required this.value, required this.icon});

  final String label;
  final int value;
  final IconData icon;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    // The odometer clamps its digits, but the spoken label used the
    // raw value: a malformed negative count was announced as-is.
    final shown = adminDisplayCount(value) ?? 0;
    return QsCard(
      padding: const EdgeInsets.symmetric(
          horizontal: QsSpace.sm, vertical: QsSpace.md),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          QsIconTile(icon: icon, size: 36),
          const SizedBox(height: QsSpace.sm),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: AlignmentDirectional.centerStart,
            child: QsOdometer(
              value: shown,
              semanticsLabel: '$label $shown',
              style: QsType.metric(t).copyWith(fontSize: 23),
            ),
          ),
          const SizedBox(height: 2),
          Text(label,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: QsType.micro(t)),
        ],
      ),
    );
  }
}

/// One quiz's slice of the visible worklist page.
class AdminKeyProblemGroup {
  const AdminKeyProblemGroup(
      {required this.quizId, required this.title, required this.problems});

  final String quizId;
  final String title;
  final List<Map<String, dynamic>> problems;
}

/// Groups the visible page by quiz, first-seen order kept. A quiz whose
/// problems straddle a page boundary simply heads the next page too.
/// Ids and titles are trimmed: a whitespace-only id used to head its
/// own group and open the editor on an id that trims to nothing, and
/// a padded title split one quiz into two groups.
List<AdminKeyProblemGroup> groupAdminKeyProblems(
    List<Map<String, dynamic>> visible) {
  final groups = <AdminKeyProblemGroup>[];
  final byKey = <String, AdminKeyProblemGroup>{};
  for (final problem in visible) {
    final quizId = (problem['quiz_id'] ?? '').toString().trim();
    final title = (problem['quiz_title'] ?? '').toString().trim();
    final key = quizId.isNotEmpty ? quizId : title;
    var group = byKey[key];
    if (group == null) {
      group = AdminKeyProblemGroup(quizId: quizId, title: title, problems: []);
      byKey[key] = group;
      groups.add(group);
    }
    group.problems.add(problem);
  }
  return groups;
}

/// The key-problems worklist: grouped by quiz, paged eight at a time,
/// and stamped clean when there is nothing waiting.
class _KeyProblemsCard extends StatelessWidget {
  const _KeyProblemsCard({
    required this.problems,
    required this.error,
    required this.visibleCount,
    required this.onShowMore,
    required this.onRetry,
    required this.onOpenQuiz,
  });

  final List<Map<String, dynamic>> problems;
  final String? error;
  final int visibleCount;
  final VoidCallback onShowMore;
  final VoidCallback onRetry;
  final ValueChanged<String> onOpenQuiz;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    if (error != null) {
      return QsCard(
        borderColor: t.brick,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(children: [
              QsIconTile(
                  icon: Icons.error_outline_rounded, tone: t.brick, size: 40),
              const SizedBox(width: QsSpace.sm),
              Expanded(
                child: Text('تعذر تحميل الأسئلة الناقصة',
                    style: QsType.cardTitle(t)),
              ),
            ]),
            const SizedBox(height: QsSpace.sm),
            Text(error!, style: QsType.small(t).copyWith(height: 1.5)),
            const SizedBox(height: QsSpace.md),
            QsGhostButton(
                label: 'حاول تاني',
                icon: Icons.refresh_rounded,
                onPressed: onRetry),
          ],
        ),
      );
    }
    if (problems.isEmpty) {
      return QsCard(
        child: Column(
          children: [
            const SizedBox(height: QsSpace.xs),
            const QsStamp(text: 'كل المفاتيح سليمة', brass: true),
            const SizedBox(height: QsSpace.md),
            Text(
              'كل أسئلة البنك عندها مفتاح إجابة، ومفيش سؤال محتاج تصحيح دلوقتي.',
              textAlign: TextAlign.center,
              style: QsType.small(t).copyWith(height: 1.5),
            ),
            const SizedBox(height: QsSpace.xs),
          ],
        ),
      );
    }

    final visible = problems.take(visibleCount).toList(growable: false);
    final groups = groupAdminKeyProblems(visible);
    final remaining = problems.length - visible.length;
    return QsCard(
      borderColor: t.brick,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(children: [
            QsIconTile(
                icon: Icons.report_gmailerrorred_rounded,
                tone: t.brick,
                size: 40),
            const SizedBox(width: QsSpace.sm),
            Expanded(
              child: Text('${problems.length} سؤال من غير مفتاح إجابة',
                  style: QsType.cardTitle(t)),
            ),
          ]),
          const SizedBox(height: QsSpace.sm),
          Text(
            'اضغط على أي سؤال لتفتحه في المحرر وتحدد إجابته الصحيحة. الخادم يرفض الحفظ لو المفتاح لسه مش معروف.',
            style: QsType.small(t).copyWith(height: 1.5),
          ),
          const SizedBox(height: QsSpace.sm),
          for (final group in groups) ...[
            const Divider(),
            Padding(
              padding: const EdgeInsets.only(top: QsSpace.sm, bottom: 2),
              child: Row(children: [
                Expanded(
                  child: Text(
                    group.title.isEmpty ? 'اختبار من غير اسم' : group.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: QsType.body(t)
                        .copyWith(fontWeight: FontWeight.w800, fontSize: 13),
                  ),
                ),
                const SizedBox(width: QsSpace.sm),
                QsPill(
                    label: '${group.problems.length} سؤال',
                    tone: QsPillTone.brick),
              ]),
            ),
            for (final problem in group.problems)
              _ProblemRow(
                // A blank question rendered as an empty tappable row
                // with an empty spoken label.
                text: (problem['text'] ?? '').toString().trim().isEmpty
                    ? 'سؤال من غير نص'
                    : (problem['text'] ?? '').toString().trim(),
                // No quiz id on the row: there is nothing the
                // editor could open, so the row reads as a fact
                // instead of a button that opens an empty editor.
                onTap: group.quizId.isEmpty
                    ? null
                    : () => onOpenQuiz(group.quizId),
              )
          ],
          if (remaining > 0) ...[
            const SizedBox(height: QsSpace.md),
            QsGhostButton(
              label: 'عرض المزيد — باقي $remaining سؤال',
              icon: Icons.expand_more_rounded,
              onPressed: onShowMore,
            ),
          ],
        ],
      ),
    );
  }
}

class _ProblemRow extends StatelessWidget {
  const _ProblemRow({required this.text, required this.onTap});

  final String text;

  /// Null when the row carries no quiz id to open (see the caller).
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    return QsPressable(
      borderRadius: QsRadius.tile,
      onTap: onTap,
      semanticLabel: onTap == null ? text : 'افتح في المحرر: $text',
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 44),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 7),
          child: Row(children: [
            Expanded(
              child: Text(
                text,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: QsType.small(t).copyWith(color: t.ink, height: 1.45),
              ),
            ),
            if (onTap != null) ...[
              const SizedBox(width: QsSpace.sm),
              Icon(Icons.edit_rounded, size: 18, color: t.accent),
            ],
          ]),
        ),
      ),
    );
  }
}

/// The door into the quiz editor — the overview's one hero action.
class _EditorEntryCard extends StatelessWidget {
  const _EditorEntryCard({required this.onOpen});

  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    return QsCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(children: [
            const QsIconTile(icon: Icons.edit_note_rounded, size: 40),
            const SizedBox(width: QsSpace.sm),
            Expanded(
              child: Text('محرر الاختبارات ومفاتيح الإجابة',
                  style: QsType.cardTitle(t)),
            ),
          ]),
          const SizedBox(height: QsSpace.sm),
          Text(
            'عدّل عنوان أي اختبار ووصفه وأسئلته، وحدد الإجابة الصحيحة لأي سؤال، أو احذف اختبار نهائيًا. الحفظ والحذف يمروا على الخادم.',
            style: QsType.small(t).copyWith(height: 1.5),
          ),
          const SizedBox(height: QsSpace.md),
          QsPrimaryButton(
            label: 'افتح المحرر',
            // Forward in RTL points left; the icon mirrors itself.
            icon: Icons.arrow_forward_rounded,
            onPressed: onOpen,
          ),
        ],
      ),
    );
  }
}

/// The daily desks: four queues with their waiting counters. A null
/// counter (queue not readable yet) hides the badge instead of
/// printing a zero the server never said.
class _QueuesCard extends StatelessWidget {
  const _QueuesCard({
    required this.queues,
    required this.onOpenEssay,
    required this.onOpenPayments,
    required this.onOpenReports,
    required this.onOpenBroadcast,
  });

  final AdminQueueCounts? queues;
  final VoidCallback onOpenEssay;
  final VoidCallback onOpenPayments;
  final VoidCallback onOpenReports;
  final VoidCallback onOpenBroadcast;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    // Clamp each counter before summing: one malformed negative
    // used to eat real waiting orders from the other queue. When
    // only one side could be read, the sum is a floor, not the
    // total: it used to print as the exact waiting count while the
    // unread queue's orders sat uncounted beside it.
    final payments = adminDisplayCount(queues?.paymentsPending);
    final store = adminDisplayCount(queues?.storeOrdersPending);
    final moneyCount = payments == null && store == null
        ? null
        : (payments ?? 0) + (store ?? 0);
    final moneyIsMinimum = (payments == null) != (store == null);
    return QsCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(children: [
            const QsIconTile(icon: Icons.inbox_rounded, size: 40),
            const SizedBox(width: QsSpace.sm),
            Expanded(
              child: Text('شغل الإدارة اليومي', style: QsType.cardTitle(t)),
            ),
          ]),
          const SizedBox(height: QsSpace.sm),
          Text(
            'القوائم اللي بتستنى قرارك كل يوم، من الهاتف. كل قرار بيتنفذ على الخادم بعد تأكيد صلاحيتك هناك، وبيتسجل باسمك.',
            style: QsType.small(t).copyWith(height: 1.5),
          ),
          const SizedBox(height: QsSpace.sm),
          _QueueRow(
            icon: Icons.rate_review_rounded,
            title: 'تصحيح الأسئلة المقالية',
            body: 'إجابات معلّقة مستنية درجة نهائية وملاحظة.',
            count: adminDisplayCount(queues?.essayPending),
            onTap: onOpenEssay,
          ),
          const Divider(),
          _QueueRow(
            icon: Icons.payments_rounded,
            title: 'اعتماد المدفوعات والمتجر',
            body: 'طلبات اشتراك وطلبات نقاط نقدية، بالإيصال قبل القرار.',
            count: moneyCount,
            countIsMinimum: moneyIsMinimum,
            onTap: onOpenPayments,
          ),
          const Divider(),
          _QueueRow(
            icon: Icons.flag_rounded,
            title: 'بلاغات المحتوى',
            body: 'منشورات ورسائل مُبلَّغ عنها، بنصها قدامك للحسم.',
            count: adminDisplayCount(queues?.reportsOpen),
            onTap: onOpenReports,
          ),
          const Divider(),
          _QueueRow(
            icon: Icons.campaign_rounded,
            title: 'البث ووضع الصيانة',
            body: 'إشعار لكل الأعضاء، ومفتاح صيانة المنصة.',
            count: null,
            onTap: onOpenBroadcast,
          ),
        ],
      ),
    );
  }
}

class _QueueRow extends StatelessWidget {
  const _QueueRow({
    required this.icon,
    required this.title,
    required this.body,
    required this.count,
    this.countIsMinimum = false,
    required this.onTap,
  });

  final IconData icon;
  final String title;
  final String body;
  final int? count;

  /// The count is a floor (part of it could not be read), so the
  /// badge and the spoken label say «على الأقل» instead of stating
  /// an exact total the server never gave.
  final bool countIsMinimum;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    return QsPressable(
      borderRadius: QsRadius.tile,
      onTap: onTap,
      semanticLabel: count == null || (count == 0 && !countIsMinimum)
          ? 'افتح $title'
          : countIsMinimum
              ? 'افتح $title، على الأقل $count منتظر'
              : 'افتح $title، $count منتظر',
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 56),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 8),
          child: Row(
            children: [
              QsIconTile(icon: icon, size: 38),
              const SizedBox(width: QsSpace.sm),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(title,
                        style: QsType.body(t)
                            .copyWith(fontWeight: FontWeight.w800)),
                    Text(body, style: QsType.micro(t).copyWith(height: 1.45)),
                  ],
                ),
              ),
              const SizedBox(width: QsSpace.sm),
              if (count != null && (count! > 0 || countIsMinimum))
                QsPill(
                    label: countIsMinimum ? '$count+ منتظر' : '$count منتظر',
                    tone: QsPillTone.brick,
                    filled: true)
              else if (count == 0)
                const QsPill(label: 'نضيفة', tone: QsPillTone.brass),
              const SizedBox(width: 4),
              Icon(Icons.arrow_forward_rounded, size: 18, color: t.accent),
            ],
          ),
        ),
      ),
    );
  }
}

/// The honest card: exactly what is not built here yet, and where it lives.
class _WebOnlyCard extends StatelessWidget {
  const _WebOnlyCard({required this.onOpenWebsite});

  final VoidCallback onOpenWebsite;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    return QsCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(children: [
            const QsIconTile(icon: Icons.construction_outlined, size: 40),
            const SizedBox(width: QsSpace.sm),
            Expanded(
              child: Text('لسه على الموقع بس', style: QsType.cardTitle(t)),
            ),
          ]),
          const SizedBox(height: QsSpace.sm),
          Text(
            'شغل كل يوم بقى هنا: تصحيح المقالي، اعتماد المدفوعات والمتجر، بلاغات المحتوى، البث، والصيانة. اللي تحت ده لسه على الموقع، وكل قسم مكتوب جنبه ليه:',
            style: QsType.small(t).copyWith(height: 1.5),
          ),
          const SizedBox(height: QsSpace.sm),
          for (final (area, reason) in _webOnlyAreas) ...[
            const Divider(),
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 7),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: Text(area,
                        style: QsType.small(t).copyWith(
                            color: t.ink, fontWeight: FontWeight.w800)),
                  ),
                  const SizedBox(width: QsSpace.sm),
                  Expanded(
                    child: Text(reason,
                        style: QsType.micro(t).copyWith(height: 1.45)),
                  ),
                ],
              ),
            ),
          ],
          const SizedBox(height: QsSpace.md),
          QsGhostButton(
            label: 'افتح على الموقع',
            icon: Icons.open_in_new_rounded,
            onPressed: onOpenWebsite,
          ),
        ],
      ),
    );
  }
}

/// Shape-matched loading: hero line, three metric tiles, two cards.
class _AdminOverviewSkeleton extends StatelessWidget {
  const _AdminOverviewSkeleton();

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    return SingleChildScrollView(
      padding: const EdgeInsetsDirectional.fromSTEB(
          QsSpace.page, QsSpace.lg, QsSpace.page, 32),
      child: QsShimmer(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const QsSkeletonBox(height: 30, width: 190, radius: 12),
            const SizedBox(height: QsSpace.sm),
            const QsSkeletonBox(height: 14, radius: 7),
            const SizedBox(height: QsSpace.lg),
            Row(children: const [
              Expanded(child: QsSkeletonBox(height: 118)),
              SizedBox(width: QsSpace.sm),
              Expanded(child: QsSkeletonBox(height: 118)),
              SizedBox(width: QsSpace.sm),
              Expanded(child: QsSkeletonBox(height: 118)),
            ]),
            const SizedBox(height: QsSpace.md),
            const QsSkeletonBox(height: 210),
            const SizedBox(height: QsSpace.md),
            const QsSkeletonBox(height: 160),
            const SizedBox(height: QsSpace.lg),
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                SizedBox(
                    width: 14,
                    height: 14,
                    child: CircularProgressIndicator(
                        strokeWidth: 2, color: t.accent)),
                const SizedBox(width: 8),
                Text('نجهّز لوحة الإدارة…', style: QsType.micro(t)),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
