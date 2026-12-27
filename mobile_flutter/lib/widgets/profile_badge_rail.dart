// The profile badge rail: the five web badges as stamped medallions on
// raised paper. Tapping one opens the shared badge detail sheet
// (`badge_detail_sheet.dart`) — the same sheet achievements uses — so a
// badge explains how it was earned instead of only naming itself.
import 'package:flutter/material.dart';

import '../design/qs_motion.dart';
import '../design/qs_tokens.dart';
import '../design/qs_widgets.dart';
import '../models/profile_models.dart';
import 'badge_detail_sheet.dart';

class ProfileBadgeRail extends StatelessWidget {
  const ProfileBadgeRail({super.key, required this.profile, this.onBadgeTap});

  final ProfileModel profile;

  /// Overrides the default detail sheet, for hosts that route the tap
  /// themselves. Null opens [showBadgeDetailSheet].
  final void Function(QsBadge badge)? onBadgeTap;

  @override
  Widget build(BuildContext context) {
    final badges = buildProfileBadges(profile);
    final unlocked = badges.where((badge) => badge.unlocked).length;
    final t = context.qs;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: Text('شاراتي', style: QsType.section(t)),
            ),
            QsPill(
              label: '$unlocked من ${badges.length} مفتوحة',
              icon: Icons.workspace_premium_rounded,
              tone: unlocked > 0 ? QsPillTone.brass : QsPillTone.neutral,
            ),
          ],
        ),
        const SizedBox(height: QsSpace.sm),
        // On the sheet, not in a card: the rail is a row of medallions on
        // the page, with hairlines above and below.
        Container(
          padding: const EdgeInsets.symmetric(vertical: QsSpace.md),
          decoration: BoxDecoration(
            border: Border(
              top: BorderSide(color: t.line),
              bottom: BorderSide(color: t.line),
            ),
          ),
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: [
                for (var i = 0; i < badges.length; i++) ...[
                  if (i > 0) const SizedBox(width: QsSpace.sm),
                  QsRise(
                    index: i,
                    child: _BadgeMedallionButton(
                      badge: badges[i],
                      onTap: () => onBadgeTap != null
                          ? onBadgeTap!(badges[i])
                          : showBadgeDetailSheet(context, badges[i]),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ],
    );
  }
}

class _BadgeMedallionButton extends StatelessWidget {
  const _BadgeMedallionButton({required this.badge, required this.onTap});

  final QsBadge badge;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    final on = badge.unlocked;
    return QsPressable(
      borderRadius: QsRadius.tile,
      onTap: onTap,
      semanticLabel: on
          ? '${badge.title} — مفتوحة'
          : '${badge.title} — مقفولة، اضغط لتعرف إزاي تكسبها',
      child: SizedBox(
        width: 72,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Stack(
              clipBehavior: Clip.none,
              children: [
                Container(
                  width: 56,
                  height: 56,
                  padding: const EdgeInsets.all(7),
                  decoration: BoxDecoration(
                    color: on ? t.paperRaised : t.paperDeep,
                    borderRadius: BorderRadius.circular(18),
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
                          (42 * MediaQuery.devicePixelRatioOf(context)).ceil(),
                      filterQuality: FilterQuality.high,
                      errorBuilder: (context, error, stack) => Icon(
                        badge.icon,
                        size: 26,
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
                      width: 22,
                      height: 22,
                      decoration: BoxDecoration(
                        color: t.paperRaised,
                        shape: BoxShape.circle,
                        border: Border.all(color: t.lineStrong),
                      ),
                      child:
                          Icon(Icons.lock_rounded, size: 12, color: t.inkSoft),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 6),
            Text(
              badge.title,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.center,
              style: QsType.micro(t).copyWith(
                color: on ? t.ink : t.inkFaint,
                fontWeight: FontWeight.w800,
                height: 1.3,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
