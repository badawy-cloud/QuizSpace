// The badge detail sheet, shared by the profile badge rail and (from
// Slice H) the achievements screen — one implementation, so a badge
// explains itself the same way wherever it is tapped.
//
// The five badges are the web's (`src/components/ExtraFeatures.tsx`
// AchievementsSection), in the web's order, with the same unlock
// conditions the achievements screen has always computed from the
// profile the app already loads. No new server read: progress is the
// member's own completions, created quizzes and plan.
import 'package:flutter/material.dart';

import '../design/qs_tokens.dart';
import '../design/qs_widgets.dart';
import '../models/profile_models.dart';

/// One badge as the rail and the sheet draw it.
class QsBadge {
  const QsBadge({
    required this.id,
    required this.title,
    required this.description,
    required this.howTo,
    required this.rewardXp,
    required this.icon,
    required this.unlocked,
    required this.progressValue,
    required this.progressTotal,
    required this.progressLabel,
  });

  final String id;
  final String title;

  /// The web's one-line description of the badge.
  final String description;

  /// How it is earned, in words a member can act on.
  final String howTo;
  final int rewardXp;
  final IconData icon;
  final bool unlocked;

  /// Honest progress toward [howTo]: [progressValue] of [progressTotal],
  /// already capped so a finished badge reads full, never over.
  final int progressValue;
  final int progressTotal;

  /// The progress in words, e.g. «حلّيت اختبارين من 3».
  final String progressLabel;

  /// The web's badge artwork (`public/badges/badge-<id>.webp`), bundled.
  String get artAsset => 'assets/badges/badge-$id.webp';

  double get progressFraction =>
      progressTotal <= 0 ? 0 : (progressValue / progressTotal).clamp(0.0, 1.0);
}

/// The five badges for [profile], unlocked and progress computed from the
/// same rows the achievements screen reads.
List<QsBadge> buildProfileBadges(ProfileModel profile) {
  final solved = profile.completions.length;
  final created = profile.createdQuizzes.length;
  final bestPercent = profile.completions.isEmpty
      ? 0
      : profile.completions
          .map((c) => c.totalQuestions == 0
              ? 0
              : ((c.score / c.totalQuestions) * 100).round())
          .reduce((a, b) => a > b ? a : b);
  int capped(int value, int total) =>
      value < 0 ? 0 : (value > total ? total : value);
  return [
    QsBadge(
      id: 'ac1',
      title: 'أول الغيث',
      description:
          'قم بإنهاء وحل مسابقة واحدة بالكامل لتسجيل علامتك بقاعدة البيانات.',
      howTo: 'حلّ أي اختبار واحد للآخر، وهتتفتح الشارة دي على طول.',
      rewardXp: 50,
      icon: Icons.emoji_events_rounded,
      unlocked: solved >= 1,
      progressValue: capped(solved, 1),
      progressTotal: 1,
      progressLabel:
          solved >= 1 ? 'حلّيت أول اختبار' : 'لسه ما حلّيتش أول اختبار',
    ),
    QsBadge(
      id: 'ac2',
      title: 'الدرجة الكاملة',
      description:
          'سجل درجة كاملة بنسبة 100% في أي اختبار تفاعلي متاح بالكتالوج.',
      howTo: 'هات الدرجة الكاملة في أي اختبار، من غير غلطة واحدة.',
      rewardXp: 150,
      icon: Icons.military_tech_rounded,
      unlocked: bestPercent >= 100,
      progressValue: capped(bestPercent, 100),
      progressTotal: 100,
      progressLabel: bestPercent >= 100
          ? 'جبت الدرجة الكاملة'
          : 'أعلى درجة ليك لحد دلوقتي $bestPercent%',
    ),
    QsBadge(
      id: 'ac3',
      title: 'المهندس الصانع',
      description:
          'قم بتصميم وإنتاج أول اختبار تفاعلي مخصص يدوياً أو بالذكاء الاصطناعي.',
      howTo: 'انشر أول اختبار من صنعك، يدوي أو بمساعدة الذكاء الاصطناعي.',
      rewardXp: 100,
      icon: Icons.architecture_rounded,
      unlocked: created >= 1,
      progressValue: capped(created, 1),
      progressTotal: 1,
      progressLabel: created >= 1
          ? 'نشرت أول اختبار من صنعك'
          : 'لسه ما نشرتّش اختبار من صنعك',
    ),
    QsBadge(
      id: 'ac4',
      title: 'كاسر حواجز الوقت',
      description:
          'حل أي اختبار وحافظ على هدوء الشفق في وقت قياسي جداً للسرعة.',
      howTo: 'حلّ 3 اختبارات كاملة، وهتتفتح الشارة دي.',
      rewardXp: 80,
      icon: Icons.bolt_rounded,
      unlocked: solved >= 3,
      progressValue: capped(solved, 3),
      progressTotal: 3,
      progressLabel: solved >= 3
          ? 'حلّيت $solved اختبارات'
          : 'حلّيت $solved من 3 اختبارات',
    ),
    QsBadge(
      id: 'ac5',
      title: 'التاج الذهبي المعتمد',
      description:
          'ترقية وتفعيل حسابك للباقة الذهبية للوصول لإنشاء غير محدود للطلاب.',
      howTo: 'فعّل الباقة الماسية على حسابك، وهتتفتح الشارة دي.',
      rewardXp: 250,
      icon: Icons.workspace_premium_rounded,
      unlocked: profile.isPremium,
      progressValue: profile.isPremium ? 1 : 0,
      progressTotal: 1,
      progressLabel: profile.isPremium ? 'حسابك ماسي' : 'حسابك لسه مش ماسي',
    ),
  ];
}

/// Opens the badge's detail sheet, growing from the bottom edge the rail
/// sits on. Reduced motion fades only (the shared sheet handles it).
Future<void> showBadgeDetailSheet(BuildContext context, QsBadge badge) {
  return QsSheet.show<void>(
    context,
    origin: Alignment.bottomCenter,
    builder: (_) => BadgeDetailSheet(badge: badge),
  );
}

/// The sheet itself, pure so captures and tests render it without a route.
class BadgeDetailSheet extends StatelessWidget {
  const BadgeDetailSheet({super.key, required this.badge});

  final QsBadge badge;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    final on = badge.unlocked;
    return Padding(
      padding: const EdgeInsets.fromLTRB(
          QsSpace.page, QsSpace.sm, QsSpace.page, QsSpace.xl),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _BadgeMedallion(badge: badge, size: 72),
              const SizedBox(width: QsSpace.md),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(badge.title, style: QsType.title(t)),
                    const SizedBox(height: 4),
                    Row(
                      children: [
                        QsPill(
                          label: on ? 'مفتوحة' : 'مقفولة',
                          icon: on
                              ? Icons.check_circle_rounded
                              : Icons.lock_rounded,
                          tone: on ? QsPillTone.brass : QsPillTone.neutral,
                          filled: on,
                        ),
                        const SizedBox(width: 6),
                        QsPill(
                          label: qsIsolate('+${badge.rewardXp} XP'),
                          tone: QsPillTone.neutral,
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: QsSpace.md),
          Text(badge.description, style: QsType.body(t)),
          const SizedBox(height: QsSpace.md),
          Container(
            padding: const EdgeInsets.all(QsSpace.md),
            decoration: BoxDecoration(
              color: t.paperDeep,
              borderRadius: BorderRadius.circular(QsRadius.tile),
              border: Border.all(color: t.line),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Icon(Icons.flag_rounded, size: 16, color: t.accent),
                    const SizedBox(width: 6),
                    Text('إزاي تكسبها',
                        style: QsType.small(t).copyWith(
                            color: t.ink, fontWeight: FontWeight.w800)),
                  ],
                ),
                const SizedBox(height: 6),
                Text(badge.howTo, style: QsType.small(t)),
                const SizedBox(height: QsSpace.sm),
                QsProgressBar(
                  value: badge.progressValue,
                  total: badge.progressTotal,
                  remainingLabel: badge.progressLabel,
                ),
              ],
            ),
          ),
          const SizedBox(height: QsSpace.lg),
          QsPrimaryButton(
            label: on ? 'تمام، كمّل' : 'فهمت، هكسبها',
            icon: on ? Icons.check_rounded : Icons.flag_rounded,
            onPressed: () => Navigator.of(context).maybePop(),
          ),
        ],
      ),
    );
  }
}

/// The badge art on a stamped medallion: raised paper, brass edge, hard
/// shadow. Locked badges sit dimmed in the sheet with a lock mark; the
/// art itself is never greyed into illegibility.
class _BadgeMedallion extends StatelessWidget {
  const _BadgeMedallion({required this.badge, required this.size});

  final QsBadge badge;
  final double size;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    final on = badge.unlocked;
    return Stack(
      clipBehavior: Clip.none,
      children: [
        Container(
          width: size,
          height: size,
          padding: EdgeInsets.all(size * 0.12),
          decoration: BoxDecoration(
            color: on ? t.paperRaised : t.paperDeep,
            borderRadius: BorderRadius.circular(size * 0.3),
            border: Border.all(
              color: on ? t.brass : t.lineStrong,
              width: on ? 1.6 : 1,
            ),
            boxShadow: on ? t.hardShadow(dx: 2, dy: 2) : null,
          ),
          child: Opacity(
            opacity: on ? 1 : 0.45,
            child: Image.asset(
              badge.artAsset,
              cacheWidth:
                  (size * MediaQuery.devicePixelRatioOf(context)).ceil(),
              filterQuality: FilterQuality.high,
              errorBuilder: (context, error, stack) => Icon(
                badge.icon,
                size: size * 0.5,
                color: on ? t.accent : t.inkFaint,
              ),
            ),
          ),
        ),
        if (!on)
          PositionedDirectional(
            end: -4,
            bottom: -4,
            child: Container(
              width: 24,
              height: 24,
              decoration: BoxDecoration(
                color: t.paperRaised,
                shape: BoxShape.circle,
                border: Border.all(color: t.lineStrong),
              ),
              child: Icon(Icons.lock_rounded, size: 13, color: t.inkSoft),
            ),
          ),
      ],
    );
  }
}
