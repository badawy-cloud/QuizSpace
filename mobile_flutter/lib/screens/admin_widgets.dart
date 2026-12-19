import 'dart:convert';

import 'package:flutter/material.dart';

import '../data/quizspace_repository.dart';
import '../design/qs_motion.dart';
import '../design/qs_tokens.dart';
import '../design/qs_widgets.dart';

/// Shared chrome for the admin-on-phone queues: one scaffold shape,
/// one confirm sheet, one reason sheet, one receipt viewer — so the
/// four queues read as one desk, not four inventions.

void adminSnack(BuildContext context, String message) {
  ScaffoldMessenger.of(context).showSnackBar(
    SnackBar(content: Text(message)),
  );
}

/// Field decoration for admin forms. The theme's field radius is a
/// pill meant for one-line search boxes; a multiline admin field in
/// that shape reads as a balloon, so these carry the tile radius and
/// the brass focus edge explicitly, like the community composer.
InputDecoration adminFieldDecoration(
  QsTokens t, {
  String? label,
  String? hint,
  String? counter,
  String? error,
}) {
  OutlineInputBorder border(Color color, [double width = 1]) =>
      OutlineInputBorder(
        borderRadius: BorderRadius.circular(QsRadius.tile),
        borderSide: BorderSide(color: color, width: width),
      );
  return InputDecoration(
    labelText: label,
    hintText: hint,
    hintStyle: QsType.small(t),
    counterText: counter,
    counterStyle: QsType.micro(t),
    errorText: error,
    filled: true,
    fillColor: t.paperDeep,
    border: border(t.lineStrong),
    enabledBorder: border(t.lineStrong),
    focusedBorder: border(t.brass, 1.6),
    errorBorder: border(t.brick),
    focusedErrorBorder: border(t.brick, 1.6),
  );
}

String adminErrorText(Object error, String fallback) =>
    error is MobileSessionException ? error.message : fallback;

/// The queue page frame: paper, back at the start side, refresh.
class AdminQueueScaffold extends StatelessWidget {
  const AdminQueueScaffold({
    super.key,
    required this.title,
    required this.child,
    this.onRefresh,
  });

  final String title;
  final Widget child;
  final VoidCallback? onRefresh;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(title),
        leading: IconButton(
          onPressed: () => Navigator.of(context).maybePop(),
          tooltip: 'رجوع',
          icon: const Icon(Icons.arrow_back_rounded),
        ),
        actions: [
          if (onRefresh != null)
            IconButton(
              onPressed: onRefresh,
              tooltip: 'تحديث',
              icon: const Icon(Icons.refresh_rounded),
            ),
        ],
      ),
      body: QsPaper(child: child),
    );
  }
}

/// Shape-matched loading for a queue: hero line plus three cards.
class AdminQueueSkeleton extends StatelessWidget {
  const AdminQueueSkeleton({super.key, required this.label});

  final String label;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    return SingleChildScrollView(
      padding: const EdgeInsetsDirectional.fromSTEB(
          QsSpace.page, QsSpace.lg, QsSpace.page, 32),
      child: QsShimmer(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const QsSkeletonBox(height: 30, width: 210, radius: 12),
            const SizedBox(height: QsSpace.sm),
            const QsSkeletonBox(height: 14, radius: 7),
            const SizedBox(height: QsSpace.lg),
            const QsSkeletonBox(height: 132),
            const SizedBox(height: QsSpace.md),
            const QsSkeletonBox(height: 132),
            const SizedBox(height: QsSpace.md),
            const QsSkeletonBox(height: 132),
            const SizedBox(height: QsSpace.lg),
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                SizedBox(
                    width: 14,
                    height: 14,
                    child: CircularProgressIndicator(
                        strokeWidth: 2, color: t.accent)),
                const SizedBox(width: 8),
                Text(label, style: QsType.micro(t)),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// The queue page's one big line, plus the honest rule under it.
class AdminQueueHeader extends StatelessWidget {
  const AdminQueueHeader({
    super.key,
    required this.title,
    required this.body,
    this.count,
  });

  final String title;
  final String body;

  /// Waiting count, when known; the pill hides rather than fake a 0.
  final int? count;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(child: Text(title, style: QsType.hero(t))),
            if (count != null) ...[
              const SizedBox(width: QsSpace.sm),
              QsPill(
                label: count == 0 ? 'لا شيء منتظر' : '$count منتظر',
                tone: count == 0 ? QsPillTone.brass : QsPillTone.brick,
                filled: count != 0,
              ),
            ],
          ],
        ),
        const SizedBox(height: 6),
        Text(body, style: QsType.small(t).copyWith(height: 1.5)),
      ],
    );
  }
}

/// A labelled fact inside a queue card: «الباقة: الذهبية».
class AdminFact extends StatelessWidget {
  const AdminFact({super.key, required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    return Padding(
      padding: const EdgeInsets.only(bottom: 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 92,
            child: Text(label,
                style: QsType.micro(t).copyWith(fontWeight: FontWeight.w800)),
          ),
          Expanded(
            child: Text(value,
                style: QsType.small(t).copyWith(color: t.ink, height: 1.45)),
          ),
        ],
      ),
    );
  }
}

/// Confirm-before-it-counts sheet. Returns true only on the explicit
/// confirm tap; dismissing is a no.
Future<bool> showAdminConfirm(
  BuildContext context, {
  required String title,
  required String body,
  required String confirmLabel,
  IconData icon = Icons.verified_rounded,
  bool danger = false,
}) async {
  final result = await QsSheet.show<bool>(
    context,
    builder: (sheetContext) {
      final t = sheetContext.qs;
      return QsSheetSurface(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                QsIconTile(icon: icon, tone: danger ? t.brick : null, size: 40),
                const SizedBox(width: QsSpace.sm),
                Expanded(child: Text(title, style: QsType.cardTitle(t))),
              ],
            ),
            const SizedBox(height: QsSpace.sm),
            Text(body, style: QsType.small(t).copyWith(height: 1.55)),
            const SizedBox(height: QsSpace.md),
            QsPrimaryButton(
              label: confirmLabel,
              icon: icon,
              onPressed: () => Navigator.of(sheetContext).pop(true),
            ),
            const SizedBox(height: QsSpace.sm),
            QsGhostButton(
              label: 'إلغاء',
              onPressed: () => Navigator.of(sheetContext).pop(false),
            ),
          ],
        ),
      );
    },
  );
  return result == true;
}

/// Reason sheet for a rejection: the reason is required, travels to
/// the member, and lands in the audit record. Returns null on cancel.
Future<String?> showAdminReason(
  BuildContext context, {
  required String title,
  required String body,
  required String confirmLabel,
  required String hint,
}) {
  return QsSheet.show<String>(
    context,
    builder: (_) => _AdminReasonSheet(
      title: title,
      body: body,
      confirmLabel: confirmLabel,
      hint: hint,
    ),
  );
}

class _AdminReasonSheet extends StatefulWidget {
  const _AdminReasonSheet({
    required this.title,
    required this.body,
    required this.confirmLabel,
    required this.hint,
  });

  final String title;
  final String body;
  final String confirmLabel;
  final String hint;

  @override
  State<_AdminReasonSheet> createState() => _AdminReasonSheetState();
}

class _AdminReasonSheetState extends State<_AdminReasonSheet> {
  final TextEditingController _controller = TextEditingController();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    return QsSheetSurface(
      // The sheet surface is a decorated container, not a Material;
      // the reason field needs one above it.
      child: Material(
        type: MaterialType.transparency,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                QsIconTile(icon: Icons.cancel_rounded, tone: t.brick, size: 40),
                const SizedBox(width: QsSpace.sm),
                Expanded(child: Text(widget.title, style: QsType.cardTitle(t))),
              ],
            ),
            const SizedBox(height: QsSpace.sm),
            Text(widget.body, style: QsType.small(t).copyWith(height: 1.55)),
            const SizedBox(height: QsSpace.md),
            ValueListenableBuilder<TextEditingValue>(
              valueListenable: _controller,
              builder: (context, value, _) => Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  TextField(
                    controller: _controller,
                    maxLines: 3,
                    minLines: 2,
                    maxLength: 500,
                    autofocus: true,
                    style: QsType.body(t).copyWith(height: 1.55),
                    decoration: adminFieldDecoration(t,
                        hint: widget.hint,
                        counter:
                            qsIsolate('${value.text.trim().length} / 500')),
                  ),
                  const SizedBox(height: QsSpace.md),
                  QsPrimaryButton(
                    label: widget.confirmLabel,
                    icon: Icons.cancel_rounded,
                    onPressed: value.text.trim().isEmpty
                        ? null
                        : () => Navigator.of(context).pop(value.text.trim()),
                  ),
                ],
              ),
            ),
            const SizedBox(height: QsSpace.sm),
            QsGhostButton(
              label: 'إلغاء',
              onPressed: () => Navigator.of(context).pop(),
            ),
          ],
        ),
      ),
    );
  }
}

/// Opens one receipt image: fetched on demand through the admin
/// action, decoded when it is a data URL, zoomable in the sheet.
Future<void> showAdminReceipt(
  BuildContext context, {
  required QuizSpaceRepository repository,
  required String kind,
  required String id,
  required String title,
}) async {
  String receipt;
  try {
    receipt = await repository.loadAdminReceipt(kind, id);
  } catch (error) {
    if (context.mounted) {
      adminSnack(context,
          adminErrorText(error, 'تعذر تحميل صورة الإيصال دلوقتي. جرّب تاني.'));
    }
    return;
  }
  if (!context.mounted) return;
  await QsSheet.show<void>(
    context,
    builder: (sheetContext) {
      final t = sheetContext.qs;
      return QsSheetSurface(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                const QsIconTile(icon: Icons.receipt_long_rounded, size: 40),
                const SizedBox(width: QsSpace.sm),
                Expanded(child: Text(title, style: QsType.cardTitle(t))),
              ],
            ),
            const SizedBox(height: QsSpace.md),
            ConstrainedBox(
              constraints: BoxConstraints(
                  maxHeight: MediaQuery.sizeOf(sheetContext).height * 0.55),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(QsRadius.tile),
                child: InteractiveViewer(
                  minScale: 1,
                  maxScale: 4,
                  child: _ReceiptImage(receipt: receipt),
                ),
              ),
            ),
            const SizedBox(height: QsSpace.sm),
            Text(
              'قرّب الصورة بإصبعين للتأكد من المبلغ ورقم العملية قبل القرار.',
              style: QsType.micro(t).copyWith(height: 1.5),
            ),
            const SizedBox(height: QsSpace.md),
            QsGhostButton(
              label: 'إغلاق',
              onPressed: () => Navigator.of(sheetContext).pop(),
            ),
          ],
        ),
      );
    },
  );
}

class _ReceiptImage extends StatelessWidget {
  const _ReceiptImage({required this.receipt});

  final String receipt;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    Widget broken() => Container(
          height: 220,
          color: t.paperDeep,
          alignment: Alignment.center,
          padding: const EdgeInsets.all(QsSpace.md),
          child: Text(
            'الصورة دي مش قابلة للعرض في التطبيق. شوف الإيصال من الموقع قبل القرار.',
            textAlign: TextAlign.center,
            style: QsType.small(t).copyWith(height: 1.5),
          ),
        );
    if (receipt.startsWith('data:image/')) {
      final comma = receipt.indexOf(',');
      if (comma < 0) return broken();
      try {
        final bytes = base64Decode(receipt.substring(comma + 1));
        return Image.memory(bytes,
            fit: BoxFit.contain, errorBuilder: (_, __, ___) => broken());
      } catch (_) {
        return broken();
      }
    }
    if (receipt.startsWith('https://') || receipt.startsWith('http://')) {
      return Image.network(receipt,
          // Decoded at screen width, not at camera size. No disk cache:
          // a payment receipt does not belong in the photo cache.
          cacheWidth: (MediaQuery.sizeOf(context).width *
                  MediaQuery.devicePixelRatioOf(context))
              .ceil(),
          fit: BoxFit.contain,
          errorBuilder: (_, __, ___) => broken());
    }
    return broken();
  }
}
