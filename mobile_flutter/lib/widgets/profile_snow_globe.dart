// The profile snow globe: tap the avatar and the framed photo stands
// inside a glass ball of snow you can drag and shake.
//
// The web twin is a frame, not a view: `frame_snow_globe`
// (`src/components/rewards/SnowGlobeFrame.tsx` over the React Bits WebGL
// globe in `src/components/reactbits/SnowGlobe.tsx`) replaces the avatar
// itself, so the glass springs and tilts under the finger, the photo pans
// inside it, and thousands of flakes kick up and settle into a pile on
// the globe's floor. Tapping that avatar opens the VIP lanyard card
// instead. Youssef asked for the tap itself to show the globe («الكرة
// التلج اللي هي فيها تلج من جوة لما شدها تتحرك كده والتلج يتحرك»), so
// here the tap opens this view for whatever frame is equipped, and the
// drag/shake behaviour is the web globe's, redrawn natively: the ball
// travels a little with the hand and springs back, tilts with the throw,
// the snow takes the opposite kick, flutters down, and piles at the
// bottom until the next shake lifts it.
//
// One painter, one ticker, ~140 flakes in normalised globe coordinates.
// The ticker stops once every flake has settled and the ball is at rest,
// and reduced motion draws the snow still and ignores the shake.
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';

import '../design/qs_motion.dart';
import '../design/qs_tokens.dart';
import '../design/qs_widgets.dart';

/// Opens the snow globe for one member: their photo inside the frame they
/// have equipped ([frameAsset] from `QsFrames.assetFor`, null for the
/// plain ring). Scrim, card and motion follow the sheet vocabulary:
/// 320ms in on the enter curve, 200ms out, fade only under reduced
/// motion, tap outside or «إغلاق» to leave.
Future<void> showQsSnowGlobe(
  BuildContext context, {
  String? photoUrl,
  String? frameAsset,
  String? name,
}) {
  final t = context.qs;
  return Navigator.of(context, rootNavigator: true).push<void>(
    PageRouteBuilder<void>(
      opaque: false,
      barrierDismissible: true,
      barrierLabel: 'إغلاق',
      barrierColor: t.scrim,
      transitionDuration: QsMotion.sheet,
      reverseTransitionDuration: QsMotion.sheetExit,
      pageBuilder: (context, animation, secondaryAnimation) {
        return _SnowGlobeCard(
          photoUrl: photoUrl,
          frameAsset: frameAsset,
          name: name,
        );
      },
      transitionsBuilder: (context, animation, secondaryAnimation, child) {
        if (qsReduceMotion(context)) {
          return FadeTransition(opacity: animation, child: child);
        }
        final curved = CurvedAnimation(
          parent: animation,
          curve: QsMotion.easeEnter,
          reverseCurve: QsMotion.easeExit,
        );
        return FadeTransition(
          opacity: curved,
          child: AnimatedBuilder(
            animation: curved,
            child: child,
            builder: (context, child) => Transform.scale(
              scale: 0.92 + 0.08 * curved.value,
              child: child,
            ),
          ),
        );
      },
    ),
  );
}

/// Makes an avatar open its snow globe on tap, with the press squash and
/// the semantic label in one place so every profile header behaves the
/// same. The camera badge beside the avatar keeps its own tap: it is a
/// sibling drawn after this, so it wins its corner.
class QsSnowGlobeAvatarTap extends StatelessWidget {
  const QsSnowGlobeAvatarTap({
    super.key,
    required this.child,
    this.photoUrl,
    this.frameAsset,
    this.name,
  });

  final Widget child;
  final String? photoUrl;
  final String? frameAsset;
  final String? name;

  @override
  Widget build(BuildContext context) {
    return QsPressable(
      borderRadius: 999,
      semanticLabel: 'اعرض كرة التلج',
      onTap: () => showQsSnowGlobe(
        context,
        photoUrl: photoUrl,
        frameAsset: frameAsset,
        name: name,
      ),
      child: child,
    );
  }
}

/// The card the globe stands on: title, ball, one line of how to play,
/// and the way out. Raised paper with the hard offset shadow, like every
/// other surface, so it reads on the scrim in both themes.
class _SnowGlobeCard extends StatelessWidget {
  const _SnowGlobeCard({this.photoUrl, this.frameAsset, this.name});

  final String? photoUrl;
  final String? frameAsset;
  final String? name;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    final width = MediaQuery.sizeOf(context).width;
    final diameter = math.min(width - 112, 300.0);
    final displayName = (name ?? '').trim();
    return SafeArea(
      child: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(QsSpace.page),
          child: Container(
            padding: const EdgeInsets.fromLTRB(
                QsSpace.lg, QsSpace.lg, QsSpace.lg, QsSpace.md),
            decoration: BoxDecoration(
              color: t.paperRaised,
              borderRadius: BorderRadius.circular(28),
              border: Border.all(color: t.lineStrong),
              boxShadow: t.hardShadow(dx: 3, dy: 3),
            ),
            child: Material(
              type: MaterialType.transparency,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text('كرة التلج', style: QsType.section(t)),
                  if (displayName.isNotEmpty) ...[
                    const SizedBox(height: 2),
                    Text(displayName,
                        style: QsType.small(t),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis),
                  ],
                  const SizedBox(height: QsSpace.md),
                  QsSnowGlobe(
                    photoUrl: photoUrl,
                    frameAsset: frameAsset,
                    name: name,
                    diameter: diameter,
                  ),
                  const SizedBox(height: QsSpace.md),
                  Text(
                    'اسحب الكرة وهزها عشان التلج يتحرك',
                    style: QsType.small(t),
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: QsSpace.sm),
                  QsPressable(
                    borderRadius: 999,
                    semanticLabel: 'إغلاق',
                    minHitSize: 44,
                    onTap: () => Navigator.of(context).maybePop(),
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 22, vertical: 9),
                      decoration: BoxDecoration(
                        color: t.primaryFill,
                        borderRadius: BorderRadius.circular(999),
                      ),
                      child: Text('إغلاق',
                          style: QsType.button(t, color: t.onPrimary)),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// One snowflake, in globe coordinates: the ball is the unit circle,
/// x right, y down. [r] is the flake's radius in the same units, so the
/// physics never knows the pixel size it will be drawn at.
class QsSnowflake {
  QsSnowflake({
    required this.x,
    required this.y,
    required this.r,
    required this.alpha,
    required this.phase,
    this.settled = false,
  });

  double x;
  double y;
  double vx = 0;
  double vy = 0;
  final double r;
  final double alpha;
  final double phase;
  bool settled;
}

/// The interactive globe itself: framed avatar under glass, snow over it,
/// drag to shake. Sized by [diameter]; everything inside scales with it.
class QsSnowGlobe extends StatefulWidget {
  const QsSnowGlobe({
    super.key,
    this.photoUrl,
    this.frameAsset,
    this.name,
    this.diameter = 300,
  });

  final String? photoUrl;
  final String? frameAsset;
  final String? name;
  final double diameter;

  /// Modest on purpose: the web globe runs thousands of flakes in a
  /// shader, a phone painter wants a count that holds 60fps beside the
  /// photo, and 140 still reads as a ball full of snow at this size.
  static const int particleCount = 140;

  @override
  State<QsSnowGlobe> createState() => _QsSnowGlobeState();
}

class _QsSnowGlobeState extends State<QsSnowGlobe>
    with SingleTickerProviderStateMixin {
  /// Fixed seed: the same opening snowfall every time, and tests can
  /// rely on the pile forming instead of hoping a random draw settles.
  final math.Random _random = math.Random(20261214);
  late final List<QsSnowflake> _flakes = _seedFlakes();
  final ValueNotifier<int> _frame = ValueNotifier<int>(0);
  late final Ticker _ticker = createTicker(_tick);

  Duration? _lastTick;
  double _clock = 0;
  double _agitation = 0;
  Offset _offset = Offset.zero;
  Offset _offsetVelocity = Offset.zero;
  double _tilt = 0;
  bool _dragging = false;
  bool _reducedMotion = false;

  /// The pile's top surface at [x]: the ball's floor lifted by a mound
  /// that is deepest in the middle, the way the web pile rests. The
  /// painter draws this same curve, so flakes settle on what is seen.
  static double pileTop(double x) {
    final floor = math.sqrt(math.max(0.0, 1 - x * x));
    return floor - (0.05 + 0.13 * (1 - x * x));
  }

  List<QsSnowflake> _seedFlakes() {
    return List<QsSnowflake>.generate(QsSnowGlobe.particleCount, (i) {
      final r = 0.010 + _random.nextDouble() * 0.018;
      final alpha = 0.55 + _random.nextDouble() * 0.45;
      final phase = _random.nextDouble() * math.pi * 2;
      // A little over half starts already piled, the rest mid-air, so
      // the first thing seen is snow falling onto snow.
      if (i % 20 < 11) {
        final x = (_random.nextDouble() * 2 - 1) * 0.82;
        return QsSnowflake(
          x: x,
          y: pileTop(x) - r * 0.4 - _random.nextDouble() * 0.03,
          r: r,
          alpha: alpha,
          phase: phase,
          settled: true,
        );
      }
      final angle = _random.nextDouble() * math.pi * 2;
      final radius = math.sqrt(_random.nextDouble()) * 0.8;
      return QsSnowflake(
        x: math.cos(angle) * radius,
        y: math.sin(angle) * radius - 0.15,
        r: r,
        alpha: alpha,
        phase: phase,
      );
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // qsReduceMotion, not the system flag alone: the in-app
    // setting / weak-device sensor must still the snow too.
    _reducedMotion = qsReduceMotion(context);
    if (_reducedMotion) {
      _ticker.stop();
      _lastTick = null;
    } else {
      _wake();
    }
  }

  @override
  void dispose() {
    _ticker.dispose();
    _frame.dispose();
    super.dispose();
  }

  void _wake() {
    if (_reducedMotion || _ticker.isActive) return;
    _lastTick = null;
    _ticker.start();
  }

  void _tick(Duration elapsed) {
    final last = _lastTick;
    _lastTick = elapsed;
    if (last == null) return;
    // Cap the step: a dropped frame must not teleport the snow through
    // the glass.
    final dt = math.min((elapsed - last).inMicroseconds / 1e6, 1 / 30);
    if (dt <= 0) return;
    _clock += dt;
    _step(dt);
    _frame.value++;
    final atRest = !_dragging &&
        _agitation < 0.02 &&
        _offset.distance < 0.5 &&
        _offsetVelocity.distance < 5 &&
        _flakes.every((f) => f.settled);
    if (atRest) {
      _offset = Offset.zero;
      _offsetVelocity = Offset.zero;
      _tilt = 0;
      _ticker.stop();
      _lastTick = null;
      _frame.value++;
    }
  }

  void _step(double dt) {
    _agitation *= math.exp(-2.2 * dt);

    // The ball springs home once the hand lets go, and leans into the
    // throw while it travels — the web globe's spring and tilt, in
    // pixels because the travel is a pixel affordance, not physics.
    if (!_dragging) {
      final accel = -_offset * 90 - _offsetVelocity * 14;
      _offsetVelocity += accel * dt;
      _offset += _offsetVelocity * dt;
    }
    final tiltTarget = (_offsetVelocity.dx / 900).clamp(-0.14, 0.14).toDouble();
    _tilt += (tiltTarget - _tilt) * math.min(1, dt * 10);

    for (final f in _flakes) {
      if (f.settled) {
        // A hard enough shake lifts the pile back into the air, deepest
        // flakes last, the way the web pile erodes from its surface.
        if (_agitation > 0.25 &&
            _random.nextDouble() < (_agitation - 0.25) * dt * 6) {
          f.settled = false;
          f.vy = -(0.25 + _random.nextDouble() * 0.7) * _agitation;
          f.vx = (_random.nextDouble() * 2 - 1) * 0.5 * _agitation;
        }
        continue;
      }
      // Fall toward a terminal speed set by size — big flakes sink
      // faster — with a sideways flutter, and let the fluid eat any
      // throw the shake gave it.
      final terminal = 0.16 + f.r * 9;
      f.vy += (terminal - f.vy) * math.min(1, dt * 2.2);
      f.vx += math.sin(_clock * 1.7 + f.phase) * 0.05 * dt;
      final drag = math.exp(-1.6 * dt);
      f.vx *= drag;
      if (_agitation > 0.03) {
        final kick = _agitation * 1.4 * math.sqrt(dt);
        f.vx += (_random.nextDouble() * 2 - 1) * kick;
        f.vy += (_random.nextDouble() * 2 - 1) * kick;
      }
      f.x += f.vx * dt;
      f.y += f.vy * dt;

      // The glass wall: project back inside and reflect, damped.
      final d = math.sqrt(f.x * f.x + f.y * f.y);
      final limit = 1 - f.r;
      if (d > limit && d > 0) {
        final nx = f.x / d;
        final ny = f.y / d;
        f.x = nx * limit;
        f.y = ny * limit;
        final vn = f.vx * nx + f.vy * ny;
        if (vn > 0) {
          f.vx -= nx * vn * 1.45;
          f.vy -= ny * vn * 1.45;
        }
      }

      // The pile: land soft and stay, land hard and bounce off it.
      final floor = pileTop(f.x.clamp(-0.98, 0.98).toDouble()) - f.r * 0.4;
      if (f.y >= floor) {
        f.y = floor;
        if (_agitation < 0.35 && f.vy.abs() < 0.55) {
          f.settled = true;
          f.vx = 0;
          f.vy = 0;
        } else {
          f.vy = -f.vy.abs() * 0.35;
          f.vx *= 0.8;
        }
      }
    }
  }

  /// The snow answers the hand: it takes the opposite of the throw, the
  /// way loose snow sloshes against the glass when the ball is pulled.
  void _impulse(Offset pixels) {
    if (_reducedMotion) return;
    final d = widget.diameter;
    final ix = (-pixels.dx / d * 2.4).clamp(-1.6, 1.6).toDouble();
    final iy = (-pixels.dy / d * 2.4).clamp(-1.6, 1.6).toDouble();
    final strength = math.sqrt(ix * ix + iy * iy);
    if (strength < 0.01) return;
    _agitation = math.min(1.6, _agitation + strength * 0.55);
    for (final f in _flakes) {
      if (f.settled) {
        if (strength > 0.3 && _random.nextDouble() < (strength - 0.3) * 0.8) {
          f.settled = false;
          f.vx = ix * (0.4 + _random.nextDouble() * 0.7);
          f.vy = iy * (0.4 + _random.nextDouble() * 0.7) -
              _random.nextDouble() * 0.35;
        }
        continue;
      }
      final share = 0.45 + _random.nextDouble() * 0.8;
      f.vx += ix * share;
      f.vy += iy * share;
    }
    _wake();
  }

  void _onPanStart(DragStartDetails details) {
    if (_reducedMotion) return;
    _dragging = true;
    _offsetVelocity = Offset.zero;
    _wake();
  }

  void _onPanUpdate(DragUpdateDetails details) {
    if (_reducedMotion) return;
    // The ball follows at a third of the hand's travel and no further
    // than its slot allows, like the web frame's drag reach.
    _offset += details.delta * 0.35;
    if (_offset.distance > 26) {
      _offset = _offset / _offset.distance * 26;
    }
    _offsetVelocity = details.delta * 60;
    _impulse(details.delta * 2.2);
    _frame.value++;
  }

  void _onPanEnd(DragEndDetails details) {
    if (_reducedMotion) return;
    _dragging = false;
    _offsetVelocity = details.velocity.pixelsPerSecond * 0.35;
    _impulse(details.velocity.pixelsPerSecond * 0.14);
    _wake();
  }

  void _onTapShake() {
    // A tap is a small shake: snow hops, the ball barely moves.
    _impulse(const Offset(0, 90));
  }

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    final d = widget.diameter;
    final avatar = QsAvatar(
      photoUrl: widget.photoUrl,
      frameAsset: widget.frameAsset,
      name: widget.name,
      // The frame art draws 1.22x the photo, so this radius leaves the
      // equipped frame standing inside the glass with snow around it.
      radius: d * 0.30,
      ringColor: t.paperRaised,
    );
    return Semantics(
      label: 'كرة تلج، اسحبها وهزها عشان التلج يتحرك',
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: _reducedMotion ? null : _onTapShake,
        onPanStart: _onPanStart,
        onPanUpdate: _onPanUpdate,
        onPanEnd: _onPanEnd,
        onPanCancel: () => _dragging = false,
        child: AnimatedBuilder(
          animation: _frame,
          child: avatar,
          builder: (context, child) {
            return Transform.translate(
              offset: _offset,
              child: Transform.rotate(
                angle: _tilt,
                child: SizedBox(
                  width: d,
                  height: d,
                  child: ClipOval(
                    child: Stack(
                      alignment: Alignment.center,
                      children: [
                        // The water inside the glass: lifted paper at
                        // the light, deep paper at the floor.
                        Positioned.fill(
                          child: DecoratedBox(
                            decoration: BoxDecoration(
                              gradient: RadialGradient(
                                center: const Alignment(-0.35, -0.45),
                                radius: 1.15,
                                // By day the lifted and deep papers are
                                // the same cream and cream snow vanished
                                // on it, so the water deepens to the
                                // marker brass at its edge.
                                colors: t.isDark
                                    ? [t.paperLifted, t.paperDeep]
                                    : [t.paperDeep, t.marker],
                              ),
                            ),
                          ),
                        ),
                        Padding(
                          padding: EdgeInsets.only(bottom: d * 0.10),
                          child: child,
                        ),
                        Positioned.fill(
                          child: RepaintBoundary(
                            child: CustomPaint(
                              painter: QsSnowPainter(
                                flakes: _flakes,
                                pileTop: pileTop,
                                // Snow is the light sheet in both themes:
                                // raised paper by day, cream ink by night
                                // (raised paper itself is a dark surface
                                // after dark, and the snow vanished in it).
                                snowColor: t.isDark ? t.ink : t.paperRaised,
                                glassColor: t.isDark ? t.ink : t.paperRaised,
                                rimColor: t.brass,
                                lineColor: t.lineStrong,
                                repaint: _frame,
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}

/// Draws what is in front of the photo: the snow pile, the flakes, the
/// glass highlight and the brass rim. Colours arrive from the tokens;
/// the painter only decides alpha.
class QsSnowPainter extends CustomPainter {
  QsSnowPainter({
    required this.flakes,
    required this.pileTop,
    required this.snowColor,
    required this.glassColor,
    required this.rimColor,
    required this.lineColor,
    super.repaint,
  });

  final List<QsSnowflake> flakes;
  final double Function(double x) pileTop;
  final Color snowColor;
  final Color glassColor;
  final Color rimColor;
  final Color lineColor;

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final radius = size.shortestSide / 2;
    Offset at(double x, double y) => center + Offset(x * radius, y * radius);

    // The pile the flakes rest on.
    final pile = Path();
    for (var i = 0; i <= 40; i++) {
      final x = -1 + i / 20;
      final p = at(x, pileTop(x.clamp(-0.999, 0.999).toDouble()));
      if (i == 0) {
        pile.moveTo(p.dx, p.dy);
      } else {
        pile.lineTo(p.dx, p.dy);
      }
    }
    pile
      ..lineTo(center.dx + radius, center.dy + radius)
      ..lineTo(center.dx - radius, center.dy + radius)
      ..close();
    canvas.drawPath(
      pile,
      Paint()..color = snowColor.withValues(alpha: 0.92),
    );

    // The flakes, each with a faint halo so the big ones read as soft
    // snow against the photo instead of hard dots.
    final halo = Paint();
    final core = Paint();
    for (final f in flakes) {
      final p = at(f.x, f.y);
      final r = math.max(1.1, f.r * radius);
      halo.color = snowColor.withValues(alpha: f.alpha * 0.35);
      canvas.drawCircle(p, r * 1.9, halo);
      core.color = snowColor.withValues(alpha: f.alpha);
      canvas.drawCircle(p, r, core);
    }

    // Glass: a long highlight leaning on the upper start side and a
    // short answering glint low on the other, the way the web shader's
    // reflection sits. Physical sides on purpose — light does not
    // mirror with the language.
    canvas.save();
    canvas.translate(center.dx - radius * 0.42, center.dy - radius * 0.52);
    canvas.rotate(-0.6);
    canvas.drawOval(
      Rect.fromCenter(
          center: Offset.zero, width: radius * 0.62, height: radius * 0.20),
      Paint()..color = glassColor.withValues(alpha: 0.38),
    );
    canvas.restore();
    canvas.save();
    canvas.translate(center.dx + radius * 0.55, center.dy + radius * 0.48);
    canvas.rotate(-0.6);
    canvas.drawOval(
      Rect.fromCenter(
          center: Offset.zero, width: radius * 0.34, height: radius * 0.11),
      Paint()..color = glassColor.withValues(alpha: 0.18),
    );
    canvas.restore();

    // Rim: brass outside, a hairline inside it, like the frame rings.
    canvas.drawCircle(
      center,
      radius - 1.5,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 3
        ..color = rimColor,
    );
    canvas.drawCircle(
      center,
      radius - 5,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1
        ..color = lineColor,
    );
  }

  @override
  bool shouldRepaint(QsSnowPainter oldDelegate) =>
      oldDelegate.flakes != flakes ||
      oldDelegate.snowColor != snowColor ||
      oldDelegate.rimColor != rimColor;
}
