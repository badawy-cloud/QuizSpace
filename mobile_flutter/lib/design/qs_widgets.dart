// Shared widgets on the paper/ink/brass sheet (Phase 3, Slice A).
//
// One material everywhere: raised paper, a 1px ink/brass edge, a hard
// offset shadow with no blur. No card-in-card, no eyebrow labels, no emoji
// icons, brass never small text on light paper (readable brass goes
// through `QsTokens.accent`). Motion comes from `qs_motion.dart` only —
// every widget here honours reduced motion through it.
//
// The promoted game moments (odometer, scramble title, stamp, confetti)
// are re-exported below so app screens import one design file; their
// implementations stay in `qs_game_widgets.dart`, behaviour-identical.

import 'dart:math' as math;
import 'dart:ui' show ImageFilter, PointMode;

import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';
import 'package:flutter/rendering.dart';

import '../data/photo_cache.dart';
import '../widgets/mascot/cosmo_mascot.dart';
import '../models/profile_models.dart';
import 'qs_motion.dart';
import 'qs_tokens.dart';

export 'qs_game_widgets.dart'
    show QsOdometer, QsPaperConfetti, QsScrambleTitle, QsStamp;

/// A raised paper card: edge + letterpress offset, radius 20.
///
/// One level of boxes only — a card inside this card stops meaning
/// anything. Cards are flat paper, never a gradient. When [onTap] is set
/// the whole card is the target and presses with the family squash.
class QsCard extends StatelessWidget {
  const QsCard({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(QsSpace.page),
    this.onTap,
    this.radius = QsRadius.card,
    this.borderColor,
    this.showShadow = true,
    this.softShadow = false,
    this.semanticLabel,
  });

  final Widget child;
  final EdgeInsetsGeometry padding;
  final VoidCallback? onTap;
  final double radius;
  final Color? borderColor;
  final bool showShadow;

  /// Soft diffused shadow instead of the letterpress offset. The auth
  /// sheet opts in; everywhere else keeps the stamp.
  final bool softShadow;

  /// Read instead of the card's own text when the card is one action.
  final String? semanticLabel;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    final box = Container(
      padding: padding,
      decoration: BoxDecoration(
        color: t.paperRaised,
        borderRadius: BorderRadius.circular(radius),
        border: Border.all(color: borderColor ?? t.lineStrong),
        boxShadow: !showShadow ? null : (softShadow ? t.softShadow() : t.hardShadow()),
      ),
      child: child,
    );
    if (onTap == null) return box;
    return QsPressable(
      borderRadius: radius,
      onTap: onTap,
      squashX: 1.008,
      squashY: 0.985,
      ripple: true,
      semanticLabel: semanticLabel,
      child: box,
    );
  }
}

/// Small status pill: counts, ratings, plan labels.
///
/// Tone names: [QsPillTone.brass], [QsPillTone.ink], [QsPillTone.brick],
/// [QsPillTone.neutral]. Pill text is
/// small, so brass tones read through the accent role, never raw brass on
/// light paper.
class QsPill extends StatelessWidget {
  const QsPill(
      {super.key,
      required this.label,
      this.icon,
      this.tone = QsPillTone.brass,
      this.filled = false});

  final String label;
  final IconData? icon;
  final QsPillTone tone;
  final bool filled;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    final (Color textColor, Color fillColor) = switch (tone) {
      QsPillTone.brass => (t.accent, t.primaryFill),
      QsPillTone.ink => (t.ink, t.ink),
      QsPillTone.brick => (t.brick, t.brick),
      QsPillTone.neutral => (t.inkSoft, t.inkSoft),
    };
    final onFilled = switch (tone) {
      QsPillTone.brass => t.onPrimary,
      QsPillTone.brick => t.isDark ? t.paper : t.paperRaised,
      _ => t.paper,
    };
    final fg = filled ? onFilled : textColor;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
      decoration: BoxDecoration(
        color: filled
            ? fillColor
            : textColor.withValues(alpha: t.isDark ? .16 : .10),
        borderRadius: BorderRadius.circular(QsRadius.chip),
        border: Border.all(
            color: filled
                ? fillColor
                : textColor.withValues(alpha: t.isDark ? .4 : .3)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[
            Icon(icon, size: 14, color: fg),
            const SizedBox(width: 5),
          ],
          Flexible(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: QsType.micro(t)
                  .copyWith(color: fg, fontWeight: FontWeight.w800),
            ),
          ),
        ],
      ),
    );
  }
}

enum QsPillTone { brass, ink, brick, neutral }

/// The one hero action: ink-filled in light, brass-filled in dark (the
/// tokens carry both), brass edge, letterpress offset, squash press.
///
/// A disabled button is pressed into the sheet (paperDeep, faint ink, no
/// shadow) rather than faded — fading turned the label into the least
/// readable thing on the screen in both themes.
class QsPrimaryButton extends StatelessWidget {
  const QsPrimaryButton(
      {super.key,
      required this.label,
      this.onPressed,
      this.icon,
      this.height = 52,
      this.expand = true,
      this.busy = false,
      this.softShadow = false});

  final String label;
  final VoidCallback? onPressed;
  final IconData? icon;
  final double height;
  final bool expand;
  final bool busy;

  /// Soft diffused shadow instead of the letterpress offset (auth sheet).
  final bool softShadow;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    final enabled = onPressed != null && !busy;
    final fill = enabled ? t.primaryFill : t.paperDeep;
    final fg = enabled ? t.onPrimary : t.inkFaint;
    return QsPressable(
      borderRadius: height / 2,
      onTap: enabled ? onPressed : null,
      ripple: true,
      semanticLabel: label,
      child: Container(
        height: height,
        width: expand ? double.infinity : null,
        padding: EdgeInsets.symmetric(horizontal: expand ? 16 : 20),
        // One accent, pill, no shadow (Youssef, 2026-12-27). [softShadow]
        // stays in the signature for the auth sheet, which asks for it by
        // name; the shape language has no drop shadows, so it draws none.
        decoration: BoxDecoration(
          color: fill,
          borderRadius: BorderRadius.circular(height / 2),
          border: Border.all(color: enabled ? t.brass : t.lineStrong),
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          mainAxisSize: expand ? MainAxisSize.max : MainAxisSize.min,
          children: [
            if (busy) ...[
              SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(strokeWidth: 2, color: fg)),
              const SizedBox(width: 8),
            ] else if (icon != null) ...[
              Icon(icon, size: 18, color: fg),
              const SizedBox(width: 8),
            ],
            Flexible(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: QsType.button(t, color: fg),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// The quiet solid second door: ink-soft in light, a raised step in dark.
class QsQuietButton extends StatelessWidget {
  const QsQuietButton(
      {super.key,
      required this.label,
      this.onPressed,
      this.icon,
      this.height = 52});

  final String label;
  final VoidCallback? onPressed;
  final IconData? icon;
  final double height;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    final fill = t.isDark ? t.paperLifted : t.inkSoft;
    final fg = t.isDark ? t.ink : t.paperRaised;
    return QsPressable(
      borderRadius: 16,
      onTap: onPressed,
      ripple: true,
      semanticLabel: label,
      child: Container(
        height: height,
        width: double.infinity,
        decoration: BoxDecoration(
          color: fill,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: t.lineStrong),
          boxShadow: t.hardShadow(dx: 2, dy: 2),
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            if (icon != null) ...[
              Icon(icon, size: 18, color: fg),
              const SizedBox(width: 8)
            ],
            Flexible(
              child: Text(label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: QsType.button(t, color: fg)),
            ),
          ],
        ),
      ),
    );
  }
}

/// Outlined button on raised paper. Never a second hero next to
/// [QsPrimaryButton].
class QsGhostButton extends StatelessWidget {
  const QsGhostButton(
      {super.key,
      required this.label,
      this.onPressed,
      this.icon,
      this.height = 50});

  final String label;
  final VoidCallback? onPressed;
  final IconData? icon;
  final double height;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    return QsPressable(
      borderRadius: height / 2,
      onTap: onPressed,
      semanticLabel: label,
      child: Container(
        height: height,
        width: double.infinity,
        // Pill, hairline, no shadow: the second button shape in the language
        // he pointed at (Youssef, 2026-12-27).
        decoration: BoxDecoration(
          color: t.paperRaised,
          borderRadius: BorderRadius.circular(height / 2),
          border: Border.all(color: t.lineStrong),
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            if (icon != null) ...[
              Icon(icon, size: 18, color: t.accent),
              const SizedBox(width: 8)
            ],
            Flexible(
              child: Text(label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: QsType.button(t, color: t.ink)),
            ),
          ],
        ),
      ),
    );
  }
}

/// The compact back pill for a pushed screen's first row: shrink-wrapped
/// to its label (the old pattern forced a 150x50 ghost button), 40 tall
/// with a 44dp touch target from the pressable's padding. RTL: back
/// points toward the start side, which is the right. The route's safe
/// area (QsRoute) keeps it clear of the status bar.
class QsBackButton extends StatelessWidget {
  const QsBackButton({super.key, this.onPressed, this.label = 'رجوع'});

  /// Defaults to popping the current route.
  final VoidCallback? onPressed;
  final String label;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    return Align(
      alignment: AlignmentDirectional.centerStart,
      child: QsPressable(
        borderRadius: 999,
        semanticLabel: label,
        onTap: onPressed ?? () => Navigator.of(context).pop(),
        child: Container(
          height: 40,
          padding: const EdgeInsetsDirectional.fromSTEB(12, 0, 16, 0),
          decoration: BoxDecoration(
            color: t.paperRaised,
            borderRadius: BorderRadius.circular(999),
            border: Border.all(color: t.lineStrong),
            boxShadow: t.hardShadow(dx: 2, dy: 2),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.arrow_forward_rounded, size: 17, color: t.accent),
              const SizedBox(width: 6),
              Text(label,
                  maxLines: 1,
                  style:
                      QsType.button(t, color: t.ink).copyWith(fontSize: 13.5)),
            ],
          ),
        ),
      ),
    );
  }
}

/// The one «عرض المزيد» door every capped list opens through: the ghost
/// button while an older page exists, a spinner while it is on its way, and
/// a quiet end-of-list line once there is nothing older to bring.
class QsShowMoreButton extends StatelessWidget {
  const QsShowMoreButton({
    super.key,
    required this.hasMore,
    required this.onPressed,
    this.loading = false,
    this.label = 'عرض المزيد',
    this.endLabel,
  });

  final bool hasMore;
  final VoidCallback? onPressed;
  final bool loading;
  final String label;

  /// Shown instead of the button when the list is complete. Null shows nothing.
  final String? endLabel;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    if (!hasMore) {
      if (endLabel == null) return const SizedBox.shrink();
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: QsSpace.sm),
        child: Text(
          endLabel!,
          textAlign: TextAlign.center,
          style: QsType.micro(t).copyWith(color: t.inkFaint),
        ),
      );
    }
    return QsGhostButton(
      label: loading ? 'جاري التحميل…' : label,
      icon: loading ? null : Icons.expand_more_rounded,
      onPressed: loading ? null : onPressed,
    );
  }
}

/// Rounded tinted square behind a metric icon.
class QsIconTile extends StatelessWidget {
  const QsIconTile({super.key, required this.icon, this.tone, this.size = 40});

  final IconData icon;
  final Color? tone;
  final double size;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    // A bright-brass tone is drawn through the accent role so the glyph
    // keeps its contrast on light paper.
    final color = tone == null || tone == t.brassBright ? t.accent : tone!;
    // A circle with a line icon in it, the shape language the app's buttons
    // follow now (Youssef, 2026-12-27): no square tiles, no shadow.
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: color.withValues(alpha: t.isDark ? .16 : .10),
        shape: BoxShape.circle,
        border: Border.all(color: color.withValues(alpha: .28)),
      ),
      child: Icon(icon, size: size * .48, color: color),
    );
  }
}

/// Dashboard metric tile: icon, big display number, muted label.
class QsStatCard extends StatelessWidget {
  const QsStatCard(
      {super.key,
      required this.value,
      required this.label,
      required this.icon,
      this.tone,
      this.labelMaxLines = 1});

  final String value;
  final String label;
  final IconData icon;
  final Color? tone;

  /// Narrow cards in a two-column grid need a second line for the label.
  final int labelMaxLines;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    return QsCard(
      padding: const EdgeInsets.all(QsSpace.md),
      child: Row(
        children: [
          QsIconTile(icon: icon, tone: tone),
          const SizedBox(width: QsSpace.sm),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                // Big numbers (XP runs to seven digits) shrink to fit instead of
                // clipping to an ellipsis inside the card.
                FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: AlignmentDirectional.centerStart,
                  child: Text(value, maxLines: 1, style: QsType.metric(t)),
                ),
                const SizedBox(height: 2),
                Text(label,
                    maxLines: labelMaxLines,
                    overflow: TextOverflow.ellipsis,
                    style: QsType.micro(t)),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Section heading in the display face, with optional trailing actions.
class QsSectionHeader extends StatelessWidget {
  const QsSectionHeader(
      {super.key, required this.title, this.subtitle, this.trailing});

  final String title;
  final String? subtitle;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(child: Text(title, style: QsType.section(t))),
          ],
        ),
        if (subtitle != null) ...[
          const SizedBox(height: 4),
          Text(subtitle!, style: QsType.small(t)),
        ],
      ],
    );
  }
}

/// Pill search field on raised paper.
class QsSearchField extends StatelessWidget {
  const QsSearchField({
    super.key,
    this.hint = 'ابحث باسم الاختبار، الموضوع، أو اسم المعلم',
    this.controller,
    this.onChanged,
    this.onSubmitted,
    this.autofocus = false,
  });

  final String hint;
  final TextEditingController? controller;
  final ValueChanged<String>? onChanged;
  final ValueChanged<String>? onSubmitted;
  final bool autofocus;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    return TextField(
      controller: controller,
      onChanged: onChanged,
      onSubmitted: onSubmitted,
      autofocus: autofocus,
      textInputAction: TextInputAction.search,
      style: QsType.body(t),
      decoration: InputDecoration(
        hintText: hint,
        prefixIcon: Icon(Icons.search_rounded, size: 20, color: t.inkFaint),
        fillColor: t.paperRaised,
      ),
    );
  }
}

/// Horizontally scrolling filter chips; the selected chip is the primary
/// fill. The hit area is 44dp tall even though the chip draws at 36.
class QsFilterChips extends StatelessWidget {
  const QsFilterChips(
      {super.key,
      required this.labels,
      required this.selected,
      required this.onSelect});

  final List<String> labels;
  final String selected;
  final ValueChanged<String> onSelect;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    return SizedBox(
      height: 44,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        itemCount: labels.length,
        separatorBuilder: (_, __) => const SizedBox(width: 8),
        itemBuilder: (context, index) {
          final label = labels[index];
          final active = label == selected;
          return Center(
            child: QsPressable(
              borderRadius: QsRadius.chip,
              ripple: true,
              onTap: () => onSelect(label),
              semanticLabel: label,
              minHitSize: 44,
              child: AnimatedContainer(
                duration: QsMotion.tabSwitch,
                curve: QsMotion.easeTravel,
                padding:
                    const EdgeInsets.symmetric(horizontal: 15, vertical: 8),
                decoration: BoxDecoration(
                  color: active ? t.primaryFill : t.paperRaised,
                  borderRadius: BorderRadius.circular(QsRadius.chip),
                  border: Border.all(color: active ? t.brass : t.lineStrong),
                ),
                child: Text(
                  label,
                  style: QsType.micro(t).copyWith(
                    color: active ? t.onPrimary : t.ink,
                    fontSize: 12.5,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}

/// Segmented tabs: one pressed-in track, the selected segment a stamped
/// pill that travels to its place. Labels always visible — no icon-only
/// guessing. The pill travels from the start side, so RTL mirrors free.
class QsSegmentedTabs extends StatelessWidget {
  const QsSegmentedTabs({
    super.key,
    required this.labels,
    required this.selectedIndex,
    required this.onSelect,
    this.icons,
  });

  final List<String> labels;
  final int selectedIndex;
  final ValueChanged<int> onSelect;

  /// Optional icon per label, same length as [labels].
  final List<IconData>? icons;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    final reduced = qsReduceMotion(context);
    return Container(
      height: 48,
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: t.paperDeep,
        borderRadius: BorderRadius.circular(QsRadius.chip),
        border: Border.all(color: t.lineStrong),
      ),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final segment = constraints.maxWidth / labels.length;
          return Stack(
            children: [
              AnimatedPositionedDirectional(
                duration: reduced ? Duration.zero : QsMotion.tabSwitch,
                curve: QsMotion.easeTravel,
                start: segment * selectedIndex,
                top: 0,
                bottom: 0,
                width: segment,
                child: AnimatedContainer(
                  duration: reduced ? Duration.zero : QsMotion.tabSwitch,
                  curve: QsMotion.easeTravel,
                  decoration: BoxDecoration(
                    color: t.primaryFill,
                    borderRadius: BorderRadius.circular(QsRadius.chip),
                    border: Border.all(color: t.brass),
                  ),
                ),
              ),
              Row(
                children: [
                  for (var i = 0; i < labels.length; i++)
                    Expanded(
                      child: QsPressable(
                        borderRadius: QsRadius.chip,
                        onTap: () => onSelect(i),
                        semanticLabel: labels[i],
                        child: SizedBox(
                          height: 40,
                          child: Row(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              if (icons != null && i < icons!.length) ...[
                                // The glyph re-inks with the travelling
                                // pill instead of snapping ahead of it.
                                TweenAnimationBuilder<Color?>(
                                  tween: ColorTween(
                                    end: i == selectedIndex
                                        ? t.onPrimary
                                        : t.inkSoft,
                                  ),
                                  duration: reduced
                                      ? Duration.zero
                                      : QsMotion.tabSwitch,
                                  curve: QsMotion.easeTravel,
                                  builder: (context, color, _) => Icon(
                                    icons![i],
                                    size: 16,
                                    color: color,
                                  ),
                                ),
                                const SizedBox(width: 5),
                              ],
                              Flexible(
                                child: AnimatedDefaultTextStyle(
                                  duration: reduced
                                      ? Duration.zero
                                      : QsMotion.tabSwitch,
                                  curve: QsMotion.easeTravel,
                                  style: QsType.micro(t).copyWith(
                                    fontSize: 12.5,
                                    fontWeight: FontWeight.w800,
                                    color: i == selectedIndex
                                        ? t.onPrimary
                                        : t.inkSoft,
                                  ),
                                  child: Text(
                                    labels[i],
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ],
          );
        },
      ),
    );
  }
}

/// The house switch: a pressed-in track, a stamped thumb that travels
/// with a check/close cross-fade, re-inked by the accent when on. The
/// whole 44dp-tall control is the target; the row around it usually is
/// too. Semantics carry the toggled state, so a screen reader hears
/// «مفعّل»/«موقوف» from the platform, not from a label we invent.
class QsAnimatedSwitch extends StatelessWidget {
  const QsAnimatedSwitch({
    super.key,
    required this.value,
    required this.onChanged,
    this.semanticLabel,
  });

  final bool value;

  /// Null disables the switch (it dims into the sheet, thumb still).
  final ValueChanged<bool>? onChanged;

  /// Names what is being switched, for the toggled announcement.
  final String? semanticLabel;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    final reduced = qsReduceMotion(context);
    final enabled = onChanged != null;
    final duration = reduced ? Duration.zero : QsMotion.tabSwitch;
    return Semantics(
      label: semanticLabel,
      toggled: value,
      enabled: enabled,
      child: QsPressable(
        borderRadius: QsRadius.chip,
        minHitSize: 44,
        onTap: enabled ? () => onChanged!(!value) : null,
        child: AnimatedContainer(
          duration: duration,
          curve: QsMotion.easeTravel,
          width: 52,
          height: 30,
          padding: const EdgeInsets.all(3),
          decoration: BoxDecoration(
            color: !enabled
                ? t.paperDeep
                : value
                    ? t.brass
                    : t.paperDeep,
            borderRadius: BorderRadius.circular(QsRadius.chip),
            border: Border.all(
              color: value && enabled ? t.brass : t.lineStrong,
            ),
          ),
          child: AnimatedAlign(
            duration: duration,
            curve: QsMotion.easeTravel,
            alignment: value
                ? AlignmentDirectional.centerEnd
                : AlignmentDirectional.centerStart,
            child: AnimatedContainer(
              duration: duration,
              curve: QsMotion.easeTravel,
              width: 24,
              height: 24,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: value && enabled ? t.onBrass : t.paperRaised,
                border: Border.all(color: t.lineStrong),
                boxShadow: t.hardShadow(dx: 1, dy: 1),
              ),
              child: AnimatedSwitcher(
                duration: duration,
                switchInCurve: QsMotion.easeEnter,
                switchOutCurve: QsMotion.easeExit,
                transitionBuilder: (child, animation) => ScaleTransition(
                  scale: animation,
                  child: FadeTransition(opacity: animation, child: child),
                ),
                child: Icon(
                  value ? Icons.check_rounded : Icons.close_rounded,
                  key: ValueKey<bool>(value),
                  size: 14,
                  color: !enabled
                      ? t.inkFaint
                      : value
                          ? t.accent
                          : t.inkFaint,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Avatar with a brass ring: photo, frame, initials fallback.
///
/// The frame art carries its own hole, so it is drawn 1.22× the photo and
/// the slot is the frame's own size — the bleed is handled here, once, so
/// no caller pads around it. [name] gives the initials fallback when there
/// is no photo; without it the person glyph shows. No hero tag: the header
/// avatar and the profile avatar live in the same shell route (tabs, not
/// pushed routes), so a shared tag was a duplicate-hero fault, not a flight.
class QsAvatar extends StatelessWidget {
  const QsAvatar({
    super.key,
    this.photoUrl,
    this.radius = 22,
    this.fallback = Icons.person_rounded,
    this.frameAsset,
    this.photoProvider,
    this.name,
    this.ringColor,
  });

  final String? photoUrl;

  /// Overrides [photoUrl] when the caller already holds the image, e.g. a
  /// cached file or a capture with local bytes.
  final ImageProvider? photoProvider;
  final double radius;
  final IconData fallback;

  /// The account's web frame (see QsFrames), drawn around the photo the way
  /// the site layers it. Null means the plain ring.
  final String? frameAsset;

  /// For the initials fallback when there is no photo.
  final String? name;

  /// Ring colour; brass by default, paper on a cover.
  final Color? ringColor;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    final url = (photoUrl ?? '').trim();
    final frame = (frameAsset ?? '').trim();
    // Decode at the size on screen: a 1024px frame/photo shown in a
    // 44dp avatar otherwise costs a full-size decode and ~4MB of
    // raster per avatar, paid again on every store/profile row.
    final dpr = MediaQuery.devicePixelRatioOf(context);
    final hasPhoto = photoProvider != null || url.isNotEmpty;
    final initials = (name ?? '').trim();
    final photo = Container(
      padding: const EdgeInsets.all(2),
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        border: Border.all(color: ringColor ?? t.brass, width: 1.4),
      ),
      child: CircleAvatar(
        radius: radius,
        backgroundColor: t.paperDeep,
        backgroundImage: photoProvider ??
            (url.isEmpty
                ? null
                : ResizeImage(CachedPhoto(url),
                    width: (radius * 2 * dpr).ceil())),
        child: hasPhoto
            ? null
            : initials.isNotEmpty
                ? Text(
                    qsInitials(initials),
                    style: TextStyle(
                      fontFamily: QsType.displayFamily,
                      fontSize: radius * 0.8,
                      fontWeight: FontWeight.w700,
                      color: t.ink,
                    ),
                  )
                : Icon(fallback, size: radius, color: t.inkSoft),
      ),
    );
    if (frame.isEmpty) return photo;
    final base = (radius + 2) * 2;
    final side = base * 1.22;
    return SizedBox(
      width: side,
      height: side,
      child: Stack(
        alignment: Alignment.center,
        clipBehavior: Clip.none,
        children: [
          photo,
          IgnorePointer(
            child: OverflowBox(
              maxWidth: side,
              maxHeight: side,
              child: Image.asset(frame,
                  width: side,
                  height: side,
                  cacheWidth: (side * dpr).ceil(),
                  filterQuality: FilterQuality.high),
            ),
          ),
        ],
      ),
    );
  }
}

/// A profile/drawer header: cover, overlapping avatar, name and handle.
///
/// The cover is the uploaded image when there is one, otherwise a drawn
/// ink lattice with grain — no download, never a blank band. [parallax]
/// is the caller's scroll offset (negative on overscroll); the cover
/// drifts at 0.4× and is scaled 1.15 so its edges never show. The avatar
/// overlaps the cover's bottom edge; pass one via [avatar] or let the
/// header build it from [photoUrl]/[name]/[frameAsset].
class QsCoverHeader extends StatelessWidget {
  const QsCoverHeader({
    super.key,
    this.coverUrl,
    this.coverProvider,
    this.height = 168,
    this.avatar,
    this.photoUrl,
    this.frameAsset,
    this.name,
    this.title,
    this.subtitle,
    this.trailing,
    this.onCoverTap,
    this.parallax = 0,
  });

  final String? coverUrl;
  final ImageProvider? coverProvider;
  final double height;
  final Widget? avatar;
  final String? photoUrl;
  final String? frameAsset;
  final String? name;
  final String? title;
  final String? subtitle;
  final Widget? trailing;
  final VoidCallback? onCoverTap;

  /// Scroll offset from the caller's scroll view, for cover parallax.
  final double parallax;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    final drift =
        qsReduceMotion(context) ? 0.0 : (parallax * 0.4).clamp(-40.0, 40.0);
    final cover = ClipRect(
      child: Transform.translate(
        offset: Offset(0, drift),
        child: Transform.scale(
          scale: 1.15,
          child: _QsCoverArt(
              coverUrl: coverUrl, coverProvider: coverProvider, height: height),
        ),
      ),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Stack(
          clipBehavior: Clip.none,
          children: [
            SizedBox(
              height: height,
              width: double.infinity,
              child: onCoverTap == null
                  ? cover
                  : QsPressable(
                      borderRadius: 0, onTap: onCoverTap, child: cover),
            ),
            PositionedDirectional(
              start: QsSpace.page,
              bottom: -30,
              child: avatar ??
                  QsAvatar(
                    photoUrl: photoUrl,
                    frameAsset: frameAsset,
                    name: name,
                    radius: 36,
                    ringColor: t.paper,
                  ),
            ),
          ],
        ),
        const SizedBox(height: 38),
        if (title != null || subtitle != null || trailing != null)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: QsSpace.page),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (title != null) Text(title!, style: QsType.title(t)),
                      if (subtitle != null) ...[
                        const SizedBox(height: 2),
                        QsBidiText(subtitle!, style: QsType.small(t)),
                      ],
                    ],
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }
}

class _QsCoverArt extends StatelessWidget {
  const _QsCoverArt(
      {required this.coverUrl,
      required this.coverProvider,
      required this.height});

  final String? coverUrl;
  final ImageProvider? coverProvider;
  final double height;

  @override
  Widget build(BuildContext context) {
    final url = (coverUrl ?? '').trim();
    // Full-bleed cover, decoded at screen width (x1.15 for the parallax
    // scale), not at whatever size was uploaded.
    final decodeWidth = (MediaQuery.sizeOf(context).width *
            MediaQuery.devicePixelRatioOf(context) *
            1.15)
        .ceil();
    final provider = coverProvider ??
        (url.isEmpty
            ? null
            : ResizeImage(CachedPhoto(url), width: decodeWidth));
    if (provider == null) return _QsDrawnCover(height: height);
    return Image(
      image: provider,
      height: height,
      width: double.infinity,
      fit: BoxFit.cover,
      errorBuilder: (_, __, ___) => _QsDrawnCover(height: height),
    );
  }
}

/// The drawn default cover: ink sheet, brass lattice, paper grain. It is
/// the same drawing in both themes, re-inked — never a grey placeholder.
class _QsDrawnCover extends StatelessWidget {
  const _QsDrawnCover({required this.height});

  final double height;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    return SizedBox(
      height: height,
      width: double.infinity,
      // Parallax translates this cover on scroll; cache its raster.
      child:
          RepaintBoundary(child: CustomPaint(painter: _InkLatticePainter(t))),
    );
  }
}

class _InkLatticePainter extends CustomPainter {
  const _InkLatticePainter(this.t);

  final QsTokens t;

  @override
  void paint(Canvas canvas, Size size) {
    final base = t.isDark ? t.paperDeep : t.ink;
    canvas.drawRect(Offset.zero & size, Paint()..color = base);
    final line = Paint()
      ..color = t.brass.withValues(alpha: t.isDark ? .35 : .45)
      ..strokeWidth = 1;
    const step = 28.0;
    for (var x = -size.height; x < size.width + size.height; x += step) {
      canvas.drawLine(Offset(x, size.height), Offset(x + size.height, 0), line);
      canvas.drawLine(Offset(x, 0), Offset(x + size.height, size.height), line);
    }
    final dot = Paint()..color = t.brassBright.withValues(alpha: .8);
    for (var y = step / 2; y < size.height; y += step) {
      for (var x = step / 2; x < size.width; x += step) {
        canvas.drawCircle(Offset(x, y), 1.6, dot);
      }
    }
    // Grain over the lattice, same whisper as the sheet. One
    // drawPoints, not ~2,000 drawCircle calls.
    final grain = Paint()
      ..color = (t.isDark ? t.ink : t.paper).withValues(alpha: .05)
      ..strokeWidth = QsGrain.dotRadius * 2
      ..strokeCap = StrokeCap.round;
    final dots = <Offset>[];
    var row = 0;
    for (var y = QsGrain.stepDense / 2;
        y < size.height;
        y += QsGrain.stepDense, row++) {
      final offset = row.isEven ? QsGrain.stepDense / 2 : QsGrain.stepDense;
      for (var x = offset; x < size.width; x += QsGrain.stepDense) {
        dots.add(Offset(x, y));
      }
    }
    canvas.drawPoints(PointMode.points, dots, grain);
  }

  @override
  bool shouldRepaint(_InkLatticePainter oldDelegate) => oldDelegate.t != t;
}

/// Score ring shown on the result screen.
class QsScoreRing extends StatelessWidget {
  const QsScoreRing(
      {super.key,
      required this.percent,
      required this.caption,
      this.size = 150});

  final int percent;
  final String caption;
  final double size;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    return SizedBox(
      width: size,
      height: size,
      child: Stack(
        alignment: Alignment.center,
        children: [
          TweenAnimationBuilder<double>(
            tween: Tween(begin: 0, end: percent.clamp(0, 100) / 100),
            duration: qsReduceMotion(context)
                ? Duration.zero
                : const Duration(milliseconds: 900),
            curve: QsMotion.easeEnter,
            builder: (context, value, _) => SizedBox(
              width: size,
              height: size,
              child: CircularProgressIndicator(
                value: value,
                strokeWidth: 9,
                backgroundColor: t.paperDeep,
                valueColor: AlwaysStoppedAnimation(t.accent),
                strokeCap: StrokeCap.round,
              ),
            ),
          ),
          Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text('$percent%', style: QsType.hero(t).copyWith(fontSize: 34)),
              const SizedBox(height: 2),
              Text(caption, style: QsType.micro(t)),
            ],
          ),
        ],
      ),
    );
  }
}

/// Goal-gradient progress: the bar starts honestly part-filled (the real
/// [value] of [total]), with the percent and what remains beside it, so
/// the finish line is always in sight. [remainingLabel] overrides the
/// default «باقي N» wording for units that are not counts.
class QsProgressBar extends StatelessWidget {
  const QsProgressBar({
    super.key,
    required this.value,
    required this.total,
    this.showLabel = true,
    this.remainingLabel,
    this.height = 10,
  });

  final num value;
  final num total;
  final bool showLabel;
  final String? remainingLabel;
  final double height;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    final fraction = total <= 0 ? 0.0 : (value / total).clamp(0.0, 1.0);
    final percent = qsPercent(value, total);
    final remaining = math.max(0, total - value);
    final remainingText = remainingLabel ??
        (remaining == 0
            ? 'اكتمل'
            : 'باقي ${remaining % 1 == 0 ? remaining.toInt() : remaining}');
    return Semantics(
      label: '$percent%، $remainingText',
      child: ExcludeSemantics(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Container(
              height: height,
              decoration: BoxDecoration(
                color: t.paperDeep,
                borderRadius: BorderRadius.circular(QsRadius.chip),
                border: Border.all(color: t.line),
              ),
              child: TweenAnimationBuilder<double>(
                tween: Tween(begin: 0, end: fraction),
                duration:
                    qsReduceMotion(context) ? Duration.zero : QsMotion.route,
                curve: QsMotion.easeEnter,
                builder: (context, v, _) => FractionallySizedBox(
                  alignment: AlignmentDirectional.centerStart,
                  widthFactor: v,
                  child: Container(
                    decoration: BoxDecoration(
                      color: t.accent,
                      borderRadius: BorderRadius.circular(QsRadius.chip),
                    ),
                  ),
                ),
              ),
            ),
            if (showLabel) ...[
              const SizedBox(height: 6),
              Row(
                children: [
                  Text(
                    '$percent%',
                    style: QsType.micro(t).copyWith(
                      fontFamily: QsType.displayFamily,
                      fontSize: 13,
                      color: t.ink,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const Spacer(),
                  Text(remainingText, style: QsType.micro(t)),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// A simple count-up number (the odometer's quieter sibling) for summary
/// stats. Tabular, bidi-isolated, final value at once under reduced
/// motion. Semantics read the whole value once.
class QsCountUp extends StatelessWidget {
  const QsCountUp(
      {super.key,
      required this.value,
      this.style,
      this.semanticsLabel,
      this.duration = QsMotion.scramble});

  final int value;
  final TextStyle? style;
  final String? semanticsLabel;
  final Duration duration;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    final base = (style ?? QsType.metric(t)).copyWith(
      fontFeatures: const [FontFeature.tabularFigures()],
    );
    return Semantics(
      label: semanticsLabel ?? '$value',
      child: ExcludeSemantics(
        child: Directionality(
          textDirection: TextDirection.ltr,
          child: TweenAnimationBuilder<int>(
            tween: IntTween(begin: 0, end: value),
            duration: qsReduceMotion(context) ? Duration.zero : duration,
            curve: QsMotion.easeEnter,
            builder: (context, v, _) => Text('$v', style: base, maxLines: 1),
          ),
        ),
      ),
    );
  }
}

/// Wraps [text] in Unicode bidi isolates (FSI U+2068 … PDI U+2069) so a
/// handle, URL, version or mixed XP/price line keeps its own order inside
/// an Arabic sentence.
String qsIsolate(String text) => '\u2068$text\u2069';

/// Text that is bidi-isolated by default: handles, URLs, versions, mixed
/// Arabic+Latin+digit lines.
class QsBidiText extends StatelessWidget {
  const QsBidiText(
    this.text, {
    super.key,
    this.style,
    this.maxLines,
    this.overflow,
    this.textAlign,
    this.isolate = true,
  });

  final String text;
  final TextStyle? style;
  final int? maxLines;
  final TextOverflow? overflow;
  final TextAlign? textAlign;
  final bool isolate;

  @override
  Widget build(BuildContext context) {
    return Text(
      isolate ? qsIsolate(text) : text,
      style: style,
      maxLines: maxLines,
      overflow: overflow,
      textAlign: textAlign,
    );
  }
}

/// Skeleton block in paper tones, swept by [QsShimmer] as a family.
class QsSkeletonBox extends StatelessWidget {
  const QsSkeletonBox(
      {super.key, this.height = 14, this.width, this.radius = 16});

  final double height;
  final double? width;
  final double radius;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    return Container(
      height: height,
      width: width,
      decoration: BoxDecoration(
        color: t.paperLifted,
        borderRadius: BorderRadius.circular(radius),
      ),
    );
  }
}

/// The skeleton family's short name.
typedef QsSkeleton = QsSkeletonBox;

/// Catalog loading state: the shape of the real catalog, in paper.
class QsCatalogSkeleton extends StatelessWidget {
  const QsCatalogSkeleton(
      {super.key, this.cards = 4, this.label = 'نجهّز الاختبارات لك…'});

  final int cards;
  final String label;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    return QsShimmer(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              const Expanded(child: QsSkeletonBox(height: 26, radius: 12)),
              const SizedBox(width: QsSpace.md),
              const QsSkeletonBox(height: 42, width: 96, radius: 21),
            ],
          ),
          const SizedBox(height: QsSpace.md),
          const QsSkeletonBox(height: 46, radius: 23),
          const SizedBox(height: QsSpace.md),
          Row(children: const [
            QsSkeletonBox(height: 32, width: 74, radius: 16),
            SizedBox(width: 8),
            QsSkeletonBox(height: 32, width: 88, radius: 16),
            SizedBox(width: 8),
            QsSkeletonBox(height: 32, width: 70, radius: 16),
          ]),
          const SizedBox(height: QsSpace.lg),
          for (var i = 0; i < cards; i++) ...[
            QsCard(
              showShadow: false,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(children: const [
                    QsSkeletonBox(height: 24, width: 64, radius: 12),
                    SizedBox(width: 8),
                    QsSkeletonBox(height: 24, width: 56, radius: 12),
                    Spacer(),
                    QsSkeletonBox(height: 28, width: 74, radius: 14),
                  ]),
                  const SizedBox(height: 14),
                  const QsSkeletonBox(height: 18, radius: 9),
                  const SizedBox(height: 10),
                  const QsSkeletonBox(height: 12, radius: 6),
                  const SizedBox(height: 6),
                  const QsSkeletonBox(height: 12, width: 180, radius: 6),
                  const SizedBox(height: 16),
                  Row(children: const [
                    QsSkeletonBox(height: 38, width: 104, radius: 19),
                    Spacer(),
                    QsSkeletonBox(height: 34, width: 120, radius: 17),
                  ]),
                ],
              ),
            ),
            const SizedBox(height: QsSpace.md),
          ],
          const SizedBox(height: 4),
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              SizedBox(
                  width: 14,
                  height: 14,
                  child: CircularProgressIndicator(
                      strokeWidth: 2, color: t.accent)),
              const SizedBox(width: 8),
              Text(label, style: QsType.micro(t)),
            ],
          ),
        ],
      ),
    );
  }
}

/// Generic page loading state, shape-matched to a titled page.
class QsPageSkeleton extends StatelessWidget {
  const QsPageSkeleton({super.key, this.label = 'جارٍ تجهيز الصفحة…'});

  final String label;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    return QsShimmer(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(children: const [
            Expanded(child: QsSkeletonBox(height: 28, radius: 14)),
            SizedBox(width: QsSpace.md),
            QsSkeletonBox(height: 44, width: 44, radius: 14),
          ]),
          const SizedBox(height: QsSpace.xl),
          Row(children: const [
            Expanded(child: QsSkeletonBox(height: 104)),
            SizedBox(width: QsSpace.md),
            Expanded(child: QsSkeletonBox(height: 104)),
          ]),
          const SizedBox(height: QsSpace.xl),
          const QsSkeletonBox(height: 190),
          const SizedBox(height: QsSpace.lg),
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              SizedBox(
                  width: 14,
                  height: 14,
                  child: CircularProgressIndicator(
                      strokeWidth: 2, color: t.accent)),
              const SizedBox(width: 8),
              Text(label, style: QsType.micro(t)),
            ],
          ),
        ],
      ),
    );
  }
}

/// Empty state: what is missing, why, and one primary action.
class QsEmptyState extends StatelessWidget {
  const QsEmptyState(
      {super.key,
      required this.icon,
      required this.title,
      this.body,
      this.action});

  final IconData icon;
  final String title;
  final String? body;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    return QsCard(
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 26),
      child: Column(
        children: [
          const CosmoMascot(state: MascotState.empty, size: 124),
          const SizedBox(height: QsSpace.md),
          Text(title, textAlign: TextAlign.center, style: QsType.cardTitle(t)),
          if (body != null) ...[
            const SizedBox(height: 6),
            Text(body!, textAlign: TextAlign.center, style: QsType.small(t)),
          ],
          if (action != null) ...[const SizedBox(height: QsSpace.lg), action!],
        ],
      ),
    );
  }
}

/// Error state with a retry action. The copy says what to do next.
class QsErrorState extends StatelessWidget {
  const QsErrorState(
      {super.key,
      required this.title,
      required this.body,
      required this.onRetry,
      this.retrying = false});

  final String title;
  final String body;
  final VoidCallback onRetry;
  final bool retrying;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    return QsCard(
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
      child: Column(
        children: [
          const CosmoMascot(state: MascotState.error, size: 124),
          const SizedBox(height: QsSpace.md),
          Text(title, textAlign: TextAlign.center, style: QsType.cardTitle(t)),
          const SizedBox(height: 6),
          Text(body, textAlign: TextAlign.center, style: QsType.small(t)),
          const SizedBox(height: QsSpace.lg),
          QsPrimaryButton(
              label: 'إعادة المحاولة',
              icon: Icons.refresh_rounded,
              busy: retrying,
              onPressed: onRetry,
              expand: false),
        ],
      ),
    );
  }
}

/// Pushes a sheet/dialog route: transparent page, token scrim, 320ms in
/// and 200ms out (showGeneralDialog cannot split the two durations).
Future<T?> _showQsOverlay<T>(
  BuildContext context, {
  required bool barrierDismissible,
  required Color barrierColor,
  required RoutePageBuilder pageBuilder,
  required RouteTransitionsBuilder transitionBuilder,
}) {
  return Navigator.of(context, rootNavigator: true).push<T>(
    PageRouteBuilder<T>(
      opaque: false,
      barrierDismissible: barrierDismissible,
      barrierLabel: 'إغلاق',
      barrierColor: barrierColor,
      transitionDuration: QsMotion.sheet,
      reverseTransitionDuration: QsMotion.sheetExit,
      pageBuilder: pageBuilder,
      transitionsBuilder: transitionBuilder,
    ),
  );
}

/// An origin-aware bottom sheet on raised paper.
///
/// `QsSheet.show(context, builder: (_) => …)` — 320ms in on the enter
/// curve, 200ms out, scrim 32% light / 65% dark, drag-to-dismiss with a
/// spring settle (past a quarter of the sheet, or a downward flick, it
/// closes; otherwise it springs back). [origin] is where it grows from
/// when the trigger's place matters. Reduced motion fades only.
abstract final class QsSheet {
  static Future<T?> show<T>(
    BuildContext context, {
    required WidgetBuilder builder,
    Alignment origin = Alignment.bottomCenter,
    bool dismissible = true,
  }) {
    final t = context.qs;
    return _showQsOverlay<T>(
      context,
      barrierDismissible: dismissible,
      barrierColor: t.scrim,
      pageBuilder: (context, animation, secondaryAnimation) {
        return Align(
          alignment: Alignment.bottomCenter,
          child: _QsDraggableSheet(child: Builder(builder: builder)),
        );
      },
      transitionBuilder: (context, animation, secondaryAnimation, child) {
        if (qsReduceMotion(context)) {
          return FadeTransition(opacity: animation, child: child);
        }
        // Hand-applied curve + cached sheet raster (see QsRoute): no
        // per-frame CurvedAnimation, no repainting the sheet's whole
        // subtree under the moving transform.
        return AnimatedBuilder(
          animation: animation,
          child: RepaintBoundary(child: child),
          builder: (context, child) {
            final reversing = animation.status == AnimationStatus.reverse;
            final v = (reversing ? QsMotion.easeExit : QsMotion.easeEnter)
                .transform(animation.value);
            return Opacity(
              opacity: v,
              child: Transform.translate(
                offset: Offset(0, 48 * (1 - v)),
                child: Transform.scale(
                  scale: 0.96 + 0.04 * v,
                  alignment: origin,
                  child: child,
                ),
              ),
            );
          },
        );
      },
    );
  }
}

/// The sheet's surface, for embedding or preview: raised paper, top radius
/// 24, drag handle, safe-area and keyboard aware.
class QsSheetSurface extends StatelessWidget {
  const QsSheetSurface(
      {super.key, required this.child, this.showHandle = true});

  final Widget child;
  final bool showHandle;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    final bottomInset = MediaQuery.viewInsetsOf(context).bottom;
    return Container(
      constraints:
          BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.92),
      decoration: BoxDecoration(
        color: t.paperRaised,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
        border: Border.all(color: t.lineStrong),
        boxShadow: t.hardShadow(dx: 0, dy: -3),
      ),
      // Material ancestor: sheets carry TextFields (onboarding), which
      // refuse to build without one — showModalBottomSheet used to
      // provide it, QsSheet must too.
      child: Material(
        type: MaterialType.transparency,
        child: SafeArea(
          top: false,
          child: Padding(
            padding: EdgeInsets.only(bottom: bottomInset),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (showHandle) ...[
                  const SizedBox(height: 10),
                  Center(
                    child: Container(
                      width: 44,
                      height: 5,
                      decoration: BoxDecoration(
                          color: t.lineStrong,
                          borderRadius: BorderRadius.circular(999)),
                    ),
                  ),
                  const SizedBox(height: 8),
                ],
                Flexible(
                  fit: FlexFit.loose,
                  child: SingleChildScrollView(child: child),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _QsDraggableSheet extends StatefulWidget {
  const _QsDraggableSheet({required this.child});

  final Widget child;

  @override
  State<_QsDraggableSheet> createState() => _QsDraggableSheetState();
}

class _QsDraggableSheetState extends State<_QsDraggableSheet>
    with SingleTickerProviderStateMixin {
  late final AnimationController _offset =
      AnimationController.unbounded(vsync: this);
  double _height = 320;

  void _onDragUpdate(DragUpdateDetails details) {
    _offset.value = math.max(0, _offset.value + details.delta.dy);
  }

  void _onDragEnd(DragEndDetails details) {
    final velocity = details.velocity.pixelsPerSecond.dy;
    final shouldClose = _offset.value > _height * 0.25 || velocity > 400;
    if (shouldClose) {
      Navigator.of(context).maybePop();
      return;
    }
    if (qsReduceMotion(context)) {
      _offset.value = 0;
      return;
    }
    _offset.animateWith(
      SpringSimulation(QsMotion.springSoft, _offset.value, 0, velocity),
    );
  }

  @override
  void dispose() {
    _offset.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _offset,
      child: RepaintBoundary(
          child: GestureDetector(
        onVerticalDragUpdate: _onDragUpdate,
        onVerticalDragEnd: _onDragEnd,
        child: _MeasureSize(
          onChange: (size) => _height = size.height,
          child: QsSheetSurface(child: widget.child),
        ),
      )),
      builder: (context, child) => Transform.translate(
        offset: Offset(0, _offset.value),
        child: child,
      ),
    );
  }
}

class _MeasureSize extends SingleChildRenderObjectWidget {
  const _MeasureSize({required this.onChange, required super.child});

  final ValueChanged<Size> onChange;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _MeasureSizeRenderObject(onChange);

  @override
  void updateRenderObject(
      BuildContext context, covariant _MeasureSizeRenderObject renderObject) {
    renderObject.onChange = onChange;
  }
}

class _MeasureSizeRenderObject extends RenderProxyBox {
  _MeasureSizeRenderObject(this.onChange);

  ValueChanged<Size> onChange;
  Size? _oldSize;

  @override
  void performLayout() {
    super.performLayout();
    if (_oldSize != size) {
      _oldSize = size;
      WidgetsBinding.instance.addPostFrameCallback((_) => onChange(size));
    }
  }
}

/// An origin-aware dialog on raised paper: grows from [origin] (the
/// trigger's place, centre by default), scrim 32% light / 65% dark,
/// 320ms in, 200ms out. Reduced motion fades only.
abstract final class QsDialog {
  static Future<T?> show<T>(
    BuildContext context, {
    required WidgetBuilder builder,
    Alignment origin = Alignment.center,
    bool dismissible = true,
  }) {
    final t = context.qs;
    return _showQsOverlay<T>(
      context,
      barrierDismissible: dismissible,
      barrierColor: t.scrim,
      pageBuilder: (context, animation, secondaryAnimation) {
        return Center(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: QsSpace.xl),
            child: QsDialogSurface(child: Builder(builder: builder)),
          ),
        );
      },
      transitionBuilder: (context, animation, secondaryAnimation, child) {
        if (qsReduceMotion(context)) {
          return FadeTransition(opacity: animation, child: child);
        }
        return AnimatedBuilder(
          animation: animation,
          child: RepaintBoundary(child: child),
          builder: (context, child) {
            final reversing = animation.status == AnimationStatus.reverse;
            final v = (reversing ? QsMotion.easeExit : QsMotion.easeEnter)
                .transform(animation.value);
            return Opacity(
              opacity: v,
              child: Transform.scale(
                scale: 0.92 + 0.08 * v,
                alignment: origin,
                child: child,
              ),
            );
          },
        );
      },
    );
  }
}

/// The dialog's surface, for embedding or preview.
class QsDialogSurface extends StatelessWidget {
  const QsDialogSurface(
      {super.key,
      required this.child,
      this.padding = const EdgeInsets.all(QsSpace.xl)});

  final Widget child;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    return Material(
      color: Colors.transparent,
      borderRadius: BorderRadius.circular(QsRadius.card),
      child: Container(
        decoration: BoxDecoration(
          // Opaque fill, or the hard shadow tints the whole surface.
          color: t.paperRaised,
          borderRadius: BorderRadius.circular(QsRadius.card),
          border: Border.all(color: t.lineStrong),
          boxShadow: t.hardShadow(),
        ),
        child: Padding(padding: padding, child: child),
      ),
    );
  }
}

/// The brand mark. The trace comes in two cuts: dark teal for light plates and
/// ivory for dark ones, because the header tile and the page canvas both flip
/// with the theme. `onDark` forces the ivory cut on a surface that stays dark
/// whatever the theme is, like the update card.
class QsLogo extends StatelessWidget {
  const QsLogo({super.key, this.size, this.onDark});

  final double? size;
  final bool? onDark;

  @override
  Widget build(BuildContext context) {
    final dark = onDark ?? context.qs.isDark;
    return Image.asset(
      dark ? 'assets/quizspace-logo-dark.webp' : 'assets/quizspace-logo.webp',
      width: size,
      height: size,
      // 512px source shown at 28-86dp: decode at display size.
      cacheWidth:
          ((size ?? 40) * MediaQuery.devicePixelRatioOf(context)).ceil(),
      filterQuality: FilterQuality.high,
    );
  }
}

/// The quiz card used on the dashboard and in «اختباراتي»: pill row, title,
/// description, time, footer — on raised paper with a stamped start button.
class QsQuizCard extends StatelessWidget {
  const QsQuizCard({
    super.key,
    required this.quiz,
    this.onOpen,
    this.onShowTakers,
    this.onShare,
    this.onEdit,
    this.onDelete,
    this.bookmarked = false,
    this.onToggleBookmark,
    this.showCreatorTools = false,
    this.questionCount,
    this.timeLimitMinutes,
    this.creatorPhotoUrl,
    this.onCreatorTap,
    this.reasonLabel,
  });

  final QuizModel quiz;
  final VoidCallback? onOpen;
  final VoidCallback? onShowTakers;
  final VoidCallback? onShare;

  /// Only drawn when the viewer may use them: the caller decides, so a card never
  /// offers an action that would be refused.
  final VoidCallback? onEdit;
  final VoidCallback? onDelete;

  /// Saved state and its toggle («المحفوظة»). The button is drawn only when
  /// [onToggleBookmark] is set, so a card never offers a save that would go
  /// nowhere; the filled stamp means saved.
  final bool bookmarked;
  final VoidCallback? onToggleBookmark;
  final bool showCreatorTools;
  final int? questionCount;
  final int? timeLimitMinutes;
  final String? creatorPhotoUrl;

  /// Opens the creator's public profile. Drawn only when set, so cards
  /// without a known creator never offer a dead door.
  final VoidCallback? onCreatorTap;

  /// Why this quiz ranks here in the «لك» order («من صانع تتابعه»…).
  final String? reasonLabel;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    final questions = questionCount ?? quiz.questionsCount;
    final minutes = timeLimitMinutes ?? quiz.timeLimit;
    final hasTools = (showCreatorTools && onShare != null) ||
        onShowTakers != null ||
        onEdit != null ||
        onDelete != null ||
        onToggleBookmark != null;
    return QsCard(
      padding: const EdgeInsets.fromLTRB(
          QsSpace.page, QsSpace.md, QsSpace.page, QsSpace.md),
      onTap: onOpen,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (quiz.coverUrl.isNotEmpty) ...[
            ClipRRect(
              borderRadius: BorderRadius.circular(QsRadius.card),
              child: Image.network(
                quiz.coverUrl,
                height: 110,
                width: double.infinity,
                // Uploaded covers decode at card width, not full size:
                // a list of covers otherwise holds megapixel rasters.
                cacheWidth: (MediaQuery.sizeOf(context).width *
                        MediaQuery.devicePixelRatioOf(context))
                    .ceil(),
                fit: BoxFit.cover,
                errorBuilder: (_, __, ___) => const SizedBox.shrink(),
              ),
            ),
            const SizedBox(height: 12),
          ],
          // Stat pills get the card's full width on their own row. Sharing
          // a row with the tool buttons squeezed the wrap until the pills
          // stacked vertically beside them (worst for an admin, who sees
          // one tool more than a maker on his own card).
          Wrap(
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 6,
            runSpacing: 6,
            children: [
              if (quiz.averageRating > 0)
                QsPill(
                    label: quiz.averageRating.toStringAsFixed(1),
                    icon: Icons.star_rounded,
                    tone: QsPillTone.brass),
              if (questions > 0)
                QsPill(label: '$questions سؤال', tone: QsPillTone.ink),
              QsPill(
                  label: '${quiz.totalPlays} حله',
                  icon: Icons.groups_rounded,
                  tone: QsPillTone.ink),
            ],
          ),
          if (hasTools) ...[
            const SizedBox(height: 8),
            Row(
              children: [
                if (showCreatorTools && onShare != null) ...[
                  _CardToolButton(
                      icon: Icons.ios_share_rounded,
                      label: 'مشاركة',
                      onTap: onShare!),
                  const SizedBox(width: 6),
                ],
                if (onShowTakers != null) ...[
                  _CardToolButton(
                      icon: Icons.people_alt_outlined,
                      label: 'الحالّون',
                      onTap: onShowTakers!),
                  const SizedBox(width: 6),
                ],
                if (onEdit != null) ...[
                  _CardToolButton(
                      icon: Icons.edit_outlined,
                      label: 'تعديل',
                      onTap: onEdit!),
                  const SizedBox(width: 6),
                ],
                if (onDelete != null) ...[
                  _CardToolButton(
                      icon: Icons.delete_outline_rounded,
                      label: 'حذف',
                      onTap: onDelete!),
                  const SizedBox(width: 6),
                ],
                if (onToggleBookmark != null)
                  _CardToolButton(
                      icon: bookmarked
                          ? Icons.bookmark_rounded
                          : Icons.bookmark_border_rounded,
                      label:
                          bookmarked ? 'إزالة من المحفوظة' : 'حفظ في المحفوظة',
                      filled: bookmarked,
                      onTap: onToggleBookmark!),
              ],
            ),
          ],
          const SizedBox(height: 12),
          Text(quiz.title,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: QsType.cardTitle(t)),
          if (quiz.description.isNotEmpty) ...[
            const SizedBox(height: 6),
            Text(quiz.description,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: QsType.small(t)),
          ],
          if (reasonLabel != null && reasonLabel!.isNotEmpty) ...[
            const SizedBox(height: 8),
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: QsPill(
                  label: reasonLabel!,
                  icon: Icons.auto_awesome_rounded,
                  tone: QsPillTone.brass),
            ),
          ],
          const SizedBox(height: 10),
          Row(
            children: [
              Icon(Icons.schedule_rounded, size: 14, color: t.inkFaint),
              const SizedBox(width: 5),
              Text(
                  minutes > 0
                      ? 'الوقت المقدّر: $minutes~ دقائق'
                      : 'بدون وقت محدد',
                  style: QsType.micro(t)),
              const Spacer(),
              if (quiz.category.isNotEmpty)
                QsPill(label: quiz.category, tone: QsPillTone.neutral),
            ],
          ),
          const SizedBox(height: 12),
          Divider(color: t.line, height: 1),
          const SizedBox(height: 12),
          Row(
            children: [
              QsPressable(
                borderRadius: QsRadius.chip,
                onTap: onOpen,
                semanticLabel: 'ابدأ الآن',
                child: Container(
                  height: 44,
                  padding: const EdgeInsets.symmetric(horizontal: 18),
                  decoration: BoxDecoration(
                    color: t.primaryFill,
                    borderRadius: BorderRadius.circular(QsRadius.chip),
                    border: Border.all(color: t.brass),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.play_arrow_rounded,
                          size: 19, color: t.onPrimary),
                      const SizedBox(width: 5),
                      Text('ابدأ الآن',
                          style: QsType.button(t, color: t.onPrimary)
                              .copyWith(fontSize: 13.5)),
                    ],
                  ),
                ),
              ),
              const Spacer(),
              _CreatorDoor(
                name: quiz.creatorName,
                photoUrl: creatorPhotoUrl ?? quiz.creatorPhotoUrl,
                onTap: onCreatorTap,
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// The card's creator identity; a door to the public profile when the
/// caller wires [onTap], plain identity otherwise.
class _CreatorDoor extends StatelessWidget {
  const _CreatorDoor({required this.name, required this.photoUrl, this.onTap});

  final String name;
  final String? photoUrl;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    final identity = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Column(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            Text(name.isEmpty ? 'صانع الاختبار' : name,
                style: QsType.micro(t).copyWith(color: t.ink, fontSize: 12.5)),
            Text(onTap == null ? 'صانع الاختبار' : 'صانع الاختبار · ملفه',
                style: QsType.micro(t)),
          ],
        ),
        const SizedBox(width: 8),
        QsAvatar(photoUrl: photoUrl, name: name, radius: 17),
      ],
    );
    if (onTap == null) return identity;
    return QsPressable(
      borderRadius: QsRadius.chip,
      onTap: onTap,
      semanticLabel: 'ملف ${name.isEmpty ? 'صانع الاختبار' : name}',
      minHitSize: 44,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
        child: identity,
      ),
    );
  }
}

/// A card tool button: 38dp drawn, 44dp hit.
class _CardToolButton extends StatelessWidget {
  const _CardToolButton(
      {required this.icon,
      required this.label,
      required this.onTap,
      this.filled = false});

  final IconData icon;
  final String label;
  final VoidCallback onTap;

  /// The saved-bookmark state: ink fill, brass edge, cream glyph — the stamp
  /// pressed in, readable at a glance next to the quiet tools.
  final bool filled;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    return QsPressable(
      borderRadius: QsRadius.tile,
      onTap: onTap,
      semanticLabel: label,
      minHitSize: 44,
      child: Container(
        width: 38,
        height: 38,
        decoration: BoxDecoration(
          color: filled ? t.primaryFill : t.paperDeep,
          borderRadius: BorderRadius.circular(QsRadius.tile),
          border: Border.all(color: filled ? t.brass : t.line),
        ),
        child: Icon(icon, size: 18, color: filled ? t.onPrimary : t.accent),
      ),
    );
  }
}

/// One destination in [QsBottomBar]. Labels are always drawn — Arabic
/// destinations are never icon-only guessing.
class QsNavItem {
  const QsNavItem({
    required this.icon,
    required this.selectedIcon,
    required this.label,
    this.badgeDot = false,
  });

  final IconData icon;
  final IconData selectedIcon;
  final String label;

  /// A small brick dot on the icon's top-end corner. The slot exists for a
  /// future notifications surface; nothing sets it today, so no dot is
  /// drawn and nothing promises news that is not there.
  final bool badgeDot;
}

/// The floating bottom bar (Phase 3, Slice B): a liquid-glass pill, four
/// thumb destinations as discs, and a filled disc that travels to the
/// selected destination on [QsMotion.springSnap].
///
/// The surface is frosted, not painted (Youssef, 2026-12-26): the page runs
/// under it and a [BackdropFilter] blurs what is behind, so the bar reads as
/// glass over the sheet instead of a beige strip on top of it. Destinations
/// are circles rather than flat icons — each one is a glass disc, and the
/// selected destination is the filled disc that springs between them.
///
/// [selectedIndex] may be -1 when the open tab is not one of the bar's
/// destinations — then no disc is drawn rather than a wrong one staying
/// lit. [visible] false slides the bar away (the shell hides it on
/// scroll-down and brings it back on scroll-up); under reduced motion the
/// shell keeps it static and this widget snaps instead of sliding.
///
/// When [onCentreTap] is given (Youssef, 2026-12-14) a raised circular
/// «+» action breaks the bar's top edge in the middle, the destinations
/// split evenly around it, and the strip reserves the raised part's
/// height so nothing above is covered or clipped. It is an action, not
/// a destination: it never takes the travelling disc, and
/// [centreActive] only stamps its ring while its page is open.
class QsBottomBar extends StatefulWidget {
  const QsBottomBar({
    super.key,
    required this.items,
    required this.selectedIndex,
    required this.onSelect,
    this.visible = true,
    this.onCentreTap,
    this.centreLabel = 'إنشاء اختبار',
    this.centreActive = false,
  });

  /// The destination disc's diameter, and the travelling disc's too.
  static const double disc = 40;

  /// The bar's own row height, below the raised centre disc.
  static const double rowHeight = 56;

  final List<QsNavItem> items;

  /// Index into [items], or -1 for "none of these is open".
  final int selectedIndex;
  final ValueChanged<int> onSelect;
  final bool visible;

  /// The centre «+» action, or null for a plain destinations bar.
  final VoidCallback? onCentreTap;

  /// What the centre action does, read by screen readers.
  final String centreLabel;

  /// The centre action's page is open — stamp the button's ring.
  final bool centreActive;

  @override
  State<QsBottomBar> createState() => _QsBottomBarState();
}

class _QsBottomBarState extends State<QsBottomBar>
    with SingleTickerProviderStateMixin {
  /// Disc position in segment units, so it can travel through the
  /// destinations between the old and new selection.
  late final AnimationController _pill = AnimationController.unbounded(
    vsync: this,
    value: widget.selectedIndex < 0 ? 0 : widget.selectedIndex.toDouble(),
  );

  @override
  void didUpdateWidget(covariant QsBottomBar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.selectedIndex == oldWidget.selectedIndex ||
        widget.selectedIndex < 0) {
      return;
    }
    final target = widget.selectedIndex.toDouble();
    if (qsReduceMotion(context)) {
      _pill.value = target;
      return;
    }
    _pill.animateWith(
      SpringSimulation(
          QsMotion.springSnap, _pill.value, target, _pill.velocity),
    );
  }

  @override
  void dispose() {
    _pill.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    final reduced = qsReduceMotion(context);
    final hasCentre = widget.onCentreTap != null;
    // Destinations before the centre slot; the rest sit after it.
    final split = (widget.items.length / 2).ceil();
    // The frost. Translucent on purpose: what the glass is made of is the
    // page behind it, blurred, not a colour of its own.
    final frost = t.paperRaised.withValues(alpha: t.isDark ? .55 : .62);
    final bar = ClipRRect(
      borderRadius: BorderRadius.circular(QsRadius.nav),
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: 18, sigmaY: 18),
        child: Container(
          padding: const EdgeInsets.all(5),
          decoration: BoxDecoration(
            color: frost,
            borderRadius: BorderRadius.circular(QsRadius.nav),
            border: Border.all(color: t.lineStrong.withValues(alpha: .7)),
          ),
          child: LayoutBuilder(
            builder: (context, constraints) {
              final centreWidth =
                  hasCentre ? _QsBottomBarCentre.slotWidth : 0.0;
              final segment =
                  (constraints.maxWidth - centreWidth) / widget.items.length;
              // The disc's start edge for a fractional position, stepping
              // over the centre slot when it travels across the middle.
              double startOf(int index) =>
                  segment * index + (index >= split ? centreWidth : 0);
              double discStart(double position) {
                final clamped =
                    position.clamp(0.0, widget.items.length - 1.0);
                final whole = clamped.floor();
                final fraction = clamped - whole;
                if (whole >= widget.items.length - 1) return startOf(whole);
                return startOf(whole) +
                    (startOf(whole + 1) - startOf(whole)) * fraction;
              }

              Widget item(int i) => Expanded(
                    child: _QsBottomBarItem(
                      item: widget.items[i],
                      selected: i == widget.selectedIndex,
                      nearness: widget.selectedIndex < 0
                          ? 0
                          : (1 - (_pill.value - i).abs()).clamp(0.0, 1.0),
                      onTap: () => widget.onSelect(i),
                    ),
                  );
              return AnimatedBuilder(
                animation: _pill,
                builder: (context, _) {
                  return Stack(
                    clipBehavior: Clip.none,
                    children: [
                      PositionedDirectional(
                        start: discStart(_pill.value),
                        top: (QsBottomBar.rowHeight - QsBottomBar.disc) / 2,
                        width: segment,
                        height: QsBottomBar.disc,
                        child: AnimatedOpacity(
                          opacity: widget.selectedIndex < 0 ? 0 : 1,
                          duration:
                              reduced ? Duration.zero : QsMotion.tabSwitch,
                          curve: QsMotion.easeTravel,
                          child: Center(
                            child: Container(
                              width: QsBottomBar.disc,
                              height: QsBottomBar.disc,
                              decoration: BoxDecoration(
                                color: t.primaryFill,
                                shape: BoxShape.circle,
                                border: Border.all(color: t.brass),
                              ),
                            ),
                          ),
                        ),
                      ),
                      Row(
                        children: [
                          for (var i = 0; i < split; i++) item(i),
                          if (hasCentre)
                            _QsBottomBarCentre(
                              label: widget.centreLabel,
                              active: widget.centreActive,
                              onTap: widget.onCentreTap!,
                            ),
                          for (var i = split; i < widget.items.length; i++)
                            item(i),
                        ],
                      ),
                    ],
                  );
                },
              );
            },
          ),
        ),
      ),
    );
    return SafeArea(
      top: false,
      child: Padding(
        // The raised centre button breaks the bar's top edge; its
        // overhang is reserved here so the shell's clip never cuts it
        // and page content never slides underneath it.
        padding: EdgeInsets.fromLTRB(14, hasCentre ? 20 : 6, 14, 10),
        child: IgnorePointer(
          ignoring: !widget.visible,
          child: ExcludeSemantics(
            excluding: !widget.visible,
            child: AnimatedSlide(
              offset: widget.visible ? Offset.zero : const Offset(0, 1.5),
              duration: reduced ? Duration.zero : QsMotion.tabSwitch,
              curve: QsMotion.easeTravel,
              child: AnimatedOpacity(
                opacity: widget.visible ? 1 : 0,
                duration: reduced ? Duration.zero : QsMotion.tabSwitch,
                curve: QsMotion.easeTravel,
                child: bar,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// One destination in the bottom bar: a glass disc with the icon in it, and
/// the name under it. [nearness] is how close the filled disc is (1 = under
/// this one), so the icon's colour follows it and the empty disc fades out
/// as the filled one arrives, instead of two discs stacking.
class _QsBottomBarItem extends StatelessWidget {
  const _QsBottomBarItem({
    required this.item,
    required this.selected,
    required this.nearness,
    required this.onTap,
  });

  final QsNavItem item;
  final bool selected;
  final double nearness;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    final color = Color.lerp(t.inkSoft, t.onPrimary, nearness)!;
    return Semantics(
      selected: selected,
      child: QsPressable(
        borderRadius: QsRadius.nav - 5,
        onTap: onTap,
        semanticLabel: item.label,
        child: SizedBox(
          height: QsBottomBar.rowHeight,
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              SizedBox(
                width: QsBottomBar.disc,
                height: QsBottomBar.disc,
                child: Stack(
                  clipBehavior: Clip.none,
                  alignment: Alignment.center,
                  children: [
                    Opacity(
                      opacity: (1 - nearness).clamp(0.0, 1.0),
                      child: Container(
                        width: QsBottomBar.disc,
                        height: QsBottomBar.disc,
                        decoration: BoxDecoration(
                          color: t.paperDeep.withValues(alpha: t.isDark ? .4 : .5),
                          shape: BoxShape.circle,
                          border: Border.all(color: t.line),
                        ),
                      ),
                    ),
                    Icon(selected ? item.selectedIcon : item.icon,
                        size: 21, color: color),
                    if (item.badgeDot)
                      PositionedDirectional(
                        top: -1,
                        end: -1,
                        child: Container(
                          width: 8,
                          height: 8,
                          decoration: BoxDecoration(
                            color: t.brick,
                            shape: BoxShape.circle,
                            border:
                                Border.all(color: t.paperRaised, width: 1.5),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
              const SizedBox(height: 1),
              Flexible(
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 2),
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(
                      item.label,
                      maxLines: 1,
                      style: QsType.micro(t).copyWith(
                        fontSize: 11,
                        color: color,
                        fontWeight:
                            selected ? FontWeight.w900 : FontWeight.w700,
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// The raised centre «+» action in [QsBottomBar]: an ink disc with a
/// brass ring and the letterpress hard shadow, breaking the bar's top
/// edge, with its short name stamped under it inside the bar. Squash
/// feedback comes from [QsPressable]; reduced motion stills it there.
class _QsBottomBarCentre extends StatelessWidget {
  const _QsBottomBarCentre({
    required this.label,
    required this.active,
    required this.onTap,
  });

  final String label;
  final bool active;
  final VoidCallback onTap;

  /// Width the action reserves between the destination halves.
  static const slotWidth = 68.0;

  static const _disc = 56.0;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    return SizedBox(
      width: slotWidth,
      height: QsBottomBar.rowHeight,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          Positioned(
            // Centred in the slot, raised so the disc's middle sits on
            // the bar's top edge (5px bar padding above this row).
            top: -(_disc / 2) + 5,
            left: (slotWidth - _disc) / 2,
            child: QsPressable(
              borderRadius: _disc / 2,
              semanticLabel: label,
              onTap: onTap,
              child: Container(
                width: _disc,
                height: _disc,
                decoration: BoxDecoration(
                  color: t.primaryFill,
                  shape: BoxShape.circle,
                  border: Border.all(
                    color: active ? t.brassBright : t.brass,
                    width: active ? 3 : 2,
                  ),
                  boxShadow: t.hardShadow(dx: 0, dy: 4),
                ),
                child: Icon(
                  Icons.add_rounded,
                  size: 30,
                  color: t.onPrimary,
                ),
              ),
            ),
          ),
          Positioned(
            left: 0,
            right: 0,
            bottom: 1,
            child: ExcludeSemantics(
              child: Text(
                'إنشاء',
                maxLines: 1,
                textAlign: TextAlign.center,
                style: QsType.micro(t).copyWith(
                  fontSize: 11,
                  color: active ? t.ink : t.inkSoft,
                  fontWeight: active ? FontWeight.w900 : FontWeight.w700,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// One working action in [QsHeaderBar] — search, create, refresh, only
/// where the shell can really do the thing. A dead icon is never drawn.
class QsHeaderAction {
  const QsHeaderAction({
    required this.icon,
    required this.label,
    required this.onTap,
    this.badgeCount = 0,
  });

  final IconData icon;

  /// Arabic name, read by screen readers and shown in tests.
  final String label;
  final VoidCallback onTap;

  /// Unread count stamped on the button's corner (the notifications bell).
  /// Zero draws nothing — no badge promising news that is not there.
  final int badgeCount;
}

/// The top bar (Phase 3, Slice B): menu button, the open tab's title in
/// the display face, working actions, and the account avatar.
///
/// Liquid glass (Youssef, 2026-12-26): the bar is a frosted pane, not a
/// painted strip. The page runs under it — [bottomGlass] is the band of the
/// pane that reaches past the bar's own row, and the content is seen moving
/// under the frost there — and the title is one size at the top of a page
/// and a thousand pixels down it. The grow/shrink on scroll is gone; the bar
/// itself never changes shape while the page scrolls.
///
/// There is no «Quiz Space» eyebrow micro-label. The notifications bell is
/// a plain [QsHeaderAction] the shell passes now that a real inbox stands
/// behind it, badged with the unread count. The logo mark appears only on
/// home ([showLogo]). The title mask-rises on change, whole words only, so
/// Arabic joins never break.
class QsHeaderBar extends StatelessWidget {
  const QsHeaderBar({
    super.key,
    required this.title,
    this.photoUrl,
    this.frameAsset,
    this.photoProvider,
    this.name,
    this.showLogo = false,
    this.bottomGlass = 0,
    this.onProfile,
    this.onMenu,
    this.actions = const [],
  });

  /// The bar's own row height. The shell reserves exactly this much above
  /// the page, so the page starts under the glass and not under the row.
  static const double rowHeight = 56;

  /// How far the frosted pane reaches past its row, over the page. This is
  /// the band where the page is seen moving under the glass.
  static const double glassOverlap = 42;

  final String title;
  final String? photoUrl;

  /// The account's web profile frame, drawn around the header photo.
  final String? frameAsset;

  /// Local image for the header photo, used instead of [photoUrl] when set.
  final ImageProvider? photoProvider;

  /// For the avatar's initials fallback when there is no photo.
  final String? name;

  /// The logo mark, home only — every other tab's title stands alone.
  final bool showLogo;

  /// Extra frosted height under the bar's row, over the page. The shell
  /// passes [glassOverlap] so content passes under the glass; a bare bar in
  /// a test or a gallery passes nothing and stays exactly its own height.
  final double bottomGlass;

  final VoidCallback? onProfile;

  /// Opens the navigation drawer.
  final VoidCallback? onMenu;

  /// Working per-tab actions, drawn before the avatar. The notifications
  /// bell is one of these, badged with the real unread count.
  final List<QsHeaderAction> actions;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    final reduced = qsReduceMotion(context);
    // Thin enough that what is behind it is still what the glass is made of:
    // a thicker wash read as a cream strip with the content hidden under it,
    // which is the strip this replaces.
    final frost = t.paperRaised.withValues(alpha: t.isDark ? .34 : .4);
    return ClipRRect(
      borderRadius: const BorderRadius.vertical(
        bottom: Radius.circular(QsRadius.cardLarge),
      ),
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: 12, sigmaY: 12),
        child: Container(
          padding: EdgeInsets.fromLTRB(
              QsSpace.page, 6, QsSpace.page, 6 + bottomGlass),
          decoration: BoxDecoration(
            // The wash thins out towards the bottom edge, so content comes
            // out from under the glass instead of being cut by a hard line.
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              // A long tail, not a step: the old two-stop wash ended in a
              // hard line, and card corners crossing it read as bright
              // smudges instead of depth (Youssef, 2026-12-26).
              colors: [
                frost,
                frost.withValues(alpha: frost.a * .82),
                frost.withValues(alpha: frost.a * .45),
                frost.withValues(alpha: frost.a * .12),
                frost.withValues(alpha: 0),
              ],
              stops: const [0, .42, .68, .88, 1],
            ),
            border: Border(
              bottom: BorderSide(color: t.lineStrong.withValues(alpha: .5)),
            ),
          ),
          child: Row(
            children: [
              if (onMenu != null) ...[
                QsPressable(
                  borderRadius: 12,
                  onTap: onMenu,
                  semanticLabel: 'القائمة',
                  minHitSize: 44,
                  child: Container(
                    width: 40,
                    height: 40,
                    decoration: BoxDecoration(
                      color: t.paperDeep.withValues(alpha: .7),
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: t.line),
                    ),
                    child: Icon(Icons.menu_rounded, color: t.ink, size: 22),
                  ),
                ),
                const SizedBox(width: 10),
              ],
              if (showLogo) ...[
                Container(
                  width: 38,
                  height: 38,
                  padding: const EdgeInsets.all(5),
                  decoration: BoxDecoration(
                    color: t.paperRaised.withValues(alpha: .75),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: t.lineStrong),
                  ),
                  child: const QsLogo(),
                ),
                const SizedBox(width: 10),
              ],
              Expanded(
                child: ClipRect(
                  child: AnimatedSwitcher(
                    duration: reduced
                        ? QsMotion.reducedFade
                        : const Duration(milliseconds: 260),
                    switchInCurve: QsMotion.easeEnter,
                    switchOutCurve: QsMotion.easeExit,
                    layoutBuilder: (current, previous) => Stack(
                      alignment: AlignmentDirectional.centerStart,
                      children: [...previous, if (current != null) current],
                    ),
                    transitionBuilder: (child, animation) {
                      if (reduced) {
                        return FadeTransition(opacity: animation, child: child);
                      }
                      return FadeTransition(
                        opacity: animation,
                        child: SlideTransition(
                          position: Tween<Offset>(
                            begin: const Offset(0, 0.45),
                            end: Offset.zero,
                          ).animate(animation),
                          child: child,
                        ),
                      );
                    },
                    // One size, always. Nothing here reads the scroll
                    // position: the bar is glass, and glass does not grow.
                    child: Text(
                      title,
                      key: ValueKey(title),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: QsType.title(t).copyWith(height: 1.25),
                    ),
                  ),
                ),
              ),
              for (final action in actions) ...[
                const SizedBox(width: 6),
                QsPressable(
                  borderRadius: 12,
                  onTap: action.onTap,
                  semanticLabel: action.badgeCount > 0
                      ? '${action.label}، ${action.badgeCount} غير مقروء'
                      : action.label,
                  minHitSize: 44,
                  child: Stack(
                    clipBehavior: Clip.none,
                    children: [
                      Container(
                        width: 40,
                        height: 40,
                        decoration: BoxDecoration(
                          color: t.paperDeep.withValues(alpha: .7),
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(color: t.line),
                        ),
                        child: Icon(action.icon, color: t.accent, size: 21),
                      ),
                      if (action.badgeCount > 0)
                        PositionedDirectional(
                          top: -5,
                          end: -5,
                          child: Container(
                            constraints: const BoxConstraints(
                                minWidth: 19, minHeight: 19),
                            padding:
                                const EdgeInsets.symmetric(horizontal: 5),
                            alignment: Alignment.center,
                            decoration: BoxDecoration(
                              color: t.brick,
                              borderRadius: BorderRadius.circular(999),
                              border:
                                  Border.all(color: t.paperRaised, width: 1.5),
                            ),
                            child: Text(
                              action.badgeCount > 99
                                  ? '99+'
                                  : '${action.badgeCount}',
                              style: QsType.micro(t).copyWith(
                                color: t.isDark ? t.paper : t.paperRaised,
                                fontSize: 10.5,
                                fontWeight: FontWeight.w900,
                                height: 1.1,
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ],
              const SizedBox(width: 6),
              QsPressable(
                borderRadius: 999,
                onTap: onProfile,
                semanticLabel: 'حسابي',
                minHitSize: 44,
                child: QsAvatar(
                  photoUrl: photoUrl,
                  frameAsset: frameAsset,
                  photoProvider: photoProvider,
                  name: name,
                  radius: 17,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Small helper for the circular initial avatars used in creator rows.
String qsInitials(String name) {
  final trimmed = name.trim();
  if (trimmed.isEmpty) return '؟';
  final parts =
      trimmed.split(RegExp(r'\s+')).where((p) => p.isNotEmpty).toList();
  String head(String value) => value.substring(0, 1);
  if (parts.length == 1) return head(parts.first);
  return parts.take(2).map(head).join();
}

/// Percent helper shared by the ring and progress bars.
int qsPercent(num value, num total) => total <= 0
    ? 0
    : math.min(100, math.max(0, ((value / total) * 100).round()));
