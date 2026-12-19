import 'package:flutter/material.dart';

/// The daily chest, drawn front-on so both halves agree about the camera: a
/// teal body with a metal lip, a domed lid hinged at the back, coral straps
/// that stay inside the lid's own silhouette, a lock, and a shadow the body
/// actually sits on.
///
/// Closed, the lid rests on the lip. Open, it tips back out of view and the
/// inside lights up, spilling gold light up out of the opening with a few
/// motes rising. Drawn in a 200x180 space and scaled, so it holds at any size.
class QsChestArt extends StatelessWidget {
  const QsChestArt({super.key, required this.open, this.size = 160});

  final bool open;
  final double size;

  @override
  Widget build(BuildContext context) {
    return TweenAnimationBuilder<double>(
      tween: Tween<double>(begin: open ? 1 : 0, end: open ? 1 : 0),
      duration: const Duration(milliseconds: 760),
      curve: Curves.easeOutCubic,
      builder: (context, value, _) => SizedBox(
        width: size,
        height: size * 180 / 200,
        child: RepaintBoundary(
          child: CustomPaint(
            size: Size(size, size * 180 / 200),
            painter: _ChestPainter(open: value),
          ),
        ),
      ),
    );
  }
}

class _ChestPainter extends CustomPainter {
  const _ChestPainter({required this.open});

  /// 0 closed, 1 fully open.
  final double open;

  static const _tealLight = Color(0xFF3FD6CD);
  static const _teal = Color(0xFF007472);
  static const _tealDeep = Color(0xFF023B3A);
  static const _tealDark = Color(0xFF022827);
  static const _coral = Color(0xFFEE8361);
  static const _coralDeep = Color(0xFFC9613F);
  static const _gold = Color(0xFFF5C265);
  static const _goldDeep = Color(0xFFB5791F);
  static const _goldLight = Color(0xFFFDE7B0);
  static const _ivory = Color(0xFFFCF6EE);

  @override
  void paint(Canvas canvas, Size size) {
    final s = size.width / 200;
    canvas.save();
    canvas.scale(s, size.height / (180 * s));

    final v = Curves.easeOutCubic.transform(open);

    const bodyRect = Rect.fromLTWH(40, 84, 120, 62);
    const lipRect = Rect.fromLTWH(36, 76, 128, 12);

    // Halo behind the chest.
    canvas.drawCircle(
      const Offset(100, 100),
      84,
      Paint()
        ..shader = RadialGradient(colors: [
          _tealLight.withValues(alpha: .14 + .12 * v),
          _tealLight.withValues(alpha: 0),
        ]).createShader(Rect.fromCircle(center: const Offset(100, 100), radius: 84)),
    );

    // Contact shadow: sits under the body, touching it.
    canvas.drawOval(
      Rect.fromCenter(center: const Offset(100, 149), width: 116 + 6 * v, height: 15 - 2 * v),
      Paint()..color = Colors.black.withValues(alpha: .26 - .06 * v),
    );

    // Light leaving the opening, drawn behind the lid so it reads as coming
    // from inside the box.
    if (v > .01) {
      final shaft = Path()
        ..moveTo(52, 80)
        ..lineTo(148, 80)
        ..lineTo(172, 8)
        ..lineTo(28, 8)
        ..close();
      canvas.drawPath(
        shaft,
        Paint()
          ..shader = LinearGradient(
            begin: Alignment.bottomCenter,
            end: Alignment.topCenter,
            colors: [
              const Color(0xFFFFE7B8).withValues(alpha: .55 * v),
              _tealLight.withValues(alpha: .16 * v),
              _tealLight.withValues(alpha: 0),
            ],
            stops: const [0, .5, 1],
          ).createShader(const Rect.fromLTWH(28, 8, 144, 72)),
      );
    }

    // Inside of the box: visible above the lip once the lid is back.
    if (v > .01) {
      final inside = RRect.fromRectAndRadius(
        Rect.fromLTWH(44, 62 - 4 * v, 112, 20),
        const Radius.circular(6),
      );
      canvas.drawRRect(inside, Paint()..color = const Color(0xFF04211F));
      canvas.drawRRect(
        inside,
        Paint()
          ..shader = LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [
              const Color(0xFFFFE7B8).withValues(alpha: .75 * v),
              _tealLight.withValues(alpha: .25 * v),
            ],
          ).createShader(inside.outerRect),
      );
    }

    // The lid: a dome whose bottom edge is the lip. Tipping back lifts that
    // edge and flattens the dome, so it shrinks out of the way instead of
    // pretending to be seen from above.
    final lidBottom = 78 - 20 * v;
    final apex = 44 + 16 * v;
    final lid = Path()
      ..moveTo(36, lidBottom)
      ..cubicTo(36, apex + 4, 164, apex + 4, 164, lidBottom)
      ..close();
    final lidRect = Rect.fromLTRB(36, apex.toDouble(), 164, lidBottom);
    canvas.drawPath(
      lid,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: v > .5
              ? [Color.lerp(_tealDark, _teal, .35)!, _tealDark]
              : const [_tealLight, _teal, _tealDeep],
        ).createShader(lidRect),
    );

    // Straps over the lid, clipped to the lid's own silhouette so nothing
    // reaches past it.
    canvas.save();
    canvas.clipPath(lid);
    final rib = Paint()..color = Color.lerp(_coral, _coralDeep, v * .4)!;
    canvas.drawRect(Rect.fromLTRB(64, apex, 78, lidBottom), rib);
    canvas.drawRect(Rect.fromLTRB(122, apex, 136, lidBottom), rib);
    canvas.restore();
    canvas.drawPath(
      lid,
      Paint()
        ..color = _goldLight.withValues(alpha: .8)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.2,
    );

    // Metal lip between lid and body.
    final lip = RRect.fromRectAndRadius(lipRect, const Radius.circular(5));
    canvas.drawRRect(
      lip,
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [_goldLight, _gold, _goldDeep],
        ).createShader(lipRect),
    );

    // Body.
    final body = RRect.fromRectAndCorners(
      bodyRect,
      bottomLeft: const Radius.circular(10),
      bottomRight: const Radius.circular(10),
    );
    canvas.drawRRect(
      body,
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [_teal, _tealDeep, _tealDark],
          stops: [0, .55, 1],
        ).createShader(bodyRect),
    );

    // Straps down the body, clipped to it.
    canvas.save();
    canvas.clipRRect(body);
    final strap = Paint()
      ..shader = const LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [_coral, _coralDeep],
      ).createShader(bodyRect);
    canvas.drawRect(const Rect.fromLTRB(64, 84, 78, 146), strap);
    canvas.drawRect(const Rect.fromLTRB(122, 84, 136, 146), strap);
    // A lit top edge, so the front face has a plane to catch the light.
    canvas.drawRect(
      const Rect.fromLTWH(44, 84, 112, 4),
      Paint()..color = _tealLight.withValues(alpha: .30),
    );
    canvas.restore();

    // Lock plate and keyhole.
    final plate = RRect.fromRectAndRadius(const Rect.fromLTWH(91, 88, 18, 22), const Radius.circular(5));
    canvas.drawRRect(
      plate,
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [_goldLight, _gold, _goldDeep],
        ).createShader(const Rect.fromLTWH(91, 88, 18, 22)),
    );
    canvas.drawCircle(const Offset(100, 96), 3.2, Paint()..color = const Color(0xFF04211F));
    canvas.drawPath(
      Path()
        ..moveTo(98.6, 97)
        ..lineTo(101.4, 97)
        ..lineTo(102.1, 103)
        ..lineTo(97.9, 103)
        ..close(),
      Paint()..color = const Color(0xFF04211F),
    );

    // Corner studs on the body.
    final stud = Paint()..color = _gold.withValues(alpha: .85);
    for (final p in const [Offset(48, 92), Offset(152, 92), Offset(48, 138), Offset(152, 138)]) {
      canvas.drawCircle(p, 2.3, stud);
    }

    // Motes rising out of the opening.
    if (v > .01) {
      for (final m in const [(88.0, .55, 1.8), (103.0, .85, 2.3), (116.0, .38, 1.4)]) {
        canvas.drawCircle(
          Offset(m.$1, 74 - 44 * v * m.$2),
          m.$3,
          Paint()..color = _ivory.withValues(alpha: .8 * v),
        );
      }
    }

    canvas.restore();
  }

  @override
  bool shouldRepaint(_ChestPainter old) => old.open != open;
}
