// «الاشتراكات» — membership, a three-step plan/payment/receipt wizard
// (a full-discount coupon skips payment to confirmation), trial offers
// and request history, on the paper/ink/brass sheet.
//
// Everything money-shaped is the server's: plans and prices from
// subscription_plans, transfer destinations from reward_payment_settings,
// the coupon verdict and amount from coupon_codes — all through the
// session function. The app sends a plan id, a method, an optional code
// and the receipt image; it never sends a price or a status. When a door
// is not configured yet (unseeded plans, empty destinations, the
// billing migration not applied), the screen says so and offers the
// website instead of inventing a number or a destination.
import 'package:flutter/material.dart';

import '../data/quizspace_repository.dart';
import '../design/qs_motion.dart';
import '../design/qs_tokens.dart';
import '../design/qs_widgets.dart';
import '../models/billing_models.dart';
import '../services/receipt_picker.dart';
import '../widgets/billing_widgets.dart';
import '../widgets/parity_widgets.dart';

/// Duplicate request rows filtered, first occurrence wins: the same
/// request twice in «طلباتي» reads as two transfers. Id-less rows are
/// kept — they are still the member's history, they just cannot be
/// told apart from a later page.
@visibleForTesting
List<BillingRequest> dedupeBillingRequests(Iterable<BillingRequest> requests) {
  final seen = <String>{};
  return requests
      .where(
          (request) => request.id.trim().isEmpty || seen.add(request.id.trim()))
      .toList(growable: false);
}

/// Trial durations as they may be offered: positive and once each.
/// A duplicated or non-positive server row must not render two
/// identical request buttons (or a «تجربة -٣ يوم» card).
@visibleForTesting
List<int> billingTrialOffers(Iterable<int> offers) {
  final seen = <int>{};
  return offers
      .where((days) => days > 0 && seen.add(days))
      .toList(growable: false);
}

class BillingScreen extends StatefulWidget {
  const BillingScreen(
      {super.key, required this.repository, this.initialCoupon});

  final QuizSpaceRepository repository;

  /// Coupon carried from an offer or the home strip, prefilled (and
  /// validated once a plan is selected) exactly like the web handoff.
  final String? initialCoupon;

  @override
  State<BillingScreen> createState() => _BillingScreenState();
}

class _BillingScreenState extends State<BillingScreen> {
  BillingCatalog? _catalog;
  List<BillingRequest> _requests = const [];
  bool _loading = true;
  bool _failed = false;
  bool _requestsHasMore = false;
  bool _loadingMoreRequests = false;
  int _loadGeneration = 0;

  /// Raw rows the server handed over, before dedupe: the next page's
  /// offset must count what the server sent, or a page containing a
  /// duplicate re-fetches itself and «عرض المزيد» never advances.
  int _requestsFetched = 0;

  /// Which load-more call owns [_loadingMoreRequests], so a stale
  /// page cannot clear a newer fetch's busy mark.
  int _requestsPageToken = 0;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(BillingScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.repository != widget.repository) {
      // Account switch reusing this State: the previous account's
      // catalog, membership and request history must not show (or be
      // paged further) for the new account. The view is keyed by
      // repository below, so its form state resets with it.
      _loadGeneration++;
      _requestsPageToken++;
      _catalog = null;
      _requests = const [];
      _requestsFetched = 0;
      _requestsHasMore = false;
      _loadingMoreRequests = false;
      _failed = false;
      _loading = true;
      _load();
    }
  }

  Future<void> _load({bool forceRefresh = false}) async {
    final generation = ++_loadGeneration;
    if (mounted) {
      setState(() {
        _loading = _catalog == null;
        _failed = false;
      });
    }
    try {
      // A failed history read answers null, not an empty list: a
      // refresh must not wipe the loaded «طلباتي» and claim the
      // member never sent a request.
      final catalogFuture =
          widget.repository.loadBillingCatalog(forceRefresh: forceRefresh);
      final requestsFuture = widget.repository
          .loadMyBillingRequests()
          .then<List<BillingRequest>?>((value) => value)
          .catchError((_) => null);
      final catalog = await catalogFuture;
      final requests = await requestsFuture;
      if (!mounted || generation != _loadGeneration) return;
      setState(() {
        _catalog = catalog;
        if (requests != null) {
          _requests = dedupeBillingRequests(requests);
          _requestsFetched = requests.length;
          _requestsHasMore = requests.length >= 20;
        }
      });
    } catch (_) {
      if (mounted && generation == _loadGeneration && _catalog == null) {
        setState(() => _failed = true);
      }
    } finally {
      if (mounted && generation == _loadGeneration) {
        setState(() => _loading = false);
      }
    }
  }

  Future<void> _loadMoreRequests() async {
    if (_loadingMoreRequests) return;
    // Capture the load generation: a page fetched for the list as it
    // was before a refresh (or an account switch) must not append
    // its rows onto the new list.
    final generation = _loadGeneration;
    final token = ++_requestsPageToken;
    setState(() => _loadingMoreRequests = true);
    try {
      final page = await widget.repository
          .loadMyBillingRequests(offset: _requestsFetched);
      if (!mounted) return;
      if (generation != _loadGeneration) {
        if (token == _requestsPageToken) {
          setState(() => _loadingMoreRequests = false);
        }
        return;
      }
      setState(() {
        _requests = dedupeBillingRequests([..._requests, ...page]);
        _requestsFetched += page.length;
        _requestsHasMore = page.length >= 20;
        _loadingMoreRequests = false;
      });
    } catch (_) {
      if (mounted && token == _requestsPageToken) {
        setState(() => _loadingMoreRequests = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return BillingView(
      // A new repository is a new account: the wizard form (coupon,
      // receipt, idempotency key) must not carry across the switch.
      key: ValueKey<QuizSpaceRepository>(widget.repository),
      catalog: _catalog,
      requests: _requests,
      requestsHasMore: _requestsHasMore,
      loadingMoreRequests: _loadingMoreRequests,
      onLoadMoreRequests: _loadMoreRequests,
      loading: _loading,
      failed: _failed,
      initialCoupon: widget.initialCoupon,
      // Pull-to-refresh, retry and the after-submit reload all read live;
      // only the first open may answer from the short catalog memory.
      onRefresh: () => _load(forceRefresh: true),
      onValidateCoupon: (code, planId) =>
          widget.repository.validateCoupon(code: code, planId: planId),
      onSubmit: ({
        required planId,
        required method,
        couponCode,
        receiptBase64,
        required clientRequestId,
      }) =>
          widget.repository.submitBillingRequest(
        planId: planId,
        paymentMethod: method,
        couponCode: couponCode,
        receiptBase64: receiptBase64,
        clientRequestId: clientRequestId,
      ),
      onRequestTrial: (days, clientRequestId) => widget.repository
          .requestTrial(durationDays: days, clientRequestId: clientRequestId),
    );
  }
}

/// Pure billing view (form state local, server calls injected) so
/// captures and widget tests render it without a repository.
class BillingView extends StatefulWidget {
  const BillingView({
    super.key,
    required this.catalog,
    required this.requests,
    this.requestsHasMore = false,
    this.loadingMoreRequests = false,
    this.onLoadMoreRequests,
    required this.loading,
    required this.failed,
    required this.onRefresh,
    required this.onValidateCoupon,
    required this.onSubmit,
    required this.onRequestTrial,
    this.initialCoupon,
    this.initialReceipt,
  });

  final BillingCatalog? catalog;
  final List<BillingRequest> requests;
  final bool requestsHasMore;
  final bool loadingMoreRequests;
  final VoidCallback? onLoadMoreRequests;
  final bool loading;
  final bool failed;
  final Future<void> Function() onRefresh;
  final Future<CouponVerdict> Function(String code, String planId)
      onValidateCoupon;
  final Future<BillingSubmitResult> Function({
    required String planId,
    required String method,
    String? couponCode,
    String? receiptBase64,
    required String clientRequestId,
  }) onSubmit;
  final Future<BillingSubmitResult> Function(int days, String clientRequestId)
      onRequestTrial;
  final String? initialCoupon;

  /// Capture/test seam: a receipt already picked.
  final ReceiptPick? initialReceipt;

  @override
  State<BillingView> createState() => _BillingViewState();
}

class _BillingViewState extends State<BillingView> {
  String? _selectedPlanId;
  String _method = 'instapay';
  final TextEditingController _couponController = TextEditingController();
  CouponVerdict? _verdict;
  String? _verdictCode;

  /// The carried-in coupon auto-validates exactly once, when the catalog
  /// (and with it a selectable plan) first arrives.
  bool _initialCouponAutoApplied = false;
  bool _validating = false;
  ReceiptPick? _receipt;
  bool _pickingReceipt = false;
  bool _submitting = false;
  int? _trialBusyDays;
  String? _note;
  bool _noteIsError = false;

  /// Wizard position: 0 plan + coupon, 1 payment method + destination,
  /// 2 receipt + review (confirmation only for a full-discount coupon,
  /// which jumps 0 -> 2 and back 2 -> 0).
  int _step = 0;
  String? _stepError;
  bool _methodChosenByUser = false;
  final GlobalKey _wizardKey = GlobalKey();

  /// One idempotency key per form attempt: a retry after a network
  /// failure reuses it (the server returns the stored request), a fresh
  /// form after success gets a new one.
  String _clientRequestId = newQuizAttemptKey();

  /// Locked after an ambiguous/transient submit failure: the request
  /// may already be stored under [_clientRequestId], so edits (which
  /// would rotate the key and double-submit) stay disabled until a
  /// retry gets a definitive answer — success or a plain refusal.
  bool _keyLocked = false;

  /// One trial key per duration until a definitive answer, so an
  /// ambiguous-failure retry replays instead of re-requesting.
  final Map<int, String> _trialKeys = {};

  @override
  void initState() {
    super.initState();
    _preferSupportedMethod(widget.catalog);
    _receipt = widget.initialReceipt;
    final coupon = widget.initialCoupon?.trim() ?? '';
    if (coupon.isNotEmpty) {
      _couponController.text = coupon.toUpperCase();
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _selectedPlan != null) _applyCoupon();
      });
    }
  }

  @override
  void dispose() {
    _couponController.dispose();
    super.dispose();
  }

  @override
  void didUpdateWidget(covariant BillingView oldWidget) {
    super.didUpdateWidget(oldWidget);
    // The catalog usually arrives after the first frame (loading state);
    // until the user picks a method themselves, land on a destination
    // the backend actually configured instead of a dead default.
    if (!_methodChosenByUser) _preferSupportedMethod(widget.catalog);
    // A coupon carried from an offer or the home strip: the initState
    // post-frame check ran before the catalog loaded, so no plan was
    // selected and nothing validated. When the catalog first lands,
    // validate it once — after this frame, since _applyCoupon setStates.
    if (oldWidget.catalog == null &&
        widget.catalog != null &&
        !_initialCouponAutoApplied &&
        _verdict == null &&
        !_validating &&
        (widget.initialCoupon?.trim().isNotEmpty ?? false)) {
      _initialCouponAutoApplied = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _verdict == null && !_validating) _applyCoupon();
      });
    }
  }

  void _preferSupportedMethod(BillingCatalog? catalog) {
    final destinations = catalog?.paymentMethods;
    if (destinations == null || destinations.supports(_method)) return;
    if (destinations.hasInstapay) {
      _method = 'instapay';
    } else if (destinations.hasVodafone) {
      _method = 'vodafone';
    }
  }

  void _goToStep(int step) {
    if (_submitting || step == _step) return;
    setState(() {
      _step = step;
      _stepError = null;
    });
    _scrollToWizard();
  }

  void _scrollToWizard() {
    // The nav sits under the step content, so the thumb is at the
    // bottom when the step changes: bring the wizard head back into
    // view instead of leaving the user mid-page on new content.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final wizardContext = _wizardKey.currentContext;
      if (!mounted || wizardContext == null) return;
      Scrollable.ensureVisible(
        wizardContext,
        alignment: 0,
        duration: qsReduceMotion(context) ? Duration.zero : QsMotion.route,
        curve: QsMotion.easeTravel,
      );
    });
  }

  /// Per-step validation before advancing. Returns the Arabic reason
  /// to stay, or null when the step may be left.
  String? _stepBlocker() {
    final catalog = widget.catalog;
    if (_step == 0) {
      if (_selectedPlan == null) return 'اختار باقة الأول عشان نكمّل.';
      if (_validating) {
        return 'استنى لحظة لما نتحقق من الكوبون، وبعدين كمّل.';
      }
      final code = _couponController.text.trim().toUpperCase();
      if (code.isNotEmpty) {
        final verdict = _verdict;
        if (verdict == null || (verdict.valid && _verdictCode != code)) {
          return 'طبّق كود الخصم الأول عشان نعرف هتدفع كام، أو امسحه وكمّل من غيره.';
        }
        if (!verdict.valid) {
          return '${verdict.reasonLabel} شيل الكود أو جرّب كود تاني عشان نكمّل.';
        }
      }
      return null;
    }
    if (_step == 1) {
      if (catalog == null || !catalog.paymentMethods.supports(_method)) {
        return 'وجهة التحويل لطريقة الدفع دي لسه مش مفعّلة في التطبيق. اختار طريقة تانية أو كمّل على الموقع.';
      }
      return null;
    }
    return null;
  }

  void _nextStep() {
    final blocker = _stepBlocker();
    if (blocker != null) {
      setState(() => _stepError = blocker);
      return;
    }
    // A coupon covering the whole plan needs no transfer or receipt:
    // payment is skipped entirely, straight to confirmation.
    _goToStep(_step == 0 && _fullDiscount ? 2 : _step + 1);
  }

  void _previousStep() {
    // Back from a full-discount confirmation returns to the plan,
    // not to the payment step that was skipped.
    _goToStep(_step == 2 && _fullDiscount ? 0 : _step - 1);
  }

  BillingPlan? get _selectedPlan {
    final plans = widget.catalog?.paidPlans ?? const <BillingPlan>[];
    for (final plan in plans) {
      if (plan.id == _selectedPlanId) return plan;
    }
    return plans.isEmpty ? null : plans.first;
  }

  double? get _amountDue {
    final plan = _selectedPlan;
    if (plan == null) return null;
    final verdict = _verdict;
    if (verdict != null &&
        verdict.valid &&
        _verdictCode == _couponController.text.trim().toUpperCase()) {
      return verdict.amountAfter;
    }
    return plan.price;
  }

  bool get _fullDiscount => _verdict?.isFullDiscount ?? false;

  void _selectPlan(BillingPlan plan) {
    if (_keyLocked) return;
    setState(() {
      _selectedPlanId = plan.id;
      // The verdict was for the old plan's price; it must not carry over.
      _verdict = null;
      _verdictCode = null;
      _stepError = null;
      _clientRequestId = newQuizAttemptKey();
    });
  }

  Future<void> _applyCoupon() async {
    final plan = _selectedPlan;
    final code = _couponController.text.trim().toUpperCase();
    if (plan == null || code.isEmpty || _validating || _keyLocked) return;
    setState(() {
      _validating = true;
      _note = null;
      _stepError = null;
    });
    try {
      final verdict = await widget.onValidateCoupon(code, plan.id);
      if (!mounted) return;
      // The code or the plan changed while the verdict was in flight:
      // it answers a question no longer being asked (the amount and the
      // full-discount jump are priced for the old plan), so it must
      // not land on the new selection.
      if (_couponController.text.trim().toUpperCase() != code ||
          _selectedPlan?.id != plan.id) {
        return;
      }
      setState(() {
        _verdict = verdict;
        _verdictCode = verdict.valid ? code : null;
        _clientRequestId = newQuizAttemptKey();
      });
    } on MobileSessionException catch (error) {
      if (mounted &&
          _couponController.text.trim().toUpperCase() == code &&
          _selectedPlan?.id == plan.id) {
        setState(() {
          _verdict = null;
          _verdictCode = null;
          _stepError = error.message;
        });
      }
    } catch (_) {
      if (mounted &&
          _couponController.text.trim().toUpperCase() == code &&
          _selectedPlan?.id == plan.id) {
        setState(() {
          _stepError = 'تعذر التحقق من الكوبون دلوقتي. جرّب تاني.';
        });
      }
    } finally {
      if (mounted) setState(() => _validating = false);
    }
  }

  void _removeCoupon() {
    if (_keyLocked) return;
    setState(() {
      _verdict = null;
      _verdictCode = null;
      _stepError = null;
      _couponController.clear();
      _clientRequestId = newQuizAttemptKey();
    });
  }

  Future<void> _pickReceipt() async {
    if (_pickingReceipt || _keyLocked) return;
    setState(() => _pickingReceipt = true);
    try {
      final picked = await pickReceiptImage(maxBytes: billingReceiptMaxBytes);
      if (!mounted || picked == null) return;
      setState(() {
        _receipt = picked;
        _stepError = null;
        _clientRequestId = newQuizAttemptKey();
      });
    } on ReceiptPickException catch (error) {
      if (mounted) {
        setState(() {
          _note = error.message;
          _noteIsError = true;
        });
      }
    } finally {
      if (mounted) setState(() => _pickingReceipt = false);
    }
  }

  Future<void> _submit() async {
    final plan = _selectedPlan;
    final catalog = widget.catalog;
    if (plan == null || catalog == null || _submitting) return;
    if (!_fullDiscount) {
      if (!catalog.paymentMethods.supports(_method)) {
        setState(() {
          _stepError =
              'وجهة التحويل لطريقة الدفع دي لسه مش مفعّلة في التطبيق. ارجع واختار طريقة تانية أو كمّل على الموقع.';
        });
        return;
      }
      if (_receipt == null) {
        setState(() {
          _stepError =
              'ارفع صورة إيصال التحويل الأول عشان الطلب يتراجع ويتفعّل.';
        });
        return;
      }
    }
    setState(() {
      _submitting = true;
      _note = null;
      _stepError = null;
    });
    // Only a failure of the submit itself can mean a stored request;
    // the coupon re-judge before it stores nothing.
    var submitAttempted = false;
    try {
      // The verdict may be hours old on a kept-alive tab: re-judge the
      // coupon right before submitting, and stop if what it pays
      // changed, so the member never transfers against a dead discount.
      final verdictCode = _verdictCode;
      if (verdictCode != null) {
        final fresh = await widget.onValidateCoupon(verdictCode, plan.id);
        if (!mounted) return;
        final stale = _verdict;
        if (!fresh.valid ||
            stale == null ||
            (fresh.amountAfter - stale.amountAfter).abs() > 0.01 ||
            fresh.isFullDiscount != stale.isFullDiscount) {
          setState(() {
            _verdict = fresh;
            _verdictCode = fresh.valid ? verdictCode : null;
            _keyLocked = false;
            _clientRequestId = newQuizAttemptKey();
            _stepError = fresh.valid
                ? 'قيمة الخصم اتغيّرت من آخر مرة. راجع المبلغ المطلوب وابعته تاني.'
                : '${fresh.reasonLabel} شيل الكود أو جرّب كود تاني عشان نكمّل.';
          });
          return;
        }
      }
      submitAttempted = true;
      final result = await widget.onSubmit(
        planId: plan.id,
        method: _method,
        couponCode: _verdictCode,
        receiptBase64: _fullDiscount ? null : _receipt?.dataUrl,
        clientRequestId: _clientRequestId,
      );
      if (!mounted) return;
      setState(() {
        _note = result.approved
            ? 'اتفعّلت باقتك فورًا بالكوبون. أهلًا بيك في ${plan.displayName}.'
            : 'اتسجّل طلبك وهو قيد المراجعة دلوقتي. أول ما الإدارة تراجع الإيصال هتتفعّل الباقة وهتلاقي الحالة تحت.';
        _noteIsError = false;
        _receipt = null;
        _verdict = null;
        _verdictCode = null;
        _couponController.clear();
        _step = 0;
        _stepError = null;
        _keyLocked = false;
        _clientRequestId = newQuizAttemptKey();
      });
      _scrollToWizard();
      await widget.onRefresh();
    } catch (error) {
      // The form keeps its receipt and coupon: a failed submit is a
      // retry, not a restart, so the reason sits beside the nav. An
      // unknown answer locks the key and the form with it; a
      // definitive refusal clears the lock — nothing was stored.
      if (mounted) {
        setState(() {
          if (submitAttempted) {
            _keyLocked =
                (error is OfflineNetworkException && error.ambiguous) ||
                    (error is MobileSessionException && error.transient);
          }
          _stepError = arabicErrorOrFallback(
              error, 'تعذر إرسال الطلب دلوقتي. بياناتك زي ما هي، جرّب تاني.');
        });
      }
    } finally {
      if (mounted) setState(() => _submitting = false);
    }
  }

  Future<void> _requestTrial(int days) async {
    if (_trialBusyDays != null) return;
    setState(() {
      _trialBusyDays = days;
      _note = null;
    });
    try {
      await widget.onRequestTrial(
          days, _trialKeys.putIfAbsent(days, newQuizAttemptKey));
      if (!mounted) return;
      setState(() {
        _note =
            'اتسجّل طلب التجربة ($days يوم) وهو قيد المراجعة. هتلاقي حالته في طلباتك تحت.';
        _noteIsError = false;
      });
      _trialKeys.remove(days);
      await widget.onRefresh();
    } catch (error) {
      if (mounted) {
        setState(() {
          _note = arabicErrorOrFallback(
              error, 'تعذر إرسال طلب التجربة دلوقتي. جرّب تاني.');
          _noteIsError = true;
        });
      }
    } finally {
      if (mounted) setState(() => _trialBusyDays = null);
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    final catalog = widget.catalog;
    // Read once per build: the getters re-scan the paid plans and
    // re-trim the coupon field on every access, and the plan loop
    // asked for the selected plan once per card.
    final selectedPlan = _selectedPlan;
    final amountDue = _amountDue;
    final fullDiscount = _fullDiscount;
    final trialOffers = billingTrialOffers(catalog?.trialOffers ?? const []);
    // The request history is the unbounded part: it rides below the
    // header as lazy builder rows instead of eager ListView children,
    // so a long history builds only the rows near the viewport.
    final catalogReady = catalog != null && !widget.failed;
    final requestRows =
        catalogReady ? widget.requests : const <BillingRequest>[];
    final header = <Widget>[
      const ParityBackButton(),
      const ParityHeader(
        icon: Icons.workspace_premium_rounded,
        title: 'الاشتراكات',
        subtitle:
            'باقتك الحالية والباقات المتاحة، والدفع بتحويل ومراجعة زي الموقع.',
      ),
      const SizedBox(height: QsSpace.lg),
      if (widget.loading && catalog == null)
        const QsCatalogSkeleton(cards: 3, label: 'نجهّز الباقات لك…')
      else if (widget.failed || catalog == null)
        QsErrorState(
          title: 'تعذر تحميل الاشتراكات',
          body:
              'يمكن الاتصال أو الخدمة لسه بتتفعّل على السيرفر. اتأكد من الإنترنت وجرّب تاني، أو كمّل على الموقع.',
          onRetry: () => widget.onRefresh(),
        )
      else ...[
        if (catalog.membership != null) ...[
          QsRise(
              child: _MembershipBanner(
                  membership: catalog.membership!, plans: catalog.plans)),
          const SizedBox(height: QsSpace.lg),
        ],
        if (catalog.paidPlans.isEmpty) ...[
          if (_note != null) ...[
            _NoteBanner(note: _note!, isError: _noteIsError),
            const SizedBox(height: QsSpace.lg),
          ],
          const QsSectionHeader(
            title: 'الباقات',
            subtitle: 'الأسعار والمزايا زي ما هي منشورة من الإدارة.',
          ),
          const SizedBox(height: QsSpace.sm),
          BillingWebDoor(
            reason: catalog.plansAvailable
                ? 'مفيش باقات مدفوعة منشورة في التطبيق دلوقتي. الباقات شغالة على الموقع، كمّل اشتراكك من هناك.'
                : 'تعذر قراءة الباقات من السيرفر دلوقتي. جرّب تحدّث الصفحة، أو كمّل اشتراكك على الموقع.',
          ),
        ] else
          Column(
            key: _wizardKey,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _BillingStepIndicator(
                step: _step,
                paymentSkipped: fullDiscount && _step == 2,
                onTapStep: _submitting ? null : _goToStep,
              ),
              if (_note != null) ...[
                const SizedBox(height: QsSpace.md),
                _NoteBanner(note: _note!, isError: _noteIsError),
              ],
              if (_keyLocked) ...[
                const SizedBox(height: QsSpace.md),
                const _NoteBanner(
                  note:
                      'الرد ما وصلش وممكن يكون طلبك اتسجّل فعلًا، فالبيانات مقفولة زي ما هي. ابعت تاني بنفس البيانات وهيتأكد من غير ما يتكرر الطلب.',
                  isError: true,
                ),
              ],
              const SizedBox(height: QsSpace.lg),
              QsRise(
                key: ValueKey(_step),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (_step == 0) ...[
                      const QsSectionHeader(
                        title: 'اختار باقتك',
                        subtitle:
                            'الأسعار والمزايا زي ما هي منشورة من الإدارة، وطبّق كود الخصم لو عندك واحد.',
                      ),
                      const SizedBox(height: QsSpace.sm),
                      for (var i = 0; i < catalog.plans.length; i++)
                        Padding(
                          padding: const EdgeInsets.only(bottom: QsSpace.sm),
                          child: _PlanCard(
                            plan: catalog.plans[i],
                            selected: selectedPlan?.id == catalog.plans[i].id,
                            isCurrent: catalog.membership?.isPremium == true &&
                                catalog.membership?.planId ==
                                    catalog.plans[i].id,
                            onSelect: catalog.plans[i].isFree
                                ? null
                                : () => _selectPlan(catalog.plans[i]),
                          ),
                        ),
                      const SizedBox(height: QsSpace.xs),
                      _CouponBox(
                        controller: _couponController,
                        verdict: _verdict,
                        validating: _validating,
                        enabled: !_keyLocked,
                        onApply: _applyCoupon,
                        onRemove: _removeCoupon,
                        onChanged: (value) {
                          if (_keyLocked) return;
                          // Editing the code retires its verdict:
                          // a discount (or a refusal) for the old
                          // code must not price the new one.
                          final staleVerdict = _verdict != null &&
                              value.trim().toUpperCase() != _verdictCode;
                          if (staleVerdict || _stepError != null) {
                            setState(() {
                              if (staleVerdict) {
                                _verdict = null;
                                _verdictCode = null;
                                _clientRequestId = newQuizAttemptKey();
                              }
                              _stepError = null;
                            });
                          }
                        },
                      ),
                    ] else if (_step == 1) ...[
                      const QsSectionHeader(
                        title: 'الدفع',
                        subtitle:
                            'اختار طريقة الدفع وحوّل المبلغ على الوجهة اللي تحت، وبعدين كمّل لرفع الإيصال. مفيش دفع تلقائي.',
                      ),
                      const SizedBox(height: QsSpace.sm),
                      PaymentMethodPicker(
                        method: _method,
                        destinations: catalog.paymentMethods,
                        onChanged: (method) {
                          if (_keyLocked) return;
                          setState(() {
                            _method = method;
                            _methodChosenByUser = true;
                            _stepError = null;
                            _clientRequestId = newQuizAttemptKey();
                          });
                        },
                      ),
                      const SizedBox(height: QsSpace.sm),
                      // Destination numbers/links and their copy
                      // buttons come from the backend settings via
                      // this card; nothing is typed in the app.
                      PaymentDestinationCard(
                        method: _method,
                        destinations: catalog.paymentMethods,
                        amountLabel: amountDue == null
                            ? ''
                            : billingMoneyLabel(amountDue,
                                currency: selectedPlan?.currency ?? 'EGP'),
                      ),
                      if (!catalog.paymentMethods.hasAny) ...[
                        const SizedBox(height: QsSpace.sm),
                        const BillingWebDoor(
                          reason:
                              'وجهات التحويل لسه مش مفعّلة في التطبيق، فالطلب هنا مش هيكمل. على الموقع هتلاقي نفس الباقات وطرق الدفع شغالة.',
                        ),
                      ],
                    ] else ...[
                      QsSectionHeader(
                        title: fullDiscount
                            ? 'تأكيد التفعيل'
                            : 'الإيصال والمراجعة',
                        subtitle: fullDiscount
                            ? 'راجع باقتك وأكّد، وهتتفعّل فورًا من غير تحويل.'
                            : 'ارفع صورة إيصال التحويل وراجع طلبك قبل ما تبعته للمراجعة.',
                      ),
                      const SizedBox(height: QsSpace.sm),
                      if (fullDiscount)
                        QsCard(
                          borderColor: t.success,
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              QsIconTile(
                                  icon: Icons.celebration_rounded,
                                  tone: t.success),
                              const SizedBox(width: QsSpace.sm),
                              Expanded(
                                child: Text(
                                  'الكوبون بيغطي الباقة كلها، فمفيش تحويل ولا إيصال. '
                                  'اضغط «فعّل الباقة بالكوبون» وهتتفعّل فورًا.',
                                  style: QsType.small(t).copyWith(height: 1.65),
                                ),
                              ),
                            ],
                          ),
                        )
                      else
                        ReceiptField(
                          receipt: _receipt,
                          busy: _pickingReceipt,
                          onPick: _pickReceipt,
                          onRemove: () {
                            if (_keyLocked) return;
                            setState(() {
                              _receipt = null;
                              _stepError = null;
                              _clientRequestId = newQuizAttemptKey();
                            });
                          },
                        ),
                      const SizedBox(height: QsSpace.md),
                      if (selectedPlan != null)
                        _ReviewSummary(
                          plan: selectedPlan,
                          verdict: _verdict,
                          couponCode: _verdictCode,
                          amountDue: amountDue,
                          method: _method,
                          fullDiscount: fullDiscount,
                          receiptFileName: _receipt?.fileName,
                        ),
                    ],
                  ],
                ),
              ),
              if (_stepError != null) ...[
                const SizedBox(height: QsSpace.md),
                _NoteBanner(note: _stepError!, isError: true),
              ],
              const SizedBox(height: QsSpace.md),
              _BillingWizardNav(
                step: _step,
                fullDiscount: fullDiscount,
                submitting: _submitting,
                onBack: _previousStep,
                onNext: _nextStep,
                onSubmit: _submit,
              ),
            ],
          ),
        if (trialOffers.isNotEmpty) ...[
          const SizedBox(height: QsSpace.xl),
          const QsSectionHeader(
            title: 'عروض تجريبية',
            subtitle: 'تجربة مجانية بطلب ومراجعة، مرة واحدة لكل حساب.',
          ),
          const SizedBox(height: QsSpace.sm),
          if (!catalog.trialEligible)
            QsCard(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  QsIconTile(icon: Icons.info_outline_rounded, tone: t.inkSoft),
                  const SizedBox(width: QsSpace.sm),
                  Expanded(
                    child: Text(
                      catalog.trialReason == 'paid_active'
                          ? 'عندك اشتراك مدفوع شغال، فالتجربة مش متاحة لحسابك دلوقتي.'
                          : catalog.trialReason == 'trial_used'
                              ? 'حسابك استخدم التجربة المجانية قبل كده، فمش متاحة تاني.'
                              : 'التجربة مش متاحة لحسابك دلوقتي.',
                      style: QsType.small(t).copyWith(height: 1.65),
                    ),
                  ),
                ],
              ),
            )
          else
            for (final days in trialOffers)
              Padding(
                padding: const EdgeInsets.only(bottom: QsSpace.sm),
                child: QsCard(
                  padding: const EdgeInsets.all(QsSpace.md),
                  child: Row(
                    children: [
                      QsIconTile(icon: Icons.star_rounded, size: 44),
                      const SizedBox(width: QsSpace.sm),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text('تجربة $days يوم',
                                style: QsType.body(t)
                                    .copyWith(fontWeight: FontWeight.w900)),
                            const SizedBox(height: 2),
                            Text(
                              'طلب تفعيل بيراجعه فريق الإدارة، من غير دفع.',
                              style: QsType.micro(t),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: QsSpace.sm),
                      SizedBox(
                        width: 132,
                        child: QsGhostButton(
                          label: _trialBusyDays == days
                              ? 'بيتبعت…'
                              : 'اطلب التجربة',
                          icon: Icons.star_rounded,
                          height: 46,
                          onPressed: _trialBusyDays != null
                              ? null
                              : () => _requestTrial(days),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
        ],
        const SizedBox(height: QsSpace.xl),
        const QsSectionHeader(
          title: 'طلباتي',
          subtitle: 'حالة كل طلب اشتراك أو تجربة بعتّه.',
        ),
        const SizedBox(height: QsSpace.sm),
        if (widget.requests.isEmpty)
          const QsEmptyState(
            icon: Icons.receipt_long_outlined,
            title: 'لسه مفيش طلبات',
            body:
                'أول طلب اشتراك أو تجربة تبعته هيظهر هنا بحالته: قيد المراجعة، اتقبل، أو اترفض وسببه.',
          ),
      ],
    ];
    final showMoreFooter = catalogReady &&
        widget.onLoadMoreRequests != null &&
        widget.requests.isNotEmpty;
    return QsPaper(
      child: RefreshIndicator(
        onRefresh: widget.onRefresh,
        color: t.accent,
        backgroundColor: t.paperRaised,
        child: ListView.builder(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsetsDirectional.fromSTEB(
              QsSpace.page, QsSpace.lg, QsSpace.page, QsSpace.xl),
          itemCount:
              header.length + requestRows.length + (showMoreFooter ? 1 : 0),
          itemBuilder: (context, index) {
            if (index < header.length) return header[index];
            index -= header.length;
            if (index >= requestRows.length) {
              return QsShowMoreButton(
                hasMore: widget.requestsHasMore,
                loading: widget.loadingMoreRequests,
                onPressed: widget.onLoadMoreRequests,
                label: 'عرض المزيد من الطلبات',
                endLabel: 'ده كل سجل طلباتك',
              );
            }
            final request = requestRows[index];
            return Padding(
              key: ValueKey('billing-request-$index-${request.id}'),
              padding: const EdgeInsets.only(bottom: QsSpace.sm),
              child: BillingHistoryRow(
                title: request.isTrial
                    ? request.planName
                    : 'اشتراك ${request.planName}',
                status: request.status,
                amountLabel: request.amount == null
                    ? null
                    : request.isPromoFree
                        ? 'مجاني بالكوبون'
                        : billingMoneyLabel(request.amount!),
                methodLabel:
                    request.isTrial ? 'عرض تجريبي' : request.methodLabel,
                date: request.createdAt,
                note: request.status == 'rejected'
                    ? (request.rejectReason ??
                        'اترفض الطلب. اتأكد من الإيصال والمبلغ وجرّب تاني، أو كلّم الدعم.')
                    : null,
                icon: request.isTrial
                    ? Icons.star_rounded
                    : Icons.workspace_premium_rounded,
              ),
            );
          },
        ),
      ),
    );
  }
}

/// The wizard's progress: three labelled segments (check once a step is
/// behind the user, the current one filled) over a progress bar.
/// Earlier steps are tappable to go back; a payment step skipped by a
/// full-discount coupon is checked, worded as skipped, and not a door.
class _BillingStepIndicator extends StatelessWidget {
  const _BillingStepIndicator({
    required this.step,
    required this.paymentSkipped,
    required this.onTapStep,
  });

  final int step;
  final bool paymentSkipped;
  final ValueChanged<int>? onTapStep;

  static const _labels = ['اختيار الباقة', 'الدفع', 'الإيصال والتأكيد'];

  @override
  Widget build(BuildContext context) {
    return QsCard(
      padding: const EdgeInsets.all(QsSpace.md),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              for (var i = 0; i < _labels.length; i++) ...[
                if (i > 0) const SizedBox(width: QsSpace.sm),
                Expanded(
                  child: _segment(context, i),
                ),
              ],
            ],
          ),
          const SizedBox(height: QsSpace.md),
          QsProgressBar(
            value: step + 1,
            total: _labels.length,
            remainingLabel: 'الخطوة ${step + 1} من ${_labels.length}',
          ),
        ],
      ),
    );
  }

  Widget _segment(BuildContext context, int i) {
    final t = context.qs;
    final skipped = paymentSkipped && i == 1;
    final done = i < step || skipped;
    final current = i == step;
    final tappable = i < step && !skipped && onTapStep != null;
    final label = 'الخطوة ${i + 1} من ${_labels.length}: ${_labels[i]}'
        '${skipped ? ' — اتخطّت بالكوبون' : ''}';
    return Semantics(
      button: tappable,
      selected: current,
      label: label,
      child: QsPressable(
        borderRadius: QsRadius.tile,
        onTap: tappable ? () => onTapStep!(i) : null,
        semanticLabel: label,
        child: AnimatedContainer(
          duration: QsMotion.press,
          curve: QsMotion.easeEnter,
          constraints: const BoxConstraints(minHeight: 52),
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 8),
          decoration: BoxDecoration(
            color: current
                ? t.primaryFill
                : done
                    ? t.paperRaised
                    : t.paperDeep,
            borderRadius: BorderRadius.circular(QsRadius.tile),
            border: Border.all(
              color: current || done ? t.brass : t.lineStrong,
              width: current ? 1.6 : 1,
            ),
            boxShadow: current ? t.hardShadow(dx: 2, dy: 2) : null,
          ),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(
                skipped
                    ? Icons.skip_next_rounded
                    : done && !current
                        ? Icons.check_rounded
                        : Icons.circle_outlined,
                size: 16,
                color: current
                    ? t.onPrimary
                    : done
                        ? t.accent
                        : t.inkFaint,
              ),
              const SizedBox(height: 4),
              FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(
                  _labels[i],
                  textAlign: TextAlign.center,
                  maxLines: 1,
                  softWrap: false,
                  style: QsType.micro(t).copyWith(
                    color: current
                        ? t.onPrimary
                        : done
                            ? t.ink
                            : t.inkSoft,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// السابق / التالي under every step; on the last step التالي becomes
/// the submit itself, in the same place the thumb expects.
class _BillingWizardNav extends StatelessWidget {
  const _BillingWizardNav({
    required this.step,
    required this.fullDiscount,
    required this.submitting,
    required this.onBack,
    required this.onNext,
    required this.onSubmit,
  });

  final int step;
  final bool fullDiscount;
  final bool submitting;
  final VoidCallback onBack;
  final VoidCallback onNext;
  final VoidCallback onSubmit;

  @override
  Widget build(BuildContext context) {
    final isLast = step == 2;
    return Row(
      children: [
        if (step > 0) ...[
          SizedBox(
            width: 96,
            child: QsGhostButton(
              label: 'السابق',
              icon: Icons.arrow_forward_rounded,
              onPressed: submitting ? null : onBack,
            ),
          ),
          const SizedBox(width: QsSpace.sm),
        ],
        Expanded(
          child: QsPrimaryButton(
            label: isLast
                ? fullDiscount
                    ? 'فعّل الباقة بالكوبون'
                    : 'ابعت طلب الاشتراك للمراجعة'
                : 'التالي',
            icon: isLast
                ? fullDiscount
                    ? Icons.workspace_premium_rounded
                    : Icons.send_rounded
                : Icons.arrow_back_rounded,
            busy: isLast && submitting,
            onPressed: submitting ? null : (isLast ? onSubmit : onNext),
          ),
        ),
      ],
    );
  }
}

/// Step 3 review: exactly what will be sent — plan, coupon verdict,
/// method, receipt and the server-worded amount due — before submit.
class _ReviewSummary extends StatelessWidget {
  const _ReviewSummary({
    required this.plan,
    required this.verdict,
    required this.couponCode,
    required this.amountDue,
    required this.method,
    required this.fullDiscount,
    required this.receiptFileName,
  });

  final BillingPlan plan;
  final CouponVerdict? verdict;
  final String? couponCode;
  final double? amountDue;
  final String method;
  final bool fullDiscount;
  final String? receiptFileName;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    final currentVerdict = verdict;
    return QsCard(
      padding: const EdgeInsets.all(QsSpace.md),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('ملخص الطلب', style: QsType.cardTitle(t)),
          const SizedBox(height: QsSpace.sm),
          _SummaryRow(
            label: 'الباقة',
            value: '${plan.displayName} — ${plan.durationLabel}',
          ),
          _SummaryRow(
            label: 'سعر الباقة',
            value: billingMoneyLabel(plan.price, currency: plan.currency),
          ),
          if (currentVerdict != null && currentVerdict.valid)
            _SummaryRow(
              label: 'الكوبون',
              value:
                  '${couponCode ?? ''} — خصم ${currentVerdict.discountPercent}%',
            ),
          _SummaryRow(
            label: 'طريقة الدفع',
            value: fullDiscount
                ? 'من غير دفع — الكوبون بيغطي الباقة كلها'
                : paymentMethodLabel(method),
          ),
          if (!fullDiscount)
            _SummaryRow(
              label: 'الإيصال',
              value: receiptFileName ?? 'لسه ما اترفعش',
            ),
          const Divider(height: QsSpace.lg),
          _SummaryRow(
            label: fullDiscount ? 'المبلغ المستحق' : 'المبلغ المطلوب تحويله',
            value: fullDiscount
                ? 'مجاني بالكوبون'
                : amountDue == null
                    ? '—'
                    : billingMoneyLabel(amountDue!, currency: plan.currency),
            emphasised: true,
          ),
        ],
      ),
    );
  }
}

class _SummaryRow extends StatelessWidget {
  const _SummaryRow({
    required this.label,
    required this.value,
    this.emphasised = false,
  });

  final String label;
  final String value;
  final bool emphasised;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    final style = QsType.small(t).copyWith(
      height: 1.6,
      fontWeight: emphasised ? FontWeight.w900 : FontWeight.w700,
      color: emphasised ? t.ink : null,
    );
    return Padding(
      padding: const EdgeInsets.only(bottom: QsSpace.xs),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 132,
            child: Text(label, style: QsType.micro(t).copyWith(height: 1.6)),
          ),
          const SizedBox(width: QsSpace.sm),
          Expanded(child: QsBidiText(value, style: style)),
        ],
      ),
    );
  }
}

/// Current plan banner: status, plan name and the renewal date the
/// server holds — never a locally guessed expiry.
class _MembershipBanner extends StatelessWidget {
  const _MembershipBanner({required this.membership, this.plans = const []});

  final MembershipStatus membership;

  /// Catalog plans, so the current plan reads by its Arabic name when
  /// the server's plan_name is the English catalog label.
  final List<BillingPlan> plans;

  String get _planLabel {
    for (final plan in plans) {
      if (plan.id == membership.planId && membership.isPremium) {
        return plan.displayName;
      }
    }
    return membership.planLabel;
  }

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    final heroFill = t.isDark ? t.paperRaised : t.primaryFill;
    final onHero = t.isDark ? t.ink : t.onPrimary;
    final renewal = membership.renewalDate;
    return Container(
      padding: const EdgeInsets.all(QsSpace.lg),
      decoration: BoxDecoration(
        color: heroFill,
        borderRadius: BorderRadius.circular(QsRadius.card),
        border: Border.all(color: t.brass),
        boxShadow: t.hardShadow(),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(
            membership.isPremium
                ? Icons.workspace_premium_rounded
                : Icons.person_rounded,
            size: 34,
            color: t.isDark ? t.accent : t.brassBright,
          ),
          const SizedBox(width: QsSpace.sm),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'باقتك الحالية: $_planLabel',
                  style: QsType.title(t).copyWith(color: onHero, fontSize: 20),
                ),
                const SizedBox(height: 4),
                Text(
                  membership.isLifetime || membership.isFounder
                      ? 'عضوية دائمة، من غير تاريخ انتهاء.'
                      : renewal != null
                          ? membership.isExpired
                              ? 'انتهت في ${parityDateLabel(renewal)}. جدّد من الباقات تحت وارجع بكامل المزايا.'
                              : 'شغالة حتى ${parityDateLabel(renewal)}.'
                          : membership.isPremium
                              ? 'اشتراكك شغال.'
                              : 'انت على الباقة المجانية. اختر باقة تحت لو عايز مزايا أكتر.',
                  style: QsType.small(t).copyWith(
                    color: onHero.withValues(alpha: .88),
                    height: 1.6,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: QsSpace.sm),
          QsPill(
            label: membership.statusLabel,
            icon: membership.isPremium
                ? Icons.check_circle_rounded
                : Icons.info_outline_rounded,
            filled: true,
          ),
        ],
      ),
    );
  }
}

/// One selectable plan: name, price from the server, feature list, and
/// the current-plan stamp when it is the member's own.
class _PlanCard extends StatelessWidget {
  const _PlanCard({
    required this.plan,
    required this.selected,
    required this.isCurrent,
    required this.onSelect,
  });

  final BillingPlan plan;
  final bool selected;
  final bool isCurrent;
  final VoidCallback? onSelect;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    return QsCard(
      padding: const EdgeInsets.all(QsSpace.md),
      borderColor: selected ? t.brass : null,
      onTap: onSelect,
      semanticLabel: onSelect == null
          ? '${plan.displayName}، مجانية'
          : 'اختر ${plan.displayName} بسعر ${billingMoneyLabel(plan.price, currency: plan.currency)} ${plan.durationLabel}',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(
                plan.isFree
                    ? Icons.person_outline_rounded
                    : selected
                        ? Icons.radio_button_checked_rounded
                        : Icons.radio_button_unchecked_rounded,
                size: 24,
                color: selected ? t.accent : t.inkFaint,
              ),
              const SizedBox(width: QsSpace.sm),
              Expanded(
                child: Text(plan.displayName, style: QsType.cardTitle(t)),
              ),
              if (isCurrent)
                const QsPill(
                    label: 'باقتك الحالية',
                    icon: Icons.check_circle_rounded,
                    filled: true),
            ],
          ),
          const SizedBox(height: QsSpace.xs),
          Row(
            crossAxisAlignment: CrossAxisAlignment.baseline,
            textBaseline: TextBaseline.alphabetic,
            children: [
              QsBidiText(
                plan.isFree
                    ? 'مجانية'
                    : billingMoneyLabel(plan.price, currency: plan.currency),
                style: QsType.metric(t).copyWith(fontSize: 26),
              ),
              if (!plan.isFree) ...[
                const SizedBox(width: 6),
                Text(plan.durationLabel, style: QsType.small(t)),
              ],
            ],
          ),
          if (plan.features.isNotEmpty) ...[
            const SizedBox(height: QsSpace.sm),
            for (final feature in plan.features)
              Padding(
                padding: const EdgeInsets.only(bottom: 4),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(Icons.check_rounded, size: 16, color: t.success),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(feature,
                          style: QsType.small(t).copyWith(height: 1.55)),
                    ),
                  ],
                ),
              ),
          ],
        ],
      ),
    );
  }
}

/// Coupon entry + the server verdict: discount and the amount after,
/// worded before any transfer happens.
class _CouponBox extends StatelessWidget {
  const _CouponBox({
    required this.controller,
    required this.verdict,
    required this.validating,
    required this.onApply,
    required this.onRemove,
    this.onChanged,
    this.enabled = true,
  });

  final TextEditingController controller;
  final CouponVerdict? verdict;
  final bool validating;
  final bool enabled;
  final VoidCallback onApply;
  final VoidCallback onRemove;
  final ValueChanged<String>? onChanged;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    final current = verdict;
    return QsCard(
      padding: const EdgeInsets.all(QsSpace.md),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              QsIconTile(icon: Icons.confirmation_number_rounded, size: 40),
              const SizedBox(width: QsSpace.sm),
              Expanded(
                child: Text('عندك كود خصم؟', style: QsType.cardTitle(t)),
              ),
            ],
          ),
          const SizedBox(height: QsSpace.sm),
          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: controller,
                  enabled: enabled,
                  textCapitalization: TextCapitalization.characters,
                  textDirection: TextDirection.ltr,
                  textAlign: TextAlign.center,
                  style: QsType.body(t).copyWith(fontWeight: FontWeight.w900),
                  decoration: const InputDecoration(
                    hintText: 'كود الكوبون',
                  ),
                  onChanged: onChanged,
                  onSubmitted: (_) => onApply(),
                ),
              ),
              const SizedBox(width: QsSpace.sm),
              SizedBox(
                width: 118,
                child: QsGhostButton(
                  label: validating ? 'بنتحقق…' : 'طبّق الكود',
                  icon: Icons.percent_rounded,
                  height: 50,
                  onPressed: validating || !enabled ? null : onApply,
                ),
              ),
            ],
          ),
          if (current != null) ...[
            const SizedBox(height: QsSpace.sm),
            Container(
              padding: const EdgeInsets.symmetric(
                  horizontal: QsSpace.md, vertical: QsSpace.sm),
              decoration: BoxDecoration(
                color: (current.valid ? t.success : t.brick)
                    .withValues(alpha: t.isDark ? .16 : .10),
                borderRadius: BorderRadius.circular(QsRadius.tile),
                border: Border.all(
                  color: (current.valid ? t.success : t.brick)
                      .withValues(alpha: .45),
                ),
              ),
              child: Row(
                children: [
                  Icon(
                    current.valid
                        ? Icons.check_circle_rounded
                        : Icons.error_outline_rounded,
                    size: 18,
                    color: current.valid ? t.success : t.brick,
                  ),
                  const SizedBox(width: QsSpace.xs),
                  Expanded(
                    child: QsBidiText(
                      current.valid
                          ? current.isFullDiscount
                              ? 'خصم ${current.discountPercent}% — الباقة هتتفعّل مجانًا فورًا.'
                              : 'خصم ${current.discountPercent}% — هتحوّل ${billingMoneyLabel(current.amountAfter)} بدل ${billingMoneyLabel(current.planPrice)}.'
                          : current.reasonLabel,
                      style: QsType.small(t)
                          .copyWith(color: t.ink, fontWeight: FontWeight.w800),
                    ),
                  ),
                  if (current.valid)
                    TextButton(
                      onPressed: enabled ? onRemove : null,
                      child: const Text('شيل الكود'),
                    ),
                ],
              ),
            ),
          ],
        ],
      ),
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
        crossAxisAlignment: CrossAxisAlignment.start,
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
              style: QsType.small(t).copyWith(
                  color: t.ink, fontWeight: FontWeight.w700, height: 1.6),
            ),
          ),
        ],
      ),
    );
  }
}
