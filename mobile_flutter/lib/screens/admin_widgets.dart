import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart' show SchedulerPhase;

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

/// The Arabic sentence for [error], or [fallback] when the exception
/// carries nothing a member should read: an empty message rendered a
/// blank error card, and a bare snake_case server code (`not_found`)
/// is a code, not a sentence — the repository translates the codes it
/// knows, so one reaching a screen untranslated must not leak raw.
/// The same goes for a whole untranslated English sentence
/// («Permission denied for table …», a JWT complaint): it carries no
/// Arabic at all, while every sentence the repository hands a screen
/// does, brand names inside it included.
String adminErrorText(Object error, String fallback) {
  if (error is! MobileSessionException) return fallback;
  final message = error.message.trim();
  if (message.isEmpty ||
      RegExp(r'^[a-z][a-z0-9_]*$').hasMatch(message) ||
      !RegExp('[\u0600-\u06FF]').hasMatch(message)) {
    return fallback;
  }
  return message;
}

/// A waiting/platform counter as it may be shown. The server counts
/// rows, so a negative value is a malformed payload, not a fact: it
/// used to print «-3 منتظر» (and be spoken that way) while the badge
/// logic hid it. Null stays null — unknown is not zero.
int? adminDisplayCount(int? count) =>
    count == null ? null : (count < 0 ? 0 : count);

/// Whether [error] is the server saying this account is not an admin:
/// the raw code before translation, or the translated sentence the
/// repository hands the screens. Forms that stay mounted after it
/// (broadcast) lock themselves on this; the guard below closes the
/// screen itself.
bool isAdminAccessLost(Object error) {
  if (error is! MobileSessionException) return false;
  // The stable code rides in `code`, not the Arabic message (see
  // adminErrorCode in the repository): reading the message alone
  // missed a demotion whose sentence was worded any other way. The
  // code is matched trimmed and lowercased — a server path answering
  // ' Forbidden ' is the same refusal, and the screens that lock
  // themselves on this must not stay live through it.
  final code = (error.code ?? '').trim().toLowerCase();
  final message = error.message.trim();
  final messageCode = message.toLowerCase();
  return code == 'admin_required' ||
      code == 'forbidden' ||
      messageCode == 'admin_required' ||
      messageCode == 'forbidden' ||
      message.startsWith('الصلاحية الإدارية مطلوبة');
}

/// Whether an admin screen opened by [ownerUid] may render its rows
/// under the repository's latest [state]. Fail-closed: no server
/// answer yet (`state == null`) is not permission, a non-admin answer
/// is not permission, an unconfirmed claim is not permission (only a
/// server answer confirms the role; the repository's unconfirmed
/// notes are revocations, so an unconfirmed «admin» state must never
/// be the thing that opens a screen), and an answer naming a
/// different account than the one that opened the screen is not
/// permission — a screen that predates the signed-in account (empty
/// owner, named state) cannot prove it belongs to them. An empty
/// state uid is the repository's transient no-uid note and does not
/// by itself revoke a named owner.
bool adminAccessRevokedFor({
  required String ownerUid,
  required ({String uid, bool isAdmin, bool confirmed})? state,
}) {
  if (state == null || !state.isAdmin || !state.confirmed) return true;
  return state.uid.isNotEmpty && state.uid != ownerUid;
}

/// The stale-queue notice: a refresh failed while rows from the last
/// good read are still on screen. The rows stay visible for context,
/// their action buttons lock, and this banner says why — silently
/// keeping actionable stale rows was the old behaviour.
class AdminStaleBanner extends StatelessWidget {
  const AdminStaleBanner({super.key, required this.onRetry, this.message});

  final VoidCallback onRetry;

  /// Overrides the stale-rows wording (access lost reads differently).
  final String? message;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    return Container(
      padding: const EdgeInsets.symmetric(
          horizontal: QsSpace.md, vertical: QsSpace.sm),
      decoration: BoxDecoration(
        color: t.paperRaised,
        borderRadius: BorderRadius.circular(QsRadius.tile),
        border: Border.all(color: t.brick),
      ),
      child: Row(
        children: [
          Icon(Icons.error_rounded, size: 20, color: t.brick),
          const SizedBox(width: QsSpace.sm),
          Expanded(
            child: Text(
              message ??
                  'التحديث فشل، فاللي شايفه من آخر قراءة ناجحة وأزراره مقفولة لحد ما التحديث ينجح.',
              style: QsType.small(t)
                  .copyWith(fontWeight: FontWeight.w800, height: 1.5),
            ),
          ),
          const SizedBox(width: QsSpace.sm),
          SizedBox(
            width: 96,
            child: QsGhostButton(
              label: 'حدّث',
              icon: Icons.refresh_rounded,
              height: 40,
              onPressed: onRetry,
            ),
          ),
        ],
      ),
    );
  }
}

/// Wraps every admin screen. The shell guards its own admin tab, but a
/// pushed admin route (overview from the profile, a queue, the essay
/// detail, the editor from discover) sits on the root navigator and
/// used to survive demotion, sign-out and account switch with its
/// loaded payment/report/essay rows still visible and tappable. This
/// guard listens to the repository's admin-access signal: the moment
/// the role is revoked — confirmed demotion, an `admin_required`
/// answer, sign-out, or another account signing in — the child is
/// replaced by a closed door and the route (with any sheet above it)
/// pops back to the shell. A screen opened while the role is already
/// known-revoked never renders its rows at all.
class AdminAccessGuard extends StatefulWidget {
  const AdminAccessGuard(
      {super.key, required this.repository, required this.child});

  final QuizSpaceRepository repository;
  final Widget child;

  @override
  State<AdminAccessGuard> createState() => _AdminAccessGuardState();
}

class _AdminAccessGuardState extends State<AdminAccessGuard> {
  /// The account that opened this screen, captured at mount. A signal
  /// naming a different account is a switch, whatever role it carries.
  late final String _ownerUid = widget.repository.currentUser?.uid ?? '';
  bool _popScheduled = false;
  bool _rechecking = false;

  bool get _revoked => adminAccessRevokedFor(
      ownerUid: _ownerUid, state: widget.repository.adminAccess.value);

  /// Only an explicit revocation (a state that says no, or names
  /// another account) pops the route. Mere unknown renders the closed
  /// door with its recheck instead of ejecting an admin whose first
  /// role answer simply has not landed yet.
  bool get _shouldPop =>
      widget.repository.adminAccess.value != null && _revoked;

  @override
  void initState() {
    super.initState();
    widget.repository.adminAccess.addListener(_onAccessChanged);
    if (_shouldPop) _schedulePop();
  }

  @override
  void didUpdateWidget(AdminAccessGuard oldWidget) {
    super.didUpdateWidget(oldWidget);
    // A rebuilt guard over a different repository (a fresh session
    // object after sign-in) kept listening to the old one's signal:
    // revocations on the live repository never reached this screen,
    // and the closed door's recheck asked the stale one. The owner
    // uid deliberately stays the account that opened the screen, so
    // a different account's confirmed role still cannot adopt it.
    if (!identical(oldWidget.repository, widget.repository)) {
      oldWidget.repository.adminAccess.removeListener(_onAccessChanged);
      widget.repository.adminAccess.addListener(_onAccessChanged);
      if (_shouldPop) _schedulePop();
    }
  }

  @override
  void dispose() {
    widget.repository.adminAccess.removeListener(_onAccessChanged);
    super.dispose();
  }

  void _onAccessChanged() {
    if (!mounted) return;
    // A role note can land while another widget is building (a
    // bootstrap finishing inside a frame); setState in that phase
    // throws and the revocation never renders. Defer to post-frame.
    if (WidgetsBinding.instance.schedulerPhase ==
        SchedulerPhase.persistentCallbacks) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) setState(() {});
      });
    } else {
      setState(() {});
    }
    if (_shouldPop) _schedulePop();
  }

  /// Pops this screen's route and anything stacked above it (a
  /// confirm/reason/receipt sheet opened from the admin screen carries
  /// the same rows), leaving unrelated routes below it alone. The
  /// shell's own admin tab is the first route: the tab itself stays
  /// (the closed-door view stands until the shell evicts it), but a
  /// sheet above it still pops — it used to survive demotion there,
  /// so a confirm sheet opened as admin could still be answered
  /// after the role was gone, and a receipt stayed readable.
  void _schedulePop() {
    if (_popScheduled) return;
    _popScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _popScheduled = false;
      if (!mounted || !_shouldPop) return;
      final navigator = Navigator.maybeOf(context);
      final route = ModalRoute.of(context);
      if (navigator == null || route == null) return;
      navigator.popUntil((candidate) => candidate == route);
      if (!route.isFirst && navigator.canPop()) navigator.pop();
    });
  }

  /// The closed door's retry: ask the server for the role again. A
  /// re-promotion reopens the screen in place; anything else keeps it
  /// closed, honestly.
  Future<void> _recheck() async {
    if (_rechecking) return;
    // Captured before the await: a profile read for the account that
    // asked must never be noted as the role of whoever signed in
    // while it was in flight.
    final uid = widget.repository.currentUser?.uid ?? '';
    setState(() => _rechecking = true);
    try {
      final profile = await widget.repository.loadOwnProfile();
      if ((widget.repository.currentUser?.uid ?? '') == uid) {
        widget.repository.noteAdminAccess(uid, profile.isAdmin);
      }
    } catch (_) {
      // Still unknown: the door stays closed and the retry stays live.
    } finally {
      if (mounted) setState(() => _rechecking = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!_revoked) return widget.child;
    return AdminQueueScaffold(
      title: 'لوحة الإدارة',
      child: Padding(
        padding: const EdgeInsets.all(QsSpace.page),
        child: QsErrorState(
          title: 'القسم ده للإدارة بس',
          body:
              'صلاحية الإدارة مش مؤكدة للحساب الحالي، فالقائمة دي اتقفلت. لو الصلاحية رجعت، حدّث التأكيد من هنا.',
          onRetry: _recheck,
          retrying: _rechecking,
        ),
      ),
    );
  }
}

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
    final shown = adminDisplayCount(count);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(child: Text(title, style: QsType.hero(t))),
            if (shown != null) ...[
              const SizedBox(width: QsSpace.sm),
              QsPill(
                label: shown == 0 ? 'لا شيء منتظر' : '$shown منتظر',
                tone: shown == 0 ? QsPillTone.brass : QsPillTone.brick,
                filled: shown != 0,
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
            // An empty fact (a blank member note, a missing email)
            // rendered as a label over nothing; say it is missing.
            child: Text(value.trim().isEmpty ? 'غير مذكور' : value,
                style: QsType.small(t).copyWith(color: t.ink, height: 1.45)),
          ),
        ],
      ),
    );
  }
}

/// One admin sheet at a time, across confirm/reason/receipt. The
/// sheets are modal once open, but a fast double tap on the button
/// behind one (approve, reject, receipt) used to stack a second copy
/// before the first had mounted: answering the top one ran the action
/// while its twin still waited underneath, ready to run it again.
/// The second call is refused as a cancel instead.
bool _adminSheetOpen = false;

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
  if (_adminSheetOpen) return false;
  _adminSheetOpen = true;
  try {
    return await _showAdminConfirm(
      context,
      title: title,
      body: body,
      confirmLabel: confirmLabel,
      icon: icon,
      danger: danger,
    );
  } finally {
    _adminSheetOpen = false;
  }
}

Future<bool> _showAdminConfirm(
  BuildContext context, {
  required String title,
  required String body,
  required String confirmLabel,
  IconData icon = Icons.verified_rounded,
  bool danger = false,
}) async {
  // One answer only: a double tap used to pop the sheet and then the
  // admin screen under it.
  var answered = false;
  void answer(BuildContext sheetContext, bool value) {
    if (answered) return;
    answered = true;
    Navigator.of(sheetContext).pop(value);
  }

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
              onPressed: () => answer(sheetContext, true),
            ),
            const SizedBox(height: QsSpace.sm),
            QsGhostButton(
              label: 'إلغاء',
              onPressed: () => answer(sheetContext, false),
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
}) async {
  if (_adminSheetOpen) return null;
  _adminSheetOpen = true;
  try {
    return await QsSheet.show<String>(
      context,
      builder: (_) => _AdminReasonSheet(
        title: title,
        body: body,
        confirmLabel: confirmLabel,
        hint: hint,
      ),
    );
  } finally {
    _adminSheetOpen = false;
  }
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

  /// One answer only, like the confirm sheet: the second tap of a
  /// double tap must not pop the queue under the sheet.
  bool _answered = false;

  void _answer(String? value) {
    if (_answered) return;
    _answered = true;
    Navigator.of(context).pop(value);
  }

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
                        : () => _answer(value.text.trim()),
                  ),
                ],
              ),
            ),
            const SizedBox(height: QsSpace.sm),
            QsGhostButton(
              label: 'إلغاء',
              onPressed: () => _answer(null),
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
  // Claimed before the fetch, not when the sheet mounts: a double
  // tap fetched twice and stacked two receipt sheets.
  if (_adminSheetOpen) return;
  _adminSheetOpen = true;
  try {
    await _showAdminReceipt(context,
        repository: repository, kind: kind, id: id, title: title);
  } finally {
    _adminSheetOpen = false;
  }
}

Future<void> _showAdminReceipt(
  BuildContext context, {
  required QuizSpaceRepository repository,
  required String kind,
  required String id,
  required String title,
}) async {
  final ownerUid = repository.currentUser?.uid ?? '';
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
  // The fetch outlived the role (demotion, sign-out, account switch)
  // while the route itself could not pop: a payment receipt does not
  // open for whoever holds the phone now.
  if ((repository.currentUser?.uid ?? '') != ownerUid ||
      adminAccessRevokedFor(
          ownerUid: ownerUid, state: repository.adminAccess.value)) {
    adminSnack(context,
        'الصلاحية الإدارية مش مؤكدة للحساب الحالي، فالإيصال ما اتفتحش.');
    return;
  }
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

/// Decodes a `data:image/...;base64,` receipt, or null when it is
/// not one this viewer can honestly show. The stored value is server
/// data: it arrives with line breaks, URL-safe alphabets and missing
/// padding from some upload paths (all of which the strict decoder
/// rejected as a broken image), as an SVG the raster viewer cannot
/// draw, as a percent-encoded payload with no `;base64` marker, and —
/// worst — at a size no phone should decode into memory. Each of
/// those reads as the broken-image note instead of a crash or a
/// multi-megabyte decode on every rebuild.
Uint8List? decodeAdminReceiptDataUrl(String receipt) {
  const maxBytes = 12 * 1024 * 1024;
  final value = receipt.trim();
  if (!value.toLowerCase().startsWith('data:image/')) return null;
  final comma = value.indexOf(',');
  if (comma < 0) return null;
  final header = value.substring(5, comma).toLowerCase();
  if (!header.endsWith(';base64')) return null;
  if (header.split(';').first == 'image/svg+xml') return null;
  var payload = value
      .substring(comma + 1)
      .replaceAll(RegExp(r'\s'), '')
      .replaceAll('-', '+')
      .replaceAll('_', '/');
  if (payload.isEmpty || payload.length > ((maxBytes + 2) ~/ 3) * 4) {
    return null;
  }
  final remainder = payload.length % 4;
  if (remainder == 1) return null;
  if (remainder != 0) {
    payload = payload.padRight(payload.length + 4 - remainder, '=');
  }
  try {
    final bytes = base64Decode(payload);
    return bytes.isEmpty || bytes.length > maxBytes ? null : bytes;
  } catch (_) {
    return null;
  }
}

class _ReceiptImage extends StatefulWidget {
  const _ReceiptImage({required this.receipt});

  final String receipt;

  @override
  State<_ReceiptImage> createState() => _ReceiptImageState();
}

class _ReceiptImageState extends State<_ReceiptImage> {
  /// Decoded once at mount: decoding in build re-ran base64 over the
  /// whole receipt on every rebuild (zoom, theme, keyboard).
  late final Uint8List? _bytes = decodeAdminReceiptDataUrl(widget.receipt);

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    final receipt = widget.receipt.trim();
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
    if (receipt.toLowerCase().startsWith('data:')) {
      final bytes = _bytes;
      if (bytes == null) return broken();
      return Image.memory(bytes,
          fit: BoxFit.contain, errorBuilder: (_, __, ___) => broken());
    }
    if (isAdminReceiptUrl(receipt)) {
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

/// A receipt image URL the admin viewer may fetch: https only. The
/// stored value is server data, and a plain-http receipt would travel
/// (and could be swapped) in the clear; anything else — http, a
/// lookalike scheme, a relative path — renders the honest broken-image
/// note instead of fetching. Data URLs are handled by the viewer
/// itself and are not URLs for this check.
bool isAdminReceiptUrl(String receipt) {
  final uri = Uri.tryParse(receipt.trim());
  return uri != null &&
      uri.scheme == 'https' &&
      uri.host.isNotEmpty &&
      uri.userInfo.isEmpty;
}
