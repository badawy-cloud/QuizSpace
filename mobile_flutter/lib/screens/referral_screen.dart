// Referral: my invite code/link, and the door to attach whoever
// invited me. The web has no referral surface and its old RPCs pay into
// tables that no longer exist; the contract here is the server's
// attach_referral_for — 50 points to each side through the rewards
// ledger, once per invited member, at most 5 credited invites per
// referrer per month. The numbers on screen are the server's payload,
// and a backend that has not landed yet reads as unavailable, not zero.

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../data/quizspace_repository.dart';
import '../design/qs_motion.dart';
import '../design/qs_tokens.dart';
import '../design/qs_widgets.dart';
import '../models/parity_depth3b_models.dart';

/// A referral figure as it may be shown: negative server values
/// never render, and this month's credited invites never read past
/// the monthly cap they are counted against.
@visibleForTesting
int referralSafeCount(int value) => value < 0 ? 0 : value;

@visibleForTesting
int referralMonthCount(int thisMonth, int monthlyCap) {
  final month = referralSafeCount(thisMonth);
  final cap = referralSafeCount(monthlyCap);
  return cap > 0 && month > cap ? cap : month;
}

class ReferralScreen extends StatefulWidget {
  const ReferralScreen({
    super.key,
    required this.repository,
    this.initialCode = '',
  });

  final QuizSpaceRepository repository;

  /// A code arriving by deep link (`?ref=`), prefilled for review —
  /// attaching stays the member's explicit tap.
  final String initialCode;

  @override
  State<ReferralScreen> createState() => _ReferralScreenState();
}

class _ReferralScreenState extends State<ReferralScreen> {
  final _codeController = TextEditingController();
  ReferralStatus? _status;
  bool _loading = true;
  bool _attaching = false;
  String? _error;
  String? _attachNote;

  /// Only the newest load may write: the slow first read must not
  /// land after the post-attach reload and resurrect the
  /// un-referred state, inviting a second attach.
  int _loadGeneration = 0;

  /// Bumped when the repository (account) under this State changes:
  /// an attach started for the old account must not land its note
  /// or reload on the new account's screen.
  int _accountEpoch = 0;

  @override
  void initState() {
    super.initState();
    _codeController.text = widget.initialCode;
    _load();
  }

  @override
  void didUpdateWidget(ReferralScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.repository != widget.repository) {
      // Account switch reusing this State: the previous account's
      // code, stats and half-typed invite must not carry over.
      _accountEpoch++;
      _loadGeneration++;
      _status = null;
      _error = null;
      _attachNote = null;
      _attaching = false;
      _codeController.text = widget.initialCode;
      _load();
    } else if (oldWidget.initialCode != widget.initialCode &&
        _codeController.text == oldWidget.initialCode) {
      // A fresh deep-link code replaces the untouched prefill only;
      // what the member typed themselves is never overwritten.
      _codeController.text = widget.initialCode;
    }
  }

  @override
  void dispose() {
    _codeController.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final generation = ++_loadGeneration;
    if (!_loading || _error != null) {
      setState(() {
        _loading = true;
        _error = null;
      });
    }
    try {
      final status = await widget.repository.loadReferralStatus();
      if (!mounted || generation != _loadGeneration) return;
      setState(() {
        _status = status;
        _loading = false;
      });
    } catch (error) {
      if (!mounted || generation != _loadGeneration) return;
      setState(() {
        _error = error is MobileSessionException
            ? error.message
            : 'تعذر تحميل بيانات الإحالة دلوقتي. جرّب تاني.';
        _loading = false;
      });
    }
  }

  Future<void> _copy(String text, String note) async {
    await Clipboard.setData(ClipboardData(text: text));
    if (!mounted) return;
    // Rapid copy taps replace the note instead of queueing snackbars
    // that keep announcing themselves long after the taps.
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(note)));
  }

  Future<void> _attach() async {
    final code = _codeController.text.trim();
    if (code.isEmpty || _attaching) return;
    final epoch = _accountEpoch;
    setState(() {
      _attaching = true;
      _attachNote = null;
    });
    try {
      final result = await widget.repository.attachReferral(code);
      if (!mounted || epoch != _accountEpoch) return;
      setState(() {
        _attaching = false;
        _attachNote =
            'اتسجلت الإحالة. وصلك ${referralSafeCount(result.points)} نقطة، وصاحب الكود وصله ${referralSafeCount(result.referrerPoints)} نقطة.';
      });
      await _load();
    } catch (error) {
      if (!mounted || epoch != _accountEpoch) return;
      setState(() {
        _attaching = false;
        _attachNote = error is MobileSessionException
            ? error.message
            : 'تعذر تسجيل الإحالة دلوقتي. جرّب تاني.';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    return Scaffold(
      backgroundColor: t.paper,
      appBar: AppBar(title: const Text('ادعُ صاحبك')),
      body: QsPaper(
        child: _loading
            ? const Padding(
                padding: EdgeInsets.all(QsSpace.page),
                child: QsPageSkeleton(label: 'جارٍ تحميل بيانات الإحالة…'),
              )
            : _error != null && _status == null
                ? Padding(
                    padding: const EdgeInsets.all(QsSpace.page),
                    child: QsErrorState(
                      title: 'الإحالة مش متاحة دلوقتي',
                      body: _error!,
                      onRetry: _load,
                    ),
                  )
                : ReferralView(
                    status: _status!,
                    codeController: _codeController,
                    attaching: _attaching,
                    attachNote: _attachNote,
                    onCopyCode: () => _copy(_status!.code, 'اتنسخ كود الدعوة.'),
                    onCopyLink: () =>
                        _copy(_status!.inviteLink, 'اتنسخ رابط الدعوة.'),
                    onCopyInvite: () => _copy(
                      'تعالى العب واتعلم معايا على QuizSpace. سجّل من الرابط ده، وبعدين دخّل كودي ${_status!.code} في صفحة «ادعُ صاحبك» وهنكسب احنا الاتنين ${referralSafeCount(_status!.pointsEach)} نقطة: ${_status!.inviteLink}',
                      'اتنسخت رسالة الدعوة كاملة.',
                    ),
                    onAttach: _attach,
                  ),
      ),
    );
  }
}

/// The referral surface, pure for captures.
class ReferralView extends StatelessWidget {
  const ReferralView({
    super.key,
    required this.status,
    required this.codeController,
    required this.onCopyCode,
    required this.onCopyLink,
    required this.onCopyInvite,
    required this.onAttach,
    this.attaching = false,
    this.attachNote,
  });

  final ReferralStatus status;
  final TextEditingController codeController;
  final VoidCallback onCopyCode;
  final VoidCallback onCopyLink;
  final VoidCallback onCopyInvite;
  final VoidCallback onAttach;
  final bool attaching;
  final String? attachNote;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    final pointsEach = referralSafeCount(status.pointsEach);
    final monthlyCap = referralSafeCount(status.monthlyCap);
    var index = 0;
    QsRise rise(Widget child) => QsRise(index: index++, child: child);
    return ListView(
      padding: const EdgeInsetsDirectional.fromSTEB(
          QsSpace.page, QsSpace.lg, QsSpace.page, QsSpace.xl),
      children: [
        rise(Text('ادعُ صاحبك واكسبوا سوا', style: QsType.hero(t))),
        const SizedBox(height: 8),
        rise(Text(
          'ابعت كودك أو رابطك لصاحبك. لما يسجل ويدخّل كودك هنا، كل واحد فيكم بياخد $pointsEach نقطة في سجل المكافآت. الإحالة بتتسجل مرة واحدة لكل عضو، وبحد أقصى $monthlyCap دعوات محسوبة في الشهر.',
          style: QsType.body(t),
        )),
        const SizedBox(height: QsSpace.lg),
        rise(QsCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text('كود الدعوة بتاعك', style: QsType.section(t)),
              const SizedBox(height: QsSpace.sm),
              Container(
                padding: const EdgeInsets.symmetric(
                    horizontal: QsSpace.md, vertical: QsSpace.md),
                decoration: BoxDecoration(
                  color: t.paperDeep,
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(color: t.lineStrong),
                ),
                child: QsBidiText(
                  status.handle.isEmpty ? status.code : '@${status.code}',
                  textAlign: TextAlign.center,
                  style: QsType.metric(t).copyWith(fontSize: 24),
                ),
              ),
              if (status.handle.isEmpty) ...[
                const SizedBox(height: 8),
                Text(
                  'ده معرف حسابك. لو اخترت معرف @ من تخصيص الملف، هيبقى هو كودك الأسهل في المشاركة.',
                  style: QsType.small(t),
                ),
              ],
              const SizedBox(height: QsSpace.md),
              QsBidiText(status.inviteLink,
                  style: QsType.small(t), maxLines: 2),
              const SizedBox(height: QsSpace.md),
              Row(
                children: [
                  Expanded(
                    child: QsGhostButton(
                      label: 'نسخ الكود',
                      icon: Icons.content_copy_rounded,
                      onPressed: onCopyCode,
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: QsGhostButton(
                      label: 'نسخ الرابط',
                      icon: Icons.link_rounded,
                      onPressed: onCopyLink,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              QsPrimaryButton(
                label: 'نسخ رسالة دعوة جاهزة',
                icon: Icons.share_rounded,
                onPressed: onCopyInvite,
              ),
            ],
          ),
        )),
        const SizedBox(height: QsSpace.md),
        rise(Row(
          children: [
            Expanded(
              child: QsStatCard(
                value: '${referralSafeCount(status.referralsTotal)}',
                label: 'دعوات باسمك',
                icon: Icons.group_add_rounded,
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: QsStatCard(
                value:
                    '${referralMonthCount(status.referralsThisMonth, status.monthlyCap)}/$monthlyCap',
                label: 'دعوات الشهر ده',
                icon: Icons.calendar_month_rounded,
              ),
            ),
          ],
        )),
        const SizedBox(height: QsSpace.lg),
        rise(const QsSectionHeader(
          title: 'مين دعاك؟',
          subtitle: 'لو صاحبك بعت لك كوده، دخّله هنا مرة واحدة.',
        )),
        const SizedBox(height: QsSpace.md),
        rise(QsCard(
          child: status.alreadyReferred
              ? Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(Icons.verified_rounded, color: t.success, size: 22),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        status.referredByName.isEmpty
                            ? 'سجّلت قبل كده مين دعاك، والنقاط وصلت لحسابك.'
                            : 'دعاك ${status.referredByName}، والنقاط وصلت لحسابك. شكرًا إنك هنا.',
                        style: QsType.body(t),
                      ),
                    ),
                  ],
                )
              : Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    TextField(
                      controller: codeController,
                      textInputAction: TextInputAction.done,
                      autocorrect: false,
                      decoration: const InputDecoration(
                        labelText: 'كود اللي دعاك',
                        hintText: 'مثال: ahmed_dev',
                        prefixIcon: Icon(Icons.alternate_email_rounded),
                      ),
                      onSubmitted: (_) => onAttach(),
                    ),
                    if (attachNote != null) ...[
                      const SizedBox(height: QsSpace.sm),
                      Text(attachNote!, style: QsType.small(t)),
                    ],
                    const SizedBox(height: QsSpace.md),
                    QsPrimaryButton(
                      label: 'تسجيل الإحالة',
                      icon: Icons.how_to_reg_rounded,
                      busy: attaching,
                      onPressed: attaching ? null : onAttach,
                    ),
                  ],
                ),
        )),
        if (status.alreadyReferred && attachNote != null) ...[
          const SizedBox(height: QsSpace.sm),
          rise(Text(attachNote!, style: QsType.small(t))),
        ],
      ],
    );
  }
}
