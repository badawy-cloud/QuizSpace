// The platform gate's full-screen states: maintenance and suspension.
// The web shows a maintenance overlay to everyone but admins
// (platform_settings.maintenance_mode) and blocks a suspended account at
// sign-in (users.is_suspended); these are the phone's honest versions —
// what happened, what to do next, and doors to retry, support and
// sign-out so nobody is trapped on the screen.

import 'package:flutter/material.dart';

import '../design/qs_motion.dart';
import '../design/qs_tokens.dart';
import '../design/qs_widgets.dart';

/// [unknown]: bootstrap failed and the gate state could not be read at
/// all. The shell fails closed here rather than treating an unread
/// gate as an open platform.
enum PlatformGateKind { maintenance, suspension, unknown }

/// One gate state, pure for captures. [onRetry] re-reads the platform
/// gate; when the platform reopens the shell swaps this screen away.
class PlatformGateView extends StatelessWidget {
  const PlatformGateView({
    super.key,
    required this.kind,
    required this.onRetry,
    required this.onSupport,
    required this.onSignOut,
    this.retrying = false,
    this.retryNote,
  });

  final PlatformGateKind kind;
  final VoidCallback onRetry;
  final VoidCallback onSupport;
  final VoidCallback onSignOut;
  final bool retrying;

  /// Set after a retry that found the gate still closed, so the member
  /// knows the tap landed.
  final String? retryNote;

  bool get _maintenance => kind == PlatformGateKind.maintenance;
  bool get _unknown => kind == PlatformGateKind.unknown;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    return Scaffold(
      backgroundColor: t.paper,
      body: QsPaper(
        child: SafeArea(
          child: Center(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(QsSpace.page),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 460),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Align(
                      alignment: AlignmentDirectional.centerStart,
                      child: const QsLogo(size: 44),
                    ),
                    const SizedBox(height: QsSpace.xl),
                    QsCard(
                      padding: const EdgeInsets.all(QsSpace.xl),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Align(
                            alignment: AlignmentDirectional.centerStart,
                            child: QsIconTile(
                              icon: _maintenance
                                  ? Icons.construction_rounded
                                  : _unknown
                                      ? Icons.cloud_off_rounded
                                      : Icons.block_rounded,
                              size: 60,
                              tone: _maintenance ? null : t.brick,
                            ),
                          ),
                          const SizedBox(height: QsSpace.md),
                          Text(
                            _maintenance
                                ? 'المنصة تحت الصيانة حاليًا'
                                : _unknown
                                    ? 'مش قادرين نتأكد من حالة المنصة'
                                    : 'حسابك موقوف حاليًا',
                            style: QsType.title(t),
                          ),
                          const SizedBox(height: 8),
                          Text(
                            _maintenance
                                ? 'بنعمل على تحسين QuizSpace. حسابك واختباراتك ونقاطك محفوظة زي ما هي، جرّب تاني بعد شوية.'
                                : _unknown
                                    ? 'التطبيق مقدرش يقرأ حالة المنصة وحسابك من الخادم، فمش هنفتح على تخمين. اتأكد من الاتصال وجرّب تاني، وحسابك وبياناتك محفوظة زي ما هي.'
                                    : 'إدارة المنصة أوقفت الحساب ده، فمش هتقدر تستخدم التطبيق دلوقتي. لو شايف إن ده حصل بالغلط، كلّم الدعم وهنراجع الحالة معاك.',
                            style: QsType.body(t),
                          ),
                          if (retryNote != null) ...[
                            const SizedBox(height: QsSpace.md),
                            Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Icon(Icons.info_outline_rounded,
                                    size: 18, color: t.inkFaint),
                                const SizedBox(width: 8),
                                Expanded(
                                  child:
                                      Text(retryNote!, style: QsType.small(t)),
                                ),
                              ],
                            ),
                          ],
                          const SizedBox(height: QsSpace.lg),
                          QsPrimaryButton(
                            label: _maintenance || _unknown
                                ? 'جرّب تاني'
                                : 'اتأكد من حالة الحساب',
                            icon: Icons.refresh_rounded,
                            busy: retrying,
                            onPressed: retrying ? null : onRetry,
                          ),
                          const SizedBox(height: 10),
                          QsGhostButton(
                            label: 'الدعم والمساعدة',
                            icon: Icons.support_agent_rounded,
                            onPressed: onSupport,
                          ),
                          const SizedBox(height: 10),
                          QsGhostButton(
                            label: 'تسجيل الخروج',
                            icon: Icons.logout_rounded,
                            onPressed: onSignOut,
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
