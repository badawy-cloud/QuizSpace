// «المحفوظة» — the member's saved quizzes, the app's door to the web's
// bookmarks list. Cards open the solve screen; the filled bookmark on each
// card removes it (optimistic, reverted with an honest message if the
// server refuses). A saved row whose quiz is gone or went private stays
// visible as a removable stub instead of silently vanishing.
import 'package:flutter/material.dart';

import '../data/quizspace_repository.dart';
import '../design/qs_motion.dart';
import '../design/qs_tokens.dart';
import '../design/qs_widgets.dart';
import '../models/inbox_models.dart';
import '../models/profile_models.dart';
import 'quiz_solve_screen.dart';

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

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final generation = ++_loadGeneration;
    if (mounted) {
      setState(() {
        _loading = _items.isEmpty;
        _failed = false;
        _failureMessage = null;
      });
    }
    try {
      final result = await widget.repository.loadBookmarks();
      if (!mounted || generation != _loadGeneration) return;
      setState(() => _items = result.items);
    } catch (error) {
      // One honest state with a retry, naming the real cause.
      if (mounted && generation == _loadGeneration) {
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

  void _open(BookmarkedQuiz item) {
    final hook = widget.onOpenQuiz;
    if (hook != null) {
      hook(item.quizId);
      return;
    }
    Navigator.of(context).push(QsRoute(
      builder: (_) =>
          QuizSolveScreen(repository: widget.repository, quizId: item.quizId),
    ));
  }

  Future<void> _remove(BookmarkedQuiz item) async {
    final removedIndex = _items.indexWhere((row) => row.quizId == item.quizId);
    setState(() => _items = [
          for (final row in _items)
            if (row.quizId != item.quizId) row
        ]);
    try {
      await widget.repository.removeBookmark(item.quizId);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(item.quiz == null
              ? 'اتشال من المحفوظة.'
              : 'اتشال «${item.quiz!.title}» من المحفوظة.')));
    } catch (error) {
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
    return QsPaper(
      child: RefreshIndicator(
        onRefresh: onRefresh,
        color: t.accent,
        backgroundColor: t.paperRaised,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(
              QsSpace.page, QsSpace.lg, QsSpace.page, QsSpace.xl),
          children: [
            QsRise(
              child: Row(
                children: [
                  Expanded(
                    child: Text('المحفوظة',
                        style: QsType.hero(t).copyWith(fontSize: 24)),
                  ),
                  if (!loading && !failed && items.isNotEmpty)
                    QsPill(
                      label: '${qsIsolate('${items.length}')} اختبار محفوظ',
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
            if (loading)
              const QsCatalogSkeleton(cards: 3, label: 'نجهّز المحفوظة لك…')
            else if (failed)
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
            else
              for (var i = 0; i < items.length; i++)
                QsRise(
                  index: 2 + i.clamp(0, 5),
                  child: Padding(
                    padding: const EdgeInsets.only(bottom: QsSpace.md),
                    child: items[i].quiz == null
                        ? _GoneQuizCard(
                            item: items[i], onRemove: () => onRemove(items[i]))
                        : QsQuizCard(
                            quiz: items[i].quiz!,
                            bookmarked: true,
                            onToggleBookmark: () => onRemove(items[i]),
                            onOpen: () => onOpen(items[i]),
                          ),
                  ),
                ),
          ],
        ),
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

  Future<void> load(void Function() onChanged) async {
    try {
      final result = await repository.loadBookmarks();
      savedIds = result.quizIds.toSet();
      onChanged();
    } catch (_) {
      // No save buttons until the server answers; the rest of the list is
      // unaffected.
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
    final wasSaved = ids.contains(quiz.id);
    _busy.add(quiz.id);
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
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
            content: Text(wasSaved
                ? 'اتشال «${quiz.title}» من المحفوظة.'
                : 'اتحفظ «${quiz.title}» في المحفوظة.')));
      }
    } catch (_) {
      if (wasSaved) {
        ids.add(quiz.id);
      } else {
        ids.remove(quiz.id);
      }
      onChanged();
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
            content: Text('تعذر تحديث المحفوظة دلوقتي. جرّب تاني.')));
      }
    } finally {
      _busy.remove(quiz.id);
    }
  }
}
