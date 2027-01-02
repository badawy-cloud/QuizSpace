import 'package:flutter/material.dart';

import '../data/quizspace_repository.dart';
import '../design/qs_motion.dart';
import '../design/qs_tokens.dart';
import '../design/qs_widgets.dart';
import '../models/admin_models.dart';
import 'admin_widgets.dart';

/// Payment approvals inbox: subscription requests and store cash
/// orders in two tabs, each with its receipt one tap away. Approval
/// runs the same server RPCs as the web — plan activation, coupon
/// redemption, points credit — never a client-side status flip.
class AdminPaymentsScreen extends StatefulWidget {
  const AdminPaymentsScreen({super.key, required this.repository});

  final QuizSpaceRepository repository;

  @override
  State<AdminPaymentsScreen> createState() => _AdminPaymentsScreenState();
}

class _AdminPaymentsScreenState extends State<AdminPaymentsScreen> {
  int _tab = 0;
  List<AdminPaymentRequest> _requests = const [];
  List<AdminStoreOrder> _orders = const [];
  bool _loading = true;
  String? _error;

  /// A refresh failed over rows from the last good read: they stay for
  /// context with their buttons locked (see AdminStaleBanner).
  bool _stale = false;
  final Set<String> _busy = <String>{};

  /// Rows with a confirm/reason sheet up, claimed before the sheet:
  /// busy used to claim only after it, so a double tap (or approve +
  /// reject together) stacked sheets and both could fire.
  final Set<String> _confirming = <String>{};

  /// Only the newest load may write: a slow older refresh landing
  /// after a newer one resurrected already-processed rows.
  int _loadGeneration = 0;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final generation = ++_loadGeneration;
    final uid = widget.repository.currentUser?.uid ?? '';
    bool current() =>
        mounted &&
        generation == _loadGeneration &&
        (widget.repository.currentUser?.uid ?? '') == uid;
    if (_requests.isEmpty && _orders.isEmpty) {
      setState(() {
        _loading = true;
        _error = null;
      });
    }
    try {
      final results = await Future.wait([
        widget.repository.loadAdminPaymentsQueue(),
        widget.repository.loadAdminStoreOrdersQueue(),
      ]);
      if (current()) {
        setState(() {
          // Malformed rows (empty or duplicated id) cannot be acted
          // on safely: one busy key would lock/approve both copies.
          _requests = adminDedupeById(
              results[0] as List<AdminPaymentRequest>, (row) => row.id);
          _orders = adminDedupeById(
              results[1] as List<AdminStoreOrder>, (row) => row.id);
          _error = null;
          _stale = false;
        });
      }
    } catch (error) {
      if (current()) {
        setState(() {
          _error = adminErrorText(error,
              'تعذر تحميل طلبات الدفع. اسحب لتحت أو اضغط إعادة المحاولة.');
          // Rows on screen are now stale, not current: lock their
          // buttons instead of silently keeping them actionable.
          _stale = _requests.isNotEmpty || _orders.isNotEmpty;
        });
      }
    } finally {
      if (current()) setState(() => _loading = false);
    }
  }

  /// Claims [key] for a sheet + action, or returns null when the row
  /// must not be acted on (stale list, already busy/confirming, or a
  /// malformed empty id). Keys are tab-prefixed: a payment and a store
  /// order may share an id and must not lock each other.
  String? _claim(String key, String id) {
    if (!adminRowActionable(
        id: id,
        busy: _busy.contains(key),
        confirming: _confirming.contains(key),
        stale: _stale)) {
      return null;
    }
    setState(() => _confirming.add(key));
    return widget.repository.currentUser?.uid ?? '';
  }

  /// After a sheet: the confirm only counts if the same account still
  /// holds the screen, the list did not go stale under the sheet, and
  /// the row is still listed (not processed elsewhere meanwhile).
  bool _stillValid(String uid, bool stillListed) =>
      mounted &&
      !_stale &&
      stillListed &&
      (widget.repository.currentUser?.uid ?? '') == uid;

  Future<void> _approvePayment(AdminPaymentRequest request) async {
    if (!adminPaymentApprovable(request)) {
      adminSnack(context,
          'القبول مقفول هنا لأن بيانات الطلب ناقصة أو مش سليمة. راجعه من الموقع أو ارفضه بسبب.');
      return;
    }
    final key = 'payment:${request.id}';
    final uid = _claim(key, request.id);
    if (uid == null) return;
    try {
      final confirmed = await showAdminConfirm(
        context,
        title: 'قبول طلب الاشتراك؟',
        body: request.isTrial
            ? 'هيتفعّل لـ${request.name} تجربة «${request.planName}» ${adminTrialLabel(request.trialDays)} من دلوقتي، زي قبول الموقع بالظبط.'
            : 'هيتفعّل اشتراك «${request.planName}» لـ${request.name} من دلوقتي. اتأكدت من الإيصال والمبلغ؟',
        confirmLabel: 'اقبل وفعّل',
        icon: Icons.verified_rounded,
      );
      if (!confirmed ||
          !_stillValid(
              uid,
              _requests
                  .any((row) => adminPaymentRequestUnchanged(row, request)))) {
        return;
      }
      setState(() => _busy.add(key));
      await widget.repository.approveAdminPayment(request.id);
      // Invalidate refreshes started before the approval: their
      // snapshot still holds this row and landing after it
      // resurrected an already-activated request for a second tap.
      _loadGeneration++;
      if (!mounted || (widget.repository.currentUser?.uid ?? '') != uid) {
        return;
      }
      setState(() => _requests = _requests
          .where((row) => row.id != request.id)
          .toList(growable: false));
      adminSnack(context, 'اتقبل الطلب واتفعّل اشتراك ${request.name}.');
    } catch (error) {
      if (mounted && (widget.repository.currentUser?.uid ?? '') == uid) {
        adminSnack(context,
            adminErrorText(error, 'تعذر قبول الطلب دلوقتي. جرّب تاني.'));
      }
    } finally {
      if (mounted) {
        setState(() {
          _busy.remove(key);
          _confirming.remove(key);
        });
      }
    }
  }

  Future<void> _rejectPayment(AdminPaymentRequest request) async {
    final key = 'payment:${request.id}';
    final uid = _claim(key, request.id);
    if (uid == null) return;
    try {
      final reason = await showAdminReason(
        context,
        title: 'رفض طلب الاشتراك',
        body:
            'السبب هيوصل لـ${request.name} في إشعار، وهيتسجل على الطلب. اكتبه واضح عشان يعرف يصلّح إيه.',
        confirmLabel: 'ارفض الطلب',
        hint: 'مثال: الإيصال مش واضح أو المبلغ ناقص',
      );
      if (reason == null ||
          reason.trim().isEmpty ||
          !_stillValid(
              uid,
              _requests
                  .any((row) => adminPaymentRequestUnchanged(row, request)))) {
        return;
      }
      setState(() => _busy.add(key));
      await widget.repository.rejectAdminPayment(request.id, reason.trim());
      _loadGeneration++;
      if (!mounted || (widget.repository.currentUser?.uid ?? '') != uid) {
        return;
      }
      setState(() => _requests = _requests
          .where((row) => row.id != request.id)
          .toList(growable: false));
      adminSnack(context, 'اترفض الطلب ووصل السبب لـ${request.name}.');
    } catch (error) {
      if (mounted && (widget.repository.currentUser?.uid ?? '') == uid) {
        adminSnack(context,
            adminErrorText(error, 'تعذر رفض الطلب دلوقتي. جرّب تاني.'));
      }
    } finally {
      if (mounted) {
        setState(() {
          _busy.remove(key);
          _confirming.remove(key);
        });
      }
    }
  }

  Future<void> _reviewOrder(AdminStoreOrder order, bool approve) async {
    if (approve && !adminStoreOrderApprovable(order)) {
      adminSnack(context,
          'القبول مقفول هنا لأن بيانات الطلب ناقصة أو مش سليمة. راجعه من الموقع أو ارفضه بسبب.');
      return;
    }
    final key = 'order:${order.id}';
    final uid = _claim(key, order.id);
    if (uid == null) return;
    try {
      if (approve) {
        final confirmed = await showAdminConfirm(
          context,
          title: 'قبول طلب المتجر؟',
          body:
              'هيتضاف ${adminPointsLabel(order.amountPoints)} لحساب ${order.userName.isEmpty ? 'العضو' : order.userName} فورًا مقابل ${adminMoneyLabel(order.amountEgp)}. اتأكدت من التحويل؟',
          confirmLabel: 'اقبل وضيف النقاط',
          icon: Icons.verified_rounded,
        );
        if (!confirmed ||
            !_stillValid(uid,
                _orders.any((row) => adminStoreOrderUnchanged(row, order)))) {
          return;
        }
        setState(() => _busy.add(key));
        final points = await widget.repository
            .reviewAdminStoreOrder(orderId: order.id, approve: true);
        _loadGeneration++;
        if (!mounted || (widget.repository.currentUser?.uid ?? '') != uid) {
          return;
        }
        setState(() => _orders =
            _orders.where((row) => row.id != order.id).toList(growable: false));
        adminSnack(
            context,
            points == null || !adminSanePoints(points)
                ? 'اتقبل طلب المتجر واتضافت النقاط.'
                : 'اتقبل الطلب واتضاف $points نقطة.');
        return;
      }
      final reason = await showAdminReason(
        context,
        title: 'رفض طلب المتجر',
        body: 'السبب هيتسجل على الطلب. اكتبه واضح عشان العضو يعرف المشكلة فين.',
        confirmLabel: 'ارفض الطلب',
        hint: 'مثال: رقم العملية مش مطابق للتحويل',
      );
      if (reason == null ||
          reason.trim().isEmpty ||
          !_stillValid(uid,
              _orders.any((row) => adminStoreOrderUnchanged(row, order)))) {
        return;
      }
      setState(() => _busy.add(key));
      await widget.repository.reviewAdminStoreOrder(
          orderId: order.id, approve: false, note: reason.trim());
      _loadGeneration++;
      if (!mounted || (widget.repository.currentUser?.uid ?? '') != uid) {
        return;
      }
      setState(() => _orders =
          _orders.where((row) => row.id != order.id).toList(growable: false));
      adminSnack(context, 'اترفض طلب المتجر واتسجل السبب.');
    } catch (error) {
      if (mounted && (widget.repository.currentUser?.uid ?? '') == uid) {
        adminSnack(
            context,
            adminErrorText(
                error,
                approve
                    ? 'تعذر قبول طلب المتجر دلوقتي. جرّب تاني.'
                    : 'تعذر رفض طلب المتجر دلوقتي. جرّب تاني.'));
      }
    } finally {
      if (mounted) {
        setState(() {
          _busy.remove(key);
          _confirming.remove(key);
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return AdminAccessGuard(
        repository: widget.repository, child: _buildQueue(context));
  }

  Widget _buildQueue(BuildContext context) {
    final t = context.qs;
    return AdminQueueScaffold(
      title: 'اعتماد المدفوعات',
      onRefresh: _load,
      child: _loading && _requests.isEmpty && _orders.isEmpty
          ? const AdminQueueSkeleton(label: 'نجيب الطلبات المعلّقة…')
          : _error != null && _requests.isEmpty && _orders.isEmpty
              ? Padding(
                  padding: const EdgeInsets.all(QsSpace.page),
                  child: QsErrorState(
                    title: 'طلبات الدفع ما اتفتحتش',
                    body: _error!,
                    onRetry: _load,
                  ),
                )
              : RefreshIndicator(
                  color: t.accent,
                  backgroundColor: t.paperRaised,
                  onRefresh: _load,
                  child: ListView(
                    physics: const AlwaysScrollableScrollPhysics(),
                    padding: const EdgeInsetsDirectional.fromSTEB(
                        QsSpace.page, QsSpace.lg, QsSpace.page, 32),
                    children: [
                      QsRise(
                        index: 0,
                        child: AdminQueueHeader(
                          title: 'فلوس مستنية قرار',
                          body:
                              'طلبات اشتراك وطلبات متجر نقدية لسه ما اتراجعتش. شوف الإيصال الأول، وبعدين اقبل أو ارفض بسبب — القرار بيتنفذ على الخادم وبيتسجل باسمك.',
                          count: _requests.length + _orders.length,
                        ),
                      ),
                      if (_stale) ...[
                        const SizedBox(height: QsSpace.md),
                        AdminStaleBanner(onRetry: _load),
                      ],
                      const SizedBox(height: QsSpace.md),
                      QsRise(
                        index: 1,
                        child: QsSegmentedTabs(
                          labels: [
                            'الاشتراكات (${_requests.length})',
                            'طلبات المتجر (${_orders.length})',
                          ],
                          selectedIndex: _tab,
                          onSelect: (index) => setState(() => _tab = index),
                        ),
                      ),
                      const SizedBox(height: QsSpace.md),
                      if (_tab == 0) ...[
                        if (_requests.isEmpty)
                          const QsEmptyState(
                            icon: Icons.payments_rounded,
                            title: 'مفيش طلبات اشتراك معلّقة',
                            body:
                                'أول ما عضو يبعت طلب اشتراك بإيصال تحويل هيظهر هنا للمراجعة.',
                          )
                        else
                          for (var i = 0; i < _requests.length; i++) ...[
                            QsRise(
                              index: i + 2,
                              child: _PaymentCard(
                                request: _requests[i],
                                busy: _busy.contains(
                                        'payment:${_requests[i].id}') ||
                                    _confirming
                                        .contains('payment:${_requests[i].id}'),
                                locked: _stale,
                                onReceipt: () => showAdminReceipt(
                                  context,
                                  repository: widget.repository,
                                  kind: 'premium',
                                  id: _requests[i].id,
                                  title: 'إيصال ${_requests[i].name}',
                                ),
                                onApprove: () => _approvePayment(_requests[i]),
                                onReject: () => _rejectPayment(_requests[i]),
                              ),
                            ),
                            if (i < _requests.length - 1)
                              const SizedBox(height: QsSpace.sm),
                          ],
                      ] else ...[
                        if (_orders.isEmpty)
                          const QsEmptyState(
                            icon: Icons.storefront_rounded,
                            title: 'مفيش طلبات متجر معلّقة',
                            body:
                                'طلبات باقات النقاط المدفوعة بتحويل هتظهر هنا قبل ما النقاط تنزل في حساب العضو.',
                          )
                        else
                          for (var i = 0; i < _orders.length; i++) ...[
                            QsRise(
                              index: i + 2,
                              child: _StoreOrderCard(
                                order: _orders[i],
                                busy:
                                    _busy.contains('order:${_orders[i].id}') ||
                                        _confirming
                                            .contains('order:${_orders[i].id}'),
                                locked: _stale,
                                onReceipt: () => showAdminReceipt(
                                  context,
                                  repository: widget.repository,
                                  kind: 'store',
                                  id: _orders[i].id,
                                  title: 'إيصال طلب المتجر',
                                ),
                                onApprove: () => _reviewOrder(_orders[i], true),
                                onReject: () => _reviewOrder(_orders[i], false),
                              ),
                            ),
                            if (i < _orders.length - 1)
                              const SizedBox(height: QsSpace.sm),
                          ],
                      ],
                    ],
                  ),
                ),
    );
  }
}

/// Money for display. A malformed payload can carry NaN/Infinity
/// (double.tryParse accepts both spellings), a negative, or an absurd
/// magnitude: NaN.round() throws, and the rest would mislead the
/// admin approving against it, so all read as not recorded.
String adminMoneyLabel(double? value) {
  if (value == null || !value.isFinite || value < 0 || value > 1000000000) {
    return 'مش مسجل في الطلب';
  }
  final rounded = (value * 100).round() / 100;
  final text = rounded == rounded.roundToDouble()
      ? '${rounded.round()}'
      : rounded.toStringAsFixed(2);
  return '$text ج.م';
}

/// Whether a points figure is plausible enough to show or confirm.
bool adminSanePoints(int points) => points > 0 && points <= 10000000;

String adminPointsLabel(int points) =>
    adminSanePoints(points) ? '$points نقطة' : 'نقاط غير مسجلة';

/// Trial length for display/confirm; a non-positive or absurd value
/// is malformed, not a promise to make to the member.
String adminTrialLabel(int? days) => days != null && days > 0 && days <= 365
    ? 'لمدة $days يوم'
    : 'بمدة غير مسجلة في الطلب';

/// A row may be acted on only with a real id, no action or sheet
/// already in flight for it, and a list that is not stale.
bool adminRowActionable({
  required String id,
  required bool busy,
  required bool confirming,
  required bool stale,
}) =>
    id.trim().isNotEmpty && !busy && !confirming && !stale;

/// Drops rows with an empty id and later duplicates of an id.
List<T> adminDedupeById<T>(List<T> rows, String Function(T row) idOf) {
  final seen = <String>{};
  return rows.where((row) {
    final id = idOf(row).trim();
    return id.isNotEmpty && seen.add(id);
  }).toList(growable: false);
}

bool _adminSameMoney(double? a, double? b) =>
    a == b || (a != null && b != null && a.isNaN && b.isNaN);

/// Whether the row still listed is the row the confirm sheet
/// described. A refresh landing under the sheet could swap the
/// amount, plan or member behind the same id, and an id-only check
/// then approved figures the admin never saw.
bool adminPaymentRequestUnchanged(
        AdminPaymentRequest a, AdminPaymentRequest b) =>
    a.id == b.id &&
    a.userId == b.userId &&
    a.name == b.name &&
    a.email == b.email &&
    a.planName == b.planName &&
    a.planId == b.planId &&
    _adminSameMoney(a.planPrice, b.planPrice) &&
    _adminSameMoney(a.amount, b.amount) &&
    a.paymentMethod == b.paymentMethod &&
    a.trialDays == b.trialDays &&
    a.durationMonths == b.durationMonths &&
    a.receiptKind == b.receiptKind &&
    a.hasReceipt == b.hasReceipt;

bool adminStoreOrderUnchanged(AdminStoreOrder a, AdminStoreOrder b) =>
    a.id == b.id &&
    a.userId == b.userId &&
    a.userName == b.userName &&
    a.itemId == b.itemId &&
    a.itemName == b.itemName &&
    a.amountPoints == b.amountPoints &&
    _adminSameMoney(a.amountEgp, b.amountEgp) &&
    a.paymentMethod == b.paymentMethod &&
    a.paymentReference == b.paymentReference &&
    a.notes == b.notes &&
    a.receiptKind == b.receiptKind &&
    a.hasReceipt == b.hasReceipt;

bool _adminSaneMoney(double? value) =>
    value != null && value.isFinite && value >= 0 && value <= 1000000000;

/// Fail-closed approval gate. The card already tells the admin a
/// receipt-less subscription request must be reviewed on the web
/// before any acceptance, yet the approve button stayed live; a
/// malformed amount/trial length likewise approved figures shown
/// only as «غير مسجل». Rejection stays available either way.
bool adminPaymentApprovable(AdminPaymentRequest request) {
  if (request.id.trim().isEmpty) return false;
  if (request.isTrial) {
    final days = request.trialDays!;
    return days > 0 && days <= 365;
  }
  return request.hasReceipt &&
      _adminSaneMoney(request.amount ?? request.planPrice);
}

/// A store approval credits points against a transfer: sane points
/// and amount, plus some evidence of the transfer — a receipt, or
/// the operation reference the card says the decision rests on.
bool adminStoreOrderApprovable(AdminStoreOrder order) =>
    order.id.trim().isNotEmpty &&
    adminSanePoints(order.amountPoints) &&
    _adminSaneMoney(order.amountEgp) &&
    (order.hasReceipt || (order.paymentReference ?? '').trim().isNotEmpty);

class _PaymentCard extends StatelessWidget {
  const _PaymentCard({
    required this.request,
    required this.busy,
    this.locked = false,
    required this.onReceipt,
    required this.onApprove,
    required this.onReject,
  });

  final AdminPaymentRequest request;
  final bool busy;

  /// Stale row (refresh failed): buttons lock without a busy spinner.
  final bool locked;
  final VoidCallback onReceipt;
  final VoidCallback onApprove;
  final VoidCallback onReject;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    return QsCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              QsIconTile(
                  icon: request.isTrial
                      ? Icons.card_giftcard_rounded
                      : Icons.workspace_premium_rounded,
                  size: 40),
              const SizedBox(width: QsSpace.sm),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(request.name.isEmpty ? 'عضو' : request.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: QsType.cardTitle(t)),
                    if (request.email.isNotEmpty)
                      QsBidiText(request.email,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: QsType.micro(t)),
                  ],
                ),
              ),
              if (adminRelativeTime(request.createdAt).isNotEmpty)
                QsPill(
                    label: adminRelativeTime(request.createdAt),
                    tone: QsPillTone.neutral),
            ],
          ),
          const SizedBox(height: QsSpace.md),
          AdminFact(label: 'الباقة', value: request.planName),
          AdminFact(
            label: 'المدة',
            value: request.isTrial
                ? 'تجربة ${adminTrialLabel(request.trialDays)}'
                : request.durationMonths == null ||
                        request.durationMonths! <= 0 ||
                        request.durationMonths! > 120
                    ? 'شهر (تفعيل الموقع القياسي)'
                    : request.durationMonths == 1
                        ? 'شهر واحد'
                        : '${request.durationMonths} شهر',
          ),
          if (!request.isTrial) ...[
            AdminFact(
                label: 'المبلغ',
                value: adminMoneyLabel(request.amount ?? request.planPrice)),
            AdminFact(
                label: 'طريقة الدفع',
                value: adminPaymentMethodLabel(request.paymentMethod)),
          ],
          const SizedBox(height: QsSpace.sm),
          if (request.hasReceipt)
            QsGhostButton(
              label: 'شوف صورة الإيصال',
              icon: Icons.receipt_long_rounded,
              height: 46,
              onPressed: busy || locked ? null : onReceipt,
            )
          else
            Text(
              request.isTrial
                  ? 'طلب تجربة مجانية — مفيش إيصال، القرار على الأهلية بس والخادم بيتحقق منها.'
                  : 'مفيش صورة إيصال مرفقة بالطلب ده. راجعه من الموقع قبل أي قبول.',
              style: QsType.small(t).copyWith(height: 1.5),
            ),
          if (!adminPaymentApprovable(request)) ...[
            const SizedBox(height: QsSpace.sm),
            Text(
              'القبول مقفول هنا لحد ما بيانات الطلب تكتمل وتتأكد منها من الموقع؛ الرفض بسبب متاح.',
              style: QsType.small(t).copyWith(height: 1.5),
            ),
          ],
          const SizedBox(height: QsSpace.md),
          Row(
            children: [
              Expanded(
                child: QsPrimaryButton(
                  label: 'اقبل وفعّل',
                  icon: Icons.verified_rounded,
                  height: 48,
                  busy: busy,
                  onPressed: busy || locked || !adminPaymentApprovable(request)
                      ? null
                      : onApprove,
                ),
              ),
              const SizedBox(width: QsSpace.sm),
              Expanded(
                child: QsGhostButton(
                  label: 'ارفض بسبب',
                  icon: Icons.cancel_rounded,
                  height: 48,
                  onPressed: busy || locked ? null : onReject,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _StoreOrderCard extends StatelessWidget {
  const _StoreOrderCard({
    required this.order,
    required this.busy,
    this.locked = false,
    required this.onReceipt,
    required this.onApprove,
    required this.onReject,
  });

  final AdminStoreOrder order;
  final bool busy;

  /// Stale row (refresh failed): buttons lock without a busy spinner.
  final bool locked;
  final VoidCallback onReceipt;
  final VoidCallback onApprove;
  final VoidCallback onReject;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    return QsCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              const QsIconTile(icon: Icons.storefront_rounded, size: 40),
              const SizedBox(width: QsSpace.sm),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(order.userName.isEmpty ? 'عضو' : order.userName,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: QsType.cardTitle(t)),
                    Text(
                      order.itemName.isEmpty ? order.itemId : order.itemName,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: QsType.micro(t),
                    ),
                  ],
                ),
              ),
              if (adminRelativeTime(order.createdAt).isNotEmpty)
                QsPill(
                    label: adminRelativeTime(order.createdAt),
                    tone: QsPillTone.neutral),
            ],
          ),
          const SizedBox(height: QsSpace.md),
          AdminFact(
              label: 'النقاط', value: adminPointsLabel(order.amountPoints)),
          AdminFact(label: 'المبلغ', value: adminMoneyLabel(order.amountEgp)),
          AdminFact(
              label: 'طريقة الدفع',
              value: adminPaymentMethodLabel(order.paymentMethod)),
          if ((order.paymentReference ?? '').isNotEmpty)
            AdminFact(label: 'رقم العملية', value: order.paymentReference!),
          if (order.notes.isNotEmpty)
            AdminFact(label: 'ملاحظة العضو', value: order.notes),
          const SizedBox(height: QsSpace.sm),
          if (order.hasReceipt)
            QsGhostButton(
              label: 'شوف صورة الإيصال',
              icon: Icons.receipt_long_rounded,
              height: 46,
              onPressed: busy || locked ? null : onReceipt,
            )
          else
            Text(
              'مفيش صورة إيصال مرفقة؛ الاعتماد هنا على رقم العملية ومراجعة التحويل نفسه.',
              style: QsType.small(t).copyWith(height: 1.5),
            ),
          if (!adminStoreOrderApprovable(order)) ...[
            const SizedBox(height: QsSpace.sm),
            Text(
              'القبول مقفول هنا لحد ما بيانات الطلب تكتمل وتتأكد منها من الموقع؛ الرفض بسبب متاح.',
              style: QsType.small(t).copyWith(height: 1.5),
            ),
          ],
          const SizedBox(height: QsSpace.md),
          Row(
            children: [
              Expanded(
                child: QsPrimaryButton(
                  label: 'اقبل وضيف',
                  icon: Icons.verified_rounded,
                  height: 48,
                  busy: busy,
                  onPressed: busy || locked || !adminStoreOrderApprovable(order)
                      ? null
                      : onApprove,
                ),
              ),
              const SizedBox(width: QsSpace.sm),
              Expanded(
                child: QsGhostButton(
                  label: 'ارفض بسبب',
                  icon: Icons.cancel_rounded,
                  height: 48,
                  onPressed: busy || locked ? null : onReject,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
