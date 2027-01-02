import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'qs_motion.dart';
import 'qs_tokens.dart';

/// The loading moment: the letter Q drawn as a ring with its tail, sweeping a
/// bright arc around itself while it waits. No bar, no spinner, no dots.
///
/// The ring is the app's mark, so the first thing anyone sees is the brand
/// doing something rather than a progress control.
class QsSplashView extends StatefulWidget {
  const QsSplashView({super.key, this.label});

  final String? label;

  @override
  State<QsSplashView> createState() => _QsSplashViewState();
}

class _QsSplashViewState extends State<QsSplashView> with SingleTickerProviderStateMixin {
  late final AnimationController _controller =
      AnimationController(vsync: this, duration: const Duration(milliseconds: 1500));

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // The ring swept forever even in reduced/off mode (and on the
    // weak devices auto mode senses): hold the mark still instead.
    if (qsReduceMotion(context)) {
      _controller.stop();
      _controller.value = 0;
    } else if (!_controller.isAnimating) {
      _controller.repeat();
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    return Scaffold(
      backgroundColor: const Color(0xFF031717),
      body: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            AnimatedBuilder(
              animation: _controller,
              builder: (context, _) => SizedBox(
                width: 132,
                height: 132,
                child: CustomPaint(
                  painter: _QMarkPainter(
                    ring: const Color(0xFF2AC3BB),
                    accent: const Color(0xFFEE8361),
                    tail: const Color(0xFFFCF6EE),
                    rotation: _controller.value * 2 * math.pi,
                  ),
                ),
              ),
            ),
            const SizedBox(height: 26),
            Text(
              'Quiz Space',
              style: QsType.title(t).copyWith(color: const Color(0xFFFCF6EE), fontSize: 24, letterSpacing: .4),
            ),
            const SizedBox(height: 8),
            Text(
              widget.label ?? 'بنجهّز مساحتك',
              style: QsType.small(t).copyWith(color: const Color(0xFF8BAEAD)),
            ),
          ],
        ),
      ),
    );
  }
}

/// The same Q, held still. The login carries the mark the splash draws, so the
/// app has one mark instead of a logo badge on one screen and a ring on another.
class QsMark extends StatelessWidget {
  const QsMark({
    super.key,
    this.size = 108,
    this.ring = const Color(0xFF2AC3BB),
    this.accent = const Color(0xFFEE8361),
    this.tail = const Color(0xFFFCF6EE),
  });

  final double size;
  final Color ring;
  final Color accent;
  final Color tail;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: size,
      height: size,
      child: CustomPaint(
        painter: _QMarkPainter(ring: ring, accent: accent, tail: tail),
      ),
    );
  }
}

/// The Q is drawn from solid strokes only. No gradient runs along the ring, so
/// the teal and the coral meet on one radial edge instead of blending through a
/// colour that is not in the palette, and the tail is painted last at full
/// opacity so the joint stays solid.
class _QMarkPainter extends CustomPainter {
  const _QMarkPainter({
    required this.ring,
    required this.accent,
    required this.tail,
    this.rotation = 0,
  });

  final Color ring;
  final Color accent;
  final Color tail;
  final double rotation;

  /// The coral segment sits on the lower left, the accent dot at one o'clock,
  /// the tail at four. Angles are radians from three o'clock, clockwise.
  static const double _segmentStart = 2.53;
  static const double _segmentSweep = 1.57;
  static const double _dotAngle = -0.96;

  @override
  void paint(Canvas canvas, Size size) {
    final center = size.center(Offset.zero);
    final radius = size.width * .34;
    final rect = Rect.fromCircle(center: center, radius: radius);
    final stroke = size.width * .10;

    // The bowl, one solid colour all the way round.
    canvas.drawCircle(
      center,
      radius,
      Paint()
        ..color = ring
        ..style = PaintingStyle.stroke
        ..strokeWidth = stroke,
    );

    // The coral segment. Butt caps so both ends are clean radial edges against
    // the teal, with nothing in between.
    canvas.drawArc(
      rect,
      _segmentStart + rotation,
      _segmentSweep,
      false,
      Paint()
        ..color = accent
        ..style = PaintingStyle.stroke
        ..strokeWidth = stroke
        ..strokeCap = StrokeCap.butt,
    );

    // The accent, a round dot riding the ring at one o'clock.
    final dotAngle = _dotAngle + rotation;
    canvas.drawCircle(
      Offset(center.dx + radius * math.cos(dotAngle), center.dy + radius * math.sin(dotAngle)),
      stroke / 2,
      Paint()..color = accent,
    );

    // The tail, the part that makes it a Q and not an O. Opaque, painted last.
    final tailStart = Offset(center.dx + radius * .52, center.dy + radius * .52);
    canvas.drawLine(
      tailStart,
      Offset(tailStart.dx + size.width * .13, tailStart.dy + size.width * .13),
      Paint()
        ..color = tail
        ..strokeWidth = size.width * .085
        ..strokeCap = StrokeCap.round,
    );
  }

  @override
  bool shouldRepaint(_QMarkPainter old) => old.rotation != rotation || old.ring != ring || old.tail != tail || old.accent != accent;
}
