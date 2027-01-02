import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';

import 'qs_tokens.dart';
import 'theme_pref.dart';

/// The theme change, done under a cover.
///
/// The web sweeps a shader across the page, flips the palette while the page is
/// hidden, and sweeps it away. Flutter cannot run that pack, so this is the
/// same idea with the tools the platform has: a sheet of the *old* paper rises
/// to fill the screen, the theme is committed while nothing can be seen
/// changing, and the sheet lifts off the new paper.
///
/// The guarantee that matters is the last one: a member is never left looking
/// at a cover that does not lift, and the theme always changes. Every path
/// below ends with the commit done and the cover open — reduce-motion, a
/// reduced frame budget, a widget tree that goes away mid-flip, or an
/// exception. When the animation cannot run, the theme flips immediately and
/// nothing is shown.
class ThemeFlipLayer extends StatefulWidget {
  const ThemeFlipLayer({
    super.key,
    required this.pref,
    required this.child,
  });

  final ThemePref pref;
  final Widget child;

  /// How long the sheet takes to cover, and to lift. Short enough to read as a
  /// gesture, long enough that the palette change is never seen half-done.
  /// Mutable so a drive can slow the flip enough to photograph the cover.
  /// Production never touches it.
  static Duration coverDuration = const Duration(milliseconds: 240);

  /// Set by a drive that has to see the cover. The emulator runs with system
  /// animations off, which is exactly the case this widget deliberately skips
  /// (reduce-motion), so without this a run can never photograph the sheet -
  /// it only ever catches the app after the flip. Production never sets it.
  static bool? forceCover;

  /// If covering has not finished by this point, the animation is treated as
  /// unavailable: the theme commits and the cover opens at once.
  static const Duration coverCeiling = Duration(milliseconds: 900);

  @override
  State<ThemeFlipLayer> createState() => _ThemeFlipLayerState();
}

class _ThemeFlipLayerState extends State<ThemeFlipLayer>
    with SingleTickerProviderStateMixin {
  late final AnimationController _cover = AnimationController(
    vsync: this,
    duration: ThemeFlipLayer.coverDuration,
    value: 0,
    // The widget decides for itself whether to animate at all (_canAnimate
    // reads the reduce-motion flag), so the controller must not also shorten
    // the animation to nothing when the system has animations off - that is
    // what made the cover go from 0 to 1 in one frame.
    animationBehavior: AnimationBehavior.preserve,
  );

  /// The paper colour that was on screen when the flip started: the cover has
  /// to look like the page it is hiding.
  Color _coverColor = const Color(0xFFF7F3EA);
  bool _busy = false;
  bool _disposed = false;

  @override
  void initState() {
    super.initState();
    widget.pref.cover = _run;
  }

  @override
  void didUpdateWidget(ThemeFlipLayer oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.pref != widget.pref) {
      // Only take back a cover that is still ours: another layer may
      // have mounted over the old preference since, and clearing
      // unconditionally (dispose already guards this) left that layer
      // mounted with no cover at all.
      if (oldWidget.pref.cover == _run) oldWidget.pref.cover = null;
      widget.pref.cover = _run;
    }
  }

  @override
  void dispose() {
    _disposed = true;
    if (widget.pref.cover == _run) widget.pref.cover = null;
    _cover.dispose();
    super.dispose();
  }

  /// Whether the cover may be drawn at all right now. A member who asked the
  /// phone to reduce motion, a tree that is not mounted, or an app that is not
  /// in front gets the immediate flip instead.
  bool get _canAnimate {
    if (!mounted || _disposed) return false;
    if (ThemeFlipLayer.forceCover == true) return true;
    final lifecycle = WidgetsBinding.instance.lifecycleState;
    if (lifecycle != null && lifecycle != AppLifecycleState.resumed) {
      return false;
    }
    final media = MediaQuery.maybeOf(context);
    if (media != null && media.disableAnimations) return false;
    if (!TickerMode.of(context)) return false;
    return true;
  }

  /// Commits [apply] with the screen covered, and always ends uncovered.
  Future<void> _run(Future<void> Function() apply) async {
    if (_busy) {
      // A second change while the sheet is up: it belongs to the same flip.
      await apply();
      return;
    }
    _busy = true;
    var applied = false;
    try {
      if (_canAnimate) {
        _coverColor = context.qs.paper;
        _cover.duration = ThemeFlipLayer.coverDuration;
        // The ceiling is a guard on a cover that never finishes, not a second
        // copy of its length: a drive that slows the cover for a screenshot
        // was hitting this timeout and getting the immediate flip instead.
        final ceiling = ThemeFlipLayer.coverDuration + ThemeFlipLayer.coverCeiling;
        await _cover.forward(from: 0).timeout(ceiling);
        await apply();
        applied = true;
        // The rebuild that repaints the app in the new palette lands on the
        // next frame; lifting before it would show the flip. Bounded like
        // the cover itself: backgrounded mid-flip, no frame may come for
        // a long while, and an unbounded wait held the sheet up (and
        // _busy set) until the member returned.
        await SchedulerBinding.instance.endOfFrame
            .timeout(ceiling, onTimeout: () {});
        if (!_disposed) {
          await _cover.reverse().timeout(ceiling);
        }
      } else {
        await apply();
        applied = true;
      }
    } on TimeoutException {
      // The sheet never finished: treat it as unavailable.
    } catch (_) {
      // A cover that cannot finish must not swallow the change.
    } finally {
      if (!applied) {
        try {
          await apply();
        } catch (_) {
          // Nothing further to do: the caller's own error handling owns it.
        }
      }
      if (!_disposed) {
        _cover.value = 0;
      }
      _busy = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    return Stack(
      fit: StackFit.expand,
      children: [
        widget.child,
        // Never intercepts a touch: a member can still tap through the
        // instant it is gone, and it is gone within a quarter second.
        IgnorePointer(
          child: AnimatedBuilder(
            animation: _cover,
            builder: (context, _) {
              final v = _cover.value;
              if (v <= 0.001) return const SizedBox.shrink();
              final eased = Curves.easeInOutCubic.transform(v);
              return Opacity(
                opacity: eased,
                child: Transform.scale(
                  scale: 0.985 + 0.015 * eased,
                  child: DecoratedBox(
                    decoration: BoxDecoration(color: _coverColor),
                  ),
                ),
              );
            },
          ),
        ),
      ],
    );
  }
}
