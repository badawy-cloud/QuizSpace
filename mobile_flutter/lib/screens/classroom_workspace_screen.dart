// One classroom's workspace: the web's 14 tabs in the web's order
// (Classrooms.tsx tab bar), on the phone's paper.
//
// All fourteen tabs are real. Overview, discussion (sealed on the
// device, classroom_crypto.dart), members, announcements and settings
// live here; quizzes, assignments, challenges + season, files,
// attendance, grades, calendar, analytics and lessons live in
// classroom_workspace_tabs.dart and each loads fail-soft on its own,
// so one tab's failure never blanks the workspace.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../data/quizspace_repository.dart';
import '../design/qs_motion.dart';
import '../design/qs_tokens.dart';
import '../design/qs_widgets.dart';
import '../models/classroom_models.dart';
import '../services/classroom_crypto.dart';
import '../widgets/parity_widgets.dart';
import 'classroom_workspace_tabs.dart';
import 'quiz_solve_screen.dart';

/// The workspace tabs, in the web tab bar's order.
enum ClassroomTab {
  overview('نظرة عامة', Icons.menu_book_rounded),
  discussion('المناقشة والتواصل', Icons.forum_rounded),
  quizzes('الاختبارات', Icons.diamond_rounded),
  assignments('التكليفات والواجبات', Icons.assignment_rounded),
  challenges('تحديات الفصل', Icons.track_changes_rounded),
  files('حقيبة الملفات', Icons.folder_rounded),
  members('الأعضاء والطلاب', Icons.groups_rounded),
  attendance('سجل الحضور', Icons.fact_check_rounded),
  announcements('لوحة النشرات', Icons.campaign_rounded),
  grades('دفتر الدرجات', Icons.workspace_premium_rounded),
  calendar('التقويم', Icons.calendar_month_rounded),
  analytics('الإحصائيات', Icons.bar_chart_rounded),
  settings('خيارات الإدارة', Icons.settings_rounded),
  lessons('الحصص أونلاين', Icons.play_circle_rounded);

  const ClassroomTab(this.label, this.icon);

  final String label;
  final IconData icon;

  /// Every tab has a real body; kept as the tab bar's one question.
  bool get implemented => true;
}

/// Merge a polled page into the known messages. Returns [existing]
/// itself (identical) when the page brings nothing new, so the 4s
/// poll can skip setState entirely instead of rebuilding the whole
/// discussion and re-sorting the full history every tick.
@visibleForTesting
List<ClassroomMessage> mergeClassroomMessages(
  List<ClassroomMessage> existing,
  List<ClassroomMessage> incoming,
) {
  if (incoming.isEmpty) return existing;
  final known = existing.map((message) => message.id).toSet();
  final fresh = [
    for (final message in incoming)
      if (!known.contains(message.id)) message,
  ];
  if (fresh.isEmpty) return existing;
  return [...existing, ...fresh]..sort((a, b) =>
      (a.createdAt ?? DateTime(0)).compareTo(b.createdAt ?? DateTime(0)));
}

/// Whether a newly arrived message may pull the discussion to the
/// end: only on first load, or when the reader is already near the
/// bottom. Someone scrolled up reading history must not be yanked
/// down by every incoming message.
@visibleForTesting
bool shouldAutoScrollDiscussion({
  required bool first,
  required bool hasClients,
  required double pixels,
  required double maxScrollExtent,
}) {
  if (first) return true;
  if (!hasClients) return false;
  return pixels >= maxScrollExtent - 120;
}

class ClassroomWorkspaceScreen extends StatefulWidget {
  const ClassroomWorkspaceScreen({
    super.key,
    required this.repository,
    required this.classroom,
    this.onOpenQuiz,
    this.initialTab = ClassroomTab.overview,
  });

  final QuizSpaceRepository repository;

  /// The list row the member tapped; the workspace reloads the full
  /// snapshot behind it and falls back to this header if that fails.
  final ClassroomSummary classroom;
  final ValueChanged<String>? onOpenQuiz;
  final ClassroomTab initialTab;

  @override
  State<ClassroomWorkspaceScreen> createState() =>
      _ClassroomWorkspaceScreenState();
}

class _ClassroomWorkspaceScreenState extends State<ClassroomWorkspaceScreen> {
  ClassroomWorkspace? _workspace;
  late ClassroomTab _tab = widget.initialTab;
  bool _loading = true;
  String? _error;

  /// Only the newest reload may land: an older response arriving late
  /// must not resurrect a previous role (e.g. creator) over a newer
  /// snapshot that already demoted or removed this member.
  int _loadGeneration = 0;

  ClassroomSummary get _classroom => _workspace?.classroom ?? widget.classroom;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final generation = ++_loadGeneration;
    if (mounted && (!_loading || _error != null)) {
      setState(() {
        _loading = true;
        _error = null;
      });
    }
    try {
      final workspace =
          await widget.repository.loadClassroomWorkspace(widget.classroom.id);
      if (!mounted || generation != _loadGeneration) return;
      // One rebuild for snapshot + loading-off, not two back to back
      // (the second rebuilt whichever tab was open for nothing).
      setState(() {
        _workspace = workspace;
        _loading = false;
      });
    } on MobileSessionException catch (error) {
      if (mounted && generation == _loadGeneration) {
        setState(() {
          _error = error.message;
          _loading = false;
        });
      }
    } catch (_) {
      if (mounted && generation == _loadGeneration) {
        setState(() {
          _error = 'تعذر تحميل الفصل دلوقتي. جرّب تاني.';
          _loading = false;
        });
      }
    }
  }

  void _notice(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
  }

  bool _openingQuiz = false;

  Future<void> _openQuiz(String quizId) async {
    final hook = widget.onOpenQuiz;
    if (hook != null) {
      hook(quizId);
      return;
    }
    // A double tap on a quiz embed must not stack two solve screens.
    if (_openingQuiz) return;
    _openingQuiz = true;
    try {
      await Navigator.of(context).push(QsRoute(
        builder: (_) =>
            QuizSolveScreen(repository: widget.repository, quizId: quizId),
      ));
    } finally {
      _openingQuiz = false;
    }
  }

  /// Tab bodies by tab. The nine later tabs are their own widgets in
  /// classroom_workspace_tabs.dart, keyed by classroom so switching
  /// classes never leaks one class's rows into another.
  ClassroomWorkspace? _classIdWorkspace;
  String _classIdCache = '';

  Widget _tabBody(ClassroomWorkspace workspace) {
    // Keyed by class, my role and my member id: each tab loads
    // role-scoped rows (teacher reports, everyone's submissions and
    // grades, is-me flags), so a demotion, removal-and-rejoin or
    // account switch must drop the old tab state instead of rendering
    // the previous standing's rows under the new one. Memoised per
    // snapshot: finding "me" scanned the whole roster on every build.
    if (!identical(_classIdWorkspace, workspace)) {
      _classIdWorkspace = workspace;
      String? meId;
      for (final member in workspace.members) {
        if (member.isMe) {
          meId = member.studentId;
          break;
        }
      }
      _classIdCache =
          '${workspace.classroom.id}-${workspace.classroom.myRole}-${meId ?? ''}';
    }
    final classId = _classIdCache;
    return switch (_tab) {
      ClassroomTab.overview => _OverviewTab(
          workspace: workspace,
          onOpenTab: (tab) => setState(() => _tab = tab),
          onRefresh: _load,
        ),
      ClassroomTab.discussion => _DiscussionTab(
          key: ValueKey('discussion-$classId'),
          repository: widget.repository,
          classroom: workspace.classroom,
          onOpenQuiz: _openQuiz,
        ),
      ClassroomTab.quizzes => ClassroomQuizzesTab(
          key: ValueKey('quizzes-$classId'),
          repository: widget.repository,
          workspace: workspace,
          onOpenQuiz: _openQuiz,
          onNotice: _notice,
        ),
      ClassroomTab.assignments => ClassroomAssignmentsTab(
          key: ValueKey('assignments-$classId'),
          repository: widget.repository,
          workspace: workspace,
          onNotice: _notice,
        ),
      ClassroomTab.challenges => ClassroomChallengesTab(
          key: ValueKey('challenges-$classId'),
          repository: widget.repository,
          workspace: workspace,
          onNotice: _notice,
        ),
      ClassroomTab.files => ClassroomFilesTab(
          key: ValueKey('files-$classId'),
          repository: widget.repository,
          workspace: workspace,
          onNotice: _notice,
        ),
      ClassroomTab.members => _MembersTab(
          key: ValueKey('members-$classId'),
          repository: widget.repository,
          workspace: workspace,
          onChanged: _load,
          onNotice: _notice,
        ),
      ClassroomTab.attendance => ClassroomAttendanceTab(
          key: ValueKey('attendance-$classId'),
          repository: widget.repository,
          workspace: workspace,
          onNotice: _notice,
        ),
      ClassroomTab.announcements => _AnnouncementsTab(
          key: ValueKey('announcements-$classId'),
          repository: widget.repository,
          workspace: workspace,
          onChanged: _load,
          onNotice: _notice,
        ),
      ClassroomTab.grades => ClassroomGradesTab(
          key: ValueKey('grades-$classId'),
          repository: widget.repository,
          workspace: workspace,
          onNotice: _notice,
        ),
      ClassroomTab.calendar => ClassroomCalendarTab(
          key: ValueKey('calendar-$classId'),
          repository: widget.repository,
          workspace: workspace,
          onNotice: _notice,
        ),
      ClassroomTab.analytics => ClassroomAnalyticsTab(
          key: ValueKey('analytics-$classId'),
          repository: widget.repository,
          workspace: workspace,
          onNotice: _notice,
        ),
      ClassroomTab.settings => _SettingsTab(
          key: ValueKey('settings-$classId'),
          repository: widget.repository,
          classroom: workspace.classroom,
          onChanged: _load,
          onNotice: _notice,
          onGone: () {
            if (mounted) Navigator.of(context).pop();
          },
        ),
      ClassroomTab.lessons => ClassroomLessonsTab(
          key: ValueKey('lessons-$classId'),
          repository: widget.repository,
          workspace: workspace,
          onNotice: _notice,
        ),
    };
  }

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    final workspace = _workspace;
    return Scaffold(
      backgroundColor: t.paper,
      body: SafeArea(
        child: QsPaper(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(
                    QsSpace.page, QsSpace.md, QsSpace.page, 0),
                child: _WorkspaceHeader(
                  classroom: _classroom,
                  onNotice: _notice,
                ),
              ),
              const SizedBox(height: QsSpace.md),
              _TabBar(
                selected: _tab,
                onSelect: (tab) => setState(() => _tab = tab),
              ),
              const SizedBox(height: QsSpace.sm),
              Expanded(
                child: _loading && workspace == null
                    ? const Padding(
                        padding: EdgeInsets.all(QsSpace.page),
                        child: QsPageSkeleton(),
                      )
                    : _error != null && workspace == null
                        ? Padding(
                            padding: const EdgeInsets.all(QsSpace.page),
                            child: QsErrorState(
                              title: 'تعذر تحميل الفصل',
                              body: _error!,
                              onRetry: _load,
                            ),
                          )
                        : workspace == null
                            ? const SizedBox.shrink()
                            : _tabBody(workspace),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Name, teacher, role and the invite door. The code copies as a code;
/// the invite copies as the web link students already know.
class _WorkspaceHeader extends StatelessWidget {
  const _WorkspaceHeader({required this.classroom, required this.onNotice});

  final ClassroomSummary classroom;
  final ValueChanged<String> onNotice;

  Future<void> _copy(String text, String message) async {
    await Clipboard.setData(ClipboardData(text: text));
    onNotice(message);
  }

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const ParityBackButton(),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            QsIconTile(
              icon: classroom.isCreator
                  ? Icons.school_rounded
                  : Icons.groups_rounded,
              size: 48,
            ),
            const SizedBox(width: QsSpace.sm),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    classroom.name,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: QsType.hero(t).copyWith(fontSize: 23),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    'المعلم ${classroom.creatorName} · ${classroom.memberCount} عضو',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: QsType.small(t),
                  ),
                ],
              ),
            ),
            QsPill(
              label: classroom.roleLabel,
              tone: classroom.isCreator ? QsPillTone.brass : QsPillTone.neutral,
            ),
          ],
        ),
        const SizedBox(height: QsSpace.sm),
        Row(
          children: [
            Expanded(
              child: QsGhostButton(
                label: 'كود الفصل ${classroom.code}',
                icon: Icons.copy_rounded,
                height: 46,
                onPressed: () => _copy(classroom.code, 'اتنسخ كود الفصل.'),
              ),
            ),
            const SizedBox(width: QsSpace.sm),
            Expanded(
              child: QsGhostButton(
                label: 'نسخ رابط الدعوة',
                icon: Icons.link_rounded,
                height: 46,
                onPressed: () => _copy(
                  'https://www.quiz-space.live/#/join/${classroom.code}',
                  'اتنسخ رابط دعوة الفصل.',
                ),
              ),
            ),
          ],
        ),
      ],
    );
  }
}

/// The 14 tabs as a scrolling chip rail, in the web's order.
class _TabBar extends StatelessWidget {
  const _TabBar({required this.selected, required this.onSelect});

  final ClassroomTab selected;
  final ValueChanged<ClassroomTab> onSelect;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    return SizedBox(
      height: 46,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: QsSpace.page),
        itemCount: ClassroomTab.values.length,
        separatorBuilder: (_, __) => const SizedBox(width: QsSpace.xs),
        itemBuilder: (context, index) {
          final tab = ClassroomTab.values[index];
          final isSelected = tab == selected;
          return Semantics(
            button: true,
            selected: isSelected,
            label: tab.label,
            child: InkWell(
              borderRadius: BorderRadius.circular(QsRadius.chip),
              onTap: () => onSelect(tab),
              child: AnimatedContainer(
                duration: qsReduceMotion(context)
                    ? Duration.zero
                    : const Duration(milliseconds: 180),
                curve: QsMotion.easeEnter,
                padding:
                    const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                decoration: BoxDecoration(
                  color: isSelected ? t.primaryFill : t.paperRaised,
                  borderRadius: BorderRadius.circular(QsRadius.chip),
                  border: Border.all(
                    color: isSelected ? t.brass : t.lineStrong,
                  ),
                  boxShadow: isSelected ? t.hardShadow(dx: 2, dy: 2) : null,
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      tab.icon,
                      size: 16,
                      color: isSelected ? t.onPrimary : t.accent,
                    ),
                    const SizedBox(width: 6),
                    Text(
                      tab.label,
                      style: QsType.small(t).copyWith(
                        color: isSelected ? t.onPrimary : t.ink,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}

/// Overview: the counts the web prints, the newest announcement, and
/// doors into the working tabs.
class _OverviewTab extends StatelessWidget {
  const _OverviewTab({
    required this.workspace,
    required this.onOpenTab,
    required this.onRefresh,
  });

  final ClassroomWorkspace workspace;
  final ValueChanged<ClassroomTab> onOpenTab;
  final Future<void> Function() onRefresh;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    final classroom = workspace.classroom;
    final avg = workspace.classAvgScore;
    final latest =
        workspace.announcements.isEmpty ? null : workspace.announcements.first;
    return RefreshIndicator(
      // Was a no-op: pull-to-refresh spun and reloaded nothing.
      onRefresh: onRefresh,
      color: t.accent,
      backgroundColor: t.paperRaised,
      child: ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(
            QsSpace.page, QsSpace.sm, QsSpace.page, QsSpace.xl),
        children: [
          Row(
            children: [
              Expanded(
                child: QsStatCard(
                  value: '${classroom.memberCount}',
                  label: 'عضو في الفصل',
                  icon: Icons.groups_rounded,
                ),
              ),
              const SizedBox(width: QsSpace.sm),
              Expanded(
                child: QsStatCard(
                  value: '${workspace.quizCount}',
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
                  value: '${workspace.assignmentCount}',
                  label: 'تكليف منشور',
                  icon: Icons.assignment_rounded,
                ),
              ),
              const SizedBox(width: QsSpace.sm),
              Expanded(
                child: QsStatCard(
                  value: avg == null ? '—' : '${avg.round()}%',
                  label: avg == null ? 'معدل الدرجات لسه' : 'معدل الدرجات',
                  icon: Icons.workspace_premium_rounded,
                ),
              ),
            ],
          ),
          const SizedBox(height: QsSpace.lg),
          if (latest != null) ...[
            QsSectionHeader(
              title: 'أحدث إعلان',
              trailing: TextButton(
                onPressed: () => onOpenTab(ClassroomTab.announcements),
                child: const Text('كل الإعلانات'),
              ),
            ),
            const SizedBox(height: QsSpace.sm),
            _AnnouncementCard(announcement: latest),
            const SizedBox(height: QsSpace.lg),
          ],
          const QsSectionHeader(title: 'ابدأ من هنا'),
          const SizedBox(height: QsSpace.sm),
          _DoorRow(
            icon: Icons.forum_rounded,
            title: 'مناقشة الفصل',
            body: classroom.canSendMessages
                ? 'اسأل وشارك مع زمايلك والمعلم.'
                : 'المعلم قافل رسائل الطلاب دلوقتي، تقدر تقرأ بس.',
            onTap: () => onOpenTab(ClassroomTab.discussion),
          ),
          const SizedBox(height: QsSpace.sm),
          _DoorRow(
            icon: Icons.diamond_rounded,
            title: 'اختبارات الفصل',
            body: workspace.quizCount == 0
                ? 'لسه مفيش اختبارات مربوطة بالفصل.'
                : '${workspace.quizCount} اختبار مربوط بالفصل.',
            onTap: () => onOpenTab(ClassroomTab.quizzes),
          ),
          const SizedBox(height: QsSpace.sm),
          _DoorRow(
            icon: Icons.assignment_rounded,
            title: 'التكليفات والواجبات',
            body: workspace.assignmentCount == 0
                ? 'لسه مفيش تكليفات منشورة.'
                : '${workspace.assignmentCount} تكليف منشور في الفصل.',
            onTap: () => onOpenTab(ClassroomTab.assignments),
          ),
          const SizedBox(height: QsSpace.sm),
          _DoorRow(
            icon: Icons.campaign_rounded,
            title: 'لوحة النشرات',
            body: workspace.announcements.isEmpty
                ? 'لسه مفيش إعلانات في الفصل.'
                : '${workspace.announcements.length} إعلان من المعلم.',
            onTap: () => onOpenTab(ClassroomTab.announcements),
          ),
          const SizedBox(height: QsSpace.sm),
          _DoorRow(
            icon: Icons.groups_rounded,
            title: 'الأعضاء',
            body: '${classroom.memberCount} عضو، وحالة حضورهم.',
            onTap: () => onOpenTab(ClassroomTab.members),
          ),
        ],
      ),
    );
  }
}

class _DoorRow extends StatelessWidget {
  const _DoorRow({
    required this.icon,
    required this.title,
    required this.body,
    required this.onTap,
  });

  final IconData icon;
  final String title;
  final String body;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    return QsCard(
      onTap: onTap,
      semanticLabel: title,
      child: Row(
        children: [
          QsIconTile(icon: icon, size: 44),
          const SizedBox(width: QsSpace.sm),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, style: QsType.cardTitle(t)),
                const SizedBox(height: 2),
                Text(body, style: QsType.small(t)),
              ],
            ),
          ),
          Icon(Icons.chevron_left_rounded, color: t.inkFaint),
        ],
      ),
    );
  }
}

/// Discussion: poll like the web (3s there, 4s here), decrypt on the
/// device, presence heartbeat every minute. Plaintext lives only in
/// this state's memory — never logged, never sent anywhere but sealed.
class _DiscussionTab extends StatefulWidget {
  const _DiscussionTab({
    super.key,
    required this.repository,
    required this.classroom,
    required this.onOpenQuiz,
  });

  final QuizSpaceRepository repository;
  final ClassroomSummary classroom;
  final ValueChanged<String> onOpenQuiz;

  @override
  State<_DiscussionTab> createState() => _DiscussionTabState();
}

class _DiscussionTabState extends State<_DiscussionTab> {
  final _composer = TextEditingController();
  final _scroll = ScrollController();
  List<ClassroomMessage> _messages = const [];

  /// Decrypted bodies by message id, memory only.
  final _plain = <String, String>{};
  bool _loading = true;
  bool _sending = false;
  bool _hasMore = false;
  bool _loadingOlder = false;
  String? _error;
  Timer? _poll;
  Timer? _heartbeat;

  /// One poll at a time: on a slow connection the 4s timer used to
  /// stack overlapping loads that then merged out of order.
  bool _loadInFlight = false;

  @override
  void initState() {
    super.initState();
    _load(first: true);
    _poll = Timer.periodic(const Duration(seconds: 4), (_) => _load());
    _beat();
    _heartbeat = Timer.periodic(const Duration(seconds: 60), (_) => _beat());
  }

  @override
  void dispose() {
    _poll?.cancel();
    _heartbeat?.cancel();
    _composer.dispose();
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _beat() async {
    try {
      await widget.repository.touchClassroomPresence(widget.classroom.id);
    } catch (_) {
      // Presence is a dot, not a promise; a missed beat goes stale.
    }
  }

  void _remember(List<ClassroomMessage> messages) {
    for (final message in messages) {
      _plain.putIfAbsent(
        message.id,
        () =>
            decryptClassroomMessage(message.encryptedText, widget.classroom.id),
      );
    }
  }

  Future<void> _load({bool first = false}) async {
    if (_loadInFlight) return;
    _loadInFlight = true;
    try {
      final page =
          await widget.repository.loadClassroomMessages(widget.classroom.id);
      if (!mounted) return;
      _remember(page.messages);
      final merged = mergeClassroomMessages(_messages, page.messages);
      final grew = !identical(merged, _messages);
      // The common poll tick brings nothing new: rebuilding the whole
      // discussion (and again in a finally for _loading) every 4s was
      // pure churn on the main thread.
      if (!grew && !first && _error == null && !_loading) return;
      final mayScroll = shouldAutoScrollDiscussion(
        first: first,
        hasClients: _scroll.hasClients,
        pixels: _scroll.hasClients ? _scroll.position.pixels : 0,
        maxScrollExtent:
            _scroll.hasClients ? _scroll.position.maxScrollExtent : 0,
      );
      setState(() {
        _messages = merged;
        if (first) _hasMore = page.hasMore;
        _error = null;
        _loading = false;
      });
      if (first || (grew && mayScroll)) _scrollToEnd();
    } on MobileSessionException catch (error) {
      if (mounted && _messages.isEmpty) {
        setState(() {
          _error = error.message;
          _loading = false;
        });
      } else if (mounted && _loading) {
        setState(() => _loading = false);
      }
    } catch (_) {
      if (mounted && _messages.isEmpty) {
        setState(() {
          _error = 'تعذر تحميل رسائل الفصل دلوقتي. جرّب تاني.';
          _loading = false;
        });
      } else if (mounted && _loading) {
        setState(() => _loading = false);
      }
    } finally {
      _loadInFlight = false;
    }
  }

  Future<void> _loadOlder() async {
    final oldest = _messages.isEmpty ? null : _messages.first.createdAt;
    if (oldest == null || _loadingOlder) return;
    setState(() => _loadingOlder = true);
    try {
      final page = await widget.repository.loadClassroomMessages(
        widget.classroom.id,
        before: oldest.toUtc().toIso8601String(),
      );
      if (!mounted) return;
      _remember(page.messages);
      setState(() {
        _messages = mergeClassroomMessages(_messages, page.messages);
        _hasMore = page.hasMore;
      });
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('تعذر تحميل الرسائل الأقدم دلوقتي.')));
      }
    } finally {
      if (mounted) setState(() => _loadingOlder = false);
    }
  }

  void _scrollToEnd() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scroll.hasClients) return;
      final target = _scroll.position.maxScrollExtent;
      if (qsReduceMotion(context)) {
        _scroll.jumpTo(target);
      } else {
        _scroll.animateTo(
          target,
          duration: const Duration(milliseconds: 260),
          curve: QsMotion.easeEnter,
        );
      }
    });
  }

  Future<void> _send() async {
    final text = _composer.text.trim();
    // Re-check at send time: the teacher may have closed student
    // messages (or this member's role changed) while the composer
    // sat open; the hidden composer alone is not the guard.
    if (text.isEmpty || _sending || !widget.classroom.canSendMessages) {
      return;
    }
    setState(() => _sending = true);
    try {
      final sealed = encryptClassroomMessage(text, widget.classroom.id);
      final sent = await widget.repository
          .sendClassroomMessage(widget.classroom.id, sealed);
      if (!mounted) return;
      _plain[sent.id] = text;
      setState(() {
        if (!_messages.any((message) => message.id == sent.id)) {
          _messages = [..._messages, sent];
        }
        _composer.clear();
      });
      _scrollToEnd();
    } on MobileSessionException catch (error) {
      // The draft stays in the composer; only the reason is shown.
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(error.message)));
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
            content: Text('تعذر إرسال الرسالة. تحقق من الاتصال وجرّب تاني.')));
      }
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    final canSend = widget.classroom.canSendMessages;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(
          child: _loading && _messages.isEmpty
              ? const Padding(
                  padding: EdgeInsets.all(QsSpace.page),
                  child: QsPageSkeleton(),
                )
              : _error != null && _messages.isEmpty
                  ? Padding(
                      padding: const EdgeInsets.all(QsSpace.page),
                      child: QsErrorState(
                        title: 'تعذر تحميل المناقشة',
                        body: _error!,
                        onRetry: () => _load(first: true),
                      ),
                    )
                  : _messages.isEmpty
                      ? const Padding(
                          padding: EdgeInsets.all(QsSpace.page),
                          child: QsEmptyState(
                            icon: Icons.forum_outlined,
                            title: 'لسه مفيش رسائل',
                            body: 'ابدأ المناقشة بأول رسالة في الفصل.',
                          ),
                        )
                      : ListView.builder(
                          controller: _scroll,
                          padding: const EdgeInsets.fromLTRB(QsSpace.page,
                              QsSpace.sm, QsSpace.page, QsSpace.md),
                          itemCount: _messages.length + (_hasMore ? 1 : 0),
                          itemBuilder: (context, index) {
                            if (_hasMore && index == 0) {
                              return Padding(
                                padding:
                                    const EdgeInsets.only(bottom: QsSpace.sm),
                                child: QsGhostButton(
                                  label: _loadingOlder
                                      ? 'بنجيب الأقدم…'
                                      : 'رسائل أقدم',
                                  icon: Icons.history_rounded,
                                  height: 44,
                                  onPressed: _loadingOlder ? null : _loadOlder,
                                ),
                              );
                            }
                            final message =
                                _messages[index - (_hasMore ? 1 : 0)];
                            return Padding(
                              // Keyed by id: prepending older messages
                              // used to shift every element by index
                              // and rebuild/re-state all visible bubbles.
                              key: ValueKey(message.id),
                              padding:
                                  const EdgeInsets.only(bottom: QsSpace.sm),
                              child: _MessageBubble(
                                message: message,
                                plain: _plain[message.id] ?? '…',
                                onOpenQuiz: widget.onOpenQuiz,
                              ),
                            );
                          },
                        ),
        ),
        if (canSend)
          Padding(
            padding: const EdgeInsets.fromLTRB(
                QsSpace.page, QsSpace.xs, QsSpace.page, QsSpace.md),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Expanded(
                  child: TextField(
                    controller: _composer,
                    minLines: 1,
                    maxLines: 4,
                    maxLength: 2000,
                    textInputAction: TextInputAction.send,
                    style: QsType.body(t),
                    decoration: const InputDecoration(
                      hintText: 'اكتب رسالتك للفصل…',
                      counterText: '',
                    ),
                    onSubmitted: (_) => _send(),
                  ),
                ),
                const SizedBox(width: QsSpace.sm),
                SizedBox(
                  width: 116,
                  child: QsPrimaryButton(
                    label: 'إرسال',
                    icon: Icons.send_rounded,
                    height: 50,
                    busy: _sending,
                    onPressed: _sending ? null : _send,
                  ),
                ),
              ],
            ),
          )
        else
          Padding(
            padding: const EdgeInsets.fromLTRB(
                QsSpace.page, QsSpace.xs, QsSpace.page, QsSpace.md),
            child: Container(
              padding: const EdgeInsets.all(QsSpace.md),
              decoration: BoxDecoration(
                color: t.paperDeep.withValues(alpha: t.isDark ? .5 : .7),
                borderRadius: BorderRadius.circular(QsRadius.tile),
                border: Border.all(color: t.lineStrong),
              ),
              child: Row(
                children: [
                  Icon(Icons.lock_rounded, size: 18, color: t.accent),
                  const SizedBox(width: QsSpace.xs),
                  Expanded(
                    child: Text(
                      'المعلم قافل رسائل الطلاب في الفصل. تقدر تقرأ المناقشة بس.',
                      style: QsType.small(t),
                    ),
                  ),
                ],
              ),
            ),
          ),
      ],
    );
  }
}

/// One message. A `[QUIZ_EMBED:<id>:<title>]` body — how the web posts
/// a classroom quiz into the discussion — renders as a quiz door.
class _MessageBubble extends StatelessWidget {
  const _MessageBubble({
    required this.message,
    required this.plain,
    required this.onOpenQuiz,
  });

  final ClassroomMessage message;
  final String plain;
  final ValueChanged<String> onOpenQuiz;

  static final RegExp _quizEmbedRe =
      RegExp(r'^\[QUIZ_EMBED:([^:\]]+):([^\]]*)\]$');

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    final mine = message.isMine;
    final embed = _quizEmbedRe.firstMatch(plain.trim());
    final time =
        message.createdAt == null ? '' : parityDateLabel(message.createdAt);
    return Align(
      alignment: mine
          ? AlignmentDirectional.centerEnd
          : AlignmentDirectional.centerStart,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 320),
        child: Column(
          crossAxisAlignment:
              mine ? CrossAxisAlignment.end : CrossAxisAlignment.start,
          children: [
            if (!mine)
              Padding(
                padding: const EdgeInsets.only(bottom: 3),
                child: Text(
                  message.senderName,
                  style: QsType.micro(t)
                      .copyWith(color: t.accent, fontWeight: FontWeight.w800),
                ),
              ),
            if (embed != null)
              QsCard(
                onTap: () => onOpenQuiz(embed.group(1)!),
                semanticLabel: 'بدء اختبار ${embed.group(2)}',
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const QsPill(
                      label: 'كويز مباشر للفصل',
                      icon: Icons.diamond_rounded,
                    ),
                    const SizedBox(height: QsSpace.xs),
                    Text(
                      embed.group(2)!.isEmpty
                          ? 'اختبار الفصل'
                          : embed.group(2)!,
                      style: QsType.cardTitle(t),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      'المعلم عيّن الاختبار ده لفصلك. اضغط للبدء.',
                      style: QsType.small(t),
                    ),
                  ],
                ),
              )
            else
              Container(
                padding: const EdgeInsets.symmetric(
                    horizontal: QsSpace.md, vertical: QsSpace.sm),
                decoration: BoxDecoration(
                  color: mine ? t.primaryFill : t.paperRaised,
                  borderRadius: BorderRadiusDirectional.only(
                    topStart: const Radius.circular(QsRadius.tile),
                    topEnd: const Radius.circular(QsRadius.tile),
                    bottomStart: Radius.circular(mine ? QsRadius.tile : 4),
                    bottomEnd: Radius.circular(mine ? 4 : QsRadius.tile),
                  ),
                  border: Border.all(color: mine ? t.brass : t.lineStrong),
                  boxShadow: t.hardShadow(dx: 2, dy: 2),
                ),
                child: SelectableText(
                  plain,
                  style: QsType.body(t).copyWith(
                    color: mine ? t.onPrimary : t.ink,
                  ),
                ),
              ),
            if (time.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 3),
                child: Text(time, style: QsType.micro(t)),
              ),
          ],
        ),
      ),
    );
  }
}

/// Announcements: the notices board, newest first, with the web's
/// three reactions. Publishing is the creator's door.
class _AnnouncementsTab extends StatefulWidget {
  const _AnnouncementsTab({
    super.key,
    required this.repository,
    required this.workspace,
    required this.onChanged,
    required this.onNotice,
  });

  final QuizSpaceRepository repository;
  final ClassroomWorkspace workspace;
  final Future<void> Function() onChanged;
  final ValueChanged<String> onNotice;

  @override
  State<_AnnouncementsTab> createState() => _AnnouncementsTabState();
}

class _AnnouncementsTabState extends State<_AnnouncementsTab> {
  late List<ClassroomAnnouncement> _announcements =
      widget.workspace.announcements;
  final Set<String> _reacting = {};
  bool _creating = false;

  @override
  void didUpdateWidget(_AnnouncementsTab oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.workspace != widget.workspace) {
      _announcements = widget.workspace.announcements;
    }
  }

  Future<void> _react(ClassroomAnnouncement announcement, String emoji) async {
    // One in-flight reaction per announcement+emoji: a double tap
    // must not stack two optimistic +1s (and two server writes).
    final key = '${announcement.id}|$emoji';
    if (!_reacting.add(key)) return;
    // Optimistic, then reconciled with the server's counts — the
    // web's own pattern for this board.
    setState(() {
      _announcements = [
        for (final item in _announcements)
          if (item.id == announcement.id)
            item.withReactions({
              ...item.reactions,
              emoji: (item.reactions[emoji] ?? 0) + 1,
            })
          else
            item,
      ];
    });
    try {
      final reactions =
          await widget.repository.reactToAnnouncement(announcement.id, emoji);
      if (!mounted) return;
      setState(() {
        _announcements = [
          for (final item in _announcements)
            if (item.id == announcement.id)
              item.withReactions(reactions)
            else
              item,
        ];
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _announcements = [
          for (final item in _announcements)
            if (item.id == announcement.id)
              item.withReactions({
                ...item.reactions,
                emoji: ((item.reactions[emoji] ?? 1) - 1).clamp(0, 1 << 30),
              })
            else
              item,
        ];
      });
      widget.onNotice('تعذر تسجيل تفاعلك دلوقتي. جرّب تاني.');
    } finally {
      _reacting.remove(key);
    }
  }

  Future<void> _create() async {
    // Creator-only, and one sheet at a time: a double tap must not
    // stack two publish sheets (two announcements).
    if (_creating || !widget.workspace.classroom.isCreator) return;
    _creating = true;
    try {
      final created = await QsSheet.show<ClassroomAnnouncement>(
        context,
        builder: (_) => _CreateAnnouncementSheet(
          repository: widget.repository,
          classId: widget.workspace.classroom.id,
        ),
      );
      if (created == null || !mounted) return;
      // A workspace reload may already carry it; never show it twice.
      if (!_announcements.any((item) => item.id == created.id)) {
        setState(() => _announcements = [created, ..._announcements]);
      }
      widget.onNotice('اتنشر الإعلان في لوحة النشرات.');
    } finally {
      _creating = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final isCreator = widget.workspace.classroom.isCreator;
    // Builder, not an eager ListView: the board grows without bound
    // over a school year, and a reaction rebuilds this tab.
    final headerCount = isCreator ? 1 : 0;
    return ListView.builder(
      padding: const EdgeInsets.fromLTRB(
          QsSpace.page, QsSpace.sm, QsSpace.page, QsSpace.xl),
      itemCount: headerCount +
          (_announcements.isEmpty ? 1 : _announcements.length),
      itemBuilder: (context, index) {
        if (isCreator && index == 0) {
          return Padding(
            padding: const EdgeInsets.only(bottom: QsSpace.md),
            child: QsPrimaryButton(
              label: 'نشر إعلان',
              icon: Icons.campaign_rounded,
              onPressed: _create,
            ),
          );
        }
        if (_announcements.isEmpty) {
          return const QsEmptyState(
            icon: Icons.campaign_outlined,
            title: 'لسه مفيش إعلانات',
            body: 'إعلانات المعلم هتظهر هنا أول ما تتنشر.',
          );
        }
        final announcement = _announcements[index - headerCount];
        return Padding(
          key: ValueKey(announcement.id),
          padding: const EdgeInsets.only(bottom: QsSpace.sm),
          child: _AnnouncementCard(
            announcement: announcement,
            onReact: (emoji) => _react(announcement, emoji),
          ),
        );
      },
    );
  }
}

class _AnnouncementCard extends StatelessWidget {
  const _AnnouncementCard({required this.announcement, this.onReact});

  final ClassroomAnnouncement announcement;
  final ValueChanged<String>? onReact;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    const reactions = ['\u{1F44D}', '\u{2764}\u{FE0F}', '\u{1F4A1}'];
    return QsCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              QsPill(
                label: announcement.priorityLabel,
                icon: Icons.campaign_rounded,
                tone: announcement.priority == 'urgent'
                    ? QsPillTone.brick
                    : announcement.priority == 'important'
                        ? QsPillTone.brass
                        : QsPillTone.neutral,
              ),
              const Spacer(),
              Text(
                parityDateLabel(announcement.postedAt),
                style: QsType.micro(t),
              ),
            ],
          ),
          const SizedBox(height: QsSpace.xs),
          SelectableText(announcement.content, style: QsType.body(t)),
          const SizedBox(height: QsSpace.xs),
          Text(
            'نشره ${announcement.postedByName}',
            style: QsType.micro(t),
          ),
          if (onReact != null) ...[
            const SizedBox(height: QsSpace.sm),
            Wrap(
              spacing: QsSpace.xs,
              children: [
                for (final emoji in reactions)
                  Semantics(
                    button: true,
                    label: 'تفاعل $emoji',
                    child: InkWell(
                      borderRadius: BorderRadius.circular(QsRadius.chip),
                      onTap: () => onReact!(emoji),
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 12, vertical: 7),
                        decoration: BoxDecoration(
                          color:
                              t.paperDeep.withValues(alpha: t.isDark ? .5 : .7),
                          borderRadius: BorderRadius.circular(QsRadius.chip),
                          border: Border.all(color: t.lineStrong),
                        ),
                        child: Text(
                          '$emoji ${announcement.reactions[emoji] ?? 0}',
                          style: QsType.small(t)
                              .copyWith(fontWeight: FontWeight.w800),
                        ),
                      ),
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

class _CreateAnnouncementSheet extends StatefulWidget {
  const _CreateAnnouncementSheet({
    required this.repository,
    required this.classId,
  });

  final QuizSpaceRepository repository;
  final String classId;

  @override
  State<_CreateAnnouncementSheet> createState() =>
      _CreateAnnouncementSheetState();
}

class _CreateAnnouncementSheetState extends State<_CreateAnnouncementSheet> {
  final _content = TextEditingController();
  String _priority = 'general';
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
      setState(() => _error = 'اكتب نص الإعلان الأول.');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final created = await widget.repository.createClassroomAnnouncement(
        widget.classId,
        content: content,
        priority: _priority,
      );
      if (mounted) Navigator.of(context).pop(created);
    } on MobileSessionException catch (error) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = error.message;
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = 'تعذر نشر الإعلان دلوقتي. جرّب تاني.';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    const priorities = [
      ('general', 'عام'),
      ('important', 'مهم'),
      ('urgent', 'عاجل'),
    ];
    return QsSheetSurface(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('نشر إعلان', style: QsType.title(t)),
          const SizedBox(height: QsSpace.md),
          TextField(
            controller: _content,
            autofocus: true,
            minLines: 3,
            maxLines: 6,
            maxLength: 2000,
            style: QsType.body(t),
            decoration: const InputDecoration(
              hintText: 'اكتب إعلانك للفصل…',
              counterText: '',
            ),
          ),
          const SizedBox(height: QsSpace.sm),
          Wrap(
            spacing: QsSpace.xs,
            children: [
              for (final (value, label) in priorities)
                ChoiceChip(
                  label: Text(label),
                  selected: _priority == value,
                  onSelected: (_) => setState(() => _priority = value),
                ),
            ],
          ),
          if (_error != null) ...[
            const SizedBox(height: QsSpace.sm),
            Text(_error!, style: QsType.small(t).copyWith(color: t.brick)),
          ],
          const SizedBox(height: QsSpace.md),
          QsPrimaryButton(
            label: 'بث الإعلان',
            icon: Icons.campaign_rounded,
            busy: _busy,
            onPressed: _busy ? null : _submit,
          ),
        ],
      ),
    );
  }
}

/// Members: the roster with roles and presence. Removing a member is
/// the creator's door, behind a confirm that names the member.
class _MembersTab extends StatefulWidget {
  const _MembersTab({
    super.key,
    required this.repository,
    required this.workspace,
    required this.onChanged,
    required this.onNotice,
  });

  final QuizSpaceRepository repository;
  final ClassroomWorkspace workspace;
  final Future<void> Function() onChanged;
  final ValueChanged<String> onNotice;

  @override
  State<_MembersTab> createState() => _MembersTabState();
}

class _MembersTabState extends State<_MembersTab> {
  /// Members with a removal confirm/write already in flight, so a
  /// double tap cannot open two confirms or remove twice.
  final Set<String> _removing = {};

  Future<void> _remove(ClassroomMember member) async {
    // Creator-only at action time too, not just where the icon is
    // drawn, and never the creator row or myself.
    if (!widget.workspace.classroom.isCreator ||
        member.role == 'creator' ||
        member.isMe ||
        _removing.contains(member.studentId)) {
      return;
    }
    // Marked in state so the button visibly disables (the set alone
    // never triggered a rebuild).
    setState(() => _removing.add(member.studentId));
    try {
      await _removeConfirmed(member);
    } finally {
      if (mounted) setState(() => _removing.remove(member.studentId));
    }
  }

  Future<void> _removeConfirmed(ClassroomMember member) async {
    final confirmed = await QsDialog.show<bool>(
      context,
      builder: (dialogContext) {
        final t = dialogContext.qs;
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text('إزالة ${member.name}؟', style: QsType.title(t)),
            const SizedBox(height: QsSpace.xs),
            Text(
              'هيتشال من الفصل ومش هيقدر يدخل المناقشة والإعلانات، ويقدر يرجع بكود الفصل لو شاركته معاه تاني.',
              style: QsType.small(t),
            ),
            const SizedBox(height: QsSpace.md),
            QsPrimaryButton(
              label: 'إزالة من الفصل',
              icon: Icons.person_remove_rounded,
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
    if (confirmed != true) return;
    try {
      await widget.repository.removeClassroomMember(
          widget.workspace.classroom.id, member.studentId);
      widget.onNotice('اتشال ${member.name} من الفصل.');
      await widget.onChanged();
    } on MobileSessionException catch (error) {
      widget.onNotice(error.message);
    } catch (_) {
      widget.onNotice('تعذر إزالة العضو دلوقتي. جرّب تاني.');
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    final workspace = widget.workspace;
    final isCreator = workspace.classroom.isCreator;
    final now = DateTime.now();
    // Builder: a big roster used to build every member card (and
    // avatar) up front in one eager ListView.
    return ListView.builder(
      padding: const EdgeInsets.fromLTRB(
          QsSpace.page, QsSpace.sm, QsSpace.page, QsSpace.xl),
      itemCount: workspace.members.length + 1,
      itemBuilder: (context, index) {
        if (index == 0) {
          return Padding(
            padding: const EdgeInsets.only(bottom: QsSpace.sm),
            child: QsSectionHeader(
                title: 'الأعضاء (${workspace.classroom.memberCount})'),
          );
        }
        final member = workspace.members[index - 1];
        // Computed once: this used to run twice per member per build.
        final presence = member.presenceLabel(now);
        return Padding(
          key: ValueKey(member.studentId),
          padding: const EdgeInsets.only(bottom: QsSpace.sm),
          child: QsCard(
            child: Row(
              children: [
                QsAvatar(
                  photoUrl: member.photoUrl.isEmpty ? null : member.photoUrl,
                  name: member.name,
                  radius: 24,
                ),
                const SizedBox(width: QsSpace.sm),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        member.isMe ? '${member.name} (أنت)' : member.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: QsType.cardTitle(t),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        [
                          member.roleLabel,
                          if (presence != null) presence,
                          if (member.role != 'creator' &&
                              member.completedQuizzes > 0)
                            '${member.completedQuizzes} اختبار محلول',
                          if (member.role != 'creator' && member.avgScore > 0)
                            'معدل ${member.avgScore.round()}%',
                        ].join(' · '),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: QsType.small(t),
                      ),
                    ],
                  ),
                ),
                if (isCreator && member.role != 'creator' && !member.isMe)
                  IconButton(
                    tooltip: 'إزالة ${member.name} من الفصل',
                    icon: Icon(Icons.person_remove_rounded, color: t.brick),
                    onPressed: _removing.contains(member.studentId)
                        ? null
                        : () => _remove(member),
                  ),
              ],
            ),
          ),
        );
      },
    );
  }
}

/// Settings: the web's two student-permission toggles, the invite
/// doors, and delete (creator) / leave (member). There is no rename,
/// description or code regenerate on the web, so none is invented
/// here.
class _SettingsTab extends StatefulWidget {
  const _SettingsTab({
    super.key,
    required this.repository,
    required this.classroom,
    required this.onChanged,
    required this.onNotice,
    required this.onGone,
  });

  final QuizSpaceRepository repository;
  final ClassroomSummary classroom;
  final Future<void> Function() onChanged;
  final ValueChanged<String> onNotice;

  /// After delete/leave the workspace closes back to the list.
  final VoidCallback onGone;

  @override
  State<_SettingsTab> createState() => _SettingsTabState();
}

class _SettingsTabState extends State<_SettingsTab> {
  late bool _allowMessages = widget.classroom.allowStudentMessages;
  late bool _allowMedia = widget.classroom.allowStudentMedia;
  bool _busy = false;

  @override
  void didUpdateWidget(_SettingsTab oldWidget) {
    super.didUpdateWidget(oldWidget);
    // Don't stomp an optimistic toggle still in flight with a stale
    // snapshot arriving from a parent reload.
    if (_busy) return;
    _allowMessages = widget.classroom.allowStudentMessages;
    _allowMedia = widget.classroom.allowStudentMedia;
  }

  Future<void> _toggle({bool? messages, bool? media}) async {
    if (_busy || !widget.classroom.isCreator) return;
    final previousMessages = _allowMessages;
    final previousMedia = _allowMedia;
    setState(() {
      if (messages != null) _allowMessages = messages;
      if (media != null) _allowMedia = media;
      _busy = true;
    });
    try {
      await widget.repository.updateClassroomSettings(
        widget.classroom.id,
        allowStudentMessages: messages,
        allowStudentMedia: media,
      );
      widget.onNotice('اتحفظت صلاحيات طلاب الفصل.');
      await widget.onChanged();
    } on MobileSessionException catch (error) {
      if (mounted) {
        setState(() {
          _allowMessages = previousMessages;
          _allowMedia = previousMedia;
        });
      }
      widget.onNotice(error.message);
    } catch (_) {
      if (mounted) {
        setState(() {
          _allowMessages = previousMessages;
          _allowMedia = previousMedia;
        });
      }
      widget.onNotice('تعذر حفظ إعدادات الفصل دلوقتي. جرّب تاني.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<bool> _confirm({
    required String title,
    required String body,
    required String action,
  }) async {
    final confirmed = await QsDialog.show<bool>(
      context,
      builder: (dialogContext) {
        final t = dialogContext.qs;
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(title, style: QsType.title(t)),
            const SizedBox(height: QsSpace.xs),
            Text(body, style: QsType.small(t)),
            const SizedBox(height: QsSpace.md),
            QsPrimaryButton(
              label: action,
              icon: Icons.warning_amber_rounded,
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
    return confirmed == true;
  }

  Future<void> _delete() async {
    if (_busy || !widget.classroom.isCreator) return;
    final confirmed = await _confirm(
      title: 'حذف الفصل نهائيًا؟',
      body:
          'هيتمسح الفصل وسجلاته: المناقشة والإعلانات والتكليفات والملفات وروابط الأعضاء، ومفيش رجوع.',
      action: 'حذف الفصل',
    );
    if (!confirmed || !mounted) return;
    setState(() => _busy = true);
    try {
      await widget.repository.deleteClassroom(widget.classroom.id);
      widget.onNotice('اتحذف الفصل الدراسي.');
      widget.onGone();
    } on MobileSessionException catch (error) {
      widget.onNotice(error.message);
    } catch (_) {
      widget.onNotice('تعذر حذف الفصل دلوقتي. جرّب تاني.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _leave() async {
    // The creator deletes; leaving is the member's door. Guarding
    // here too keeps a stale button from sending the wrong action.
    if (_busy || widget.classroom.isCreator) return;
    final confirmed = await _confirm(
      title: 'مغادرة الفصل؟',
      body:
          'هتتشال من أعضاء الفصل ومش هتقدر تدخل المناقشة والإعلانات. تقدر ترجع بكود الفصل في أي وقت.',
      action: 'مغادرة الفصل',
    );
    if (!confirmed || !mounted) return;
    setState(() => _busy = true);
    try {
      await widget.repository.leaveClassroom(widget.classroom.id);
      widget.onNotice('غادرت الفصل.');
      widget.onGone();
    } on MobileSessionException catch (error) {
      widget.onNotice(error.message);
    } catch (_) {
      widget.onNotice('تعذر مغادرة الفصل دلوقتي. جرّب تاني.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    final classroom = widget.classroom;
    final isCreator = classroom.isCreator;
    return ListView(
      padding: const EdgeInsets.fromLTRB(
          QsSpace.page, QsSpace.sm, QsSpace.page, QsSpace.xl),
      children: [
        const QsSectionHeader(title: 'صلاحيات الطلاب'),
        const SizedBox(height: QsSpace.sm),
        QsCard(
          padding: EdgeInsets.zero,
          child: Column(
            children: [
              SwitchListTile(
                title:
                    Text('السماح للطلاب بإرسال الرسائل', style: QsType.body(t)),
                subtitle: Text(
                  'مناقشة الفصل مفتوحة للطلاب، مش للمعلم والمشرف بس.',
                  style: QsType.small(t),
                ),
                value: _allowMessages,
                activeThumbColor: t.onPrimary,
                activeTrackColor: t.primaryFill,
                onChanged: isCreator && !_busy
                    ? (value) => _toggle(messages: value)
                    : null,
              ),
              Divider(height: 1, color: t.line),
              SwitchListTile(
                title:
                    Text('السماح برفع ومشاركة الملفات', style: QsType.body(t)),
                subtitle: Text(
                  'الطلاب يقدروا يشاركوا ملفات في حقيبة الفصل.',
                  style: QsType.small(t),
                ),
                value: _allowMedia,
                activeThumbColor: t.onPrimary,
                activeTrackColor: t.primaryFill,
                onChanged: isCreator && !_busy
                    ? (value) => _toggle(media: value)
                    : null,
              ),
            ],
          ),
        ),
        if (!isCreator) ...[
          const SizedBox(height: QsSpace.sm),
          Text(
            'الصلاحيات دي بيعدلها معلم الفصل بس.',
            style: QsType.small(t),
          ),
        ],
        const SizedBox(height: QsSpace.lg),
        const QsSectionHeader(title: 'دعوة الطلاب'),
        const SizedBox(height: QsSpace.sm),
        QsCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('كود الفصل', style: QsType.small(t)),
                        Directionality(
                          textDirection: TextDirection.ltr,
                          child: Text(
                            classroom.code,
                            style: QsType.metric(t).copyWith(letterSpacing: 3),
                          ),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    tooltip: 'نسخ كود الفصل',
                    icon: Icon(Icons.copy_rounded, color: t.accent),
                    onPressed: () async {
                      await Clipboard.setData(
                          ClipboardData(text: classroom.code));
                      widget.onNotice('اتنسخ كود الفصل.');
                    },
                  ),
                ],
              ),
              const SizedBox(height: QsSpace.sm),
              QsGhostButton(
                label: 'نسخ رابط الدعوة',
                icon: Icons.link_rounded,
                height: 46,
                onPressed: () async {
                  await Clipboard.setData(ClipboardData(
                      text:
                          'https://www.quiz-space.live/#/join/${classroom.code}'));
                  widget.onNotice('اتنسخ رابط دعوة الفصل.');
                },
              ),
            ],
          ),
        ),
        const SizedBox(height: QsSpace.lg),
        const QsSectionHeader(title: 'منطقة الخطر'),
        const SizedBox(height: QsSpace.sm),
        QsCard(
          borderColor: t.brick.withValues(alpha: .5),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                isCreator ? 'حذف الفصل نهائيًا' : 'مغادرة الفصل',
                style: QsType.cardTitle(t).copyWith(color: t.brick),
              ),
              const SizedBox(height: 4),
              Text(
                isCreator
                    ? 'هيتمسح الفصل بكل سجلاته وأعضائه، ومفيش رجوع.'
                    : 'هتتشال من أعضاء الفصل، وتقدر ترجع بالكود.',
                style: QsType.small(t),
              ),
              const SizedBox(height: QsSpace.md),
              QsGhostButton(
                label: isCreator ? 'حذف الفصل' : 'مغادرة الفصل',
                icon: isCreator
                    ? Icons.delete_forever_rounded
                    : Icons.logout_rounded,
                height: 48,
                onPressed: _busy ? null : (isCreator ? _delete : _leave),
              ),
            ],
          ),
        ),
      ],
    );
  }
}
