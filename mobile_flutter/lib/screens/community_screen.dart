// «المجتمع» — the community feed, the app's door to the web's
// CommunitySection: publish, the six reactions, edit/delete inside the
// web's 2-minute owner window, author → public profile, and admin-only
// viewer insights. The web has no comments and no report/block; report
// and block here are the minimum UGC safety layer (flagged for the web).
//
// The feed paginates by cursor and pull-refreshes; the web loads the
// whole table. Reactions are optimistic with an honest revert; a failed
// publish keeps the draft in the composer.
import 'package:flutter/material.dart';

import '../data/quizspace_repository.dart';
import '../design/qs_motion.dart';
import '../design/qs_tokens.dart';
import '../design/qs_widgets.dart';
import '../models/community_models.dart';
import '../widgets/community_widgets.dart';
import '../widgets/parity_widgets.dart';
import 'messages_screen.dart';
import 'public_profile_screen.dart';

class CommunityScreen extends StatefulWidget {
  const CommunityScreen({super.key, required this.repository});

  final QuizSpaceRepository repository;

  @override
  State<CommunityScreen> createState() => _CommunityScreenState();
}

class _CommunityScreenState extends State<CommunityScreen> {
  List<CommunityPost> _posts = const [];
  bool _loading = true;
  bool _failed = false;
  bool _loadingMore = false;
  bool _isAdmin = false;
  bool _blocksAvailable = false;
  String? _cursorCreatedAt;
  String? _cursorId;
  String _ownName = '';
  String _ownPhotoUrl = '';
  String _ownFrameId = '';
  DateTime _now = DateTime.now();
  final Set<String> _reacting = {};

  /// Posts with a delete/report/block/insights action in flight.
  final Set<String> _acting = {};

  /// Only the newest feed load may land; a load-more that started
  /// before a refresh must not append its stale page (or its older
  /// admin answer) over the refreshed feed.
  int _loadGeneration = 0;

  @override
  void initState() {
    super.initState();
    // Kept alive by the shell: a promotion/demotion confirmed anywhere
    // (shell profile read, an admin action) updates the viewer-insights
    // door here at once, not at the next resume or feed reload.
    _isAdmin = widget.repository.confirmedAdminAccess ?? false;
    widget.repository.adminAccess.addListener(_onAdminAccessChanged);
    _load();
    _loadOwn();
  }

  @override
  void dispose() {
    widget.repository.adminAccess.removeListener(_onAdminAccessChanged);
    super.dispose();
  }

  void _onAdminAccessChanged() {
    final confirmed = widget.repository.confirmedAdminAccess;
    if (!mounted || confirmed == null || confirmed == _isAdmin) return;
    setState(() => _isAdmin = confirmed);
    // Per-post canEdit/canDelete/viewsCount are role snapshots from
    // load time: a demotion must drop admin delete doors on other
    // members' posts at once, and a promotion must gain them, so
    // refresh the feed silently behind the current one.
    _load(silent: true);
  }

  Future<void> _loadOwn() async {
    try {
      final profile = await widget.repository.loadOwnProfile();
      if (!mounted) return;
      setState(() {
        _ownName = profile.name;
        _ownPhotoUrl = profile.photoUrl;
        _ownFrameId = profile.activeFrameId;
      });
    } catch (_) {
      // The composer falls back to the silhouette; the feed is the point.
    }
  }

  Future<void> _load({bool silent = false}) async {
    final generation = ++_loadGeneration;
    if (mounted && !silent) {
      setState(() {
        _loading = true;
        _failed = false;
        _now = DateTime.now();
      });
    }
    try {
      final page = await widget.repository.loadCommunityFeed();
      if (!mounted || generation != _loadGeneration) return;
      setState(() {
        _posts = page.posts;
        _isAdmin = page.isAdmin;
        _blocksAvailable = page.blocksAvailable;
        _cursorCreatedAt = page.nextCursorCreatedAt;
        _cursorId = page.nextCursorId;
      });
    } catch (_) {
      if (mounted && generation == _loadGeneration && !silent) {
        setState(() => _failed = true);
      }
    } finally {
      if (mounted && generation == _loadGeneration && !silent) {
        setState(() => _loading = false);
      }
    }
  }

  Future<void> _loadMore() async {
    if (_loadingMore || _cursorId == null || _cursorCreatedAt == null) return;
    final generation = _loadGeneration;
    setState(() => _loadingMore = true);
    try {
      final page = await widget.repository.loadCommunityFeed(
        cursorCreatedAt: _cursorCreatedAt,
        cursorId: _cursorId,
      );
      if (!mounted || generation != _loadGeneration) return;
      final known = _posts.map((post) => post.id).toSet();
      setState(() {
        _posts = [
          ..._posts,
          ...page.posts.where((post) => !known.contains(post.id)),
        ];
        // A later page is a fresh role answer too: a demotion since the
        // first page must drop the admin viewer-insights door at once.
        _isAdmin = page.isAdmin;
        _cursorCreatedAt = page.nextCursorCreatedAt;
        _cursorId = page.nextCursorId;
        _now = DateTime.now();
      });
    } catch (_) {
      if (mounted) _notice('تعذر تحميل منشورات أقدم دلوقتي. جرّب تاني.');
    } finally {
      if (mounted) setState(() => _loadingMore = false);
    }
  }

  void _notice(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
  }

  String _errorText(Object error, String fallback) =>
      error is MobileSessionException ? error.message : fallback;

  Future<bool> _create(String text) async {
    try {
      final post = await widget.repository.createCommunityPost(
        text,
        clientRequestId: newQuizAttemptKey(),
      );
      if (!mounted) return true;
      setState(() {
        _posts = [post, ..._posts.where((row) => row.id != post.id)];
        _now = DateTime.now();
      });
      _notice('اتنشر منشورك في المجتمع.');
      return true;
    } catch (error) {
      if (mounted) {
        _notice(_errorText(error, 'تعذر نشر المنشور دلوقتي. جرّب تاني.'));
      }
      return false;
    }
  }

  Future<void> _react(CommunityPost post, String reaction) async {
    if (_reacting.contains(post.id)) return;
    _reacting.add(post.id);
    final previous = _posts;
    setState(() {
      _posts = [
        for (final row in _posts)
          if (row.id == post.id) row.toggledReaction(reaction) else row,
      ];
    });
    try {
      final result =
          await widget.repository.togglePostReaction(post.id, reaction);
      if (!mounted) return;
      setState(() {
        _posts = [
          for (final row in _posts)
            if (row.id == post.id)
              row.copyWith(
                reactions: result.reactions,
                myReaction: result.myReaction,
                clearMyReaction: result.myReaction == null,
              )
            else
              row,
        ];
      });
    } catch (error) {
      if (!mounted) return;
      setState(() => _posts = previous);
      _notice(_errorText(error, 'تعذر تحديث التفاعل دلوقتي. جرّب تاني.'));
    } finally {
      _reacting.remove(post.id);
    }
  }

  Future<bool> _edit(CommunityPost post, String text) async {
    if (!post.canEditAt(DateTime.now(), isAdmin: _isAdmin)) {
      _notice('انتهت مهلة تعديل المنشور، التعديل متاح خلال دقيقتين من النشر.');
      return false;
    }
    try {
      final updated =
          await widget.repository.updateCommunityPost(post.id, text);
      if (!mounted) return true;
      setState(() {
        _posts = [
          for (final row in _posts)
            if (row.id == post.id) updated else row,
        ];
      });
      _notice('اتحفظ تعديل المنشور.');
      return true;
    } catch (error) {
      if (mounted) {
        _notice(_errorText(error, 'تعذر حفظ تعديل المنشور دلوقتي. جرّب تاني.'));
      }
      return false;
    }
  }

  Future<void> _delete(CommunityPost post) async {
    if (!post.canDeleteAt(DateTime.now(), isAdmin: _isAdmin) ||
        !_acting.add('delete-${post.id}')) {
      return;
    }
    try {
      await _deleteConfirmed(post);
    } finally {
      _acting.remove('delete-${post.id}');
    }
  }

  Future<void> _deleteConfirmed(CommunityPost post) async {
    final confirmed = await confirmSocialDelete(
      context,
      title: 'حذف المنشور؟',
      body: post.isMine
          ? 'المنشور هيتشال من المجتمع نهائيًا ومش هتقدر ترجّعه.'
          : 'منشور ${post.authorName} هيتشال من المجتمع نهائيًا بصفتك مشرفًا.',
    );
    if (!confirmed || !mounted) return;
    final previous = _posts;
    setState(() => _posts = [
          for (final row in _posts)
            if (row.id != post.id) row,
        ]);
    try {
      await widget.repository.deleteCommunityPost(post.id);
      if (mounted) _notice('اتحذف المنشور.');
    } catch (error) {
      if (!mounted) return;
      setState(() => _posts = previous);
      _notice(_errorText(error, 'تعذر حذف المنشور دلوقتي. جرّب تاني.'));
    }
  }

  Future<void> _report(CommunityPost post) async {
    if (post.isMine || !_blocksAvailable || !_acting.add('report-${post.id}')) {
      return;
    }
    try {
      await _reportChosen(post);
    } finally {
      _acting.remove('report-${post.id}');
    }
  }

  Future<void> _reportChosen(CommunityPost post) async {
    final choice = await showReportSheet(context, title: 'الإبلاغ عن المنشور');
    if (choice == null || !mounted) return;
    try {
      await widget.repository.reportContent(
        targetType: 'post',
        targetId: post.id,
        reason: choice.reason,
        details: choice.details,
      );
      if (mounted) _notice('وصل بلاغك للإدارة. شكرًا إنك حافظت على المجتمع.');
    } catch (error) {
      if (mounted) {
        _notice(_errorText(error, 'تعذر إرسال البلاغ دلوقتي. جرّب تاني.'));
      }
    }
  }

  Future<void> _block(CommunityPost post) async {
    if (post.isMine || !_blocksAvailable || !_acting.add('block-${post.id}')) {
      return;
    }
    try {
      await _blockConfirmed(post);
    } finally {
      _acting.remove('block-${post.id}');
    }
  }

  Future<void> _blockConfirmed(CommunityPost post) async {
    final confirmed = await confirmBlockChange(
      context,
      memberName: post.authorName,
      blocking: true,
    );
    if (!confirmed || !mounted) return;
    try {
      await widget.repository.setUserBlocked(post.authorId, blocked: true);
      if (!mounted) return;
      setState(() => _posts = [
            for (final row in _posts)
              if (row.authorId != post.authorId) row,
          ]);
      _notice('اتحظر ${post.authorName}. منشوراته مش هتظهر لك تاني.');
    } catch (error) {
      if (mounted) {
        _notice(_errorText(error, 'تعذر حظر العضو دلوقتي. جرّب تاني.'));
      }
    }
  }

  void _openAuthor(CommunityPost post) {
    Navigator.of(context).push(QsRoute(
      builder: (_) => PublicProfileScreen(
        repository: widget.repository,
        userId: post.authorId,
      ),
    ));
  }

  Future<void> _openInsights(CommunityPost post) async {
    // Admin-only at action time too: a demotion since the feed
    // loaded must close this door even if a stale button remains.
    if (!_isAdmin || !_acting.add('insights-${post.id}')) return;
    try {
      final insights = await widget.repository.loadCommunityInsights(post.id);
      if (!mounted) return;
      await QsSheet.show<void>(
        context,
        builder: (_) => _InsightsSheet(post: post, insights: insights),
      );
    } catch (error) {
      if (mounted) {
        _notice(_errorText(
            error, 'تعذر تحميل إحصائيات المشاهدات دلوقتي. جرّب تاني.'));
      }
    } finally {
      _acting.remove('insights-${post.id}');
    }
  }

  void _openMessages() {
    Navigator.of(context).push(QsRoute(
      builder: (_) => MessagesScreen(repository: widget.repository),
    ));
  }

  @override
  Widget build(BuildContext context) {
    return CommunityView(
      posts: _posts,
      loading: _loading,
      failed: _failed,
      loadingMore: _loadingMore,
      hasMore: _cursorId != null,
      isAdmin: _isAdmin,
      blocksAvailable: _blocksAvailable,
      ownName: _ownName,
      ownPhotoUrl: _ownPhotoUrl,
      ownFrameId: _ownFrameId,
      now: _now,
      onRefresh: _load,
      onLoadMore: _loadMore,
      onCreate: _create,
      onReact: _react,
      onEdit: _edit,
      onDelete: _delete,
      onReport: _report,
      onBlock: _block,
      onOpenAuthor: _openAuthor,
      onOpenInsights: _openInsights,
      onOpenMessages: _openMessages,
    );
  }
}

/// Pure feed view for captures: composer, posts, and the honest states.
class CommunityView extends StatefulWidget {
  const CommunityView({
    super.key,
    required this.posts,
    required this.loading,
    required this.failed,
    required this.loadingMore,
    required this.hasMore,
    required this.isAdmin,
    required this.blocksAvailable,
    required this.ownName,
    required this.ownPhotoUrl,
    required this.ownFrameId,
    required this.now,
    required this.onRefresh,
    required this.onLoadMore,
    required this.onCreate,
    required this.onReact,
    required this.onEdit,
    required this.onDelete,
    required this.onReport,
    required this.onBlock,
    required this.onOpenAuthor,
    required this.onOpenInsights,
    required this.onOpenMessages,
  });

  final List<CommunityPost> posts;
  final bool loading;
  final bool failed;
  final bool loadingMore;
  final bool hasMore;
  final bool isAdmin;
  final bool blocksAvailable;
  final String ownName;
  final String ownPhotoUrl;
  final String ownFrameId;
  final DateTime now;
  final Future<void> Function() onRefresh;
  final VoidCallback onLoadMore;
  final Future<bool> Function(String text) onCreate;
  final void Function(CommunityPost post, String reaction) onReact;
  final Future<bool> Function(CommunityPost post, String text) onEdit;
  final ValueChanged<CommunityPost> onDelete;
  final ValueChanged<CommunityPost> onReport;
  final ValueChanged<CommunityPost> onBlock;
  final ValueChanged<CommunityPost> onOpenAuthor;
  final ValueChanged<CommunityPost> onOpenInsights;
  final VoidCallback onOpenMessages;

  @override
  State<CommunityView> createState() => _CommunityViewState();
}

class _CommunityViewState extends State<CommunityView> {
  final _composer = TextEditingController();
  bool _publishing = false;
  String? _editingId;
  final _editDraft = TextEditingController();
  bool _savingEdit = false;

  @override
  void dispose() {
    _composer.dispose();
    _editDraft.dispose();
    super.dispose();
  }

  Future<void> _publish() async {
    final text = _composer.text.trim();
    if (text.isEmpty || _publishing) return;
    setState(() => _publishing = true);
    final ok = await widget.onCreate(text);
    if (!mounted) return;
    setState(() => _publishing = false);
    if (ok) _composer.clear();
  }

  Future<void> _saveEdit(CommunityPost post) async {
    final text = _editDraft.text.trim();
    if (text.isEmpty || _savingEdit) return;
    setState(() => _savingEdit = true);
    final ok = await widget.onEdit(post, text);
    if (!mounted) return;
    setState(() {
      _savingEdit = false;
      if (ok) _editingId = null;
    });
  }

  Future<void> _postActions(CommunityPost post) async {
    // Expiry is judged at tap time, not load time: the feed can sit
    // open past the owner's 2-minute window.
    final now = DateTime.now();
    final action = await showSocialActions(
      context,
      title: post.isMine ? 'منشورك' : 'منشور ${post.authorName}',
      actions: [
        if (!post.isMine)
          (
            key: 'profile',
            icon: Icons.person_outline_rounded,
            label: 'عرض ملف العضو',
            danger: false,
          ),
        if (post.canEditAt(now, isAdmin: widget.isAdmin))
          (
            key: 'edit',
            icon: Icons.edit_outlined,
            label: 'تعديل المنشور',
            danger: false,
          ),
        if (post.canDeleteAt(now, isAdmin: widget.isAdmin))
          (
            key: 'delete',
            icon: Icons.delete_outline_rounded,
            label: 'حذف المنشور',
            danger: true,
          ),
        if (!post.isMine && widget.blocksAvailable) ...[
          (
            key: 'report',
            icon: Icons.flag_outlined,
            label: 'الإبلاغ عن المنشور',
            danger: false,
          ),
          (
            key: 'block',
            icon: Icons.block_rounded,
            label: 'حظر ${post.authorName}',
            danger: true,
          ),
        ],
      ],
    );
    if (!mounted || action == null) return;
    switch (action) {
      case 'profile':
        widget.onOpenAuthor(post);
      case 'edit':
        setState(() {
          _editingId = post.id;
          _editDraft.text = post.text;
        });
      case 'delete':
        widget.onDelete(post);
      case 'report':
        widget.onReport(post);
      case 'block':
        widget.onBlock(post);
    }
  }

  bool _onScroll(ScrollNotification notification) {
    if (notification.depth == 0 &&
        notification.metrics.axis == Axis.vertical &&
        widget.hasMore &&
        !widget.loadingMore &&
        notification.metrics.pixels >
            notification.metrics.maxScrollExtent - 420) {
      widget.onLoadMore();
    }
    return false;
  }

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    final showPosts =
        !widget.loading && !widget.failed && widget.posts.isNotEmpty;
    // Footer only while paging or at the true end, as before.
    final showFooter = showPosts && (widget.loadingMore || !widget.hasMore);
    return QsPaper(
      child: RefreshIndicator(
        onRefresh: widget.onRefresh,
        color: t.accent,
        backgroundColor: t.paperRaised,
        child: NotificationListener<ScrollNotification>(
          onNotification: _onScroll,
          // Builder, not children:: the feed paginates without bound,
          // and every loaded post card (avatar, reactions, rise
          // animation) used to build on open and on each reaction /
          // composer rebuild, however far below the fold it sat.
          // Item 0 is the header + composer; then posts (plus the
          // paging footer) or one state widget.
          child: ListView.builder(
            physics: const AlwaysScrollableScrollPhysics(),
            padding: const EdgeInsets.fromLTRB(
                QsSpace.page, QsSpace.lg, QsSpace.page, QsSpace.xl),
            itemCount:
                showPosts ? 1 + widget.posts.length + (showFooter ? 1 : 0) : 2,
            itemBuilder: (context, index) {
              if (index == 0) {
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    ParityHeader(
                      icon: Icons.forum_outlined,
                      title: 'المجتمع',
                      subtitle:
                          'منشورات الأعضاء وأسئلتهم وتجاربهم، زي الموقع بالظبط.',
                    ),
                    const SizedBox(height: QsSpace.sm),
                    Align(
                      alignment: AlignmentDirectional.centerEnd,
                      child: QsPressable(
                        borderRadius: QsRadius.chip,
                        semanticLabel: 'فتح الرسائل المباشرة',
                        onTap: widget.onOpenMessages,
                        child: Container(
                          constraints: const BoxConstraints(minHeight: 44),
                          padding: const EdgeInsets.symmetric(
                              horizontal: 14, vertical: 8),
                          decoration: BoxDecoration(
                            color: t.paperDeep,
                            borderRadius: BorderRadius.circular(QsRadius.chip),
                            border: Border.all(color: t.lineStrong),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(Icons.mail_outline_rounded,
                                  size: 17, color: t.accent),
                              const SizedBox(width: 6),
                              Text(
                                'الرسائل المباشرة',
                                style: QsType.small(t).copyWith(
                                  fontWeight: FontWeight.w900,
                                  color: t.ink,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(height: QsSpace.md),
                    _ComposerCard(
                      controller: _composer,
                      ownName: widget.ownName,
                      ownPhotoUrl: widget.ownPhotoUrl,
                      ownFrameId: widget.ownFrameId,
                      publishing: _publishing,
                      onPublish: _publish,
                    ),
                    const SizedBox(height: QsSpace.lg),
                  ],
                );
              }
              if (!showPosts) {
                if (widget.loading) {
                  return const QsCatalogSkeleton(
                      cards: 3, label: 'نجهّز منشورات المجتمع…');
                }
                if (widget.failed) {
                  return QsErrorState(
                    title: 'تعذر تحميل المجتمع',
                    body:
                        'يمكن الاتصال أو الخدمة لسه بتتفعّل على السيرفر. اتأكد من الإنترنت وجرّب تاني.',
                    onRetry: () => widget.onRefresh(),
                  );
                }
                return const QsEmptyState(
                  icon: Icons.forum_outlined,
                  title: 'لا توجد منشورات حتى الآن',
                  body:
                      'المجتمع فارغ حاليًا. شارك أفكارك أو أسئلتك أو تجربتك وكن أول من يكتب هنا.',
                );
              }
              final i = index - 1;
              if (i >= widget.posts.length) {
                if (widget.loadingMore) {
                  return Padding(
                    padding: const EdgeInsets.symmetric(vertical: QsSpace.md),
                    child: Center(
                      // The spinner animates on its own clock; keep its
                      // repaints from dirtying the post cards around it.
                      child: RepaintBoundary(
                        child: CircularProgressIndicator(color: t.accent),
                      ),
                    ),
                  );
                }
                return Padding(
                  padding: const EdgeInsets.symmetric(vertical: QsSpace.sm),
                  child: Text(
                    'وصلت لآخر المنشورات.',
                    textAlign: TextAlign.center,
                    style: QsType.micro(t),
                  ),
                );
              }
              return QsRise(
                key: widget.posts[i].id.isEmpty
                    ? null
                    : ValueKey(widget.posts[i].id),
                index: i.clamp(0, 5),
                child: Padding(
                  padding: const EdgeInsets.only(bottom: QsSpace.md),
                  child: _PostCard(
                    post: widget.posts[i],
                    now: widget.now,
                    isAdmin: widget.isAdmin,
                    editing: _editingId == widget.posts[i].id,
                    editDraft: _editDraft,
                    savingEdit: _savingEdit,
                    onReact: (reaction) =>
                        widget.onReact(widget.posts[i], reaction),
                    onOpenAuthor: () => widget.onOpenAuthor(widget.posts[i]),
                    onActions: () => _postActions(widget.posts[i]),
                    onOpenInsights: () =>
                        widget.onOpenInsights(widget.posts[i]),
                    onSaveEdit: () => _saveEdit(widget.posts[i]),
                    onCancelEdit: () => setState(() => _editingId = null),
                  ),
                ),
              );
            },
          ),
        ),
      ),
    );
  }
}

class _ComposerCard extends StatelessWidget {
  const _ComposerCard({
    required this.controller,
    required this.ownName,
    required this.ownPhotoUrl,
    required this.ownFrameId,
    required this.publishing,
    required this.onPublish,
  });

  final TextEditingController controller;
  final String ownName;
  final String ownPhotoUrl;
  final String ownFrameId;
  final bool publishing;
  final VoidCallback onPublish;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    return QsCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: SocialMemberLine(
                  name: ownName.trim().isEmpty ? 'حسابي' : ownName.trim(),
                  photoUrl: ownPhotoUrl,
                  frameId: ownFrameId,
                  subtitle: 'شارك المجتمع برأيك أو سؤالك',
                  avatarRadius: 19,
                ),
              ),
            ],
          ),
          const SizedBox(height: QsSpace.sm),
          ValueListenableBuilder<TextEditingValue>(
            valueListenable: controller,
            builder: (context, value, _) => Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                TextField(
                  controller: controller,
                  maxLines: 4,
                  minLines: 2,
                  maxLength: 5000,
                  style: QsType.body(t).copyWith(height: 1.6),
                  decoration: InputDecoration(
                    hintText: 'شارك رأيك في الموقع، أسئلتك، أو تجربتك هنا…',
                    hintStyle: QsType.small(t),
                    counterText:
                        qsIsolate('${value.text.trim().length} / 5000'),
                    counterStyle: QsType.micro(t),
                    filled: true,
                    fillColor: t.paperDeep,
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(QsRadius.tile),
                      borderSide: BorderSide(color: t.lineStrong),
                    ),
                    enabledBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(QsRadius.tile),
                      borderSide: BorderSide(color: t.lineStrong),
                    ),
                    focusedBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(QsRadius.tile),
                      borderSide: BorderSide(color: t.brass, width: 1.6),
                    ),
                  ),
                ),
                const SizedBox(height: QsSpace.sm),
                Row(
                  children: [
                    Icon(Icons.public_rounded, size: 16, color: t.accent),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        'منشورك هيظهر لجميع أعضاء مجتمع QuizSpace.',
                        style: QsType.micro(t).copyWith(height: 1.5),
                      ),
                    ),
                    const SizedBox(width: QsSpace.sm),
                    SizedBox(
                      width: 132,
                      child: QsPrimaryButton(
                        label: 'نشر الآن',
                        icon: Icons.send_rounded,
                        height: 46,
                        busy: publishing,
                        onPressed: value.text.trim().isEmpty || publishing
                            ? null
                            : onPublish,
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _PostCard extends StatelessWidget {
  const _PostCard({
    required this.post,
    required this.now,
    required this.isAdmin,
    required this.editing,
    required this.editDraft,
    required this.savingEdit,
    required this.onReact,
    required this.onOpenAuthor,
    required this.onActions,
    required this.onOpenInsights,
    required this.onSaveEdit,
    required this.onCancelEdit,
  });

  final CommunityPost post;
  final DateTime now;
  final bool isAdmin;
  final bool editing;
  final TextEditingController editDraft;
  final bool savingEdit;
  final ValueChanged<String> onReact;
  final VoidCallback onOpenAuthor;
  final VoidCallback onActions;
  final VoidCallback onOpenInsights;
  final VoidCallback onSaveEdit;
  final VoidCallback onCancelEdit;

  String get _tierLabel => switch (post.authorBadgeTier) {
        'founder' => 'مؤسس',
        'lifetime' => 'عضو مدى الحياة',
        'enterprise' => 'مؤسسات',
        'team' => 'فريق QuizSpace',
        'premium' => 'عضو مميز',
        'pro' => 'عضو محترف',
        _ => '',
      };

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    final edited = post.updatedAt != null &&
        post.createdAt != null &&
        post.updatedAt!
            .isAfter(post.createdAt!.add(const Duration(seconds: 5)));
    final subtitle = [
      socialTimeLabel(post.createdAt, now: now),
      if (edited) 'تم التعديل',
      if (post.isMine) 'منشورك',
    ].where((part) => part.isNotEmpty).join(' · ');
    return QsCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: SocialMemberLine(
                  name: post.authorName,
                  photoUrl: post.authorPhotoUrl,
                  frameId: post.authorFrameId,
                  subtitle: subtitle,
                  onTap: post.isMine ? null : onOpenAuthor,
                ),
              ),
              if (_tierLabel.isNotEmpty) ...[
                const SizedBox(width: QsSpace.xs),
                QsPill(
                  label: _tierLabel,
                  icon: Icons.workspace_premium_rounded,
                  tone: QsPillTone.brass,
                ),
              ],
              QsPressable(
                borderRadius: QsRadius.chip,
                minHitSize: 44,
                semanticLabel: 'خيارات المنشور',
                onTap: onActions,
                child: Container(
                  width: 40,
                  height: 40,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: t.paperDeep,
                    shape: BoxShape.circle,
                    border: Border.all(color: t.lineStrong),
                  ),
                  child: Icon(Icons.more_horiz_rounded,
                      size: 20, color: t.inkSoft),
                ),
              ),
            ],
          ),
          const SizedBox(height: QsSpace.sm),
          if (editing) ...[
            TextField(
              controller: editDraft,
              maxLines: 4,
              minLines: 2,
              maxLength: 5000,
              autofocus: true,
              style: QsType.body(t).copyWith(height: 1.6),
              decoration: InputDecoration(
                hintText: 'نص المنشور',
                hintStyle: QsType.small(t),
                filled: true,
                fillColor: t.paperDeep,
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(QsRadius.tile),
                  borderSide: BorderSide(color: t.lineStrong),
                ),
                enabledBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(QsRadius.tile),
                  borderSide: BorderSide(color: t.brass, width: 1.4),
                ),
                focusedBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(QsRadius.tile),
                  borderSide: BorderSide(color: t.brass, width: 1.6),
                ),
              ),
            ),
            const SizedBox(height: QsSpace.sm),
            Row(
              children: [
                Expanded(
                  child: QsGhostButton(
                    label: 'إلغاء',
                    height: 46,
                    onPressed: savingEdit ? null : onCancelEdit,
                  ),
                ),
                const SizedBox(width: QsSpace.sm),
                Expanded(
                  child: QsPrimaryButton(
                    label: 'حفظ التعديل',
                    icon: Icons.check_rounded,
                    height: 46,
                    busy: savingEdit,
                    onPressed: savingEdit ? null : onSaveEdit,
                  ),
                ),
              ],
            ),
          ] else
            SelectableText(
              post.text,
              style: QsType.body(t).copyWith(height: 1.75, fontSize: 15),
            ),
          if (post.isMine &&
              !isAdmin &&
              post.canEditAt(now, isAdmin: isAdmin)) ...[
            const SizedBox(height: QsSpace.xs),
            Row(
              children: [
                Icon(Icons.timer_outlined, size: 15, color: t.accent),
                const SizedBox(width: 5),
                Expanded(
                  child: Text(
                    'تقدر تعدّل أو تحذف المنشور خلال دقيقتين من النشر، زي الموقع.',
                    style: QsType.micro(t).copyWith(height: 1.5),
                  ),
                ),
              ],
            ),
          ],
          const SizedBox(height: QsSpace.sm),
          Divider(height: 1, color: t.line),
          const SizedBox(height: QsSpace.sm),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: CommunityReactionRow(post: post, onReact: onReact),
              ),
              if (isAdmin && post.viewsCount != null)
                QsPressable(
                  borderRadius: QsRadius.chip,
                  semanticLabel: 'إحصائيات مشاهدات المنشور',
                  onTap: onOpenInsights,
                  child: Container(
                    constraints: const BoxConstraints(minHeight: 44),
                    padding:
                        const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                    decoration: BoxDecoration(
                      color: t.paperDeep,
                      borderRadius: BorderRadius.circular(QsRadius.chip),
                      border: Border.all(color: t.lineStrong),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.visibility_outlined,
                            size: 16, color: t.accent),
                        const SizedBox(width: 5),
                        Text(
                          qsIsolate('${post.viewsCount}'),
                          style: QsType.micro(t).copyWith(
                            fontWeight: FontWeight.w900,
                            color: t.ink,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

class _InsightsSheet extends StatelessWidget {
  const _InsightsSheet({required this.post, required this.insights});

  final CommunityPost post;
  final CommunityInsights insights;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    return QsSheetSurface(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(
            QsSpace.page, QsSpace.sm, QsSpace.page, QsSpace.lg),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                QsIconTile(icon: Icons.visibility_outlined),
                const SizedBox(width: QsSpace.sm),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('تفاصيل وإحصائيات المشاهدات',
                          style: QsType.cardTitle(t)),
                      Text(
                        'إجمالي المشاهدات الفريدة: ${qsIsolate('${insights.viewsCount}')}',
                        style: QsType.micro(t),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: QsSpace.md),
            if (insights.viewers.isEmpty)
              Text(
                'لا توجد مشاهدات مسجلة لهذا المنشور بعد.',
                style: QsType.small(t),
              )
            else
              for (final viewer in insights.viewers)
                Padding(
                  padding: const EdgeInsets.only(bottom: QsSpace.sm),
                  child: SocialMemberLine(
                    name: viewer.userName,
                    subtitle: socialTimeLabel(viewer.createdAt),
                    avatarRadius: 17,
                  ),
                ),
          ],
        ),
      ),
    );
  }
}
