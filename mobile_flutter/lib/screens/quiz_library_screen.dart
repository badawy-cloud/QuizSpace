// «اختباراتي» — the member's own quizzes on the paper sheet: search, real
// share, edit, delete, and the takers list, each tool doing what its icon
// says. (The share icon used to open the takers sheet; that wiring bug is
// what this rewrite fixes first.)
//
// Share mechanism: there is no share package in pubspec, and this slice
// adds no dependency silently — so sharing is a [QsSheet] carrying the
// quiz's public URL with copy-link (clipboard) and open-in-browser
// (url_launcher, already a dependency) actions.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

import '../data/quizspace_repository.dart';
import '../design/qs_motion.dart';
import '../design/qs_tokens.dart';
import '../design/qs_widgets.dart';
import '../models/profile_models.dart';
import 'bookmarks_screen.dart' show BookmarkToggle;
import 'home_screen.dart';
import 'quiz_creator_screen.dart';

/// The quiz's public address — the same `#/quiz/<id>` route the web app
/// serves and the app's deep-link parser accepts.
String quizShareUrl(QuizModel quiz) =>
    'https://quiz-space.live/#/quiz/${Uri.encodeComponent(quiz.id)}';

/// The library count pill in words that agree with the number.
String libraryQuizCountLabel(int count) {
  final n = count < 0 ? 0 : count;
  return switch (n) {
    0 => 'مفيش اختبارات',
    1 => 'اختبار واحد',
    2 => 'اختباران',
    >= 3 && <= 10 => '${qsIsolate('$n')} اختبارات',
    _ => '${qsIsolate('$n')} اختبارًا',
  };
}

/// The search-result line in words that agree with the number.
String librarySearchResultLabel(int count) {
  final n = count < 0 ? 0 : count;
  return switch (n) {
    0 => 'مفيش نتائج للبحث',
    1 => 'نتيجة واحدة للبحث',
    2 => 'نتيجتان للبحث',
    >= 3 && <= 10 => '${qsIsolate('$n')} نتائج للبحث',
    _ => '${qsIsolate('$n')} نتيجة للبحث',
  };
}

/// Rows the library may draw: blank ids dropped (they can neither
/// open, edit nor delete honestly), duplicates collapsed to the
/// first row so the count matches the cards, and this session's
/// deletions kept out.
List<QuizModel> visibleLibraryQuizzes(
  List<QuizModel> quizzes,
  Set<String> hiddenQuizIds,
) {
  final seen = <String>{};
  return [
    for (final quiz in quizzes)
      if (quiz.id.trim().isNotEmpty &&
          !hiddenQuizIds.contains(quiz.id) &&
          seen.add(quiz.id))
        quiz,
  ];
}

class QuizLibraryScreen extends StatefulWidget {
  const QuizLibraryScreen(
      {super.key, required this.repository, this.onOpenQuiz});

  final QuizSpaceRepository repository;
  final ValueChanged<String>? onOpenQuiz;

  @override
  State<QuizLibraryScreen> createState() => _QuizLibraryScreenState();
}

class _QuizLibraryScreenState extends State<QuizLibraryScreen> {
  ProfileModel? _profile;

  /// Saved-quiz state for the card bookmark buttons, same wiring as
  /// discover: no button until the server answers.
  late BookmarkToggle _bookmarks = BookmarkToggle(widget.repository);
  Object? _error;
  bool _loading = true;
  int _loadGeneration = 0;
  Future<void>? _loadInFlight;
  StreamSubscription<dynamic>? _authSubscription;
  String? _knownUid;

  /// Quizzes deleted during this screen's life; a stale refresh
  /// snapshot must never resurrect them.
  final Set<String> _deletedIds = {};
  final Set<String> _deleting = {};
  bool _sheetOpen = false;
  bool _dialogOpen = false;
  bool _editBusy = false;
  DateTime? _lastOpenAt;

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
    // recreates this screen; this listener is the belt to that
    // brace for any host that keeps it mounted across accounts —
    // the previous member's quizzes must never stay on screen.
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
    _load();
    _loadBookmarks();
  }

  @override
  void didUpdateWidget(QuizLibraryScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.repository != widget.repository) {
      _bookmarks = BookmarkToggle(widget.repository);
      _knownUid = _currentUid;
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
    _loadInFlight = null;
    _deletedIds.clear();
    _bookmarks.reset();
    if (!mounted) return;
    setState(() {
      _profile = null;
      _error = null;
      _loading = true;
    });
    _load(force: true);
    _loadBookmarks();
  }

  void _loadBookmarks() {
    _bookmarks.load(() {
      if (mounted) setState(() {});
    });
  }

  Future<void> _load({bool force = false}) {
    // Duplicate refresh taps coalesce onto the in-flight load;
    // forced loads (account switch, edit/delete return) supersede.
    final inFlight = _loadInFlight;
    if (inFlight != null && !force) return inFlight;
    final generation = ++_loadGeneration;
    // Captured before the await: a read that started for one account
    // must not land on whoever signed in next, even if the auth
    // listener's reset was missed.
    final uid = _currentUid;
    bool switched() => _currentUid != uid;
    // A bookmark load that failed earlier gets another chance on
    // every refresh instead of hiding the save buttons for good.
    if (!_bookmarks.ready) _loadBookmarks();
    if (mounted) {
      setState(() {
        _loading = _profile == null;
        if (_profile == null) _error = null;
      });
    }
    final future = () async {
      try {
        final profile = await widget.repository.loadOwnProfile();
        if (mounted && generation == _loadGeneration && switched()) {
          // The listener normally reset already (which would have
          // bumped the generation); if it was missed, reset now
          // instead of filing this profile under the new account.
          _knownUid = _currentUid;
          _resetForAccount();
          return;
        }
        if (mounted && generation == _loadGeneration) {
          setState(() {
            _profile = profile;
            _error = null;
          });
        }
      } catch (error) {
        if (mounted && generation == _loadGeneration && !switched()) {
          // With a list already on screen the error becomes a
          // banner over it (see the view), never a full error
          // hiding the member's quizzes.
          setState(() => _error = error);
        }
      } finally {
        if (mounted && generation == _loadGeneration) {
          setState(() => _loading = false);
        }
        if (generation == _loadGeneration) _loadInFlight = null;
      }
    }();
    _loadInFlight = future;
    return future;
  }

  void _openQuiz(String quizId) {
    final hook = widget.onOpenQuiz;
    if (hook == null) return;
    // Duplicate card taps stacked two solve routes; the shell hook
    // gives no future to await, so it is debounced.
    final now = DateTime.now();
    if (_lastOpenAt != null &&
        now.difference(_lastOpenAt!) < const Duration(milliseconds: 800)) {
      return;
    }
    _lastOpenAt = now;
    hook(quizId);
  }

  Future<void> _showTakers(QuizModel quiz) async {
    if (_sheetOpen) return;
    _sheetOpen = true;
    try {
      await QsSheet.show<void>(context,
          builder: (_) =>
              QuizTakersSheet(repository: widget.repository, quiz: quiz));
    } finally {
      _sheetOpen = false;
    }
  }

  Future<void> _share(QuizModel quiz) async {
    if (_sheetOpen) return;
    _sheetOpen = true;
    try {
      await QsSheet.show<void>(context,
          builder: (_) => QuizShareSheet(quiz: quiz));
    } finally {
      _sheetOpen = false;
    }
  }

  /// The maker's own editor, exactly as Discover opens it: the creator
  /// screen with the quiz loaded, and the list re-read on the way back.
  Future<void> _edit(QuizModel quiz) async {
    if (_editBusy) return;
    _editBusy = true;
    final uid = _currentUid;
    try {
      await Navigator.of(context).push(QsRoute(
        builder: (_) => Scaffold(
          body: QuizCreatorScreen(
              repository: widget.repository, initialQuizId: quiz.id),
        ),
      ));
    } finally {
      _editBusy = false;
    }
    // On an account switch the reset already reloads for the new
    // member; a forced reload here would only supersede it.
    if (mounted && _currentUid == uid) _load(force: true);
  }

  Future<void> _delete(QuizModel quiz) async {
    if (_dialogOpen || _deleting.contains(quiz.id)) return;
    _dialogOpen = true;
    // Captured with the tap: confirming after an account switch
    // used to fire the delete as the new account, and the result
    // (snackbar, tombstone, reload) landed on their screen.
    final uid = _currentUid;
    final title = quiz.title.trim().isEmpty ? 'الاختبار' : quiz.title.trim();
    final bool? confirmed;
    try {
      confirmed = await QsDialog.show<bool>(
        context,
        builder: (_) => _DeleteQuizDialog(quiz: quiz),
      );
    } finally {
      _dialogOpen = false;
    }
    if (confirmed != true || !mounted) return;
    if (_currentUid != uid) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text('الحساب اتغيّر، فما حذفناش حاجة.')));
      return;
    }
    // The row may have left the list under the dialog (deleted on
    // the web, a refresh landed): deleting a snapshot the member no
    // longer sees is not what they confirmed.
    final stillListed = _profile?.createdQuizzes
            .any((row) => row.id == quiz.id) ??
        false;
    if (!stillListed || _deletedIds.contains(quiz.id)) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text('الاختبار ده مش موجود في قائمتك دلوقتي.')));
      _load(force: true);
      return;
    }
    if (!_deleting.add(quiz.id)) return;
    try {
      final deleted = await widget.repository.deleteQuiz(quiz.id);
      if (!mounted || _currentUid != uid) return;
      if (deleted) {
        _deletedIds.add(quiz.id);
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('اتحذف «$title».')));
        _load(force: true);
      } else {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
            content: Text('مقدرناش نحذفه. يمكن مش من اختباراتك.')));
      }
    } catch (error) {
      if (!mounted || _currentUid != uid) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(error is MobileSessionException
              ? error.message
              : 'الحذف مش متاح دلوقتي، جرّب تاني.')));
    } finally {
      _deleting.remove(quiz.id);
    }
  }

  @override
  Widget build(BuildContext context) {
    return QuizLibraryView(
      profile: _profile,
      loading: _loading,
      errorMessage: _error == null
          ? null
          : (_error is MobileSessionException
              ? (_error as MobileSessionException).message
              : 'تعذر تحميل اختباراتك. تحقق من الاتصال وحاول مرة أخرى.'),
      onRefresh: _load,
      hiddenQuizIds: _deletedIds,
      onOpenQuiz: widget.onOpenQuiz == null ? null : _openQuiz,
      onShowTakers: _showTakers,
      onShare: _share,
      onEdit: _edit,
      onDelete: _delete,
      bookmarkedIds: _bookmarks.savedIds,
      onToggleBookmark: _bookmarks.ready
          ? (quiz) => _bookmarks.toggle(context, quiz, () {
                if (mounted) setState(() {});
              })
          : null,
    );
  }
}

/// Pure list view, renderable without a repository for capture tests. The
/// callbacks are the screen's wiring; share falls back to its own sheet so
/// the icon never lies even in a bare harness.
class QuizLibraryView extends StatefulWidget {
  const QuizLibraryView({
    super.key,
    required this.profile,
    required this.loading,
    required this.errorMessage,
    required this.onRefresh,
    this.onOpenQuiz,
    this.onShowTakers,
    this.onShare,
    this.onEdit,
    this.onDelete,
    this.bookmarkedIds,
    this.onToggleBookmark,
    this.hiddenQuizIds = const {},
  });

  final ProfileModel? profile;
  final bool loading;
  final String? errorMessage;
  final Future<void> Function() onRefresh;
  final ValueChanged<String>? onOpenQuiz;
  final ValueChanged<QuizModel>? onShowTakers;
  final ValueChanged<QuizModel>? onShare;
  final ValueChanged<QuizModel>? onEdit;
  final ValueChanged<QuizModel>? onDelete;

  /// Saved ids for the bookmark buttons; null until loaded, and the
  /// buttons stay hidden then.
  final Set<String>? bookmarkedIds;
  final ValueChanged<QuizModel>? onToggleBookmark;

  /// Deleted this session; filtered out even if a stale profile
  /// snapshot still carries them.
  final Set<String> hiddenQuizIds;

  @override
  State<QuizLibraryView> createState() => _QuizLibraryViewState();
}

class _QuizLibraryViewState extends State<QuizLibraryView> {
  final _searchController = TextEditingController();
  String _query = '';

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  @override
  void didUpdateWidget(QuizLibraryView oldWidget) {
    super.didUpdateWidget(oldWidget);
    // A different member's profile must not inherit the previous
    // member's search text.
    if (oldWidget.profile?.id != widget.profile?.id) {
      _searchController.clear();
      _query = '';
    }
  }

  List<QuizModel> get _allQuizzes => visibleLibraryQuizzes(
        widget.profile?.createdQuizzes ?? const <QuizModel>[],
        widget.hiddenQuizIds,
      );

  /// Lowercased search fields per quiz, so a keystroke re-checks
  /// `contains` only instead of re-lowercasing every title,
  /// description and category in the library. Keyed by the quiz
  /// object itself and dropped when the profile hands over a new
  /// list, so it never outlives the rows it describes. The three
  /// fields stay separate: joining them would let a query match
  /// across a field boundary, which the old filter never did.
  final Map<QuizModel, (String, String, String)> _searchFields = {};
  List<QuizModel>? _searchSource;

  (String, String, String) _fieldsOf(QuizModel quiz) =>
      _searchFields.putIfAbsent(
        quiz,
        () => (
          quiz.title.toLowerCase(),
          quiz.description.toLowerCase(),
          quiz.category.toLowerCase(),
        ),
      );

  List<QuizModel> _visibleIn(List<QuizModel> all) {
    final query = _query.trim().toLowerCase();
    if (query.isEmpty) return all;
    final source = widget.profile?.createdQuizzes;
    if (!identical(_searchSource, source)) {
      _searchSource = source;
      _searchFields.clear();
    }
    return all.where((quiz) {
      final fields = _fieldsOf(quiz);
      return fields.$1.contains(query) ||
          fields.$2.contains(query) ||
          fields.$3.contains(query);
    }).toList(growable: false);
  }

  void _share(QuizModel quiz) {
    final share = widget.onShare;
    if (share != null) {
      share(quiz);
      return;
    }
    QsSheet.show<void>(context, builder: (_) => QuizShareSheet(quiz: quiz));
  }

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    final quizzes = _allQuizzes;
    final visible = _visibleIn(quizzes);
    final searching = _query.trim().isNotEmpty;
    // Header widgets are cheap; the quiz cards build lazily near the
    // viewport. The old ListView(children:) built every card (and a
    // QsRise animation controller per card) on the first frame,
    // however large the member's library.
    final showCards = !widget.loading &&
        !(widget.errorMessage != null && widget.profile == null) &&
        quizzes.isNotEmpty &&
        visible.isNotEmpty;
    final header = <Widget>[
      QsRise(
        child: Row(
          children: [
            Expanded(
                child: Text('اختباراتي',
                    style: QsType.hero(t).copyWith(fontSize: 24))),
            // A bare «0» between the refresh chip and the heading read
            // as a stray badge; it is the count of the member's quizzes.
            // Hidden until a profile has actually answered, so a
            // loading or failed first read never claims «مفيش اختبارات».
            if (widget.profile != null && !widget.loading) ...[
              QsPill(
                  label: libraryQuizCountLabel(quizzes.length),
                  tone: QsPillTone.brass),
              const SizedBox(width: QsSpace.sm),
            ],
            QsPressable(
              borderRadius: QsRadius.chip,
              minHitSize: 44,
              semanticLabel: 'تحديث القائمة',
              onTap: () => widget.onRefresh(),
              child: Container(
                height: 40,
                padding: const EdgeInsets.symmetric(horizontal: 14),
                decoration: BoxDecoration(
                  color: t.paperRaised,
                  borderRadius: BorderRadius.circular(QsRadius.chip),
                  border: Border.all(color: t.lineStrong),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.refresh_rounded,
                        size: 15, color: t.accent),
                    const SizedBox(width: 5),
                    Text('تحديث القائمة',
                        style: QsType.micro(t)
                            .copyWith(color: t.ink, fontSize: 12)),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
      const SizedBox(height: 6),
      QsRise(
        index: 1,
        child: Text(
          'كل اختباراتك في مكان واحد — عدّل، شارك، وتابع الحالّين',
          style: QsType.small(t),
        ),
      ),
      const SizedBox(height: QsSpace.md),
      QsRise(
        index: 2,
        child: QsSearchField(
          controller: _searchController,
          hint: 'دوّر في اختباراتك…',
          onChanged: (value) => setState(() => _query = value),
        ),
      ),
      const SizedBox(height: QsSpace.lg),
      if (widget.errorMessage != null && widget.profile != null) ...[
        _RefreshErrorBanner(message: widget.errorMessage!),
        const SizedBox(height: QsSpace.md),
      ],
      if (widget.loading)
        const QsCatalogSkeleton(cards: 3)
      else if (widget.errorMessage != null && widget.profile == null)
        QsErrorState(
            title: 'تعذر تحميل اختباراتك',
            body: widget.errorMessage!,
            onRetry: () => widget.onRefresh())
      else if (quizzes.isEmpty)
        // One refresh, in the header above: the empty state used to
        // carry a second one under the same words.
        const QsEmptyState(
          icon: Icons.menu_book_rounded,
          title: 'لسه مفيش اختبارات منشورة',
          body:
              'استخدم تبويب إنشاء لعمل اختبار يدوي أو تجهيز اختبار من ملف.',
        )
      else if (visible.isEmpty)
        QsEmptyState(
          icon: Icons.search_off_rounded,
          title: 'مفيش اختبار بالاسم ده',
          body: 'جرّب كلمة تانية، أو امسح البحث وشوف الكل.',
          action: QsGhostButton(
            label: 'امسح البحث',
            icon: Icons.close_rounded,
            onPressed: () {
              _searchController.clear();
              setState(() => _query = '');
            },
          ),
        )
      else if (searching) ...[
        Text(
          librarySearchResultLabel(visible.length),
          style: QsType.micro(t)
              .copyWith(color: t.inkSoft, fontWeight: FontWeight.w800),
        ),
        const SizedBox(height: QsSpace.sm),
      ],
    ];
    return QsPaper(
      child: RefreshIndicator(
        onRefresh: widget.onRefresh,
        color: t.accent,
        backgroundColor: t.paperRaised,
        child: ListView.builder(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.fromLTRB(
              QsSpace.page, QsSpace.lg, QsSpace.page, QsSpace.xl),
          itemCount: header.length + (showCards ? visible.length : 0),
          itemBuilder: (context, index) {
            if (index < header.length) return header[index];
            final i = index - header.length;
            final quiz = visible[i];
            return QsRise(
              index: 3 + i.clamp(0, 4),
              child: Padding(
                padding: const EdgeInsets.only(bottom: QsSpace.md),
                child: QsQuizCard(
                  quiz: quiz,
                  showCreatorTools: true,
                  onOpen: widget.onOpenQuiz == null
                      ? null
                      : () => widget.onOpenQuiz!(quiz.id),
                  onShowTakers: widget.onShowTakers == null
                      ? null
                      : () => widget.onShowTakers!(quiz),
                  onShare: () => _share(quiz),
                  onEdit:
                      widget.onEdit == null ? null : () => widget.onEdit!(quiz),
                  onDelete: widget.onDelete == null
                      ? null
                      : () => widget.onDelete!(quiz),
                  bookmarked: widget.bookmarkedIds?.contains(quiz.id) ?? false,
                  onToggleBookmark: widget.onToggleBookmark == null
                      ? null
                      : () => widget.onToggleBookmark!(quiz),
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

  final String message;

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
              'تعذر تحديث اختباراتك، والقائمة اللي شايفها آخر نسخة وصلت. $message',
              style: QsType.small(t).copyWith(
                  color: t.brick, fontWeight: FontWeight.w800, height: 1.6),
            ),
          ),
        ],
      ),
    );
  }
}

/// The share sheet: the quiz's public link, copyable in one tap, openable
/// in the browser. No platform share package exists in the app today, so
/// this is the honest share door until one is approved.
class QuizShareSheet extends StatefulWidget {
  const QuizShareSheet({super.key, required this.quiz});

  final QuizModel quiz;

  @override
  State<QuizShareSheet> createState() => _QuizShareSheetState();
}

class _QuizShareSheetState extends State<QuizShareSheet> {
  bool _copied = false;
  bool _copying = false;
  bool _opening = false;

  Future<void> _copy() async {
    if (_copying) return;
    _copying = true;
    try {
      await Clipboard.setData(
          ClipboardData(text: quizShareUrl(widget.quiz)));
    } catch (_) {
      // A clipboard refusal used to escape as an uncaught async
      // error and leave the button claiming nothing happened.
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
            content: Text('تعذر نسخ الرابط دلوقتي. جرّب تاني.')));
      }
      return;
    } finally {
      _copying = false;
    }
    if (!mounted) return;
    setState(() => _copied = true);
    ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
        content: Text('اتنسخ رابط الاختبار. الصقه في أي مكان.')));
  }

  Future<void> _open() async {
    if (_opening) return;
    _opening = true;
    var opened = false;
    try {
      final uri = Uri.parse(quizShareUrl(widget.quiz));
      opened = await launchUrl(uri, mode: LaunchMode.externalApplication);
    } catch (_) {
      opened = false;
    } finally {
      _opening = false;
    }
    if (!opened && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text('مش قادرين نفتح الرابط دلوقتي. انسخه وجرّب.')));
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    final url = quizShareUrl(widget.quiz);
    return Padding(
      padding: const EdgeInsets.fromLTRB(
          QsSpace.page, QsSpace.sm, QsSpace.page, QsSpace.lg),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              QsIconTile(icon: Icons.ios_share_rounded),
              const SizedBox(width: QsSpace.sm),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('شارك الاختبار', style: QsType.title(t)),
                    Text(
                        widget.quiz.title.trim().isEmpty
                            ? 'اختبار من غير عنوان'
                            : widget.quiz.title.trim(),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: QsType.small(t)),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: QsSpace.md),
          Container(
            padding: const EdgeInsets.symmetric(
                horizontal: QsSpace.md, vertical: 12),
            decoration: BoxDecoration(
              color: t.paper,
              borderRadius: BorderRadius.circular(QsRadius.tile),
              border: Border.all(color: t.line),
            ),
            child: Directionality(
              textDirection: TextDirection.ltr,
              child: QsBidiText(
                url,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: QsType.small(t).copyWith(color: t.ink),
              ),
            ),
          ),
          const SizedBox(height: QsSpace.md),
          QsPrimaryButton(
            label: _copied ? 'اتنسخ الرابط' : 'انسخ الرابط',
            icon: _copied ? Icons.check_rounded : Icons.link_rounded,
            height: 50,
            onPressed: _copy,
          ),
          const SizedBox(height: QsSpace.sm),
          QsGhostButton(
            label: 'افتح الرابط في المتصفح',
            icon: Icons.open_in_new_rounded,
            height: 48,
            onPressed: _open,
          ),
          const SizedBox(height: QsSpace.sm),
          Text(
            'أي حد معاه الرابط يقدر يفتح الاختبار ويحلّه.',
            textAlign: TextAlign.center,
            style: QsType.micro(t),
          ),
        ],
      ),
    );
  }
}

/// The delete confirmation, on raised paper — the same door Discover uses.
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
        Text(
            '«${quiz.title.trim().isEmpty ? 'الاختبار' : quiz.title.trim()}» هيتشال من كل مكان، ومش هينفع نرجّعه.',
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
