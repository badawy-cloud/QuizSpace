// Shared billing pieces on the paper/ink/brass sheet: the transfer
// destination card (values always from the server), the method picker,
// the receipt field, request/order status pills, and the home coupon
// strip. Used by the billing screen, the store cash sheet and home.
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

import '../design/qs_motion.dart';
import '../design/qs_tokens.dart';
import '../design/qs_widgets.dart';
import '../models/billing_models.dart';
import '../services/receipt_picker.dart';
import 'parity_widgets.dart';

/// Status pill for a premium request / store order, Arabic state worded
/// once in the models.
class BillingStatusPill extends StatelessWidget {
  const BillingStatusPill({super.key, required this.status});

  final String status;

  @override
  Widget build(BuildContext context) {
    final (icon, tone, filled) = switch (status) {
      'approved' => (Icons.check_circle_rounded, QsPillTone.ink, true),
      'rejected' || 'cancelled' => (
          Icons.cancel_rounded,
          QsPillTone.brick,
          false
        ),
      'needs_info' => (Icons.help_rounded, QsPillTone.brick, false),
      _ => (Icons.hourglass_top_rounded, QsPillTone.brass, false),
    };
    return QsPill(
      label: billingStatusLabel(status),
      icon: icon,
      tone: tone,
      filled: filled,
    );
  }
}

/// One copyable destination line: label, the value in bidi isolation,
/// copy beside it. The value is the server's, never typed in the app.
class DestinationLine extends StatelessWidget {
  const DestinationLine({
    super.key,
    required this.label,
    required this.value,
    this.onCopied,
  });

  final String label;
  final String value;
  final VoidCallback? onCopied;

  Future<void> _copy(BuildContext context) async {
    await Clipboard.setData(ClipboardData(text: value));
    onCopied?.call();
    if (!context.mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('اتنسخ $label.')),
    );
  }

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    return Container(
      padding: const EdgeInsets.symmetric(
          horizontal: QsSpace.md, vertical: QsSpace.sm),
      decoration: BoxDecoration(
        color: t.paperDeep,
        borderRadius: BorderRadius.circular(QsRadius.tile),
        border: Border.all(color: t.brass.withValues(alpha: .6)),
      ),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(label, style: QsType.micro(t)),
                const SizedBox(height: 2),
                QsBidiText(
                  value,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: QsType.body(t)
                      .copyWith(fontWeight: FontWeight.w900, fontSize: 15),
                ),
              ],
            ),
          ),
          const SizedBox(width: QsSpace.sm),
          SizedBox(
            width: 104,
            child: QsGhostButton(
              label: 'انسخ',
              icon: Icons.copy_rounded,
              height: 44,
              onPressed: () => _copy(context),
            ),
          ),
        ],
      ),
    );
  }
}

/// The chosen method's destination, or the honest note that this door is
/// not configured yet (the caller then offers the web door).
class PaymentDestinationCard extends StatelessWidget {
  const PaymentDestinationCard({
    super.key,
    required this.method,
    required this.destinations,
    required this.amountLabel,
  });

  /// instapay | vodafone (billing) — vodafone_cash reads the same.
  final String method;
  final PaymentDestinations destinations;

  /// What to transfer, already worded («٣٠٠ جنيه» style from the server
  /// amount). Empty hides the line.
  final String amountLabel;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    final isInstapay = method == 'instapay';
    if (!destinations.supports(method)) {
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
            Icon(Icons.info_outline_rounded, size: 18, color: t.brick),
            const SizedBox(width: QsSpace.xs),
            Expanded(
              child: Text(
                'وجهة التحويل لطريقة الدفع دي لسه مش مفعّلة في التطبيق. '
                'اختار طريقة تانية لو متاحة، أو كمّل الطلب على الموقع.',
                style: QsType.small(t).copyWith(color: t.ink, height: 1.6),
              ),
            ),
          ],
        ),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          amountLabel.isEmpty
              ? 'حوّل على الوجهة دي وبعدين ارفع صورة الإيصال:'
              : 'حوّل ${qsIsolate(amountLabel)} على الوجهة دي وبعدين ارفع صورة الإيصال:',
          style: QsType.small(t).copyWith(height: 1.6),
        ),
        const SizedBox(height: QsSpace.sm),
        if (isInstapay && destinations.instapayHandle.isNotEmpty)
          DestinationLine(
            label: 'حساب إنستاباي',
            value: destinations.instapayHandle,
          ),
        if (isInstapay &&
            destinations.instapayHandle.isEmpty &&
            (destinations.instapayLink?.isNotEmpty ?? false))
          DestinationLine(
            label: 'رابط إنستاباي',
            value: destinations.instapayLink!,
          ),
        if (!isInstapay && destinations.vodafoneNumber.isNotEmpty)
          DestinationLine(
            label: 'رقم فودافون كاش',
            value: destinations.vodafoneNumber,
          ),
        if (!isInstapay &&
            destinations.vodafoneNumber.isEmpty &&
            (destinations.vodafoneLink?.isNotEmpty ?? false))
          DestinationLine(
            label: 'رابط فودافون كاش',
            value: destinations.vodafoneLink!,
          ),
        if (isInstapay && (destinations.instapayLink?.isNotEmpty ?? false)) ...[
          const SizedBox(height: QsSpace.sm),
          QsGhostButton(
            label: 'افتح رابط إنستاباي',
            icon: Icons.open_in_new_rounded,
            height: 46,
            onPressed: () => _openLink(context, destinations.instapayLink!),
          ),
        ],
        if (!isInstapay &&
            (destinations.vodafoneLink?.isNotEmpty ?? false)) ...[
          const SizedBox(height: QsSpace.sm),
          QsGhostButton(
            label: 'افتح رابط فودافون كاش',
            icon: Icons.open_in_new_rounded,
            height: 46,
            onPressed: () => _openLink(context, destinations.vodafoneLink!),
          ),
        ],
      ],
    );
  }

  Future<void> _openLink(BuildContext context, String link) async {
    // Re-checked at the door, not only where the row was parsed: only an
    // https InstaPay/Vodafone link is ever handed to the browser.
    final safe = sanitizedPaymentLink(link);
    var opened = false;
    try {
      opened = safe != null &&
          await launchUrl(Uri.parse(safe),
          mode: LaunchMode.externalApplication);
    } catch (_) {
      opened = false;
    }
    if (!context.mounted || opened) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
          content: Text('مقدرناش نفتح الرابط. انسخه وافتحه من المتصفح.')),
    );
  }
}

/// InstaPay / Vodafone Cash choice as two stamped tiles. A method with
/// no configured destination stays visible but disabled with its reason,
/// never a silent dead tap.
class PaymentMethodPicker extends StatelessWidget {
  const PaymentMethodPicker({
    super.key,
    required this.method,
    required this.destinations,
    required this.onChanged,
    this.vodafoneValue = 'vodafone',
  });

  final String method;
  final PaymentDestinations destinations;
  final ValueChanged<String> onChanged;

  /// Billing stores 'vodafone'; store orders store 'vodafone_cash'.
  final String vodafoneValue;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Expanded(
          child: _MethodTile(
            label: 'إنستاباي',
            icon: Icons.account_balance_rounded,
            selected: method == 'instapay',
            enabled: destinations.hasInstapay,
            onTap: () => onChanged('instapay'),
          ),
        ),
        const SizedBox(width: QsSpace.sm),
        Expanded(
          child: _MethodTile(
            label: 'فودافون كاش',
            icon: Icons.phone_android_rounded,
            selected: method == vodafoneValue,
            enabled: destinations.hasVodafone,
            onTap: () => onChanged(vodafoneValue),
          ),
        ),
      ],
    );
  }
}

class _MethodTile extends StatelessWidget {
  const _MethodTile({
    required this.label,
    required this.icon,
    required this.selected,
    required this.enabled,
    required this.onTap,
  });

  final String label;
  final IconData icon;
  final bool selected;
  final bool enabled;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    final fg = !enabled
        ? t.inkFaint
        : selected
            ? t.onPrimary
            : t.ink;
    return QsPressable(
      borderRadius: QsRadius.tile,
      semanticLabel: enabled ? label : '$label — لسه مش مفعّل',
      onTap: enabled ? onTap : null,
      child: Container(
        padding: const EdgeInsets.symmetric(
            horizontal: QsSpace.sm, vertical: QsSpace.md),
        decoration: BoxDecoration(
          color: selected && enabled ? t.primaryFill : t.paperRaised,
          borderRadius: BorderRadius.circular(QsRadius.tile),
          border: Border.all(
            color: selected && enabled ? t.brass : t.lineStrong,
            width: selected && enabled ? 1.4 : 1,
          ),
          boxShadow: selected && enabled ? t.hardShadow(dx: 2, dy: 2) : null,
        ),
        child: Column(
          children: [
            Icon(icon, size: 22, color: fg),
            const SizedBox(height: 6),
            Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: QsType.small(t)
                  .copyWith(color: fg, fontWeight: FontWeight.w900),
            ),
            if (!enabled) ...[
              const SizedBox(height: 2),
              Text('لسه مش مفعّل',
                  style: QsType.micro(t).copyWith(color: t.inkFaint)),
            ],
          ],
        ),
      ),
    );
  }
}

/// Receipt attach field: pick, preview thumbnail, replace/remove. The
/// pick itself (caps, shrink) lives in receipt_picker.
class ReceiptField extends StatelessWidget {
  const ReceiptField({
    super.key,
    required this.receipt,
    required this.busy,
    required this.onPick,
    required this.onRemove,
    this.required = true,
  });

  final ReceiptPick? receipt;
  final bool busy;
  final VoidCallback onPick;
  final VoidCallback onRemove;
  final bool required;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    final current = receipt;
    if (current == null) {
      return QsPressable(
        borderRadius: QsRadius.tile,
        semanticLabel: 'ارفع صورة إيصال التحويل',
        onTap: busy ? null : onPick,
        child: Container(
          padding: const EdgeInsets.all(QsSpace.md),
          decoration: BoxDecoration(
            color: t.paperDeep,
            borderRadius: BorderRadius.circular(QsRadius.tile),
            border: Border.all(color: t.lineStrong),
          ),
          child: Row(
            children: [
              QsIconTile(icon: Icons.receipt_long_rounded, size: 44),
              const SizedBox(width: QsSpace.sm),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      required
                          ? 'ارفع صورة إيصال التحويل'
                          : 'ارفع صورة الإيصال (اختياري)',
                      style:
                          QsType.body(t).copyWith(fontWeight: FontWeight.w900),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      'صورة واضحة لعملية التحويل، الإدارة بتراجعها قبل التفعيل.',
                      style: QsType.micro(t).copyWith(height: 1.6),
                    ),
                  ],
                ),
              ),
              if (busy)
                SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(
                      strokeWidth: 2, color: t.accent),
                )
              else
                Icon(Icons.add_photo_alternate_rounded,
                    size: 22, color: t.accent),
            ],
          ),
        ),
      );
    }
    return Container(
      padding: const EdgeInsets.all(QsSpace.sm),
      decoration: BoxDecoration(
        color: t.paperRaised,
        borderRadius: BorderRadius.circular(QsRadius.tile),
        border: Border.all(color: t.success.withValues(alpha: .55)),
      ),
      child: Row(
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(10),
            child: Image.memory(
              current.previewBytes,
              width: 54,
              height: 54,
              // A camera receipt decoded whole for a 54dp thumb held
              // megapixels in the image cache; decode at display size.
              cacheWidth:
                  (54 * MediaQuery.devicePixelRatioOf(context)).ceil(),
              fit: BoxFit.cover,
              errorBuilder: (_, __, ___) => Container(
                width: 54,
                height: 54,
                color: t.paperDeep,
                child: Icon(Icons.receipt_long_rounded, color: t.accent),
              ),
            ),
          ),
          const SizedBox(width: QsSpace.sm),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('الإيصال جاهز',
                    style:
                        QsType.body(t).copyWith(fontWeight: FontWeight.w900)),
                const SizedBox(height: 2),
                QsBidiText(
                  current.fileName,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: QsType.micro(t),
                ),
              ],
            ),
          ),
          TextButton(
            onPressed: busy ? null : onPick,
            child: const Text('غيّر'),
          ),
          IconButton(
            tooltip: 'شيل الإيصال',
            onPressed: busy ? null : onRemove,
            icon: Icon(Icons.close_rounded, color: t.brick),
          ),
        ],
      ),
    );
  }
}

/// The home coupon strip: only rendered when the server advertises an
/// active coupon. Tap opens billing with the code prefilled; the close
/// door dismisses it (the caller persists the choice).
class CouponStrip extends StatelessWidget {
  const CouponStrip({
    super.key,
    required this.coupon,
    required this.onTap,
    required this.onDismiss,
  });

  final ActiveCoupon coupon;
  final VoidCallback onTap;
  final VoidCallback onDismiss;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    final validity = coupon.validTo == null
        ? null
        : 'صالح حتى ${parityDateLabel(coupon.validTo)}';
    return QsPressable(
      borderRadius: QsRadius.card,
      semanticLabel:
          'كوبون خصم ${coupon.percent} في المية، الكود ${coupon.code}. اضغط للاشتراك بالخصم.',
      onTap: onTap,
      child: Container(
        padding: const EdgeInsetsDirectional.fromSTEB(
            QsSpace.md, QsSpace.sm, QsSpace.xs, QsSpace.sm),
        decoration: BoxDecoration(
          color: t.isDark ? t.paperRaised : t.primaryFill,
          borderRadius: BorderRadius.circular(QsRadius.card),
          border: Border.all(color: t.brass, width: 1.4),
          boxShadow: t.hardShadow(),
        ),
        child: Row(
          children: [
            QsIconTile(icon: Icons.confirmation_number_rounded, size: 44),
            const SizedBox(width: QsSpace.sm),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  QsBidiText(
                    'خصم ${coupon.percent}%${coupon.planLabel.isEmpty ? '' : ' على ${coupon.planLabel}'}',
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: QsType.body(t).copyWith(
                      color: t.isDark ? t.ink : t.onPrimary,
                      fontWeight: FontWeight.w900,
                    ),
                  ),
                  const SizedBox(height: 2),
                  QsBidiText(
                    'الكود ${coupon.code}${validity == null ? '' : ' · $validity'}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: QsType.micro(t).copyWith(
                      color: (t.isDark ? t.inkSoft : t.onPrimary)
                          .withValues(alpha: .9),
                    ),
                  ),
                ],
              ),
            ),
            if (coupon.vip)
              const QsPill(
                  label: 'VIP',
                  icon: Icons.workspace_premium_rounded,
                  filled: true),
            IconButton(
              tooltip: 'اخفي شريط الكوبون',
              onPressed: onDismiss,
              icon: Icon(Icons.close_rounded,
                  size: 20, color: t.isDark ? t.inkSoft : t.onPrimary),
            ),
          ],
        ),
      ),
    );
  }
}

/// A request/order history row: name, amount, method, date, state pill,
/// and the admin's reject reason when there is one.
class BillingHistoryRow extends StatelessWidget {
  const BillingHistoryRow({
    super.key,
    required this.title,
    required this.status,
    this.amountLabel,
    this.methodLabel,
    this.date,
    this.note,
    this.icon = Icons.receipt_long_rounded,
  });

  final String title;
  final String status;
  final String? amountLabel;
  final String? methodLabel;
  final DateTime? date;
  final String? note;
  final IconData icon;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    final meta = [
      if (amountLabel != null && amountLabel!.isNotEmpty) amountLabel!,
      if (methodLabel != null && methodLabel!.isNotEmpty) methodLabel!,
      if (date != null) parityDateLabel(date),
    ].join(' · ');
    return QsCard(
      padding: const EdgeInsets.all(QsSpace.md),
      showShadow: false,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              QsIconTile(icon: icon, size: 40),
              const SizedBox(width: QsSpace.sm),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(title,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: QsType.body(t)
                            .copyWith(fontWeight: FontWeight.w900)),
                    if (meta.isNotEmpty) ...[
                      const SizedBox(height: 2),
                      QsBidiText(meta,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: QsType.micro(t)),
                    ],
                  ],
                ),
              ),
              const SizedBox(width: QsSpace.sm),
              BillingStatusPill(status: status),
            ],
          ),
          if (note != null && note!.trim().isNotEmpty) ...[
            const SizedBox(height: QsSpace.sm),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(
                  horizontal: QsSpace.md, vertical: QsSpace.sm),
              decoration: BoxDecoration(
                color: t.brick.withValues(alpha: t.isDark ? .16 : .10),
                borderRadius: BorderRadius.circular(QsRadius.tile),
                border: Border.all(color: t.brick.withValues(alpha: .4)),
              ),
              child: Text(note!.trim(),
                  style: QsType.small(t).copyWith(color: t.ink, height: 1.6)),
            ),
          ],
        ],
      ),
    );
  }
}

/// The web door, worded once: when a money surface cannot finish in the
/// app (unconfigured destination, migration not applied, unseeded
/// plans), this says so and opens the site's billing page.
class BillingWebDoor extends StatelessWidget {
  const BillingWebDoor({super.key, required this.reason, this.url});

  final String reason;

  /// Defaults to the site's billing route.
  final String? url;

  static const billingUrl = 'https://quiz-space.live/#/dashboard/billing';

  Future<void> _open(BuildContext context) async {
    var opened = false;
    try {
      opened = await launchUrl(Uri.parse(url ?? billingUrl),
          mode: LaunchMode.externalApplication);
    } catch (_) {
      opened = false;
    }
    if (!context.mounted || opened) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
            'مقدرناش نفتح الموقع. افتح ${qsIsolate('quiz-space.live')} من المتصفح وادخل قسم الاشتراكات.'),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    return QsCard(
      padding: const EdgeInsets.all(QsSpace.md),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              QsIconTile(icon: Icons.open_in_new_rounded, size: 40),
              const SizedBox(width: QsSpace.sm),
              Expanded(
                child:
                    Text(reason, style: QsType.small(t).copyWith(height: 1.65)),
              ),
            ],
          ),
          const SizedBox(height: QsSpace.sm),
          QsGhostButton(
            label: 'كمّل على الموقع',
            icon: Icons.open_in_new_rounded,
            height: 46,
            onPressed: () => _open(context),
          ),
        ],
      ),
    );
  }
}

/// The once-per-offer popup card: stamped offer, one door into the
/// offer, one quiet close. Shown by home for the first unseen offer.
class OfferPopupCard extends StatelessWidget {
  const OfferPopupCard({
    super.key,
    required this.title,
    required this.body,
    this.discountPercent,
    required this.onOpen,
    required this.onClose,
  });

  final String title;
  final String body;
  final int? discountPercent;
  final VoidCallback onOpen;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            QsIconTile(icon: Icons.local_offer_rounded, size: 48),
            const SizedBox(width: QsSpace.sm),
            Expanded(
              child: Text(title, style: QsType.title(t).copyWith(fontSize: 20)),
            ),
            if (discountPercent != null && discountPercent! > 0) ...[
              const SizedBox(width: QsSpace.sm),
              QsPill(
                label: 'خصم ${qsIsolate('$discountPercent%')}',
                icon: Icons.percent_rounded,
                filled: true,
              ),
            ],
          ],
        ),
        if (body.trim().isNotEmpty) ...[
          const SizedBox(height: QsSpace.sm),
          Text(body.trim(), style: QsType.small(t).copyWith(height: 1.7)),
        ],
        const SizedBox(height: QsSpace.lg),
        QsPrimaryButton(
          label: 'شوف العرض',
          icon: Icons.local_offer_rounded,
          onPressed: onOpen,
        ),
        const SizedBox(height: QsSpace.sm),
        QsGhostButton(label: 'بعدين', height: 46, onPressed: onClose),
      ],
    );
  }
}
