// «العروض» — the published offers, and one offer by its slug.
//
// The list read never carries a coupon code (the web's rule); opening an
// offer reads it by slug, which is where the code lives. The code is
// copied from the server's answer, never typed into the app, and the
// call to action carries it into billing prefilled — the web's
// pending-offer-coupon handoff, native.
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../data/photo_cache.dart';
import '../data/quizspace_repository.dart';
import '../design/qs_motion.dart';
import '../design/qs_tokens.dart';
import '../design/qs_widgets.dart';
import '../models/parity_models.dart';
import '../widgets/parity_widgets.dart';
import 'billing_screen.dart';

/// Offers as shown: a row without a slug cannot be opened (its card
/// would be a dead door), and a duplicated slug must not print twice.
@visibleForTesting
List<OfferModel> offersShown(List<OfferModel> offers) {
  final seen = <String>{};
  return [
    for (final offer in offers)
      if (offer.slug.trim().isNotEmpty && seen.add(offer.slug.trim())) offer,
  ];
}

/// A blank server title still needs a readable card and semantic label.
@visibleForTesting
String offerTitle(OfferModel offer) =>
    offer.title.trim().isEmpty ? 'عرض من المنصة' : offer.title.trim();

/// The coupon code exactly as the server sent it, trimmed; a
/// whitespace-only code is no code, never a blank ticket to copy or
/// carry into billing. Codes are never typed into the app.
@visibleForTesting
String? offerCouponCode(OfferModel offer) {
  final code = offer.couponCode?.trim() ?? '';
  return code.isEmpty ? null : code;
}

/// Discount seal only for a real coupon discount: an absurd server
/// value (150%, 0%, negative) must not print as a live promise.
@visibleForTesting
int? offerDiscountPercent(OfferModel offer) {
  if (!offer.hasCoupon && offerCouponCode(offer) == null) return null;
  final discount = offer.discountPercent;
  if (discount == null || discount < 1 || discount > 100) return null;
  return discount;
}

class OffersScreen extends StatefulWidget {
  const OffersScreen({super.key, required this.repository});

  final QuizSpaceRepository repository;

  @override
  State<OffersScreen> createState() => _OffersScreenState();
}

class _OffersScreenState extends State<OffersScreen> {
  List<OfferModel> _offers = const [];
  bool _loading = true;
  bool _failed = false;
  bool _navBusy = false;
  int _loadGeneration = 0;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load({bool forceRefresh = false}) async {
    final generation = ++_loadGeneration;
    if (mounted) {
      setState(() {
        _loading = true;
        _failed = false;
      });
    }
    try {
      final offers =
          await widget.repository.loadOffers(forceRefresh: forceRefresh);
      if (!mounted || generation != _loadGeneration) return;
      setState(() => _offers = offers);
    } catch (_) {
      if (mounted && generation == _loadGeneration) {
        // A failed refresh must not nuke offers already on screen:
        // keep them and say the refresh failed instead.
        if (_offers.isEmpty) {
          setState(() => _failed = true);
        } else {
          _note('تعذر تحديث العروض. اللي شايفه هو آخر نسخة وصلتنا.');
        }
      }
    } finally {
      if (mounted && generation == _loadGeneration) {
        setState(() => _loading = false);
      }
    }
  }

  void _note(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _open(OfferModel offer) async {
    // One door at a time: a double tap must not stack two detail
    // screens, and a slug-less row has nowhere to go.
    if (_navBusy || offer.slug.trim().isEmpty) return;
    _navBusy = true;
    try {
      await Navigator.of(context).push(QsRoute(
        builder: (_) => OfferDetailScreen(
            repository: widget.repository, slug: offer.slug.trim()),
      ));
    } finally {
      _navBusy = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    return OffersView(
      offers: _offers,
      loading: _loading,
      failed: _failed,
      onRefresh: () => _load(forceRefresh: true),
      onOpen: _open,
    );
  }
}

/// Pure list view, renderable without a repository for capture tests.
class OffersView extends StatelessWidget {
  const OffersView({
    super.key,
    required this.offers,
    required this.loading,
    required this.failed,
    required this.onRefresh,
    required this.onOpen,
  });

  final List<OfferModel> offers;
  final bool loading;
  final bool failed;
  final Future<void> Function() onRefresh;
  final ValueChanged<OfferModel> onOpen;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    final shown = offersShown(offers);
    return QsPaper(
      child: RefreshIndicator(
        onRefresh: onRefresh,
        color: t.accent,
        backgroundColor: t.paperRaised,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(
              QsSpace.page, QsSpace.lg, QsSpace.page, QsSpace.xl),
          children: [
            ParityHeader(
              icon: Icons.local_offer_rounded,
              title: 'العروض',
              subtitle: 'عروض وخصومات المنصة، زي ما هي منشورة على الموقع.',
              trailing: shown.isNotEmpty
                  ? QsPill(
                      label: '${qsIsolate('${shown.length}')} عرض',
                      icon: Icons.local_offer_rounded,
                    )
                  : null,
            ),
            const SizedBox(height: QsSpace.lg),
            // The skeleton/error replace the list only when there is
            // no list yet: a pull-refresh keeps the offers on screen.
            if (loading && shown.isEmpty)
              const QsCatalogSkeleton(cards: 3, label: 'نجهّز العروض لك…')
            else if (failed && shown.isEmpty)
              QsErrorState(
                title: 'تعذر تحميل العروض',
                body:
                    'يمكن الاتصال أو الخدمة لسه بتتفعّل على السيرفر. اتأكد من الإنترنت وجرّب تاني.',
                onRetry: () => onRefresh(),
              )
            else if (shown.isEmpty)
              QsEmptyState(
                icon: Icons.local_offer_outlined,
                title: 'مفيش عروض منشورة دلوقتي',
                body: 'أول ما ينزل عرض جديد هيظهر هنا. جرّب تحدّث الصفحة.',
                action: QsPrimaryButton(
                  label: 'تحديث',
                  icon: Icons.refresh_rounded,
                  expand: false,
                  onPressed: () => onRefresh(),
                ),
              )
            else
              for (var i = 0; i < shown.length; i++)
                QsRise(
                  index: 1 + i.clamp(0, 5),
                  child: Padding(
                    padding: const EdgeInsets.only(bottom: QsSpace.md),
                    child: OfferCard(
                      offer: shown[i],
                      onOpen: () => onOpen(shown[i]),
                    ),
                  ),
                ),
          ],
        ),
      ),
    );
  }
}

/// One offer as a stamped paper card: image band when the offer has
/// one, discount seal, title, body, and the coupon door.
class OfferCard extends StatelessWidget {
  const OfferCard({super.key, required this.offer, required this.onOpen});

  final OfferModel offer;
  final VoidCallback onOpen;

  double get _imageHeight => switch (offer.size) {
        'large' => 180,
        'small' => 104,
        _ => 140,
      };

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    final discount = offerDiscountPercent(offer);
    final imageUrl = offer.imageUrl?.trim() ?? '';
    return QsCard(
      padding: EdgeInsets.zero,
      onTap: onOpen,
      semanticLabel: offerTitle(offer),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (imageUrl.isNotEmpty)
            ClipRRect(
              borderRadius: const BorderRadius.vertical(
                  top: Radius.circular(QsRadius.card)),
              child: Image(
                // Disk-cached like avatars/covers: a returning member
                // does not re-download the same offer art every launch.
                image: ResizeImage(CachedPhoto(imageUrl),
                    width: (MediaQuery.sizeOf(context).width *
                            MediaQuery.devicePixelRatioOf(context))
                        .ceil()),
                height: _imageHeight,
                fit: BoxFit.cover,
                errorBuilder: (_, __, ___) => const SizedBox.shrink(),
              ),
            ),
          Padding(
            padding: const EdgeInsets.all(QsSpace.md),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: Text(offerTitle(offer),
                          style: QsType.cardTitle(t)),
                    ),
                    if (discount != null) ...[
                      const SizedBox(width: QsSpace.sm),
                      QsPill(
                        label: 'خصم ${qsIsolate('$discount%')}',
                        icon: Icons.percent_rounded,
                        filled: true,
                      ),
                    ],
                  ],
                ),
                if (offer.body.trim().isNotEmpty) ...[
                  const SizedBox(height: 6),
                  Text(
                    offer.body.trim(),
                    maxLines: 3,
                    overflow: TextOverflow.ellipsis,
                    style: QsType.small(t).copyWith(height: 1.6),
                  ),
                ],
                const SizedBox(height: QsSpace.sm),
                Row(
                  children: [
                    if (offer.hasCoupon || offerCouponCode(offer) != null)
                      const QsPill(
                        label: 'فيه كوبون خصم',
                        icon: Icons.confirmation_number_outlined,
                        tone: QsPillTone.ink,
                      ),
                    const Spacer(),
                    Text(
                      'شوف العرض',
                      style: QsType.small(t).copyWith(
                        color: t.accent,
                        fontWeight: FontWeight.w900,
                      ),
                    ),
                    const SizedBox(width: 2),
                    Icon(Icons.chevron_left_rounded, size: 18, color: t.accent),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// One offer by slug — the deep-link target and the list's door. The
/// coupon code is read here, copied, or carried into billing.
class OfferDetailScreen extends StatefulWidget {
  const OfferDetailScreen(
      {super.key, required this.repository, required this.slug});

  final QuizSpaceRepository repository;
  final String slug;

  @override
  State<OfferDetailScreen> createState() => _OfferDetailScreenState();
}

class _OfferDetailScreenState extends State<OfferDetailScreen> {
  OfferModel? _offer;
  bool _loading = true;
  String? _error;
  bool _navBusy = false;
  int _loadGeneration = 0;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(OfferDetailScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    // A reused screen pointed at a new slug must not keep showing
    // (or handing out) the previous offer's coupon.
    if (oldWidget.slug != widget.slug) {
      _offer = null;
      _error = null;
      _load();
    }
  }

  Future<void> _load() async {
    final generation = ++_loadGeneration;
    if (mounted) {
      setState(() {
        _loading = true;
        _error = null;
      });
    }
    try {
      final offer = await widget.repository.loadOffer(widget.slug);
      if (!mounted || generation != _loadGeneration) return;
      setState(() => _offer = offer);
    } catch (error) {
      if (mounted && generation == _loadGeneration) {
        // A failed retry keeps the loaded offer (and its coupon)
        // instead of replacing it with a full-screen error.
        if (_offer == null) {
          setState(() => _error = arabicErrorOrFallback(
              error, 'تعذر تحميل العرض دلوقتي. جرّب تاني.'));
        } else {
          _note('تعذر تحديث العرض. اللي شايفه هو آخر نسخة وصلتنا.');
        }
      }
    } finally {
      if (mounted && generation == _loadGeneration) {
        setState(() => _loading = false);
      }
    }
  }

  void _note(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _copyCoupon(String code) async {
    final trimmed = code.trim();
    if (trimmed.isEmpty) return;
    try {
      await Clipboard.setData(ClipboardData(text: trimmed));
    } catch (_) {
      _note('تعذر نسخ الكود دلوقتي. اكتبه زي ما هو ظاهر قدامك.');
      return;
    }
    _note('اتنسخ كود الكوبون.');
  }

  Future<void> _useCoupon(String code) async {
    final trimmed = code.trim();
    // Never carry an empty code into billing, and never stack two
    // billing screens on a double tap.
    if (_navBusy || trimmed.isEmpty) return;
    _navBusy = true;
    try {
      await Navigator.of(context).push(QsRoute(
        builder: (_) => Scaffold(
          body: SafeArea(
            child: BillingScreen(
                repository: widget.repository, initialCoupon: trimmed),
          ),
        ),
      ));
    } finally {
      _navBusy = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    return Scaffold(
      backgroundColor: t.paper,
      body: SafeArea(
        child: OfferDetailView(
          offer: _offer,
          loading: _loading,
          errorMessage: _error,
          onRetry: _load,
          onCopyCoupon: _copyCoupon,
          onUseCoupon: () => _useCoupon(_offer?.couponCode ?? ''),
        ),
      ),
    );
  }
}

/// Pure detail view for captures.
class OfferDetailView extends StatelessWidget {
  const OfferDetailView({
    super.key,
    required this.offer,
    required this.loading,
    required this.errorMessage,
    required this.onRetry,
    required this.onCopyCoupon,
    required this.onUseCoupon,
  });

  final OfferModel? offer;
  final bool loading;
  final String? errorMessage;
  final Future<void> Function() onRetry;
  final ValueChanged<String> onCopyCoupon;
  final VoidCallback onUseCoupon;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    final current = offer;
    return QsPaper(
      child: ListView(
        padding: const EdgeInsets.fromLTRB(
            QsSpace.page, QsSpace.lg, QsSpace.page, QsSpace.xl),
        children: [
          const ParityBackButton(),
          const SizedBox(height: QsSpace.md),
          // Skeleton/error only before the first load lands: a
          // retry keeps the offer (and coupon) on screen.
          if (loading && current == null)
            const QsCatalogSkeleton(cards: 2, label: 'نفتح العرض…')
          else if (current == null)
            QsErrorState(
              title: 'تعذر فتح العرض',
              body: errorMessage ?? 'العرض ده مش موجود، يمكن خلص أو اتحذف.',
              onRetry: () => onRetry(),
            )
          else ...[
            QsRise(
              child: QsCard(
                padding: EdgeInsets.zero,
                borderColor: t.brass,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if ((current.imageUrl?.trim() ?? '').isNotEmpty)
                      ClipRRect(
                        borderRadius: const BorderRadius.vertical(
                            top: Radius.circular(QsRadius.card)),
                        child: Image(
                          image: ResizeImage(
                              CachedPhoto(current.imageUrl!.trim()),
                              width: (MediaQuery.sizeOf(context).width *
                                      MediaQuery.devicePixelRatioOf(context))
                                  .ceil()),
                          height: 200,
                          fit: BoxFit.cover,
                          errorBuilder: (_, __, ___) => const SizedBox.shrink(),
                        ),
                      ),
                    Padding(
                      padding: const EdgeInsets.all(QsSpace.lg),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Expanded(
                                child: Text(offerTitle(current),
                                    style:
                                        QsType.hero(t).copyWith(fontSize: 23)),
                              ),
                              if (offerDiscountPercent(current) != null) ...[
                                const SizedBox(width: QsSpace.sm),
                                QsPill(
                                  label:
                                      'خصم ${qsIsolate('${offerDiscountPercent(current)}%')}',
                                  icon: Icons.percent_rounded,
                                  filled: true,
                                ),
                              ],
                            ],
                          ),
                          if (current.body.trim().isNotEmpty) ...[
                            const SizedBox(height: QsSpace.sm),
                            Text(
                              current.body.trim(),
                              style: QsType.body(t).copyWith(height: 1.75),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: QsSpace.md),
            QsRise(
              index: 1,
              child: _CouponBlock(
                offer: current,
                onCopyCoupon: onCopyCoupon,
                onUseCoupon: onUseCoupon,
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// The coupon as a stamped ticket: dashed brass edge, the code in
/// bidi isolation, copy beside it. No code on the offer reads as a
/// plain note, never an empty ticket.
class _CouponBlock extends StatelessWidget {
  const _CouponBlock({
    required this.offer,
    required this.onCopyCoupon,
    required this.onUseCoupon,
  });

  final OfferModel offer;
  final ValueChanged<String> onCopyCoupon;
  final VoidCallback onUseCoupon;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    final code = offerCouponCode(offer);
    if (code == null) {
      return QsCard(
        child: Row(
          children: [
            QsIconTile(icon: Icons.local_offer_outlined, tone: t.inkSoft),
            const SizedBox(width: QsSpace.sm),
            Expanded(
              child: Text(
                offer.hasCoupon
                    ? 'الكوبون المرتبط بالعرض ده مش نشط دلوقتي.'
                    : 'العرض ده من غير كوبون خصم.',
                style: QsType.body(t),
              ),
            ),
          ],
        ),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          padding: const EdgeInsets.all(QsSpace.md),
          decoration: BoxDecoration(
            color: t.paperDeep,
            borderRadius: BorderRadius.circular(QsRadius.card),
            border: Border.all(color: t.brass, width: 1.4),
            boxShadow: t.hardShadow(dx: 2, dy: 2),
          ),
          child: Row(
            children: [
              QsIconTile(icon: Icons.confirmation_number_rounded),
              const SizedBox(width: QsSpace.sm),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('كود الكوبون', style: QsType.micro(t)),
                    const SizedBox(height: 2),
                    QsBidiText(
                      code,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: QsType.metric(t).copyWith(fontSize: 20),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: QsSpace.sm),
              SizedBox(
                width: 118,
                child: QsGhostButton(
                  label: 'انسخ الكود',
                  icon: Icons.copy_rounded,
                  height: 46,
                  onPressed: () => onCopyCoupon(code),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: QsSpace.md),
        QsPrimaryButton(
          label: 'استخدم الكوبون في الاشتراك',
          icon: Icons.workspace_premium_rounded,
          onPressed: onUseCoupon,
        ),
        const SizedBox(height: QsSpace.sm),
        Text(
          'الكود هيتعبّى جاهز في صفحة الاشتراكات، وهناك تشوف الخصم قبل ما تدفع.',
          textAlign: TextAlign.center,
          style: QsType.small(t),
        ),
      ],
    );
  }
}
