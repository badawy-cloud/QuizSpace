// «الفصول» — the member's classrooms: the ones they created as the
// teacher and the ones they joined as a student, with create-by-name
// and join-by-code exactly as the web has them (Classrooms.tsx: the
// create form is a name only, the join form is the 6-character code).
// A `#/join/<code>` link lands here with the join sheet open and the
// code already filled; joining itself stays one deliberate tap.
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../data/quizspace_repository.dart';
import '../design/qs_motion.dart';
import '../design/qs_tokens.dart';
import '../design/qs_widgets.dart';
import '../models/classroom_models.dart';
import '../widgets/parity_widgets.dart';
import 'classroom_workspace_screen.dart';

class ClassroomsScreen extends StatefulWidget {
  const ClassroomsScreen({
    super.key,
    required this.repository,
    this.initialJoinCode,
    this.onOpenQuiz,
  });

  final QuizSpaceRepository repository;

  /// From a `#/join/<code>` deep link: opens the join flow with the
  /// code filled in.
  final String? initialJoinCode;

  /// Shell hook for quiz embeds in the discussion; without it the
  /// workspace pushes the solve screen itself.
  final ValueChanged<String>? onOpenQuiz;

  @override
  State<ClassroomsScreen> createState() => _ClassroomsScreenState();
}

class _ClassroomsScreenState extends State<ClassroomsScreen> {
  List<ClassroomSummary> _classrooms = const [];
  bool _loading = true;
  String? _error;
  bool _sheetOpen = false;

  /// A double tap on a card must not stack two workspaces.
  bool _openingWorkspace = false;

  /// Only the newest list load may land, so a slow earlier response
  /// cannot resurrect classrooms (or roles) a newer one dropped.
  int _loadGeneration = 0;

  @override
  void initState() {
    super.initState();
    _load();
    final code = widget.initialJoinCode?.trim() ?? '';
    if (code.isNotEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _openJoinSheet(initialCode: code);
      });
    }
  }

  @override
  void didUpdateWidget(ClassroomsScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    // A fresh join link landing on the already-alive screen opens
    // its sheet too, not only the code the screen was born with.
    final code = widget.initialJoinCode?.trim() ?? '';
    if (code.isNotEmpty && code != (oldWidget.initialJoinCode?.trim() ?? '')) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _openJoinSheet(initialCode: code);
      });
    }
  }

  Future<void> _load() async {
    final generation = ++_loadGeneration;
    // Skip the rebuild when nothing visible changes (the first load
    // starts already-loading from initState).
    if (mounted && (!_loading || _error != null)) {
      setState(() {
        _loading = true;
        _error = null;
      });
    }
    try {
      final classrooms = await widget.repository.loadClassrooms();
      if (!mounted || generation != _loadGeneration) return;
      // One rebuild for data + loading-off, not two back to back.
      setState(() {
        _classrooms = classrooms;
        _loading = false;
      });
    } on MobileSessionException catch (error) {
      // Edge not deployed yet, offline, session hiccup — one honest
      // state with the reason and a retry, never an empty list
      // pretending the member has no classrooms.
      if (mounted && generation == _loadGeneration) {
        setState(() {
          _error = error.message;
          _loading = false;
        });
      }
    } catch (_) {
      if (mounted && generation == _loadGeneration) {
        setState(() {
          _error = 'تعذر تحميل فصولك دلوقتي. جرّب تاني.';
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

  Future<void> _openWorkspace(ClassroomSummary classroom) async {
    if (_openingWorkspace) return;
    _openingWorkspace = true;
    try {
      await Navigator.of(context).push(QsRoute(
        builder: (_) => ClassroomWorkspaceScreen(
          repository: widget.repository,
          classroom: classroom,
          onOpenQuiz: widget.onOpenQuiz,
        ),
      ));
    } finally {
      _openingWorkspace = false;
    }
    // Membership, counts or the classroom itself may have changed
    // inside (leave/delete/settings); the list catches up on return.
    if (mounted) _load();
  }

  Future<void> _openCreateSheet() async {
    if (_sheetOpen) return;
    _sheetOpen = true;
    final ClassroomSummary? created;
    try {
      created = await QsSheet.show<ClassroomSummary>(
        context,
        builder: (_) => _CreateClassroomSheet(repository: widget.repository),
      );
    } finally {
      _sheetOpen = false;
    }
    if (created == null || !mounted) return;
    _notice('تم إنشاء فصل «${created.name}». كود الانضمام ${created.code}.');
    _load();
    _openWorkspace(created);
  }

  Future<void> _openJoinSheet({String? initialCode}) async {
    if (_sheetOpen) return;
    _sheetOpen = true;
    final ClassroomSummary? joined;
    try {
      joined = await QsSheet.show<ClassroomSummary>(
        context,
        builder: (_) => _JoinClassroomSheet(
          repository: widget.repository,
          initialCode: initialCode,
        ),
      );
    } finally {
      _sheetOpen = false;
    }
    if (joined == null || !mounted) return;
    _notice('تم الانضمام لفصل «${joined.name}» بنجاح.');
    _load();
    _openWorkspace(joined);
  }

  @override
  Widget build(BuildContext context) {
    final body = ClassroomsView(
      classrooms: _classrooms,
      loading: _loading,
      error: _error,
      onRefresh: _load,
      onOpen: _openWorkspace,
      onCreate: _openCreateSheet,
      onJoin: () => _openJoinSheet(),
    );
    // As a shell tab the shell provides the scaffold; pushed from a
    // join link the screen brings its own.
    if (!Navigator.of(context).canPop()) return body;
    return Scaffold(
      backgroundColor: context.qs.paper,
      body: SafeArea(child: body),
    );
  }
}

/// Split into created/joined in one pass, preserving server order.
/// (The view used to filter the whole list twice on every build.)
@visibleForTesting
(List<ClassroomSummary>, List<ClassroomSummary>) partitionClassrooms(
    List<ClassroomSummary> classrooms) {
  final created = <ClassroomSummary>[];
  final joined = <ClassroomSummary>[];
  for (final classroom in classrooms) {
    (classroom.isCreator ? created : joined).add(classroom);
  }
  return (created, joined);
}

/// Pure list view, renderable without a repository for capture tests.
class ClassroomsView extends StatelessWidget {
  const ClassroomsView({
    super.key,
    required this.classrooms,
    required this.loading,
    required this.error,
    required this.onRefresh,
    required this.onOpen,
    required this.onCreate,
    required this.onJoin,
  });

  final List<ClassroomSummary> classrooms;
  final bool loading;
  final String? error;
  final Future<void> Function() onRefresh;
  final ValueChanged<ClassroomSummary> onOpen;
  final VoidCallback onCreate;
  final VoidCallback onJoin;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    final (created, joined) = partitionClassrooms(classrooms);
    // Slivers with builders: a teacher with many classrooms used to
    // build (and lay out) every card up front in one eager ListView.
    Widget section(String title, List<ClassroomSummary> items) {
      return SliverMainAxisGroup(
        slivers: [
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(
                  QsSpace.page, 0, QsSpace.page, QsSpace.sm),
              child: QsSectionHeader(title: title),
            ),
          ),
          SliverPadding(
            padding: const EdgeInsets.symmetric(horizontal: QsSpace.page),
            sliver: SliverList.builder(
              itemCount: items.length,
              itemBuilder: (context, index) {
                final classroom = items[index];
                return Padding(
                  key: ValueKey(classroom.id),
                  padding: const EdgeInsets.only(bottom: QsSpace.sm),
                  child: QsRise(
                    index: index,
                    child: ClassroomCard(
                      classroom: classroom,
                      onTap: () => onOpen(classroom),
                    ),
                  ),
                );
              },
            ),
          ),
        ],
      );
    }

    return QsPaper(
      child: RefreshIndicator(
        onRefresh: onRefresh,
        color: t.accent,
        backgroundColor: t.paperRaised,
        child: CustomScrollView(
          // Pull-to-refresh must work even when the list is short.
          physics: const AlwaysScrollableScrollPhysics(),
          slivers: [
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(
                  QsSpace.page, QsSpace.lg, QsSpace.page, 0),
              sliver: SliverToBoxAdapter(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    const ParityBackButton(),
                    const ParityHeader(
                      icon: Icons.groups_rounded,
                      title: 'الفصول',
                      subtitle: 'فصولك كمعلم وكطالب، والمناقشات والإعلانات جواها.',
                    ),
                    const SizedBox(height: QsSpace.lg),
                    Row(
                      children: [
                        Expanded(
                          child: QsPrimaryButton(
                            label: 'إنشاء فصل',
                            icon: Icons.add_rounded,
                            onPressed: onCreate,
                          ),
                        ),
                        const SizedBox(width: QsSpace.sm),
                        Expanded(
                          child: QsGhostButton(
                            label: 'انضم بكود',
                            icon: Icons.key_rounded,
                            onPressed: onJoin,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: QsSpace.lg),
                  ],
                ),
              ),
            ),
            if (loading && classrooms.isEmpty)
              const SliverPadding(
                padding: EdgeInsets.symmetric(horizontal: QsSpace.page),
                sliver: SliverToBoxAdapter(child: QsPageSkeleton()),
              )
            else if (error != null && classrooms.isEmpty)
              SliverPadding(
                padding: const EdgeInsets.symmetric(horizontal: QsSpace.page),
                sliver: SliverToBoxAdapter(
                  child: QsErrorState(
                    title: 'تعذر تحميل الفصول',
                    body: error!,
                    onRetry: onRefresh,
                  ),
                ),
              )
            else if (classrooms.isEmpty)
              SliverPadding(
                padding: const EdgeInsets.symmetric(horizontal: QsSpace.page),
                sliver: SliverToBoxAdapter(
                  child: QsEmptyState(
                    icon: Icons.groups_outlined,
                    title: 'لسه مفيش فصول',
                    body:
                        'أنشئ فصلك الأول وشارك كوده مع طلابك، أو انضم لفصل معلمك بالكود اللي اداهولك.',
                    action: QsPrimaryButton(
                      label: 'إنشاء فصل',
                      icon: Icons.add_rounded,
                      expand: false,
                      onPressed: onCreate,
                    ),
                  ),
                ),
              )
            else ...[
              if (created.isNotEmpty) ...[
                section('فصول أنشأتها', created),
                const SliverToBoxAdapter(child: SizedBox(height: QsSpace.sm)),
              ],
              if (joined.isNotEmpty) section('فصول منضم لها', joined),
            ],
            const SliverToBoxAdapter(child: SizedBox(height: QsSpace.xl)),
          ],
        ),
      ),
    );
  }
}

/// One classroom in the list: name, the member's role, how many are in
/// it, and the join code with a copy door.
class ClassroomCard extends StatelessWidget {
  const ClassroomCard(
      {super.key, required this.classroom, required this.onTap});

  final ClassroomSummary classroom;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    return QsCard(
      onTap: onTap,
      semanticLabel: 'فتح فصل ${classroom.name}',
      child: Row(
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
                  style: QsType.cardTitle(t),
                ),
                const SizedBox(height: 4),
                Text(
                  classroom.isCreator
                      ? '${classroom.memberCount} عضو في الفصل'
                      : 'المعلم ${classroom.creatorName} · ${classroom.memberCount} عضو',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: QsType.small(t),
                ),
                const SizedBox(height: QsSpace.xs),
                Wrap(
                  spacing: QsSpace.xs,
                  runSpacing: QsSpace.xs,
                  children: [
                    QsPill(
                      label: classroom.roleLabel,
                      icon: classroom.isCreator
                          ? Icons.school_rounded
                          : Icons.person_rounded,
                      tone: classroom.isCreator
                          ? QsPillTone.brass
                          : QsPillTone.neutral,
                    ),
                    _CodeChip(code: classroom.code),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(width: QsSpace.xs),
          Icon(Icons.chevron_left_rounded, color: t.inkFaint),
        ],
      ),
    );
  }
}

/// The join code, LTR-isolated, tap to copy the code itself.
class _CodeChip extends StatelessWidget {
  const _CodeChip({required this.code});

  final String code;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    return Semantics(
      button: true,
      label: 'نسخ كود الفصل $code',
      child: InkWell(
        borderRadius: BorderRadius.circular(QsRadius.chip),
        onTap: () async {
          await Clipboard.setData(ClipboardData(text: code));
          if (context.mounted) {
            ScaffoldMessenger.of(context).showSnackBar(
                const SnackBar(content: Text('اتنسخ كود الفصل.')));
          }
        },
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
          decoration: BoxDecoration(
            color: t.paperDeep.withValues(alpha: t.isDark ? .5 : .7),
            borderRadius: BorderRadius.circular(QsRadius.chip),
            border: Border.all(color: t.lineStrong),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.copy_rounded, size: 13, color: t.accent),
              const SizedBox(width: 5),
              Directionality(
                textDirection: TextDirection.ltr,
                child: Text(
                  code,
                  style: QsType.micro(t).copyWith(
                    color: t.ink,
                    fontWeight: FontWeight.w900,
                    letterSpacing: 1.2,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Create-by-name sheet. The web's create form is a name only; the
/// code is generated server-side and shown on the card after.
class _CreateClassroomSheet extends StatefulWidget {
  const _CreateClassroomSheet({required this.repository});

  final QuizSpaceRepository repository;

  @override
  State<_CreateClassroomSheet> createState() => _CreateClassroomSheetState();
}

class _CreateClassroomSheetState extends State<_CreateClassroomSheet> {
  final _name = TextEditingController();
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    // Keyboard submit reaches here while the button is disabled;
    // without this a double Enter creates two classrooms.
    if (_busy) return;
    final name = _name.text.trim();
    if (name.length < 2) {
      setState(() => _error = 'اكتب اسم الفصل الأول (حرفين على الأقل).');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final created = await widget.repository.createClassroom(name);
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
          _error = 'تعذر إنشاء الفصل دلوقتي. جرّب تاني.';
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
          Text('إنشاء فصل جديد', style: QsType.title(t)),
          const SizedBox(height: 4),
          Text(
            'هيتولد كود انضمام من ٦ حروف تشاركه مع طلابك.',
            style: QsType.small(t),
          ),
          const SizedBox(height: QsSpace.md),
          TextField(
            controller: _name,
            autofocus: true,
            maxLength: 120,
            textInputAction: TextInputAction.done,
            style: QsType.body(t),
            decoration: const InputDecoration(
              hintText: 'اسم الفصل، زي: أحياء تانية ثانوي',
              counterText: '',
            ),
            onSubmitted: (_) => _submit(),
          ),
          if (_error != null) ...[
            const SizedBox(height: QsSpace.sm),
            Text(_error!, style: QsType.small(t).copyWith(color: t.brick)),
          ],
          const SizedBox(height: QsSpace.md),
          QsPrimaryButton(
            label: 'إنشاء الفصل',
            icon: Icons.add_rounded,
            busy: _busy,
            onPressed: _busy ? null : _submit,
          ),
        ],
      ),
    );
  }
}

/// Join-by-code sheet: type it, paste it, or arrive with it from a
/// link. Codes are case-insensitive; the field shouts them back in
/// capitals the way the teacher shared them.
class _JoinClassroomSheet extends StatefulWidget {
  const _JoinClassroomSheet({required this.repository, this.initialCode});

  final QuizSpaceRepository repository;
  final String? initialCode;

  @override
  State<_JoinClassroomSheet> createState() => _JoinClassroomSheetState();
}

class _JoinClassroomSheetState extends State<_JoinClassroomSheet> {
  late final _code =
      TextEditingController(text: widget.initialCode?.toUpperCase() ?? '');
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _code.dispose();
    super.dispose();
  }

  static final RegExp _joinLinkRe = RegExp(r'#/join/([A-Za-z0-9_-]+)');

  Future<void> _paste() async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    final text = data?.text?.trim() ?? '';
    // A paste landing after submit started must not rewrite the code
    // on screen while a different code is being joined.
    if (text.isEmpty || !mounted || _busy) return;
    // A pasted invite link carries the code after #/join/.
    final fromLink = _joinLinkRe.firstMatch(text);
    setState(
        () => _code.text = (fromLink?.group(1) ?? text).trim().toUpperCase());
  }

  Future<void> _submit() async {
    if (_busy) return;
    final code = _code.text.trim().toUpperCase();
    if (code.length < 3) {
      setState(() => _error = 'اكتب كود الفصل الأول، هتلاقيه عند معلمك.');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final joined = await widget.repository.joinClassroom(code);
      if (mounted) Navigator.of(context).pop(joined);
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
          _error = 'تعذر الانضمام دلوقتي. راجع الكود وجرّب تاني.';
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
          Text('الانضمام لفصل', style: QsType.title(t)),
          const SizedBox(height: 4),
          Text(
            'اكتب كود الفصل اللي معلمك شاركه، أو الصق رابط الدعوة.',
            style: QsType.small(t),
          ),
          const SizedBox(height: QsSpace.md),
          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _code,
                  autofocus: widget.initialCode == null,
                  maxLength: 64,
                  textCapitalization: TextCapitalization.characters,
                  textDirection: TextDirection.ltr,
                  textAlign: TextAlign.center,
                  textInputAction: TextInputAction.done,
                  style: QsType.body(t).copyWith(
                    fontWeight: FontWeight.w900,
                    letterSpacing: 2,
                  ),
                  decoration: const InputDecoration(
                    hintText: 'ABC123',
                    counterText: '',
                  ),
                  onSubmitted: (_) => _submit(),
                ),
              ),
              const SizedBox(width: QsSpace.sm),
              SizedBox(
                width: 104,
                child: QsGhostButton(
                  label: 'لصق',
                  icon: Icons.content_paste_rounded,
                  height: 50,
                  onPressed: _busy ? null : _paste,
                ),
              ),
            ],
          ),
          if (_error != null) ...[
            const SizedBox(height: QsSpace.sm),
            Text(_error!, style: QsType.small(t).copyWith(color: t.brick)),
          ],
          const SizedBox(height: QsSpace.md),
          QsPrimaryButton(
            label: 'انضم للفصل',
            icon: Icons.key_rounded,
            busy: _busy,
            onPressed: _busy ? null : _submit,
          ),
        ],
      ),
    );
  }
}
