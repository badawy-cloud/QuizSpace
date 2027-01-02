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
import '../widgets/billing_widgets.dart';
import '../widgets/mascot/cosmo_mascot.dart';
import 'billing_screen.dart';
import 'offers_screen.dart';

/// One row per quiz id, first copy wins, and rows with no usable id
/// dropped entirely: a blank id counted in the stats, keyed the card
/// list, and opened «رقم الاختبار غير صحيح» when tapped. A duplicated
/// id double-counted the stats and crashed the list on a duplicate
/// ValueKey.
@visibleForTesting
List<QuizModel> homeDedupeQuizzesById(List<QuizModel> quizzes) {
  final seen = <String>{};
  return [
    for (final quiz in quizzes)
      // Keyed by the trimmed id: « abc» and «abc» are one quiz, and
      // counting both double-counted the stats even though their
      // raw ids differ.
      if (quiz.id.trim().isNotEmpty && seen.add(quiz.id.trim())) quiz,
  ];
}

/// The dashboard numbers folded from the member's own quizzes, with
/// malformed server values kept out of the totals: a negative count
/// must not subtract from another quiz's, a non-finite or over-scale
/// rating must not reach the count-up text (Infinity throws in
/// toStringAsFixed), and the continue rail's order is deterministic
/// even when plays tie (Dart's sort is not stable).
@visibleForTesting
({
  List<String> categories,
  List<QuizModel> continueQuizzes,
  int totalQuestions,
  int totalPlays,
  double averageRating,
}) homeDashboardStats(List<QuizModel> ownQuizzes) {
  final categories = <String>{'الكل'};
  var questions = 0;
  var plays = 0;
  var weightedRatingSum = 0.0;
  var ratings = 0;
  var plainRatingSum = 0.0;
  var rated = 0;
  for (final quiz in ownQuizzes) {
    if (quiz.category.trim().isNotEmpty) {
      categories.add(quiz.category.trim());
    }
    if (quiz.questionsCount > 0) questions += quiz.questionsCount;
    if (quiz.totalPlays > 0) plays += quiz.totalPlays;
    final rating = quiz.averageRating;
    if (rating.isFinite && rating > 0) {
      // Ratings are five-star; an over-scale row reads as the top of
      // the scale rather than inflating the average past it.
      final bounded = rating > 5 ? 5.0 : rating;
      plainRatingSum += bounded;
      rated++;
      if (quiz.ratingsCount > 0) {
        weightedRatingSum += bounded * quiz.ratingsCount;
        ratings += quiz.ratingsCount;
      }
    }
  }
  // Weighted by how many ratings stand behind each quiz: a plain mean
  // of per-quiz averages let one 5-star rating outweigh fifty 3-star
  // ones. The plain mean remains only as the fallback for rows the
  // server sent without a ratings count.
  final averageRating = ratings > 0
      ? weightedRatingSum / ratings
      : rated == 0
          ? 0.0
          : plainRatingSum / rated;
  // The continue rail's order: most solved first, then title and id so
  // ties keep one order across rebuilds — there is no per-quiz resume
  // point to claim.
  final continueQuizzes = ([...ownQuizzes]..sort((a, b) {
          final byPlays = b.totalPlays.compareTo(a.totalPlays);
          if (byPlays != 0) return byPlays;
          final byTitle = a.title.compareTo(b.title);
          return byTitle != 0 ? byTitle : a.id.compareTo(b.id);
        }))
      .take(6)
      .toList(growable: false);
  return (
    categories: categories.toList(growable: false),
    continueQuizzes: continueQuizzes,
    totalQuestions: questions,
    totalPlays: plays,
    averageRating: averageRating,
  );
}

/// Whether the advertised coupon may be drawn at [now]: a blank code,
/// a percent outside 1–100, or an expiry already passed is a malformed
/// or ended row, and advertising it sends the member to billing with
/// a code the server will refuse. The server filters these too; this
/// is the guard for a strip still mounted when its expiry passes.
@visibleForTesting
bool homeCouponIsDisplayable(ActiveCoupon coupon, DateTime now) =>
    // The model's own usability window, not a partial copy of it:
    // the copy here missed `active: false` and a `validFrom` still
    // ahead, so an inactive or not-yet-started coupon was advertised
    // and billing then refused its code.
    coupon.isUsableAt(now);

/// The discount an offer popup may claim: only a real percent, never
/// a negative or over-100 figure from a malformed row.
@visibleForTesting
int? homeOfferDiscountPercent(BillingOffer offer) {
  final percent = offer.discountPercent;
  if (!offer.hasCoupon || percent == null) return null;
  return percent > 0 && percent <= 100 ? percent : null;
}

/// The offers a popup may actually raise: a usable id to record as
/// seen, a slug the «شوف العرض» door can open (a blank slug pushed
/// the detail page into its error state), some words to read, and
/// not already seen by this account. Ids compare trimmed on both
/// sides — a seen list written when the server padded its ids
/// (« abc») never matched the same offer unpadded, so its popup
/// came back — and a duplicated server row raises one popup, not
/// the same offer twice in the fresh list.
@visibleForTesting
List<BillingOffer> homeFreshOffers(
    List<BillingOffer> offers, List<String> seenIds) {
  final seen = {
    for (final id in seenIds)
      if (id.trim().isNotEmpty) id.trim(),
  };
  final raised = <String>{};
  return offers
      .where((offer) =>
          offer.id.trim().isNotEmpty &&
          offer.slug.trim().isNotEmpty &&
          (offer.title.trim().isNotEmpty || offer.body.trim().isNotEmpty) &&
          !seen.contains(offer.id.trim()) &&
          raised.add(offer.id.trim()))
      .toList(growable: false);
}

/// The seen-offer ids kept on the device: blanks and repeats dropped
/// (a legacy list full of repeats filled the cap and pushed real ids
/// out, so their popups returned), newest 100 kept. Ids are stored
/// trimmed, so « abc» and «abc» are one entry, not two slots.
@visibleForTesting
List<String> homeTrimSeenOffers(List<String> seen) {
  final unique = <String>[];
  for (final id in seen) {
    final trimmed = id.trim();
    if (trimmed.isEmpty) continue;
    unique.remove(trimmed);
    unique.add(trimmed);
  }
  return unique.length <= 100 ? unique : unique.sublist(unique.length - 100);
}

/// The coupon as the strip may advertise and billing may redeem it:
/// the code trimmed. A padded code (« SAVE10 ») passed the usability
/// check, then billing was handed the padding with the code and the
/// dismissal comparison missed the same code stored unpadded, so
/// the strip came back after being dismissed.
@visibleForTesting
ActiveCoupon homeCouponWithTrimmedCode(ActiveCoupon coupon) => ActiveCoupon(
      code: coupon.code.trim(),
      percent: coupon.percent,
      planLabel: coupon.planLabel,
      vip: coupon.vip,
      validTo: coupon.validTo,
      validFrom: coupon.validFrom,
      active: coupon.active,
    );

/// Why a home search failed, in words that name the real cause when
/// the server gave one (an expired session is not «الشبكة قطعت»),
/// and a plain retry line only when nothing better is known. A
/// blank server message is no message at all.
@visibleForTesting
String homeSearchErrorText(Object error) {
  if (error is MobileSessionException && error.message.trim().isNotEmpty) {
    return error.message.trim();
  }
  return 'مش قادرين ندوّر على السيرفر دلوقتي. جرّب تاني.';
}

/// An Arabic count phrase with the noun agreeing with the number:
/// one and two carry no numeral («محاولة واحدة», «محاولتين»),
/// 3–10 take the plural, 11+ the singular. The dashboard printed
/// «1 محاولة» and «2 مرة حل» for every count.
@visibleForTesting
String homeCountPhrase(int count,
    {required String one,
    required String two,
    required String few,
    required String many}) {
  final n = count < 0 ? 0 : count;
  if (n == 1) return one;
  if (n == 2) return two;
  if (n >= 3 && n <= 10) return '$n $few';
  return '$n $many';
}

/// Attempts as the takers sheet may print them: a member on that
/// list solved the quiz at least once, so a malformed 0 (or a
/// negative) reads as the one attempt that put them there.
@visibleForTesting
int homeTakerAttempts(int attemptsCount) =>
    attemptsCount < 1 ? 1 : attemptsCount;

/// The stale-profile banner's words. While a fresh read is still
/// running the copy says so; after both attempts failed it must not
/// keep claiming «بنحدّث» over a page nothing is updating.
@visibleForTesting
String homeStaleBannerText({required bool refreshFailed}) => refreshFailed
    ? 'معرفناش نحدّث بياناتك دلوقتي. اللي على الشاشة آخر نسخة محفوظة.'
    : 'بنحدّث بياناتك… اللي على الشاشة آخر نسخة محفوظة.';

/// Double-tap guard for the doors that leave the dashboard, keyed by
/// target: the same door tapped twice inside the window is one tap
/// landing twice, but a different door right after (create, then a
/// quiz card) is a second intention and must not be swallowed.
@visibleForTesting
class HomeActionGate {
  final Map<String, DateTime> _lastClaimByKey = {};

  bool claim(String key, DateTime now) {
    final last = _lastClaimByKey[key];
    // A clock set backwards makes the difference negative, which is
    // also «< 450ms»: without the isBefore check every door stayed
    // shut until the clock caught up with the last tap.
    if (last != null &&
        !now.isBefore(last) &&
        now.difference(last) < const Duration(milliseconds: 450)) {
      return false;
    }
    _lastClaimByKey[key] = now;
    if (_lastClaimByKey.length > 64) {
      _lastClaimByKey.removeWhere(
          (_, at) => now.difference(at) >= const Duration(milliseconds: 450));
    }
    return true;
  }
}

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

  /// The advertised coupon, only while the server has an active one the
  /// member has not dismissed. Null is the normal state (no strip).
  ActiveCoupon? _coupon;

  /// Which account the coupon read was attempted for, and which one
  /// the offer popup was already checked for. Keyed by account, not a
  /// bare bool: a second member on this phone gets their own strip
  /// and their own popup check, not the first member's leftovers.
  String? _couponAttemptedForAccount;
  String? _offerCheckedForAccount;
  bool _offerShowing = false;
  Timer? _offerRetryTimer;
  Timer? _couponExpiryTimer;
  int _offerRetryAttempts = 0;

  /// One pushed route / sheet at a time from this screen: a double
  /// tap used to stack two billing pages or two takers sheets.
  bool _routeOpening = false;
  bool _sheetOpening = false;
  Future<void>? _refreshInFlight;
  StreamSubscription<dynamic>? _authSubscription;
  String? _knownFirebaseUid;

  /// Guards against concurrent loads answering out of order: only the
  /// newest request may write the screen.
  int _profileGeneration = 0;
  int _couponGeneration = 0;

  /// Dismissals and seen offers belong to the account, not the device:
  /// a second member signing in on this phone must not inherit the
  /// first member's dismissed coupon or seen offers. The unscoped key
  /// is the pre-scoping install's copy; it is read once, migrated into
  /// the scoped key, and removed.
  ///
  /// The scope is the app account id from the profile, and only that:
  /// falling back to the Firebase uid before the profile landed made
  /// the key flip between two ids for the same member depending on
  /// which read won the race, so a dismissal written under one id was
  /// invisible to the next read under the other. The strip and the
  /// popup therefore wait for the profile (the strip is only drawn
  /// inside the dashboard anyway) and start from [_onProfileReady].
  String? get _accountId {
    final id = _profile?.id ?? '';
    return id.isEmpty ? null : id;
  }

  String? get _firebaseUid {
    try {
      final uid = widget.repository.currentUser?.uid ?? '';
      return uid.isEmpty ? null : uid;
    } catch (_) {
      return null;
    }
  }

  /// Whether the account a load started for is still the account on
  /// screen. A null captured Firebase uid means it was not readable
  /// when the load started (cold start), so only the profile id —
  /// when one was captured — can still vouch for the result.
  bool _accountStillCurrent({String? firebaseUid, String? profileId}) {
    if (firebaseUid != null && _firebaseUid != firebaseUid) return false;
    if (profileId != null && _profile?.id != profileId) return false;
    return true;
  }

  String _scopedKey(String base, String account) => '$base:$account';

  @override
  void initState() {
    super.initState();
    _knownFirebaseUid = _firebaseUid;
    // An account switch that keeps this screen mounted must not
    // leave the previous member's profile, coupon or search on it:
    // drop everything and load for whoever is signed in now. The
    // stream is unavailable before Firebase is ready (and in tests);
    // the captured-uid checks on each load still guard that case.
    try {
      _authSubscription = widget.repository.authChanges.listen((user) {
        final uid = (user?.uid ?? '').isEmpty ? null : user!.uid;
        if (uid == _knownFirebaseUid) return;
        _knownFirebaseUid = uid;
        if (!mounted) return;
        _profileGeneration++;
        _couponGeneration++;
        _offerRetryTimer?.cancel();
        _couponExpiryTimer?.cancel();
        setState(() {
          _profile = null;
          _coupon = null;
          _couponAttemptedForAccount = null;
          _offerCheckedForAccount = null;
          _offerRetryAttempts = 0;
          _error = null;
          _stale = false;
          _staleRefreshFailed = false;
          _loading = true;
        });
        _loadProfile();
      }, onError: (_) {});
    } catch (_) {
      _authSubscription = null;
    }
    _loadProfile();
  }

  @override
  void dispose() {
    _offerRetryTimer?.cancel();
    _couponExpiryTimer?.cancel();
    _authSubscription?.cancel();
    super.dispose();
  }

  /// The profile just landed (cached or fresh): start the coupon and
  /// offer reads for this account if they have not run for it yet.
  /// A changed account also drops the previous member's strip and
  /// popup state before either read starts.
  void _onProfileReady() {
    final account = _accountId;
    if (account == null || !mounted) return;
    if (_couponAttemptedForAccount != account) {
      unawaited(_loadCouponStrip());
    }
    unawaited(_maybeShowOfferPopup());
  }

  /// Records a newly landed profile, clearing the previous account's
  /// coupon/offer state when the account actually changed.
  void _adoptProfile(ProfileModel profile, {required bool stale}) {
    final previousId = _profile?.id;
    setState(() {
      _profile = profile;
      _stale = stale;
      _staleRefreshFailed = false;
      _error = null;
      if (previousId != null && previousId != profile.id) {
        _coupon = null;
        _couponAttemptedForAccount = null;
        _offerCheckedForAccount = null;
        _offerRetryAttempts = 0;
        _offerRetryTimer?.cancel();
        _couponExpiryTimer?.cancel();
      }
    });
    _onProfileReady();
  }

  /// Coupon strip read: fail-soft like the web bar — any failure simply
  /// means no strip, never a blocked home. The code is the server's,
  /// read live every time: the catalog's short memory copy never
  /// carries a coupon, so this door forces the fresh read.
  Future<void> _loadCouponStrip() async {
    final account = _accountId;
    if (account == null) return;
    final firebaseUid = _firebaseUid;
    _couponAttemptedForAccount = account;
    final generation = ++_couponGeneration;
    bool current() =>
        mounted &&
        generation == _couponGeneration &&
        _accountStillCurrent(firebaseUid: firebaseUid, profileId: account);
    try {
      final catalog =
          await widget.repository.loadBillingCatalog(forceRefresh: true);
      if (!current()) return;
      final rawCoupon = catalog.activeCoupon;
      final coupon =
          rawCoupon == null ? null : homeCouponWithTrimmedCode(rawCoupon);
      if (coupon == null || !homeCouponIsDisplayable(coupon, DateTime.now())) {
        // A refresh that finds no (usable) active coupon takes the
        // strip down instead of leaving yesterday's code on screen.
        _applyCoupon(null, account);
        return;
      }
      final prefs = await SharedPreferences.getInstance();
      if (!current()) return;
      final key = _scopedKey('quizspace_coupon_strip_dismissed', account);
      var dismissed = prefs.getString(key);
      if (dismissed == null) {
        // Migrate the pre-scoping dismissal: the scoped copy is
        // written first, and only then is the shared copy dropped.
        dismissed = prefs.getString('quizspace_coupon_strip_dismissed');
        if (dismissed != null) {
          await prefs.setString(key, dismissed);
          await prefs.remove('quizspace_coupon_strip_dismissed');
        }
      }
      if (!current()) return;
      if (dismissed?.trim() == coupon.code) {
        _applyCoupon(null, account);
        return;
      }
      _applyCoupon(coupon, account);
    } catch (_) {
      // No strip rather than a wrong one — including a strip already
      // on screen whose refresh just failed: keeping it could keep
      // advertising a code the server has since ended. The attempt
      // marker clears so the next profile landing retries once.
      if (_couponAttemptedForAccount == account) {
        _couponAttemptedForAccount = null;
      }
      if (current()) _applyCoupon(null, account);
    }
  }

  /// Draws (or takes down) the strip and arms its expiry: a coupon
  /// left mounted past its valid-to must not keep advertising a dead
  /// code until the next manual refresh. The timer is capped at a
  /// day and re-armed, so a far-off expiry never asks the platform
  /// for an absurd duration; when it fires past the expiry the strip
  /// comes down and the next active coupon, if any, is read live.
  void _applyCoupon(ActiveCoupon? coupon, String account) {
    _couponExpiryTimer?.cancel();
    if (_coupon != coupon) setState(() => _coupon = coupon);
    final validTo = coupon?.validTo;
    if (coupon == null || validTo == null) return;
    final until = validTo.difference(DateTime.now());
    if (until <= Duration.zero) return;
    const day = Duration(hours: 24);
    _couponExpiryTimer = Timer(until > day ? day : until, () {
      if (!mounted || _coupon?.code != coupon.code) return;
      if (_accountId != account) return;
      if (validTo.isAfter(DateTime.now())) {
        _applyCoupon(coupon, account);
        return;
      }
      _applyCoupon(null, account);
      unawaited(_loadCouponStrip());
    });
  }

  Future<void> _dismissCoupon() async {
    final coupon = _coupon;
    final account = _accountId;
    _couponExpiryTimer?.cancel();
    setState(() => _coupon = null);
    if (coupon == null || account == null) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      // Written under the account that dismissed it, captured before
      // any await: an account switch mid-write must not file this
      // member's dismissal under the next member's key. The legacy
      // shared copy goes only after the scoped copy stands.
      await prefs.setString(
          _scopedKey('quizspace_coupon_strip_dismissed', account), coupon.code);
      await prefs.remove('quizspace_coupon_strip_dismissed');
    } catch (_) {
      // Dismissed for this visit either way.
    }
  }

  Future<void> _openBillingWithCoupon(String code) async {
    if (_routeOpening) return;
    _routeOpening = true;
    try {
      await Navigator.of(context).push(QsRoute(
        builder: (_) => Scaffold(
          body: SafeArea(
            child: BillingScreen(
                repository: widget.repository, initialCoupon: code),
          ),
        ),
      ));
    } finally {
      _routeOpening = false;
    }
  }

  /// Whether home is actually the surface on screen: no pushed route
  /// or sheet above the shell, and this tab the selected one (a
  /// hidden tab keeps its state but must not raise a popup over the
  /// tab the member is looking at).
  bool get _homeIsVisible {
    if (!mounted) return false;
    final route = ModalRoute.of(context);
    if (route != null && !route.isCurrent) return false;
    return TickerMode.of(context);
  }

  void _scheduleOfferRetry(String account) {
    if (_offerRetryAttempts >= 12) return;
    _offerRetryAttempts++;
    _offerRetryTimer?.cancel();
    _offerRetryTimer = Timer(const Duration(seconds: 5), () {
      if (mounted && _accountId == account) {
        unawaited(_maybeShowOfferPopup());
      }
    });
  }

  /// Offer popup, once per offer (seen ids on the device, mirroring the
  /// web's quizspace_seen_offers). Fail-soft: no offers, no popup.
  Future<void> _maybeShowOfferPopup() async {
    final account = _accountId;
    if (account == null ||
        _offerShowing ||
        _offerCheckedForAccount == account) {
      return;
    }
    _offerCheckedForAccount = account;
    final firebaseUid = _firebaseUid;
    bool current() =>
        mounted &&
        _accountStillCurrent(firebaseUid: firebaseUid, profileId: account);
    try {
      final offers = await widget.repository.loadOffers();
      if (!current() || offers.isEmpty) return;
      final prefs = await SharedPreferences.getInstance();
      if (!current()) return;
      final key = _scopedKey('quizspace_seen_offers', account);
      var seen = prefs.getStringList(key) ?? const <String>[];
      if (seen.isEmpty) {
        // Migrate the pre-scoping list: write the scoped copy first,
        // then drop the shared one. Deleting first (the old order)
        // lost the whole list whenever the write never happened —
        // including the plain «nothing fresh» return below — and
        // every old offer popped up again.
        final legacy =
            prefs.getStringList('quizspace_seen_offers') ?? const <String>[];
        if (legacy.isNotEmpty) {
          seen = legacy;
          await prefs.setStringList(key, homeTrimSeenOffers(seen));
          await prefs.remove('quizspace_seen_offers');
        }
      }
      if (!current()) return;
      final fresh = homeFreshOffers(offers, seen);
      if (fresh.isEmpty) {
        _offerRetryAttempts = 0;
        return;
      }
      final offer = fresh.first;
      if (!_homeIsVisible) {
        // Not over another screen, and not marked seen for a popup
        // nobody saw: retry shortly, and a manual refresh re-asks.
        _offerCheckedForAccount = null;
        _scheduleOfferRetry(account);
        return;
      }
      if (!mounted) return;
      _offerRetryAttempts = 0;
      _offerShowing = true;
      try {
        await QsDialog.show<void>(
          context,
          builder: (dialogContext) => ConstrainedBox(
            // A long offer body scrolls inside the dialog instead of
            // overflowing it on a short screen.
            constraints: BoxConstraints(
                maxHeight: MediaQuery.sizeOf(dialogContext).height * 0.8),
            child: SingleChildScrollView(
              child: OfferPopupCard(
                title: offer.title,
                body: offer.body,
                discountPercent: homeOfferDiscountPercent(offer),
                onOpen: () =>
                    unawaited(_openOffer(dialogContext, offer, account)),
                onClose: () => Navigator.of(dialogContext).pop(),
              ),
            ),
          ),
        );
      } finally {
        _offerShowing = false;
      }
      // Seen is recorded only now, after the popup was actually on
      // screen and dismissed or opened — recording it before showing
      // meant a popup swallowed by navigation was still «seen».
      // Keep the newest 100: keeping the first 100 meant offer 101
      // was never recorded and its popup came back on every visit.
      // A failed write is swallowed here, not by the outer catch:
      // that catch clears the checked marker as «read failed», so a
      // popup the member just saw and dismissed was raised again on
      // the next refresh.
      try {
        await prefs.setStringList(
            key, homeTrimSeenOffers([...seen, offer.id]));
      } catch (_) {
        // Seen for this visit via the checked marker either way.
      }
      // The account changed while the popup was up: the new member
      // still gets their own coupon/offer check.
      if (mounted && _accountId != null && _accountId != account) {
        _onProfileReady();
      }
    } catch (_) {
      // A promo must never block the home screen — and a failed read
      // is not a completed check: clear the marker so the next
      // profile landing or manual refresh asks again instead of the
      // popup being silently dead for the whole visit.
      if (_offerCheckedForAccount == account) {
        _offerCheckedForAccount = null;
      }
    }
  }

  Future<void> _openOffer(
      BuildContext dialogContext, BillingOffer offer, String account) async {
    if (_routeOpening) return;
    _routeOpening = true;
    Navigator.of(dialogContext).pop();
    // The account changed while the popup was up: this offer was
    // raised for the previous member, so it closes without opening
    // its detail page under the new member. The slug goes trimmed —
    // a padded slug landed the detail page in its error state.
    if (!mounted || _accountId != account) {
      _routeOpening = false;
      return;
    }
    try {
      await Navigator.of(context).push(QsRoute(
        builder: (_) => OfferDetailScreen(
            repository: widget.repository, slug: offer.slug.trim()),
      ));
    } finally {
      _routeOpening = false;
    }
  }

  /// True while the page is showing the device's copy because the fresh read has
  /// not answered yet.
  bool _stale = false;

  /// The stale copy is on screen because the fresh read failed, not
  /// because it is still running: the banner's words differ.
  bool _staleRefreshFailed = false;

  /// Pull-to-refresh and the greeting button refresh the whole home:
  /// the profile and the coupon strip together, so a coupon that
  /// appeared (or ended) since the page opened is not stuck.
  /// Concurrent refreshes (pull + button, or a double pull) share
  /// one run instead of stacking duplicate profile/coupon reads.
  Future<void> _refreshHome() {
    final inFlight = _refreshInFlight;
    if (inFlight != null) return inFlight;
    late final Future<void> future;
    future = () async {
      if (_profile == null) {
        await _loadProfile();
      } else {
        await Future.wait([_loadProfile(), _loadCouponStrip()]);
      }
      // A popup deferred because home was covered gets its chance
      // on a manual refresh.
      _offerRetryAttempts = 0;
      unawaited(_maybeShowOfferPopup());
    }()
        .whenComplete(() {
      if (identical(_refreshInFlight, future)) _refreshInFlight = null;
    });
    _refreshInFlight = future;
    return future;
  }

  Future<void> _loadProfile() async {
    final generation = ++_profileGeneration;
    // Captured before any await: a result that answers for the
    // previous account after a switch must not land on this screen.
    final firebaseUid = _firebaseUid;
    bool current() =>
        mounted &&
        generation == _profileGeneration &&
        _accountStillCurrent(firebaseUid: firebaseUid);
    // The device's last profile is drawn before the network is asked. A cold
    // start on a slow connection used to paint a blank page, and the plan line
    // on the greeting card read «الخطة المجانية» for a member who pays: the
    // cached copy is the server's own last answer, so the plan is right from the
    // first frame.
    if (_profile == null) {
      // Fail-soft: a device copy that cannot be read (corrupt store,
      // platform channel hiccup) must not strand the page on the
      // skeleton — the fresh read below is the real answer anyway.
      ProfileModel? cached;
      try {
        cached = await widget.repository.cachedOwnProfile();
      } catch (_) {
        cached = null;
      }
      if (!current()) return;
      if (cached != null && _profile == null) {
        _adoptProfile(cached, stale: true);
      }
    }
    if (!current()) return;
    setState(() {
      _loading = _profile == null;
      _error = null;
    });

    // Two attempts: a cold start can lose the first one to a slow handshake
    // without anything being wrong with the account.
    for (var attempt = 0; attempt < 2; attempt++) {
      try {
        final profile = await widget.repository.loadOwnProfile();
        if (!current()) return;
        _adoptProfile(profile, stale: false);
        break;
      } catch (error) {
        if (!current()) return;
        if (attempt == 0) {
          await Future<void>.delayed(const Duration(milliseconds: 400));
          if (!current()) return;
          continue;
        }
        // Both attempts failed. A profile already on screen stays, but
        // marked stale so the member knows it may be out of date —
        // a silent failure used to leave it looking freshly loaded.
        // Only an account with no copy at all is shown the error.
        setState(() {
          _error = _profile == null ? error : null;
          if (_profile != null) {
            _stale = true;
            _staleRefreshFailed = true;
          }
        });
      }
    }
    if (mounted && generation == _profileGeneration) {
      setState(() => _loading = false);
    }
  }

  Future<void> _showTakers(QuizModel quiz) async {
    if (_sheetOpening) return;
    _sheetOpening = true;
    try {
      await QsSheet.show<void>(context,
          builder: (_) =>
              QuizTakersSheet(repository: widget.repository, quiz: quiz));
    } finally {
      _sheetOpening = false;
    }
  }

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
                child: Text(
                    homeStaleBannerText(refreshFailed: _staleRefreshFailed),
                    maxLines: 2,
                    style: QsType.micro(t)),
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
                onRefresh: _refreshHome,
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
  /// Owned here, not by the field: the header items shift when the
  /// continue rail hides on the first keystroke or the coupon strip
  /// arrives, and a field without a controller lost its text (and
  /// focus) to that rebuild.
  final TextEditingController _searchController = TextEditingController();
  String _query = '';
  String _category = 'الكل';
  bool _searchOpen = false;

  /// The server's answer to the current query and category, null while none is
  /// active. Nothing is filtered here: the numbers and the rows both come back.
  List<QuizModel>? _results;
  bool _searching = false;

  /// True between a keystroke and the debounced request actually
  /// leaving: the empty state must not flash before the server was
  /// even asked.
  bool _searchPending = false;
  String? _searchError;
  Timer? _debounce;
  int _generation = 0;

  @override
  void didUpdateWidget(covariant HomeDashboardView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.profile.id != widget.profile.id) {
      // A different member: nothing of the previous member's search
      // survives — not the query, the category, or results still in
      // flight (the generation bump drops their answers).
      _debounce?.cancel();
      _generation++;
      _query = '';
      _category = 'الكل';
      _searchOpen = false;
      _results = null;
      _searching = false;
      _searchPending = false;
      _searchError = null;
      _searchController.clear();
      return;
    }
    if (!identical(oldWidget.profile, widget.profile)) {
      // A refreshed profile for the same member. A selected category
      // the member's quizzes no longer carry left no chip selected
      // while the page stayed filtered by it; fall back to «الكل».
      // And results already on screen predate the refresh the member
      // just asked for, so an active search is asked again instead
      // of keeping rows the refresh may have deleted or renamed.
      // Fields only, no setState: the rebuild carrying the new
      // profile draws them.
      final categories = homeDashboardStats(
              homeDedupeQuizzesById(widget.profile.createdQuizzes))
          .categories;
      if (!categories.contains(_category)) _category = 'الكل';
      if (_active) {
        _debounce?.cancel();
        _generation++;
        _results = null;
        _searching = false;
        _searchPending = true;
        _searchError = null;
        _debounce = Timer(const Duration(milliseconds: 350), _runSearch);
      }
    }
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _searchController.dispose();
    super.dispose();
  }

  /// Double-tap guard for the doors that leave this page: the
  /// callbacks return nothing to await, so a repeat of the same door
  /// inside a short window is the same tap landing twice. Keyed by
  /// target — one shared timestamp swallowed a different door tapped
  /// right after the first (create, then a quiz card on return).
  final HomeActionGate _actionGate = HomeActionGate();

  void _openQuiz(String id) {
    // The trimmed id is the quiz's id; a padded row opened
    // «رقم الاختبار غير صحيح», and a blank one opened nothing real.
    final trimmed = id.trim();
    if (trimmed.isEmpty) return;
    if (_actionGate.claim('open:$trimmed', DateTime.now())) {
      widget.onOpenQuiz?.call(trimmed);
    }
  }

  void _createQuiz() {
    if (_actionGate.claim('create', DateTime.now())) {
      widget.onCreateQuiz?.call();
    }
  }

  void _showTakers(QuizModel quiz) {
    if (_actionGate.claim('takers:${quiz.id}', DateTime.now())) {
      widget.onShowTakers(quiz);
    }
  }

  bool get _active => _query.trim().isNotEmpty || _category != 'الكل';

  /// Hiding the field clears its query too: a hidden-but-active search
  /// left the page filtered by words the member could no longer see
  /// (and reopening showed an empty field over filtered results).
  void _toggleSearch() {
    if (_searchOpen && _query.isNotEmpty) {
      setState(() {
        _searchOpen = false;
        _query = '';
      });
      _searchController.clear();
      _scheduleSearch();
    } else {
      setState(() => _searchOpen = !_searchOpen);
    }
  }

  void _onQueryChanged(String value) {
    if (value == _query) return;
    setState(() => _query = value);
    _scheduleSearch();
  }

  void _onCategoryChanged(String value) {
    // Tapping the already-selected chip fired a fresh server search
    // for the answer already on screen.
    if (value == _category) return;
    setState(() => _category = value);
    _scheduleSearch();
  }

  /// The search error state's retry: one read at a time, and never
  /// while a debounced read is already on its way.
  void _retrySearch() {
    if (_searching || _searchPending || !_active) return;
    unawaited(_runSearch());
  }

  void _scheduleSearch() {
    _debounce?.cancel();
    // Every change or clear invalidates any answer still in flight:
    // bumping only when a search starts let a stale response land
    // under the new query (or after the query was cleared).
    _generation++;
    if (!_active) {
      setState(() {
        _results = null;
        _searching = false;
        _searchPending = false;
        _searchError = null;
      });
      return;
    }
    setState(() {
      _searchPending = true;
      _searchError = null;
      // The previous query's rows leave with the previous query:
      // keeping them under the new words showed stale results as if
      // they answered what was just typed.
      _results = null;
    });
    _debounce = Timer(const Duration(milliseconds: 350), _runSearch);
  }

  Future<void> _runSearch() async {
    final search = widget.onSearch;
    if (search == null) {
      // No server door wired: say so instead of leaving «بندوّر على
      // السيرفر…» (and the suppressed empty state) up forever.
      if (!mounted) return;
      setState(() {
        _searching = false;
        _searchPending = false;
        _searchError = 'مش قادرين ندوّر على السيرفر دلوقتي. جرّب تاني.';
      });
      return;
    }
    final generation = ++_generation;
    // Captured at departure: the answer is only shown if the query,
    // category and account it left for are still the ones on screen.
    final query = _query.trim();
    final category = _category == 'الكل' ? '' : _category;
    final profileId = widget.profile.id;
    bool current() =>
        mounted && generation == _generation && widget.profile.id == profileId;
    setState(() {
      _searching = true;
      _searchPending = false;
      _searchError = null;
    });
    try {
      final rows = await search(search: query, category: category);
      if (!current()) return;
      setState(() {
        _results = homeDedupeQuizzesById(rows);
        _searching = false;
      });
    } catch (error) {
      if (!current()) return;
      setState(() {
        _searching = false;
        // The server's own reason when it gave one; a generic line
        // for every cause hid an expired session behind «try again».
        _searchError = homeSearchErrorText(error);
      });
    }
  }

  // Derived lists/stats, memoised on the profile object: build() runs
  // on every keystroke and setState, and refolding/refiltering/resorting
  // the whole quiz list each time was synchronous work on the frame.
  // The greeting's accuracy fold rides the same memo: completions can
  // run to hundreds of rows and the greeting rebuilds with the page.
  ProfileModel? _derivedFor;
  List<QuizModel> _ownQuizzesCache = const [];
  List<String> _categoriesCache = const [];
  List<QuizModel> _continueCache = const [];
  int _totalQuestionsCache = 0;
  int _totalPlaysCache = 0;
  double _averageRatingCache = 0;
  bool _hasAccuracyCache = false;
  int _accuracyCache = 0;
  String? _visibleKey;
  List<QuizModel> _visibleCache = const [];

  void _derive(ProfileModel profile) {
    if (identical(_derivedFor, profile)) return;
    _derivedFor = profile;
    _visibleKey = null;
    _ownQuizzesCache = homeDedupeQuizzesById(profile.createdQuizzes);
    final stats = homeDashboardStats(_ownQuizzesCache);
    _categoriesCache = stats.categories;
    _continueCache = stats.continueQuizzes;
    _totalQuestionsCache = stats.totalQuestions;
    _totalPlaysCache = stats.totalPlays;
    _averageRatingCache = stats.averageRating;
    _hasAccuracyCache =
        profile.completions.any((item) => item.totalQuestions > 0);
    _accuracyCache = _hasAccuracyCache ? profile.accuracy : 0;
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
    return _visibleCache = _ownQuizzesCache.where((quiz) {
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

    // Every header item carries a stable key, and the list below
    // maps keys back to indices: the continue rail hides on the
    // first search keystroke and the coupon strip can arrive late,
    // and unkeyed items shifting index rebuilt the search field
    // from scratch — text and focus gone after one letter.
    final header = <Widget>[
      QsRise(
          key: const ValueKey('home-header-greeting'),
          child: _GreetingCard(
              profile: profile,
              hasAccuracy: _hasAccuracyCache,
              accuracy: _accuracyCache,
              onRefresh: widget.onRefresh)),
      if (widget.couponStrip != null) ...[
        const SizedBox(
            key: ValueKey('home-header-coupon-gap'), height: QsSpace.md),
        QsRise(
            key: const ValueKey('home-header-coupon'),
            index: 1,
            child: widget.couponStrip!),
      ],
      const SizedBox(
          key: ValueKey('home-header-stats-gap'), height: QsSpace.lg),
      Row(
        key: const ValueKey('home-header-stats-top'),
        children: [
          Expanded(
            child: QsRise(
              index: 1,
              child: _OdometerStat(
                  value: _ownQuizzesCache.length,
                  label: 'اختبارات منشورة',
                  icon: Icons.menu_book_rounded),
            ),
          ),
          const SizedBox(width: QsSpace.sm),
          Expanded(
            child: QsRise(
              index: 2,
              child: _OdometerStat(
                  value: totalQuestions,
                  label: 'سؤال محفوظ',
                  icon: Icons.help_outline_rounded),
            ),
          ),
        ],
      ),
      const SizedBox(
          key: ValueKey('home-header-stats-mid-gap'), height: QsSpace.sm),
      Row(
        key: const ValueKey('home-header-stats-bottom'),
        children: [
          Expanded(
            child: QsRise(
              index: 3,
              child: _OdometerStat(
                  value: totalPlays,
                  label: 'مرات الحل',
                  icon: Icons.groups_rounded),
            ),
          ),
          const SizedBox(width: QsSpace.sm),
          Expanded(
            child: QsRise(
              index: 4,
              child: _OdometerStat(
                value: null,
                decimalValue: averageRating > 0 ? averageRating : null,
                label: 'متوسط التقييم',
                icon: Icons.star_rounded,
              ),
            ),
          ),
        ],
      ),
      if (!active && _ownQuizzesCache.isNotEmpty) ...[
        const SizedBox(
            key: ValueKey('home-header-continue-gap'), height: QsSpace.xl),
        QsRise(
          key: const ValueKey('home-header-continue-title'),
          index: 5,
          child: QsSectionHeader(
            title: 'كمّل من حيث وقفت',
            subtitle: 'اختباراتك الأكثر حلًا، جاهزة على طول.',
          ),
        ),
        const SizedBox(
            key: ValueKey('home-header-continue-rail-gap'), height: QsSpace.md),
        QsRise(
          key: const ValueKey('home-header-continue-rail'),
          index: 6,
          child: _ContinueRail(
            quizzes: _continueCache,
            onOpenQuiz: widget.onOpenQuiz == null ? null : _openQuiz,
          ),
        ),
      ],
      const SizedBox(
          key: ValueKey('home-header-explore-gap'), height: QsSpace.xl),
      QsRise(
        key: const ValueKey('home-header-explore-title'),
        index: 5,
        child: QsSectionHeader(title: 'استكشف اختباراتك وابدأ من هنا'),
      ),
      const SizedBox(
          key: ValueKey('home-header-actions-gap'), height: QsSpace.md),
      QsRise(
        key: const ValueKey('home-header-actions'),
        index: 6,
        child: Row(
          children: [
            Expanded(
              child: QsPrimaryButton(
                label: 'إنشاء اختبار',
                icon: Icons.auto_awesome_rounded,
                height: 46,
                onPressed: widget.onCreateQuiz == null ? null : _createQuiz,
              ),
            ),
            const SizedBox(width: QsSpace.sm),
            Expanded(
              child: QsGhostButton(
                label: _searchOpen ? 'إخفاء البحث' : 'بحث سريع',
                icon: Icons.search_rounded,
                onPressed: _toggleSearch,
              ),
            ),
          ],
        ),
      ),
      // Not AnimatedSize: inside the lazy list its render object
      // re-dirtied itself during its own layout («A RenderAnimatedSize
      // was mutated in its own performLayout») on the first frame.
      // The field rises in instead; the controller (owned above)
      // keeps text and focus across the header's index shifts.
      if (_searchOpen)
        QsRise(
          key: const ValueKey('home-header-search'),
          child: Padding(
            padding: const EdgeInsets.only(top: QsSpace.md),
            child: QsSearchField(
                controller: _searchController, onChanged: _onQueryChanged),
          ),
        )
      else
        const SizedBox(
            key: ValueKey('home-header-search'), width: double.infinity),
      const SizedBox(
          key: ValueKey('home-header-chips-gap'), height: QsSpace.md),
      QsRise(
        key: const ValueKey('home-header-chips'),
        index: 7,
        child: QsFilterChips(
          labels: _categories,
          selected: _category,
          onSelect: _onCategoryChanged,
        ),
      ),
      if (active) ...[
        const SizedBox(
            key: ValueKey('home-header-search-note-gap'), height: QsSpace.sm),
        Text(
          _searching || _searchPending
              ? 'بندوّر على السيرفر…'
              : (_searchError ??
                  'النتايج من كل الاختبارات المنشورة، مش من قايمتك.'),
          key: const ValueKey('home-header-search-note'),
          style: QsType.micro(t).copyWith(
            color: _searchError != null ? t.brick : t.inkSoft,
          ),
        ),
      ],
      const SizedBox(key: ValueKey('home-header-end-gap'), height: QsSpace.lg),
    ];
    final Widget? emptyState = !active && _ownQuizzesCache.isEmpty
        ? QsEmptyState(
            key: const ValueKey('home-empty-own'),
            icon: Icons.menu_book_rounded,
            title: 'لسه مفيش اختبارات منشورة',
            body: 'ابدأ باختبار يدوي أو ولّد واحد من ملف، وهيظهر هنا على طول.',
            action: QsPrimaryButton(
                label: 'إنشاء اختبار',
                icon: Icons.add_rounded,
                expand: false,
                onPressed: widget.onCreateQuiz == null ? null : _createQuiz),
          )
        : active && _searchError != null && !_searching && !_searchPending
            // A failed search left a blank page under the note, with
            // no way to ask again but retyping the query.
            ? QsEmptyState(
                key: const ValueKey('home-empty-search-error'),
                icon: Icons.cloud_off_rounded,
                title: 'البحث مكملش',
                // The note above names the cause; this line must not
                // invent a different one («الشبكة قطعت») under it.
                body: 'اضغط «حاول تاني» وهنسأل السيرفر من جديد.',
                action: QsPrimaryButton(
                    label: 'حاول تاني',
                    icon: Icons.refresh_rounded,
                    expand: false,
                    onPressed: _retrySearch),
              )
            : quizzes.isEmpty &&
                    !_searching &&
                    !_searchPending &&
                    _searchError == null
                ? const QsEmptyState(
                    key: ValueKey('home-empty-search'),
                    icon: Icons.search_off_rounded,
                    title: 'مفيش نتائج للبحث ده',
                    body: 'جرّب كلمة تانية أو اختار تصنيف مختلف.')
                : null;
    // Built on the first key lookup, not every build: the callback
    // runs once per existing child, and a linear indexWhere per child
    // made a long own-quiz list quadratic on every header shift.
    Map<String, int>? quizIndexById;
    return RefreshIndicator(
      onRefresh: widget.onRefresh,
      color: t.accent,
      backgroundColor: t.paperRaised,
      // Lazy: only the header and the cards near the viewport build.
      // The eager ListView built every quiz card — QsRise controller,
      // pressables, cover decode — on the first frame, however far
      // below the fold it sat.
      child: ListView.builder(
        // Always scrollable, or pull-to-refresh is dead whenever the
        // content is shorter than the screen.
        physics: const AlwaysScrollableScrollPhysics(),
        padding: EdgeInsets.fromLTRB(QsSpace.page, QsSpace.md, QsSpace.page,
            QsSpace.bottomBarClearanceFor(context)),
        itemCount: header.length + (emptyState != null ? 1 : quizzes.length),
        // Keys only preserve state across the header's index shifts
        // if the list can find where a keyed child moved to.
        findChildIndexCallback: (key) {
          if (key is! ValueKey<String>) return null;
          final headerIndex = header.indexWhere((item) => item.key == key);
          if (headerIndex >= 0) return headerIndex;
          if (emptyState != null && emptyState.key == key) {
            return header.length;
          }
          const quizPrefix = 'home-quiz-';
          if (key.value.startsWith(quizPrefix)) {
            final id = key.value.substring(quizPrefix.length);
            quizIndexById ??= {
              for (var i = 0; i < quizzes.length; i++) quizzes[i].id: i,
            };
            final quizIndex = quizIndexById![id];
            if (quizIndex != null) return header.length + quizIndex;
          }
          return null;
        },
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
                onOpen:
                    widget.onOpenQuiz == null ? null : () => _openQuiz(quiz.id),
                onShowTakers: () => _showTakers(quiz),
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
  const _GreetingCard({
    required this.profile,
    required this.hasAccuracy,
    required this.accuracy,
    required this.onRefresh,
  });

  final ProfileModel profile;

  /// Folded once per profile by the dashboard's memo, not per build.
  final bool hasAccuracy;
  final int accuracy;
  final Future<void> Function() onRefresh;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    final name = profile.name.trim();
    final greeting = name.isEmpty ? 'أهلًا بك' : 'أهلًا $name';
    return QsCard(
      borderColor: t.brass,
      padding: const EdgeInsets.all(QsSpace.lg),
      child: LayoutBuilder(
        builder: (context, constraints) {
          // On a narrow phone the avatar, the name column and the
          // mascot column compete for the same row: shrink the two
          // fixed columns before the name is squeezed to nothing.
          final compact = constraints.maxWidth < 320;
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  QsAvatar(
                    photoUrl: profile.photoUrl,
                    frameAsset: QsFrames.assetFor(profile.activeFrameId),
                    name: profile.name,
                    radius: compact ? 20 : 24,
                  ),
                  const SizedBox(width: QsSpace.sm),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        _MaskRiseWords(
                          text: greeting,
                          style: QsType.hero(t).copyWith(fontSize: 24),
                        ),
                        const SizedBox(height: 2),
                        Text('جاهز تكمل رحلتك؟',
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: QsType.small(t).copyWith(color: t.inkSoft)),
                      ],
                    ),
                  ),
                  Column(
                    children: [
                      // كوزمو بيستقبل العضو في دايرته، زي ما بيظهر في
                      // الاختبار والألعاب — نفس الشخصية في كل مكان.
                      CosmoMascot(
                          state: MascotState.welcome, size: compact ? 56 : 80),
                      const SizedBox(height: 6),
                      _RefreshButton(onRefresh: onRefresh),
                    ],
                  ),
                ],
              ),
              const SizedBox(height: QsSpace.md),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  QsPill(
                    // The profile carries only isPremium, no plan name:
                    // naming the diamond plan here mislabelled every
                    // other paid plan (and trial) as diamond.
                    label: profile.isFounder
                        ? 'حساب مؤسس'
                        : profile.isPremium
                            ? 'عضو مميز'
                            : 'الخطة المجانية',
                    icon: profile.isPremium || profile.isFounder
                        ? Icons.workspace_premium_rounded
                        : Icons.school_outlined,
                    tone: QsPillTone.brass,
                    filled: true,
                  ),
                  // Mixed Arabic/Latin/digit runs are bidi-isolated, or the
                  // percent sign lands on the wrong side («%0 دقة»). The
                  // numbers count up on entry, like the stat odometers.
                  _CountUpPill(
                    // XP never reads below zero, as on the odometers: a
                    // malformed negative row is «no XP yet», not a debt.
                    value: profile.xp < 0 ? 0 : profile.xp,
                    format: (v) => qsIsolate('$v XP'),
                    icon: Icons.bolt_rounded,
                  ),
                  // No completions yet is «no accuracy», not 0%: the profile
                  // and achievements screens already draw the dash there.
                  // Completions that carry no questions have no accuracy
                  // either: profile.accuracy reads 0 there, and «0%»
                  // would blame the member for empty rows.
                  if (!hasAccuracy)
                    const QsPill(
                        label: 'الدقة —',
                        icon: Icons.speed_rounded,
                        tone: QsPillTone.neutral)
                  else
                    _CountUpPill(
                      value: accuracy,
                      format: (v) => 'الدقة ${qsIsolate('$v%')}',
                      icon: Icons.speed_rounded,
                    ),
                ],
              ),
            ],
          );
        },
      ),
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
    // Two lines at most, like the reduced-motion Text above: the
    // animated Wrap had no cap, so a long display name wrapped line
    // after line and pushed the whole dashboard down. The full text
    // stays in the semantics label.
    final lineHeight =
        (widget.style.fontSize ?? 24) * (widget.style.height ?? 1.3);
    return Semantics(
      label: widget.text,
      child: ExcludeSemantics(
        child: ClipRect(
          child: ConstrainedBox(
            constraints: BoxConstraints(maxHeight: lineHeight * 2 + 2),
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
        // One long word must ellipsise inside the column instead of
        // overflowing the greeting row.
        child: Text(word,
            maxLines: 1, overflow: TextOverflow.ellipsis, style: widget.style),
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
  });

  final int? value;
  final double? decimalValue;
  final String label;
  final IconData icon;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    return QsPressable(
      feedbackOnly: true,
      ripple: true,
      squashX: 1.008,
      squashY: 0.985,
      child: QsCard(
        padding: const EdgeInsets.all(QsSpace.md),
        child: LayoutBuilder(
          builder: (context, constraints) => Row(
            children: [
              // Half-width tiles on a narrow phone: the icon gives
              // room back to the number and label.
              QsIconTile(
                  icon: icon, size: constraints.maxWidth < 130 ? 34 : 40),
              const SizedBox(width: QsSpace.sm),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    FittedBox(
                      fit: BoxFit.scaleDown,
                      alignment: AlignmentDirectional.centerStart,
                      child: value != null
                          ? QsOdometer(
                              value: value!,
                              style: QsType.metric(t),
                              semanticsLabel: '$label ${value!}',
                            )
                          : decimalValue != null
                              ? _CountUpText(
                                  value: decimalValue!,
                                  format: (v) =>
                                      qsIsolate(v.toStringAsFixed(1)),
                                  style: QsType.metric(t),
                                )
                              : Text('—', maxLines: 1, style: QsType.metric(t)),
                    ),
                    const SizedBox(height: 2),
                    Text(label,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: QsType.micro(t)),
                  ],
                ),
              ),
            ],
          ),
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

  /// Owned once and disposed: building a fresh CurvedAnimation in
  /// build() leaked a listener on the controller every rebuild.
  late final CurvedAnimation _turns =
      CurvedAnimation(parent: _spin, curve: QsMotion.easeEnter);
  bool _refreshing = false;

  @override
  void dispose() {
    _turns.dispose();
    _spin.dispose();
    super.dispose();
  }

  Future<void> _tap() async {
    if (_refreshing) return;
    _refreshing = true;
    if (!qsReduceMotion(context)) _spin.forward(from: 0);
    try {
      await widget.onRefresh();
    } catch (_) {
      // The failure is already on the page (error state / stale
      // banner); rethrowing here only made an unhandled async error
      // out of a tap whose result the member can already see.
    } finally {
      _refreshing = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    return QsPressable(
      borderRadius: 999,
      minHitSize: 44,
      ripple: true,
      semanticLabel: 'تحديث البيانات',
      onTap: () => unawaited(_tap()),
      child: Container(
        width: 40,
        height: 40,
        decoration: BoxDecoration(
          color: t.paperDeep,
          shape: BoxShape.circle,
          border: Border.all(color: t.line),
        ),
        child: RotationTransition(
          turns: _turns,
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
                semanticLabel:
                    'تابع ${quiz.title.trim().isEmpty ? 'اختبار بدون اسم' : quiz.title.trim()}',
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
                            quiz.category.trim().isEmpty
                                ? 'اختبار'
                                : quiz.category.trim(),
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
                      child: Text(
                          quiz.title.trim().isEmpty
                              ? 'اختبار بدون اسم'
                              : quiz.title.trim(),
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: QsType.cardTitle(t).copyWith(fontSize: 15)),
                    ),
                    Text(
                      '${qsIsolate(homeCountPhrase(quiz.totalPlays, one: 'مرة حل واحدة', two: 'مرتين حل', few: 'مرات حل', many: 'مرة حل'))} · '
                      '${qsIsolate(homeCountPhrase(quiz.questionsCount, one: 'سؤال واحد', two: 'سؤالين', few: 'أسئلة', many: 'سؤال'))}',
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
  late Future<List<TakerModel>> _takers;

  /// True while a read is in flight: a double tap on «حاول تاني»
  /// before the skeleton replaces the button fired two reads, and
  /// the loser's error landed as an unhandled async error.
  bool _readInFlight = false;

  /// Which read is the current one: a superseded read (the sheet was
  /// re-pointed at another quiz) finishing late must not clear the
  /// in-flight flag of the read that replaced it — that let a
  /// double tap on «حاول تاني» fire a second read over the new one.
  int _readGeneration = 0;

  void _startRead() {
    final generation = ++_readGeneration;
    _readInFlight = true;
    _takers = widget.repository.loadQuizTakers(widget.quiz.id);
    _takers.then((_) {
      if (generation == _readGeneration) _readInFlight = false;
    }, onError: (_) {
      if (generation == _readGeneration) _readInFlight = false;
    });
  }

  @override
  void initState() {
    super.initState();
    _startRead();
  }

  @override
  void didUpdateWidget(covariant QuizTakersSheet oldWidget) {
    super.didUpdateWidget(oldWidget);
    // A sheet re-pointed at another quiz must not keep showing the
    // previous quiz's takers under the new title.
    if (oldWidget.quiz.id != widget.quiz.id) _startRead();
  }

  void _retry() {
    if (_readInFlight) return;
    setState(_startRead);
  }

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
            Text(
                quiz.title.trim().isEmpty
                    ? 'اختبار بدون اسم'
                    : quiz.title.trim(),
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
                    final error = snapshot.error;
                    return QsEmptyState(
                      icon: Icons.cloud_off_rounded,
                      title: 'تعذر تحميل القائمة',
                      // The server's own reason when it gave one,
                      // not a generic «try again» for every cause.
                      body: error is MobileSessionException
                          ? error.message
                          : 'حاول مرة أخرى بعد لحظة.',
                      action: QsPrimaryButton(
                        label: 'حاول تاني',
                        icon: Icons.refresh_rounded,
                        expand: false,
                        onPressed: _retry,
                      ),
                    );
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
                Text(
                    taker.name.trim().isEmpty
                        ? 'عضو بدون اسم'
                        : taker.name.trim(),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: QsType.cardTitle(t).copyWith(fontSize: 14.5)),
                Text(
                    qsIsolate(homeCountPhrase(
                        homeTakerAttempts(taker.attemptsCount),
                        one: 'محاولة واحدة',
                        two: 'محاولتين',
                        few: 'محاولات',
                        many: 'محاولة')),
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
