// «اكتشف» — public quiz search, at the web ExploreSection's depth: the
// five orders (لك / الأحدث / الأعلى تقييمًا / الأكثر حلًا / أبجدي), the
// «لك» scoring from the member's completions, bookmarks and follows,
// subject + tag filters remembered on the device (the web keeps them in
// its URL), and the creator's name as a door to their public profile.
//
// Subject and tag chips are derived from the loaded page, so every chip
// has results behind it; the old fixed category list («عام، علوم، لغات،
// تاريخ») was invented, and no chip could ever return anything.
import 'dart:async';

import 'package:flutter/material.dart';

import '../data/quizspace_repository.dart';
import '../design/qs_motion.dart';
import '../design/qs_tokens.dart';
import '../design/qs_widgets.dart';
import '../models/parity_depth3b_models.dart';
import '../models/profile_models.dart';
import '../services/explore_ranking.dart';
import '../services/parity_depth3b_stores.dart';
import 'admin_quiz_editor_screen.dart';
import 'bookmarks_screen.dart' show BookmarkToggle;
import 'home_screen.dart' show QuizTakersSheet;
import 'knowledge_duel_screen.dart';
import 'mock_exam_screen.dart';
import 'quiz_creator_screen.dart';
import 'public_profile_screen.dart';
import 'quiz_solve_screen.dart';

class DiscoverScreen extends StatefulWidget {
  const DiscoverScreen({super.key, required this.repository});

  final QuizSpaceRepository repository;

  @override
  State<DiscoverScreen> createState() => _DiscoverScreenState();
}

/// The web's five orders. The server sends the newest first; every order
/// is computed here over the same rows (explore_ranking.dart ports the
/// web's arithmetic), so there is no second answer to disagree with.
typedef DiscoverSort = ExploreSort;

/// Pure guards for the page's races and absurd rows, kept top-level so
/// they are unit-testable without pumping the screen.

/// A row with no id cannot be opened, saved or hero-tagged, and two
/// rows sharing an id fault the Hero/ValueKey pair; keep the first
/// of each id and drop the id-less.
List<QuizModel> dedupeDiscoverQuizzes(List<QuizModel> quizzes) {
  final seen = <String>{};
  return [
    for (final quiz in quizzes)
      if (quiz.id.trim().isNotEmpty && seen.add(quiz.id)) quiz,
  ];
}

/// Append a fetched page, dropping ids already on the page and
/// duplicates inside the page itself.
List<QuizModel> mergeDiscoverPage(
        List<QuizModel> existing, List<QuizModel> page) =>
    dedupeDiscoverQuizzes([...existing, ...page]);

/// Tag chips are built from trimmed tags (exploreTopTags), so the
/// filter must compare trimmed too, or a quiz tagged « علوم » counts
/// toward the chip and then vanishes when it is tapped.
bool quizMatchesDiscoverTag(QuizModel quiz, String tag) =>
    quiz.tags.any((row) => row.trim() == tag.trim());

/// A remembered filter, trimmed; blank (or the «all» label itself
/// remembered by an older build) means no filter.
String normalizeDiscoverFilter(String value, String allLabel) {
  final trimmed = value.trim();
  return trimmed.isEmpty || trimmed == allLabel ? allLabel : trimmed;
}

/// Account identity for async answers: an empty start uid proves
/// nothing (the cached profile could be the previous account's), so
/// only a non-empty uid that is still current may adopt an answer.
bool discoverSameAccount(String startUid, String currentUid) =>
    startUid.isNotEmpty && startUid == currentUid;

/// «١ اختبار واحد / اختبارين / ٥ اختبارات / ٢٠ اختبار قدامك».
String discoverCountLabel(int count) {
  if (count <= 0) return '';
  if (count == 1) return 'اختبار واحد قدامك';
  if (count == 2) return 'اختبارين قدامك';
  if (count <= 10) return '${qsIsolate('$count')} اختبارات قدامك';
  return '${qsIsolate('$count')} اختبار قدامك';
}

/// The empty state's words: an empty bank is not a failed search.
({String title, String body}) discoverEmptyCopy({
  required bool hasSearch,
  required bool hasFilters,
}) {
  if (!hasSearch && !hasFilters) {
    return (
      title: 'لسه مفيش اختبارات عامة',
      body: 'أول ما تتنشر اختبارات عامة هتظهر هنا.',
    );
  }
  return (
    title: 'مفيش اختبارات مطابقة',
    body: hasFilters
        ? 'جرّب تشيل فلتر الموضوع أو الوسم، أو كلمة بحث مختلفة.'
        : 'جرّب كلمة بحث مختلفة.',
  );
}

class _DiscoverScreenState extends State<DiscoverScreen> {
  final _searchController = TextEditingController();
  Timer? _debounce;
  List<QuizModel> _quizzes = const [];
  bool _loading = true;
  bool _navBusy = false;
  Object? _error;
  String _category = _allCategories;
  String _tag = _allTags;
  ExploreSort _sort = ExploreSort.newest;
  ExploreSignals _signals = const ExploreSignals();

  /// The account the viewer/signals/bookmarks on this kept-alive page
  /// belong to; a switch resets them instead of showing the previous
  /// account's saves and «لك» ranking to the next one.
  String _accountUid = '';

  /// True once the member touches a sort/filter chip, so the slower
  /// remembered-filters read cannot overwrite their fresh choice.
  bool _filtersTouched = false;
  Future<void> _persistChain = Future.value();

  static const _filtersStore = ExploreFiltersStore();

  /// The signed-in account, for the card actions: who they are. Read
  /// from the device's copy first so the maker's own buttons are there
  /// on the first frame, then confirmed by a real read. Moderation is
  /// NOT read from that copy: a demoted account's cache still says
  /// admin, so [_adminConfirmed] carries the server-confirmed role
  /// only, seeded from the repository signal and kept live by its
  /// listener on this kept-alive page.
  ProfileModel? _viewer;
  bool _adminConfirmed = false;

  /// Saved-quiz state for the card bookmark buttons. Until the server
  /// answers, cards draw no save button rather than a lying one.
  late final BookmarkToggle _bookmarks = BookmarkToggle(widget.repository);

  static const _allCategories = 'الكل';
  static const _allTags = 'كل الوسوم';

  @override
  void initState() {
    super.initState();
    _accountUid = widget.repository.currentUser?.uid ?? '';
    _adminConfirmed = widget.repository.confirmedAdminAccess ?? false;
    widget.repository.adminAccess.addListener(_onAdminAccessChanged);
    _load();
    _restoreFilters();
    _loadSignals();
    _loadViewer();
    _bookmarks.load(() {
      if (mounted) setState(() {});
    });
  }

  /// Bumped on every admin-signal change, so a slow [_loadViewer] that
  /// started before a demotion cannot re-grant admin when it lands.
  int _adminRevision = 0;

  void _onAdminAccessChanged() {
    _adminRevision++;
    // A null confirmed answer is a revocation (sign-out, account
    // switch, or a signal for another account), not "keep the old
    // flag": fail closed until the server confirms a role again.
    final confirmed = widget.repository.confirmedAdminAccess ?? false;
    if (!mounted) return;
    final uid = widget.repository.currentUser?.uid ?? '';
    if (uid != _accountUid) {
      // The shell keeps this tab alive across an account switch:
      // drop the previous account's viewer, signals, saves and
      // remembered filters, then read the new account's.
      _accountUid = uid;
      _filtersTouched = false;
      setState(() {
        _adminConfirmed = confirmed;
        _viewer = null;
        _signals = const ExploreSignals();
        _sort = ExploreSort.newest;
        _category = _allCategories;
        _tag = _allTags;
      });
      _bookmarks.reset();
      _loadViewer();
      _loadSignals();
      _restoreFilters();
      _bookmarks.load(() {
        if (mounted) setState(() {});
      });
      return;
    }
    if (confirmed == _adminConfirmed) return;
    setState(() => _adminConfirmed = confirmed);
  }

  Future<void> _loadViewer() async {
    final revisionAtStart = _adminRevision;
    final uid = widget.repository.currentUser?.uid ?? '';
    try {
      final cached = await widget.repository.cachedOwnProfile();
      // The device copy is only trusted for the account that was
      // signed in when this read started; signed out, it may be the
      // previous account's profile and would offer their edit/delete.
      if (mounted &&
          cached != null &&
          discoverSameAccount(
              uid, widget.repository.currentUser?.uid ?? '')) {
        setState(() => _viewer = cached);
      }
    } catch (_) {
      // No copy on this device: no card actions until the account is known.
    }
    // Re-read the uid for the fresh read: a session that only became
    // known during the cached read is still provable from here.
    final freshUid = widget.repository.currentUser?.uid ?? '';
    try {
      final fresh = await widget.repository.loadOwnProfile();
      if (mounted &&
          discoverSameAccount(
              freshUid, widget.repository.currentUser?.uid ?? '')) {
        setState(() {
          _viewer = fresh;
          // Only adopt the profile's role when no newer admin signal
          // landed while this read was in flight; the signal wins.
          if (_adminRevision == revisionAtStart) {
            _adminConfirmed = fresh.isAdmin;
          }
        });
      }
    } catch (_) {
      // The cached answer, or none, stands.
    }
  }

  /// The remembered order/subject/tag reopen where the member left
  /// them. They apply over the page already loading — every order and
  /// filter is client-side, so nothing waits on the memory read.
  Future<void> _restoreFilters() async {
    final uid = widget.repository.currentUser?.uid ?? '';
    final filters = await _filtersStore.load();
    if (!mounted || _filtersTouched) return;
    // The store is account-scoped at call time; an answer that lands
    // after a switch belongs to the previous account.
    if (!discoverSameAccount(uid, widget.repository.currentUser?.uid ?? '')) {
      return;
    }
    setState(() {
      _sort = exploreSortFromName(filters.sortName);
      _category = normalizeDiscoverFilter(filters.subject, _allCategories);
      _tag = normalizeDiscoverFilter(filters.tag, _allTags);
    });
  }

  void _persistFilters() {
    _filtersTouched = true;
    final snapshot = ExploreFilters(
      sortName: _sort.name,
      subject: _category == _allCategories ? '' : _category,
      tag: _tag == _allTags ? '' : _tag,
    );
    // Chain the writes: rapid chip taps must land in tap order, or a
    // slow earlier save resurrects the filter the member just left.
    _persistChain = _persistChain.then((_) => _filtersStore.save(snapshot));
  }

  /// «لك» signals; a failure ranks neutrally (popularity + freshness),
  /// exactly as the web falls back.
  Future<void> _loadSignals() async {
    final uid = widget.repository.currentUser?.uid ?? '';
    try {
      final signals = await widget.repository.loadExploreSignals();
      if (mounted &&
          discoverSameAccount(uid, widget.repository.currentUser?.uid ?? '')) {
        setState(() => _signals = signals);
      }
    } catch (_) {
      // Neutral ranking stands.
    }
  }

  /// The same conditions the web's card uses: a signed-in account may act on a
  /// quiz it made, and an admin may act on any. Nothing is offered otherwise.
  bool _canModerate(QuizModel quiz) => _adminConfirmed;

  /// One gate for the card actions. The maker on his own quiz, an admin on any,
  /// and nobody else. Which editor the pencil opens is decided in [_edit], not
  /// here: the same gate serves both editors.
  bool _canActOn(QuizModel quiz) => _isMine(quiz) || _canModerate(quiz);

  bool _isMine(QuizModel quiz) {
    final me = _viewer?.id ?? '';
    return me.isNotEmpty && quiz.creatorId.isNotEmpty && quiz.creatorId == me;
  }

  /// The web's two paths, in the same order. The maker's own delete is tried
  /// first; the admin's is used only when the server says the quiz was not his
  /// (it answers false) or refuses. Both write their own audit row, so a delete
  /// leaves a name and a time whichever path it took.
  Future<bool> _deleteThroughTheRightPath(QuizModel quiz) async {
    try {
      final deleted = await widget.repository.deleteQuiz(quiz.id);
      if (deleted || !_canModerate(quiz)) return deleted;
    } catch (_) {
      if (!_canModerate(quiz)) rethrow;
    }
    return widget.repository.adminDeleteQuiz(quiz.id);
  }

  /// Through the one navigation gate: a double tap must not stack two
  /// confirmations (and two deletes), and no card opens under it.
  void _delete(QuizModel quiz) => _pushOnce(() => _deleteOnce(quiz));

  Future<void> _deleteOnce(QuizModel quiz) async {
    final confirmed = await QsDialog.show<bool>(
      context,
      builder: (dialogContext) => _DeleteQuizDialog(quiz: quiz),
    );
    if (confirmed != true || !mounted) return;
    try {
      final deleted = await _deleteThroughTheRightPath(quiz);
      if (!mounted) return;
      if (deleted) {
        setState(() => _quizzes = [
              for (final row in _quizzes)
                if (row.id != quiz.id) row
            ]);
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('اتحذف «${quiz.title}».')));
      } else {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
            content: Text('مقدرناش نحذفه. يمكن مش من اختباراتك.')));
      }
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(error is MobileSessionException
              ? error.message
              : 'الحذف مش متاح دلوقتي، جرّب تاني.')));
    }
  }

  /// One navigation at a time from this page: a double tap on a card,
  /// a door, a creator name or an edit pencil must not stack two
  /// routes (or two sheets) before the first one covers the page.
  Future<void> _pushOnce(Future<void> Function() open) async {
    if (_navBusy) return;
    _navBusy = true;
    try {
      await open();
    } finally {
      _navBusy = false;
    }
  }

  void _showTakers(QuizModel quiz) {
    _pushOnce(() => QsSheet.show<void>(context,
        builder: (_) =>
            QuizTakersSheet(repository: widget.repository, quiz: quiz)));
  }

  Future<void> _edit(QuizModel quiz) async {
    if (_navBusy) return;
    _navBusy = true;
    try {
      await _editOnce(quiz);
    } finally {
      _navBusy = false;
    }
  }

  Future<void> _editOnce(QuizModel quiz) async {
    // Your own quiz is edited in your own editor: the creator screen opens with
    // it loaded and saves it back through the server as the maker, and the list
    // is re-read on the way back so a renamed quiz shows its new name.
    if (_isMine(quiz)) {
      await Navigator.of(context).push(QsRoute(
        builder: (_) => Scaffold(
          body: QuizCreatorScreen(
              repository: widget.repository, initialQuizId: quiz.id),
        ),
      ));
      if (mounted) _load();
      return;
    }
    // Someone else's quiz is the admin editor's, and the gate above only lets an
    // admin reach this branch.
    await Navigator.of(context).push(QsRoute(
      builder: (_) => AdminQuizEditorScreen(
          repository: widget.repository, initialQuizId: quiz.id),
    ));
    if (mounted) _load();
  }

  @override
  void dispose() {
    widget.repository.adminAccess.removeListener(_onAdminAccessChanged);
    _debounce?.cancel();
    _searchController.dispose();
    super.dispose();
  }

  /// Subject chips come from the loaded page, so every chip has results
  /// behind it. A remembered subject stays listed even when this page
  /// has none of it, so the member can see and clear their own filter.
  // Chip lists are pure functions of the loaded page plus the selected
  // filter, and the page list is only ever replaced, never mutated, so
  // they are memoised on its identity: a bookmark toggle or an admin
  // signal rebuilding this kept-alive tab must not rescan (and, for
  // tags, re-sort) every loaded quiz. _visible is deliberately not
  // memoised: the «لك» ranking reads the clock for its freshness term.
  List<QuizModel>? _chipSource;
  String? _chipCategory;
  String? _chipTag;
  List<String>? _categoriesCache;
  List<String>? _tagsCache;

  void _dropChipCacheIfStale() {
    if (identical(_chipSource, _quizzes) &&
        _chipCategory == _category &&
        _chipTag == _tag) {
      return;
    }
    _chipSource = _quizzes;
    _chipCategory = _category;
    _chipTag = _tag;
    _categoriesCache = null;
    _tagsCache = null;
  }

  List<String> get _categories {
    _dropChipCacheIfStale();
    final cached = _categoriesCache;
    if (cached != null) return cached;
    final seen = <String>{};
    for (final quiz in _quizzes) {
      final category = quiz.category.trim();
      if (category.isNotEmpty) seen.add(category);
    }
    if (_category != _allCategories) seen.add(_category);
    return _categoriesCache = [_allCategories, ...seen];
  }

  List<String> get _tags {
    _dropChipCacheIfStale();
    final cached = _tagsCache;
    if (cached != null) return cached;
    final tags = [...exploreTopTags(_quizzes)];
    if (_tag != _allTags && !tags.contains(_tag)) tags.add(_tag);
    return _tagsCache = [_allTags, ...tags];
  }

  List<RankedQuiz> get _visible {
    var rows = _quizzes;
    if (_category != _allCategories) {
      rows = rows
          .where((quiz) => quiz.category.trim() == _category)
          .toList(growable: false);
    }
    if (_tag != _allTags) {
      rows = rows
          .where((quiz) => quizMatchesDiscoverTag(quiz, _tag))
          .toList(growable: false);
    }
    return rankExploreQuizzes(rows, _sort, signals: _signals);
  }

  void _onSearchChanged(String value) {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 400), () {
      if (!mounted) return;
      // Typing back to the query already on screen (or a trailing
      // space the field kept) is not a new search.
      if (_error == null && _loadedQuery == _searchController.text) return;
      _load();
    });
  }

  int _loadGeneration = 0;

  /// The server's page ceiling is 40; a full page means there may be
  /// more behind «عرض المزيد», so the first page is never presented
  /// as the whole bank. The offset advances by each page as fetched
  /// (before client dedupe), so a shifted window cannot stall it.
  static const _pageSize = 40;
  bool _hasMore = false;
  bool _loadingMore = false;
  int _nextOffset = 0;

  /// The query the rows on screen actually answer. «عرض المزيد»
  /// pages this, never the half-typed text in the field.
  String? _loadedQuery;

  /// A first-page load is in flight; paging is closed until it lands,
  /// or a page fetched at the old offset lands on the new first page.
  bool _reloading = false;

  Future<void> _load() async {
    if (!mounted) return;
    // Generation guard: a slow earlier search must not overwrite a
    // newer one's results (or clear its loading state).
    final generation = ++_loadGeneration;
    final query = _searchController.text;
    _reloading = true;
    // A failed first bookmark read hides every save button; a refresh
    // is the member's retry, so ask again (concurrent loads coalesce).
    if (!_bookmarks.ready) {
      _bookmarks.load(() {
        if (mounted) setState(() {});
      });
    }
    setState(() {
      _loading = _quizzes.isEmpty;
      _error = null;
    });
    try {
      final quizzes = await widget.repository
          .loadPublicQuizzes(search: query, limit: _pageSize);
      if (!mounted || generation != _loadGeneration) return;
      setState(() {
        _quizzes = dedupeDiscoverQuizzes(quizzes);
        _loadedQuery = query;
        _nextOffset = quizzes.length;
        _hasMore = quizzes.length >= _pageSize;
      });
    } catch (error) {
      if (mounted && generation == _loadGeneration) {
        setState(() => _error = error);
      }
    } finally {
      if (mounted && generation == _loadGeneration) {
        _reloading = false;
        setState(() => _loading = false);
      }
    }
  }

  Future<void> _loadMore() async {
    if (_loadingMore || !_hasMore || _reloading) return;
    final generation = _loadGeneration;
    setState(() => _loadingMore = true);
    try {
      final page = await widget.repository.loadPublicQuizzes(
          search: _loadedQuery ?? _searchController.text,
          limit: _pageSize,
          offset: _nextOffset);
      if (!mounted || generation != _loadGeneration) return;
      setState(() {
        _quizzes = mergeDiscoverPage(_quizzes, page);
        _nextOffset += page.length;
        _hasMore = page.length >= _pageSize;
      });
    } catch (error) {
      if (!mounted || generation != _loadGeneration) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(error is MobileSessionException
              ? error.message
              : 'تعذر تحميل المزيد دلوقتي. جرّب تاني.')));
    } finally {
      // Even when a newer search superseded this page: leaving the
      // flag set wedged «عرض المزيد» in its loading state for good.
      // No second page load can have started while it was set.
      if (mounted && _loadingMore) {
        setState(() => _loadingMore = false);
      }
    }
  }

  void _open(QuizModel quiz) {
    _pushOnce(() => Navigator.of(context).push(QsRoute(
          builder: (_) =>
              QuizSolveScreen(repository: widget.repository, quizId: quiz.id),
        )));
  }

  void _openCreator(QuizModel quiz) {
    if (quiz.creatorId.isEmpty) return;
    if (_isMine(quiz)) return;
    _pushOnce(() => Navigator.of(context).push(QsRoute(
          builder: (_) => PublicProfileScreen(
              repository: widget.repository, userId: quiz.creatorId),
        )));
  }

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    final quizzes = _visible;
    final categories = _categories;
    final tags = _tags;
    // No Scaffold and no AppBar: the shell already draws the header for this tab,
    // and a second title bar under it read as two headers for one page.
    // Header widgets are cheap objects; the quiz cards below build
    // lazily near the viewport (40 eager cards with covers and QsRise
    // controllers was the explore tab's first-frame cost).
    final header = <Widget>[
      if (Navigator.of(context).canPop()) ...[
        Align(
          alignment: AlignmentDirectional.centerStart,
          child: const QsBackButton(),
        ),
        const SizedBox(height: QsSpace.md),
      ],
      // The two timed doors over the public bank: a mock exam built
      // from these quizzes, and a 1v1 duel by invite code.
      Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: _TimedDoor(
              icon: Icons.timer_outlined,
              title: 'امتحان تجريبي',
              body: 'أسئلة من الاختبارات العامة بوقت وتصحيح فوري',
              onTap: () => _pushOnce(() => Navigator.of(context).push(QsRoute(
                    builder: (_) =>
                        MockExamScreen(repository: widget.repository),
                  ))),
            ),
          ),
          const SizedBox(width: QsSpace.sm),
          Expanded(
            child: _TimedDoor(
              icon: Icons.sports_kabaddi_outlined,
              title: 'تحدي المعرفة',
              body: 'تحدي مباشر ضد صاحبك بكود دعوة',
              onTap: () => _pushOnce(() => Navigator.of(context).push(QsRoute(
                    builder: (_) =>
                        KnowledgeDuelScreen(repository: widget.repository),
                  ))),
            ),
          ),
        ],
      ),
      const SizedBox(height: QsSpace.md),
      QsSearchField(controller: _searchController, onChanged: _onSearchChanged),
      const SizedBox(height: QsSpace.md),
      // Five orders on one line. Wrapped, the row broke into a ragged
      // second line whose last chip was a lone word, so the sort control
      // now scrolls sideways instead (main, 2026-12-27).
      Row(
        children: [
          Icon(Icons.swap_vert_rounded, size: 18, color: t.inkSoft),
          const SizedBox(width: 6),
          Text('الترتيب', style: QsType.micro(t)),
        ],
      ),
      const SizedBox(height: QsSpace.xs),
      SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(
          children: [
            for (final sort in ExploreSort.values) ...[
              if (sort != ExploreSort.values.first) const SizedBox(width: 8),
              _SortChip(
                label: exploreSortLabels[sort]!,
                active: sort == _sort,
                onTap: () {
                  setState(() => _sort = sort);
                  _persistFilters();
                },
              ),
            ],
          ],
        ),
      ),
      if (categories.length > 1) ...[
        const SizedBox(height: QsSpace.md),
        Row(
          children: [
            Icon(Icons.school_outlined, size: 18, color: t.inkSoft),
            const SizedBox(width: 6),
            Text('الموضوع', style: QsType.micro(t)),
          ],
        ),
        const SizedBox(height: QsSpace.xs),
        QsFilterChips(
          labels: categories,
          selected: _category,
          onSelect: (value) {
            setState(() => _category = value);
            _persistFilters();
          },
        ),
      ],
      if (tags.length > 1) ...[
        const SizedBox(height: QsSpace.md),
        Row(
          children: [
            Icon(Icons.sell_outlined, size: 18, color: t.inkSoft),
            const SizedBox(width: 6),
            Text('الوسم', style: QsType.micro(t)),
          ],
        ),
        const SizedBox(height: QsSpace.xs),
        QsFilterChips(
          labels: tags,
          selected: _tag,
          onSelect: (value) {
            setState(() => _tag = value);
            _persistFilters();
          },
        ),
      ],
      const SizedBox(height: QsSpace.lg),
      if (!_loading && _error == null && quizzes.isNotEmpty) ...[
        QsRise(
          child: Row(
            children: [
              Icon(Icons.approval_outlined, size: 16, color: t.accent),
              const SizedBox(width: 6),
              Text(
                '${discoverCountLabel(quizzes.length)}'
                '${_hasMore ? '، وفيه أكتر تحت' : ''}',
                style: QsType.micro(t)
                    .copyWith(color: t.inkSoft, fontWeight: FontWeight.w800),
              ),
            ],
          ),
        ),
        const SizedBox(height: QsSpace.sm),
      ],
      if (_loading)
        const QsCatalogSkeleton(cards: 4)
      else if (_error != null)
        QsErrorState(
          title: 'تعذر تحميل الاختبارات العامة',
          body: _error is MobileSessionException
              ? (_error as MobileSessionException).message
              : 'اتأكد من الاتصال وجرّب تاني.',
          onRetry: _load,
        )
      else if (quizzes.isEmpty)
        QsEmptyState(
          icon: Icons.search_off_rounded,
          title: discoverEmptyCopy(
            hasSearch: (_loadedQuery ?? '').trim().isNotEmpty,
            hasFilters: _category != _allCategories || _tag != _allTags,
          ).title,
          body: discoverEmptyCopy(
            hasSearch: (_loadedQuery ?? '').trim().isNotEmpty,
            hasFilters: _category != _allCategories || _tag != _allTags,
          ).body,
          action: _category == _allCategories && _tag == _allTags
              ? null
              : QsGhostButton(
                  label: 'مسح الفلاتر',
                  icon: Icons.filter_alt_off_rounded,
                  onPressed: () {
                    setState(() {
                      _category = _allCategories;
                      _tag = _allTags;
                    });
                    _persistFilters();
                  },
                ),
        ),
    ];
    final showCards = !_loading && _error == null && quizzes.isNotEmpty;
    return QsPaper(
        child: RefreshIndicator(
      onRefresh: _load,
      color: t.accent,
      backgroundColor: t.paperRaised,
      child: ListView.builder(
        padding: EdgeInsets.fromLTRB(QsSpace.page, QsSpace.lg, QsSpace.page,
            QsSpace.bottomBarClearanceFor(context)),
        itemCount: header.length +
            (showCards ? quizzes.length + (_hasMore ? 1 : 0) : 0),
        itemBuilder: (context, index) {
          if (index < header.length) return header[index];
          final i = index - header.length;
          if (i >= quizzes.length) {
            return QsShowMoreButton(
              hasMore: _hasMore,
              loading: _loadingMore,
              onPressed: _loadMore,
              label: 'عرض المزيد من الاختبارات',
            );
          }
          final ranked = quizzes[i];
          return QsRise(
            key: ValueKey('discover-quiz-${ranked.quiz.id}'),
            index: i.clamp(0, 5),
            child: Padding(
              padding: const EdgeInsets.only(bottom: QsSpace.md),
              // Source of the card flight into solve, whose question
              // card carries the same tag. Only Discover tags its
              // cards: the same quiz can sit in home/library tabs of
              // the same shell route, and duplicate tags fault.
              child: Hero(
                tag: 'qs-quiz-card-${ranked.quiz.id}',
                flightShuttleBuilder: (_, __, ___, ____, toContext) => Material(
                    type: MaterialType.transparency, child: toContext.widget),
                child: QsQuizCard(
                  quiz: ranked.quiz,
                  reasonLabel:
                      _sort == ExploreSort.forYou ? ranked.reasonLabel : null,
                  onOpen: () => _open(ranked.quiz),
                  onCreatorTap:
                      ranked.quiz.creatorId.isEmpty || _isMine(ranked.quiz)
                          ? null
                          : () => _openCreator(ranked.quiz),
                  onShowTakers: _canActOn(ranked.quiz)
                      ? () => _showTakers(ranked.quiz)
                      : null,
                  onDelete: _canActOn(ranked.quiz)
                      ? () => _delete(ranked.quiz)
                      : null,
                  onEdit:
                      _canActOn(ranked.quiz) ? () => _edit(ranked.quiz) : null,
                  bookmarked: _bookmarks.isSaved(ranked.quiz.id),
                  onToggleBookmark: _bookmarks.ready
                      ? () => _bookmarks.toggle(context, ranked.quiz, () {
                            if (mounted) setState(() {});
                          })
                      : null,
                ),
              ),
            ),
          );
        },
      ),
    ));
  }
}

/// The delete confirmation, on raised paper: what goes, that it cannot come
/// back, and two honest doors — brick for the delete, ghost for keeping it.
class _DeleteQuizDialog extends StatelessWidget {
  const _DeleteQuizDialog({required this.quiz});

  final QuizModel quiz;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text('تحذف الاختبار؟', style: QsType.title(t)),
        const SizedBox(height: QsSpace.sm),
        Text('«${quiz.title}» هيتشال من كل مكان، ومش هينفع نرجّعه.',
            style: QsType.small(t)),
        const SizedBox(height: QsSpace.lg),
        Row(
          children: [
            Expanded(
              child: QsPressable(
                borderRadius: QsRadius.chip,
                semanticLabel: 'احذف',
                onTap: () => Navigator.of(context).pop(true),
                child: Container(
                  height: 48,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: t.brick,
                    borderRadius: BorderRadius.circular(QsRadius.chip),
                    border: Border.all(color: t.brick),
                  ),
                  child: Text('احذف',
                      style: QsType.button(t,
                          color: t.isDark ? t.paper : t.paperRaised)),
                ),
              ),
            ),
            const SizedBox(width: QsSpace.sm),
            Expanded(
              child: QsGhostButton(
                label: 'إلغاء',
                height: 48,
                onPressed: () => Navigator.of(context).pop(false),
              ),
            ),
          ],
        ),
      ],
    );
  }
}

/// One order in the sort row: a pill that says what it will do, and shows when it
/// is the one in use.
class _SortChip extends StatelessWidget {
  const _SortChip(
      {required this.label, required this.active, required this.onTap});

  final String label;
  final bool active;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    return QsPressable(
      borderRadius: QsRadius.chip,
      semanticLabel: label,
      onTap: onTap,
      child: AnimatedContainer(
        duration: QsMotion.press,
        curve: QsMotion.easeEnter,
        constraints: const BoxConstraints(minHeight: 44),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
        decoration: BoxDecoration(
          color: active ? t.primaryFill : t.paperRaised,
          borderRadius: BorderRadius.circular(QsRadius.chip),
          border: Border.all(color: active ? t.brass : t.lineStrong),
        ),
        child: Text(
          label,
          style: QsType.micro(t).copyWith(
            color: active ? t.onPrimary : t.ink,
            fontWeight: FontWeight.w800,
            fontSize: 12.5,
          ),
        ),
      ),
    );
  }
}

/// One timed door over the discover list: mock exam or knowledge duel.
class _TimedDoor extends StatelessWidget {
  const _TimedDoor({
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
    return QsPressable(
      borderRadius: QsRadius.panel,
      semanticLabel: title,
      onTap: onTap,
      child: Container(
        constraints: const BoxConstraints(minHeight: 104),
        padding: const EdgeInsets.all(QsSpace.md),
        decoration: BoxDecoration(
          color: t.paperRaised,
          borderRadius: BorderRadius.circular(QsRadius.panel),
          border: Border.all(color: t.lineStrong),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            QsIconTile(icon: icon, size: 38),
            const SizedBox(height: QsSpace.sm),
            Text(title, style: QsType.cardTitle(t).copyWith(fontSize: 15)),
            const SizedBox(height: 2),
            Text(body, style: QsType.micro(t).copyWith(height: 1.5)),
          ],
        ),
      ),
    );
  }
}
