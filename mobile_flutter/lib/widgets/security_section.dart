// «الأمان والحساب» in settings: Firebase account facts (verification
// status, linked providers, change password with re-authentication)
// plus the unified security cards shared with the website — one TOTP
// enrollment, real device sessions, Drive backup and scheduled
// account deletion, all server-side through account-security.
import 'package:flutter/material.dart';

import '../design/qs_tokens.dart';
import '../design/qs_widgets.dart';
import '../services/account_security_api.dart';
import '../services/account_security_service.dart';
import 'account_widgets.dart';
import 'security_cards.dart';

class QsSecuritySection extends StatefulWidget {
  const QsSecuritySection({
    super.key,
    this.service = const FirebaseAccountSecurityService(),
    this.onSignOut,
    this.securityApi,
  });

  final AccountSecurityService service;

  /// Signs this device out (revoking its own session, account deletion).
  final Future<void> Function()? onSignOut;

  /// Injectable for tests.
  final AccountSecurityApi? securityApi;

  @override
  State<QsSecuritySection> createState() => _QsSecuritySectionState();
}

class _QsSecuritySectionState extends State<QsSecuritySection> {
  AccountSecurityInfo? _info;
  bool _loaded = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final info = await widget.service.snapshot();
    if (!mounted) return;
    setState(() {
      _info = info;
      _loaded = true;
    });
  }


  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    final info = _info;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const QsSectionHeader(
          title: 'الأمان والحساب',
          subtitle: 'بريدك وطريقة دخولك وكلمة المرور، من هنا على طول.',
        ),
        const SizedBox(height: QsSpace.sm),
        if (!_loaded)
          QsCard(
            padding: const EdgeInsets.all(QsSpace.md),
            child: Row(
              children: [
                SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(
                      strokeWidth: 2.2, color: t.accent),
                ),
                const SizedBox(width: QsSpace.sm),
                Text('بنقرأ بيانات الحساب...', style: QsType.small(t)),
              ],
            ),
          )
        else if (info == null)
          QsCard(
            padding: const EdgeInsets.all(QsSpace.md),
            child: Text(
              'تعذر قراءة بيانات الحساب دلوقتي. سجّل دخولك من جديد أو جرّب بعد شوية، '
              'وأدوات الأمان على الموقع شغالة زي ما هي.',
              style: QsType.small(t).copyWith(height: 1.6),
            ),
          )
        else ...[
          _AccountCard(
            info: info,
            service: widget.service,
            onInfoChanged: (next) => setState(() => _info = next),
          ),
          const SizedBox(height: QsSpace.sm),
          _AccountLinksCard(
            info: info,
            service: widget.service,
            onInfoChanged: (next) => setState(() => _info = next),
          ),
          const SizedBox(height: QsSpace.sm),
          if (info.hasPassword)
            _ChangePasswordCard(service: widget.service)
          else
            QsCard(
              padding: const EdgeInsets.all(QsSpace.md),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  QsIconTile(
                      icon: Icons.lock_outline_rounded,
                      tone: t.accent,
                      size: 38),
                  const SizedBox(width: QsSpace.sm),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('مفيش كلمة مرور للحساب ده',
                            style:
                                QsType.cardTitle(t).copyWith(fontSize: 15.5)),
                        const SizedBox(height: 2),
                        Text(
                          info.googleOnly
                              ? 'حسابك بيدخل بـ Google بس، فمفيش كلمة مرور تتغيّر هنا. '
                                  'أمان الدخول مربوط بحساب Google نفسه.'
                              : 'طريقة دخولك الحالية مش بالبريد وكلمة المرور، '
                                  'فمفيش كلمة مرور تتغيّر من هنا.',
                          style: QsType.small(t).copyWith(height: 1.6),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
        ],
        const SizedBox(height: QsSpace.sm),
        QsUnifiedSecurityCards(
          accountEmail: info?.email,
          onSignOut: widget.onSignOut,
          api: widget.securityApi,
        ),
      ],
    );
  }
}

/// Email, verification status with resend/refresh, linked providers.
class _AccountCard extends StatefulWidget {
  const _AccountCard({
    required this.info,
    required this.service,
    required this.onInfoChanged,
  });

  final AccountSecurityInfo info;
  final AccountSecurityService service;
  final ValueChanged<AccountSecurityInfo> onInfoChanged;

  @override
  State<_AccountCard> createState() => _AccountCardState();
}

class _AccountCardState extends State<_AccountCard> {
  bool _busy = false;
  String? _error;
  String? _notice;

  Future<void> _resend() async {
    setState(() {
      _busy = true;
      _error = null;
      _notice = null;
    });
    try {
      await widget.service.resendVerification();
      if (mounted) {
        setState(() => _notice =
            'اتبعتت رسالة تأكيد جديدة. افتحها واضغط رابط التفعيل، ودوّر في Spam لو مش ظاهرة.');
      }
    } on AccountSecurityException catch (error) {
      if (mounted) setState(() => _error = error.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _refresh() async {
    setState(() {
      _busy = true;
      _error = null;
      _notice = null;
    });
    try {
      final verified = await widget.service.refreshEmailVerified();
      if (!mounted) return;
      widget.onInfoChanged(AccountSecurityInfo(
        email: widget.info.email,
        emailVerified: verified,
        providerIds: widget.info.providerIds,
      ));
      setState(() => _notice = verified
          ? 'تمام، بريدك بقى مؤكّد.'
          : 'لسه مش مؤكّد. اضغط رابط التفعيل في الرسالة الأول وبعدين جرّب تاني.');
    } on AccountSecurityException catch (error) {
      if (mounted) setState(() => _error = error.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    final info = widget.info;
    final verified = info.emailVerified;
    return QsCard(
      padding: const EdgeInsets.all(QsSpace.md),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              QsIconTile(
                  icon: Icons.alternate_email_rounded,
                  tone: t.accent,
                  size: 38),
              const SizedBox(width: QsSpace.sm),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('البريد الإلكتروني',
                        style: QsType.cardTitle(t).copyWith(fontSize: 15.5)),
                    const SizedBox(height: 2),
                    if (info.email != null && info.email!.isNotEmpty)
                      QsBidiText(info.email!,
                          style: QsType.small(t).copyWith(fontSize: 13.5)),
                  ],
                ),
              ),
              _StatusChip(
                label: verified ? 'مؤكّد' : 'غير مؤكّد',
                color: verified ? t.success : t.brick,
                icon: verified
                    ? Icons.verified_outlined
                    : Icons.mark_email_unread_outlined,
              ),
            ],
          ),
          if (!verified) ...[
            const SizedBox(height: QsSpace.sm),
            Text(
              'بريدك لسه مش مؤكّد. ابعت رسالة التأكيد واضغط رابط التفعيل فيها، '
              'وبعدين اضغط «تحقّق الآن».',
              style: QsType.small(t).copyWith(height: 1.6),
            ),
          ],
          if (_error != null) ...[
            const SizedBox(height: QsSpace.sm),
            QsAccountBanner(
                text: _error!,
                color: t.brick,
                icon: Icons.error_outline_rounded),
          ],
          if (_notice != null) ...[
            const SizedBox(height: QsSpace.sm),
            QsAccountBanner(
                text: _notice!,
                color: t.success,
                icon: Icons.mark_email_read_outlined),
          ],
          if (!verified) ...[
            const SizedBox(height: QsSpace.sm),
            QsResendButton(
              label: 'إرسال رسالة التأكيد',
              enabled: !_busy,
              onResend: _resend,
            ),
            const SizedBox(height: QsSpace.sm),
            QsGhostButton(
              label: _busy ? 'بنراجع الحالة...' : 'تحقّق الآن',
              icon: Icons.refresh_rounded,
              onPressed: _busy ? null : _refresh,
            ),
          ],
          const SizedBox(height: QsSpace.md),
          Text('طرق الدخول المرتبطة',
              style: QsType.body(t)
                  .copyWith(fontSize: 13, fontWeight: FontWeight.w800)),
          const SizedBox(height: 8),
          if (info.providerIds.isEmpty)
            Text('مش ظاهرة طريقة دخول مرتبطة دلوقتي.', style: QsType.small(t))
          else
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final providerId in info.providerIds)
                  _StatusChip(
                    label: qsProviderLabel(providerId),
                    color: t.accent,
                    icon: providerId == 'google.com'
                        ? Icons.account_circle_outlined
                        : Icons.lock_outline_rounded,
                  ),
              ],
            ),
        ],
      ),
    );
  }
}

class _StatusChip extends StatelessWidget {
  const _StatusChip({
    required this.label,
    required this.color,
    required this.icon,
  });

  final String label;
  final Color color;
  final IconData icon;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: color.withValues(alpha: t.isDark ? 0.18 : 0.10),
        borderRadius: BorderRadius.circular(QsRadius.chip),
        border: Border.all(color: color.withValues(alpha: 0.45)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 15, color: color),
          const SizedBox(width: 6),
          Text(label,
              style: QsType.micro(t).copyWith(
                  fontSize: 12, fontWeight: FontWeight.w800, color: color)),
        ],
      ),
    );
  }
}

/// Change password: current + new + confirm, re-authentication under
/// the hood, the web policy checked live while typing.
class _ChangePasswordCard extends StatefulWidget {
  const _ChangePasswordCard({required this.service});

  final AccountSecurityService service;

  @override
  State<_ChangePasswordCard> createState() => _ChangePasswordCardState();
}

class _ChangePasswordCardState extends State<_ChangePasswordCard> {
  final _formKey = GlobalKey<FormState>();
  final _currentController = TextEditingController();
  final _newController = TextEditingController();
  final _confirmController = TextEditingController();
  bool _busy = false;
  bool _showPasswords = false;
  String? _error;
  String? _notice;

  @override
  void dispose() {
    _currentController.dispose();
    _newController.dispose();
    _confirmController.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (!_formKey.currentState!.validate()) return;
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() {
      _busy = true;
      _error = null;
      _notice = null;
    });
    try {
      await widget.service.changePassword(
        currentPassword: _currentController.text,
        newPassword: _newController.text,
      );
      if (!mounted) return;
      _currentController.clear();
      _newController.clear();
      _confirmController.clear();
      setState(() => _notice =
          'اتغيّرت كلمة المرور. استخدم الجديدة في تسجيل الدخول الجاي على التطبيق والموقع.');
    } on AccountSecurityException catch (error) {
      if (mounted) setState(() => _error = error.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Widget _field({
    required TextEditingController controller,
    required String label,
    required String hint,
    required String autofillHint,
    required String? Function(String?) validator,
    ValueChanged<String>? onChanged,
  }) {
    final t = context.qs;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(label,
            style: QsType.body(t)
                .copyWith(fontSize: 13, fontWeight: FontWeight.w800)),
        const SizedBox(height: 8),
        TextFormField(
          controller: controller,
          obscureText: !_showPasswords,
          textInputAction: TextInputAction.next,
          autofillHints: [autofillHint],
          enabled: !_busy,
          style: QsType.body(t).copyWith(fontSize: 15),
          decoration: InputDecoration(
            hintText: hint,
            suffixIcon: IconButton(
              tooltip:
                  _showPasswords ? 'إخفاء كلمات المرور' : 'إظهار كلمات المرور',
              onPressed: _busy
                  ? null
                  : () => setState(() => _showPasswords = !_showPasswords),
              constraints: const BoxConstraints(minWidth: 44, minHeight: 44),
              icon: Icon(
                _showPasswords
                    ? Icons.visibility_off_outlined
                    : Icons.visibility_outlined,
                color: t.inkSoft,
              ),
            ),
          ),
          validator: validator,
          onChanged: onChanged,
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    return QsCard(
      padding: const EdgeInsets.all(QsSpace.md),
      child: Form(
        key: _formKey,
        child: AutofillGroup(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  QsIconTile(
                      icon: Icons.password_rounded, tone: t.accent, size: 38),
                  const SizedBox(width: QsSpace.sm),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('تغيير كلمة المرور',
                            style:
                                QsType.cardTitle(t).copyWith(fontSize: 15.5)),
                        Text(
                            'هنطلب كلمة المرور الحالية الأول للتأكد إنك صاحب الحساب.',
                            style: QsType.micro(t).copyWith(fontSize: 12)),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: QsSpace.md),
              _field(
                controller: _currentController,
                label: 'كلمة المرور الحالية',
                hint: 'اكتب كلمة المرور الحالية',
                autofillHint: AutofillHints.password,
                validator: (value) => value == null || value.isEmpty
                    ? 'اكتب كلمة المرور الحالية الأول.'
                    : null,
              ),
              const SizedBox(height: QsSpace.md),
              _field(
                controller: _newController,
                label: 'كلمة المرور الجديدة',
                hint: qsPasswordRequirementMessage,
                autofillHint: AutofillHints.newPassword,
                validator: (value) {
                  final password = value ?? '';
                  if (!qsIsStrongPassword(password)) {
                    return qsPasswordRequirementMessage;
                  }
                  if (password == _currentController.text) {
                    return 'الجديدة زي الحالية بالظبط. اختار واحدة مختلفة.';
                  }
                  return null;
                },
                onChanged: (_) => setState(() {}),
              ),
              const SizedBox(height: QsSpace.xs),
              QsPasswordChecklist(password: _newController.text),
              const SizedBox(height: QsSpace.md),
              _field(
                controller: _confirmController,
                label: 'تأكيد كلمة المرور الجديدة',
                hint: 'اكتب الجديدة مرة تانية',
                autofillHint: AutofillHints.newPassword,
                validator: (value) => value != _newController.text
                    ? 'التأكيد مش زي كلمة المرور الجديدة. راجعهم وحاول تاني.'
                    : null,
              ),
              if (_error != null) ...[
                const SizedBox(height: QsSpace.sm),
                QsAccountBanner(
                    text: _error!,
                    color: t.brick,
                    icon: Icons.error_outline_rounded),
              ],
              if (_notice != null) ...[
                const SizedBox(height: QsSpace.sm),
                QsAccountBanner(
                    text: _notice!,
                    color: t.success,
                    icon: Icons.verified_outlined),
              ],
              const SizedBox(height: QsSpace.md),
              QsPrimaryButton(
                key: const Key('qs-change-password'),
                label: 'تغيير كلمة المرور',
                icon: Icons.lock_outline_rounded,
                busy: _busy,
                onPressed: _busy ? null : _submit,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Change email, link Google, add a password: the doors that keep a
/// member from being locked to one provider or one mistyped address.
/// Every action re-authenticates in the service; the email itself
/// changes only when the link mailed to the new address is tapped.
class _AccountLinksCard extends StatefulWidget {
  const _AccountLinksCard({
    required this.info,
    required this.service,
    required this.onInfoChanged,
  });

  final AccountSecurityInfo info;
  final AccountSecurityService service;
  final ValueChanged<AccountSecurityInfo> onInfoChanged;

  @override
  State<_AccountLinksCard> createState() => _AccountLinksCardState();
}

class _AccountLinksCardState extends State<_AccountLinksCard> {
  final _newEmailController = TextEditingController();
  final _currentPasswordController = TextEditingController();
  final _newPasswordController = TextEditingController();
  bool _busy = false;
  String? _error;
  String? _notice;

  @override
  void dispose() {
    _newEmailController.dispose();
    _currentPasswordController.dispose();
    _newPasswordController.dispose();
    super.dispose();
  }

  Future<void> _run(Future<void> Function() work, String notice) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
      _notice = null;
    });
    try {
      await work();
      final next = await widget.service.snapshot();
      if (!mounted) return;
      if (next != null) widget.onInfoChanged(next);
      setState(() => _notice = notice);
    } on AccountSecurityException catch (error) {
      if (mounted) setState(() => _error = error.message);
    } catch (_) {
      if (mounted) {
        setState(() => _error = 'حصلت مشكلة غير متوقعة. حاول مرة أخرى.');
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    final info = widget.info;
    final googleLinked = info.providerIds.contains('google.com');
    return QsCard(
      padding: const EdgeInsets.all(QsSpace.md),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              QsIconTile(icon: Icons.link_rounded, tone: t.accent, size: 38),
              const SizedBox(width: QsSpace.sm),
              Expanded(
                child: Text('البريد وطرق الدخول',
                    style: QsType.cardTitle(t).copyWith(fontSize: 15.5)),
              ),
            ],
          ),
          const SizedBox(height: QsSpace.md),
          TextField(
            controller: _newEmailController,
            enabled: !_busy,
            textDirection: TextDirection.ltr,
            keyboardType: TextInputType.emailAddress,
            autofillHints: const [AutofillHints.email],
            decoration: const InputDecoration(
              labelText: 'بريد جديد',
              hintText: 'name@example.com',
            ),
          ),
          if (info.hasPassword) ...[
            const SizedBox(height: QsSpace.sm),
            TextField(
              controller: _currentPasswordController,
              enabled: !_busy,
              obscureText: true,
              autofillHints: const [AutofillHints.password],
              decoration: const InputDecoration(
                labelText: 'كلمة المرور الحالية (للتأكيد)',
              ),
            ),
          ],
          const SizedBox(height: QsSpace.sm),
          QsGhostButton(
            label: 'تغيير البريد',
            icon: Icons.alternate_email_rounded,
            onPressed: _busy
                ? null
                : () => _run(
                      () => widget.service.changeEmail(
                        newEmail: _newEmailController.text,
                        currentPassword: info.hasPassword
                            ? _currentPasswordController.text
                            : null,
                      ),
                      'اتبعت رابط تأكيد للبريد الجديد. البريد هيتغيّر أول ما تضغط الرابط، ولحد وقتها بريدك الحالي شغال.',
                    ),
          ),
          if (!googleLinked) ...[
            const SizedBox(height: QsSpace.sm),
            QsGhostButton(
              label: 'ربط حساب Google',
              icon: Icons.account_circle_outlined,
              onPressed: _busy
                  ? null
                  : () => _run(
                        widget.service.linkGoogle,
                        'اتربط حساب Google. تقدر تدخل بيه أو بالبريد وكلمة المرور، نفس الحساب.',
                      ),
            ),
          ],
          if (!info.hasPassword) ...[
            const SizedBox(height: QsSpace.md),
            TextField(
              controller: _newPasswordController,
              enabled: !_busy,
              obscureText: true,
              autofillHints: const [AutofillHints.newPassword],
              decoration: const InputDecoration(
                labelText: 'كلمة مرور جديدة للحساب',
                hintText: qsPasswordRequirementMessage,
              ),
              onChanged: (_) => setState(() {}),
            ),
            const SizedBox(height: QsSpace.xs),
            QsPasswordChecklist(password: _newPasswordController.text),
            const SizedBox(height: QsSpace.sm),
            QsGhostButton(
              label: 'إضافة كلمة مرور',
              icon: Icons.password_rounded,
              onPressed: _busy
                  ? null
                  : () {
                      if (!qsIsStrongPassword(_newPasswordController.text)) {
                        setState(() => _error = qsPasswordRequirementMessage);
                        return;
                      }
                      _run(
                        () => widget.service.addPassword(
                            newPassword: _newPasswordController.text),
                        'اتضافت كلمة المرور. تقدر تدخل بالبريد وكلمة المرور أو بـ Google، نفس الحساب.',
                      );
                    },
            ),
          ],
          if (_error != null) ...[
            const SizedBox(height: QsSpace.sm),
            QsAccountBanner(
                text: _error!,
                color: t.brick,
                icon: Icons.error_outline_rounded),
          ],
          if (_notice != null) ...[
            const SizedBox(height: QsSpace.sm),
            QsAccountBanner(
                text: _notice!,
                color: t.success,
                icon: Icons.verified_outlined),
          ],
        ],
      ),
    );
  }
}
