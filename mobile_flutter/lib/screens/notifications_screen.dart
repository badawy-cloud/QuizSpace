// «الإشعارات» — the real inbox behind the bell. Rows come from the web's
// `notifications` table through the session function (admin-only rows are
// filtered on the server for non-admins, as the web centre does). Tapping
// a row marks it read and follows its target — the stored hash link first,
// then the resource it points at — through the same deep-link router the
// shell uses for shared links. A row with no target opens in place.
// Dismiss is a real delete on the server, not a read flag.
import 'package:flutter/material.dart';

import '../data/quizspace_repository.dart';
import '../design/qs_motion.dart';
import '../design/qs_tokens.dart';
import '../design/qs_widgets.dart';
import '../models/inbox_models.dart';
import '../services/deep_link_service.dart';

/// Where a notification row leads, or null when it is read in place. The
/// stored link wins (it is the exact door the sender chose); the resource
/// columns are the fallback, then the type's own section.
DeepLinkTarget? notificationTarget(AppNotification item) {
  if (item.link.isNotEmpty) {
    final fromLink = parseDeepLink(item.link);
    if (fromLink != null) return fromLink;
  }
  final resourceId = item.resourceId.trim();
  switch (item.resourceType.trim().toLowerCase()) {
    case 'quiz':
      if (isValidDeepLinkId(resourceId)) {
        return DeepLinkTarget(DeepLinkKind.quiz, resourceId);
      }
    case 'profile':
    case 'user':
    case 'member':
      if (isValidDeepLinkId(resourceId)) {
        return DeepLinkTarget(DeepLinkKind.profile, resourceId);
      }
    case 'offer':
      return DeepLinkTarget(
          DeepLinkKind.offer, isValidDeepLinkId(resourceId) ? resourceId : '');
    case 'classroom':
    case 'class':
      // The resource id is the classroom's, not a join code; the shell
      // answers with the honest not-yet notice for the section.
      return const DeepLinkTarget(DeepLinkKind.tab, 'classrooms');
  }
  switch (item.type.trim().toLowerCase()) {
    case 'reward':
      return const DeepLinkTarget(DeepLinkKind.tab, 'rewards');
    case 'admin_alert':
      return const DeepLinkTarget(DeepLinkKind.tab, 'admin');
    case 'direct_message':
      return const DeepLinkTarget(DeepLinkKind.tab, 'messages');
    case 'promotion':
      return const DeepLinkTarget(DeepLinkKind.offer, '');
  }
  return null;
}

class NotificationsScreen extends StatefulWidget {
  const NotificationsScreen({
    super.key,
    required this.repository,
    this.onOpenTarget,
    this.onUnreadChanged,
    this.embedded = false,
  });

  final QuizSpaceRepository repository;

  /// True when the list stands inside the bell's panel over a screen rather
  /// than as a page of its own: the panel carries the name and the close
  /// button, so the list drops its own heading and says only what is unread.
  final bool embedded;

  /// Shell router for a row's target; without it the screen can only mark
  /// rows read, so the shell always passes it.
  final ValueChanged<DeepLinkTarget>? onOpenTarget;

  /// Keeps the drawer/header badge in step with this list.
  final ValueChanged<int>? onUnreadChanged;

  @override
  State<NotificationsScreen> createState() => _NotificationsScreenState();
}

class _NotificationsScreenState extends State<NotificationsScreen> {
  List<AppNotification> _items = const [];
  int _unread = 0;
  bool _loading = true;
  bool _failed = false;
  bool _markingAll = false;
  bool _hasMore = false;
  bool _loadingMore = false;

  /// Rows fetched from the server, minus rows dismissed since: the next
  /// page's offset, so dismissing never skips an older notification.
  int _fetchedCount = 0;
  int _dismissedCount = 0;

  /// Read once per load, so relative times in build() never read the clock.
  DateTime _now = DateTime.now();

  /// One generation for every load/mutation: a slow older answer must
  /// not overwrite newer state (a refresh landing after a dismiss
  /// resurrected the row; a page landing after a refresh appended to
  /// the fresh list and skipped rows).
  int _generation = 0;
  int _loadGeneration = 0;
  String? _loadError;
  DateTime? _lastOpenAt;

  @override
  void initState() {
    super.initState();
    _load();
  }

  void _publishUnread() => widget.onUnreadChanged?.call(_unread);

  Future<void> _load() async {
    final generation = ++_generation;
    final loadGeneration = ++_loadGeneration;
    if (mounted) {
      setState(() {
        _loading = true;
        _failed = false;
        _loadError = null;
      });
    }
    try {
      final result = await widget.repository.loadNotifications();
      if (!mounted || generation != _generation) return;
      setState(() {
        _items = result.items;
        _unread = result.unreadCount;
        _fetchedCount = result.items.length;
        _dismissedCount = 0;
        _hasMore = result.items.length >= 50;
        _now = DateTime.now();
      });
      _publishUnread();
    } catch (error) {
      if (!mounted || generation != _generation) return;
      setState(() {
        _failed = true;
        _loadError = arabicErrorOrFallback(error,
            'يمكن الاتصال أو الخدمة لسه بتتفعّل على السيرفر. اتأكد من الإنترنت وجرّب تاني.');
      });
    } finally {
      // The latest load owns the spinner even if a mutation landed
      // meanwhile and invalidated its result.
      if (mounted && loadGeneration == _loadGeneration) {
        setState(() => _loading = false);
      }
    }
  }

  Future<void> _loadMore() async {
    if (_loadingMore) return;
    final generation = _generation;
    setState(() => _loadingMore = true);
    try {
      final result = await widget.repository
          .loadNotifications(offset: _fetchedCount - _dismissedCount);
      if (!mounted) return;
      if (generation != _generation) {
        setState(() => _loadingMore = false);
        return;
      }
      setState(() {
        _fetchedCount += result.items.length;
        _hasMore = result.items.length >= 50;
        _unread = result.unreadCount;
        final known = _items.map((row) => row.id).toSet();
        _items = [
          ..._items,
          ...result.items.where((row) => !known.contains(row.id)),
        ];
        _loadingMore = false;
      });
      _publishUnread();
    } catch (error) {
      if (!mounted) return;
      setState(() => _loadingMore = false);
      if (generation != _generation) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(arabicErrorOrFallback(
              error, 'تعذر تحميل إشعارات أقدم دلوقتي. جرّب تاني.'))));
    }
  }

  Future<void> _markRead(AppNotification item) async {
    // Judge by the row as it stands now, not the captured copy: a
    // second tap with the stale object decremented the badge twice.
    final current = _items.where((row) => row.id == item.id).firstOrNull;
    if (current == null || current.isRead) return;
    setState(() {
      _items = [
        for (final row in _items)
          row.id == item.id ? row.copyWith(isRead: true) : row
      ];
      if (_unread > 0) _unread--;
    });
    _publishUnread();
    try {
      await widget.repository.markNotificationRead(item.id);
    } catch (_) {
      // The row stays read on screen (interrupting navigation for a
      // read flag would be worse), but the badge must not keep a
      // decrement the server never accepted: reconcile quietly.
      if (mounted) {
        try {
          final result = await widget.repository.loadNotifications();
          if (!mounted) return;
          setState(() => _unread = result.unreadCount);
          _publishUnread();
        } catch (_) {}
      }
    }
  }

  Future<void> _markAllRead() async {
    if (_unread == 0 || _markingAll) return;
    _generation += 1;
    final previousUnread = _unread;
    final wasUnreadIds = {
      for (final row in _items)
        if (!row.isRead) row.id
    };
    setState(() {
      _markingAll = true;
      _items = [for (final row in _items) row.copyWith(isRead: true)];
      _unread = 0;
    });
    _publishUnread();
    try {
      await widget.repository.markAllNotificationsRead();
    } catch (error) {
      if (!mounted) return;
      // Surgical rollback: only the rows this action flipped go back,
      // so a dismiss that succeeded meanwhile stays dismissed.
      setState(() {
        _items = [
          for (final row in _items)
            wasUnreadIds.contains(row.id) ? row.copyWith(isRead: false) : row
        ];
        // Restored rows still present, plus the unread beyond the
        // loaded page that this action had also zeroed.
        _unread += _items.where((row) => wasUnreadIds.contains(row.id)).length +
            (previousUnread - wasUnreadIds.length);
      });
      _publishUnread();
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(arabicErrorOrFallback(
              error, 'تعذر تحديد الكل كمقروء دلوقتي. جرّب تاني.'))));
    } finally {
      if (mounted) setState(() => _markingAll = false);
    }
  }

  Future<void> _dismiss(AppNotification item) async {
    final index = _items.indexWhere((row) => row.id == item.id);
    if (index < 0) return;
    final current = _items[index];
    _generation += 1;
    setState(() {
      _items = [
        for (final row in _items)
          if (row.id != item.id) row
      ];
      if (!current.isRead && _unread > 0) _unread--;
    });
    _publishUnread();
    try {
      await widget.repository.dismissNotification(item.id);
      _dismissedCount += 1;
    } catch (error) {
      if (!mounted) return;
      // Put only this row back, where it was; concurrent changes stay.
      setState(() {
        if (!_items.any((row) => row.id == item.id)) {
          final at = index > _items.length ? _items.length : index;
          _items = [..._items]..insert(at, current);
          if (!current.isRead) _unread++;
        }
      });
      _publishUnread();
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(arabicErrorOrFallback(
              error, 'تعذر إخفاء الإشعار دلوقتي. جرّب تاني.'))));
    }
  }

  void _open(AppNotification item) {
    final now = DateTime.now();
    if (_lastOpenAt != null &&
        now.difference(_lastOpenAt!) < const Duration(milliseconds: 600)) {
      return;
    }
    _lastOpenAt = now;
    _markRead(item);
    final target = notificationTarget(item);
    final router = widget.onOpenTarget;
    if (target != null && router != null) {
      router(target);
      return;
    }
    _showDetail(item);
  }

  void _showDetail(AppNotification item) {
    QsSheet.show<void>(
      context,
      builder: (sheetContext) => QsSheetSurface(
        child: _NotificationDetail(
          item: item,
          now: _now,
          onDismiss: () {
            Navigator.of(sheetContext).pop();
            _dismiss(item);
          },
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return NotificationsView(
      items: _items,
      unreadCount: _unread,
      loading: _loading,
      failed: _failed,
      loadError: _loadError,
      markingAll: _markingAll,
      now: _now,
      onRefresh: _load,
      onOpen: _open,
      onMarkRead: _markRead,
      onMarkAllRead: _markAllRead,
      onDismiss: _dismiss,
      hasMore: _hasMore,
      loadingMore: _loadingMore,
      onLoadMore: _loadMore,
      showHeading: !widget.embedded,
    );
  }
}

/// Pure list view, renderable without a repository for capture tests.
class NotificationsView extends StatelessWidget {
  const NotificationsView({
    super.key,
    required this.items,
    required this.unreadCount,
    required this.loading,
    required this.failed,
    this.loadError,
    required this.now,
    required this.onRefresh,
    required this.onOpen,
    required this.onMarkRead,
    required this.onMarkAllRead,
    required this.onDismiss,
    this.markingAll = false,
    this.hasMore = false,
    this.loadingMore = false,
    this.onLoadMore,
    this.showHeading = true,
  });

  final List<AppNotification> items;
  final int unreadCount;
  final bool loading;
  final bool failed;
  final String? loadError;
  final bool markingAll;
  final DateTime now;
  final Future<void> Function() onRefresh;
  final ValueChanged<AppNotification> onOpen;
  final ValueChanged<AppNotification> onMarkRead;
  final VoidCallback onMarkAllRead;
  final ValueChanged<AppNotification> onDismiss;
  final bool hasMore;
  final bool loadingMore;
  final VoidCallback? onLoadMore;

  /// The list's own «الإشعارات» heading. Off inside the bell's panel, where
  /// the panel header already says it and repeating it would be two titles
  /// on one surface.
  final bool showHeading;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    return QsPaper(
      child: RefreshIndicator(
        onRefresh: onRefresh,
        color: t.accent,
        backgroundColor: t.paperRaised,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(
              QsSpace.page, QsSpace.lg, QsSpace.page, QsSpace.xl),
          children: [
            if (showHeading || (!loading && !failed && unreadCount > 0))
              QsRise(
                child: Row(
                  children: [
                    if (showHeading)
                      Expanded(
                        child: Text('الإشعارات',
                            style: QsType.hero(t).copyWith(fontSize: 24)),
                      )
                    else
                      const Spacer(),
                    if (!loading && !failed && unreadCount > 0)
                      QsPill(
                        label: '${qsIsolate('$unreadCount')} غير مقروء',
                        icon: Icons.notifications_active_rounded,
                        tone: QsPillTone.brick,
                      ),
                  ],
                ),
              ),
            if (showHeading) ...[
              const SizedBox(height: 6),
              QsRise(
                index: 1,
                child: Text(
                  'كل اللي وصلك من Quiz Space في مكان واحد.',
                  style: QsType.small(t),
                ),
              ),
            ],
            if (!loading && !failed && unreadCount > 0) ...[
              const SizedBox(height: QsSpace.md),
              QsRise(
                index: 2,
                child: Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: SizedBox(
                    width: 190,
                    child: QsGhostButton(
                      label: markingAll ? 'جارٍ التحديد…' : 'قراءة الكل',
                      icon: Icons.done_all_rounded,
                      height: 46,
                      onPressed: markingAll ? null : onMarkAllRead,
                    ),
                  ),
                ),
              ),
            ],
            const SizedBox(height: QsSpace.lg),
            if (loading)
              const QsCatalogSkeleton(cards: 3, label: 'نجهّز إشعاراتك…')
            else if (failed)
              QsErrorState(
                title: 'تعذر تحميل الإشعارات',
                body: loadError ??
                    'يمكن الاتصال أو الخدمة لسه بتتفعّل على السيرفر. اتأكد من الإنترنت وجرّب تاني.',
                onRetry: () => onRefresh(),
              )
            else if (items.isEmpty)
              QsEmptyState(
                icon: Icons.notifications_none_rounded,
                title: 'مفيش إشعارات لسه',
                body: 'أول ما يوصلك جديد عن اختباراتك أو مكافآتك هيظهر هنا.',
                action: QsPrimaryButton(
                  label: 'تحديث',
                  icon: Icons.refresh_rounded,
                  expand: false,
                  onPressed: () => onRefresh(),
                ),
              )
            else ...[
              for (var i = 0; i < items.length; i++)
                QsRise(
                  index: 2 + i.clamp(0, 5),
                  child: Padding(
                    padding: const EdgeInsets.only(bottom: QsSpace.sm),
                    child: _NotificationRow(
                      item: items[i],
                      now: now,
                      onOpen: () => onOpen(items[i]),
                      onMarkRead: () => onMarkRead(items[i]),
                      onDismiss: () => onDismiss(items[i]),
                    ),
                  ),
                ),
              if (onLoadMore != null)
                QsShowMoreButton(
                  hasMore: hasMore,
                  loading: loadingMore,
                  onPressed: onLoadMore,
                  label: 'عرض المزيد من الإشعارات',
                  endLabel: 'دي كل إشعاراتك',
                ),
            ],
          ],
        ),
      ),
    );
  }
}

class _NotificationRow extends StatelessWidget {
  const _NotificationRow({
    required this.item,
    required this.now,
    required this.onOpen,
    required this.onMarkRead,
    required this.onDismiss,
  });

  final AppNotification item;
  final DateTime now;
  final VoidCallback onOpen;
  final VoidCallback onMarkRead;
  final VoidCallback onDismiss;

  IconData get _icon => switch (item.type.trim().toLowerCase()) {
        'reward' => Icons.emoji_events_outlined,
        'promotion' => Icons.local_offer_outlined,
        'direct_message' => Icons.chat_bubble_outline_rounded,
        'community' => Icons.people_alt_outlined,
        'admin_alert' => Icons.admin_panel_settings_outlined,
        'lesson' => Icons.menu_book_outlined,
        _ => Icons.notifications_outlined,
      };

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    final unread = !item.isRead;
    final when = notificationRelativeTime(item.createdAt, now);
    return QsCard(
      padding: const EdgeInsets.fromLTRB(
          QsSpace.md, QsSpace.md, QsSpace.sm, QsSpace.md),
      borderColor: unread ? t.brass : null,
      onTap: onOpen,
      // No card semantic label: it would exclude the row's own dismiss /
      // mark-read buttons from the semantics tree. The title, body and
      // «جديد» stamp read as the row; the tools keep their own labels.
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          QsIconTile(
              icon: _icon, tone: unread ? t.accent : t.inkFaint, size: 42),
          const SizedBox(width: QsSpace.sm),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: Text(
                        item.title.isEmpty ? 'إشعار من Quiz Space' : item.title,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: QsType.cardTitle(t).copyWith(
                          fontSize: 15,
                          color: unread ? t.ink : t.inkSoft,
                        ),
                      ),
                    ),
                    if (unread) ...[
                      const SizedBox(width: 6),
                      const _UnreadStamp(),
                    ],
                  ],
                ),
                if (item.body.isNotEmpty) ...[
                  const SizedBox(height: 3),
                  Text(
                    item.body,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: QsType.small(t).copyWith(height: 1.55),
                  ),
                ],
                const SizedBox(height: 6),
                Row(
                  children: [
                    if (when.isNotEmpty) ...[
                      Icon(Icons.schedule_rounded, size: 13, color: t.inkFaint),
                      const SizedBox(width: 4),
                      Text(when, style: QsType.micro(t)),
                    ],
                    if (item.senderName.isNotEmpty) ...[
                      const SizedBox(width: 8),
                      Flexible(
                        child: Text(
                          item.senderName,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: QsType.micro(t),
                        ),
                      ),
                    ],
                  ],
                ),
              ],
            ),
          ),
          Column(
            children: [
              _RowTool(
                icon: Icons.close_rounded,
                label: 'إخفاء الإشعار',
                onTap: onDismiss,
              ),
              if (unread)
                _RowTool(
                  icon: Icons.done_rounded,
                  label: 'تحديد كمقروء',
                  onTap: onMarkRead,
                ),
            ],
          ),
        ],
      ),
    );
  }
}

/// The unread mark: a small rotated ink stamp, the family's signature,
/// instead of a plain dot.
class _UnreadStamp extends StatelessWidget {
  const _UnreadStamp();

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    return Transform.rotate(
      angle: -0.07,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(6),
          border: Border.all(color: t.brick, width: 1.4),
        ),
        child: Text(
          'جديد',
          style: QsType.micro(t)
              .copyWith(color: t.brick, fontWeight: FontWeight.w900),
        ),
      ),
    );
  }
}

class _RowTool extends StatelessWidget {
  const _RowTool(
      {required this.icon, required this.label, required this.onTap});

  final IconData icon;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    return QsPressable(
      borderRadius: QsRadius.tile,
      minHitSize: 44,
      semanticLabel: label,
      onTap: onTap,
      child: SizedBox(
        width: 38,
        height: 38,
        child: Icon(icon, size: 18, color: t.inkFaint),
      ),
    );
  }
}

/// A row with nowhere to go, read in full in a sheet — the web's
/// NotificationDetail, native.
class _NotificationDetail extends StatelessWidget {
  const _NotificationDetail(
      {required this.item, required this.now, required this.onDismiss});

  final AppNotification item;
  final DateTime now;
  final VoidCallback onDismiss;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    final when = notificationRelativeTime(item.createdAt, now);
    return Padding(
      padding: const EdgeInsets.fromLTRB(
          QsSpace.page, QsSpace.sm, QsSpace.page, QsSpace.xl),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(item.title.isEmpty ? 'إشعار من Quiz Space' : item.title,
              style: QsType.title(t).copyWith(fontSize: 19)),
          if (when.isNotEmpty || item.senderName.isNotEmpty) ...[
            const SizedBox(height: 4),
            Text(
              [
                if (when.isNotEmpty) when,
                if (item.senderName.isNotEmpty) item.senderName,
              ].join(' · '),
              style: QsType.micro(t),
            ),
          ],
          const SizedBox(height: QsSpace.md),
          Text(
            item.body.isEmpty ? 'مفيش تفاصيل إضافية.' : item.body,
            style: QsType.body(t).copyWith(height: 1.75),
          ),
          const SizedBox(height: QsSpace.lg),
          QsGhostButton(
            label: 'إخفاء الإشعار',
            icon: Icons.delete_outline_rounded,
            onPressed: onDismiss,
          ),
        ],
      ),
    );
  }
}
