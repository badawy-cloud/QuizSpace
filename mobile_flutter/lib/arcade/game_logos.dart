// The games' logos, drawn once as vector linework.
//
// The native twin of the web's `src/components/games/GameLogos.tsx`: each
// mark is brass-and-ink linework in the paper-and-ink family, painted from
// `context.qs.game` so the same drawing sits on light paper and on the dark
// sheet without a second copy. One bold idea per game, recognisable at
// 40dp on a lobby card — no emoji, no stock icon glyph as the logo.
//
// Every logo is drawn on the web's 64×64 grid and scaled to [size], so
// coordinates below can be read against the SVG they mirror.

import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../design/qs_game_type.dart';
import '../design/qs_tokens.dart';

/// صياد الكلمات: a magnifier over letterpress tiles, one letter caught.
class QsWordHunterLogo extends StatelessWidget {
  const QsWordHunterLogo({super.key, this.size = 56, this.semanticLabel});

  final double size;

  /// Null keeps the mark decorative (the game's name sits beside it).
  final String? semanticLabel;

  @override
  Widget build(BuildContext context) => _GameLogo(
      size: size,
      semanticLabel: semanticLabel,
      painter: _WordHunterPainter(context.qs.game));
}

/// كلمة السر: a sealed envelope with a brass wax stamp and a keyhole.
class QsSecretWordLogo extends StatelessWidget {
  const QsSecretWordLogo({super.key, this.size = 56, this.semanticLabel});

  final double size;
  final String? semanticLabel;

  @override
  Widget build(BuildContext context) => _GameLogo(
      size: size,
      semanticLabel: semanticLabel,
      painter: _SecretWordPainter(context.qs.game));
}

/// الذاكرة الفضائية: two stamped medallions, one face up with its star.
class QsMemoryLogo extends StatelessWidget {
  const QsMemoryLogo({super.key, this.size = 56, this.semanticLabel});

  final double size;
  final String? semanticLabel;

  @override
  Widget build(BuildContext context) => _GameLogo(
      size: size,
      semanticLabel: semanticLabel,
      painter: _MemoryPainter(context.qs.game));
}

/// عجلة الحظ: a brass-rimmed paper wheel with its pointer.
class QsLuckyWheelLogo extends StatelessWidget {
  const QsLuckyWheelLogo({super.key, this.size = 56, this.semanticLabel});

  final double size;
  final String? semanticLabel;

  @override
  Widget build(BuildContext context) => _GameLogo(
      size: size,
      semanticLabel: semanticLabel,
      painter: _LuckyWheelPainter(context.qs.game));
}

/// صندوق الغموض: a chest with its lid ajar and a brass clasp, light inside.
///
/// The web has no logo for the chest (it is a station, not a room there);
/// drawn here in the same family for the Flutter lobby.
class QsMysteryBoxLogo extends StatelessWidget {
  const QsMysteryBoxLogo({super.key, this.size = 56, this.semanticLabel});

  final double size;
  final String? semanticLabel;

  @override
  Widget build(BuildContext context) => _GameLogo(
      size: size,
      semanticLabel: semanticLabel,
      painter: _MysteryBoxPainter(context.qs.game));
}

/// الكلمة الناقصة: letter tiles with the middle one missing — dashed slot,
/// brass question where the letter belongs.
class QsMissingWordLogo extends StatelessWidget {
  const QsMissingWordLogo({super.key, this.size = 56, this.semanticLabel});

  final double size;
  final String? semanticLabel;

  @override
  Widget build(BuildContext context) => _GameLogo(
      size: size,
      semanticLabel: semanticLabel,
      painter: _MissingWordPainter(context.qs.game));
}

/// تحدي التسلسل: three tiles climbing steps, a dashed brass path linking
/// them in order, dots counting 1, 2, 3.
class QsSequenceLogo extends StatelessWidget {
  const QsSequenceLogo({super.key, this.size = 56, this.semanticLabel});

  final double size;
  final String? semanticLabel;

  @override
  Widget build(BuildContext context) => _GameLogo(
      size: size,
      semanticLabel: semanticLabel,
      painter: _SequencePainter(context.qs.game));
}

/// لوحة المتصدرين: a podium with the brass cup on the middle step.
class QsLeaderboardLogo extends StatelessWidget {
  const QsLeaderboardLogo({super.key, this.size = 56, this.semanticLabel});

  final double size;
  final String? semanticLabel;

  @override
  Widget build(BuildContext context) => _GameLogo(
      size: size,
      semanticLabel: semanticLabel,
      painter: _LeaderboardPainter(context.qs.game));
}

class _GameLogo extends StatelessWidget {
  const _GameLogo(
      {required this.size, required this.painter, this.semanticLabel});

  final double size;
  final CustomPainter painter;
  final String? semanticLabel;

  @override
  Widget build(BuildContext context) {
    final logo = SizedBox(
      width: size,
      height: size,
      child: CustomPaint(painter: painter),
    );
    if (semanticLabel == null) return ExcludeSemantics(child: logo);
    return Semantics(label: semanticLabel, image: true, child: logo);
  }
}

/// Shared drawing kit on the 64-unit grid: ink strokes, brass strokes and
/// fills, dashed rims, and single Arabic glyphs set in the game body face.
abstract class _LogoPainter extends CustomPainter {
  const _LogoPainter(this.g);

  final QsGameTokens g;

  Paint inkStroke(double width, {double opacity = 1}) => Paint()
    ..color = g.ink.withValues(alpha: opacity)
    ..style = PaintingStyle.stroke
    ..strokeWidth = width
    ..strokeCap = StrokeCap.round
    ..strokeJoin = StrokeJoin.round;

  Paint brassStroke(double width) => Paint()
    ..color = g.brass
    ..style = PaintingStyle.stroke
    ..strokeWidth = width
    ..strokeCap = StrokeCap.round
    ..strokeJoin = StrokeJoin.round;

  Paint get brassFill => Paint()..color = g.brass;

  Paint get inkFill => Paint()..color = g.ink;

  /// A dashed circle, the stamped rim the web draws with stroke-dasharray.
  void dashedCircle(Canvas canvas, Offset center, double radius, Paint paint,
      {double dash = 3, double gap = 5}) {
    final circumference = 2 * math.pi * radius;
    final count = math.max(6, (circumference / (dash + gap)).round());
    for (var i = 0; i < count; i++) {
      final start = i * 2 * math.pi / count;
      canvas.drawArc(
        Rect.fromCircle(center: center, radius: radius),
        start,
        dash / radius,
        false,
        paint,
      );
    }
  }

  /// A dashed straight line (the missing tile's edge, the sequence path).
  void dashedLine(Canvas canvas, Offset from, Offset to, Paint paint,
      {double dash = 4, double gap = 3.5}) {
    final delta = to - from;
    final length = delta.distance;
    if (length == 0) return;
    final unit = delta / length;
    for (var at = 0.0; at < length; at += dash + gap) {
      canvas.drawLine(
        from + unit * at,
        from + unit * math.min(at + dash, length),
        paint,
      );
    }
  }

  void dashedRRect(Canvas canvas, RRect rrect, Paint paint) {
    final rect = rrect.outerRect;
    final r = rrect.tlRadiusX;
    // Straight runs, dashed; corners as plain quarter arcs so the slot
    // keeps its tile shape at 40dp.
    dashedLine(canvas, Offset(rect.left + r, rect.top),
        Offset(rect.right - r, rect.top), paint);
    dashedLine(canvas, Offset(rect.right, rect.top + r),
        Offset(rect.right, rect.bottom - r), paint);
    dashedLine(canvas, Offset(rect.right - r, rect.bottom),
        Offset(rect.left + r, rect.bottom), paint);
    dashedLine(canvas, Offset(rect.left, rect.bottom - r),
        Offset(rect.left, rect.top + r), paint);
    for (final corner in [
      (Offset(rect.left + r, rect.top + r), math.pi),
      (Offset(rect.right - r, rect.top + r), -math.pi / 2),
      (Offset(rect.right - r, rect.bottom - r), 0.0),
      (Offset(rect.left + r, rect.bottom - r), math.pi / 2),
    ]) {
      canvas.drawArc(
        Rect.fromCircle(center: corner.$1, radius: r),
        corner.$2,
        math.pi / 2,
        false,
        paint,
      );
    }
  }

  /// One glyph centred on [center], set heavy in the game body face — the
  /// letter a tile caught, never a whole word (joins would break at 40dp).
  void glyph(
      Canvas canvas, String letter, Offset center, double fontSize, Color color,
      {double opacity = 1}) {
    final painter = TextPainter(
      text: TextSpan(
        text: letter,
        style: TextStyle(
          fontFamily: gameBodyFamily,
          fontSize: fontSize,
          fontWeight: FontWeight.w700,
          height: 1,
          color: color.withValues(alpha: opacity),
        ),
      ),
      textDirection: TextDirection.rtl,
    )..layout();
    painter.paint(
      canvas,
      center - Offset(painter.width / 2, painter.height / 2),
    );
    painter.dispose();
  }

  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    canvas.scale(size.width / 64, size.height / 64);
    draw(canvas);
    canvas.restore();
  }

  void draw(Canvas canvas);

  @override
  bool shouldRepaint(covariant _LogoPainter oldDelegate) => oldDelegate.g != g;
}

class _WordHunterPainter extends _LogoPainter {
  const _WordHunterPainter(super.g);

  @override
  void draw(Canvas canvas) {
    canvas.drawRRect(
      RRect.fromRectAndRadius(
          const Rect.fromLTWH(6, 38, 15, 15), const Radius.circular(3)),
      inkStroke(2.5),
    );
    canvas.drawRRect(
      RRect.fromRectAndRadius(
          const Rect.fromLTWH(24, 42, 15, 15), const Radius.circular(3)),
      inkStroke(2.5, opacity: 0.55),
    );
    glyph(canvas, 'ك', const Offset(13.5, 46), 11, g.ink);
    canvas.drawCircle(const Offset(40, 26), 15, inkStroke(3.5));
    dashedCircle(canvas, const Offset(40, 26), 15, brassStroke(1.2));
    canvas.drawLine(const Offset(51, 37), const Offset(59, 46), inkStroke(4.5));
    glyph(canvas, 'ص', const Offset(40, 27), 16, g.brass);
  }
}

class _SecretWordPainter extends _LogoPainter {
  const _SecretWordPainter(super.g);

  @override
  void draw(Canvas canvas) {
    canvas.drawRRect(
      RRect.fromRectAndRadius(
          const Rect.fromLTWH(7, 16, 50, 34), const Radius.circular(4)),
      inkStroke(3),
    );
    final flap = Path()
      ..moveTo(8, 19)
      ..lineTo(32, 36)
      ..lineTo(56, 19);
    canvas.drawPath(flap, inkStroke(2.5));
    canvas.drawCircle(const Offset(32, 38), 8.5, brassStroke(2.5));
    canvas.drawCircle(const Offset(32, 36), 2.6, brassFill);
    final keyhole = Path()
      ..moveTo(30.8, 38)
      ..lineTo(33.2, 38)
      ..lineTo(34, 43)
      ..lineTo(30, 43)
      ..close();
    canvas.drawPath(keyhole, brassFill);
  }
}

class _MemoryPainter extends _LogoPainter {
  const _MemoryPainter(super.g);

  @override
  void draw(Canvas canvas) {
    canvas.drawCircle(const Offset(24, 26), 15, inkStroke(3));
    dashedCircle(canvas, const Offset(24, 26), 10.5, brassStroke(1.6),
        dash: 2.5, gap: 4);
    canvas.drawPath(_star(const Offset(24, 25.5), 6.8, 2.9), brassFill);
    canvas.drawCircle(const Offset(44, 42), 13, inkStroke(3, opacity: 0.6));
    glyph(canvas, '؟', const Offset(44, 43), 15, g.ink, opacity: 0.6);
  }

  Path _star(Offset center, double outer, double inner) {
    final path = Path();
    for (var i = 0; i < 10; i++) {
      final radius = i.isEven ? outer : inner;
      final angle = -math.pi / 2 + i * math.pi / 5;
      final point = center + Offset(math.cos(angle), math.sin(angle)) * radius;
      if (i == 0) {
        path.moveTo(point.dx, point.dy);
      } else {
        path.lineTo(point.dx, point.dy);
      }
    }
    return path..close();
  }
}

class _LuckyWheelPainter extends _LogoPainter {
  const _LuckyWheelPainter(super.g);

  @override
  void draw(Canvas canvas) {
    canvas.drawCircle(const Offset(32, 35), 21, inkStroke(3));
    dashedCircle(canvas, const Offset(32, 35), 21, brassStroke(1.2),
        dash: 2, gap: 6);
    final spokes = inkStroke(1.8, opacity: 0.65);
    canvas.drawLine(const Offset(32, 14), const Offset(32, 56), spokes);
    canvas.drawLine(const Offset(11, 35), const Offset(53, 35), spokes);
    canvas.drawLine(const Offset(17.2, 20.2), const Offset(46.8, 49.8), spokes);
    canvas.drawLine(const Offset(46.8, 20.2), const Offset(17.2, 49.8), spokes);
    canvas.drawCircle(const Offset(32, 35), 5, brassFill);
    final pointer = Path()
      ..moveTo(32, 3)
      ..lineTo(37, 12)
      ..lineTo(27, 12)
      ..close();
    canvas.drawPath(pointer, brassFill);
  }
}

class _MysteryBoxPainter extends _LogoPainter {
  const _MysteryBoxPainter(super.g);

  @override
  void draw(Canvas canvas) {
    // The domed lid, its chord sitting on the body with a gap of light.
    final lid = Path()
      ..moveTo(10, 38)
      ..quadraticBezierTo(32, 12, 54, 38)
      ..close();
    canvas.drawPath(lid, inkStroke(3));
    // Body of the chest.
    canvas.drawRRect(
      RRect.fromRectAndRadius(
          const Rect.fromLTWH(10, 40, 44, 17), const Radius.circular(3)),
      inkStroke(3),
    );
    // Brass straps over lid and body alike.
    canvas.drawLine(const Offset(20, 27), const Offset(20, 57), brassStroke(2));
    canvas.drawLine(const Offset(44, 27), const Offset(44, 57), brassStroke(2));
    // The clasp where lid meets body.
    canvas.drawCircle(const Offset(32, 42), 5, brassStroke(2.5));
    canvas.drawCircle(const Offset(32, 42), 1.8, brassFill);
    // Light escaping the gap: three short brass rays.
    final ray = brassStroke(2.4);
    canvas.drawLine(const Offset(32, 8), const Offset(32, 13), ray);
    canvas.drawLine(const Offset(19, 12), const Offset(22, 16.5), ray);
    canvas.drawLine(const Offset(45, 12), const Offset(42, 16.5), ray);
  }
}

class _MissingWordPainter extends _LogoPainter {
  const _MissingWordPainter(super.g);

  @override
  void draw(Canvas canvas) {
    // Three tiles reading right to left: ك, the missing slot, م.
    canvas.drawRRect(
      RRect.fromRectAndRadius(
          const Rect.fromLTWH(44, 22, 16, 20), const Radius.circular(4)),
      inkStroke(2.8),
    );
    glyph(canvas, 'ك', const Offset(52, 33), 13, g.ink);
    dashedRRect(
      canvas,
      RRect.fromRectAndRadius(
          const Rect.fromLTWH(24, 22, 16, 20), const Radius.circular(4)),
      brassStroke(2.4),
    );
    glyph(canvas, '؟', const Offset(32, 33), 14, g.brass);
    canvas.drawRRect(
      RRect.fromRectAndRadius(
          const Rect.fromLTWH(4, 22, 16, 20), const Radius.circular(4)),
      inkStroke(2.8),
    );
    glyph(canvas, 'م', const Offset(12, 33), 13, g.ink);
    // The word's baseline, dashed under the gap where the letter will land.
    canvas.drawLine(const Offset(4, 50), const Offset(20, 50), inkStroke(2.4));
    dashedLine(
        canvas, const Offset(24, 50), const Offset(40, 50), brassStroke(2.4));
    canvas.drawLine(const Offset(44, 50), const Offset(60, 50), inkStroke(2.4));
  }
}

class _SequencePainter extends _LogoPainter {
  const _SequencePainter(super.g);

  @override
  void draw(Canvas canvas) {
    // Tiles climbing from bottom-start to top-end (RTL: first step right).
    const tiles = [Offset(46, 44), Offset(32, 32), Offset(18, 20)];
    // Dashed brass path through the tile centres, in order.
    dashedLine(canvas, tiles[0], tiles[1], brassStroke(2.2));
    dashedLine(canvas, tiles[1], tiles[2], brassStroke(2.2));
    for (var i = 0; i < tiles.length; i++) {
      final center = tiles[i];
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromCenter(center: center, width: 17, height: 17),
          const Radius.circular(4),
        ),
        inkStroke(2.8),
      );
      // Dots count the step: one, two, three.
      final dots = i + 1;
      for (var d = 0; d < dots; d++) {
        final dx = (d - (dots - 1) / 2) * 5.0;
        canvas.drawCircle(
            center + Offset(dx, 0), 1.9, i == 2 ? brassFill : inkFill);
      }
    }
    // Arrowhead where the sequence is heading.
    final arrow = Path()
      ..moveTo(8, 8)
      ..lineTo(15, 9.5)
      ..lineTo(9.5, 15)
      ..close();
    canvas.drawPath(arrow, brassFill);
  }
}

class _LeaderboardPainter extends _LogoPainter {
  const _LeaderboardPainter(super.g);

  @override
  void draw(Canvas canvas) {
    // The cup.
    final cup = Path()
      ..moveTo(24, 8)
      ..lineTo(40, 8)
      ..lineTo(40, 14)
      ..arcToPoint(const Offset(24, 14), radius: const Radius.circular(8))
      ..close();
    canvas.drawPath(cup, brassStroke(2.6));
    final handles = Path()
      ..moveTo(24, 10)
      ..lineTo(19, 10)
      ..arcToPoint(const Offset(24.5, 16), radius: const Radius.circular(5));
    canvas.drawPath(handles, brassStroke(2.2));
    final handleRight = Path()
      ..moveTo(40, 10)
      ..lineTo(45, 10)
      ..arcToPoint(const Offset(39.5, 16),
          radius: const Radius.circular(5), clockwise: false);
    canvas.drawPath(handleRight, brassStroke(2.2));
    canvas.drawLine(const Offset(32, 22), const Offset(32, 27), inkStroke(2.6));
    canvas.drawLine(const Offset(26, 30), const Offset(38, 30), inkStroke(2.6));
    // The podium steps.
    final podium = Path()
      ..moveTo(8, 56)
      ..lineTo(8, 42)
      ..lineTo(22, 42)
      ..lineTo(22, 34)
      ..lineTo(42, 34)
      ..lineTo(42, 42)
      ..lineTo(56, 42)
      ..lineTo(56, 56);
    canvas.drawPath(podium, inkStroke(3));
    canvas.drawLine(const Offset(6, 56), const Offset(58, 56), inkStroke(3));
  }
}
