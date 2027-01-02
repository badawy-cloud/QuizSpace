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
    keywords: ['ai', 'intelligence', 'artificial', 'gpt', 'chatgpt', 'ذكاء'],
  ),
  QsCategoryTrack(
    id: 'web',
    title: 'تطوير الويب وبرمجة المواقع',
    icon: Icons.public_rounded,
    keywords: ['web', 'website', 'html', 'css', 'javascript', 'ويب', 'برمجة'],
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

bool _isLatinLetter(String char) =>
    char.length == 1 && char.codeUnitAt(0) >= 0x61 && char.codeUnitAt(0) <= 0x7a;

bool _isLatinAlphanumeric(String char) =>
    _isLatinLetter(char) ||
    (char.length == 1 &&
        char.codeUnitAt(0) >= 0x30 &&
        char.codeUnitAt(0) <= 0x39);

/// Whether [keyword] (already lowercased) occurs in [haystack]
/// (already lowercased) as a word of its own. Latin keywords used
/// to match as bare substrings, so «daily» and «email» landed in
/// the AI track, «workspace» in physics and «updates» in history.
/// A Latin keyword now needs a non-alphanumeric edge before it and
/// no letter after it (a trailing digit or plural «s» still counts:
/// html5, websites). Arabic keywords keep substring matching —
/// «الفيزياء» carries «فيزياء» inside it.
bool _keywordMatches(String haystack, String keyword) {
  if (keyword.isEmpty) return false;
  if (!_isLatinLetter(keyword[0])) return haystack.contains(keyword);
  var from = 0;
  while (true) {
    final at = haystack.indexOf(keyword, from);
    if (at < 0) return false;
    final beforeOk = at == 0 || !_isLatinAlphanumeric(haystack[at - 1]);
    final after = at + keyword.length;
    var afterOk = after >= haystack.length || !_isLatinLetter(haystack[after]);
    if (!afterOk &&
        haystack[after] == 's' &&
        (after + 1 >= haystack.length ||
            !_isLatinLetter(haystack[after + 1]))) {
      afterOk = true;
    }
    if (beforeOk && afterOk) return true;
    from = at + 1;
  }
}

/// Every track's quizzes in one pass: each quiz's searchable text is
/// lowercased once, not once per track. Title and description, and
/// also the category and tags the server classified it with — a
/// quiz filed under «فيزياء» whose title says only «اختبار ١» used
/// to land in the general track. A quiz can land in several
/// tracks; the general track is everything that matched none of
/// the other four.
Map<String, List<QuizModel>> quizzesByTrack(List<QuizModel> quizzes) {
  final byTrack = {
    for (final track in qsCategoryTracks) track.id: <QuizModel>[],
  };
  for (final quiz in quizzes) {
    final haystack =
        '${quiz.title} ${quiz.description} ${quiz.category} ${quiz.tags.join(' ')}'
            .toLowerCase();
    var matched = false;
    for (final track in qsCategoryTracks) {
      if (track.id == 'general') continue;
      if (track.keywords.any((keyword) => _keywordMatches(haystack, keyword))) {
        matched = true;
        byTrack[track.id]!.add(quiz);
      }
    }
    if (!matched) byTrack['general']!.add(quiz);
  }
  return byTrack;
}

/// Quizzes that belong to [trackId]. An id no track carries (a stale
/// selection from an older build) is an empty track, not a crash.
List<QuizModel> quizzesInTrack(String trackId, List<QuizModel> quizzes) =>
    quizzesByTrack(quizzes)[trackId] ?? const [];

/// The selected track id the view may actually draw, or null for
/// «all»: an unknown id used to crash the page on a null check and
/// a firstWhere with no match.
@visibleForTesting
String? categoriesResolveSelected(String? selected) =>
    qsCategoryTracks.any((track) => track.id == selected) ? selected : null;

/// One row per quiz id, first copy wins, blank ids dropped, ids
/// compared trimmed: a padded duplicate (« abc» beside «abc»)
/// double-counted its track and opened a padded id when tapped.
@visibleForTesting
List<QuizModel> categoriesDedupeQuizzes(List<QuizModel> quizzes) {
  final seen = <String>{};
  return [
    for (final quiz in quizzes)
      if (quiz.id.trim().isNotEmpty && seen.add(quiz.id.trim())) quiz,
  ];
}

/// A «عرض المزيد» page folded into what is already loaded, with the
/// same trimmed-id dedupe across the seam.
@visibleForTesting
List<QuizModel> categoriesMergePage(
        List<QuizModel> loaded, List<QuizModel> page) =>
    categoriesDedupeQuizzes([...loaded, ...page]);

/// «N اختبار متاح» with the noun and adjective agreeing with the
/// number, and honest about paging: while more pages exist the
/// count is what is loaded so far, not the track's total.
@visibleForTesting
String categoriesAvailableLabel(int count, {required bool hasMore}) {
  final n = count < 0 ? 0 : count;
  final phrase = switch (n) {
    1 => 'اختبار واحد متاح',
    2 => 'اختباران متاحان',
    >= 3 && <= 10 => '$n اختبارات متاحة',
    _ => '$n اختبار متاح',
  };
  return hasMore ? '$phrase لحد دلوقتي' : phrase;
}

/// The noun beside a track card's odometer number, agreeing with it.
@visibleForTesting
String categoriesQuizNoun(int count) {
  final n = count < 0 ? 0 : count;
  if (n == 2) return 'اختباران';
  if (n >= 3 && n <= 10) return 'اختبارات';
  return 'اختبار';
}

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
      // A load-more still in flight belongs to the list this load
      // replaces; its answer is dropped by the generation check,
      // and the flag must not stay up wedging «عرض المزيد» forever.
      _loadingMore = false;
    });
    try {
      final quizzes = await widget.repository.loadCategoryQuizzes();
      if (!mounted || generation != _loadGeneration) return;
      setState(() {
        _quizzes = categoriesDedupeQuizzes(quizzes);
        // Offset and has-more read the raw page, before dedupe.
        _nextOffset = quizzes.length;
        _hasMore = quizzes.length >= 40;
        _loading = false;
      });
    } catch (error) {
      if (!mounted || generation != _loadGeneration) return;
      final message = error is MobileSessionException &&
              error.message.trim().isNotEmpty
          ? error.message.trim()
          : 'مش قادرين نجيب الاختبارات دلوقتي. جرّب تاني بعد شوية.';
      if (_quizzes.isEmpty) {
        setState(() {
          _error = message;
          _loading = false;
        });
      } else {
        // A failed reload must not blank a page that already has
        // quizzes on it: they stay, and the failure is announced.
        setState(() => _loading = false);
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(message)));
      }
    }
  }

  Future<void> _loadMore() async {
    if (_loadingMore || _loading || !_hasMore || _error != null) return;
    final generation = _loadGeneration;
    setState(() => _loadingMore = true);
    try {
      final page =
          await widget.repository.loadCategoryQuizzes(offset: _nextOffset);
      // A fresh load replaced the list while this page was in
      // flight: appending it would resurrect the old window and
      // jump the offset past quizzes never shown.
      if (!mounted || generation != _loadGeneration) return;
      setState(() {
        _quizzes = categoriesMergePage(_quizzes, page);
        _nextOffset += page.length;
        _hasMore = page.length >= 40;
        _loadingMore = false;
      });
    } catch (error) {
      if (!mounted || generation != _loadGeneration) return;
      setState(() => _loadingMore = false);
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(error is MobileSessionException &&
                  error.message.trim().isNotEmpty
              ? error.message.trim()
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
    // An unknown selection draws «all» instead of crashing.
    final selectedCategory = categoriesResolveSelected(widget.selectedCategory);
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
            // Flexible, not intrinsic: the «لحد دلوقتي» label is
            // long enough to overflow the row on a narrow phone at
            // a large text scale once the title has shrunk away.
            Flexible(
              child: Text(
                  qsIsolate(categoriesAvailableLabel(activeQuizzes.length,
                      hasMore: widget.hasMore)),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.end,
                  style: QsType.micro(t).copyWith(color: t.inkSoft)),
            ),
          ],
        ),
        const SizedBox(height: QsSpace.sm),
        if (activeQuizzes.isEmpty)
          QsEmptyState(
            icon: Icons.diamond_outlined,
            // While pages remain unloaded, «لسه مفيش فيه» claims
            // more than the loaded window can know.
            title: widget.hasMore
                ? 'مفيش اختبارات في المسار ده لحد دلوقتي'
                : 'المسار ده لسه مفيش فيه اختبارات',
            body: widget.hasMore
                ? 'لسه في اختبارات ما اتحمّلتش. اضغط «عرض المزيد» تحت، أو اختار مسار تاني من فوق.'
                : 'اختار مسار تاني من فوق، أو اضغط تاني على نفس المسار عشان ترجع لكل الاختبارات.',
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
                    : () => widget.onOpenQuiz!(quiz.id.trim()),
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
      semanticLabel:
          '${track.title}، ${categoriesAvailableLabel(count, hasMore: false)}',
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
              children: [
                QsOdometer(
                  value: count,
                  style: QsType.metric(t).copyWith(fontSize: 17),
                  semanticsLabel:
                      categoriesAvailableLabel(count, hasMore: false),
                ),
                const SizedBox(width: 5),
                Flexible(
                  child: Text(categoriesQuizNoun(count),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: QsType.micro(t).copyWith(color: t.inkSoft)),
                ),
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
