// The drawer is the full map (Phase 3, Slice B): a profile header, every
// destination grouped by what it is for, and a footer with the theme
// choice, the installed version and sign out. The bottom bar carries the
// four thumb destinations; this panel carries all sixteen, «حسابي»
// included — it used to be missing here and reachable only by avatar.
import 'package:flutter/material.dart';

import '../design/qs_motion.dart';
import '../design/qs_tokens.dart';
import '../design/qs_widgets.dart';
import '../design/theme_pref.dart';

/// One row in the drawer. [id] is the shell tab's id, so the drawer, the
/// bottom bar and the header all read the same selected state.
class QsNavDestination {
  const QsNavDestination({
    required this.id,
    required this.label,
    required this.icon,
    required this.selectedIcon,
    this.stamped = false,
    this.badgeCount = 0,
  });

  final String id;
  final String label;
  final IconData icon;
  final IconData selectedIcon;

  /// The admin row: raised paper, brass edge, hard shadow and a small
  /// rotated stamp, so it never reads as just another destination.
  final bool stamped;

  /// Unread count on the row's end (the notifications destination). Zero
  /// draws nothing.
  final int badgeCount;
}

/// A labelled group of destinations («تعلّم», «تقدّمي», …).
class QsNavGroup {
  const QsNavGroup({required this.label, required this.destinations});

  final String label;
  final List<QsNavDestination> destinations;
}

/// What the drawer header shows about the account. Every field may be
/// empty while the profile loads or if it fails — the header falls back
/// to the drawn cover, the silhouette avatar and «حسابي», never a blank
/// band. An empty [coverUrl] draws the lattice fail-soft default.
class QsDrawerProfile {
  const QsDrawerProfile({
    this.name = '',
    this.handle = '',
    this.planLabel = '',
    this.photoUrl,
    this.frameAsset,
    this.coverUrl,
    this.photoProvider,
    this.coverProvider,
  });

  final String name;

  /// Without the `@`; the header adds it and bidi-isolates the whole line.
  final String handle;

  /// Short plan name for the pill («مؤسس», «ماسي», «مجاني»).
  final String planLabel;
  final String? photoUrl;
  final String? frameAsset;
  final String? coverUrl;

  /// Local images for captures, used instead of the URLs when set.
  final ImageProvider? photoProvider;
  final ImageProvider? coverProvider;
}

class QsNavDrawer extends StatelessWidget {
  const QsNavDrawer({
    super.key,
    this.groups = const [],
    this.selectedId,
    this.onSelectId,
    this.profile,
    this.onProfile,
    this.onSignOut,
    this.onLegal,
    this.onReplayTour,
    this.onReferral,
    this.versionLabel,
  });

  final List<QsNavGroup> groups;

  /// The open tab's id; its row is the selected one in every group.
  final String? selectedId;
  final ValueChanged<String>? onSelectId;
  final QsDrawerProfile? profile;

  /// Tap on the profile header.
  final VoidCallback? onProfile;
  final VoidCallback? onSignOut;

  /// The «الشروط والسياسات» footer door, beside sign out.
  final VoidCallback? onLegal;

  /// The «جولة تعريفية» replay door.
  final VoidCallback? onReplayTour;

  /// The «ادعُ صاحبك» referral door.
  final VoidCallback? onReferral;

  /// Installed version line, e.g. «إصدار التطبيق 1.0.0 (1)».
  final String? versionLabel;

  bool _isSelected(QsNavDestination destination) =>
      destination.id == selectedId;

  void _tap(QsNavDestination destination) => onSelectId?.call(destination.id);

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    var riseIndex = 0;
    return Container(
      width: 300,
      decoration: BoxDecoration(
        color: t.paperRaised,
        border: BorderDirectional(end: BorderSide(color: t.lineStrong)),
      ),
      child: SafeArea(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _DrawerProfileHeader(profile: profile, onTap: onProfile),
            const SizedBox(height: QsSpace.sm),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(
                    QsSpace.sm, 0, QsSpace.sm, QsSpace.md),
                children: [
                  for (final group in groups) ...[
                    if (group.label.isNotEmpty)
                      QsRise(
                        index: riseIndex++,
                        child: _GroupLabel(label: group.label),
                      ),
                    for (final destination in group.destinations)
                      QsRise(
                        index: riseIndex++,
                        child: Padding(
                          padding: const EdgeInsets.only(bottom: 2),
                          child: _DrawerRow(
                            destination: destination,
                            selected: _isSelected(destination),
                            onTap: () => _tap(destination),
                          ),
                        ),
                      ),
                  ],
                ],
              ),
            ),
            Divider(height: 1, color: t.line),
            _DrawerFooter(
              onSignOut: onSignOut,
              onLegal: onLegal,
              onReplayTour: onReplayTour,
              onReferral: onReferral,
              versionLabel: versionLabel,
            ),
          ],
        ),
      ),
    );
  }
}

class _DrawerProfileHeader extends StatelessWidget {
  const _DrawerProfileHeader({required this.profile, required this.onTap});

  final QsDrawerProfile? profile;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    final p = profile ?? const QsDrawerProfile();
    final name = p.name.trim();
    final handle = p.handle.trim();
    final header = QsCoverHeader(
      coverUrl: p.coverUrl,
      coverProvider: p.coverProvider,
      height: 84,
      avatar: QsAvatar(
        photoUrl: p.photoUrl,
        photoProvider: p.photoProvider,
        frameAsset: p.frameAsset,
        name: name.isEmpty ? null : name,
        radius: 27,
        ringColor: t.paperRaised,
      ),
      title: name.isEmpty ? 'حسابي' : name,
      subtitle: handle.isEmpty ? null : '@$handle',
      trailing: p.planLabel.trim().isEmpty
          ? null
          : QsPill(label: p.planLabel.trim(), tone: QsPillTone.brass),
    );
    if (onTap == null) return header;
    return QsPressable(
      borderRadius: 0,
      scale: 0.995,
      onTap: onTap,
      semanticLabel: 'حسابي',
      child: header,
    );
  }
}

class _GroupLabel extends StatelessWidget {
  const _GroupLabel({required this.label});

  final String label;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 16, 12, 6),
      child: Row(
        children: [
          Container(width: 14, height: 2, color: t.brass),
          const SizedBox(width: 8),
          Text(
            label,
            style: QsType.micro(t).copyWith(
              fontSize: 12,
              fontWeight: FontWeight.w900,
              color: t.inkSoft,
            ),
          ),
        ],
      ),
    );
  }
}

class _DrawerRow extends StatelessWidget {
  const _DrawerRow({
    required this.destination,
    required this.selected,
    required this.onTap,
  });

  final QsNavDestination destination;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    final stamped = destination.stamped;
    final row = Container(
      constraints: const BoxConstraints(minHeight: 48),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: stamped
            ? t.paperDeep
            : selected
                ? t.ink.withValues(alpha: t.isDark ? .14 : .08)
                : Colors.transparent,
        borderRadius: BorderRadius.circular(QsRadius.tile),
        border: Border.all(
          color: stamped
              ? t.brass
              : selected
                  ? t.lineStrong
                  : Colors.transparent,
        ),
        boxShadow: stamped ? t.hardShadow(dx: 2, dy: 2) : null,
      ),
      child: Row(
        children: [
          Icon(
            selected ? destination.selectedIcon : destination.icon,
            size: 21,
            color: selected || stamped ? t.accent : t.inkSoft,
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              destination.label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: QsType.body(t).copyWith(
                fontSize: 14.5,
                fontWeight: selected ? FontWeight.w900 : FontWeight.w600,
                color: t.ink,
              ),
            ),
          ),
          if (destination.badgeCount > 0) ...[
            const SizedBox(width: 8),
            _CountBadge(count: destination.badgeCount),
          ],
          if (stamped) const _AdminStamp(),
        ],
      ),
    );
    return Semantics(
      selected: selected,
      child: QsPressable(
        borderRadius: QsRadius.tile,
        squashX: 1.01,
        squashY: 0.97,
        onTap: onTap,
        semanticLabel: destination.label,
        child: Stack(
          children: [
            row,
            if (selected)
              PositionedDirectional(
                start: 0,
                top: 8,
                bottom: 8,
                child: Container(
                  width: 3,
                  decoration: BoxDecoration(
                    color: t.brass,
                    borderRadius: BorderRadius.circular(999),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// The unread count pill on a destination row.
class _CountBadge extends StatelessWidget {
  const _CountBadge({required this.count});

  final int count;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    return Container(
      constraints: const BoxConstraints(minWidth: 22, minHeight: 22),
      padding: const EdgeInsets.symmetric(horizontal: 6),
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: t.brick,
        borderRadius: BorderRadius.circular(999),
      ),
      child: Text(
        count > 99 ? '99+' : '$count',
        style: QsType.micro(t).copyWith(
          color: t.isDark ? t.paper : t.paperRaised,
          fontWeight: FontWeight.w900,
          height: 1.1,
        ),
      ),
    );
  }
}

/// The small rotated stamp on the admin row.
class _AdminStamp extends StatelessWidget {
  const _AdminStamp();

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    return Transform.rotate(
      angle: -0.07,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(6),
          border: Border.all(color: t.brick, width: 1.4),
        ),
        child: Text(
          'إدارة',
          style: QsType.micro(t).copyWith(
            color: t.brick,
            fontWeight: FontWeight.w900,
          ),
        ),
      ),
    );
  }
}

class _DrawerFooter extends StatelessWidget {
  const _DrawerFooter({
    required this.onSignOut,
    required this.onLegal,
    required this.onReplayTour,
    required this.onReferral,
    required this.versionLabel,
  });

  final VoidCallback? onSignOut;
  final VoidCallback? onLegal;
  final VoidCallback? onReplayTour;
  final VoidCallback? onReferral;
  final String? versionLabel;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    final pref = ThemeScope.maybeOf(context);
    final version = (versionLabel ?? '').trim();
    return Padding(
      padding: const EdgeInsets.fromLTRB(
          QsSpace.md, QsSpace.sm, QsSpace.md, QsSpace.md),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (pref != null) ...[
            ListenableBuilder(
              listenable: pref,
              builder: (context, _) => QsSegmentedTabs(
                labels: const ['فاتح', 'داكن', 'النظام'],
                icons: const [
                  Icons.light_mode_rounded,
                  Icons.dark_mode_rounded,
                  Icons.brightness_auto_rounded,
                ],
                selectedIndex: switch (pref.mode) {
                  ThemeMode.light => 0,
                  ThemeMode.dark => 1,
                  ThemeMode.system => 2,
                },
                onSelect: (index) => pref.set(switch (index) {
                  0 => ThemeMode.light,
                  1 => ThemeMode.dark,
                  _ => ThemeMode.system,
                }),
              ),
            ),
            const SizedBox(height: QsSpace.xs),
          ],
          if (onReplayTour != null)
            _FooterDoor(
              icon: Icons.tour_outlined,
              label: 'جولة تعريفية',
              onTap: onReplayTour!,
            ),
          if (onReferral != null)
            _FooterDoor(
              icon: Icons.group_add_outlined,
              label: 'ادعُ صاحبك',
              onTap: onReferral!,
            ),
          if (onLegal != null)
            QsPressable(
              borderRadius: QsRadius.tile,
              squashX: 1.01,
              squashY: 0.97,
              onTap: onLegal,
              semanticLabel: 'الشروط والسياسات',
              child: Container(
                constraints: const BoxConstraints(minHeight: 44),
                padding:
                    const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                child: Row(
                  children: [
                    Icon(Icons.description_outlined,
                        size: 20, color: t.inkSoft),
                    const SizedBox(width: 12),
                    Text(
                      'الشروط والسياسات',
                      style: QsType.body(t).copyWith(
                        fontSize: 14.5,
                        fontWeight: FontWeight.w700,
                        color: t.ink,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          if (onSignOut != null)
            QsPressable(
              borderRadius: QsRadius.tile,
              squashX: 1.01,
              squashY: 0.97,
              onTap: onSignOut,
              semanticLabel: 'تسجيل الخروج',
              child: Container(
                constraints: const BoxConstraints(minHeight: 44),
                padding:
                    const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                child: Row(
                  children: [
                    Icon(Icons.logout_rounded, size: 20, color: t.brick),
                    const SizedBox(width: 12),
                    Text(
                      'تسجيل الخروج',
                      style: QsType.body(t).copyWith(
                        fontSize: 14.5,
                        fontWeight: FontWeight.w700,
                        color: t.brick,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          if (version.isNotEmpty) ...[
            const SizedBox(height: 2),
            QsBidiText(
              version,
              textAlign: TextAlign.center,
              style: QsType.micro(t),
            ),
          ],
        ],
      ),
    );
  }
}

/// One quiet footer door (tour replay, referral): icon, label, 44dp hit.
class _FooterDoor extends StatelessWidget {
  const _FooterDoor({
    required this.icon,
    required this.label,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    return QsPressable(
      borderRadius: QsRadius.tile,
      squashX: 1.01,
      squashY: 0.97,
      onTap: onTap,
      semanticLabel: label,
      child: Container(
        constraints: const BoxConstraints(minHeight: 44),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        child: Row(
          children: [
            Icon(icon, size: 20, color: t.inkSoft),
            const SizedBox(width: 12),
            Text(
              label,
              style: QsType.body(t).copyWith(
                fontSize: 14.5,
                fontWeight: FontWeight.w700,
                color: t.ink,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
