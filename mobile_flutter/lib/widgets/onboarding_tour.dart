// The onboarding tour: a native coach-mark sequence on first run,
// replayable from settings and the drawer. The web tour spotlights DOM
// rects; the phone has no rects to spotlight across lazily-built tabs,
// so each step is a stamped card naming the door and what lives behind
// it. Progress is local first (TourProgressStore); the shell syncs the
// finished tour to the web guide record best-effort. Reduced motion
// swaps the card travel for a plain cut.

import 'package:flutter/material.dart';

import '../design/qs_motion.dart';
import '../design/qs_tokens.dart';
import '../design/qs_widgets.dart';
import '../services/parity_depth3b_stores.dart';

class TourStep {
  const TourStep({
    required this.icon,
    required this.title,
    required this.body,
  });

  final IconData icon;
  final String title;
  final String body;
}

/// The five doors a new member needs, in the order the shell lays them
/// out: home, explore, create, rewards, profile + search.
const List<TourStep> qsTourSteps = [
  TourStep(
    icon: Icons.waving_hand_rounded,
    title: 'أهلًا بيك في QuizSpace',
    body:
        'جولة سريعة من خمس خطوات تعرّفك على أهم أبواب التطبيق. تقدر تتخطاها في أي وقت، وترجع لها من الإعدادات.',
  ),
  TourStep(
    icon: Icons.explore_rounded,
    title: 'اكتشف وحل',
    body:
        'من «اكتشف» هتلاقي الاختبارات العامة مرتبة لك، وتقدر تصفّي بالموضوع والوسم، وتفتح ملف صاحب أي اختبار بالضغط على اسمه.',
  ),
  TourStep(
    icon: Icons.add_circle_rounded,
    title: 'اصنع اختبارك',
    body:
        'زر الإنشاء بيفتح طرق إنشاء الاختبار: كل طريقة ليها صفحتها — استخراج أو توليد من ملف، توليد من موضوع أو نص أو صوت، أو كتابة الأسئلة بنفسك.',
  ),
  TourStep(
    icon: Icons.emoji_events_rounded,
    title: 'نقاط وسلسلة وموسم',
    body:
        'المكافآت فيها مهام يومية وسلسلة حضور وتحدي ذهن يومي ولوحة الموسم. كل نقطة بتتكتب في سجل تقدر تراجعه.',
  ),
  TourStep(
    icon: Icons.search_rounded,
    title: 'ابحث وخصّص ملفك',
    body:
        'عدسة البحث فوق بتوصل لأي اختبار أو عضو أو وجهة. ومن ملفك تقدر تختار معرفك @ وصورتك الجاهزة وبطاقة مشاركة باسمك.',
  ),
];

/// Shows the tour as a full-screen coach-mark overlay. Resolves true
/// when the member finished or skipped (both count as seen), false when
/// dismissed by the system back button without a choice.
Future<bool> showOnboardingTour(
  BuildContext context, {
  int startStep = 0,
  TourProgressStore store = const TourProgressStore(),
  VoidCallback? onFinished,
}) async {
  final seen = await Navigator.of(context, rootNavigator: true).push<bool>(
    PageRouteBuilder<bool>(
      opaque: false,
      barrierDismissible: false,
      barrierColor: context.qs.scrim,
      transitionDuration: QsMotion.sheet,
      reverseTransitionDuration: QsMotion.sheetExit,
      pageBuilder: (context, animation, secondaryAnimation) =>
          _OnboardingTourPage(startStep: startStep, store: store),
      transitionsBuilder: (context, animation, secondaryAnimation, child) {
        if (qsReduceMotion(context)) {
          return FadeTransition(opacity: animation, child: child);
        }
        return FadeTransition(
          opacity:
              CurvedAnimation(parent: animation, curve: QsMotion.easeEnter),
          child: child,
        );
      },
    ),
  );
  if (seen == true) onFinished?.call();
  return seen ?? false;
}

class _OnboardingTourPage extends StatefulWidget {
  const _OnboardingTourPage({required this.startStep, required this.store});

  final int startStep;
  final TourProgressStore store;

  @override
  State<_OnboardingTourPage> createState() => _OnboardingTourPageState();
}

class _OnboardingTourPageState extends State<_OnboardingTourPage> {
  late int _step = widget.startStep.clamp(0, qsTourSteps.length - 1);

  Future<void> _finish() async {
    await widget.store.markDone();
    if (!mounted) return;
    Navigator.of(context).pop(true);
  }

  void _next() {
    if (_step >= qsTourSteps.length - 1) {
      _finish();
      return;
    }
    setState(() => _step++);
    widget.store.saveStep(_step);
  }

  void _back() {
    if (_step == 0) return;
    setState(() => _step--);
    widget.store.saveStep(_step);
  }

  @override
  Widget build(BuildContext context) {
    return OnboardingTourView(
      stepIndex: _step,
      steps: qsTourSteps,
      onNext: _next,
      onBack: _step == 0 ? null : _back,
      onSkip: _finish,
    );
  }
}

/// The tour's pure view: one coach-mark card, progress dots, and the
/// skip/back/next doors. Captures render it directly.
class OnboardingTourView extends StatelessWidget {
  const OnboardingTourView({
    super.key,
    required this.stepIndex,
    required this.steps,
    required this.onNext,
    required this.onSkip,
    this.onBack,
  });

  final int stepIndex;
  final List<TourStep> steps;
  final VoidCallback onNext;
  final VoidCallback onSkip;
  final VoidCallback? onBack;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    final reduced = qsReduceMotion(context);
    final step = steps[stepIndex.clamp(0, steps.length - 1)];
    final isLast = stepIndex >= steps.length - 1;
    return Material(
      color: Colors.transparent,
      child: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(QsSpace.page),
          child: Column(
            children: [
              Row(
                children: [
                  const QsLogo(size: 34),
                  const Spacer(),
                  TextButton(
                    onPressed: onSkip,
                    child: Text('تخطي الجولة',
                        style: QsType.small(t).copyWith(
                            color: t.ink, fontWeight: FontWeight.w800)),
                  ),
                ],
              ),
              const Spacer(),
              AnimatedSwitcher(
                duration: reduced ? Duration.zero : QsMotion.route,
                switchInCurve: QsMotion.easeEnter,
                switchOutCurve: QsMotion.easeExit,
                transitionBuilder: (child, animation) {
                  if (reduced) return child;
                  return FadeTransition(
                    opacity: animation,
                    child: SlideTransition(
                      position: Tween<Offset>(
                        begin: const Offset(-0.06, 0),
                        end: Offset.zero,
                      ).animate(animation),
                      child: child,
                    ),
                  );
                },
                child: QsCard(
                  key: ValueKey(stepIndex),
                  padding: const EdgeInsets.all(QsSpace.xl),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Align(
                        alignment: AlignmentDirectional.centerStart,
                        child: QsIconTile(icon: step.icon, size: 56),
                      ),
                      const SizedBox(height: QsSpace.md),
                      Text(step.title, style: QsType.title(t)),
                      const SizedBox(height: 8),
                      Text(step.body, style: QsType.body(t)),
                      const SizedBox(height: QsSpace.lg),
                      _TourDots(count: steps.length, active: stepIndex),
                      const SizedBox(height: QsSpace.lg),
                      QsPrimaryButton(
                        label: isLast ? 'ابدأ الاستخدام' : 'التالي',
                        icon: isLast
                            ? Icons.rocket_launch_rounded
                            : Icons.arrow_back_rounded,
                        onPressed: onNext,
                      ),
                      if (onBack != null) ...[
                        const SizedBox(height: 10),
                        QsGhostButton(
                          label: 'السابق',
                          icon: Icons.arrow_forward_rounded,
                          onPressed: onBack,
                        ),
                      ],
                    ],
                  ),
                ),
              ),
              const SizedBox(height: QsSpace.xl),
            ],
          ),
        ),
      ),
    );
  }
}

class _TourDots extends StatelessWidget {
  const _TourDots({required this.count, required this.active});

  final int count;
  final int active;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    return Semantics(
      label: 'الخطوة ${active + 1} من $count',
      child: ExcludeSemantics(
        child: Row(
          children: [
            for (var i = 0; i < count; i++) ...[
              AnimatedContainer(
                duration: qsReduceMotion(context)
                    ? Duration.zero
                    : QsMotion.tabSwitch,
                width: i == active ? 26 : 9,
                height: 9,
                decoration: BoxDecoration(
                  color: i == active ? t.accent : t.paperDeep,
                  borderRadius: BorderRadius.circular(999),
                  border: Border.all(color: t.lineStrong),
                ),
              ),
              if (i < count - 1) const SizedBox(width: 6),
            ],
          ],
        ),
      ),
    );
  }
}
