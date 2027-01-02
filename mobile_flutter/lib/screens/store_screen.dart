// «متجر الإطارات والباقات» — the store as a complete loop on the
// paper/ink/brass sheet (Phase 3, Slice D): balances together up top, the
// stars exchange shelf, a searchable catalog by category, a frame previewed
// on the member's own avatar, an origin-aware confirm sheet before any
// purchase, and equip/unequip for owned frames. Prices, balances, plan
// checks and ownership stay the server's (`store_items`,
// `store_purchase_item`, the Slice C equip door); this screen only shows
// what the server said and asks before it spends. Cash points bundles
// order in-app through the same reward_store_orders flow the web uses
// (transfer + reference/receipt + admin review), and plan-gated rows the
// member's plan does not cover route to billing instead of a web punt.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../data/photo_cache.dart';
import '../data/quizspace_repository.dart';
import '../design/qs_frames.dart';
import '../design/qs_motion.dart';
import '../design/qs_tokens.dart';
import '../design/qs_widgets.dart';
import '../models/billing_models.dart';
import '../models/profile_models.dart';
import '../models/reward_models.dart';
import '../services/receipt_picker.dart';
import '../widgets/billing_widgets.dart';
import 'arcade_screen.dart';
import 'billing_screen.dart';

/// Catalog categories, from `StoreItem.type` exactly as the site stores it.
/// A type the app does not know lands in «أخرى» and stays visible — a row
/// the site published is never hidden because its type is new.
const _categoryLabels = <String, String>{
  'all': 'الكل',
  'frame': 'إطارات',
  'points_bundle': 'باقات نقاط',
  'cosmetic': 'تجميلي',
  'other': 'أخرى',
};

String _categoryOf(StoreItem item) =>
    _categoryLabels.containsKey(item.type) && item.type != 'all'
        ? item.type
        : 'other';

/// A row the server published with no name at all still gets an honest
/// label — a blank card with a buy button is a trap, not a product.
@visibleForTesting
String storeDisplayName(StoreItem item) {
  final name =
      item.nameAr.trim().isNotEmpty ? item.nameAr.trim() : item.name.trim();
  return name.isEmpty ? 'عنصر في المتجر' : name;
}

String _displayName(StoreItem item) => storeDisplayName(item);

/// A cash bundle may open the transfer sheet only with a finite,
/// positive, sane pounds price. NaN/Infinity/absurd figures are a
/// malformed catalog row: quoting a transfer against them (or calling
/// the row free) would send the member to pay a price nobody recorded.
/// The ceiling is far above any real points bundle a wallet transfer
/// could carry.
@visibleForTesting
bool storeCashOrderable(StoreItem item) =>
    item.type == 'points_bundle' &&
    item.priceEgp.isFinite &&
    item.priceEgp > 0 &&
    item.priceEgp <= 10000000;

/// True when the row carries a price this screen can honestly quote
/// and charge: coins, points, pounds, or a genuinely free row. An
/// unknown price (e.g. a NaN pounds figure) is none of those and must
/// never read «مجانًا» or reach the buy sheet.
@visibleForTesting
bool storePriceKnown(StoreItem item) =>
    item.free || item.pricedInCoins || item.pricedInPoints || item.pricedInCash;

/// Duplicate or id-less cash orders, filtered: the same order twice in
/// «طلباتي النقدية» reads as two transfers, and an id-less row cannot
/// be reconciled against the next page, so it cannot stay either.
@visibleForTesting
List<StoreCashOrder> dedupeStoreOrders(Iterable<StoreCashOrder> orders) {
  final seen = <String>{};
  return orders
      .where((order) => order.id.trim().isNotEmpty && seen.add(order.id))
      .toList(growable: false);
}

/// A server refusal in Arabic the member can act on. English codes and
/// messages (`purchase_failed`, `Not enough coins`, …) are mapped by
/// meaning, case-insensitively — insufficient balance is said plainly,
/// never dressed as a generic failure, and a raw code is never shown.
/// An already-Arabic server message passes through untouched.
final _arabicScript = RegExp(r'[\u0600-\u06FF]');

/// A balance/count figure as it may be shown: server answers folded
/// into the screen directly (purchase/exchange results) bypass the
/// model parser's clamping, so a negative figure must never render.
@visibleForTesting
int storeSafeCount(int? value) => value == null || value < 0 ? 0 : value;

@visibleForTesting
String storeFailureLabel(String message, String fallback) {
  final text = message.trim();
  if (text.isNotEmpty && _arabicScript.hasMatch(text)) {
    return text;
  }
  final lower = text.toLowerCase();
  if (lower.contains('not enough') ||
      lower.contains('insufficient') ||
      lower.contains('not_enough')) {
    return 'رصيدك مش مكفّي للشراء ده. العب واكسب أكتر وبعدين جرّب تاني.';
  }
  if (lower.contains('already owned') ||
      lower.contains('already purchased') ||
      lower.contains('already_owned')) {
    return 'العنصر ده بقى مملوك عندك فعلًا، حدّث الرف وهتلاقيه في مخزونك.';
  }
  if (lower.contains('higher membership plan') ||
      lower.contains('plan_required')) {
    return 'العنصر ده محتاج باقة أعلى. شوف الباقات في قسم الاشتراكات.';
  }
  if (lower.contains('payment order')) {
    return 'العنصر ده بيتدفع تحويل وبعدها مراجعة من الإدارة.';
  }
  if (lower.contains('not available') ||
      lower.contains('inactive') ||
      lower.contains('not_found') ||
      lower.contains('not found')) {
    return 'العنصر ده مش متاح دلوقتي. حدّث الرف وشوف اللي موجود.';
  }
  return fallback;
}

String _displayDescription(StoreItem item) =>
    item.descriptionAr.trim().isNotEmpty
        ? item.descriptionAr.trim()
        : item.description.trim();

String _egpLabel(double priceEgp) {
  if (!priceEgp.isFinite || priceEgp < 0) return 'السعر لسه هيتحدد';
  final value = priceEgp == priceEgp.roundToDouble()
      ? priceEgp.toStringAsFixed(0)
      : priceEgp.toStringAsFixed(2);
  return '$value جنيه';
}

@visibleForTesting
String storePriceLabel(StoreItem item) {
  // A points bundle is ordered by transfer: quote the pounds the sheet
  // will ask for, even when a coins price is recorded beside it. With
  // no pounds price recorded there is nothing honest to quote as free.
  if (_isCashRow(item)) {
    if (storeCashOrderable(item)) return _egpLabel(item.priceEgp);
    if (item.pricedInCoins) return '${item.priceCoins} عملة';
    if (item.pricedInPoints) return '${item.pricePoints} نقطة';
    return 'السعر لسه هيتحدد';
  }
  if (item.pricedInCoins) return '${item.priceCoins} عملة';
  if (item.pricedInPoints) return '${item.pricePoints} نقطة';
  if (item.pricedInCash) return _egpLabel(item.priceEgp);
  // «مجانًا» only for a genuinely free row; an unknown price says so.
  return item.free ? 'مجانًا' : 'السعر لسه هيتحدد';
}

String _priceLabel(StoreItem item) => storePriceLabel(item);

IconData _priceIcon(StoreItem item) {
  if (storeCashOrderable(item)) return Icons.payments_rounded;
  if (item.pricedInCoins) return Icons.toll_rounded;
  if (item.pricedInPoints) return Icons.bolt_rounded;
  if (item.pricedInCash) return Icons.payments_rounded;
  return Icons.redeem_rounded;
}

/// Loose plan rank mirroring the database's reward_plan_rank exactly:
/// substring match (diamond/الماس, gold/ذهبي, silver/فضي), else 1.
/// Used for the member's own labels, where an unrecognised label is
/// the legacy-premium case membership_rank lifts to Gold.
int _planRank(String? plan) {
  final value = (plan ?? '').trim().toLowerCase();
  if (value.contains('diamond') || value.contains('الماس')) return 4;
  if (value.contains('gold') || value.contains('ذهبي')) return 3;
  if (value.contains('silver') || value.contains('فضي')) return 2;
  return 1;
}

/// Rank an item's min_plan demands — fail-closed, unlike [_planRank]:
/// a non-empty label nobody recognises (a new tier, a typo in the
/// catalog row) must gate the row, never read as free and let a cash
/// transfer through against a plan the server will refuse. Empty and
/// the free labels are the only rank-1 answers.
int _requiredRank(String? plan) {
  final value = (plan ?? '').trim().toLowerCase();
  if (value.isEmpty ||
      value == 'free' ||
      value.contains('مجاني') ||
      value.contains('البداية')) {
    return 1;
  }
  final rank = _planRank(value);
  return rank > 1 ? rank : 99;
}

/// The member's rank, mirroring the database's membership_rank: an
/// inactive (lapsed/free) membership is rank 1 whatever its label; a
/// live trial counts as Gold; a live premium row with no recognisable
/// plan label keeps legacy Gold behaviour; otherwise the better of
/// plan id and plan name. Silver stays Silver.
int _memberRankOf(MembershipStatus? membership) {
  if (membership == null || !membership.isActiveNow) return 1;
  final planId = (membership.planId ?? '').trim().toLowerCase();
  final planName = (membership.planName ?? '').trim().toLowerCase();
  if (planId.startsWith('trial_') ||
      planName.contains('trial') ||
      planName.contains('تجريب')) {
    return 3;
  }
  final rank = _planRank(planId) > _planRank(planName)
      ? _planRank(planId)
      : _planRank(planName);
  return rank <= 1 ? 3 : rank;
}

String _planLabel(String plan) {
  final value = plan.trim();
  final rank = _requiredRank(value);
  return switch (rank) {
    4 => 'الماسية',
    3 => 'الذهبية',
    2 => 'الفضية',
    _ => value,
  };
}

/// True when a submit's answer is unknown (ambiguous timeout or a
/// transient server stumble): the order may already be stored under
/// its idempotency key, so the key — and the form it was sent with —
/// must stay locked until a definitive answer lands.
bool _submitAnswerUnknown(Object error) =>
    (error is OfflineNetworkException && error.ambiguous) ||
    (error is MobileSessionException && error.transient);

/// True when the server definitively refused (or the request never
/// left): nothing was stored under the idempotency key, so the key
/// must rotate — replaying it could replay the stored refusal forever
/// even after the member tops up or upgrades. Any other error type is
/// treated as unknown and keeps its key.
bool _submitAnswerDefinitive(Object error) =>
    error is MobileSessionException && !_submitAnswerUnknown(error);

/// A cash row: a points bundle, the only type the server's cash-order
/// flow accepts. A non-bundle item priced in pounds must never reach
/// the transfer sheet — the order would be refused after the member
/// already transferred the money — so it takes the web door instead.
bool _isCashRow(StoreItem item) => item.type == 'points_bundle';

/// Why a row takes a different door, said out loud next to it — a cash
/// order sheet, the web store, a not-yet-open coins purchase, or
/// billing for a plan the member does not hold yet.
String? _doorReason(StoreItem item, int memberRank) {
  // The plan gate stands above every door, cash included: a gated
  // bundle must route to billing before any transfer is quoted, or
  // the member pays against an order the server refuses.
  if (_requiredRank(item.minPlan) > memberRank) {
    return 'متاح لباقة ${_planLabel(item.minPlan)}. شوف الباقات واشترك من التطبيق.';
  }
  if (_isCashRow(item)) {
    if (!storeCashOrderable(item)) {
      return 'الباقة دي لسه مالهاش سعر بالجنيه متسجل، فطلب التحويل مش متاح دلوقتي.';
    }
    return 'بيتدفع تحويل وبعدها مراجعة من الإدارة، والنقاط بتتضاف بعد القبول.';
  }
  if (item.pricedInCash) {
    return 'العنصر ده سعره بالجنيه، وشراؤه بيكمل من متجر الموقع مش من التطبيق.';
  }
  return null;
}

/// The web store, for a pounds-priced item the app cannot order.
bool _openingWebStore = false;

Future<void> _openWebStore(BuildContext context) async {
  // A double-tap must not launch two browser tabs for one row.
  if (_openingWebStore) return;
  _openingWebStore = true;
  var opened = false;
  try {
    opened = await launchUrl(Uri.parse('https://quiz-space.live/#/store'),
        mode: LaunchMode.externalApplication);
  } catch (_) {
    opened = false;
  } finally {
    _openingWebStore = false;
  }
  if (!context.mounted || opened) return;
  ScaffoldMessenger.of(context).showSnackBar(
    const SnackBar(
      content: Text(
          'مقدرناش نفتح الموقع. افتح quiz-space.live من المتصفح وادخل المتجر.'),
    ),
  );
}

/// A server refusal in Arabic the member can act on. The edge function
/// sometimes answers with an English code (`purchase_failed`); that code is
/// never shown raw.
String _arabicError(Object error, String fallback) {
  // A timeout may mean the server already took the stars/coins: saying
  // "try again" invites a double spend, so name the ambiguity.
  if (error is OfflineNetworkException && error.ambiguous) {
    return 'الرد اتأخر وممكن تكون العملية اتسجلت فعلًا. حدّث رصيدك الأول قبل ما تحاول تاني.';
  }
  if (error is MobileSessionException) {
    return storeFailureLabel(error.message, fallback);
  }
  return fallback;
}

class StoreScreen extends StatefulWidget {
  const StoreScreen({super.key, required this.repository, this.onOpenGames});

  final QuizSpaceRepository repository;

  /// Opens the games lobby for the insufficient-balance sheet. When the
  /// shell does not hand one over, the store pushes the lobby itself.
  final VoidCallback? onOpenGames;

  @override
  State<StoreScreen> createState() => _StoreScreenState();
}

class _StoreScreenState extends State<StoreScreen> {
  RewardBalance? _balance;
  List<StoreItem>? _items;
  ProfileModel? _profile;
  bool _loadingBalance = true;
  bool _loadingItems = true;

  /// Only the newest balance/shelf read may write the screen: a slow
  /// read started before a purchase or exchange must not land after it
  /// and resurrect the old balance or the un-owned shelf.
  int _balanceGeneration = 0;
  int _itemsGeneration = 0;
  String? _balanceError;
  String? _itemsError;
  bool _exchangeBusy = false;
  int? _exchangeAmount;
  String? _exchangeNote;
  bool _exchangeNoteIsError = false;
  String? _note;
  bool _noteIsError = false;

  /// Per-item busy (buy / equip / unequip): one row working never freezes
  /// the rest of the shelf.
  final Set<String> _busyItems = <String>{};

  /// One idempotency key per purchase/exchange intent, kept across an
  /// ambiguous failure and rotated only on a definitive answer, so a
  /// retry replays the same intent instead of spending twice.
  final Map<String, String> _purchaseRequestIds = {};
  String? _exchangeRequestId;
  int? _exchangeRequestAmount;

  /// Locked after an ambiguous exchange failure: the stars may already
  /// be converted under [_exchangeRequestId], so a different amount
  /// (which would mint a fresh key) is refused until the same amount
  /// retries to a definitive answer.
  bool _exchangeKeyLocked = false;

  /// Cash-order drafts live in the parent, keyed by item: closing the
  /// sheet after an ambiguous submit must not lose the idempotency
  /// key (or the locked form) and let a reopen mint a second order.
  final Map<String, _CashOrderDraft> _cashDrafts = {};

  /// Cash-order state: destinations + membership from the billing
  /// catalog read, and the member's own orders. All fail-soft — the
  /// shelf never waits on them.
  PaymentDestinations _storeDestinations = const PaymentDestinations();
  int _memberRank = 1;

  /// Only the newest profile / cash-catalog / orders read may write:
  /// a slow read started before an equip, a plan change or an account
  /// switch must not resurrect the old frame, rank or order list.
  int _profileGeneration = 0;
  int _cashGeneration = 0;
  int _ordersGeneration = 0;
  List<StoreCashOrder> _orders = const [];
  bool _ordersHasMore = false;
  bool _loadingMoreOrders = false;

  /// Which load-more call owns [_loadingMoreOrders]: a page that lands
  /// after a refresh/account switch must not clear the busy mark of a
  /// newer page fetch and invite a duplicate request.
  int _ordersPageToken = 0;

  /// Raw rows the server has handed over for «طلباتي النقدية», before
  /// dedupe: the next page's offset must count what the server sent,
  /// or a page of duplicates re-fetches itself forever.
  int _ordersFetched = 0;
  String? _ordersError;
  bool _cashLoadedOnce = false;

  /// Bumped on an account switch under a surviving screen. A purchase,
  /// exchange or equip started for the old account must not write its
  /// balance, frame or busy marks onto the new account's screen when
  /// it lands — and its finally must not clear the new account's
  /// in-flight busy mark and invite a double submit.
  int _accountEpoch = 0;

  /// One sheet / one pushed route at a time: a double-tap on a row
  /// must not stack two confirm sheets (the second quoting a stale
  /// balance after the first spends) or two billing pages.
  bool _sheetOpen = false;
  bool _routeOpen = false;
  DateTime? _lastGamesTap;

  String _category = 'all';
  String _query = '';
  final TextEditingController _searchController = TextEditingController();
  final ScrollController _scrollController = ScrollController();
  final GlobalKey _exchangeKey = GlobalKey();

  @override
  void initState() {
    super.initState();
    _loadBalance();
    _loadItems();
    _loadProfile();
    _loadCashState();
  }

  @override
  void dispose() {
    _searchController.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  /// Balances, shelf and profile each stand alone: a shelf that fails must
  /// not take the balances down with it, and the reverse holds too.
  Future<void> _loadBalance() async {
    if (!mounted) return;
    final generation = ++_balanceGeneration;
    setState(() {
      _loadingBalance = true;
      _balanceError = null;
    });
    try {
      final balance = await widget.repository.loadRewardBalance();
      if (!mounted || generation != _balanceGeneration) return;
      setState(() {
        // A balance read that carries no points never erases a points
        // number a purchase answer already gave us.
        _balance = balance.points == null && _balance?.points != null
            ? balance.copyWith(points: _balance!.points)
            : balance;
        _loadingBalance = false;
      });
    } catch (error) {
      if (!mounted || generation != _balanceGeneration) return;
      setState(() {
        _balanceError =
            _arabicError(error, 'تعذر تحميل رصيدك دلوقتي. جرّب تاني بعد شوية.');
        _loadingBalance = false;
      });
    }
  }

  Future<void> _loadItems() async {
    if (!mounted) return;
    final generation = ++_itemsGeneration;
    setState(() {
      _loadingItems = true;
      _itemsError = null;
    });
    try {
      final rawItems = await widget.repository.loadStoreItems();
      if (!mounted || generation != _itemsGeneration) return;
      // Duplicate or id-less rows would share busy marks, purchase
      // keys and list keys; the first row per id wins.
      final seenIds = <String>{};
      final items = rawItems
          .where((item) => item.id.isNotEmpty && seenIds.add(item.id))
          .toList(growable: false);
      setState(() {
        _items = items;
        _loadingItems = false;
        // A category the refreshed shelf no longer carries (e.g.
        // «أخرى» emptied) must not leave a -1 segment selection.
        if (!_categories.contains(_category)) _category = 'all';
      });
    } catch (error) {
      if (!mounted || generation != _itemsGeneration) return;
      setState(() {
        _itemsError = _arabicError(
            error, 'تعذر تحميل رف المتجر دلوقتي. جرّب تاني بعد شوية.');
        _loadingItems = false;
      });
    }
  }

  /// The member's own photo and equipped frame, for previews and the
  /// «مجهّز» mark. The device cache answers at once; a fresh read follows.
  /// Either failing leaves the initials preview — never a blocked store.
  Future<void> _loadProfile() async {
    if (!mounted) return;
    final generation = ++_profileGeneration;
    void apply(ProfileModel? profile) {
      if (!mounted || generation != _profileGeneration || profile == null) {
        return;
      }
      final previousId = _profile?.id ?? '';
      if (previousId.isNotEmpty &&
          profile.id.isNotEmpty &&
          profile.id != previousId) {
        // Account switch under a surviving screen: nothing of the old
        // account — balance, shelf, orders, rank, idempotency keys or
        // cash drafts — may be shown or replayed for the new one.
        _balanceGeneration++;
        _itemsGeneration++;
        _cashGeneration++;
        _ordersGeneration++;
        _accountEpoch++;
        _sheetOpen = false;
        setState(() {
          _profile = profile;
          _balance = null;
          _items = null;
          _balanceError = null;
          _itemsError = null;
          _orders = const [];
          _ordersHasMore = false;
          _ordersFetched = 0;
          _ordersError = null;
          _loadingMoreOrders = false;
          _ordersPageToken++;
          _cashLoadedOnce = false;
          _category = 'all';
          _query = '';
          _searchController.clear();
          _memberRank = 1;
          _storeDestinations = const PaymentDestinations();
          _busyItems.clear();
          _purchaseRequestIds.clear();
          _cashDrafts.clear();
          _exchangeRequestId = null;
          _exchangeRequestAmount = null;
          _exchangeKeyLocked = false;
          _exchangeBusy = false;
          _note = null;
          _exchangeNote = null;
        });
        unawaited(_loadBalance());
        unawaited(_loadItems());
        unawaited(_loadCashState(forceRefresh: true));
        return;
      }
      setState(() => _profile = profile);
    }

    try {
      apply(await widget.repository.cachedOwnProfile());
    } catch (_) {
      // Fail soft: the preview falls back to initials.
    }
    try {
      apply(await widget.repository.loadOwnProfile());
    } catch (_) {
      // Fail soft: the cached profile (if any) stays on screen.
    }
  }

  /// Destinations, plan rank and own cash orders. Each read fails soft:
  /// no destinations means the cash sheet words the web door, no orders
  /// means no history section.
  Future<void> _loadCashState({bool forceRefresh = false}) async {
    if (!mounted) return;
    final cashGeneration = ++_cashGeneration;
    final ordersGeneration = ++_ordersGeneration;
    // Catalog and own orders are independent; neither waits for the
    // other, and each still fails soft on its own.
    Future<void> catalog() async {
      try {
        final result = await widget.repository
            .loadBillingCatalog(forceRefresh: forceRefresh);
        if (!mounted || cashGeneration != _cashGeneration) return;
        setState(() {
          _storeDestinations = result.storePaymentMethods;
          final membership = result.membership;
          _memberRank = _memberRankOf(membership);
          _cashLoadedOnce = true;
        });
      } catch (_) {
        // The cash sheet offers the web door without destinations. A
        // refresh that fails after a good read keeps the old rank and
        // destinations — say they are the last known copy, not fresh.
        if (mounted && cashGeneration == _cashGeneration && _cashLoadedOnce) {
          setState(() {
            _note =
                'تعذر تحديث بيانات الدفع وباقتك، اللي شايفه آخر نسخة معروفة.';
            _noteIsError = true;
          });
        }
      }
    }

    Future<void> orders() async {
      try {
        final result = await widget.repository.loadMyStoreOrders();
        if (mounted && ordersGeneration == _ordersGeneration) {
          setState(() {
            _orders = dedupeStoreOrders(result);
            _ordersFetched = result.length;
            _ordersHasMore = result.length >= 20;
            _ordersError = null;
          });
        }
      } catch (_) {
        // No history section rather than a wrong one; a failed refresh
        // over a loaded list says the list may be stale.
        if (mounted &&
            ordersGeneration == _ordersGeneration &&
            _orders.isNotEmpty) {
          setState(() =>
              _ordersError = 'تعذر تحديث طلباتك، اللي شايفه آخر نسخة معروفة.');
        }
      }
    }

    await Future.wait([catalog(), orders()]);
  }

  Future<void> _loadMoreOrders() async {
    if (_loadingMoreOrders) return;
    final generation = _ordersGeneration;
    final token = ++_ordersPageToken;
    setState(() {
      _loadingMoreOrders = true;
      _ordersError = null;
    });
    try {
      final page =
          await widget.repository.loadMyStoreOrders(offset: _ordersFetched);
      if (!mounted) return;
      if (generation != _ordersGeneration) {
        // The list was refreshed (or the account switched) while this
        // page was in flight; appending it would resurrect old rows.
        // Only clear the busy mark if no newer page fetch owns it.
        if (token == _ordersPageToken) {
          setState(() => _loadingMoreOrders = false);
        }
        return;
      }
      setState(() {
        _orders = dedupeStoreOrders([..._orders, ...page]);
        _ordersFetched += page.length;
        _ordersHasMore = page.length >= 20;
        _loadingMoreOrders = false;
      });
    } catch (_) {
      if (mounted &&
          generation == _ordersGeneration &&
          token == _ordersPageToken) {
        setState(() {
          _loadingMoreOrders = false;
          _ordersError = 'تعذر تحميل طلبات أكتر دلوقتي. جرّب تاني بعد شوية.';
        });
      }
    }
  }

  Future<void> _reloadAll() async {
    // Pull-to-refresh reads the catalog live: destinations and the
    // member's plan rank must not answer from the short memory copy.
    await Future.wait([
      _loadBalance(),
      _loadItems(),
      _loadProfile(),
      _loadCashState(forceRefresh: true),
    ]);
  }

  void _openBilling() {
    if (_routeOpen) return;
    _routeOpen = true;
    Navigator.of(context)
        .push(QsRoute(
          builder: (_) => Scaffold(
            body: SafeArea(child: BillingScreen(repository: widget.repository)),
          ),
        ))
        .whenComplete(() => _routeOpen = false);
  }

  void _openCashOrder(StoreItem item) {
    if (_sheetOpen) return;
    // Only a points bundle with a recorded pounds price may open the
    // transfer sheet; anything else would quote a price the server
    // order flow will not honour.
    if (!storeCashOrderable(item)) return;
    // Same gate as the row action, re-checked at the door itself: a
    // stale row must never open a transfer sheet the plan refuses.
    if (_requiredRank(item.minPlan) > _memberRank) {
      _openBilling();
      return;
    }
    final epoch = _accountEpoch;
    final draft = _cashDrafts.putIfAbsent(item.id, _CashOrderDraft.new);
    _sheetOpen = true;
    QsSheet.show<void>(
      context,
      builder: (_) => _CashOrderSheet(
        item: item,
        draft: draft,
        // Only this draft may be retired: a same-item draft the new
        // account started after a switch is not this order's to clear.
        onSuccess: () {
          if (identical(_cashDrafts[item.id], draft)) {
            _cashDrafts.remove(item.id);
          }
        },
        destinations: _storeDestinations,
        onSubmit: ({
          required method,
          reference,
          receiptBase64,
          required clientRequestId,
        }) {
          // The account changed under the open sheet: this transfer
          // was quoted for the old account, so it must not land as an
          // order on the new one.
          if (epoch != _accountEpoch) {
            throw const MobileSessionException(
                'الحساب اتغيّر وانت فاتح الطلب، فالطلب ما اتبعتش. اقفل وافتح الطلب من حسابك الحالي.');
          }
          return widget.repository.createStoreCashOrder(
            itemId: item.id,
            paymentMethod: method,
            paymentReference: reference,
            receiptBase64: receiptBase64,
            clientRequestId: clientRequestId,
          );
        },
        onDone: _loadCashState,
      ),
    ).whenComplete(() => _sheetOpen = false);
  }

  Future<void> _exchange(int amount) async {
    if (_exchangeBusy || amount < 1) return;
    if (_exchangeKeyLocked && amount != _exchangeRequestAmount) {
      setState(() {
        _exchangeNote =
            'الرد اللي فات ما وصلش وممكن تكون النجوم اتحوّلت فعلًا. حوّل نفس العدد تاني عشان نتأكد، وبعدها اختار عدد تاني.';
        _exchangeNoteIsError = true;
      });
      return;
    }
    final epoch = _accountEpoch;
    setState(() {
      _exchangeBusy = true;
      _exchangeAmount = amount;
      _exchangeNote = null;
      _exchangeNoteIsError = false;
    });
    try {
      if (_exchangeRequestId == null || _exchangeRequestAmount != amount) {
        _exchangeRequestId = newQuizAttemptKey();
        _exchangeRequestAmount = amount;
      }
      final result = await widget.repository
          .exchangeStarsForCoins(amount, clientRequestId: _exchangeRequestId);
      if (epoch != _accountEpoch) return;
      _exchangeRequestId = null;
      _exchangeRequestAmount = null;
      _exchangeKeyLocked = false;
      if (!mounted) return;
      _balanceGeneration++;
      setState(() {
        _balance = RewardBalance(
          stars: storeSafeCount(result.starsLeft),
          coins: storeSafeCount(result.totalCoins),
          points: _balance?.points,
        );
        _exchangeNote =
            'اتحوّلت لـ${storeSafeCount(result.coinsAwarded)} عملة.';
      });
    } catch (error) {
      if (epoch != _accountEpoch) return;
      // Unknown answer: lock key+amount. Definitive refusal: rotate,
      // so a retry is a fresh intent, not a replayed refusal.
      if (_submitAnswerDefinitive(error)) {
        _exchangeRequestId = null;
        _exchangeRequestAmount = null;
        _exchangeKeyLocked = false;
      } else {
        _exchangeKeyLocked = true;
      }
      if (!mounted) return;
      setState(() {
        _exchangeNote =
            _arabicError(error, 'التحويل مش متاح دلوقتي، جرّب تاني بعد شوية.');
        _exchangeNoteIsError = true;
      });
    } finally {
      // Only this account's exchange may clear the busy mark; after a
      // switch the mark belongs to the new account's exchange.
      if (mounted && epoch == _accountEpoch) {
        setState(() {
          _exchangeBusy = false;
          _exchangeAmount = null;
        });
      }
    }
  }

  /// The server purchase, unchanged. The confirm sheet owns the asking;
  /// this owns the per-item busy mark, the balance fold-in and the shelf
  /// re-read, so the row the member returns to already says «مملوك».
  Future<StorePurchase> _purchase(StoreItem item) async {
    if (_busyItems.contains(item.id)) {
      return const StorePurchase(
          ok: false,
          message: 'الشراء ده شغال دلوقتي، استنى لحظة.',
          coins: null,
          points: null);
    }
    final epoch = _accountEpoch;
    setState(() => _busyItems.add(item.id));
    try {
      final purchase = await widget.repository.purchaseStoreItem(item.id,
          clientRequestId:
              _purchaseRequestIds.putIfAbsent(item.id, newQuizAttemptKey));
      if (epoch != _accountEpoch) return purchase;
      _purchaseRequestIds.remove(item.id);
      if (!mounted) return purchase;
      _balanceGeneration++;
      _itemsGeneration++;
      if (purchase.ok && _balance != null) {
        setState(() {
          _balance = _balance!.copyWith(
            coins:
                purchase.coins == null ? null : storeSafeCount(purchase.coins),
            points: purchase.points == null
                ? null
                : storeSafeCount(purchase.points),
          );
        });
      }
      await Future.wait([_loadBalance(), _loadItems()]);
      return purchase;
    } catch (error) {
      if (epoch == _accountEpoch && _submitAnswerDefinitive(error)) {
        _purchaseRequestIds.remove(item.id);
      }
      rethrow;
    } finally {
      if (mounted && epoch == _accountEpoch) {
        setState(() => _busyItems.remove(item.id));
      }
    }
  }

  /// Row equip: [_equip] already wrote the Arabic note, so its rethrow
  /// (meant for the buy sheet) must not escape as an unhandled error.
  void _equipFromShelf(StoreItem item) {
    unawaited(_equip(item).then((_) {}, onError: (_) {}));
  }

  Future<String> _equip(StoreItem item) async {
    if (_busyItems.contains(item.id)) return item.id;
    final epoch = _accountEpoch;
    setState(() => _busyItems.add(item.id));
    try {
      final frameId = await widget.repository.equipFrame(item.id);
      if (epoch != _accountEpoch) return frameId;
      if (mounted) {
        setState(() {
          _profile = _profile?.copyWith(activeFrameId: frameId);
          _note = 'اتجهّز إطار «${_displayName(item)}» على صورتك.';
          _noteIsError = false;
        });
      }
      return frameId;
    } catch (error) {
      if (mounted && epoch == _accountEpoch) {
        setState(() {
          _note = _arabicError(
              error, 'تعذر تجهيز الإطار دلوقتي. جرّب تاني بعد شوية.');
          _noteIsError = true;
        });
      }
      rethrow;
    } finally {
      if (mounted && epoch == _accountEpoch) {
        setState(() => _busyItems.remove(item.id));
      }
    }
  }

  Future<void> _unequip(StoreItem item) async {
    if (_busyItems.contains(item.id)) return;
    final epoch = _accountEpoch;
    setState(() => _busyItems.add(item.id));
    try {
      await widget.repository.unequipFrame();
      if (!mounted || epoch != _accountEpoch) return;
      setState(() {
        _profile = _profile?.copyWith(activeFrameId: '');
        _note = 'اتشال الإطار من على صورتك.';
        _noteIsError = false;
      });
    } catch (error) {
      if (!mounted || epoch != _accountEpoch) return;
      setState(() {
        _note =
            _arabicError(error, 'تعذر شيل الإطار دلوقتي. جرّب تاني بعد شوية.');
        _noteIsError = true;
      });
    } finally {
      if (mounted && epoch == _accountEpoch) {
        setState(() => _busyItems.remove(item.id));
      }
    }
  }

  void _openGames() {
    final callback = widget.onOpenGames;
    if (callback != null) {
      // The shell owns the destination, so debounce the double-tap
      // instead of holding a route future we do not have.
      final now = DateTime.now();
      if (_lastGamesTap != null &&
          now.difference(_lastGamesTap!) < const Duration(milliseconds: 800)) {
        return;
      }
      _lastGamesTap = now;
      callback();
      return;
    }
    if (_routeOpen) return;
    _routeOpen = true;
    Navigator.of(context)
        .push(QsRoute(
          builder: (_) => Scaffold(
            appBar: AppBar(title: const Text('المكافآت والألعاب')),
            body: ArcadeScreen(repository: widget.repository),
          ),
        ))
        .whenComplete(() => _routeOpen = false);
  }

  void _scrollToExchange() {
    final target = _exchangeKey.currentContext;
    if (target == null) return;
    Scrollable.ensureVisible(
      target,
      duration: qsReduceMotion(context) ? Duration.zero : QsMotion.route,
      curve: QsMotion.easeEnter,
      alignment: 0.08,
    );
  }

  /// Tap a buyable row: the confirm sheet grows from the tapped control.
  void _openConfirm(BuildContext originContext, StoreItem item) {
    if (_sheetOpen || !storePriceKnown(item)) return;
    // Coins-priced items buy through the same confirm sheet; the server
    // deducts price_coins atomically (31 Dec SQL batch).
    final box = originContext.findRenderObject() as RenderBox?;
    final size = MediaQuery.sizeOf(context);
    var origin = Alignment.bottomCenter;
    if (box != null && box.hasSize) {
      final center = box.localToGlobal(box.size.center(Offset.zero));
      origin = Alignment(
        (center.dx / size.width) * 2 - 1,
        (center.dy / size.height) * 2 - 1,
      );
    }
    _sheetOpen = true;
    QsSheet.show<void>(
      context,
      origin: origin,
      builder: (_) => _BuySheet(
        item: item,
        balance: _balance,
        profile: _profile,
        onPurchase: () => _purchase(item),
        onEquip: () => _equip(item),
        onExchangeRoute: _scrollToExchange,
        onGamesRoute: _openGames,
      ),
    ).whenComplete(() => _sheetOpen = false);
  }

  // Memoised on (items identity, category, query): build() runs per
  // keystroke, and rebuilding every item's search haystack each time
  // was synchronous string work on the frame.
  List<StoreItem>? _visibleFor;
  String? _visibleKey;
  List<StoreItem> _visibleCache = const [];

  List<StoreItem> get _visibleItems {
    final items = _items ?? const <StoreItem>[];
    final query = _query.trim().toLowerCase();
    final key = '$_category\u0000$query';
    if (identical(_visibleFor, items) && _visibleKey == key) {
      return _visibleCache;
    }
    _visibleFor = items;
    _visibleKey = key;
    return _visibleCache = items.where((item) {
      if (_category != 'all' && _categoryOf(item) != _category) return false;
      if (query.isEmpty) return true;
      final haystack =
          '${_displayName(item)} ${item.name} ${_displayDescription(item)} ${item.description}'
              .toLowerCase();
      return haystack.contains(query);
    }).toList(growable: false);
  }

  // Memoised on items identity like [_visibleItems]: build() asked
  // for the category list three times (labels, selected index, tap
  // handler) and scanned the catalog for featured rows on top, so a
  // search keystroke re-walked the whole shelf several times.
  List<StoreItem>? _catalogCacheFor;
  List<String> _categoriesCache = const [
    'all',
    'frame',
    'points_bundle',
    'cosmetic',
  ];
  List<StoreItem> _featuredCache = const [];

  void _ensureCatalogCache() {
    final items = _items;
    if (identical(_catalogCacheFor, items)) return;
    _catalogCacheFor = items;
    var hasOther = false;
    final featured = <StoreItem>[];
    for (final item in items ?? const <StoreItem>[]) {
      if (_categoryOf(item) == 'other') hasOther = true;
      if (item.featured) featured.add(item);
    }
    _categoriesCache = [
      'all',
      'frame',
      'points_bundle',
      'cosmetic',
      if (hasOther) 'other',
    ];
    _featuredCache = List<StoreItem>.unmodifiable(featured);
  }

  List<String> get _categories {
    _ensureCatalogCache();
    return _categoriesCache;
  }

  List<StoreItem> get _featuredItems {
    _ensureCatalogCache();
    return _featuredCache;
  }

  @override
  Widget build(BuildContext context) {
    final items = _items;
    final featured = _featuredItems;
    final categories = _categories;
    final showFeatured =
        featured.isNotEmpty && _category == 'all' && _query.trim().isEmpty;
    final visible = _visibleItems;
    // Flattened into builder items below: shelf rows (each with a
    // frame preview decode and a QsRise controller) build only near
    // the viewport, not the whole catalog on the first frame.
    final header = <Widget>[
      QsRise(
        child: _StoreHero(
          balance: _balance,
          loading: _loadingBalance,
        ),
      ),
      const SizedBox(height: QsSpace.lg),
      if (_balanceError != null && _balance == null)
        QsErrorState(
          title: 'تعذّر تحميل رصيدك',
          body: _balanceError!,
          onRetry: _loadBalance,
          retrying: _loadingBalance,
        )
      else if (_balance != null)
        QsRise(
          index: 1,
          child: KeyedSubtree(
            key: _exchangeKey,
            child: StarsShelfView(
              balance: _balance!,
              busy: _exchangeBusy,
              busyAmount: _exchangeAmount,
              note: _exchangeNote,
              noteIsError: _exchangeNoteIsError,
              onExchange: _exchange,
            ),
          ),
        )
      else
        const QsCatalogSkeleton(cards: 1, label: 'بنجهّز رصيد نجومك…'),
      // A failed refresh over loaded content keeps the content — and
      // says it may be stale instead of pretending it just refreshed.
      if (_balanceError != null && _balance != null) ...[
        const SizedBox(height: QsSpace.sm),
        const _NoteBanner(
          note: 'تعذر تحديث رصيدك، اللي شايفه آخر رصيد معروف.',
          isError: true,
        ),
      ],
      if (_itemsError != null && items != null) ...[
        const SizedBox(height: QsSpace.sm),
        const _NoteBanner(
          note: 'تعذر تحديث الرف، اللي شايفه آخر نسخة معروفة.',
          isError: true,
        ),
      ],
      const SizedBox(height: QsSpace.xl),
      const QsSectionHeader(
        title: 'الإطارات والباقات',
        subtitle: 'جرّب الإطار على صورتك قبل ما تشتريه.',
      ),
      const SizedBox(height: QsSpace.sm),
      if (_note != null) ...[
        _NoteBanner(note: _note!, isError: _noteIsError),
        const SizedBox(height: QsSpace.sm),
      ],
      QsSearchField(
        hint: 'دوّر على إطار أو باقة…',
        controller: _searchController,
        onChanged: (value) => setState(() => _query = value),
      ),
      const SizedBox(height: QsSpace.sm),
      QsSegmentedTabs(
        labels: [for (final category in categories) _categoryLabels[category]!],
        selectedIndex:
            categories.indexOf(_category).clamp(0, categories.length - 1),
        onSelect: (index) {
          // Re-tapping the open category must not rebuild the shelf.
          if (categories[index] == _category) return;
          setState(() => _category = categories[index]);
        },
      ),
      const SizedBox(height: QsSpace.lg),
      if (_loadingItems && items == null)
        const QsCatalogSkeleton(cards: 3, label: 'بنجهّز الرف…')
      else if (_itemsError != null && items == null)
        QsErrorState(
          title: 'تعذّر تحميل الرف',
          body: _itemsError!,
          onRetry: _loadItems,
          retrying: _loadingItems,
        )
      else if (items == null || items.isEmpty)
        QsEmptyState(
          icon: Icons.storefront_rounded,
          title: 'الرف فاضي دلوقتي',
          body:
              'مفيش حاجة معروضة في المتجر دلوقتي. الرف بيظهر لما يتم نشر عناصر عليه من الموقع.',
          action: QsPrimaryButton(
            label: 'حدّث الرف',
            icon: Icons.refresh_rounded,
            expand: false,
            busy: _loadingItems,
            onPressed: _loadingItems ? null : _loadItems,
          ),
        )
      else ...[
        if (showFeatured) ...[
          const QsSectionHeader(title: 'مختارات مميزة'),
          const SizedBox(height: QsSpace.sm),
          SizedBox(
            height: 212,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              itemCount: featured.length,
              separatorBuilder: (_, __) => const SizedBox(width: QsSpace.sm),
              itemBuilder: (context, index) => _FeaturedCard(
                item: featured[index],
                profile: _profile,
                busy: _busyItems.contains(featured[index].id),
                memberRank: _memberRank,
                onBuy: (origin) => _openConfirm(origin, featured[index]),
                onEquip: () => _equipFromShelf(featured[index]),
                onUnequip: () => _unequip(featured[index]),
                onCashOrder: () => _openCashOrder(featured[index]),
                onBilling: _openBilling,
              ),
            ),
          ),
          const SizedBox(height: QsSpace.lg),
        ],
        if (visible.isEmpty)
          QsEmptyState(
            icon: Icons.search_off_rounded,
            title: 'مفيش حاجة مطابقة',
            body: 'جرّب كلمة تانية أو شوف قسم تاني من الرف.',
            action: QsPrimaryButton(
              label: 'امسح البحث',
              icon: Icons.clear_rounded,
              expand: false,
              onPressed: () => setState(() {
                _query = '';
                _searchController.clear();
                _category = 'all';
              }),
            ),
          ),
      ],
    ];
    final showRows = items != null && items.isNotEmpty && visible.isNotEmpty;
    final rowCount = showRows ? visible.length : 0;
    final orderHeader = _orders.isEmpty
        ? const <Widget>[]
        : <Widget>[
            const SizedBox(height: QsSpace.xl),
            const QsSectionHeader(
              title: 'طلباتي النقدية',
              subtitle: 'باقات النقاط اللي طلبتها بالتحويل وحالة مراجعتها.',
            ),
            const SizedBox(height: QsSpace.sm),
            if (_ordersError != null) ...[
              _NoteBanner(note: _ordersError!, isError: true),
              const SizedBox(height: QsSpace.sm),
            ],
          ];
    return QsPaper(
      child: RefreshIndicator(
        onRefresh: _reloadAll,
        child: ListView.builder(
          controller: _scrollController,
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsetsDirectional.fromSTEB(
              QsSpace.page, QsSpace.lg, QsSpace.page, QsSpace.xl),
          itemCount: header.length +
              rowCount +
              orderHeader.length +
              _orders.length +
              (_orders.isEmpty ? 0 : 1),
          itemBuilder: (context, index) {
            if (index < header.length) return header[index];
            index -= header.length;
            if (index < rowCount) {
              final item = visible[index];
              return Padding(
                key: ValueKey('store-row-${item.id}'),
                padding: const EdgeInsets.only(bottom: QsSpace.sm),
                child: QsRise(
                  index: index.clamp(0, 4),
                  child: _ShelfRow(
                    item: item,
                    profile: _profile,
                    busy: _busyItems.contains(item.id),
                    memberRank: _memberRank,
                    onBuy: (origin) => _openConfirm(origin, item),
                    onEquip: () => _equipFromShelf(item),
                    onUnequip: () => _unequip(item),
                    onCashOrder: () => _openCashOrder(item),
                    onBilling: _openBilling,
                  ),
                ),
              );
            }
            index -= rowCount;
            if (index < orderHeader.length) return orderHeader[index];
            index -= orderHeader.length;
            if (index >= _orders.length) {
              return QsShowMoreButton(
                hasMore: _ordersHasMore,
                loading: _loadingMoreOrders,
                onPressed: _loadMoreOrders,
                label: 'عرض المزيد من الطلبات',
                endLabel: 'دي كل طلباتك النقدية',
              );
            }
            final order = _orders[index];
            return Padding(
              padding: const EdgeInsets.only(bottom: QsSpace.sm),
              child: BillingHistoryRow(
                title: order.itemName.isEmpty ? 'باقة نقاط' : order.itemName,
                status: order.status,
                amountLabel: billingMoneyLabel(order.amountEgp),
                methodLabel: order.methodLabel,
                date: order.createdAt,
                note: order.status == 'rejected'
                    ? (order.notes ??
                        'اترفض الطلب. اتأكد من التحويل والإيصال وجرّب تاني، أو كلّم الدعم.')
                    : null,
                icon: Icons.redeem_rounded,
              ),
            );
          },
        ),
      ),
    );
  }
}

/// The hero: what the store is, and the three balances together — stars,
/// coins, points — rolling on the odometer when they change. Points the
/// server has not named yet read «—», never an invented zero.
class _StoreHero extends StatelessWidget {
  const _StoreHero({required this.balance, required this.loading});

  final RewardBalance? balance;
  final bool loading;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    // Light: the ink hero. Dark: raised paper with a brass edge — a full
    // brass slab reads as a warning, and primaryFill is the button's role.
    final heroFill = t.isDark ? t.paperRaised : t.primaryFill;
    final onHero = t.isDark ? t.ink : t.onPrimary;
    return Container(
      padding: const EdgeInsets.all(QsSpace.lg),
      decoration: BoxDecoration(
        color: heroFill,
        borderRadius: BorderRadius.circular(QsRadius.card),
        border: Border.all(color: t.brass),
        boxShadow: t.hardShadow(),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'متجر الإطارات والباقات',
            style: QsType.hero(t).copyWith(color: onHero),
          ),
          const SizedBox(height: QsSpace.xs),
          Text(
            'إطارات الملف الشخصي الحصرية وحزم نقاط المكافآت، ونجومك اللي بتجمعها من الألعاب.',
            style: QsType.small(t).copyWith(
              color: onHero.withValues(alpha: .85),
              height: 1.6,
            ),
          ),
          const SizedBox(height: QsSpace.md),
          Container(
            padding: const EdgeInsets.symmetric(
                horizontal: QsSpace.md, vertical: QsSpace.sm),
            decoration: BoxDecoration(
              color:
                  t.isDark ? t.paperDeep : t.onPrimary.withValues(alpha: .12),
              borderRadius: BorderRadius.circular(QsRadius.tile),
              border: Border.all(
                  color: onHero.withValues(alpha: t.isDark ? .25 : .35)),
            ),
            child: Row(
              children: [
                Expanded(
                  child: _BalanceCell(
                    icon: Icons.star_rounded,
                    label: 'نجمة',
                    value: balance?.stars,
                    loading: loading && balance == null,
                    ink: onHero,
                  ),
                ),
                _BalanceDivider(ink: onHero),
                Expanded(
                  child: _BalanceCell(
                    icon: Icons.toll_rounded,
                    label: 'عملة',
                    value: balance?.coins,
                    loading: loading && balance == null,
                    ink: onHero,
                  ),
                ),
                _BalanceDivider(ink: onHero),
                Expanded(
                  child: _BalanceCell(
                    icon: Icons.bolt_rounded,
                    label: 'نقطة',
                    value: balance?.points,
                    loading: loading && balance == null,
                    ink: onHero,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _BalanceDivider extends StatelessWidget {
  const _BalanceDivider({required this.ink});

  final Color ink;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 1,
      height: 40,
      margin: const EdgeInsets.symmetric(horizontal: QsSpace.xs),
      color: ink.withValues(alpha: .3),
    );
  }
}

class _BalanceCell extends StatelessWidget {
  const _BalanceCell({
    required this.icon,
    required this.label,
    required this.value,
    required this.loading,
    required this.ink,
  });

  final IconData icon;
  final String label;
  final int? value;
  final bool loading;
  final Color ink;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    final safeValue = value == null ? null : storeSafeCount(value);
    final numberStyle = QsType.metric(t).copyWith(color: ink);
    return Column(
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(icon, size: 16, color: ink),
            const SizedBox(width: 5),
            if (loading)
              const QsSkeletonBox(height: 22, width: 44, radius: 8)
            else if (safeValue != null)
              Flexible(
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: QsOdometer(
                    value: safeValue,
                    style: numberStyle,
                    semanticsLabel: '$safeValue $label',
                  ),
                ),
              )
            else
              Text('—', style: numberStyle),
          ],
        ),
        const SizedBox(height: 2),
        Text(
          label,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: QsType.micro(t).copyWith(
            color: ink.withValues(alpha: .85),
            fontWeight: FontWeight.w800,
          ),
        ),
      ],
    );
  }
}

class _NoteBanner extends StatelessWidget {
  const _NoteBanner({required this.note, required this.isError});

  final String note;
  final bool isError;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    final color = isError ? t.brick : t.success;
    return Container(
      padding: const EdgeInsets.symmetric(
          horizontal: QsSpace.md, vertical: QsSpace.sm),
      decoration: BoxDecoration(
        color: color.withValues(alpha: t.isDark ? .16 : .10),
        borderRadius: BorderRadius.circular(QsRadius.tile),
        border: Border.all(color: color.withValues(alpha: .45)),
      ),
      child: Row(
        children: [
          Icon(
            isError ? Icons.error_outline_rounded : Icons.check_circle_rounded,
            size: 18,
            color: color,
          ),
          const SizedBox(width: QsSpace.xs),
          Expanded(
            child: Text(
              note,
              style: QsType.small(t)
                  .copyWith(color: t.ink, fontWeight: FontWeight.w700),
            ),
          ),
        ],
      ),
    );
  }
}

/// The stars shelf: what the player holds on one side, what those stars
/// turn into on the other — on paper tokens now, with stamped exchange
/// chips. The copy stays truthful about the play policy: level games pay
/// stars with no daily cap, the wheel is one spin a day.
class StarsShelfView extends StatelessWidget {
  const StarsShelfView({
    super.key,
    required this.balance,
    required this.onExchange,
    this.busy = false,
    this.busyAmount,
    this.note,
    this.noteIsError = false,
  });

  final RewardBalance balance;
  final ValueChanged<int> onExchange;
  final bool busy;

  /// Which chip is working, so only it spins.
  final int? busyAmount;
  final String? note;
  final bool noteIsError;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    final stars = storeSafeCount(balance.stars);
    final options = starExchangeOptions(stars);
    return QsCard(
      padding: const EdgeInsets.all(QsSpace.md),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const QsIconTile(icon: Icons.star_rounded, size: 44),
              const SizedBox(width: QsSpace.sm),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('نجومك من الألعاب', style: QsType.cardTitle(t)),
                    const SizedBox(height: 2),
                    Text(
                      'ألعاب المراحل في الردهة بتديك نجوم كل ما تكسب، من غير حد يومي: كلمة السر والذاكرة وصيّاد الكلمات وغيرها. وعجلة الحظ لفة واحدة في اليوم.',
                      style: QsType.micro(t).copyWith(height: 1.7),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: QsSpace.sm),
              Column(
                children: [
                  QsOdometer(
                    value: stars,
                    style: QsType.metric(t).copyWith(fontSize: 30),
                    semanticsLabel: '$stars نجمة',
                  ),
                  Text('نجمة', style: QsType.micro(t)),
                ],
              ),
            ],
          ),
          const SizedBox(height: QsSpace.md),
          Container(height: 1, color: t.line),
          const SizedBox(height: QsSpace.md),
          Text('حوّل النجوم لعملات', style: QsType.cardTitle(t)),
          const SizedBox(height: QsSpace.xs),
          Text(
            stars > 0
                ? 'النجمة = $starCoinRate عملة. $stars نجمة = ${starsToCoins(stars)} عملة.'
                : 'معندكش نجوم تتحوّل دلوقتي. العب لعبة مراحل واكسب نجومك الأولى.',
            style: QsType.small(t),
          ),
          if (options.isNotEmpty) ...[
            const SizedBox(height: QsSpace.sm),
            Wrap(
              spacing: QsSpace.xs,
              runSpacing: QsSpace.xs,
              children: [
                for (final amount in options)
                  _ExchangeChip(
                    amount: amount,
                    isAll: amount == stars,
                    busy: busy && busyAmount == amount,
                    enabled: !busy,
                    onTap: () => onExchange(amount),
                  ),
              ],
            ),
          ],
          if (note != null) ...[
            const SizedBox(height: QsSpace.sm),
            _NoteBanner(note: note!, isError: noteIsError),
          ],
        ],
      ),
    );
  }
}

/// One stamped exchange chip. The press squash is the anticipation dip
/// before the coins land in the hero odometer.
class _ExchangeChip extends StatelessWidget {
  const _ExchangeChip({
    required this.amount,
    required this.isAll,
    required this.busy,
    required this.enabled,
    required this.onTap,
  });

  final int amount;
  final bool isAll;
  final bool busy;
  final bool enabled;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    final fg = enabled ? t.onPrimary : t.inkFaint;
    return QsPressable(
      borderRadius: QsRadius.tile,
      semanticLabel: 'حوّل $amount نجمة إلى ${starsToCoins(amount)} عملة',
      onTap: enabled ? onTap : null,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
        decoration: BoxDecoration(
          color: enabled ? t.primaryFill : t.paperDeep,
          borderRadius: BorderRadius.circular(QsRadius.tile),
          border: Border.all(color: enabled ? t.brass : t.lineStrong),
          boxShadow: enabled ? t.hardShadow(dx: 2, dy: 2) : null,
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (busy)
              SizedBox(
                width: 14,
                height: 14,
                child: CircularProgressIndicator(strokeWidth: 2, color: fg),
              )
            else
              Icon(Icons.star_rounded, size: 14, color: fg),
            const SizedBox(width: 5),
            QsBidiText(
              isAll ? 'حوّل $amount (الكل)' : 'حوّل $amount',
              style: QsType.small(t)
                  .copyWith(color: fg, fontWeight: FontWeight.w800),
            ),
            const SizedBox(width: 6),
            QsBidiText(
              '+${starsToCoins(amount)} عملة',
              style: QsType.micro(t).copyWith(
                color: fg.withValues(alpha: .8),
                fontWeight: FontWeight.w700,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// The item's face: a frame worn by the member's own avatar, the catalog
/// image through the cached photo pipeline, or a stamped icon tile when
/// the site published no art.
class _ItemPreview extends StatelessWidget {
  const _ItemPreview(
      {required this.item, required this.profile, this.size = 76});

  final StoreItem item;
  final ProfileModel? profile;
  final double size;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    final frameAsset = item.type == 'frame' ? QsFrames.assetFor(item.id) : null;
    if (item.type == 'frame' && frameAsset != null) {
      return SizedBox(
        width: size,
        height: size,
        child: Center(
          child: QsAvatar(
            photoUrl: profile?.photoUrl,
            name: profile?.name,
            radius: size * 0.32,
            frameAsset: frameAsset,
          ),
        ),
      );
    }
    final imageUrl = item.imageUrl?.trim() ?? '';
    if (imageUrl.isNotEmpty) {
      return ClipRRect(
        borderRadius: BorderRadius.circular(QsRadius.tile),
        child: Container(
          width: size,
          height: size,
          decoration: BoxDecoration(
            color: t.paperDeep,
            border: Border.all(color: t.lineStrong),
            borderRadius: BorderRadius.circular(QsRadius.tile),
          ),
          child: Image(
            // Bound both axes (fit keeps the aspect): width alone
            // lets a very tall catalog image decode at full height
            // for a square tile.
            image: ResizeImage(
              CachedPhoto(imageUrl),
              width: (size * MediaQuery.devicePixelRatioOf(context)).ceil(),
              height: (size * MediaQuery.devicePixelRatioOf(context)).ceil(),
              policy: ResizeImagePolicy.fit,
            ),
            fit: BoxFit.cover,
            errorBuilder: (_, __, ___) => _fallbackTile(t),
          ),
        ),
      );
    }
    if (item.type == 'frame') {
      // A frame the app ships no art for yet: still previewed on the
      // member's own avatar, plain ring, rather than a blank box.
      return SizedBox(
        width: size,
        height: size,
        child: Center(
          child: QsAvatar(
            photoUrl: profile?.photoUrl,
            name: profile?.name,
            radius: size * 0.34,
          ),
        ),
      );
    }
    return SizedBox(width: size, height: size, child: _fallbackTile(t));
  }

  Widget _fallbackTile(QsTokens t) {
    final icon = switch (item.type) {
      'points_bundle' => Icons.redeem_rounded,
      'cosmetic' => Icons.palette_rounded,
      _ => Icons.shopping_bag_rounded,
    };
    return Container(
      decoration: BoxDecoration(
        color: t.paperDeep,
        borderRadius: BorderRadius.circular(QsRadius.tile),
        border: Border.all(color: t.lineStrong),
      ),
      child: Icon(icon, size: size * 0.42, color: t.accent),
    );
  }
}

class _PricePill extends StatelessWidget {
  const _PricePill({required this.item});

  final StoreItem item;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: t.accent.withValues(alpha: t.isDark ? .16 : .10),
        borderRadius: BorderRadius.circular(QsRadius.chip),
        border: Border.all(color: t.accent.withValues(alpha: .45)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(_priceIcon(item), size: 14, color: t.accent),
          const SizedBox(width: 5),
          QsBidiText(
            _priceLabel(item),
            style: QsType.micro(t)
                .copyWith(color: t.ink, fontWeight: FontWeight.w800),
          ),
        ],
      ),
    );
  }
}

/// The one action a row offers, by state: buy (confirm sheet), equip /
/// unequip an owned frame, a cash-order sheet for points bundles,
/// billing for a plan the member does not hold, or the quiet «مملوك».
class _ItemAction extends StatelessWidget {
  const _ItemAction({
    required this.item,
    required this.equipped,
    required this.busy,
    required this.memberRank,
    required this.onBuy,
    required this.onEquip,
    required this.onUnequip,
    required this.onCashOrder,
    required this.onBilling,
    this.compact = false,
  });

  final StoreItem item;
  final bool equipped;
  final bool busy;
  final int memberRank;
  final ValueChanged<BuildContext> onBuy;
  final VoidCallback onEquip;
  final VoidCallback onUnequip;
  final VoidCallback onCashOrder;
  final VoidCallback onBilling;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final width = compact ? double.infinity : 148.0;
    if (item.owned && item.type == 'frame') {
      if (equipped) {
        return SizedBox(
          width: width,
          child: QsGhostButton(
            label: busy ? 'بيتشال…' : 'شيل الإطار',
            icon: Icons.highlight_off_rounded,
            height: 44,
            onPressed: busy ? null : onUnequip,
          ),
        );
      }
      return SizedBox(
        width: width,
        child: QsPrimaryButton(
          label: 'جهّزه',
          icon: Icons.auto_awesome_rounded,
          height: 44,
          busy: busy,
          onPressed: busy ? null : onEquip,
        ),
      );
    }
    if (item.owned) {
      return const QsPill(
        label: 'مملوك',
        icon: Icons.check_circle_rounded,
        tone: QsPillTone.ink,
      );
    }
    if (_requiredRank(item.minPlan) > memberRank) {
      return SizedBox(
        width: width,
        child: QsGhostButton(
          label: 'شوف الباقات',
          icon: Icons.workspace_premium_rounded,
          height: 44,
          onPressed: onBilling,
        ),
      );
    }
    if (_isCashRow(item)) {
      // No sane pounds price recorded: never quote a transfer of
      // 0 جنيه, NaN or an absurd figure.
      final orderable = storeCashOrderable(item);
      return SizedBox(
        width: width,
        child: QsPrimaryButton(
          label: orderable ? 'اطلب بالتحويل' : 'مش متاح دلوقتي',
          icon: Icons.payments_rounded,
          height: 44,
          busy: busy,
          onPressed: busy || !orderable ? null : onCashOrder,
        ),
      );
    }
    if (item.pricedInCash) {
      // Pounds-priced but not a points bundle: the transfer order flow
      // would refuse it, so the door is the web store, said out loud.
      return SizedBox(
        width: width,
        child: QsGhostButton(
          label: 'كمّل على الموقع',
          icon: Icons.open_in_new_rounded,
          height: 44,
          onPressed: () => unawaited(_openWebStore(context)),
        ),
      );
    }
    if (!storePriceKnown(item)) {
      // Unknown price: no buy sheet quoting «مجانًا» for a row whose
      // price nobody recorded.
      return SizedBox(
        width: width,
        child: QsGhostButton(
          label: 'مش متاح دلوقتي',
          icon: Icons.shopping_bag_rounded,
          height: 44,
          onPressed: null,
        ),
      );
    }
    return SizedBox(
      width: width,
      child: Builder(
        builder: (buttonContext) => QsPrimaryButton(
          label: item.free ? 'خده مجانًا' : 'اشتري',
          icon: Icons.shopping_bag_rounded,
          height: 44,
          busy: busy,
          onPressed: busy ? null : () => onBuy(buttonContext),
        ),
      ),
    );
  }
}

/// One row of the shelf: preview, name, price, state, one action.
class _ShelfRow extends StatelessWidget {
  const _ShelfRow({
    required this.item,
    required this.profile,
    required this.busy,
    required this.memberRank,
    required this.onBuy,
    required this.onEquip,
    required this.onUnequip,
    required this.onCashOrder,
    required this.onBilling,
  });

  final StoreItem item;
  final ProfileModel? profile;
  final bool busy;
  final int memberRank;
  final ValueChanged<BuildContext> onBuy;
  final VoidCallback onEquip;
  final VoidCallback onUnequip;
  final VoidCallback onCashOrder;
  final VoidCallback onBilling;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    final equipped =
        item.type == 'frame' && (profile?.activeFrameId ?? '') == item.id;
    final reason = item.owned ? null : _doorReason(item, memberRank);
    final name = _displayName(item);
    final description = _displayDescription(item);
    return QsCard(
      padding: const EdgeInsets.all(QsSpace.md),
      borderColor: equipped ? t.brass : null,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _ItemPreview(item: item, profile: profile),
              const SizedBox(width: QsSpace.sm),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      name,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: QsType.cardTitle(t).copyWith(fontSize: 15),
                    ),
                    if (description.isNotEmpty) ...[
                      const SizedBox(height: 2),
                      Text(
                        description,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: QsType.micro(t).copyWith(height: 1.6),
                      ),
                    ],
                    const SizedBox(height: QsSpace.xs),
                    Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      children: [
                        _PricePill(item: item),
                        if (item.featured)
                          const QsPill(
                            label: 'مميز',
                            icon: Icons.workspace_premium_rounded,
                          ),
                        if (item.owned && item.type == 'frame')
                          const QsPill(
                            label: 'مملوك',
                            icon: Icons.check_circle_rounded,
                            tone: QsPillTone.ink,
                          ),
                        if (equipped)
                          const QsPill(
                            label: 'مجهّز',
                            icon: Icons.auto_awesome_rounded,
                            filled: true,
                          ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
          if (reason != null) ...[
            const SizedBox(height: QsSpace.sm),
            Text(reason, style: QsType.micro(t).copyWith(height: 1.6)),
          ],
          const SizedBox(height: QsSpace.sm),
          Align(
            alignment: AlignmentDirectional.centerEnd,
            child: _ItemAction(
              item: item,
              equipped: equipped,
              busy: busy,
              memberRank: memberRank,
              onBuy: onBuy,
              onEquip: onEquip,
              onUnequip: onUnequip,
              onCashOrder: onCashOrder,
              onBilling: onBilling,
            ),
          ),
        ],
      ),
    );
  }
}

/// A featured pick: the same preview and action, stamped smaller for the
/// horizontal row. Only rendered when the catalog really flags items.
class _FeaturedCard extends StatelessWidget {
  const _FeaturedCard({
    required this.item,
    required this.profile,
    required this.busy,
    required this.memberRank,
    required this.onBuy,
    required this.onEquip,
    required this.onUnequip,
    required this.onCashOrder,
    required this.onBilling,
  });

  final StoreItem item;
  final ProfileModel? profile;
  final bool busy;
  final int memberRank;
  final ValueChanged<BuildContext> onBuy;
  final VoidCallback onEquip;
  final VoidCallback onUnequip;
  final VoidCallback onCashOrder;
  final VoidCallback onBilling;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    final equipped =
        item.type == 'frame' && (profile?.activeFrameId ?? '') == item.id;
    return SizedBox(
      width: 156,
      child: QsCard(
        padding: const EdgeInsets.all(QsSpace.sm),
        borderColor: t.brass,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Center(child: _ItemPreview(item: item, profile: profile, size: 68)),
            const SizedBox(height: QsSpace.xs),
            Text(
              _displayName(item),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.center,
              style: QsType.cardTitle(t).copyWith(fontSize: 14),
            ),
            const SizedBox(height: 6),
            Center(child: _PricePill(item: item)),
            const Spacer(),
            _ItemAction(
              item: item,
              equipped: equipped,
              busy: busy,
              memberRank: memberRank,
              compact: true,
              onBuy: onBuy,
              onEquip: onEquip,
              onUnequip: onUnequip,
              onCashOrder: onCashOrder,
              onBilling: onBilling,
            ),
          ],
        ),
      ),
    );
  }
}

enum _BuyPhase { confirm, buying, success, failed }

/// The confirm sheet: preview on the member's own avatar, price, balance
/// after, one primary «اشتري» — then the server purchase, a stamp and
/// confetti, and «جهّزه دلوقتي» for frames. An insufficient balance is
/// said plainly with the missing amount and the honest ways to earn it
/// (stars exchange for coins, the games lobby), never a dead button.
class _BuySheet extends StatefulWidget {
  const _BuySheet({
    required this.item,
    required this.balance,
    required this.profile,
    required this.onPurchase,
    required this.onEquip,
    required this.onExchangeRoute,
    required this.onGamesRoute,
  });

  final StoreItem item;
  final RewardBalance? balance;
  final ProfileModel? profile;
  final Future<StorePurchase> Function() onPurchase;
  final Future<String> Function() onEquip;
  final VoidCallback onExchangeRoute;
  final VoidCallback onGamesRoute;

  @override
  State<_BuySheet> createState() => _BuySheetState();
}

class _BuySheetState extends State<_BuySheet> {
  _BuyPhase _phase = _BuyPhase.confirm;
  String? _failure;
  bool _equipping = false;
  bool _equipped = false;
  String? _equipFailure;

  StoreItem get _item => widget.item;

  /// How much of the priced currency is missing, or null when the balance
  /// covers it — or when the balance is unknown (points the server has
  /// not named), in which case the server's answer decides and is shown.
  int? get _missing {
    final balance = widget.balance;
    if (balance == null) return null;
    final coins = storeSafeCount(balance.coins);
    if (_item.pricedInCoins && coins < _item.priceCoins) {
      return _item.priceCoins - coins;
    }
    final points =
        balance.points == null ? null : storeSafeCount(balance.points);
    if (_item.pricedInPoints && points != null && points < _item.pricePoints) {
      return _item.pricePoints - points;
    }
    return null;
  }

  String get _missingLabel =>
      _item.pricedInCoins ? '$_missing عملة' : '$_missing نقطة';

  String get _balanceAfterLine {
    final balance = widget.balance;
    if (_item.free) return 'هيتضاف لمخزونك من غير ما يقل رصيدك.';
    if (_item.pricedInCoins && balance != null) {
      final after = balance.coins - _item.priceCoins;
      return 'رصيدك بعد الشراء: ${after < 0 ? 0 : after} عملة.';
    }
    final points = balance?.points;
    if (_item.pricedInPoints && points != null) {
      final after = points - _item.pricePoints;
      return 'رصيدك بعد الشراء: ${after < 0 ? 0 : after} نقطة.';
    }
    return 'السيرفر هيأكد رصيدك بعد الشراء على طول.';
  }

  Future<void> _buy() async {
    if (_phase == _BuyPhase.buying) return;
    setState(() {
      _phase = _BuyPhase.buying;
      _failure = null;
    });
    try {
      final purchase = await widget.onPurchase();
      if (!mounted) return;
      if (purchase.ok) {
        setState(() => _phase = _BuyPhase.success);
      } else {
        setState(() {
          _phase = _BuyPhase.failed;
          _failure = storeFailureLabel(
            purchase.message,
            'الشراء ماتمّش. ممكن يكون العنصر بقى مملوك أو رصيدك اتغيّر، حدّث الرف وجرّب تاني.',
          );
        });
      }
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _phase = _BuyPhase.failed;
        _failure =
            _arabicError(error, 'الشراء مش متاح دلوقتي، جرّب تاني بعد شوية.');
      });
    }
  }

  Future<void> _equipNow() async {
    if (_equipping || _equipped) return;
    setState(() {
      _equipping = true;
      _equipFailure = null;
    });
    try {
      await widget.onEquip();
      if (!mounted) return;
      setState(() {
        _equipping = false;
        _equipped = true;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _equipping = false;
        _equipFailure = _arabicError(
            error, 'تعذر تجهيز الإطار دلوقتي. تقدر تجهّزه من الرف بعدين.');
      });
    }
  }

  void _closeThen(VoidCallback route) {
    Navigator.of(context).pop();
    route();
  }

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    final missing = _missing;
    return Material(
      type: MaterialType.transparency,
      child: Stack(
        children: [
          Padding(
            padding: const EdgeInsetsDirectional.fromSTEB(
                QsSpace.lg, QsSpace.sm, QsSpace.lg, QsSpace.lg),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        switch (_phase) {
                          _BuyPhase.success => 'تم الشراء',
                          _BuyPhase.failed => 'الشراء ماتمّش',
                          _ => _item.free ? 'خده مجانًا؟' : 'تأكيد الشراء',
                        },
                        style: QsType.title(t),
                      ),
                    ),
                    QsPressable(
                      borderRadius: QsRadius.chip,
                      minHitSize: 44,
                      semanticLabel: 'إغلاق',
                      onTap: _phase == _BuyPhase.buying
                          ? null
                          : () => Navigator.of(context).pop(),
                      child: Container(
                        width: 36,
                        height: 36,
                        decoration: BoxDecoration(
                          color: t.paperDeep,
                          shape: BoxShape.circle,
                          border: Border.all(color: t.lineStrong),
                        ),
                        child: Icon(Icons.close_rounded,
                            size: 18, color: t.inkSoft),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: QsSpace.md),
                Center(
                  child: _ItemPreview(
                      item: _item, profile: widget.profile, size: 104),
                ),
                const SizedBox(height: QsSpace.sm),
                Text(
                  _displayName(_item),
                  textAlign: TextAlign.center,
                  style: QsType.cardTitle(t),
                ),
                if (_displayDescription(_item).isNotEmpty) ...[
                  const SizedBox(height: 2),
                  Text(
                    _displayDescription(_item),
                    textAlign: TextAlign.center,
                    style: QsType.small(t).copyWith(height: 1.6),
                  ),
                ],
                const SizedBox(height: QsSpace.md),
                if (_phase == _BuyPhase.success) ...[
                  Center(child: QsStamp(text: 'تم الشراء')),
                  const SizedBox(height: QsSpace.sm),
                  Text(
                    _equipped
                        ? 'الإطار بقى مجهّز على صورتك.'
                        : 'اتضاف «${_displayName(_item)}» لمخزونك.',
                    textAlign: TextAlign.center,
                    style: QsType.small(t),
                  ),
                  if (_equipFailure != null) ...[
                    const SizedBox(height: QsSpace.sm),
                    _NoteBanner(note: _equipFailure!, isError: true),
                  ],
                  const SizedBox(height: QsSpace.lg),
                  if (_item.type == 'frame' && !_equipped) ...[
                    QsPrimaryButton(
                      label: 'جهّزه دلوقتي',
                      icon: Icons.auto_awesome_rounded,
                      busy: _equipping,
                      onPressed: _equipping ? null : _equipNow,
                    ),
                    const SizedBox(height: QsSpace.sm),
                    QsGhostButton(
                      label: 'بعدين',
                      height: 48,
                      onPressed:
                          _equipping ? null : () => Navigator.of(context).pop(),
                    ),
                  ] else
                    QsPrimaryButton(
                      label: 'تمام',
                      icon: Icons.check_rounded,
                      onPressed: () => Navigator.of(context).pop(),
                    ),
                ] else if (_phase == _BuyPhase.failed) ...[
                  _NoteBanner(
                      note: _failure ?? 'الشراء ماتمّش.', isError: true),
                  const SizedBox(height: QsSpace.lg),
                  QsPrimaryButton(
                    label: 'حاول تاني',
                    icon: Icons.refresh_rounded,
                    onPressed: () => setState(() => _phase = _BuyPhase.confirm),
                  ),
                  const SizedBox(height: QsSpace.sm),
                  QsGhostButton(
                    label: 'إغلاق',
                    height: 48,
                    onPressed: () => Navigator.of(context).pop(),
                  ),
                ] else if (missing != null) ...[
                  Container(
                    padding: const EdgeInsets.all(QsSpace.md),
                    decoration: BoxDecoration(
                      color: t.brick.withValues(alpha: t.isDark ? .16 : .10),
                      borderRadius: BorderRadius.circular(QsRadius.tile),
                      border: Border.all(color: t.brick.withValues(alpha: .45)),
                    ),
                    child: Column(
                      children: [
                        Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            _PricePill(item: _item),
                          ],
                        ),
                        const SizedBox(height: QsSpace.xs),
                        QsBidiText(
                          'ناقصك $_missingLabel عشان تشتري «${_displayName(_item)}».',
                          textAlign: TextAlign.center,
                          style: QsType.small(t).copyWith(
                              color: t.ink, fontWeight: FontWeight.w800),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: QsSpace.lg),
                  if (_item.pricedInCoins &&
                      (widget.balance?.stars ?? 0) > 0) ...[
                    QsPrimaryButton(
                      label: 'حوّل نجومك لعملات',
                      icon: Icons.star_rounded,
                      onPressed: () => _closeThen(widget.onExchangeRoute),
                    ),
                    const SizedBox(height: QsSpace.sm),
                  ],
                  QsPrimaryButton(
                    label: 'العب واكسب',
                    icon: Icons.sports_esports_rounded,
                    onPressed: () => _closeThen(widget.onGamesRoute),
                  ),
                  const SizedBox(height: QsSpace.sm),
                  QsGhostButton(
                    label: 'إغلاق',
                    height: 48,
                    onPressed: () => Navigator.of(context).pop(),
                  ),
                ] else ...[
                  Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [_PricePill(item: _item)],
                  ),
                  const SizedBox(height: QsSpace.xs),
                  QsBidiText(
                    _balanceAfterLine,
                    textAlign: TextAlign.center,
                    style: QsType.small(t),
                  ),
                  const SizedBox(height: QsSpace.lg),
                  QsPrimaryButton(
                    label: _item.free ? 'خده مجانًا' : 'اشتري',
                    icon: Icons.shopping_bag_rounded,
                    busy: _phase == _BuyPhase.buying,
                    onPressed: _phase == _BuyPhase.buying ? null : _buy,
                  ),
                  const SizedBox(height: QsSpace.sm),
                  QsGhostButton(
                    label: 'إلغاء',
                    height: 48,
                    onPressed: _phase == _BuyPhase.buying
                        ? null
                        : () => Navigator.of(context).pop(),
                  ),
                ],
              ],
            ),
          ),
          if (_phase == _BuyPhase.success)
            const Positioned.fill(
              child: IgnorePointer(child: QsPaperConfetti(seed: 23)),
            ),
        ],
      ),
    );
  }
}

/// Cash order sheet for a points bundle: destination from the server,
/// transfer reference and/or receipt, then the order lands in
/// reward_store_orders for admin review — the web's flow, native. The
/// amount and points are the item row's, re-read server-side on submit.
/// One cash order's form + idempotency key, owned by the store screen
/// so it survives the sheet closing — above all after an ambiguous
/// submit, when reopening must replay the same key and locked form
/// instead of minting a second order for the same transfer.
class _CashOrderDraft {
  String key = newQuizAttemptKey();
  String method = 'vodafone_cash';
  String reference = '';
  ReceiptPick? receipt;
  bool locked = false;
  bool touched = false;
}

class _CashOrderSheet extends StatefulWidget {
  const _CashOrderSheet({
    required this.item,
    required this.draft,
    required this.onSuccess,
    required this.destinations,
    required this.onSubmit,
    required this.onDone,
  });

  final StoreItem item;
  final _CashOrderDraft draft;
  final VoidCallback onSuccess;
  final PaymentDestinations destinations;
  final Future<StoreCashOrder> Function({
    required String method,
    String? reference,
    String? receiptBase64,
    required String clientRequestId,
  }) onSubmit;
  final Future<void> Function() onDone;

  @override
  State<_CashOrderSheet> createState() => _CashOrderSheetState();
}

class _CashOrderSheetState extends State<_CashOrderSheet> {
  String _method = 'vodafone_cash';
  late final TextEditingController _referenceController;
  ReceiptPick? _receipt;
  bool _pickingReceipt = false;
  bool _submitting = false;
  bool _done = false;
  String? _note;
  String _clientRequestId = newQuizAttemptKey();

  /// Mirror the form into the parent-owned draft on every change.
  void _syncDraft() {
    final draft = widget.draft;
    draft.key = _clientRequestId;
    draft.method = _method;
    draft.reference = _referenceController.text;
    draft.receipt = _receipt;
    draft.locked = _keyLocked;
    draft.touched = true;
  }

  /// Locked after an ambiguous/transient submit failure: the order
  /// may already be stored under [_clientRequestId], so edits (which
  /// would rotate the key) stay disabled until a retry gets a
  /// definitive answer — success or a plain refusal.
  bool _keyLocked = false;

  @override
  void initState() {
    super.initState();
    final draft = widget.draft;
    _clientRequestId = draft.key;
    _receipt = draft.receipt;
    _keyLocked = draft.locked;
    _referenceController = TextEditingController(text: draft.reference);
    if (draft.touched) {
      _method = draft.method;
    } else if (!widget.destinations.hasVodafone &&
        widget.destinations.hasInstapay) {
      // Start on a configured door when there is one.
      _method = 'instapay';
    }
  }

  @override
  void dispose() {
    _referenceController.dispose();
    super.dispose();
  }

  Future<void> _pickReceipt() async {
    if (_pickingReceipt || _keyLocked) return;
    setState(() => _pickingReceipt = true);
    try {
      final picked = await pickReceiptImage(maxBytes: storeReceiptMaxBytes);
      if (!mounted || picked == null) return;
      setState(() {
        _receipt = picked;
        _clientRequestId = newQuizAttemptKey();
      });
      _syncDraft();
    } on ReceiptPickException catch (error) {
      if (mounted) setState(() => _note = error.message);
    } finally {
      if (mounted) setState(() => _pickingReceipt = false);
    }
  }

  Future<void> _submit() async {
    if (_submitting) return;
    final reference = _referenceController.text.trim();
    if (!widget.destinations.supports(_method)) {
      setState(() => _note =
          'وجهة التحويل لطريقة الدفع دي لسه مش مفعّلة في التطبيق. اختار طريقة تانية أو كمّل على الموقع.');
      return;
    }
    if (reference.isEmpty && _receipt == null) {
      setState(() => _note =
          'اكتب رقم عملية التحويل أو ارفع صورة الإيصال، عشان الإدارة تقدر تراجع الطلب.');
      return;
    }
    setState(() {
      _submitting = true;
      _note = null;
    });
    try {
      final order = await widget.onSubmit(
        method: _method,
        reference: reference.isEmpty ? null : reference,
        receiptBase64: _receipt?.dataUrl,
        clientRequestId: _clientRequestId,
      );
      widget.onSuccess();
      if (!mounted) return;
      setState(() {
        _done = true;
        _keyLocked = false;
        _clientRequestId = newQuizAttemptKey();
        // The server's amount is the record: if it differs from the
        // quoted price, say so instead of a plain «اتسجّل».
        if (order.amountEgp > 0 &&
            (order.amountEgp - widget.item.priceEgp).abs() > 0.01) {
          _note =
              'خد بالك: السيرفر سجّل الطلب بمبلغ ${billingMoneyLabel(order.amountEgp)}، وهو مختلف عن السعر اللي شفته. لو حوّلت مبلغ تاني، كلّم الإدارة برقم العملية.';
        }
      });
      await widget.onDone();
    } catch (error) {
      // Unknown answer: lock key+form (in the draft too, so closing
      // and reopening replays them). A definitive refusal stored
      // nothing: rotate the key so a resubmit is a fresh intent.
      _keyLocked = !_submitAnswerDefinitive(error);
      if (!_keyLocked) _clientRequestId = newQuizAttemptKey();
      _syncDraft();
      if (mounted) {
        setState(() {
          _note = error is MobileSessionException &&
                  error.code == 'plan_required'
              ? 'الباقة دي محتاجة باقة اشتراك أعلى. اشترك الأول وبعدين اطلبها.'
              : arabicErrorOrFallback(error,
                  'تعذر إرسال الطلب دلوقتي. بياناتك زي ما هي، جرّب تاني.');
        });
      }
    } finally {
      if (mounted) setState(() => _submitting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    final item = widget.item;
    return Material(
      type: MaterialType.transparency,
      child: Padding(
        padding: const EdgeInsetsDirectional.fromSTEB(
            QsSpace.lg, QsSpace.sm, QsSpace.lg, QsSpace.lg),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    _done ? 'اتسجّل طلبك' : 'طلب ${_displayName(item)}',
                    style: QsType.title(t),
                  ),
                ),
                QsPressable(
                  borderRadius: QsRadius.chip,
                  minHitSize: 44,
                  semanticLabel: 'إغلاق',
                  onTap: _submitting ? null : () => Navigator.of(context).pop(),
                  child: Container(
                    width: 36,
                    height: 36,
                    decoration: BoxDecoration(
                      color: t.paperDeep,
                      shape: BoxShape.circle,
                      border: Border.all(color: t.lineStrong),
                    ),
                    child:
                        Icon(Icons.close_rounded, size: 18, color: t.inkSoft),
                  ),
                ),
              ],
            ),
            const SizedBox(height: QsSpace.sm),
            if (_done) ...[
              Center(child: QsStamp(text: 'قيد المراجعة')),
              const SizedBox(height: QsSpace.sm),
              Text(
                'طلبك وصل للإدارة. أول ما يتراجع التحويل ويتقبل، النقاط هتتضاف لرصيدك، '
                'وهتلاقي الحالة في «طلباتي النقدية» تحت الرف.',
                textAlign: TextAlign.center,
                style: QsType.small(t).copyWith(height: 1.65),
              ),
              const SizedBox(height: QsSpace.lg),
              if (_note != null) ...[
                const SizedBox(height: QsSpace.sm),
                _NoteBanner(note: _note!, isError: true),
              ],
              QsPrimaryButton(
                label: 'تمام',
                icon: Icons.check_rounded,
                onPressed: () => Navigator.of(context).pop(),
              ),
            ] else ...[
              QsBidiText(
                'السعر ${billingMoneyLabel(item.priceEgp)} بالتحويل، وبعد قبول الإدارة النقاط بتتضاف لرصيدك.',
                style: QsType.small(t).copyWith(height: 1.65),
              ),
              const SizedBox(height: QsSpace.md),
              PaymentMethodPicker(
                method: _method,
                destinations: widget.destinations,
                vodafoneValue: 'vodafone_cash',
                onChanged: (method) {
                  if (_keyLocked) return;
                  setState(() {
                    _method = method;
                    _clientRequestId = newQuizAttemptKey();
                  });
                  _syncDraft();
                },
              ),
              const SizedBox(height: QsSpace.sm),
              PaymentDestinationCard(
                method: _method,
                destinations: widget.destinations,
                amountLabel: billingMoneyLabel(item.priceEgp),
              ),
              const SizedBox(height: QsSpace.sm),
              TextField(
                controller: _referenceController,
                enabled: !_keyLocked,
                onChanged: (_) {
                  _clientRequestId = newQuizAttemptKey();
                  _syncDraft();
                },
                textDirection: TextDirection.ltr,
                textAlign: TextAlign.center,
                style: QsType.body(t).copyWith(fontWeight: FontWeight.w900),
                decoration: const InputDecoration(
                  hintText: 'رقم عملية التحويل (اختياري مع الإيصال)',
                ),
              ),
              const SizedBox(height: QsSpace.sm),
              ReceiptField(
                receipt: _receipt,
                busy: _pickingReceipt,
                required: false,
                onPick: _pickReceipt,
                onRemove: () {
                  if (_keyLocked) return;
                  setState(() {
                    _receipt = null;
                    _clientRequestId = newQuizAttemptKey();
                  });
                  _syncDraft();
                },
              ),
              if (_keyLocked) ...[
                const SizedBox(height: QsSpace.sm),
                const _NoteBanner(
                  note:
                      'الرد ما وصلش وممكن يكون الطلب اتسجّل فعلًا، فالبيانات مقفولة زي ما هي. ابعت تاني بنفس البيانات وهيتأكد من غير ما يتكرر الطلب.',
                  isError: true,
                ),
              ],
              if (_note != null) ...[
                const SizedBox(height: QsSpace.sm),
                _NoteBanner(note: _note!, isError: true),
              ],
              const SizedBox(height: QsSpace.md),
              QsPrimaryButton(
                label: 'ابعت الطلب للمراجعة',
                icon: Icons.send_rounded,
                busy: _submitting,
                onPressed: _submitting ? null : _submit,
              ),
              if (!widget.destinations.hasAny) ...[
                const SizedBox(height: QsSpace.sm),
                const BillingWebDoor(
                  reason:
                      'وجهات التحويل لسه مش مفعّلة في التطبيق، فطلب الباقة هنا مش هيكمل. على الموقع هتلاقي نفس الباقات وطرق الدفع شغالة.',
                  url: 'https://quiz-space.live/#/store',
                ),
              ],
            ],
          ],
        ),
      ),
    );
  }
}
