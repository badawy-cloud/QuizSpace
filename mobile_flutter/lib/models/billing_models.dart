// Billing / money models: plans, membership, coupon verdicts, payment
// destinations, premium requests and store cash orders, as the session
// function returns them.
//
// Every value here came from the database through the Edge function —
// prices from subscription_plans, destinations from
// reward_payment_settings, discounts from coupon_codes. Nothing is typed
// into the app: an empty plans list or an empty destination is a real
// server answer the screens word honestly (with the web door beside it),
// never a gap the client fills with invented numbers.
//
// Parsers are fail-soft in the house style: a missing field reads as
// empty/null, never as the word "null".
import 'parity_models.dart' show OfferModel;

/// Whole numbers from the server, floored — never rounded up. A coupon
/// stored as 99.6% must read 99, not a full discount it is not; a
/// string decimal ("99.6") parses the same way instead of failing
/// int.tryParse and reading as zero.
/// Finite double or null: NaN/Infinity (numeric or stringified) must
/// never reach floor() — it throws — nor render as a price.
double? _finiteDouble(dynamic value) {
  final parsed = value is num
      ? value.toDouble()
      : double.tryParse('${value ?? ''}'.trim());
  return (parsed == null || !parsed.isFinite) ? null : parsed;
}

int _int(dynamic value) => _finiteDouble(value)?.floor() ?? 0;

double _double(dynamic value) => _finiteDouble(value) ?? 0;

double? _doubleOrNull(dynamic value) =>
    value == null ? null : _finiteDouble(value);

/// Money amounts are never negative in a verdict/order/request row.
double _money(dynamic value) {
  final parsed = _double(value);
  return parsed < 0 ? 0 : parsed;
}

double? _moneyOrNull(dynamic value) {
  final parsed = _doubleOrNull(value);
  return parsed == null ? null : (parsed < 0 ? 0 : parsed);
}

bool _bool(dynamic value) =>
    value == true ||
    value == 1 ||
    (value is String && value.trim().toLowerCase() == 'true');

/// Ids, codes and handles sometimes arrive numeric; stringify those
/// instead of dropping them. Booleans are never text.
String _text(dynamic value) => value is String
    ? value.trim()
    : (value is num ? '$value'.trim() : '');

String? _textOrNull(dynamic value) {
  final text = _text(value);
  return text.isEmpty ? null : text;
}

DateTime? _date(dynamic value) =>
    value is String ? DateTime.tryParse(value) : null;

List<Map<String, dynamic>> _maps(dynamic value) => value is List
    ? value
        .whereType<Map>()
        .map((item) => Map<String, dynamic>.from(item))
        .toList(growable: false)
    : const [];

Map<String, dynamic>? _map(dynamic value) =>
    value is Map ? Map<String, dynamic>.from(value) : null;

/// Money as the member reads it: whole pounds without decimals, piasters
/// only when the server amount really has them.
String billingMoneyLabel(double amount, {String currency = 'EGP'}) {
  // A malformed amount reads as 0, never "NaN جنيه" / "-50 جنيه".
  final safe = amount.isFinite && amount > 0 ? amount : 0.0;
  final value = safe == safe.roundToDouble()
      ? safe.toStringAsFixed(0)
      : safe.toStringAsFixed(2);
  return currency == 'EGP' || currency.isEmpty
      ? '$value جنيه'
      : '$value $currency';
}

/// One subscription plan from subscription_plans.
class BillingPlan {
  const BillingPlan({
    required this.id,
    required this.name,
    this.nameAr,
    required this.price,
    this.currency = 'EGP',
    this.durationMonths = 1,
    this.features = const [],
    this.badgeStyle,
    this.isLifetime = false,
  });

  final String id;
  final String name;
  final String? nameAr;
  final double price;
  final String currency;
  final int durationMonths;
  final List<String> features;
  final String? badgeStyle;
  final bool isLifetime;

  String get displayName =>
      (nameAr != null && nameAr!.isNotEmpty) ? nameAr! : name;

  bool get isFree => price <= 0;

  String get durationLabel => isLifetime
      ? 'مدى الحياة'
      : durationMonths == 1
          ? 'شهريًا'
          : durationMonths == 12
              ? 'سنويًا'
              : 'كل $durationMonths شهور';

  factory BillingPlan.fromMap(Map<String, dynamic> map) => BillingPlan(
        id: _text(map['id']),
        name: _text(map['name']),
        nameAr: _textOrNull(map['name_ar']),
        price: _money(map['price']),
        currency:
            _text(map['currency']).isEmpty ? 'EGP' : _text(map['currency']),
        durationMonths:
            _int(map['duration_months']) < 1 ? 1 : _int(map['duration_months']),
        features: map['features'] is List
            ? (map['features'] as List)
                .map(_text)
                .where((feature) => feature.isNotEmpty)
                .toList(growable: false)
            : const [],
        badgeStyle: _textOrNull(map['badge_style']),
        isLifetime: _bool(map['is_lifetime']),
      );
}

/// The member's membership as the server derives it (expiry included).
class MembershipStatus {
  const MembershipStatus({
    this.isPremium = false,
    this.planId,
    this.planName,
    this.isLifetime = false,
    this.isFounder = false,
    this.renewalDate,
    this.status = 'free',
    this.isExpired = false,
  });

  final bool isPremium;
  final String? planId;
  final String? planName;
  final bool isLifetime;
  final bool isFounder;
  final DateTime? renewalDate;

  /// free | active | expired, from the database's own derivation.
  final String status;
  final bool isExpired;

  bool get isTrial => (planId ?? '').startsWith('trial_');

  /// Mirrors the database's effective_membership_active exactly:
  /// premium, and either lifetime, founder, no renewal date recorded,
  /// or a renewal date still in the future. A lapsed row is inactive
  /// whatever its plan label says.
  bool get isActiveNow {
    // The server's own expired verdict wins over every label: a lapsed
    // row must not lift the client plan gate above a cash purchase.
    if (isExpired || status.trim().toLowerCase() == 'expired') return false;
    return isPremium &&
        (isLifetime ||
            isFounder ||
            renewalDate == null ||
            renewalDate!.isAfter(DateTime.now()));
  }

  String get planLabel {
    if (isFounder) return 'مؤسس';
    if (!isPremium) return isExpired ? 'منتهية' : 'مجانية';
    final name = planName?.trim() ?? '';
    if (name.isEmpty || name == 'Free') return 'مدفوعة';
    return name;
  }

  /// The web's own rule for a plan that unlocks the whiteboard, mirrored
  /// field for field from the worker (`isGoldOrDiamondMembership` in
  /// worker/src/auth.ts) so the two platforms cannot drift apart:
  /// a membership that is effectively paid (premium, and either lifetime,
  /// founder, or carrying a renewal date still in the future) *and* a plan
  /// that is Gold or Diamond by id or by name.
  ///
  /// Read from the server's own row ([MembershipStatus] comes from the
  /// session function's `membership`), never from a client guess.
  bool get hasGoldOrDiamondAccess {
    if (!isPremium || isExpired || status.trim().toLowerCase() == 'expired') {
      return false;
    }
    if (!isLifetime && !isFounder) {
      final until = renewalDate;
      if (until == null || !until.isAfter(DateTime.now())) return false;
    }
    final id = (planId ?? '').trim().toLowerCase();
    final name = (planName ?? '').trim().toLowerCase();
    return id == 'gold' ||
        id == 'diamond' ||
        RegExp(r'gold|diamond|الذهبي|الماسي').hasMatch(name);
  }

  String get statusLabel => switch (status) {
        'active' => isTrial ? 'تجربة شغالة' : 'اشتراك شغال',
        'expired' => 'الاشتراك انتهى',
        _ => 'الباقة المجانية',
      };

  factory MembershipStatus.fromMap(Map<String, dynamic> map) =>
      MembershipStatus(
        isPremium: _bool(map['is_premium']),
        planId: _textOrNull(map['plan_id']),
        planName: _textOrNull(map['plan_name']),
        isLifetime: _bool(map['is_lifetime']),
        isFounder: _bool(map['is_founder']),
        renewalDate: _date(map['renewal_date']),
        status: _text(map['membership_status']).isEmpty
            ? 'free'
            : _text(map['membership_status']),
        isExpired: _bool(map['is_expired']),
      );
}

/// A payment link the app may open: https on the payment provider's own
/// host — InstaPay (`ipn.eg`) or Vodafone Cash (`vf.eg`) — and nothing else.
/// The links are server-configured data; a compromised or mistyped row must
/// not be able to send a payer to a lookalike page. A stored `http://` link
/// on an allowed host is upgraded to https (the Vodafone link was stored
/// that way); anything else is dropped, leaving the handle/number to copy.
String? sanitizedPaymentLink(String? raw) {
  final value = raw?.trim() ?? '';
  if (value.isEmpty || RegExp(r'\s').hasMatch(value)) return null;
  final uri = Uri.tryParse(value);
  if (uri == null || uri.userInfo.isNotEmpty) return null;
  final host = uri.host.toLowerCase();
  const allowedHosts = {'ipn.eg', 'www.ipn.eg', 'vf.eg', 'www.vf.eg'};
  if (!allowedHosts.contains(host)) return null;
  if (uri.hasPort && uri.port != 443 && uri.port != 80) return null;
  if (uri.scheme == 'https') return uri.toString();
  if (uri.scheme == 'http') return uri.replace(scheme: 'https', port: null).toString();
  return null;
}

/// Where a manual transfer goes, served from reward_payment_settings.
/// Empty fields mean the owner has not configured that door yet.
class PaymentDestinations {
  const PaymentDestinations({
    this.instapayHandle = '',
    this.instapayLink,
    this.vodafoneNumber = '',
    this.vodafoneLink,
  });

  final String instapayHandle;
  final String? instapayLink;
  final String vodafoneNumber;
  final String? vodafoneLink;

  bool get hasInstapay =>
      instapayHandle.isNotEmpty || (instapayLink?.isNotEmpty ?? false);
  bool get hasVodafone =>
      vodafoneNumber.isNotEmpty || (vodafoneLink?.isNotEmpty ?? false);
  bool get hasAny => hasInstapay || hasVodafone;

  bool supports(String method) => switch (method) {
        'instapay' => hasInstapay,
        'vodafone' || 'vodafone_cash' => hasVodafone,
        _ => false,
      };

  factory PaymentDestinations.fromMap(Map<String, dynamic>? map) =>
      PaymentDestinations(
        instapayHandle: _text(map?['instapay_handle']),
        instapayLink: sanitizedPaymentLink(_textOrNull(map?['instapay_link'])),
        vodafoneNumber: _text(map?['vodafone_number']),
        vodafoneLink: sanitizedPaymentLink(_textOrNull(map?['vodafone_link'])),
      );
}

/// The coupon the home strip advertises, from coupon_codes. The code is
/// the server's; the strip exists only while this is non-null.
class ActiveCoupon {
  const ActiveCoupon({
    required this.code,
    required this.percent,
    this.planLabel = '',
    this.vip = false,
    this.validTo,
    this.validFrom,
    this.active = true,
  });

  final String code;
  final int percent;
  final String planLabel;
  final bool vip;
  final DateTime? validTo;
  final DateTime? validFrom;

  /// False when the server row itself says inactive — such a coupon
  /// must never be advertised as usable.
  final bool active;

  /// Usable right now: real code from the server, a real percent,
  /// active, and inside its validity window.
  bool isUsableAt(DateTime now) =>
      active &&
      code.trim().isNotEmpty &&
      percent >= 1 &&
      percent <= 100 &&
      (validFrom == null || !validFrom!.isAfter(now)) &&
      (validTo == null || validTo!.isAfter(now));

  factory ActiveCoupon.fromMap(Map<String, dynamic> map) => ActiveCoupon(
        code: _text(map['code']),
        percent: _int(map['percent']),
        planLabel: _text(map['plan_label']),
        vip: _bool(map['vip']),
        validTo: _date(map['valid_to']),
        validFrom: _date(map['valid_from']),
        // Only an explicit false deactivates; a missing flag is the
        // server's "active_coupon" contract.
        active: map['is_active'] != false &&
            map['active'] != false &&
            map['is_active'] != 'false' &&
            map['active'] != 'false',
      );
}

/// Everything the billing screen (and the home strip) reads in one call.
class BillingCatalog {
  const BillingCatalog({
    this.plans = const [],
    this.plansAvailable = true,
    this.paymentMethods = const PaymentDestinations(),
    this.storePaymentMethods = const PaymentDestinations(),
    this.trialOffers = const [],
    this.trialEligible = false,
    this.trialReason,
    this.membership,
    this.activeCoupon,
  });

  final List<BillingPlan> plans;

  /// False when the plans read itself failed; an empty [plans] with this
  /// true means the catalog is genuinely unseeded. The screen words the
  /// two differently and offers the web door either way.
  final bool plansAvailable;
  final PaymentDestinations paymentMethods;
  final PaymentDestinations storePaymentMethods;

  /// Active trial durations (7/14/30) from trial_offers.
  final List<int> trialOffers;
  final bool trialEligible;

  /// paid_active | trial_used | unknown, when not eligible.
  final String? trialReason;
  final MembershipStatus? membership;
  final ActiveCoupon? activeCoupon;

  List<BillingPlan> get paidPlans =>
      plans.where((plan) => !plan.isFree).toList(growable: false);

  /// The same catalog with the advertised coupon removed. This is the
  /// only shape a memory cache may hold: a coupon code is read live
  /// from the server or not shown at all, never replayed from memory.
  BillingCatalog get withoutActiveCoupon => activeCoupon == null
      ? this
      : BillingCatalog(
          plans: plans,
          plansAvailable: plansAvailable,
          paymentMethods: paymentMethods,
          storePaymentMethods: storePaymentMethods,
          trialOffers: trialOffers,
          trialEligible: trialEligible,
          trialReason: trialReason,
          membership: membership,
        );

  factory BillingCatalog.fromPayload(Map<String, dynamic> payload) {
    // Duplicate plan ids would render duplicate purchase doors; the
    // first row wins.
    final seenPlanIds = <String>{};
    final coupon = _map(payload['active_coupon']) == null
        ? null
        : ActiveCoupon.fromMap(_map(payload['active_coupon'])!);
    return BillingCatalog(
        plans: _maps(payload['plans'])
            .map(BillingPlan.fromMap)
            .where((plan) => plan.id.isNotEmpty && seenPlanIds.add(plan.id))
            .toList(growable: false),
        plansAvailable: payload['plans_available'] != false,
        paymentMethods:
            PaymentDestinations.fromMap(_map(payload['payment_methods'])),
        storePaymentMethods:
            PaymentDestinations.fromMap(_map(payload['store_payment_methods'])),
        trialOffers: payload['trial_offers'] is List
            ? (payload['trial_offers'] as List)
                .map(_int)
                .where((days) => days == 7 || days == 14 || days == 30)
                .toSet()
                .toList(growable: false)
            : const [],
        trialEligible: _bool(payload['trial_eligible']),
        trialReason: _textOrNull(payload['trial_reason']),
        membership: _map(payload['membership']) == null
            ? null
            : MembershipStatus.fromMap(_map(payload['membership'])!),
        // An expired / inactive / not-yet-valid / malformed coupon is
        // not advertised at all — the code only ever comes from a
        // live, usable server row.
        activeCoupon:
            (coupon != null && coupon.isUsableAt(DateTime.now()))
                ? coupon
                : null,
    );
  }
}

/// The server's coupon verdict for one plan, with the amount after.
class CouponVerdict {
  const CouponVerdict({
    required this.valid,
    this.reason,
    this.discountPercent = 0,
    this.planPrice = 0,
    this.amountAfter = 0,
  });

  final bool valid;

  /// Typed reason code when invalid; [reasonLabel] words it in Arabic.
  final String? reason;
  final int discountPercent;
  final double planPrice;
  final double amountAfter;

  /// Both belts: the percent alone never skips payment — the server's
  /// amount after must really be zero too.
  bool get isFullDiscount =>
      valid && discountPercent >= 100 && amountAfter == 0;

  String get reasonLabel => couponReasonLabel(reason);

  factory CouponVerdict.fromMap(Map<String, dynamic> map) => CouponVerdict(
        valid: _bool(map['valid']),
        reason: _textOrNull(map['reason']),
        // A percent outside 0–100 is a malformed row, clamped for
        // display; the amount after stays the server's own figure.
        discountPercent: _int(map['discount_percent']).clamp(0, 100),
        planPrice: _money(map['plan_price']),
        amountAfter: _money(map['amount_after']),
      );
}

/// Arabic wording for the typed coupon/billing refusal codes, shared by
/// the validate preview and the repository's error translation.
String couponReasonLabel(String? reason) => switch (reason) {
      'coupon_not_found' => 'الكود ده مش موجود. اتأكد من الحروف وجرّب تاني.',
      'coupon_inactive' => 'الكوبون ده متوقف دلوقتي.',
      'coupon_expired' => 'الكوبون ده خلصت مدته.',
      'coupon_used_up' => 'الكوبون ده وصل لحد الاستخدام بتاعه.',
      'coupon_not_for_plan' => 'الكوبون ده مش شغال على الباقة دي.',
      'coupon_already_used' => 'انت استخدمت الكوبون ده قبل كده.',
      _ => 'الكوبون مش شغال دلوقتي. جرّب كود تاني.',
    };

/// One row of the member's premium-request history. The receipt itself
/// never comes back from the server, only [hasReceipt].
class BillingRequest {
  const BillingRequest({
    required this.id,
    this.planId,
    this.planName = '',
    this.planPrice,
    this.amount,
    this.paymentMethod,
    this.status = 'pending',
    this.rejectReason,
    this.createdAt,
    this.hasReceipt = false,
    this.isTrial = false,
    this.isPromoFree = false,
  });

  final String id;
  final String? planId;
  final String planName;
  final double? planPrice;
  final double? amount;
  final String? paymentMethod;

  /// pending | approved | rejected | needs_info.
  final String status;
  final String? rejectReason;
  final DateTime? createdAt;
  final bool hasReceipt;
  final bool isTrial;
  final bool isPromoFree;

  String get statusLabel => billingStatusLabel(status);

  String get methodLabel => paymentMethodLabel(paymentMethod);

  factory BillingRequest.fromMap(Map<String, dynamic> map) => BillingRequest(
        id: _text(map['id']),
        planId: _textOrNull(map['plan_id']),
        planName: _text(map['plan_name']),
        planPrice: _moneyOrNull(map['plan_price']),
        amount: _moneyOrNull(map['amount']),
        paymentMethod: _textOrNull(map['payment_method']),
        status: _text(map['status']).isEmpty ? 'pending' : _text(map['status']),
        rejectReason: _textOrNull(map['reject_reason']),
        createdAt: _date(map['created_at']),
        hasReceipt: _bool(map['has_receipt']),
        isTrial: _bool(map['is_trial']),
        isPromoFree: _bool(map['is_promo_free']),
      );
}

/// Arabic state wording shared by premium requests and store orders.
String billingStatusLabel(String status) => switch (status) {
      'approved' => 'اتقبل واتفعّل',
      'rejected' => 'اترفض',
      'needs_info' => 'محتاج معلومة منك',
      'cancelled' => 'اتلغى',
      _ => 'قيد المراجعة',
    };

String paymentMethodLabel(String? method) => switch (method) {
      'instapay' => 'إنستاباي',
      'vodafone' || 'vodafone_cash' => 'فودافون كاش',
      'bank_transfer' => 'تحويل بنكي',
      'request' => 'طلب تفعيل',
      _ => 'تحويل',
    };

/// What a submit answered: the stored request and its server-set state.
class BillingSubmitResult {
  const BillingSubmitResult({
    required this.requestId,
    required this.status,
    this.amount,
    this.membership,
    this.deduplicated = false,
  });

  final String requestId;
  final String status;
  final double? amount;
  final MembershipStatus? membership;
  final bool deduplicated;

  bool get approved => status == 'approved';

  factory BillingSubmitResult.fromMap(Map<String, dynamic> map) =>
      BillingSubmitResult(
        requestId: _text(map['request_id']),
        status: _text(map['status']).isEmpty ? 'pending' : _text(map['status']),
        amount: _moneyOrNull(map['amount']),
        membership: _map(map['membership']) == null
            ? null
            : MembershipStatus.fromMap(_map(map['membership'])!),
        deduplicated: _bool(map['deduplicated']),
      );
}

/// One store cash order (points bundle) and its review state.
class StoreCashOrder {
  const StoreCashOrder({
    required this.id,
    this.itemId = '',
    this.itemName = '',
    this.amountPoints = 0,
    this.amountEgp = 0,
    this.paymentMethod = '',
    this.status = 'pending',
    this.notes,
    this.createdAt,
  });

  final String id;
  final String itemId;
  final String itemName;
  final int amountPoints;
  final double amountEgp;
  final String paymentMethod;
  final String status;
  final String? notes;
  final DateTime? createdAt;

  String get statusLabel => billingStatusLabel(status);
  String get methodLabel => paymentMethodLabel(paymentMethod);

  factory StoreCashOrder.fromMap(Map<String, dynamic> map) => StoreCashOrder(
        id: _text(map['id']),
        itemId: _text(map['item_id']),
        itemName: _text(map['item_name']),
        amountPoints: _int(map['amount_points']) < 0
            ? 0
            : _int(map['amount_points']),
        amountEgp: _money(map['amount_egp']),
        paymentMethod: _text(map['payment_method']),
        status: _text(map['status']).isEmpty ? 'pending' : _text(map['status']),
        notes: _textOrNull(map['notes']),
        createdAt: _date(map['created_at']),
      );
}

/// Re-exported so billing surfaces can type offer popups without a second
/// import dance; the model itself lives with the parity pack.
typedef BillingOffer = OfferModel;
