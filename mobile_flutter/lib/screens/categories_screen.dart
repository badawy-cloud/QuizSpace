// «التصنيفات» — the web's academic tracks page (src/components/ExtraFeatures.tsx,
// CategoriesSection): five fixed tracks, each matched against a quiz's title and
// description, and the quizzes of the selected track underneath.
import 'package:flutter/material.dart';

import '../data/quizspace_repository.dart';
import '../design/qs_motion.dart';
import '../design/qs_tokens.dart';
import '../design/qs_widgets.dart';
import '../models/profile_models.dart';

/// One academic track. [keywords] are matched, lowercased, against a quiz's
/// title and description, exactly like the web's `getFilteredQuizzes`.
class QsCategoryTrack {
  const QsCategoryTrack({
    required this.id,
    required this.title,
    required this.icon,
    required this.keywords,
  });

  final String id;
  final String title;
  final IconData icon;
  final List<String> keywords;
}

const qsCategoryTracks = [
  QsCategoryTrack(
    id: 'ai',
    title: 'الذكاء الاصطناعي',
    icon: Icons.psychology_alt_rounded,
    keywords: ['ai', 'intelligence', 'artificial', 'gpt', 'ذكاء'],
  ),
  QsCategoryTrack(
    id: 'web',
    title: 'تطوير الويب وبرمجة المواقع',
    icon: Icons.public_rounded,
    keywords: ['web', 'html', 'css', 'javascript', 'ويب', 'برمجة'],
  ),
  QsCategoryTrack(
    id: 'physics',
    title: 'الفيزياء وعالم الفلك',
    icon: Icons.rocket_launch_rounded,
    keywords: ['physics', 'space', 'astrophysics', 'فيزياء', 'فلك', 'أكاديمي'],
  ),
  QsCategoryTrack(
    id: 'history',
    title: 'التاريخ والثقافة العامة',
    icon: Icons.history_edu_rounded,
    keywords: ['history', 'dates', 'culture', 'تاريخ', 'ثقافة'],
  ),
  QsCategoryTrack(
    id: 'general',
    title: 'أسئلة عامة ومتنوعة',
    icon: Icons.info_outline_rounded,
    keywords: [],
  ),
];

/// Every track's quizzes in one pass: each quiz's title and description
/// are lowercased once, not once per track. A quiz can land in several
/// tracks; the general track is everything that matched none of the
/// other four.
Map<String, List<QuizModel>> quizzesByTrack(List<QuizModel> quizzes) {
  final byTrack = {
    for (final track in qsCategoryTracks) track.id: <QuizModel>[],
  };
  for (final quiz in quizzes) {
    final haystack = '${quiz.title} ${quiz.description}'.toLowerCase();
    var matched = false;
    for (final track in qsCategoryTracks) {
      if (track.id == 'general') continue;
      if (track.keywords.any(haystack.contains)) {
        matched = true;
        byTrack[track.id]!.add(quiz);
      }
    }
    if (!matched) byTrack['general']!.add(quiz);
  }
  return byTrack;
}

/// Quizzes that belong to [trackId].
List<QuizModel> quizzesInTrack(String trackId, List<QuizModel> quizzes) =>
    quizzesByTrack(quizzes)[trackId]!;

class CategoriesScreen extends StatefulWidget {
  const CategoriesScreen(
      {super.key, required this.repository, this.onOpenQuiz});

  final QuizSpaceRepository repository;
  final ValueChanged<String>? onOpenQuiz;

  @override
  State<CategoriesScreen> createState() => _CategoriesScreenState();
}

class _CategoriesScreenState extends State<CategoriesScreen> {
  List<QuizModel> _quizzes = const [];
  bool _loading = true;
  String? _error;
  String? _selected;
  bool _hasMore = false;
  bool _loadingMore = false;

  /// Raw server offset: advances by the page as fetched, before
  /// dedupe, so a shifted window cannot stall «عرض المزيد» forever.
  int _nextOffset = 0;
  int _loadGeneration = 0;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    if (!mounted) return;
    final generation = ++_loadGeneration;
    setState(() {
      _loading = _quizzes.isEmpty;
      _error = null;
    });
    try {
      final quizzes = await widget.repository.loadCategoryQuizzes();
      if (!mounted || generation != _loadGeneration) return;
      setState(() {
        _quizzes = quizzes;
        _nextOffset = quizzes.length;
        _hasMore = quizzes.length >= 40;
        _loading = false;
      });
    } catch (error) {
      if (!mounted || generation != _loadGeneration) return;
      setState(() {
        _error = error is MobileSessionException
            ? error.message
            : 'مش قادرين نجيب الاختبارات دلوقتي. جرّب تاني بعد شوية.';
        _loading = false;
      });
    }
  }

  Future<void> _loadMore() async {
    if (_loadingMore) return;
    setState(() => _loadingMore = true);
    try {
      final page =
          await widget.repository.loadCategoryQuizzes(offset: _nextOffset);
      if (!mounted) return;
      setState(() {
        final known = _quizzes.map((quiz) => quiz.id).toSet();
        _quizzes = [
          ..._quizzes,
          ...page.where((quiz) => !known.contains(quiz.id)),
        ];
        _nextOffset += page.length;
        _hasMore = page.length >= 40;
        _loadingMore = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() => _loadingMore = false);
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(error is MobileSessionException
              ? error.message
              : 'تعذر تحميل المزيد دلوقتي. جرّب تاني.')));
    }
  }

  @override
  Widget build(BuildContext context) {
    return CategoriesView(
      quizzes: _quizzes,
      loading: _loading,
      errorMessage: _error,
      onRetry: _load,
      onOpenQuiz: widget.onOpenQuiz,
      selectedCategory: _selected,
      onSelectCategory: (id) =>
          setState(() => _selected = _selected == id ? null : id),
      hasMore: _hasMore,
      loadingMore: _loadingMore,
      onLoadMore: _loadMore,
    );
  }
}

/// Pure view, so the capture harness can render it without a repository.
/// Stateful only to memoise the track grouping (see [_CategoriesViewState]);
/// it owns no user-visible state.
class CategoriesView extends StatefulWidget {
  const CategoriesView({
    super.key,
    required this.quizzes,
    required this.loading,
    required this.errorMessage,
    required this.onRetry,
    this.onOpenQuiz,
    this.selectedCategory,
    this.onSelectCategory,
    this.hasMore = false,
    this.loadingMore = false,
    this.onLoadMore,
  });

  final List<QuizModel> quizzes;
  final bool loading;
  final String? errorMessage;
  final VoidCallback onRetry;
  final ValueChanged<String>? onOpenQuiz;
  final String? selectedCategory;
  final ValueChanged<String>? onSelectCategory;

  /// «عرض المزيد»: an older page of public quizzes exists / is loading.
  final bool hasMore;
  final bool loadingMore;
  final VoidCallback? onLoadMore;

  @override
  State<CategoriesView> createState() => _CategoriesViewState();
}

class _CategoriesViewState extends State<CategoriesView> {
  /// Track grouping memoised on the quiz list's identity: grouping
  /// lowercases every title and description, and a track tap (which
  /// changes only the selection) used to redo it over the whole
  /// loaded bank. The screen only ever replaces its list, never
  /// mutates it, so identity is a sound key.
  List<QuizModel>? _groupedSource;
  Map<String, List<QuizModel>>? _grouped;

  Map<String, List<QuizModel>> get _byTrack {
    if (!identical(_groupedSource, widget.quizzes)) {
      _groupedSource = widget.quizzes;
      _grouped = quizzesByTrack(widget.quizzes);
    }
    return _grouped!;
  }

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    final quizzes = widget.quizzes;
    final loading = widget.loading;
    final errorMessage = widget.errorMessage;
    final selectedCategory = widget.selectedCategory;
    final byTrack = _byTrack;
    final activeQuizzes =
        selectedCategory == null ? quizzes : byTrack[selectedCategory]!;
    final activeTrack = selectedCategory == null
        ? null
        : qsCategoryTracks.firstWhere((track) => track.id == selectedCategory);
    final showCards =
        !loading && errorMessage == null && activeQuizzes.isNotEmpty;
    final showFooter =
        !loading && errorMessage == null && widget.onLoadMore != null;

    // Header widgets are cheap; the quiz cards build lazily near the
    // viewport instead of every loaded card (each with a QsRise
    // animation controller) building on the first frame.
    final header = <Widget>[
      QsRise(
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            QsIconTile(icon: Icons.layers_rounded),
            const SizedBox(width: QsSpace.sm),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('الفئات والمسارات الأكاديمية',
                      style: QsType.cardTitle(t)),
                  const SizedBox(height: 2),
                  Text(
                      'تصفح مسارات علمية حية ومنتقاة بعناية لزيادة تحصيلك المعرفي والتفوق الأكاديمي.',
                      style: QsType.small(t)),
                ],
              ),
            ),
          ],
        ),
      ),
      const SizedBox(height: 6),
      Text(
        'المسارات دي بتتجمّع من موضوع كل اختبار (عنوانه ووصفه)، فالاختبار ممكن يظهر في أكتر من مسار. اضغط على مسار تشوف اختباراته.',
        style: QsType.micro(t).copyWith(color: t.inkSoft),
      ),
      const SizedBox(height: QsSpace.md),
      if (loading)
        const QsCatalogSkeleton(label: 'نجهّز المسارات لك…')
      else if (errorMessage != null)
        QsErrorState(
            title: 'تعذّر تحميل المسارات',
            body: errorMessage,
            onRetry: widget.onRetry)
      else ...[
        LayoutBuilder(
          builder: (context, constraints) {
            const gap = QsSpace.sm;
            final width = (constraints.maxWidth - gap) / 2;
            return Wrap(
              spacing: gap,
              runSpacing: gap,
              children: [
                for (var i = 0; i < qsCategoryTracks.length; i++)
                  SizedBox(
                    key: ValueKey(qsCategoryTracks[i].id),
                    width: width,
                    child: QsRise(
                      index: i,
                      child: _TrackCard(
                        track: qsCategoryTracks[i],
                        count: byTrack[qsCategoryTracks[i].id]!.length,
                        selected: selectedCategory == qsCategoryTracks[i].id,
                        onTap: () =>
                            widget.onSelectCategory?.call(qsCategoryTracks[i].id),
                      ),
                    ),
                  ),
              ],
            );
          },
        ),
        const SizedBox(height: QsSpace.lg),
        Row(
          children: [
            Icon(Icons.diamond_outlined, size: 16, color: t.accent),
            const SizedBox(width: 6),
            Expanded(
              child: Text(
                activeTrack == null
                    ? 'الاختبارات المتوفرة:'
                    : 'الاختبارات المتوفرة: ${activeTrack.title}',
                style: QsType.cardTitle(t),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            Text('${qsIsolate('${activeQuizzes.length}')} اختبار متاح',
                style: QsType.micro(t).copyWith(color: t.inkSoft)),
          ],
        ),
        const SizedBox(height: QsSpace.sm),
        if (activeQuizzes.isEmpty)
          QsEmptyState(
            icon: Icons.diamond_outlined,
            title: 'المسار ده لسه مفيش فيه اختبارات',
            body:
                'اختار مسار تاني من فوق، أو اضغط تاني على نفس المسار عشان ترجع لكل الاختبارات.',
          ),
      ],
    ];
    return QsPaper(
        child: ListView.builder(
      padding: const EdgeInsets.fromLTRB(
          QsSpace.page, QsSpace.lg, QsSpace.page, QsSpace.xl),
      itemCount: header.length +
          (showCards ? activeQuizzes.length : 0) +
          (showFooter ? 1 : 0),
      itemBuilder: (context, index) {
        if (index < header.length) return header[index];
        final i = index - header.length;
        if (showCards && i < activeQuizzes.length) {
          final quiz = activeQuizzes[i];
          return Padding(
            padding: EdgeInsets.only(top: i > 0 ? QsSpace.sm : 0),
            child: QsRise(
              key: quiz.id.isEmpty ? null : ValueKey(quiz.id),
              index: i,
              child: QsQuizCard(
                quiz: quiz,
                onOpen: widget.onOpenQuiz == null
                    ? null
                    : () => widget.onOpenQuiz!(quiz.id),
              ),
            ),
          );
        }
        return Padding(
          padding: const EdgeInsets.only(top: QsSpace.md),
          child: QsShowMoreButton(
            hasMore: widget.hasMore,
            loading: widget.loadingMore,
            onPressed: widget.onLoadMore,
            label: 'عرض المزيد من الاختبارات',
            endLabel: quizzes.isEmpty ? null : 'دي كل الاختبارات المتاحة',
          ),
        );
      },
    ));
  }
}

/// A stamped category tile: raised paper, brass edge when chosen, the icon
/// pressed into a paper-deep medallion, the count as an odometer pill.
/// One material for every track — the old per-track literal colours are out.
class _TrackCard extends StatelessWidget {
  const _TrackCard(
      {required this.track,
      required this.count,
      required this.selected,
      required this.onTap});

  final QsCategoryTrack track;
  final int count;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    return QsPressable(
      borderRadius: QsRadius.card,
      semanticLabel: '${track.title}، $count اختبار',
      squashX: QsMotion.pressTileScaleX,
      squashY: QsMotion.pressTileScaleY,
      onTap: onTap,
      child: AnimatedContainer(
        duration: QsMotion.press,
        curve: QsMotion.easeEnter,
        padding: const EdgeInsets.all(QsSpace.md),
        decoration: BoxDecoration(
          color: selected ? t.paperDeep : t.paperRaised,
          borderRadius: BorderRadius.circular(QsRadius.card),
          border: Border.all(
              color: selected ? t.brass : t.lineStrong,
              width: selected ? 1.6 : 1),
          boxShadow: t.hardShadow(dx: selected ? 3 : 2, dy: selected ? 3 : 2),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              width: 46,
              height: 46,
              decoration: BoxDecoration(
                color: selected ? t.primaryFill : t.paperDeep,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: selected ? t.brass : t.line),
              ),
              child: Icon(track.icon,
                  color: selected ? t.onPrimary : t.accent, size: 23),
            ),
            const SizedBox(height: 10),
            Text(
              track.title,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: QsType.small(t).copyWith(
                  fontWeight: FontWeight.w800,
                  color: selected ? t.accent : t.ink),
            ),
            const SizedBox(height: 8),
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                QsOdometer(
                  value: count,
                  style: QsType.metric(t).copyWith(fontSize: 17),
                  semanticsLabel: '$count اختبار',
                ),
                const SizedBox(width: 5),
                Text('اختبار',
                    style: QsType.micro(t).copyWith(color: t.inkSoft)),
                if (selected) ...[
                  const SizedBox(width: 6),
                  Icon(Icons.check_circle_rounded, size: 16, color: t.accent),
                ],
              ],
            ),
          ],
        ),
      ),
    );
  }
}
