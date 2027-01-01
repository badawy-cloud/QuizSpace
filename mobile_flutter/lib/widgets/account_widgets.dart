// Account-flow pieces shared by the auth screen and settings, on the
// paper/ink/brass sheet: the password-policy checklist (the web's
// rules, checked live), the verify-email step, the password-recovery
// states and the post-register onboarding sheet.
//
// Honesty rules baked into the copy:
// - Verification and recovery are email *links* (Firebase), never a
//   code-entry box the app cannot verify — the web's 6-digit code is
//   Supabase-shaped and does not exist on this side.
// - The account stays signed out until the email is verified, because
//   the server refuses unverified sessions; the verify step says so
//   instead of offering a "continue anyway" that would only error.
import 'dart:async';

import 'package:flutter/material.dart';

import '../design/qs_motion.dart';
import '../design/qs_tokens.dart';
import '../design/qs_widgets.dart';
import '../services/account_security_service.dart';
import '../services/onboarding_store.dart';

/// How long a resend button stays cooling down after a send.
const Duration qsResendCooldown = Duration(seconds: 60);

/// A stamped message strip: tinted ground, coloured edge, icon + text.
class QsAccountBanner extends StatelessWidget {
  const QsAccountBanner({
    super.key,
    required this.text,
    required this.color,
    required this.icon,
  });

  final String text;
  final Color color;
  final IconData icon;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 12),
      decoration: BoxDecoration(
        color: color.withValues(alpha: t.isDark ? 0.16 : 0.10),
        borderRadius: BorderRadius.circular(QsRadius.tile),
        border: Border.all(color: color.withValues(alpha: 0.45)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, color: color, size: 19),
          const SizedBox(width: 9),
          Expanded(
            child: Text(text,
                style: QsType.small(t).copyWith(color: color, height: 1.5)),
          ),
        ],
      ),
    );
  }
}

/// The web password policy as a live checklist: each rule stamps
/// itself in success green the moment the typed password meets it.
class QsPasswordChecklist extends StatelessWidget {
  const QsPasswordChecklist({super.key, required this.password});

  final String password;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    final failures = qsPasswordRuleFailures(password).toSet();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (final rule in QsPasswordRule.values)
          Padding(
            padding: const EdgeInsets.only(top: 3),
            child: Row(
              children: [
                Icon(
                  failures.contains(rule)
                      ? Icons.circle_outlined
                      : Icons.check_circle_rounded,
                  size: 16,
                  color: failures.contains(rule) ? t.inkFaint : t.success,
                ),
                const SizedBox(width: 7),
                Flexible(
                  child: Text(
                    rule.label,
                    style: QsType.micro(t).copyWith(
                      fontSize: 12,
                      color: failures.contains(rule) ? t.inkSoft : t.success,
                    ),
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }
}

/// A resend button with a visible cooldown. The parent owns the send;
/// this widget owns the countdown, starting on mount when
/// [startCooling] (a mail was just sent) and after every tap that
/// [onResend] accepts. A failed send still cools down — hammering
/// Firebase only earns a too-many-requests lockout.
class QsResendButton extends StatefulWidget {
  const QsResendButton({
    super.key,
    required this.label,
    required this.onResend,
    this.startCooling = false,
    this.cooldown = qsResendCooldown,
    this.enabled = true,
  });

  final String label;
  final Future<void> Function() onResend;
  final bool startCooling;
  final Duration cooldown;
  final bool enabled;

  @override
  State<QsResendButton> createState() => _QsResendButtonState();
}

class _QsResendButtonState extends State<QsResendButton> {
  Timer? _timer;
  int _secondsLeft = 0;
  bool _sending = false;

  @override
  void initState() {
    super.initState();
    if (widget.startCooling) _startCooldown();
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  void _startCooldown() {
    _timer?.cancel();
    _secondsLeft = widget.cooldown.inSeconds;
    _timer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (!mounted) {
        timer.cancel();
        return;
      }
      setState(() => _secondsLeft--);
      if (_secondsLeft <= 0) timer.cancel();
    });
  }

  Future<void> _tap() async {
    if (_sending || _secondsLeft > 0 || !widget.enabled) return;
    setState(() => _sending = true);
    try {
      await widget.onResend();
    } finally {
      if (mounted) {
        setState(() => _sending = false);
        _startCooldown();
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final cooling = _secondsLeft > 0;
    return QsGhostButton(
      label: _sending
          ? 'بنبعت الرسالة...'
          : cooling
              ? 'إعادة الإرسال بعد $_secondsLeft ثانية'
              : widget.label,
      icon: Icons.mark_email_unread_outlined,
      onPressed: (cooling || _sending || !widget.enabled) ? null : _tap,
    );
  }
}

/// The verify-email step shown right after sign-up (and after a
/// sign-in the server refused as unverified). The mail carries a
/// link; once it is tapped, «أكّدت بريدي» retries the sign-in, which
/// is the check that counts — the server re-reads the verified flag.
class QsVerifyEmailPanel extends StatelessWidget {
  const QsVerifyEmailPanel({
    super.key,
    required this.email,
    required this.busy,
    required this.error,
    required this.notice,
    required this.onCheckVerified,
    required this.onResend,
    required this.onBack,
    this.resendCooldown = qsResendCooldown,
  });

  final String email;
  final bool busy;
  final String? error;
  final String? notice;
  final VoidCallback onCheckVerified;
  final Future<void> Function() onResend;
  final VoidCallback onBack;
  final Duration resendCooldown;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Center(
          child: QsIconTile(
              icon: Icons.mark_email_read_outlined, tone: t.accent, size: 56),
        ),
        const SizedBox(height: QsSpace.md),
        Text('أكّد بريدك الإلكتروني',
            textAlign: TextAlign.center, style: QsType.title(t)),
        const SizedBox(height: QsSpace.xs),
        Text(
          'بعتنا رسالة تأكيد فيها رابط تفعيل. افتحها واضغط الرابط، وبعدين ارجع هنا. '
          'لو مش لاقيها، دوّر في «الرسائل غير المرغوبة» (Spam).',
          textAlign: TextAlign.center,
          style: QsType.small(t).copyWith(fontSize: 13.5, height: 1.6),
        ),
        const SizedBox(height: QsSpace.sm),
        Center(child: QsBidiText(email, style: QsType.body(t))),
        const SizedBox(height: QsSpace.md),
        if (error != null && error!.isNotEmpty) ...[
          QsAccountBanner(
              text: error!, color: t.brick, icon: Icons.error_outline_rounded),
          const SizedBox(height: QsSpace.sm),
        ],
        if (notice != null && notice!.isNotEmpty) ...[
          QsAccountBanner(
              text: notice!,
              color: t.success,
              icon: Icons.mark_email_read_outlined),
          const SizedBox(height: QsSpace.sm),
        ],
        QsPrimaryButton(
          label: 'أكّدت بريدي، سجّل دخولي',
          icon: Icons.arrow_forward_rounded,
          height: 56,
          busy: busy,
          onPressed: busy ? null : onCheckVerified,
        ),
        const SizedBox(height: QsSpace.sm),
        QsResendButton(
          label: 'إعادة إرسال رسالة التأكيد',
          // A verification mail was just sent by sign-up (or by the
          // refused sign-in's account creation), so the first resend
          // waits out the cooldown instead of double-sending.
          startCooling: true,
          cooldown: resendCooldown,
          enabled: !busy,
          onResend: onResend,
        ),
        const SizedBox(height: QsSpace.xs),
        Text(
          'الحساب مش هيفتح قبل تأكيد البريد، عشان الخادم بيرفض الجلسات غير المؤكّدة.',
          textAlign: TextAlign.center,
          style: QsType.micro(t).copyWith(fontSize: 12, height: 1.5),
        ),
        TextButton(
          onPressed: busy ? null : onBack,
          style: TextButton.styleFrom(
            foregroundColor: t.accent,
            minimumSize: const Size(0, 44),
            textStyle: QsType.body(t).copyWith(
                fontSize: 13.5, fontWeight: FontWeight.w800, color: t.accent),
          ),
          child: const Text('رجوع لتسجيل الدخول'),
        ),
      ],
    );
  }
}

/// Password recovery as clear states around Firebase's reset *link*:
/// ask for the email, then a sent state with resend + back. There is
/// deliberately no code-entry box — Firebase cannot verify a typed
/// code here, and a fake one would only strand people.
class QsRecoveryPanel extends StatelessWidget {
  const QsRecoveryPanel({
    super.key,
    required this.emailController,
    required this.sent,
    required this.busy,
    required this.error,
    required this.onSend,
    required this.onBack,
    this.resendCooldown = qsResendCooldown,
  });

  final TextEditingController emailController;
  final bool sent;
  final bool busy;
  final String? error;

  /// Sends (or resends) the reset link; the parent flips [sent].
  final Future<void> Function() onSend;
  final VoidCallback onBack;
  final Duration resendCooldown;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Center(
          child: QsIconTile(
              icon: sent
                  ? Icons.mark_email_read_outlined
                  : Icons.lock_reset_rounded,
              tone: t.accent,
              size: 56),
        ),
        const SizedBox(height: QsSpace.md),
        Text(sent ? 'اتبعت رابط الاستعادة' : 'استعادة كلمة المرور',
            textAlign: TextAlign.center, style: QsType.title(t)),
        const SizedBox(height: QsSpace.xs),
        Text(
          sent
              ? 'لو البريد ده مسجّل عندنا، هتوصلك رسالة فيها رابط إعادة التعيين. '
                  'افتحها واضغط الرابط واختار كلمة مرور جديدة، ودوّر في «الرسائل غير المرغوبة» (Spam) لو مش ظاهرة.'
              : 'اكتب بريد حسابك وهنبعتلك رابط تعيين كلمة مرور جديدة على البريد نفسه.',
          textAlign: TextAlign.center,
          style: QsType.small(t).copyWith(fontSize: 13.5, height: 1.6),
        ),
        const SizedBox(height: QsSpace.md),
        if (error != null && error!.isNotEmpty) ...[
          QsAccountBanner(
              text: error!, color: t.brick, icon: Icons.error_outline_rounded),
          const SizedBox(height: QsSpace.sm),
        ],
        if (!sent) ...[
          TextField(
            controller: emailController,
            keyboardType: TextInputType.emailAddress,
            textDirection: TextDirection.ltr,
            textInputAction: TextInputAction.done,
            autofillHints: const [AutofillHints.email],
            enabled: !busy,
            style: QsType.body(t).copyWith(fontSize: 15),
            decoration: const InputDecoration(hintText: 'name@example.com'),
            onSubmitted: (_) => onSend(),
          ),
          const SizedBox(height: QsSpace.md),
          QsPrimaryButton(
            label: 'إرسال رابط الاستعادة',
            icon: Icons.arrow_forward_rounded,
            height: 56,
            busy: busy,
            onPressed: busy ? null : onSend,
          ),
        ] else ...[
          Center(
              child: QsBidiText(emailController.text.trim(),
                  style: QsType.body(t))),
          const SizedBox(height: QsSpace.md),
          QsResendButton(
            label: 'إعادة إرسال الرابط',
            startCooling: true,
            cooldown: resendCooldown,
            enabled: !busy,
            onResend: onSend,
          ),
          const SizedBox(height: QsSpace.xs),
          Text(
            'لو حسابك اتعمل بـ Google بس، مفيش كلمة مرور تستعيدها — ادخل بـ Google على طول.',
            textAlign: TextAlign.center,
            style: QsType.micro(t).copyWith(fontSize: 12, height: 1.5),
          ),
        ],
        TextButton(
          onPressed: busy ? null : onBack,
          style: TextButton.styleFrom(
            foregroundColor: t.accent,
            minimumSize: const Size(0, 44),
            textStyle: QsType.body(t).copyWith(
                fontSize: 13.5, fontWeight: FontWeight.w800, color: t.accent),
          ),
          child: const Text('رجوع لتسجيل الدخول'),
        ),
      ],
    );
  }
}

/// The post-register sheet: the web modal's fields (display name,
/// gender, birthdate) without its plan picker — plans belong to the
/// billing surface, and a picker that cannot charge would be theatre.
/// Skippable; saving stores locally (see [OnboardingStore] for why)
/// and the name reaches the account on the first verified session.
Future<void> showQsOnboardingSheet(
  BuildContext context, {
  required OnboardingStore store,
  String email = '',
}) {
  return QsSheet.show<void>(
    context,
    builder: (_) => Directionality(
      textDirection: TextDirection.rtl,
      child: _OnboardingSheet(store: store, email: email),
    ),
  );
}

class _OnboardingSheet extends StatefulWidget {
  const _OnboardingSheet({required this.store, this.email = ''});

  final OnboardingStore store;

  /// The sign-up email the answers belong to (see OnboardingStore).
  final String email;

  @override
  State<_OnboardingSheet> createState() => _OnboardingSheetState();
}

class _OnboardingSheetState extends State<_OnboardingSheet> {
  final _nameController = TextEditingController();
  String _gender = '';
  DateTime? _birthdate;
  bool _saving = false;

  @override
  void dispose() {
    _nameController.dispose();
    super.dispose();
  }

  String get _birthdateLabel {
    final date = _birthdate;
    if (date == null) return 'اختار تاريخ الميلاد';
    final month = date.month.toString().padLeft(2, '0');
    final day = date.day.toString().padLeft(2, '0');
    return '${date.year}-$month-$day';
  }

  Future<void> _pickBirthdate() async {
    final now = DateTime.now();
    final picked = await showDatePicker(
      context: context,
      initialDate: DateTime(now.year - 15, now.month, now.day),
      firstDate: DateTime(1930),
      lastDate: now,
      helpText: 'تاريخ الميلاد',
      cancelText: 'إلغاء',
      confirmText: 'اختيار',
    );
    if (picked != null && mounted) setState(() => _birthdate = picked);
  }

  Future<void> _save() async {
    if (_saving) return;
    setState(() => _saving = true);
    final date = _birthdate;
    await widget.store.save(OnboardingAnswers(
      email: widget.email,
      name: _nameController.text,
      gender: _gender,
      birthdate: date == null
          ? ''
          : '${date.year}-${date.month.toString().padLeft(2, '0')}-${date.day.toString().padLeft(2, '0')}',
    ));
    if (mounted) Navigator.of(context).pop();
  }

  Future<void> _skip() async {
    if (_saving) return;
    _saving = true;
    await widget.store.skip();
    if (mounted) Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    // QsSheetSurface scrolls and pads for the keyboard; this sheet is
    // just its column (a second scroll view here got unbounded height).
    return Padding(
      padding: const EdgeInsets.fromLTRB(
          QsSpace.page, QsSpace.lg, QsSpace.page, QsSpace.lg),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              QsIconTile(
                  icon: Icons.waving_hand_outlined, tone: t.accent, size: 44),
              const SizedBox(width: QsSpace.sm),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('أهلاً بك في Quiz Space',
                        style: QsType.cardTitle(t).copyWith(fontSize: 18)),
                    Text('كمّل بياناتك عشان تجربتك تبقى على مقاسك.',
                        style: QsType.micro(t).copyWith(fontSize: 12)),
                  ],
                ),
              ),
              IconButton(
                tooltip: 'تخطي',
                onPressed: _saving ? null : _skip,
                constraints: const BoxConstraints(minWidth: 44, minHeight: 44),
                icon: Icon(Icons.close_rounded, color: t.inkSoft),
              ),
            ],
          ),
          const SizedBox(height: QsSpace.lg),
          Text('الاسم المعروض',
              style: QsType.body(t)
                  .copyWith(fontSize: 13, fontWeight: FontWeight.w800)),
          const SizedBox(height: 8),
          TextField(
            controller: _nameController,
            textInputAction: TextInputAction.next,
            autofillHints: const [AutofillHints.name],
            style: QsType.body(t).copyWith(fontSize: 15),
            decoration:
                const InputDecoration(hintText: 'اكتب اسمك اللي هيظهر للناس'),
          ),
          const SizedBox(height: QsSpace.md),
          Text('النوع (اختياري)',
              style: QsType.body(t)
                  .copyWith(fontSize: 13, fontWeight: FontWeight.w800)),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: _GenderChip(
                  label: 'ذكر',
                  selected: _gender == 'male',
                  onTap: () => setState(() => _gender = 'male'),
                ),
              ),
              const SizedBox(width: QsSpace.sm),
              Expanded(
                child: _GenderChip(
                  label: 'أنثى',
                  selected: _gender == 'female',
                  onTap: () => setState(() => _gender = 'female'),
                ),
              ),
            ],
          ),
          const SizedBox(height: QsSpace.md),
          Text('تاريخ الميلاد (اختياري)',
              style: QsType.body(t)
                  .copyWith(fontSize: 13, fontWeight: FontWeight.w800)),
          const SizedBox(height: 8),
          QsGhostButton(
            label: _birthdateLabel,
            icon: Icons.calendar_month_outlined,
            onPressed: _pickBirthdate,
          ),
          const SizedBox(height: QsSpace.lg),
          QsPrimaryButton(
            label: 'حفظ والمتابعة',
            icon: Icons.arrow_forward_rounded,
            height: 54,
            busy: _saving,
            onPressed: _saving ? null : _save,
          ),
          TextButton(
            onPressed: _saving ? null : _skip,
            style: TextButton.styleFrom(
              foregroundColor: t.accent,
              minimumSize: const Size(0, 44),
              textStyle: QsType.body(t).copyWith(
                  fontSize: 13.5, fontWeight: FontWeight.w800, color: t.accent),
            ),
            child: const Text('تخطي دلوقتي'),
          ),
          Text(
            'الاسم هيتطبّق على حسابك أول ما تأكّد بريدك وتدخل. تقدر تعدّل بياناتك بعدين من البروفايل.',
            textAlign: TextAlign.center,
            style: QsType.micro(t).copyWith(fontSize: 12, height: 1.5),
          ),
        ],
      ),
    );
  }
}

/// One gender choice: neither chip is lit until the member picks,
/// because the field is optional and a default would invent data.
class _GenderChip extends StatelessWidget {
  const _GenderChip({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    return QsPressable(
      borderRadius: QsRadius.chip,
      semanticLabel: label,
      onTap: onTap,
      child: Container(
        height: 48,
        decoration: BoxDecoration(
          color: selected ? t.primaryFill : t.paperRaised,
          borderRadius: BorderRadius.circular(QsRadius.chip),
          border: Border.all(color: selected ? t.brass : t.lineStrong),
          boxShadow: selected ? t.hardShadow(dx: 2, dy: 2) : null,
        ),
        child: Center(
          child: Text(
            label,
            style: QsType.button(t, color: selected ? t.onPrimary : t.ink),
          ),
        ),
      ),
    );
  }
}
