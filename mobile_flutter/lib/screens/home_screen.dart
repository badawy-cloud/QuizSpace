import 'dart:async';

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../data/quizspace_repository.dart';
import '../design/qs_motion.dart';
import '../design/qs_tokens.dart';
import '../design/qs_frames.dart';
import '../design/qs_widgets.dart';
import '../models/billing_models.dart';
import '../models/profile_models.dart';
import '../services/permissions_service.dart';
import '../widgets/billing_widgets.dart';
import 'billing_screen.dart';
import 'offers_screen.dart';

/// Home tab, on the paper sheet: a stamped greeting hero, odometer stats,
/// a continue rail over the member's own quizzes, then search and cards.
/// The shell owns all navigation chrome; this screen draws none of it.
class HomeScreen extends StatefulWidget {
  const HomeScreen(
      {super.key,
      required this.repository,
      this.onOpenQuiz,
      this.onCreateQuiz});

  final QuizSpaceRepository repository;
  final ValueChanged<String>? onOpenQuiz;
  final VoidCallback? onCreateQuiz;

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  ProfileModel? _profile;
  Object? _error;
  bool _loading = true;
  final _permissions = AppPermissionsService();

  /// The advertised coupon, only while the server has an active one the
  /// member has not dismissed. Null is the normal state (no strip).
  ActiveCoupon? _coupon;
  bool _offerPopupChecked = false;

  @override
  void initState() {
    super.initState();
    _loadProfile();
    _requestNotifications();
    _loadCouponStrip();
    _maybeShowOfferPopup();
  }

  /// Coupon strip read: fail-soft like the web bar — any failure simply
  /// means no strip, never a blocked home. The code is the server's,
  /// read live every time: the catalog's short memory copy never
  /// carries a coupon, so this door forces the fresh read.
  Future<void> _loadCouponStrip() async {
    try {
      final catalog =
          await widget.repository.loadBillingCatalog(forceRefresh: true);
      final coupon = catalog.activeCoupon;
      if (coupon == null || coupon.code.isEmpty) return;
      final prefs = await SharedPreferences.getInstance();
      if (prefs.getString('quizspace_coupon_strip_dismissed') == coupon.code) {
        return;
      }
      if (mounted) setState(() => _coupon = coupon);
    } catch (_) {
      // No strip rather than a wrong one.
    }
  }

  Future<void> _dismissCoupon() async {
    final coupon = _coupon;
    setState(() => _coupon = null);
    if (coupon == null) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('quizspace_coupon_strip_dismissed', coupon.code);
    } catch (_) {
      // Dismissed for this visit either way.
    }
  }

  void _openBillingWithCoupon(String code) {
    Navigator.of(context).push(QsRoute(
      builder: (_) => Scaffold(
        body: SafeArea(
          child:
              BillingScreen(repository: widget.repository, initialCoupon: code),
        ),
      ),
    ));
  }

  /// Offer popup, once per offer (seen ids on the device, mirroring the
  /// web's quizspace_seen_offers). Fail-soft: no offers, no popup.
  Future<void> _maybeShowOfferPopup() async {
    if (_offerPopupChecked) return;
    _offerPopupChecked = true;
    try {
      final offers = await widget.repository.loadOffers();
      if (!mounted || offers.isEmpty) return;
      final prefs = await SharedPreferences.getInstance();
      final seen = prefs.getStringList('quizspace_seen_offers') ?? const [];
      final fresh = offers.where((offer) => !seen.contains(offer.id));
      if (fresh.isEmpty) return;
      final offer = fresh.first;
      await prefs.setStringList(
          'quizspace_seen_offers', [...seen, offer.id].take(100).toList());
      if (!mounted) return;
      await QsDialog.show<void>(
        context,
        builder: (dialogContext) => OfferPopupCard(
          title: offer.title,
          body: offer.body,
          discountPercent: offer.discountPercent,
          onOpen: () {
            Navigator.of(dialogContext).pop();
            Navigator.of(context).push(QsRoute(
              builder: (_) => OfferDetailScreen(
                  repository: widget.repository, slug: offer.slug),
            ));
          },
          onClose: () => Navigator.of(dialogContext).pop(),
        ),
      );
    } catch (_) {
      // A promo must never block the home screen.
    }
  }

  Future<void> _requestNotifications() async {
    try {
      await _permissions.requestNotificationsOnce();
    } catch (_) {
      // A denied notification permission must not block the app.
    }
  }

  /// True while the page is showing the device's copy because the fresh read has
  /// not answered yet.
  bool _stale = false;

  Future<void> _loadProfile() async {
    // The device's last profile is drawn before the network is asked. A cold
    // start on a slow connection used to paint a blank page, and the plan line
    // on the greeting card read «الخطة المجانية» for a member who pays: the
    // cached copy is the server's own last answer, so the plan is right from the
    // first frame.
    if (_profile == null) {
      final cached = await widget.repository.cachedOwnProfile();
      if (!mounted) return;
      if (cached != null && _profile == null) {
        setState(() {
          _profile = cached;
          _stale = true;
        });
      }
    }
    setState(() {
      _loading = _profile == null;
      _error = null;
    });

    // Two attempts: a cold start can lose the first one to a slow handshake
    // without anything being wrong with the account.
    for (var attempt = 0; attempt < 2; attempt++) {
      try {
        final profile = await widget.repository.loadOwnProfile();
        if (!mounted) return;
        setState(() {
          _profile = profile;
          _stale = false;
          _error = null;
        });
        break;
      } catch (error) {
        if (!mounted) return;
        if (attempt == 0) {
          await Future<void>.delayed(const Duration(milliseconds: 400));
          continue;
        }
        // Both attempts failed. A cached plan stays on screen, quietly marked;
        // only an account with no copy at all is shown the error.
        setState(() => _error = _profile == null ? error : null);
      }
    }
    if (mounted) setState(() => _loading = false);
  }

  Future<void> _showTakers(QuizModel quiz) => QsSheet.show<void>(context,
      builder: (_) =>
          QuizTakersSheet(repository: widget.repository, quiz: quiz));

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    final profile = _profile;
    if (profile != null) {
      return QsPaper(
        child: Column(
          children: [
            if (_stale)
              Container(
                width: double.infinity,
                padding: const EdgeInsets.symmetric(
                    horizontal: QsSpace.page, vertical: 8),
                color: t.paperDeep,
                child: Text('بنحدّث بياناتك… اللي على الشاشة آخر نسخة محفوظة.',
                    maxLines: 2, style: QsType.micro(t)),
              ),
            Expanded(
              child: HomeDashboardView(
                profile: profile,
                couponStrip: _coupon == null
                    ? null
                    : CouponStrip(
                        coupon: _coupon!,
                        onTap: () => _openBillingWithCoupon(_coupon!.code),
                        onDismiss: _dismissCoupon,
                      ),
                onRefresh: _loadProfile,
                onShowTakers: _showTakers,
                onOpenQuiz: widget.onOpenQuiz,
                onCreateQuiz: widget.onCreateQuiz,
                onSearch: ({required search, required category}) =>
                    widget.repository.loadPublicQuizzes(
                        search: search, category: category, limit: 30),
              ),
            ),
          ],
        ),
      );
    }
    return QsPaper(
      child: _loading
          ? const Padding(
              padding: EdgeInsets.fromLTRB(
                  QsSpace.page, QsSpace.lg, QsSpace.page, QsSpace.lg),
              child: SingleChildScrollView(
                  child: QsCatalogSkeleton(cards: 3, label: 'نجهّز لوحتك…')),
            )
          : _error != null
              ? Padding(
                  padding: const EdgeInsets.all(QsSpace.page),
                  child: QsErrorState(
                    title: 'لوحتك موجودة، لكن البيانات لم تكتمل',
                    body: _errorMessage(_error),
                    onRetry: _loadProfile,
                  ),
                )
              // No profile and no error is not a state the loader leaves
              // behind; if it ever happens the page waits rather than crashing.
              : const Padding(
                  padding: EdgeInsets.fromLTRB(
                      QsSpace.page, QsSpace.lg, QsSpace.page, QsSpace.lg),
                  child: SingleChildScrollView(
                      child:
                          QsCatalogSkeleton(cards: 3, label: 'نجهّز لوحتك…')),
                ),
    );
  }

  String _errorMessage(Object? error) {
    if (error is MobileSessionException) return error.message;
    return 'تعذر تحميل بيانات حسابك الآن. تحقق من الإنترنت وحاول مرة أخرى.';
  }
}

/// Pure dashboard content so it can be rendered without a repository
/// (used by the golden parity tests).
class HomeDashboardView extends StatefulWidget {
  const HomeDashboardView({
    super.key,
    required this.profile,
    required this.onRefresh,
    required this.onShowTakers,
    this.onOpenQuiz,
    this.onCreateQuiz,
    this.onSearch,
    this.couponStrip,
  });

  /// The active-coupon strip, when the server advertises one and the
  /// member has not dismissed it. Null draws nothing.
  final Widget? couponStrip;

  final ProfileModel profile;
  final Future<void> Function() onRefresh;

  /// The server's own search, the one the discover page uses. The home page
  /// used to filter the quizzes already in memory, which looked like a search
  /// and never asked anything.
  final Future<List<QuizModel>> Function(
      {required String search, required String category})? onSearch;
  final ValueChanged<QuizModel> onShowTakers;
  final ValueChanged<String>? onOpenQuiz;
  final VoidCallback? onCreateQuiz;

  @override
  State<HomeDashboardView> createState() => _HomeDashboardViewState();
}

class _HomeDashboardViewState extends State<HomeDashboardView> {
  String _query = '';
  String _category = 'الكل';
  bool _searchOpen = false;

  /// The server's answer to the current query and category, null while none is
  /// active. Nothing is filtered here: the numbers and the rows both come back.
  List<QuizModel>? _results;
  bool _searching = false;
  String? _searchError;
  Timer? _debounce;
  int _generation = 0;

  @override
  void dispose() {
    _debounce?.cancel();
    super.dispose();
  }

  bool get _active => _query.trim().isNotEmpty || _category != 'الكل';

  void _onQueryChanged(String value) {
    setState(() => _query = value);
    _scheduleSearch();
  }

  void _onCategoryChanged(String value) {
    setState(() => _category = value);
    _scheduleSearch();
  }

  void _scheduleSearch() {
    _debounce?.cancel();
    if (!_active) {
      setState(() {
        _results = null;
        _searching = false;
        _searchError = null;
      });
      return;
    }
    _debounce = Timer(const Duration(milliseconds: 350), _runSearch);
  }

  Future<void> _runSearch() async {
    final search = widget.onSearch;
    if (search == null) return;
    final generation = ++_generation;
    setState(() {
      _searching = true;
      _searchError = null;
    });
    try {
      final rows = await search(
        search: _query.trim(),
        category: _category == 'الكل' ? '' : _category,
      );
      if (!mounted || generation != _generation) return;
      setState(() {
        _results = rows;
        _searching = false;
      });
    } catch (_) {
      if (!mounted || generation != _generation) return;
      setState(() {
        _searching = false;
        _searchError = 'مش قادرين ندوّر على السيرفر دلوقتي. جرّب تاني.';
      });
    }
  }

  // Derived lists/stats, memoised on the profile object: build() runs
  // on every keystroke and setState, and refolding/refiltering/resorting
  // the whole quiz list each time was synchronous work on the frame.
  ProfileModel? _derivedFor;
  List<String> _categoriesCache = const [];
  List<QuizModel> _continueCache = const [];
  int _totalQuestionsCache = 0;
  int _totalPlaysCache = 0;
  double _averageRatingCache = 0;
  String? _visibleKey;
  List<QuizModel> _visibleCache = const [];

  void _derive(ProfileModel profile) {
    if (identical(_derivedFor, profile)) return;
    _derivedFor = profile;
    _visibleKey = null;
    final categories = <String>{'الكل'};
    var questions = 0;
    var plays = 0;
    var ratingSum = 0.0;
    var rated = 0;
    for (final quiz in profile.createdQuizzes) {
      if (quiz.category.trim().isNotEmpty) {
        categories.add(quiz.category.trim());
      }
      questions += quiz.questionsCount;
      plays += quiz.totalPlays;
      if (quiz.averageRating > 0) {
        ratingSum += quiz.averageRating;
        rated++;
      }
    }
    _categoriesCache = categories.toList(growable: false);
    _totalQuestionsCache = questions;
    _totalPlaysCache = plays;
    _averageRatingCache = rated == 0 ? 0.0 : ratingSum / rated;
    // The continue rail's order: most solved first, newest data we
    // honestly have — there is no per-quiz resume point to claim.
    _continueCache = ([...profile.createdQuizzes]
          ..sort((a, b) => b.totalPlays.compareTo(a.totalPlays)))
        .take(6)
        .toList(growable: false);
  }

  List<String> get _categories {
    _derive(widget.profile);
    return _categoriesCache;
  }

  List<QuizModel> get _visible {
    _derive(widget.profile);
    final key = '$_category\u0000${_query.trim()}';
    if (_visibleKey == key) return _visibleCache;
    _visibleKey = key;
    final query = _query.trim();
    return _visibleCache = widget.profile.createdQuizzes.where((quiz) {
      final matchesCategory =
          _category == 'الكل' || quiz.category.trim() == _category;
      final matchesQuery = query.isEmpty ||
          quiz.title.contains(query) ||
          quiz.description.contains(query);
      return matchesCategory && matchesQuery;
    }).toList(growable: false);
  }

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    final profile = widget.profile;
    final active = _active;
    _derive(profile);
    final quizzes = active ? (_results ?? const <QuizModel>[]) : _visible;
    final totalQuestions = _totalQuestionsCache;
    final totalPlays = _totalPlaysCache;
    final averageRating = _averageRatingCache;

    final header = <Widget>[
      QsRise(
          child: _GreetingCard(profile: profile, onRefresh: widget.onRefresh)),
      if (widget.couponStrip != null) ...[
        const SizedBox(height: QsSpace.md),
        QsRise(index: 1, child: widget.couponStrip!),
      ],
      const SizedBox(height: QsSpace.lg),
      // Four numbers on one rule, not four bordered cards: the numbers are
      // a sentence about the account, and a card each made them look like
      // four buttons (Youssef, 2026-12-27 06:39).
      Container(
        padding: const EdgeInsets.symmetric(vertical: QsSpace.md),
        decoration: BoxDecoration(
          border: Border(
            top: BorderSide(color: t.line),
            bottom: BorderSide(color: t.line),
          ),
        ),
        child: Row(
          children: [
            for (final (index, cell) in <(int, Widget)>[
              (
                1,
                _OdometerStat(
                    value: profile.createdQuizzes.length,
                    label: 'اختبارات منشورة',
                    icon: Icons.menu_book_rounded,
                    flat: true)
              ),
              (
                2,
                _OdometerStat(
                    value: totalQuestions,
                    label: 'سؤال محفوظ',
                    icon: Icons.help_outline_rounded,
                    flat: true)
              ),
              (
                3,
                _OdometerStat(
                    value: totalPlays,
                    label: 'مرات الحل',
                    icon: Icons.groups_rounded,
                    flat: true)
              ),
              (
                4,
                _OdometerStat(
                    value: null,
                    decimalValue: averageRating > 0 ? averageRating : null,
                    label: 'متوسط التقييم',
                    icon: Icons.star_rounded,
                    flat: true)
              ),
            ].indexed) ...[
              if (index > 0) Container(width: 1, height: 34, color: t.line),
              Expanded(child: QsRise(index: cell.$1, child: cell.$2)),
            ],
          ],
        ),
      ),
      // The goal, directly under the numbers: «إنشاء اختبار» was below the
      // greeting, the four cards and the continue rail, which is a scroll
      // before the first useful tap (Youssef, 2026-12-27 06:39).
      QsRise(
        index: 5,
        child: Row(
          children: [
            Expanded(
              child: QsPrimaryButton(
                label: 'إنشاء اختبار',
                icon: Icons.auto_awesome_rounded,
                height: 46,
                onPressed: widget.onCreateQuiz,
              ),
            ),
            const SizedBox(width: QsSpace.sm),
            Expanded(
              child: QsGhostButton(
                label: _searchOpen ? 'إخفاء البحث' : 'بحث سريع',
                icon: Icons.search_rounded,
                onPressed: () => setState(() => _searchOpen = !_searchOpen),
              ),
            ),
          ],
        ),
      ),
      if (!active && profile.createdQuizzes.isNotEmpty) ...[
        const SizedBox(height: QsSpace.xl),
        QsRise(
          index: 5,
          child: QsSectionHeader(
            title: 'كمّل من حيث وقفت',
            subtitle: 'اختباراتك الأكثر حلًا، جاهزة على طول.',
          ),
        ),
        const SizedBox(height: QsSpace.md),
        QsRise(
          index: 6,
          child: _ContinueRail(
            quizzes: _continueCache,
            onOpenQuiz: widget.onOpenQuiz,
          ),
        ),
      ],
      const SizedBox(height: QsSpace.xl),
      AnimatedSize(
        duration: qsReduceMotion(context) ? Duration.zero : QsMotion.route,
        curve: QsMotion.easeEnter,
        child: _searchOpen
            ? Padding(
                padding: const EdgeInsets.only(top: QsSpace.md),
                child: QsSearchField(onChanged: _onQueryChanged),
              )
            : const SizedBox(width: double.infinity),
      ),
      const SizedBox(height: QsSpace.md),
      QsRise(
        index: 7,
        child: QsFilterChips(
          labels: _categories,
          selected: _category,
          onSelect: _onCategoryChanged,
        ),
      ),
      if (active) ...[
        const SizedBox(height: QsSpace.sm),
        Text(
          _searching
              ? 'بندوّر على السيرفر…'
              : (_searchError ??
                  'النتايج من كل الاختبارات المنشورة، مش من قايمتك.'),
          style: QsType.micro(t).copyWith(
            color: _searchError != null ? t.brick : t.inkSoft,
          ),
        ),
      ],
      const SizedBox(height: QsSpace.lg),
    ];
    final Widget? emptyState = !active && profile.createdQuizzes.isEmpty
        ? QsEmptyState(
            icon: Icons.menu_book_rounded,
            title: 'لسه مفيش اختبارات منشورة',
            body: 'ابدأ باختبار يدوي أو ولّد واحد من ملف، وهيظهر هنا على طول.',
            action: QsPrimaryButton(
                label: 'إنشاء اختبار',
                icon: Icons.add_rounded,
                expand: false,
                onPressed: widget.onCreateQuiz),
          )
        : quizzes.isEmpty && !_searching && _searchError == null
            ? const QsEmptyState(
                icon: Icons.search_off_rounded,
                title: 'مفيش نتائج للبحث ده',
                body: 'جرّب كلمة تانية أو اختار تصنيف مختلف.')
            : null;
    return RefreshIndicator(
      onRefresh: widget.onRefresh,
      color: t.accent,
      backgroundColor: t.paperRaised,
      // Lazy: only the header and the cards near the viewport build.
      // The eager ListView built every quiz card — QsRise controller,
      // pressables, cover decode — on the first frame, however far
      // below the fold it sat.
      child: ListView.builder(
        padding: EdgeInsets.fromLTRB(QsSpace.page, QsSpace.md, QsSpace.page, 0),
        itemCount: header.length + (emptyState != null ? 1 : quizzes.length),
        itemBuilder: (context, index) {
          if (index < header.length) return header[index];
          if (emptyState != null) return emptyState;
          final i = index - header.length;
          final quiz = quizzes[i];
          return QsRise(
            key: ValueKey('home-quiz-${quiz.id}'),
            index: i.clamp(0, 4),
            child: Padding(
              padding: const EdgeInsets.only(bottom: QsSpace.md),
              child: QsQuizCard(
                quiz: quiz,
                onOpen: widget.onOpenQuiz == null
                    ? null
                    : () => widget.onOpenQuiz!(quiz.id),
                onShowTakers: () => widget.onShowTakers(quiz),
              ),
            ),
          );
        },
      ),
    );
  }
}

/// The greeting hero: a stamped paper panel, brass-rimmed, the name rising
/// word by word in the display face. The petrol-to-coral gradient that used
/// to live here is retired with the rest of that palette.
class _GreetingCard extends StatelessWidget {
  const _GreetingCard({required this.profile, required this.onRefresh});

  final ProfileModel profile;
  final Future<void> Function() onRefresh;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    final greeting =
        profile.name.isEmpty ? 'أهلًا بك' : 'أهلًا ${profile.name}';
    // No card. The page is one sheet, the greeting is its first line, and
    // the thing he opens the app to do sits directly under it - a greeting
    // card was pushing «إنشاء اختبار» below the fold (Youssef,
    // 2026-12-27 06:39: the first screen reaches the goal directly).
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            QsAvatar(
              photoUrl: profile.photoUrl,
              frameAsset: QsFrames.assetFor(profile.activeFrameId),
              name: profile.name,
              radius: 22,
            ),
            const SizedBox(width: QsSpace.sm),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _MaskRiseWords(
                    text: greeting,
                    style: QsType.hero(t).copyWith(fontSize: 22),
                  ),
                  const SizedBox(height: 2),
                  Text('جاهز تكمل رحلتك؟',
                      style: QsType.small(t).copyWith(color: t.inkSoft)),
                ],
              ),
            ),
            _RefreshButton(onRefresh: onRefresh),
          ],
        ),
        const SizedBox(height: QsSpace.md),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            QsPill(
              label: profile.isFounder
                  ? 'حساب مؤسس'
                  : profile.isPremium
                      ? 'خطة الماسية'
                      : 'الخطة المجانية',
              icon: profile.isPremium || profile.isFounder
                  ? Icons.workspace_premium_rounded
                  : Icons.school_outlined,
              tone: QsPillTone.brass,
              filled: true,
            ),
            _CountUpPill(
              value: profile.xp,
              format: (v) => qsIsolate('$v XP'),
              icon: Icons.bolt_rounded,
            ),
            if (profile.completions.isEmpty)
              const QsPill(
                  label: 'الدقة —',
                  icon: Icons.speed_rounded,
                  tone: QsPillTone.neutral)
            else
              _CountUpPill(
                value: profile.accuracy,
                format: (v) => 'الدقة ${qsIsolate('$v%')}',
                icon: Icons.speed_rounded,
              ),
          ],
        ),
      ],
    );
  }
}

/// Whole words rising out of a mask, one after another. Arabic words are
/// never split per letter — joining would break — so the word is the atom.
/// Reduced motion shows the line whole, at once.
class _MaskRiseWords extends StatefulWidget {
  const _MaskRiseWords({required this.text, required this.style});

  final String text;
  final TextStyle style;

  @override
  State<_MaskRiseWords> createState() => _MaskRiseWordsState();
}

class _MaskRiseWordsState extends State<_MaskRiseWords>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 480),
  );

  @override
  void initState() {
    super.initState();
    _controller.forward();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final words = widget.text
        .split(RegExp(r'\s+'))
        .where((word) => word.isNotEmpty)
        .toList(growable: false);
    if (qsReduceMotion(context)) {
      return Text(widget.text,
          maxLines: 2, overflow: TextOverflow.ellipsis, style: widget.style);
    }
    return Semantics(
      label: widget.text,
      child: ExcludeSemantics(
        child: AnimatedBuilder(
          animation: _controller,
          builder: (context, _) => Wrap(
            spacing: 7,
            runSpacing: 2,
            children: [
              for (var i = 0; i < words.length; i++)
                ClipRect(child: _word(words[i], i, words.length)),
            ],
          ),
        ),
      ),
    );
  }

  Widget _word(String word, int index, int count) {
    final start = count <= 1 ? 0.0 : (index / count) * 0.45;
    // Interval applied by hand: a CurvedAnimation per word per frame
    // allocated (and leaked a listener) for the whole greeting.
    final t = Interval(start, (start + 0.55).clamp(0.0, 1.0),
            curve: QsMotion.easeEnter)
        .transform(_controller.value);
    return Opacity(
      opacity: t,
      child: Transform.translate(
        offset: Offset(0, 16 * (1 - t)),
        child: Text(word, style: widget.style),
      ),
    );
  }
}

/// A stat tile whose number rolls like the games' odometer. A decimal
/// (the rating) has no odometer columns, so it counts up as text.
/// The tile answers a touch (squash + ink wash) without being an action.
class _OdometerStat extends StatelessWidget {
  const _OdometerStat({
    required this.value,
    this.decimalValue,
    required this.label,
    required this.icon,
    this.flat = false,
  });

  final int? value;
  final double? decimalValue;
  final String label;
  final IconData icon;

  /// On a rule with its siblings, without a card of its own.
  final bool flat;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    return QsPressable(
      feedbackOnly: true,
      ripple: true,
      squashX: 1.008,
      squashY: 0.985,
      child: Container(
        padding: flat
            ? const EdgeInsets.symmetric(horizontal: 4)
            : const EdgeInsets.all(QsSpace.md),
        child: Row(
          children: [
            if (!flat) QsIconTile(icon: icon),
            if (!flat) const SizedBox(width: QsSpace.sm),
            Expanded(
              child: Column(
                crossAxisAlignment:
                    flat ? CrossAxisAlignment.center : CrossAxisAlignment.start,
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: flat
                        ? Alignment.center
                        : AlignmentDirectional.centerStart,
                    child: value != null
                        ? QsOdometer(
                            value: value!,
                            style: QsType.metric(t),
                            semanticsLabel: '$label ${value!}',
                          )
                        : decimalValue != null
                            ? _CountUpText(
                                value: decimalValue!,
                                format: (v) => qsIsolate(v.toStringAsFixed(1)),
                                style: QsType.metric(t),
                              )
                            : Text('—', maxLines: 1, style: QsType.metric(t)),
                  ),
                  const SizedBox(height: 2),
                  Text(label,
                      maxLines: 2,
                      textAlign: flat ? TextAlign.center : TextAlign.start,
                      overflow: TextOverflow.ellipsis,
                      style: QsType.micro(t)),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// A number that counts up to its value on entry (700ms, ease-out —
/// the text-animation counter timing), then rests. Reduced motion and
/// rebuilds with the same value show the final number at once; a new
/// value counts from where the old one rested.
class _CountUpText extends StatelessWidget {
  const _CountUpText({
    required this.value,
    required this.format,
    required this.style,
  });

  final double value;
  final String Function(double) format;
  final TextStyle style;

  @override
  Widget build(BuildContext context) {
    if (qsReduceMotion(context)) {
      return Text(format(value), maxLines: 1, style: style);
    }
    return TweenAnimationBuilder<double>(
      tween: Tween<double>(begin: 0, end: value),
      duration: const Duration(milliseconds: 700),
      curve: QsMotion.easeEnter,
      builder: (context, v, _) => Text(format(v), maxLines: 1, style: style),
    );
  }
}

/// An XP/accuracy pill whose number counts up with the stat tiles.
class _CountUpPill extends StatelessWidget {
  const _CountUpPill({
    required this.value,
    required this.format,
    required this.icon,
  });

  final int value;
  final String Function(int) format;
  final IconData icon;

  @override
  Widget build(BuildContext context) {
    if (qsReduceMotion(context)) {
      return QsPill(label: format(value), icon: icon, tone: QsPillTone.neutral);
    }
    return TweenAnimationBuilder<double>(
      tween: Tween<double>(begin: 0, end: value.toDouble()),
      duration: const Duration(milliseconds: 700),
      curve: QsMotion.easeEnter,
      builder: (context, v, _) => QsPill(
        label: format(v.round()),
        icon: icon,
        tone: QsPillTone.neutral,
      ),
    );
  }
}

/// The greeting's refresh: one full turn while the reload runs, so the
/// tap visibly did something even when the data comes back identical.
class _RefreshButton extends StatefulWidget {
  const _RefreshButton({required this.onRefresh});

  final Future<void> Function() onRefresh;

  @override
  State<_RefreshButton> createState() => _RefreshButtonState();
}

class _RefreshButtonState extends State<_RefreshButton>
    with SingleTickerProviderStateMixin {
  late final AnimationController _spin = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 650),
  );

  @override
  void dispose() {
    _spin.dispose();
    super.dispose();
  }

  void _tap() {
    if (!qsReduceMotion(context)) _spin.forward(from: 0);
    widget.onRefresh();
  }

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    return QsPressable(
      borderRadius: 999,
      minHitSize: 44,
      ripple: true,
      semanticLabel: 'تحديث البيانات',
      onTap: _tap,
      child: Container(
        width: 40,
        height: 40,
        decoration: BoxDecoration(
          color: t.paperDeep,
          shape: BoxShape.circle,
          border: Border.all(color: t.line),
        ),
        child: RotationTransition(
          turns: CurvedAnimation(parent: _spin, curve: QsMotion.easeEnter),
          child: Icon(Icons.refresh_rounded, size: 19, color: t.accent),
        ),
      ),
    );
  }
}

/// The continue rail: stamped tiles for the member's own quizzes, most
/// solved first, one tap back into the quiz.
class _ContinueRail extends StatelessWidget {
  const _ContinueRail({required this.quizzes, required this.onOpenQuiz});

  final List<QuizModel> quizzes;
  final ValueChanged<String>? onOpenQuiz;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    return SizedBox(
      height: 132,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        itemCount: quizzes.length,
        separatorBuilder: (_, __) => const SizedBox(width: QsSpace.sm),
        itemBuilder: (context, index) {
          final quiz = quizzes[index];
          return QsRise(
            index: index,
            child: SizedBox(
              width: 208,
              child: QsCard(
                padding: const EdgeInsets.all(QsSpace.md),
                onTap: onOpenQuiz == null ? null : () => onOpenQuiz!(quiz.id),
                semanticLabel: 'تابع ${quiz.title}',
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Icon(Icons.play_circle_outline_rounded,
                            size: 18, color: t.accent),
                        const SizedBox(width: 6),
                        Expanded(
                          child: Text(
                            quiz.category.isEmpty ? 'اختبار' : quiz.category,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: QsType.micro(t).copyWith(
                                color: t.accent, fontWeight: FontWeight.w800),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Expanded(
                      child: Text(quiz.title,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: QsType.cardTitle(t).copyWith(fontSize: 15)),
                    ),
                    Text(
                      '${qsIsolate('${quiz.totalPlays}')} مرة حل · '
                      '${qsIsolate('${quiz.questionsCount}')} سؤال',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: QsType.micro(t),
                    ),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}

/// Sheet listing who solved a quiz, on raised paper inside [QsSheet].
class QuizTakersSheet extends StatefulWidget {
  const QuizTakersSheet(
      {super.key, required this.repository, required this.quiz});

  final QuizSpaceRepository repository;
  final QuizModel quiz;

  @override
  State<QuizTakersSheet> createState() => _QuizTakersSheetState();
}

class _QuizTakersSheetState extends State<QuizTakersSheet> {
  /// Asked for once, when the sheet opens. Built inline in build() it fired a
  /// fresh request on every rebuild of the sheet.
  late final Future<List<TakerModel>> _takers =
      widget.repository.loadQuizTakers(widget.quiz.id);

  @override
  Widget build(BuildContext context) {
    final quiz = widget.quiz;
    final t = context.qs;
    return SizedBox(
      height: MediaQuery.sizeOf(context).height * 0.78,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(
            QsSpace.page, 10, QsSpace.page, QsSpace.page),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text('الأعضاء الذين حلوا الاختبار', style: QsType.title(t)),
            const SizedBox(height: 4),
            Text(quiz.title,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: QsType.small(t)),
            const SizedBox(height: QsSpace.lg),
            Expanded(
              child: FutureBuilder<List<TakerModel>>(
                future: _takers,
                builder: (context, snapshot) {
                  if (snapshot.connectionState == ConnectionState.waiting) {
                    return const QsCatalogSkeleton(
                        cards: 2, label: 'بنجيب القائمة…');
                  }
                  if (snapshot.hasError) {
                    return const QsEmptyState(
                        icon: Icons.cloud_off_rounded,
                        title: 'تعذر تحميل القائمة',
                        body: 'حاول مرة أخرى بعد لحظة.');
                  }
                  final takers = snapshot.data ?? const <TakerModel>[];
                  if (takers.isEmpty) {
                    return const QsEmptyState(
                        icon: Icons.groups_outlined,
                        title: 'لم يحل أحد هذا الاختبار بعد',
                        body: 'شارك الاختبار عشان تبدأ تشوف النتايج هنا.');
                  }
                  return ListView.separated(
                    itemCount: takers.length,
                    separatorBuilder: (_, __) =>
                        const SizedBox(height: QsSpace.sm),
                    itemBuilder: (context, index) =>
                        _TakerTile(taker: takers[index]),
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _TakerTile extends StatelessWidget {
  const _TakerTile({required this.taker});

  final TakerModel taker;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    final percentage = qsPercent(taker.score, taker.totalQuestions);
    return Container(
      padding: const EdgeInsets.all(QsSpace.md),
      decoration: BoxDecoration(
          color: t.paperDeep,
          borderRadius: BorderRadius.circular(QsRadius.tile),
          border: Border.all(color: t.line)),
      child: Row(
        children: [
          QsAvatar(radius: 18, fallback: Icons.person_outline_rounded),
          const SizedBox(width: QsSpace.sm),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(taker.name.isEmpty ? 'عضو بدون اسم' : taker.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: QsType.cardTitle(t).copyWith(fontSize: 14.5)),
                Text('${qsIsolate('${taker.attemptsCount}')} محاولة',
                    style: QsType.micro(t)),
              ],
            ),
          ),
          QsPill(
            label: qsIsolate('$percentage%'),
            tone: percentage >= 80 ? QsPillTone.brass : QsPillTone.neutral,
            filled: percentage >= 80,
          ),
        ],
      ),
    );
  }
}
