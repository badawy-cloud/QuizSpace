// «المحفوظة» — the member's saved quizzes, the app's door to the web's
// bookmarks list. Cards open the solve screen; the filled bookmark on each
// card removes it (optimistic, reverted with an honest message if the
// server refuses). A saved row whose quiz is gone or went private stays
// visible as a removable stub instead of silently vanishing.
import 'dart:async';

import 'package:flutter/material.dart';

import '../data/quizspace_repository.dart';
import '../design/qs_motion.dart';
import '../design/qs_tokens.dart';
import '../design/qs_widgets.dart';
import '../models/inbox_models.dart';
import '../models/profile_models.dart';
import 'quiz_solve_screen.dart';

/// The saved-count pill in words that agree with the number: «1 اختبار
/// محفوظ» / «2 اختبار محفوظ» read as machine Arabic beside the cards.
String bookmarksCountLabel(int count) {
  final n = count < 0 ? 0 : count;
  return switch (n) {
    0 => 'مفيش اختبارات محفوظة',
    1 => 'اختبار محفوظ واحد',
    2 => 'اختباران محفوظان',
    >= 3 && <= 10 => '${qsIsolate('$n')} اختبارات محفوظة',
    _ => '${qsIsolate('$n')} اختبارًا محفوظًا',
  };
}

/// Rows the list may draw: blank ids dropped (a card keyed by '' can
/// neither open nor be removed honestly), duplicates collapsed to the
/// first row, and this session's removals kept out.
List<BookmarkedQuiz> visibleBookmarkedQuizzes(
  List<BookmarkedQuiz> items,
  Set<String> removedIds,
) {
  final seen = <String>{};
  return [
    for (final item in items)
      if (item.quizId.trim().isNotEmpty &&
          !removedIds.contains(item.quizId) &&
          seen.add(item.quizId))
        item,
  ];
}

/// A title safe to quote in a snackbar; a blank title used to leave
/// «اتشال «» من المحفوظة».
String bookmarkQuizTitle(BookmarkedQuiz item) {
  final title = item.quiz?.title.trim() ?? '';
  return title.isEmpty ? 'الاختبار' : title;
}

class BookmarksScreen extends StatefulWidget {
  const BookmarksScreen({super.key, required this.repository, this.onOpenQuiz});

  final QuizSpaceRepository repository;

  /// Shell hook for opening a quiz; without it the screen pushes the solve
  /// screen itself, so the tab also works as a pushed route.
  final ValueChanged<String>? onOpenQuiz;

  @override
  State<BookmarksScreen> createState() => _BookmarksScreenState();
}

class _BookmarksScreenState extends State<BookmarksScreen> {
  List<BookmarkedQuiz> _items = const [];
  bool _loading = true;
  bool _failed = false;
  String? _failureMessage;
  int _loadGeneration = 0;

  /// Ids removed during this screen's life (optimistically, then
  /// confirmed). A refresh snapshot from before the removal — or a
  /// stale server read after it — must never resurrect them. A
  /// failed removal lifts its tombstone and restores the row.
  final Set<String> _removedIds = {};
  final Set<String> _removing = {};
  bool _navBusy = false;
  DateTime? _lastOpenAt;
  StreamSubscription<dynamic>? _authSubscription;
  String? _knownUid;

  String? get _currentUid {
    try {
      final uid = widget.repository.currentUser?.uid;
      return (uid == null || uid.isEmpty) ? null : uid;
    } catch (_) {
      return null;
    }
  }

  @override
  void initState() {
    super.initState();
    _knownUid = _currentUid;
    // The shell is keyed by uid, so an account switch normally
    // recreates this screen; this listener is the belt to that brace
    // for any host that keeps it mounted across accounts — the
    // previous member's saved list (and its removal tombstones) must
    // never stay on the next member's screen.
    _listenAuth();
    _load();
  }

  void _listenAuth() {
    try {
      _authSubscription = widget.repository.authChanges.listen((user) {
        final uid = (user?.uid ?? '').isEmpty ? null : user!.uid;
        if (uid == _knownUid) return;
        _knownUid = uid;
        _resetForAccount();
      }, onError: (_) {});
    } catch (_) {
      _authSubscription = null;
    }
  }

  @override
  void didUpdateWidget(BookmarksScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.repository != widget.repository) {
      _authSubscription?.cancel();
      _knownUid = _currentUid;
      _listenAuth();
      _resetForAccount();
    }
  }

  @override
  void dispose() {
    _authSubscription?.cancel();
    super.dispose();
  }

  void _resetForAccount() {
    _loadGeneration++;
    _removedIds.clear();
    if (!mounted) return;
    setState(() {
      _items = const [];
      _failed = false;
      _failureMessage = null;
      _loading = true;
    });
    _load();
  }

  /// True when the account changed since [uid] was captured. The auth
  /// listener normally resets first; if its event was missed, reset
  /// here so a stale result never lands on the new account.
  bool _switchedSince(String? uid) {
    if (_currentUid == uid) return false;
    if (_knownUid == _currentUid) {
      // Listener already reset for this account.
      return true;
    }
    _knownUid = _currentUid;
    _resetForAccount();
    return true;
  }

  Future<void> _load() async {
    final generation = ++_loadGeneration;
    final uid = _currentUid;
    if (mounted) {
      setState(() {
        _loading = _items.isEmpty;
        // A refresh banner stays until a load lands; only a first
        // load (nothing to keep) clears the failure state up front.
        if (_items.isEmpty) {
          _failed = false;
          _failureMessage = null;
        }
      });
    }
    try {
      final result = await widget.repository.loadBookmarks();
      if (!mounted || generation != _loadGeneration) return;
      if (_switchedSince(uid)) return;
      setState(() {
        _items = visibleBookmarkedQuizzes(result.items, _removedIds);
        _failed = false;
        _failureMessage = null;
      });
    } catch (error) {
      // One honest state with a retry, naming the real cause.
      if (mounted &&
          generation == _loadGeneration &&
          !_switchedSince(uid)) {
        setState(() {
          _failed = true;
          _failureMessage = error is MobileSessionException
              ? error.message
              : null;
        });
      }
    } finally {
      if (mounted && generation == _loadGeneration) {
        setState(() => _loading = false);
      }
    }
  }

  Future<void> _open(BookmarkedQuiz item) async {
    // Duplicate taps stacked two solve routes. The shell hook gives
    // no future to await, so it is debounced; a direct push is
    // awaited until the member comes back.
    final now = DateTime.now();
    if (_navBusy ||
        (_lastOpenAt != null &&
            now.difference(_lastOpenAt!) <
                const Duration(milliseconds: 800))) {
      return;
    }
    _lastOpenAt = now;
    final hook = widget.onOpenQuiz;
    if (hook != null) {
      hook(item.quizId);
      return;
    }
    _navBusy = true;
    try {
      await Navigator.of(context).push(QsRoute(
        builder: (_) => QuizSolveScreen(
            repository: widget.repository, quizId: item.quizId),
      ));
    } finally {
      _navBusy = false;
    }
  }

  Future<void> _remove(BookmarkedQuiz item) async {
    // A second remove tap on the same row used to race the first:
    // whichever failed restored the row over the other's success.
    if (!_removing.add(item.quizId)) return;
    // Captured with the tap: the server call below runs as this
    // account, and its result (snackbar, restore) must not land on
    // whoever signs in next while it is in flight.
    final uid = _currentUid;
    final removedIndex = _items.indexWhere((row) => row.quizId == item.quizId);
    if (removedIndex < 0) {
      _removing.remove(item.quizId);
      return;
    }
    _removedIds.add(item.quizId);
    // Invalidate any refresh still in flight; its snapshot predates
    // this removal.
    _loadGeneration++;
    setState(() => _items = [
          for (final row in _items)
            if (row.quizId != item.quizId) row
        ]);
    try {
      await widget.repository.removeBookmark(item.quizId);
      if (!mounted || _switchedSince(uid)) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(item.quiz == null
              ? 'اتشال من المحفوظة.'
              : 'اتشال «${bookmarkQuizTitle(item)}» من المحفوظة.')));
    } catch (error) {
      if (_switchedSince(uid)) return;
      _removedIds.remove(item.quizId);
      if (!mounted) return;
      // Re-insert only this item: restoring a whole snapshot would
      // resurrect other bookmarks removed successfully meanwhile.
      setState(() {
        if (!_items.any((row) => row.quizId == item.quizId)) {
          final restored = [..._items];
          restored.insert(
              removedIndex.clamp(0, restored.length), item);
          _items = restored;
        }
      });
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(error is MobileSessionException
              ? error.message
              : 'تعذر إزالته من المحفوظة دلوقتي. جرّب تاني.')));
    } finally {
      _removing.remove(item.quizId);
    }
  }

  @override
  Widget build(BuildContext context) {
    return BookmarksView(
      items: _items,
      loading: _loading,
      failed: _failed,
      failureMessage: _failureMessage,
      onRefresh: _load,
      onOpen: _open,
      onRemove: _remove,
    );
  }
}

/// Pure list view, renderable without a repository for capture tests.
class BookmarksView extends StatelessWidget {
  const BookmarksView({
    super.key,
    required this.items,
    required this.loading,
    required this.failed,
    this.failureMessage,
    required this.onRefresh,
    required this.onOpen,
    required this.onRemove,
  });

  final List<BookmarkedQuiz> items;
  final bool loading;
  final bool failed;
  final String? failureMessage;
  final Future<void> Function() onRefresh;
  final ValueChanged<BookmarkedQuiz> onOpen;
  final ValueChanged<BookmarkedQuiz> onRemove;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    final showCards =
        !loading && !(failed && items.isEmpty) && items.isNotEmpty;
    // Header widgets are cheap; the saved cards build lazily near
    // the viewport instead of every bookmark (each with a QsRise
    // animation controller) building on the first frame.
    final header = <Widget>[
      QsRise(
        child: Row(
          children: [
            Expanded(
              child: Text('المحفوظة',
                  style: QsType.hero(t).copyWith(fontSize: 24)),
            ),
            if (!loading && items.isNotEmpty)
              QsPill(
                label: bookmarksCountLabel(items.length),
                icon: Icons.bookmark_rounded,
                tone: QsPillTone.brass,
              ),
          ],
        ),
      ),
      const SizedBox(height: 6),
      QsRise(
        index: 1,
        child: Text(
          'الاختبارات اللي حفظتها عشان ترجعلها بسرعة وتحلها تاني.',
          style: QsType.small(t),
        ),
      ),
      const SizedBox(height: QsSpace.lg),
      if (failed && items.isNotEmpty) ...[
        _RefreshErrorBanner(message: failureMessage),
        const SizedBox(height: QsSpace.md),
      ],
      if (loading)
        const QsCatalogSkeleton(cards: 3, label: 'نجهّز المحفوظة لك…')
      else if (failed && items.isEmpty)
        QsErrorState(
          title: 'تعذر تحميل المحفوظة',
          body: failureMessage ??
              'يمكن الاتصال أو الخدمة لسه بتتفعّل على السيرفر. اتأكد من الإنترنت وجرّب تاني.',
          onRetry: () => onRefresh(),
        )
      else if (items.isEmpty)
        QsEmptyState(
          icon: Icons.bookmark_border_rounded,
          title: 'لسه مفيش حاجة محفوظة',
          body:
              'اضغط علامة الحفظ على بطاقة أي اختبار في الاستكشاف أو اختباراتي، وهيظهر هنا.',
          action: QsPrimaryButton(
            label: 'تحديث',
            icon: Icons.refresh_rounded,
            expand: false,
            onPressed: () => onRefresh(),
          ),
        )
    ];
    return QsPaper(
      child: RefreshIndicator(
        onRefresh: onRefresh,
        color: t.accent,
        backgroundColor: t.paperRaised,
        child: ListView.builder(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.fromLTRB(
              QsSpace.page, QsSpace.lg, QsSpace.page, QsSpace.xl),
          itemCount: header.length + (showCards ? items.length : 0),
          itemBuilder: (context, index) {
            if (index < header.length) return header[index];
            final i = index - header.length;
            final item = items[i];
            return QsRise(
              index: 2 + i.clamp(0, 5),
              child: Padding(
                padding: const EdgeInsets.only(bottom: QsSpace.md),
                child: item.quiz == null
                    ? _GoneQuizCard(item: item, onRemove: () => onRemove(item))
                    : QsQuizCard(
                        quiz: item.quiz!,
                        bookmarked: true,
                        onToggleBookmark: () => onRemove(item),
                        onOpen: () => onOpen(item),
                      ),
              ),
            );
          },
        ),
      ),
    );
  }
}

class _RefreshErrorBanner extends StatelessWidget {
  const _RefreshErrorBanner({required this.message});

  final String? message;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    return Container(
      padding: const EdgeInsets.all(QsSpace.md),
      decoration: BoxDecoration(
        color: t.brick.withValues(alpha: t.isDark ? .16 : .10),
        borderRadius: BorderRadius.circular(QsRadius.tile),
        border: Border.all(color: t.brick.withValues(alpha: .45)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(Icons.error_outline_rounded, size: 19, color: t.brick),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              'تعذر تحديث المحفوظة، والقائمة اللي شايفها آخر نسخة وصلت.'
              '${message == null ? '' : ' $message'}',
              style: QsType.small(t).copyWith(
                  color: t.brick, fontWeight: FontWeight.w800, height: 1.6),
            ),
          ),
        ],
      ),
    );
  }
}

/// A saved row whose quiz was deleted or made private. It cannot be opened,
/// so the only door offered is removing it — saying so plainly.
class _GoneQuizCard extends StatelessWidget {
  const _GoneQuizCard({required this.item, required this.onRemove});

  final BookmarkedQuiz item;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    return QsCard(
      child: Row(
        children: [
          QsIconTile(icon: Icons.bookmark_border_rounded, tone: t.brick),
          const SizedBox(width: QsSpace.sm),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('اختبار لم يعد متاحًا',
                    style: QsType.cardTitle(t).copyWith(fontSize: 15.5)),
                const SizedBox(height: 2),
                Text('يمكن اتحذف أو بقى خاص. تقدر تشيله من المحفوظة.',
                    style: QsType.micro(t).copyWith(height: 1.5)),
              ],
            ),
          ),
          const SizedBox(width: QsSpace.xs),
          QsPressable(
            borderRadius: QsRadius.chip,
            minHitSize: 44,
            semanticLabel: 'إزالة من المحفوظة',
            onTap: onRemove,
            child: Container(
              height: 40,
              padding: const EdgeInsets.symmetric(horizontal: 14),
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: t.paperDeep,
                borderRadius: BorderRadius.circular(QsRadius.chip),
                border: Border.all(color: t.lineStrong),
              ),
              child: Text('إزالة',
                  style: QsType.micro(t)
                      .copyWith(color: t.brick, fontWeight: FontWeight.w900)),
            ),
          ),
        ],
      ),
    );
  }
}

/// Shared bookmark toggle wiring for card lists (discover, library): loads
/// the saved ids once, toggles optimistically, reverts honestly on failure.
/// A failed load leaves [savedIds] null and the cards simply draw no save
/// button — a control that cannot work is not drawn.
class BookmarkToggle {
  BookmarkToggle(this.repository);

  final QuizSpaceRepository repository;
  Set<String>? savedIds;
  final Set<String> _busy = {};

  /// Optimistic intents still in flight, re-applied over any load
  /// snapshot that predates them.
  final Map<String, bool> _pendingIntent = {};
  int _loadGeneration = 0;
  Object? _activeLoad;

  /// Bumped by [reset]. A toggle still in flight for the previous
  /// account must settle silently: its failure used to revert the
  /// *new* account's saved set (the ids can coincide) and its
  /// snackbar landed on the new account's screen.
  int _epoch = 0;

  /// Drops every trace of the previous account (or a stale session):
  /// in-flight loads are invalidated and the save buttons hide until
  /// the next [load] answers. [_busy] is deliberately kept: the
  /// in-flight toggle owns its entry until it settles, and clearing
  /// it would let the new account start a second toggle whose busy
  /// entry the first one's `finally` would then remove.
  void reset() {
    _epoch++;
    _loadGeneration++;
    _activeLoad = null;
    savedIds = null;
    _pendingIntent.clear();
  }

  Future<void> load(void Function() onChanged) async {
    // Callable again after a failure — the old one-shot load left
    // the save buttons missing for the screen's whole life when the
    // first read failed. Concurrent loads coalesce.
    if (_activeLoad != null) return;
    final token = Object();
    _activeLoad = token;
    final generation = ++_loadGeneration;
    final epoch = _epoch;
    try {
      final result = await repository.loadBookmarks();
      if (generation != _loadGeneration || epoch != _epoch) return;
      final ids = result.quizIds.toSet();
      for (final entry in _pendingIntent.entries) {
        if (entry.value) {
          ids.add(entry.key);
        } else {
          ids.remove(entry.key);
        }
      }
      savedIds = ids;
      onChanged();
    } catch (_) {
      // No save buttons until the server answers; the rest of the list is
      // unaffected. The next refresh calls load again.
    } finally {
      if (identical(_activeLoad, token)) _activeLoad = null;
    }
  }

  bool isSaved(String quizId) => savedIds?.contains(quizId) ?? false;

  bool get ready => savedIds != null;

  Future<void> toggle(
    BuildContext context,
    QuizModel quiz,
    void Function() onChanged,
  ) async {
    final ids = savedIds;
    if (ids == null || _busy.contains(quiz.id)) return;
    final epoch = _epoch;
    final title = quiz.title.trim().isEmpty ? 'الاختبار' : quiz.title.trim();
    final wasSaved = ids.contains(quiz.id);
    _busy.add(quiz.id);
    _pendingIntent[quiz.id] = !wasSaved;
    // A load snapshot from before this toggle must not revert it.
    _loadGeneration++;
    if (wasSaved) {
      ids.remove(quiz.id);
    } else {
      ids.add(quiz.id);
    }
    onChanged();
    try {
      if (wasSaved) {
        await repository.removeBookmark(quiz.id);
      } else {
        await repository.addBookmark(quiz.id);
      }
      if (epoch != _epoch) return;
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
            content: Text(wasSaved
                ? 'اتشال «$title» من المحفوظة.'
                : 'اتحفظ «$title» في المحفوظة.')));
      }
    } catch (error) {
      // Previous account's toggle: settle silently, never revert or
      // announce on the account signed in now.
      if (epoch != _epoch) return;
      // Revert only if the optimistic value is still what's shown;
      // a reset/account switch may have replaced the set meanwhile.
      final current = savedIds;
      if (current != null && current.contains(quiz.id) == !wasSaved) {
        if (wasSaved) {
          current.add(quiz.id);
        } else {
          current.remove(quiz.id);
        }
      }
      onChanged();
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
            content: Text(error is MobileSessionException &&
                    error.message.trim().isNotEmpty
                ? error.message
                : 'تعذر تحديث المحفوظة دلوقتي. جرّب تاني.')));
      }
    } finally {
      _busy.remove(quiz.id);
      _pendingIntent.remove(quiz.id);
    }
  }
}
