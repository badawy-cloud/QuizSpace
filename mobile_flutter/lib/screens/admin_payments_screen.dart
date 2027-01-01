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

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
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
      if (mounted) {
        setState(() {
          _requests = results[0] as List<AdminPaymentRequest>;
          _orders = results[1] as List<AdminStoreOrder>;
          _error = null;
          _stale = false;
        });
      }
    } catch (error) {
      if (mounted) {
        setState(() {
          _error = adminErrorText(error,
              'تعذر تحميل طلبات الدفع. اسحب لتحت أو اضغط إعادة المحاولة.');
          // Rows on screen are now stale, not current: lock their
          // buttons instead of silently keeping them actionable.
          _stale = _requests.isNotEmpty || _orders.isNotEmpty;
        });
      }
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _approvePayment(AdminPaymentRequest request) async {
    final confirmed = await showAdminConfirm(
      context,
      title: 'قبول طلب الاشتراك؟',
      body: request.isTrial
          ? 'هيتفعّل لـ${request.name} تجربة «${request.planName}» لمدة ${request.trialDays} يوم من دلوقتي، زي قبول الموقع بالظبط.'
          : 'هيتفعّل اشتراك «${request.planName}» لـ${request.name} من دلوقتي. اتأكدت من الإيصال والمبلغ؟',
      confirmLabel: 'اقبل وفعّل',
      icon: Icons.verified_rounded,
    );
    if (!confirmed || !mounted) return;
    setState(() => _busy.add(request.id));
    try {
      await widget.repository.approveAdminPayment(request.id);
      if (!mounted) return;
      setState(() => _requests = _requests
          .where((row) => row.id != request.id)
          .toList(growable: false));
      adminSnack(context, 'اتقبل الطلب واتفعّل اشتراك ${request.name}.');
    } catch (error) {
      if (mounted) {
        adminSnack(context,
            adminErrorText(error, 'تعذر قبول الطلب دلوقتي. جرّب تاني.'));
      }
    } finally {
      if (mounted) setState(() => _busy.remove(request.id));
    }
  }

  Future<void> _rejectPayment(AdminPaymentRequest request) async {
    final reason = await showAdminReason(
      context,
      title: 'رفض طلب الاشتراك',
      body:
          'السبب هيوصل لـ${request.name} في إشعار، وهيتسجل على الطلب. اكتبه واضح عشان يعرف يصلّح إيه.',
      confirmLabel: 'ارفض الطلب',
      hint: 'مثال: الإيصال مش واضح أو المبلغ ناقص',
    );
    if (reason == null || !mounted) return;
    setState(() => _busy.add(request.id));
    try {
      await widget.repository.rejectAdminPayment(request.id, reason);
      if (!mounted) return;
      setState(() => _requests = _requests
          .where((row) => row.id != request.id)
          .toList(growable: false));
      adminSnack(context, 'اترفض الطلب ووصل السبب لـ${request.name}.');
    } catch (error) {
      if (mounted) {
        adminSnack(context,
            adminErrorText(error, 'تعذر رفض الطلب دلوقتي. جرّب تاني.'));
      }
    } finally {
      if (mounted) setState(() => _busy.remove(request.id));
    }
  }

  Future<void> _reviewOrder(AdminStoreOrder order, bool approve) async {
    if (approve) {
      final confirmed = await showAdminConfirm(
        context,
        title: 'قبول طلب المتجر؟',
        body:
            'هيتضاف ${order.amountPoints} نقطة لحساب ${order.userName.isEmpty ? 'العضو' : order.userName} فورًا مقابل ${order.amountEgp} ج.م. اتأكدت من التحويل؟',
        confirmLabel: 'اقبل وضيف النقاط',
        icon: Icons.verified_rounded,
      );
      if (!confirmed || !mounted) return;
      setState(() => _busy.add(order.id));
      try {
        final points = await widget.repository
            .reviewAdminStoreOrder(orderId: order.id, approve: true);
        if (!mounted) return;
        setState(() => _orders =
            _orders.where((row) => row.id != order.id).toList(growable: false));
        adminSnack(
            context,
            points == null
                ? 'اتقبل طلب المتجر واتضافت النقاط.'
                : 'اتقبل الطلب واتضاف $points نقطة.');
      } catch (error) {
        if (mounted) {
          adminSnack(context,
              adminErrorText(error, 'تعذر قبول طلب المتجر دلوقتي. جرّب تاني.'));
        }
      } finally {
        if (mounted) setState(() => _busy.remove(order.id));
      }
      return;
    }
    final reason = await showAdminReason(
      context,
      title: 'رفض طلب المتجر',
      body: 'السبب هيتسجل على الطلب. اكتبه واضح عشان العضو يعرف المشكلة فين.',
      confirmLabel: 'ارفض الطلب',
      hint: 'مثال: رقم العملية مش مطابق للتحويل',
    );
    if (reason == null || !mounted) return;
    setState(() => _busy.add(order.id));
    try {
      await widget.repository.reviewAdminStoreOrder(
          orderId: order.id, approve: false, note: reason);
      if (!mounted) return;
      setState(() => _orders =
          _orders.where((row) => row.id != order.id).toList(growable: false));
      adminSnack(context, 'اترفض طلب المتجر واتسجل السبب.');
    } catch (error) {
      if (mounted) {
        adminSnack(context,
            adminErrorText(error, 'تعذر رفض طلب المتجر دلوقتي. جرّب تاني.'));
      }
    } finally {
      if (mounted) setState(() => _busy.remove(order.id));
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
                                busy: _busy.contains(_requests[i].id),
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
                                busy: _busy.contains(_orders[i].id),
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

String _money(double? value) {
  if (value == null) return 'مش مسجل في الطلب';
  final rounded = value == value.roundToDouble()
      ? '${value.round()}'
      : value.toStringAsFixed(2);
  return '$rounded ج.م';
}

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
                ? 'تجربة ${request.trialDays} يوم'
                : request.durationMonths == null
                    ? 'شهر (تفعيل الموقع القياسي)'
                    : request.durationMonths == 1
                        ? 'شهر واحد'
                        : '${request.durationMonths} شهر',
          ),
          if (!request.isTrial) ...[
            AdminFact(
                label: 'المبلغ',
                value: _money(request.amount ?? request.planPrice)),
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
          const SizedBox(height: QsSpace.md),
          Row(
            children: [
              Expanded(
                child: QsPrimaryButton(
                  label: 'اقبل وفعّل',
                  icon: Icons.verified_rounded,
                  height: 48,
                  busy: busy,
                  onPressed: busy || locked ? null : onApprove,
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
          AdminFact(label: 'النقاط', value: '${order.amountPoints} نقطة'),
          AdminFact(label: 'المبلغ', value: _money(order.amountEgp)),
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
          const SizedBox(height: QsSpace.md),
          Row(
            children: [
              Expanded(
                child: QsPrimaryButton(
                  label: 'اقبل وضيف',
                  icon: Icons.verified_rounded,
                  height: 48,
                  busy: busy,
                  onPressed: busy || locked ? null : onApprove,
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
