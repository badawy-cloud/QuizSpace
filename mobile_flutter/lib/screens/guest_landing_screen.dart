// The guest landing: the pre-auth showcase a signed-out member sees
// before the sign-in form. One idea, said once (Hallmark: the hero is
// the headline, one sentence and the one action; about 80 words on the
// screen): what QuizSpace is, three short reasons, where the paid plans
// and the legal doors live. It mirrors the web's GuestLandingPage
// without inventing plan prices (the web guest page names none; the
// catalog is read after sign-in).
//
// There is deliberately no guest sandbox here: trying quizzes without
// an account stays a web-only door, because the app cannot tell a
// curious guest from an abuse script and progress would not be saved.
// The screen says so in one line instead of offering a broken trial.

import 'package:flutter/material.dart';

import '../design/qs_motion.dart';
import '../design/qs_tokens.dart';
import '../design/qs_widgets.dart';
import 'legal_screen.dart';

/// A second tap on the same door inside this window is the same
/// intent, not a second one: without the guard a double tap stacked
/// two legal pages, or fired the sign-in door twice.
bool guestDoubleTapBlocked(DateTime? lastTap, DateTime now) =>
    lastTap != null &&
    now.difference(lastTap) < const Duration(milliseconds: 600);

class GuestLandingScreen extends StatefulWidget {
  const GuestLandingScreen({
    super.key,
    required this.onSignIn,
    this.onOpenLegal,
    this.onSupport,
  });

  /// The one action: to the sign-in / create-account form.
  final VoidCallback onSignIn;

  /// Test/capture hook; without it legal rows push their page.
  final ValueChanged<LegalPageContent>? onOpenLegal;
  final VoidCallback? onSupport;

  @override
  State<GuestLandingScreen> createState() => _GuestLandingScreenState();
}

class _GuestLandingScreenState extends State<GuestLandingScreen> {
  final Map<String, DateTime> _lastTapByDoor = {};

  void _guarded(String door, VoidCallback action) {
    final now = DateTime.now();
    if (guestDoubleTapBlocked(_lastTapByDoor[door], now)) return;
    _lastTapByDoor[door] = now;
    action();
  }

  void _openLegal(BuildContext context, LegalPageContent page) {
    _guarded('legal-${page.key}', () {
      final hook = widget.onOpenLegal;
      if (hook != null) {
        hook(page);
        return;
      }
      Navigator.of(context).push(
        QsRoute<void>(
          builder: (_) => LegalPageScreen(page: page),
        ),
      );
    });
  }

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    var index = 0;
    QsRise rise(Widget child) => QsRise(index: index++, child: child);
    return Scaffold(
      backgroundColor: t.paper,
      body: QsPaper(
        child: SafeArea(
          child: ListView(
            padding: const EdgeInsetsDirectional.fromSTEB(
                QsSpace.page, QsSpace.xl, QsSpace.page, QsSpace.xl),
            children: [
              // Hero: the mark, the one line, one sentence, the one action.
              rise(Row(
                children: [
                  const QsLogo(size: 44),
                  const SizedBox(width: QsSpace.sm),
                  QsBidiText('QuizSpace',
                      style: QsType.cardTitle(t).copyWith(fontSize: 19)),
                ],
              )),
              const SizedBox(height: 36),
              rise(Text('تعلّم. نافس.\nتصدّر المدار.',
                  style: QsType.hero(t).copyWith(fontSize: 36, height: 1.3))),
              const SizedBox(height: QsSpace.md),
              rise(Text(
                'اختبارات جاهزة تحلّها، واختبارك الخاص تصنعه في دقائق — ونقاط وسلسلة حضور كل يوم.',
                style: QsType.body(t).copyWith(fontSize: 15.5, height: 1.7),
              )),
              const SizedBox(height: QsSpace.xl),
              rise(QsPrimaryButton(
                label: 'إنشاء حساب مجاني أو تسجيل الدخول',
                icon: Icons.login_rounded,
                onPressed: () => _guarded('sign-in', widget.onSignIn),
              )),
              const SizedBox(height: QsSpace.sm),
              rise(Text(
                'الحساب المجاني يكفي للبداية. التجربة من غير حساب على الموقع بس، عشان تقدمك يتحفظ هنا.',
                textAlign: TextAlign.center,
                style: QsType.micro(t).copyWith(fontSize: 12, height: 1.6),
              )),
              const SizedBox(height: 36),
              // Three reasons, one line each, in one card.
              rise(QsCard(
                padding: EdgeInsets.zero,
                child: Column(
                  children: [
                    const _GuestFeature(
                      icon: Icons.explore_rounded,
                      title: 'اكتشف وحلّ',
                      body: 'اختبارات عامة مرتبة على اهتمامك.',
                    ),
                    Divider(height: 1, color: t.line),
                    const _GuestFeature(
                      icon: Icons.auto_awesome_rounded,
                      title: 'اصنع اختبارك',
                      body: 'من أسئلة تكتبها، أو من صورة أو ملف تستخرج منه الأسئلة.',
                    ),
                    Divider(height: 1, color: t.line),
                    const _GuestFeature(
                      icon: Icons.local_fire_department_rounded,
                      title: 'تقدّم كل يوم',
                      body: 'مهام ونقاط وسلسلة حضور ولوحات صدارة.',
                    ),
                  ],
                ),
              )),
              const SizedBox(height: QsSpace.md),
              rise(Text(
                'وفيه فصول ومجتمع ورسائل جوه. الباقات المدفوعة اختيارية، وأسعارها وعروضها الحقيقية بتظهر داخل التطبيق بعد الدخول.',
                style: QsType.small(t).copyWith(height: 1.7),
              )),
              if (legalPages.isNotEmpty || widget.onSupport != null) ...[
              const SizedBox(height: 36),
              // Legal + support doors, compact: title only, one row each.
              rise(QsCard(
                padding: const EdgeInsets.symmetric(
                    horizontal: QsSpace.md, vertical: 2),
                child: Column(
                  children: [
                    for (final page in legalPages)
                      _GuestDoor(
                        icon: page.icon,
                        title: page.title,
                        onTap: () => _openLegal(context, page),
                      ),
                    if (widget.onSupport != null)
                      _GuestDoor(
                        icon: Icons.support_agent_rounded,
                        title: 'الدعم والمساعدة',
                        onTap: () =>
                            _guarded('support', widget.onSupport!),
                      ),
                  ],
                ),
              )),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// One reason, one line: icon, title, a single short sentence.
class _GuestFeature extends StatelessWidget {
  const _GuestFeature({
    required this.icon,
    required this.title,
    required this.body,
  });

  final IconData icon;
  final String title;
  final String body;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    return Padding(
      padding: const EdgeInsets.symmetric(
          horizontal: QsSpace.md, vertical: QsSpace.md),
      child: Row(
        children: [
          QsIconTile(icon: icon, size: 42),
          const SizedBox(width: QsSpace.sm),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, style: QsType.cardTitle(t).copyWith(fontSize: 16)),
                const SizedBox(height: 2),
                Text(body, style: QsType.small(t)),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// A compact door row. Not a ListTile: the row is ours, 48 tall, and it
/// never depends on a Material ancestor to build.
class _GuestDoor extends StatelessWidget {
  const _GuestDoor({
    required this.icon,
    required this.title,
    required this.onTap,
  });

  final IconData icon;
  final String title;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    return QsPressable(
      borderRadius: QsRadius.tile,
      semanticLabel: title,
      onTap: onTap,
      child: Container(
        constraints: const BoxConstraints(minHeight: 48),
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Row(
          children: [
            QsIconTile(icon: icon, size: 34),
            const SizedBox(width: QsSpace.sm),
            Expanded(
              child: Text(title,
                  style: QsType.cardTitle(t).copyWith(fontSize: 14.5)),
            ),
            Icon(Icons.chevron_left_rounded, size: 20, color: t.inkFaint),
          ],
        ),
      ),
    );
  }
}
