// «الإشعارات» — the real inbox behind the bell. Rows come from the web's
// `notifications` table through the session function (admin-only rows are
// filtered on the server for non-admins, as the web centre does). Tapping
// a row marks it read and follows its target — the stored hash link first,
// then the resource it points at — through the same deep-link router the
// shell uses for shared links. A row with no target opens in place.
// Dismiss is a real delete on the server, not a read flag.
import 'dart:async';

import 'package:flutter/material.dart';

import '../data/quizspace_repository.dart';
import '../design/qs_motion.dart';
import '../design/qs_tokens.dart';
import '../design/qs_widgets.dart';
import '../models/inbox_models.dart';
import '../services/deep_link_service.dart';
import '../services/push_service.dart';

/// A server unread count adjusted by the optimistic mutations still in
/// flight. A load that lands while a mark-read is on its way carries a
/// count from before that mark; publishing it raw bounced the badge
/// back up (and a load-more did the same). The pending delta is what
/// the screen has already promised the badge.
int unreadWithPendingDelta(int serverUnread, int pendingDelta) {
  final adjusted = serverUnread + pendingDelta;
  return adjusted < 0 ? 0 : adjusted;
}

/// The unread count a failed mark-all rolls back to: the restored rows
/// still on screen plus the unread that were beyond the loaded page.
/// An assignment, not an increment — a dismiss rollback that landed
/// meanwhile had already counted its row, and adding the full restored
/// count on top counted that row twice.
int markAllRollbackUnread({
  required int previousUnread,
  required int wasUnreadLoaded,
  required int restoredPresent,
}) {
  final beyondPage = previousUnread - wasUnreadLoaded;
  final total = restoredPresent + (beyondPage > 0 ? beyondPage : 0);
  return total < 0 ? 0 : total;
}

/// The next page's server offset. Rows dismissed (or being dismissed)
/// since the fetch are no longer at their old positions: counting only
/// confirmed dismissals meant a load-more during a dismiss skipped the
/// row that had shifted into the dismissed row's place, while counting
/// a dismissal that later fails only repeats a row, which the id
/// filter drops. Repeating is safe; skipping loses a notification.
int nextNotificationsOffset({
  required int fetchedCount,
  required int dismissedCount,
  required int pendingDismissCount,
}) {
  final offset = fetchedCount - dismissedCount - pendingDismissCount;
  return offset < 0 ? 0 : offset;
}

/// Rows with duplicate ids collapsed to their first occurrence. A
/// server page that repeats a row (a join fanning out, a list shifting
/// mid-fetch) rendered it twice, and one dismiss removed both copies
/// while the badge moved once.
List<AppNotification> dedupeNotificationsById(List<AppNotification> items) {
  final seen = <String>{};
  return [
    for (final item in items)
      // A row with no id cannot be marked read, dismissed or keyed;
      // keeping the first blank one also collapsed every other blank
      // row into it. It drops here, as blank-id DM rows already do.
      if (item.id.isNotEmpty && seen.add(item.id)) item,
  ];
}

/// How far the fetched count advances after a page. Only rows actually
/// added advance it — counting a repeat would skip an older row — but
/// a page of pure repeats must still advance by its raw length, or
/// «عرض المزيد» re-requests the same page forever and older rows
/// below it are unreachable.
int fetchedCountAfterPage({
  required int fetchedCount,
  required int freshCount,
  required int rawCount,
}) =>
    fetchedCount + (freshCount == 0 ? rawCount : freshCount);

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
  String? _lastOpenId;

  /// Optimistic unread changes whose server call has not settled yet,
  /// summed. Loads publish `server count + this` (see
  /// [unreadWithPendingDelta]); each mutation removes its own delta
  /// when it settles.
  int _pendingUnreadDelta = 0;

  /// Dismissals optimistic on screen but not yet confirmed, for the
  /// paging offset (see [nextNotificationsOffset]).
  int _pendingDismissCount = 0;

  /// Loads that actually landed. A mutation that settles after a load
  /// landed during it reconciles the badge from the server, because
  /// that load's snapshot may predate the mutation.
  int _loadsLanded = 0;

  /// The load already running, so pull-to-refresh spam joins it
  /// instead of stacking identical requests.
  Future<void>? _activeLoad;

  /// The account this list belongs to. A direct account switch with
  /// the screen still mounted must not show or mutate the previous
  /// account's inbox.
  String? _ownerUid;

  /// Bumped on every owner reset. Mutations capture it and apply
  /// their settle-time badge/offset arithmetic only while it stands:
  /// a mark-all or dismiss from the previous account settling after
  /// the switch used to rewrite the new account's badge and paging
  /// offset with the old account's numbers.
  int _listEpoch = 0;
  bool _ownerCheckScheduled = false;

  String? get _currentUid {
    try {
      return widget.repository.currentUser?.uid;
    } catch (_) {
      return null;
    }
  }

  /// Clears every piece of list state for a new owner, pending
  /// optimistic counters included — a delta left over from the old
  /// account undercounted the new account's badge on its first load.
  /// Call inside setState.
  void _resetListState() {
    _listEpoch += 1;
    _items = const [];
    _unread = 0;
    _fetchedCount = 0;
    _dismissedCount = 0;
    _pendingUnreadDelta = 0;
    _pendingDismissCount = 0;
    _markingAll = false;
    _loadingMore = false;
    _hasMore = false;
    _failed = false;
    _loadError = null;
    _lastOpenId = null;
    _lastOpenAt = null;
  }

  /// True when the signed-in account is no longer the list's owner:
  /// the list resets to the new account and reloads, and the caller's
  /// action (a tap meant for the old account's row) does not run.
  bool _ownerChanged() {
    final uid = _currentUid;
    if (uid == _ownerUid) return false;
    _ownerUid = uid;
    if (mounted) {
      setState(_resetListState);
      _publishUnread();
    }
    unawaited(_load());
    return true;
  }

  @override
  void initState() {
    super.initState();
    _ownerUid = _currentUid;
    _load();
  }

  void _publishUnread() => widget.onUnreadChanged?.call(_unread);

  Future<void> _load() {
    final active = _activeLoad;
    if (active != null) return active;
    final future = _loadNow();
    _activeLoad = future;
    unawaited(future.whenComplete(() {
      if (identical(_activeLoad, future)) _activeLoad = null;
    }));
    return future;
  }

  Future<void> _loadNow() async {
    final ownerAtStart = _currentUid;
    final generation = ++_generation;
    final loadGeneration = ++_loadGeneration;
    if (mounted) {
      setState(() {
        // A refresh over rows already on screen keeps them visible
        // (the pull indicator is its spinner); blanking to a skeleton
        // on every pull lost the member's place in the list.
        _loading = _items.isEmpty;
        _failed = false;
        _loadError = null;
      });
    }
    try {
      final result = await widget.repository.loadNotifications();
      if (!mounted) return;
      if (_currentUid != ownerAtStart) {
        // The account switched under this load: its rows belong to
        // the previous account. Reset and load the new account's.
        _ownerUid = _currentUid;
        setState(_resetListState);
        _publishUnread();
        return _loadNow();
      }
      if (generation != _generation) return;
      _loadsLanded += 1;
      setState(() {
        _items = dedupeNotificationsById(result.items);
        _unread =
            unreadWithPendingDelta(result.unreadCount, _pendingUnreadDelta);
        // The raw page length is the server offset consumed, even
        // when duplicate rows were collapsed for display.
        _fetchedCount = result.items.length;
        _dismissedCount = 0;
        _hasMore = result.items.length >= 50;
        _now = DateTime.now();
      });
      _publishUnread();
    } catch (error) {
      if (!mounted) return;
      if (_currentUid != ownerAtStart) {
        // The failure belongs to the previous account's load; the new
        // account gets its own load, not the old account's error.
        _ownerUid = _currentUid;
        setState(_resetListState);
        _publishUnread();
        return _loadNow();
      }
      if (generation != _generation) return;
      if (_items.isNotEmpty) {
        // A failed refresh over a readable list is a notice, not a
        // replacement error screen that throws the list away.
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
            content: Text(arabicErrorOrFallback(
                error, 'تعذر تحديث الإشعارات دلوقتي. جرّب تاني.'))));
        return;
      }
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
    // _activeLoad too: a refresh over visible rows no longer raises
    // _loading, and paging mid-refresh appended a page fetched
    // against the pre-refresh offset.
    if (_loadingMore || _loading || _activeLoad != null) return;
    if (_ownerChanged()) return;
    final generation = _generation;
    final epoch = _listEpoch;
    final ownerAtStart = _ownerUid;
    setState(() => _loadingMore = true);
    try {
      final result = await widget.repository.loadNotifications(
          offset: nextNotificationsOffset(
        fetchedCount: _fetchedCount,
        dismissedCount: _dismissedCount,
        pendingDismissCount: _pendingDismissCount,
      ));
      if (!mounted) return;
      if (_currentUid != ownerAtStart) {
        // Only this epoch's spinner is ours to clear: after a reset a
        // new account's load-more may already own the flag.
        if (epoch == _listEpoch) setState(() => _loadingMore = false);
        _ownerChanged();
        return;
      }
      if (generation != _generation) {
        if (epoch == _listEpoch) setState(() => _loadingMore = false);
        return;
      }
      _loadsLanded += 1;
      setState(() {
        _hasMore = result.items.length >= 50;
        // Paging must not bounce the badge back over an optimistic
        // mark-read still in flight.
        _unread =
            unreadWithPendingDelta(result.unreadCount, _pendingUnreadDelta);
        final known = _items.map((row) => row.id).toSet();
        // known.add also collapses duplicates inside the page itself.
        final fresh = [
          for (final row in result.items)
            if (row.id.isNotEmpty && known.add(row.id)) row,
        ];
        _fetchedCount = fetchedCountAfterPage(
          fetchedCount: _fetchedCount,
          freshCount: fresh.length,
          rawCount: result.items.length,
        );
        _items = [..._items, ...fresh];
        _now = DateTime.now();
        _loadingMore = false;
      });
      _publishUnread();
    } catch (error) {
      if (!mounted) return;
      if (epoch == _listEpoch) setState(() => _loadingMore = false);
      if (_currentUid != ownerAtStart) {
        _ownerChanged();
        return;
      }
      if (generation != _generation) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(arabicErrorOrFallback(
              error, 'تعذر تحميل إشعارات أقدم دلوقتي. جرّب تاني.'))));
    }
  }

  /// Re-reads the badge from the server after a mutation settled over
  /// a load that may have snapshotted before it. Returns false when
  /// the server could not be asked, so the caller can fall back to
  /// its own arithmetic.
  Future<bool> _reconcileUnread() async {
    final epoch = _listEpoch;
    final ownerAtStart = _ownerUid;
    try {
      final count = await widget.repository.loadUnreadNotificationCount();
      // A count read for the previous account must not land on the
      // new account's badge.
      if (!mounted || epoch != _listEpoch || _currentUid != ownerAtStart) {
        return false;
      }
      setState(
          () => _unread = unreadWithPendingDelta(count, _pendingUnreadDelta));
      _publishUnread();
      return true;
    } catch (_) {
      return false;
    }
  }

  Future<void> _markRead(AppNotification item) async {
    if (_ownerChanged()) return;
    // Judge by the row as it stands now, not the captured copy: a
    // second tap with the stale object decremented the badge twice.
    final current = _items.where((row) => row.id == item.id).firstOrNull;
    if (current == null || current.isRead) return;
    final loadsAtStart = _loadsLanded;
    final epoch = _listEpoch;
    _pendingUnreadDelta -= 1;
    setState(() {
      _items = [
        for (final row in _items)
          row.id == item.id ? row.copyWith(isRead: true) : row
      ];
      if (_unread > 0) _unread--;
      _now = DateTime.now();
    });
    _publishUnread();
    // Its tray copy goes with the read.
    unawaited(PushService.cancelTrayNotification(item.id));
    try {
      await widget.repository.markNotificationRead(item.id);
      // Settling after an owner reset: the reset already cleared the
      // pending delta, so handing it back would invent +1 for the
      // new account.
      if (epoch != _listEpoch) return;
      _pendingUnreadDelta += 1;
      if (mounted && _loadsLanded != loadsAtStart) {
        await _reconcileUnread();
      }
    } catch (_) {
      if (epoch != _listEpoch) return;
      _pendingUnreadDelta += 1;
      // The row stays read on screen (interrupting navigation for a
      // read flag would be worse), but the badge must not keep a
      // decrement the server never accepted: reconcile quietly, and
      // if even that fails, give the decrement back — unless the row
      // was dismissed meanwhile, when the server no longer counts it.
      if (mounted && !await _reconcileUnread() && mounted) {
        if (_items.any((row) => row.id == item.id)) {
          setState(() => _unread += 1);
          _publishUnread();
        }
      }
    }
  }

  Future<void> _markAllRead() async {
    if (_unread == 0 || _markingAll) return;
    if (_ownerChanged()) return;
    _generation += 1;
    final loadsAtStart = _loadsLanded;
    final epoch = _listEpoch;
    final previousUnread = _unread;
    _pendingUnreadDelta -= previousUnread;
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
      if (epoch != _listEpoch) return;
      _pendingUnreadDelta += previousUnread;
      if (mounted && _loadsLanded != loadsAtStart) {
        await _reconcileUnread();
      }
    } catch (error) {
      // A rollback after an owner reset would stamp the old
      // account's unread total onto the new account's badge.
      if (epoch != _listEpoch) return;
      _pendingUnreadDelta += previousUnread;
      if (!mounted) return;
      // Surgical rollback: only the rows this action flipped go back,
      // so a dismiss that succeeded meanwhile stays dismissed. The
      // badge is assigned, not incremented: a dismiss rollback that
      // landed meanwhile already counted its row once.
      setState(() {
        _items = [
          for (final row in _items)
            wasUnreadIds.contains(row.id) ? row.copyWith(isRead: false) : row
        ];
        _unread = markAllRollbackUnread(
          previousUnread: previousUnread,
          wasUnreadLoaded: wasUnreadIds.length,
          restoredPresent:
              _items.where((row) => wasUnreadIds.contains(row.id)).length,
        );
      });
      _publishUnread();
      if (_loadsLanded != loadsAtStart) {
        await _reconcileUnread();
        if (!mounted) return;
      }
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(arabicErrorOrFallback(
              error, 'تعذر تحديد الكل كمقروء دلوقتي. جرّب تاني.'))));
    } finally {
      // Not after a reset: the flag may now belong to the new
      // account's own mark-all, and clearing it re-arms a double tap.
      if (mounted && epoch == _listEpoch) {
        setState(() => _markingAll = false);
      }
    }
  }

  Future<void> _dismiss(AppNotification item) async {
    if (_ownerChanged()) return;
    final index = _items.indexWhere((row) => row.id == item.id);
    if (index < 0) return;
    final current = _items[index];
    _generation += 1;
    final loadsAtStart = _loadsLanded;
    final epoch = _listEpoch;
    _pendingDismissCount += 1;
    if (!current.isRead) _pendingUnreadDelta -= 1;
    setState(() {
      _items = [
        for (final row in _items)
          if (row.id != item.id) row
      ];
      if (!current.isRead && _unread > 0) _unread--;
      _now = DateTime.now();
    });
    _publishUnread();
    // Its tray copy goes with the dismissal.
    unawaited(PushService.cancelTrayNotification(item.id));
    try {
      await widget.repository.dismissNotification(item.id);
      // After an owner reset these counters are the new account's;
      // the old dismissal must not shift its paging offset.
      if (epoch != _listEpoch) return;
      _pendingDismissCount -= 1;
      if (!current.isRead) _pendingUnreadDelta += 1;
      _dismissedCount += 1;
      if (mounted && _loadsLanded != loadsAtStart) {
        await _reconcileUnread();
      }
    } catch (error) {
      if (epoch != _listEpoch) return;
      _pendingDismissCount -= 1;
      if (!current.isRead) _pendingUnreadDelta += 1;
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
      // A mark-all that settled meanwhile may already have read this
      // row on the server; the badge follows the server, not the
      // rollback arithmetic, whenever that race is possible.
      if (_markingAll || _loadsLanded != loadsAtStart) {
        await _reconcileUnread();
        if (!mounted) return;
      }
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(arabicErrorOrFallback(
              error, 'تعذر إخفاء الإشعار دلوقتي. جرّب تاني.'))));
    }
  }

  void _open(AppNotification item) {
    if (_ownerChanged()) return;
    final now = DateTime.now();
    // Debounce the same row's double-tap only: the old global window
    // swallowed a deliberate tap on a different row right after.
    if (_lastOpenId == item.id &&
        _lastOpenAt != null &&
        now.difference(_lastOpenAt!) < const Duration(milliseconds: 600)) {
      return;
    }
    _lastOpenAt = now;
    _lastOpenId = item.id;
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
          // Fresh at open: _now is the last load's clock, and a sheet
          // opened minutes later showed a stale relative time.
          now: DateTime.now(),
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
    // Passive switch: the account can change while this screen stays
    // mounted with nobody tapping it, and the previous account's
    // rows must not sit on screen until the first tap notices.
    if (_currentUid != _ownerUid && !_ownerCheckScheduled) {
      _ownerCheckScheduled = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _ownerCheckScheduled = false;
        if (mounted) _ownerChanged();
      });
    }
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
    final showRows = !loading && !failed && items.isNotEmpty;
    return QsPaper(
      child: RefreshIndicator(
        onRefresh: onRefresh,
        color: t.accent,
        backgroundColor: t.paperRaised,
        // Builder, not children:: pages keep appending (50 at a time),
        // and every loaded row used to build — with its rise animation
        // — on open and on each mark-read/dismiss rebuild, however far
        // below the fold it sat. Item 0 is the header; then rows (plus
        // the show-more footer) or one state widget.
        child: ListView.builder(
          padding: const EdgeInsets.fromLTRB(
              QsSpace.page, QsSpace.lg, QsSpace.page, QsSpace.xl),
          itemCount:
              showRows ? 1 + items.length + (onLoadMore != null ? 1 : 0) : 2,
          itemBuilder: (context, index) {
            if (index == 0) {
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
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
                ],
              );
            }
            if (!showRows) {
              if (loading) {
                return const QsCatalogSkeleton(
                    cards: 3, label: 'نجهّز إشعاراتك…');
              }
              if (failed) {
                return QsErrorState(
                  title: 'تعذر تحميل الإشعارات',
                  body: loadError ??
                      'يمكن الاتصال أو الخدمة لسه بتتفعّل على السيرفر. اتأكد من الإنترنت وجرّب تاني.',
                  onRetry: () => onRefresh(),
                );
              }
              return QsEmptyState(
                icon: Icons.notifications_none_rounded,
                title: 'مفيش إشعارات لسه',
                body: 'أول ما يوصلك جديد عن اختباراتك أو مكافآتك هيظهر هنا.',
                action: QsPrimaryButton(
                  label: 'تحديث',
                  icon: Icons.refresh_rounded,
                  expand: false,
                  onPressed: () => onRefresh(),
                ),
              );
            }
            final i = index - 1;
            if (i >= items.length) {
              return QsShowMoreButton(
                hasMore: hasMore,
                loading: loadingMore,
                onPressed: onLoadMore,
                label: 'عرض المزيد من الإشعارات',
                endLabel: 'دي كل إشعاراتك',
              );
            }
            return QsRise(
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
            );
          },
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
