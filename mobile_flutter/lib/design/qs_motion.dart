// One motion vocabulary for the whole app (Phase 3, Slice A).
//
// Before this, motion spoke three dialects: the web-matched `QsMotion`,
// the games' alias table, and `native_fx` duplicates. Now there is one
// table ([QsMotion]), one pressable, one entrance, one shimmer; the
// aliases and the duplicate files are deleted (cleanup slice).
//
// Rules the shared widgets enforce so screens don't have to: transform and
// opacity only; interruptible (springs retarget, input is never blocked);
// press feedback inside 100ms; exits faster than entrances; reduced motion
// swaps movement for a 120ms fade or the final state, everywhere.

import 'dart:io' show Platform;
import 'dart:math' as math;
import 'dart:ui' show PointMode;

import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'qs_tokens.dart';

/// True when the platform asks for less motion.
///
/// Every shared widget honours it: movement becomes a 120ms fade or the
/// final state at once, scramble/odometer show their final value, shimmer
/// is static, confetti does not fall.
enum QsMotionMode { auto, full, reduced, off }

/// «تقليل الأنيميشن» setting (2027-01-02, same as web): auto senses the
/// device (system reduce-motion or a weak CPU), full/reduced/off override.
class QsMotionPref extends ChangeNotifier {
  QsMotionPref._();
  static final QsMotionPref instance = QsMotionPref._();
  static const _key = 'qs_motion_mode';
  QsMotionMode _mode = QsMotionMode.auto;
  QsMotionMode get mode => _mode;

  /// Bumped by every explicit choice, so a slow [load] that started
  /// before the member tapped a mode cannot land its older stored
  /// value over that tap.
  int _generation = 0;

  /// Writes run one at a time, in tap order: two rapid taps used to
  /// race their `getInstance` awaits and the older value could be
  /// the one left on disk, so the setting reverted on restart.
  Future<void> _writeQueue = Future<void>.value();

  bool get weakDevice {
    try {
      return isWeakProcessorCount(Platform.numberOfProcessors);
    } catch (_) {
      return false;
    }
  }

  /// A count of zero (or less) is the platform not answering, not a
  /// weak phone: it used to read as weak and quietly reduced motion
  /// for every «حسب الجهاز» member on such a device.
  static bool isWeakProcessorCount(int processors) =>
      processors > 0 && processors <= 4;

  /// Tolerant parse: a missing, unrecognised or wrong-typed stored
  /// value (a bool/int under this key made `getString` throw) means
  /// the auto default, never a crash.
  static QsMotionMode parseStored(Object? value) {
    final stored = value is String ? value.trim().toLowerCase() : value;
    return QsMotionMode.values.firstWhere((m) => m.name == stored,
        orElse: () => QsMotionMode.auto);
  }

  /// Never throws. This load is awaited before the first frame, so a
  /// storage failure here used to bubble into main's catch and open
  /// the configuration-missing screen instead of the app.
  Future<void> load() async {
    final generation = _generation;
    try {
      final prefs = await SharedPreferences.getInstance();
      if (generation != _generation) return;
      _mode = parseStored(prefs.get(_key));
      notifyListeners();
    } catch (_) {
      // Keep the current (auto) mode; the setting still works this run.
    }
  }

  /// Applies at once and persists in tap order. Returns whether the
  /// choice reached the device; a storage failure is reported through
  /// that false, never as an unhandled async error from a chip tap.
  Future<bool> setMode(QsMotionMode value) {
    _generation++;
    _mode = value;
    notifyListeners();
    final write = _writeQueue.then((_) async {
      try {
        final prefs = await SharedPreferences.getInstance();
        return await prefs.setString(_key, value.name);
      } catch (_) {
        return false;
      }
    });
    _writeQueue = write.then((_) {});
    return write;
  }
}

/// The mode decision, pure so it can be tested without a device:
/// an explicit full/reduced/off choice overrides both the system
/// reduce-motion flag and the weak-device sensor; only auto senses.
bool qsReduceMotionFor(QsMotionMode mode,
        {required bool system, required bool weakDevice}) =>
    switch (mode) {
      QsMotionMode.full => false,
      QsMotionMode.reduced || QsMotionMode.off => true,
      QsMotionMode.auto => system || weakDevice,
    };

bool qsReduceMotion(BuildContext context) {
  final system = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
  return qsReduceMotionFor(QsMotionPref.instance.mode,
      system: system, weakDevice: QsMotionPref.instance.weakDevice);
}

/// The one motion table. Durations are named for the job, not the widget,
/// so a sheet in the store and a sheet in the profile move as one app.
abstract final class QsMotion {
  /// Entrances, sheets, dialogs: fast out of the gate, long settle.
  static const Cubic easeEnter = Cubic(0.16, 1, 0.3, 1);

  /// Exits: slow start, gone. Exits run about half their entry duration.
  static const Cubic easeExit = Cubic(0.7, 0, 0.84, 0);

  /// Travel between places: tab/page movement, drawer, shared-axis.
  static const Cubic easeTravel = Cubic(0.65, 0, 0.35, 1);

  /// Press release, toggle, chip select, drawer settle.
  static const SpringDescription springSnap =
      SpringDescription(mass: 1, stiffness: 380, damping: 30);

  /// Sheet settle, card expand, avatar/frame swap.
  static const SpringDescription springSoft =
      SpringDescription(mass: 1, stiffness: 220, damping: 26);

  /// Press squash down; the release is [springSnap] back.
  static const Duration press = Duration(milliseconds: 120);

  /// The squash itself: uniform .97, tiles stretch x1.02 / squash y.96.
  static const double pressScale = 0.97;
  static const double pressTileScaleX = 1.02;
  static const double pressTileScaleY = 0.96;

  /// One item's staggered entrance; neighbours follow [staggerStep] apart,
  /// the whole cascade capped at [staggerCap] — past 8 items, together.
  static const Duration rise = Duration(milliseconds: 280);
  static const Duration staggerStep = Duration(milliseconds: 35);
  static const Duration staggerCap = Duration(milliseconds: 210);

  /// Pushed routes: shared-axis fade + 24px travel from the start side.
  static const Duration route = Duration(milliseconds: 280);
  static const Duration routeExit = Duration(milliseconds: 200);

  /// Shell tab switch: cross-fade + 12px toward the direction of travel.
  static const Duration tabSwitch = Duration(milliseconds: 220);

  /// Bottom sheets and origin-aware dialogs.
  static const Duration sheet = Duration(milliseconds: 320);
  static const Duration sheetExit = Duration(milliseconds: 200);

  /// One odometer digit's roll; digits start 30ms apart, least
  /// significant first.
  static const Duration odometer = Duration(milliseconds: 320);
  static const Duration odometerStagger = Duration(milliseconds: 30);

  /// Hero-title scramble-decode. Hero titles only, never body text.
  static const Duration scramble = Duration(milliseconds: 650);

  /// The ink stamp landing and settling.
  static const Duration stamp = Duration(milliseconds: 320);

  /// A paper confetti burst, launch to landing.
  static const Duration confetti = Duration(milliseconds: 1600);

  /// Wrong-answer shake and correct-answer pop.
  static const Duration shake = Duration(milliseconds: 300);
  static const Duration pop = Duration(milliseconds: 260);

  /// Skeleton shimmer sweep. It only starts after [shimmerWait] (a fast
  /// load never flashes it) and, once shown, stays at least
  /// [shimmerMinShown] so it cannot blink on and off.
  static const Duration shimmer = Duration(milliseconds: 1650);
  static const Duration shimmerWait = Duration(milliseconds: 300);
  static const Duration shimmerMinShown = Duration(milliseconds: 500);

  /// Scroll-linked top-bar condense range, in logical pixels.
  static const double headerCollapseRange = 120;

  /// Reduced-motion replacement for movement: a quick fade, or instant.
  static const Duration reducedFade = Duration(milliseconds: 120);

  /// A plain fade for content swaps.
  static const Duration fadeIn = Duration(milliseconds: 240);
}

/// How far into a cascade item [index] starts: 35ms steps, capped so the
/// whole cascade stays inside 210ms and item 7 onward arrive together.
Duration qsStaggerDelay(int index) {
  final steps = math.min(math.max(index, 0), 6);
  final delay = QsMotion.staggerStep * steps;
  return delay > QsMotion.staggerCap ? QsMotion.staggerCap : delay;
}

/// Staggered entrance: rise 14dp, fade in, settle from .985 scale.
///
/// [index] places the item in its cascade (see [qsStaggerDelay]). Reduced
/// motion shows the child in its final place at once. This replaces
/// the old entrance widgets with one behaviour.
class QsRise extends StatefulWidget {
  const QsRise({
    super.key,
    required this.child,
    this.index = 0,
    this.offset = 14,
    this.duration = QsMotion.rise,
  });

  final Widget child;
  final int index;

  /// Starting vertical offset in logical pixels.
  final double offset;
  final Duration duration;

  @override
  State<QsRise> createState() => _QsRiseState();
}

class _QsRiseState extends State<QsRise> with SingleTickerProviderStateMixin {
  late AnimationController _controller;
  CurvedAnimation? _progress;

  @override
  void initState() {
    super.initState();
    _build();
    _controller.forward();
  }

  void _build() {
    _controller = AnimationController(vsync: this);
    _retime();
  }

  /// Re-times the one controller. Recreating it on an index change would
  /// ask a SingleTickerProvider for a second ticker — lists that reorder
  /// their entrances hit exactly that.
  void _retime() {
    final delay = qsStaggerDelay(widget.index);
    _controller.duration = widget.duration + delay;
    // A zero duration at index 0 divided 0 by 0 and handed the
    // interval a NaN start.
    final totalMs = _controller.duration!.inMilliseconds;
    final start = totalMs <= 0 ? 0.0 : delay.inMilliseconds / totalMs;
    _progress?.dispose();
    _progress = CurvedAnimation(
      parent: _controller,
      curve: Interval(start.clamp(0.0, 0.9), 1, curve: QsMotion.easeEnter),
    );
  }

  @override
  void didUpdateWidget(covariant QsRise oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.index != widget.index ||
        oldWidget.duration != widget.duration) {
      _retime();
      // Never replay: a list inserting a row shifts every later index,
      // and restarting would blank finished entrances (opacity 0 also
      // drops them from the semantics tree).
      if (!_controller.isCompleted) _controller.forward();
    }
  }

  @override
  void dispose() {
    _progress?.dispose();
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (qsReduceMotion(context)) return widget.child;
    return AnimatedBuilder(
      animation: _progress!,
      // The card's raster is cached once; the rise only composites it
      // under a moving opacity/transform instead of repainting text,
      // shadows and images on every frame of the entrance.
      child: RepaintBoundary(child: widget.child),
      builder: (context, child) {
        final t = _progress!.value;
        return Opacity(
          opacity: t,
          child: Transform.translate(
            offset: Offset(0, widget.offset * (1 - t)),
            child: Transform.scale(scale: 0.985 + 0.015 * t, child: child),
          ),
        );
      },
    );
  }
}

/// The old entrance name. Same widget, unified timing.

/// Wraps a list of children in a [QsRise] cascade, in order. For a
/// `Column`/`Row` of known children; lazy lists pass `index:` themselves.
class QsStagger extends StatelessWidget {
  const QsStagger(
      {super.key,
      required this.children,
      this.axis = Axis.vertical,
      this.spacing = 0});

  final List<Widget> children;
  final Axis axis;
  final double spacing;

  @override
  Widget build(BuildContext context) {
    final risen = [
      for (var i = 0; i < children.length; i++)
        QsRise(index: i, child: children[i]),
    ];
    if (axis == Axis.horizontal) {
      return Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (var i = 0; i < risen.length; i++) ...[
            if (i > 0) SizedBox(width: spacing),
            risen[i],
          ],
        ],
      );
    }
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (var i = 0; i < risen.length; i++) ...[
          if (i > 0) SizedBox(height: spacing),
          risen[i],
        ],
      ],
    );
  }
}

/// Press feedback shared by every tappable: squash inside 120ms of the
/// finger landing, spring back on release ([QsMotion.springSnap], so it
/// retargets if the finger lands again mid-settle), keyboard activation,
/// a brass focus ring, and button semantics. [ripple] adds a soft ink
/// wash spreading from the touch point (380ms, clipped to the corners) —
/// the paper family's answer to a Material ripple. [feedbackOnly] gives
/// the squash/ripple to a surface that is not an action (a stat tile):
/// it answers the finger without claiming button semantics.
///
/// The squash is a transform only — layout never moves under the finger.
/// Tiles pass [squashX]/[squashY] for the stamped stretch; everything else
/// takes the uniform [scale]. [minHitSize] pads the hit area to at least
/// that many dp (44 for small icon buttons) without resizing the drawing.
/// When [semanticLabel] is given it replaces the child's semantics (one
/// action, one announcement); without it the child's own text stays
/// readable and the button role merges with it.
class QsPressable extends StatefulWidget {
  const QsPressable({
    super.key,
    required this.child,
    this.onTap,
    this.scale,
    this.squashX,
    this.squashY,
    this.borderRadius = QsRadius.card,
    this.semanticLabel,
    this.minHitSize,
    this.ringPadding = 0,
    this.ripple = false,
    this.feedbackOnly = false,
  });

  final Widget child;
  final VoidCallback? onTap;

  /// Uniform squash. Defaults to [QsMotion.pressScale].
  final double? scale;

  /// Per-axis squash for tiles; overrides [scale] on that axis.
  final double? squashX;
  final double? squashY;

  /// Corner radius of the focus ring.
  final double borderRadius;

  final String? semanticLabel;

  /// Minimum hit-area side in dp, e.g. 44 for a 34dp icon button.
  final double? minHitSize;

  /// Space reserved around the child for the focus ring. Zero (the app
  /// default) draws the ring over the child's edge and changes no layout;
  /// the game tiles pass 3, the clearance their ring always had.
  final double ringPadding;

  /// Ink wash from the touch point on press.
  final bool ripple;

  /// Squash/ripple without an action or button semantics.
  final bool feedbackOnly;

  @override
  State<QsPressable> createState() => _QsPressableState();
}

class _QsPressableState extends State<QsPressable>
    with TickerProviderStateMixin {
  /// 0 = at rest, 1 = fully squashed. Unbounded so the release spring can
  /// overshoot a hair past rest and settle, like a stamped tile.
  late final AnimationController _squash =
      AnimationController.unbounded(vsync: this);
  late final AnimationController _ripple = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 380),
  );
  bool _focused = false;

  /// Touch point as a fraction of the surface, for the ink wash.
  Offset _rippleOrigin = const Offset(.5, .5);

  double get _targetX => widget.squashX ?? widget.scale ?? QsMotion.pressScale;
  double get _targetY => widget.squashY ?? widget.scale ?? QsMotion.pressScale;

  bool get _answers => widget.onTap != null || widget.feedbackOnly;

  void _press(Offset localPosition) {
    if (!_answers || qsReduceMotion(context)) return;
    final remaining = (1 - _squash.value).clamp(0.0, 1.0);
    _squash.animateTo(
      1,
      duration: QsMotion.press * remaining,
      curve: QsMotion.easeEnter,
    );
    if (widget.ripple) {
      final box = context.findRenderObject() as RenderBox?;
      if (box != null && box.hasSize && !box.size.isEmpty) {
        _rippleOrigin = Offset(
          (localPosition.dx / box.size.width).clamp(0.0, 1.0),
          (localPosition.dy / box.size.height).clamp(0.0, 1.0),
        );
      }
      _ripple.forward(from: 0);
    }
  }

  void _release() {
    if (qsReduceMotion(context)) {
      _squash.value = 0;
      return;
    }
    _squash.animateWith(
      SpringSimulation(QsMotion.springSnap, _squash.value, 0, _squash.velocity),
    );
  }

  void _activate() => widget.onTap?.call();

  @override
  void dispose() {
    _squash.dispose();
    _ripple.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    final enabled = widget.onTap != null;
    final reduced = qsReduceMotion(context);

    Widget child = AnimatedBuilder(
      animation: _squash,
      // Cached raster under the squash transform: a pressed card
      // composites, it does not repaint its whole subtree per frame.
      child: RepaintBoundary(child: widget.child),
      builder: (context, child) {
        final v = reduced ? 0.0 : _squash.value;
        return Transform(
          transform: Matrix4.diagonal3Values(
            1 + (_targetX - 1) * v,
            1 + (_targetY - 1) * v,
            1,
          ),
          alignment: Alignment.center,
          child: child,
        );
      },
    );

    if (widget.ripple && !reduced) {
      // The ink wash rides over the squashing child, clipped to the
      // same corners, and never takes the touch itself.
      child = Stack(
        fit: StackFit.passthrough,
        children: [
          child,
          Positioned.fill(
            child: IgnorePointer(
              child: ClipRRect(
                borderRadius: BorderRadius.circular(widget.borderRadius),
                child: AnimatedBuilder(
                  animation: _ripple,
                  builder: (context, _) => CustomPaint(
                    painter: _InkWashPainter(
                      progress: QsMotion.easeEnter.transform(_ripple.value),
                      origin: _rippleOrigin,
                      color: t.brass,
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      );
    }

    if (widget.minHitSize != null) {
      // Align with unit factors sizes to the child (then the minimum
      // constraints lift it to the hit size); a plain Center would expand
      // to fill whatever row or wrap the button sits in.
      child = ConstrainedBox(
        constraints: BoxConstraints(
            minWidth: widget.minHitSize!, minHeight: widget.minHitSize!),
        child: Align(
          alignment: Alignment.center,
          widthFactor: 1,
          heightFactor: 1,
          child: child,
        ),
      );
    }

    // The focus ring sits outside the squash so it stays crisp and still.
    final ringColor =
        _focused && enabled ? t.brassBright : t.paper.withValues(alpha: 0);
    if (widget.ringPadding > 0) {
      child = DecoratedBox(
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(widget.borderRadius + 3),
          border: Border.all(color: ringColor, width: 3),
        ),
        child:
            Padding(padding: EdgeInsets.all(widget.ringPadding), child: child),
      );
    } else {
      child = DecoratedBox(
        position: DecorationPosition.foreground,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(widget.borderRadius),
          border: Border.all(color: ringColor, width: 3),
        ),
        child: child,
      );
    }

    child = Listener(
      onPointerDown: (event) => _press(event.localPosition),
      onPointerUp: (_) => _release(),
      onPointerCancel: (_) => _release(),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: enabled ? _activate : null,
        child: child,
      ),
    );

    child = FocusableActionDetector(
      enabled: enabled,
      mouseCursor: enabled ? SystemMouseCursors.click : MouseCursor.defer,
      shortcuts: const <ShortcutActivator, Intent>{
        SingleActivator(LogicalKeyboardKey.enter): ActivateIntent(),
        SingleActivator(LogicalKeyboardKey.space): ActivateIntent(),
      },
      actions: <Type, Action<Intent>>{
        ActivateIntent: CallbackAction<ActivateIntent>(
          onInvoke: (_) {
            _activate();
            return null;
          },
        ),
      },
      onShowFocusHighlight: (value) {
        if (mounted && value != _focused) {
          setState(() => _focused = value);
        }
      },
      child: child,
    );

    if (widget.feedbackOnly && !enabled) {
      // Answers the finger, claims nothing: the child's own semantics
      // (a stat's label and value) stay exactly as they were.
      return child;
    }
    if (widget.semanticLabel != null) {
      return Semantics(
        container: true,
        button: true,
        enabled: enabled,
        label: widget.semanticLabel,
        onTap: enabled ? _activate : null,
        child: ExcludeSemantics(child: child),
      );
    }
    return MergeSemantics(
      child: Semantics(
        button: enabled,
        enabled: enabled,
        onTap: enabled ? _activate : null,
        child: child,
      ),
    );
  }
}

/// The press ink wash: a brass disc growing from the touch point to
/// cover the surface while it fades out — feedback where the finger
/// landed, gone in 380ms, never blocking the next tap.
class _InkWashPainter extends CustomPainter {
  const _InkWashPainter({
    required this.progress,
    required this.origin,
    required this.color,
  });

  final double progress;
  final Offset origin;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    if (progress <= 0 || progress >= 1) return;
    final center = Offset(origin.dx * size.width, origin.dy * size.height);
    final reach = math.sqrt(size.width * size.width + size.height * size.height);
    canvas.drawCircle(
      center,
      reach * progress,
      Paint()..color = color.withValues(alpha: .13 * (1 - progress)),
    );
  }

  @override
  bool shouldRepaint(_InkWashPainter old) =>
      old.progress != progress || old.origin != origin || old.color != color;
}

/// Sweeping highlight over skeleton blocks: one band across all shapes,
/// 1650ms, starting only after a 300ms wait so a fast load never flashes
/// it. Reduced motion (or [enabled] false) leaves the shapes static.
class QsShimmer extends StatefulWidget {
  const QsShimmer(
      {super.key,
      required this.child,
      this.enabled = true,
      this.delay = QsMotion.shimmerWait});

  final Widget child;
  final bool enabled;

  /// Wait before the first sweep. Pass [Duration.zero] for a surface that
  /// is already known to be loading.
  final Duration delay;

  @override
  State<QsShimmer> createState() => _QsShimmerState();
}

class _QsShimmerState extends State<QsShimmer>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;

  @override
  void initState() {
    super.initState();
    // Created here, not lazily: a reduced-motion build never touches the
    // controller, and creating a ticker inside dispose() is unsafe.
    _controller = AnimationController(
      vsync: this,
      duration: QsMotion.shimmer + widget.delay,
    );
    if (widget.enabled) _controller.repeat();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (qsReduceMotion(context)) {
      _controller.stop();
    } else if (widget.enabled && !_controller.isAnimating) {
      _controller.repeat();
    }
  }

  @override
  void didUpdateWidget(covariant QsShimmer oldWidget) {
    super.didUpdateWidget(oldWidget);
    // The sweep length is baked into the controller at init; a new
    // delay used to leave the wait fraction dividing by the old
    // total, so the band started at the wrong point (or never).
    if (oldWidget.delay != widget.delay) {
      _controller.duration = QsMotion.shimmer + widget.delay;
    }
    // Reduced motion wins over enabled here too: toggling enabled
    // back on used to restart the repeat ticker behind the static
    // child build() returns in reduced mode.
    if (widget.enabled &&
        !qsReduceMotion(context) &&
        !_controller.isAnimating) {
      _controller.repeat();
    } else if ((!widget.enabled || qsReduceMotion(context)) &&
        _controller.isAnimating) {
      _controller.stop();
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.enabled || qsReduceMotion(context)) return widget.child;
    final t = context.qs;
    final highlight = t.isDark
        ? t.brass.withValues(alpha: .14)
        : t.paperRaised.withValues(alpha: .75);
    final waitFraction =
        widget.delay.inMilliseconds / _controller.duration!.inMilliseconds;
    return AnimatedBuilder(
      animation: _controller,
      child: RepaintBoundary(child: widget.child),
      builder: (context, child) {
        final raw = _controller.value;
        if (raw < waitFraction) return child!;
        final phase = (raw - waitFraction) / (1 - waitFraction);
        final slide = phase * 2 - 1; // -1 -> 1
        // The band travels from the reading start: in RTL that is the
        // right edge, so the sweep mirrors with directionality.
        final rtl = Directionality.of(context) == TextDirection.rtl;
        final begin =
            rtl ? Alignment(0.6 - slide, 0) : Alignment(slide - 0.6, 0);
        final end =
            rtl ? Alignment(-0.6 - slide, 0) : Alignment(slide + 0.6, 0);
        return ShaderMask(
          blendMode: BlendMode.srcATop,
          shaderCallback: (rect) => LinearGradient(
            begin: begin,
            end: end,
            colors: [Colors.transparent, highlight, Colors.transparent],
            stops: const [0.2, 0.5, 0.8],
          ).createShader(rect),
          child: child,
        );
      },
    );
  }
}

/// Wrong-answer shake: three oscillations over 300ms, replayed whenever
/// [trigger] changes. Reduced motion: no movement (the brick flash the
/// caller paints carries the verdict).
class QsShake extends StatefulWidget {
  const QsShake({super.key, required this.child, required this.trigger});

  final Widget child;

  /// Change this value (a counter, the wrong answer) to shake again.
  final Object? trigger;

  @override
  State<QsShake> createState() => _QsShakeState();
}

class _QsShakeState extends State<QsShake> with SingleTickerProviderStateMixin {
  late final AnimationController _controller;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(vsync: this, duration: QsMotion.shake);
  }

  @override
  void didUpdateWidget(covariant QsShake oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.trigger != widget.trigger && !qsReduceMotion(context)) {
      _controller.forward(from: 0);
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (qsReduceMotion(context)) return widget.child;
    return AnimatedBuilder(
      animation: _controller,
      child: RepaintBoundary(child: widget.child),
      builder: (context, child) {
        final t = _controller.value;
        final dx = math.sin(t * math.pi * 6) * 7 * (1 - t);
        return Transform.translate(offset: Offset(dx, 0), child: child);
      },
    );
  }
}

/// Correct-answer pop: 1 → 1.12 → 1 over 260ms, replayed whenever
/// [trigger] changes. [playOnMount] also pops once as it appears —
/// for result moments that build fresh (a game's mascot landing).
/// Reduced motion: final state, no pop.
class QsPop extends StatefulWidget {
  const QsPop({
    super.key,
    required this.child,
    required this.trigger,
    this.playOnMount = false,
  });

  final Widget child;
  final Object? trigger;
  final bool playOnMount;

  @override
  State<QsPop> createState() => _QsPopState();
}

class _QsPopState extends State<QsPop> with SingleTickerProviderStateMixin {
  late final AnimationController _controller;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(vsync: this, duration: QsMotion.pop);
    if (widget.playOnMount) {
      // After the first frame, so reduced-motion is known and the pop
      // is seen rather than spent before paint.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && !qsReduceMotion(context)) _controller.forward();
      });
    }
  }

  @override
  void didUpdateWidget(covariant QsPop oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.trigger != widget.trigger && !qsReduceMotion(context)) {
      _controller.forward(from: 0);
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (qsReduceMotion(context)) return widget.child;
    return AnimatedBuilder(
      animation: _controller,
      child: RepaintBoundary(child: widget.child),
      builder: (context, child) {
        final t = _controller.value;
        final scale = 1 + 0.12 * math.sin(t * math.pi) * (1 - t * 0.35);
        return Transform.scale(scale: t == 0 ? 1 : scale, child: child);
      },
    );
  }
}

/// Opacity of a reduced-motion route fade at animation [value].
///
/// The route's own durations stay 280/200ms (they are fixed when the
/// route is built, before any context can read the setting), so the
/// 120ms [QsMotion.reducedFade] the design promises is mapped onto
/// the first slice of the transition instead of stretching the fade
/// across the whole of it, as a bare [FadeTransition] did.
double qsReducedRouteOpacity(double value, {required bool reversing}) {
  final total = reversing ? QsMotion.routeExit : QsMotion.route;
  final fadeFraction =
      QsMotion.reducedFade.inMilliseconds / total.inMilliseconds;
  final progress =
      (reversing ? (1 - value) / fadeFraction : value / fadeFraction)
          .clamp(0.0, 1.0);
  return reversing ? 1 - progress : progress;
}

/// A pushed route on the shared axis: fade + 24px travel from the start
/// side (the right in RTL), 280ms in on [QsMotion.easeTravel], 200ms out
/// on [QsMotion.easeExit]. Reduced motion cross-fades in 120ms.
///
/// Replaces raw `MaterialPageRoute` pushes as screens are swept:
/// `Navigator.push(context, QsRoute(builder: (_) => const StoreScreen()))`.
///
/// The route itself supplies what a bare [PageRouteBuilder] does not and
/// several screens (shell tabs first, routes second) never bring: a
/// [Material] ancestor on the paper sheet, so text inherits the theme's
/// default style instead of Flutter's missing-Material fallback (yellow
/// double underlines), Material-only widgets (SwitchListTile, ListTile,
/// TextField) build instead of throwing into the grey error box, and the
/// page background is the paper token instead of transparent-over-black.
/// The top safe area is consumed here too, so a pushed screen's first row
/// (the back pill) never sits under the status bar; a screen with its own
/// Scaffold/SafeArea simply sees the inset already spent. Bottom is left
/// alone: bottom bars and CTAs own that inset themselves.
class QsRoute<T> extends PageRouteBuilder<T> {
  QsRoute({required WidgetBuilder builder, super.settings})
      : super(
          transitionDuration: QsMotion.route,
          reverseTransitionDuration: QsMotion.routeExit,
          pageBuilder: (context, animation, secondaryAnimation) => Material(
            color: context.qs.paper,
            child: SafeArea(
              bottom: false,
              child: Builder(builder: builder),
            ),
          ),
          transitionsBuilder: (context, animation, secondaryAnimation, child) {
            // «إيقاف» means no movement at all, the fade included;
            // it used to be indistinguishable from «مخفف» here.
            if (QsMotionPref.instance.mode == QsMotionMode.off) {
              return child;
            }
            if (qsReduceMotion(context)) {
              return AnimatedBuilder(
                animation: animation,
                child: RepaintBoundary(child: child),
                builder: (context, child) => Opacity(
                  opacity: qsReducedRouteOpacity(animation.value,
                      reversing:
                          animation.status == AnimationStatus.reverse),
                  child: child,
                ),
              );
            }
            final rtl = Directionality.of(context) == TextDirection.rtl;
            // Curve applied by hand: building a CurvedAnimation inside
            // transitionsBuilder allocated one (and a listener) per
            // frame of every route change. The boundary caches the
            // incoming page's raster so the fade/travel composites it
            // instead of repainting the whole screen each frame.
            return AnimatedBuilder(
              animation: animation,
              child: RepaintBoundary(child: child),
              builder: (context, child) {
                final reversing = animation.status == AnimationStatus.reverse;
                final t = (reversing ? QsMotion.easeExit : QsMotion.easeTravel)
                    .transform(animation.value);
                final travel = 24 * (1 - t) * (rtl ? 1 : -1);
                return Opacity(
                  opacity: t,
                  child: Transform.translate(
                      offset: Offset(travel, 0), child: child),
                );
              },
            );
          },
        );
}

/// The sheet a screen is printed on: paper with a whisper of grain.
///
/// The grain is a deterministic dot grid painted once (the web uses two
/// repeating gradients for the same whisper), re-inked from the line token
/// so dark mode needs no second asset. Put it behind a whole screen; use
/// [raised] for a panel that sits on the sheet, [dense] for covers and
/// small stamped panels. Promoted from the games' `QsPaper`.
class QsPaper extends StatelessWidget {
  const QsPaper(
      {super.key,
      required this.child,
      this.raised = false,
      this.dense = false});

  final Widget child;

  /// Raised paper (`paperRaised`) instead of the page sheet.
  final bool raised;

  /// Denser grain ([QsGrain.stepDense]).
  final bool dense;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    return Stack(
      fit: StackFit.passthrough,
      children: [
        Positioned.fill(
          child: ColoredBox(color: raised ? t.paperRaised : t.paper),
        ),
        Positioned.fill(
          child: RepaintBoundary(
            child: CustomPaint(
              painter: _PaperGrainPainter(
                t.line,
                step: dense ? QsGrain.stepDense : QsGrain.step,
              ),
            ),
          ),
        ),
        child,
      ],
    );
  }
}

/// Deterministic grain: one dot every [step] dp, alternate rows offset, so
/// the sheet reads as paper at arm's length and disappears up close.
class _PaperGrainPainter extends CustomPainter {
  const _PaperGrainPainter(this.line, {required this.step});

  final Color line;
  final double step;

  @override
  void paint(Canvas canvas, Size size) {
    // One drawPoints for the whole sheet instead of ~4,000 drawCircle
    // calls on a phone-sized page: same dots, a fraction of the first
    // paint's recording cost. The boundary above caches the raster.
    final paint = Paint()
      ..color = line.withValues(alpha: line.a * QsGrain.alphaFactor)
      ..strokeWidth = QsGrain.dotRadius * 2
      ..strokeCap = StrokeCap.round;
    final dots = <Offset>[];
    var row = 0;
    for (var y = step / 2; y < size.height; y += step, row++) {
      final offset = row.isEven ? step / 2 : step;
      for (var x = offset; x < size.width; x += step) {
        dots.add(Offset(x, y));
      }
    }
    canvas.drawPoints(PointMode.points, dots, paint);
  }

  @override
  bool shouldRepaint(_PaperGrainPainter oldDelegate) =>
      oldDelegate.line != line || oldDelegate.step != step;
}
