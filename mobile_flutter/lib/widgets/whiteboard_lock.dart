import 'dart:ui' as ui;

import 'package:flutter/material.dart';
// PictureInfo: the painter's sticker map type.
import 'package:vector_graphics/vector_graphics.dart';

import '../design/qs_tokens.dart';
import '../design/qs_widgets.dart';
import '../whiteboard/whiteboard_models.dart';
import '../whiteboard/whiteboard_painter.dart';

/// The whiteboard as a member sees it before subscribing: a real lesson drawn
/// on the board, seen through glass.
///
/// The web's frost is a WebGL shader and cannot port, so this is the honest
/// equivalent the platform does have: [BackdropFilter] blurring the board
/// itself, not a picture of one and not a flat grey panel. What sits behind
/// the glass is the same [WhiteboardPainter] that draws a lesson in the player,
/// so the member is looking at a working board with the words legible as
/// shapes, and the offer card is the only sharp thing on screen.
///
/// Built and ready; not wired to a gate. The app has no lock on the whiteboard
/// today, and switching one on takes a feature away from members, so the
/// condition stays with the owner.
class WhiteboardLockedView extends StatelessWidget {
  const WhiteboardLockedView({
    super.key,
    this.onSubscribe,
    this.blurSigma = 7,
    this.lesson,
    this.previewHeight = 300,
  });

  /// Opens the plans. Null leaves the button inert, for a preview build.
  final VoidCallback? onSubscribe;

  /// How much glass. High enough that the board is a shape and not a readable
  /// page, low enough that the member can see there is something real there.
  final double blurSigma;

  /// The board to show through the glass. Absent means the built-in lesson.
  final WhiteboardLesson? lesson;

  final double previewHeight;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    final board = lesson ?? sampleLockedLesson();
    return Stack(
      children: [
        // The board, exactly as the player draws it.
        Positioned.fill(
          child: ClipRRect(
            borderRadius: BorderRadius.circular(QsRadius.card),
            child: ColoredBox(
              color: t.paperRaised,
              // The board is drawn at its own canvas size and scaled to fill
              // the preview. Left to expand, the painter's coordinates and the
              // widget's disagreed and the glass covered an empty panel.
              child: FittedBox(
                fit: BoxFit.cover,
                child: SizedBox(
                  width: board.canvasW,
                  height: board.canvasH,
                  child: CustomPaint(
                    painter: WhiteboardPainter(
                      lesson: board,
                      step: board.steps.first,
                      carried: const <LessonStep>[],
                      tInStepMs: 1e9, // fully drawn: the whole step is up
                      durationMs: 1e9,
                      stickerPictures: const <String, PictureInfo?>{},
                      stickerVersion: 0,
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
        // The glass. A real blur of what is behind it, plus a wash of the
        // sheet's own paper so the card above has something to sit on.
        Positioned.fill(
          child: ClipRRect(
            borderRadius: BorderRadius.circular(QsRadius.card),
            child: BackdropFilter(
              filter: ui.ImageFilter.blur(sigmaX: blurSigma, sigmaY: blurSigma),
              child: ColoredBox(color: t.paper.withValues(alpha: 0.22)),
            ),
          ),
        ),
        Positioned.fill(
          child: Padding(
            padding: const EdgeInsets.all(QsSpace.md),
            child: Center(child: _offer(context, t)),
          ),
        ),
      ],
    );
  }

  Widget _offer(BuildContext context, QsTokens t) {
    return QsCard(
      padding: const EdgeInsets.all(QsSpace.md),
      borderColor: t.brass,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              QsIconTile(
                  icon: Icons.lock_outline_rounded, tone: t.accent, size: 44),
              const SizedBox(width: QsSpace.sm),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('السبورة الذكية للمشتركين',
                        style: QsType.cardTitle(t).copyWith(fontSize: 16)),
                    const SizedBox(height: 2),
                    Text('السبورة شغالة وراك الزجاج ده — بتشرح درس كامل صوت وصورة.',
                        style: QsType.small(t).copyWith(color: t.inkSoft)),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: QsSpace.sm),
          for (final line in const <String>[
            'درس كامل مرسوم خطوة بخطوة',
            'شرح بالصوت مع كل خطوة',
            'تسأل على أي خطوة وتكمل من مكانك',
          ])
            Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: Row(
                children: [
                  Icon(Icons.check_circle_rounded, size: 17, color: t.success),
                  const SizedBox(width: 6),
                  Expanded(child: Text(line, style: QsType.small(t))),
                ],
              ),
            ),
          const SizedBox(height: QsSpace.sm),
          QsPrimaryButton(
            key: const Key('qs-whiteboard-subscribe'),
            label: 'شوف الباقات',
            icon: Icons.workspace_premium_rounded,
            height: 46,
            onPressed: onSubscribe,
          ),
        ],
      ),
    );
  }
}

/// The board behind the glass: a short, real lesson — the water cycle, drawn
/// the way the painter draws one — so the preview is the product and not a
/// placeholder.
WhiteboardLesson sampleLockedLesson() {
  WhiteboardNode node(
    String id,
    String type,
    double x,
    double y, {
    String color = 'ink',
    double? w,
    double? h,
    double? x2,
    double? y2,
    String? text,
    double? fontSize,
    String? name,
  }) =>
      WhiteboardNode(
        id: id,
        type: type,
        x: x,
        y: y,
        color: color,
        w: w,
        h: h,
        x2: x2,
        y2: y2,
        text: text,
        fontSize: fontSize,
        name: name,
      );

  final step = LessonStep(
    id: 'step-1',
    title: 'دورة الماء في الطبيعة',
    lang: 'ar',
    narration: 'الماء يتبخر من البحر، يتكثف في السماء، وينزل مطر، ويرجع للبحر تاني.',
    nodes: <WhiteboardNode>[
      node('t', 'text', 60, 40,
          text: 'دورة الماء في الطبيعة', fontSize: 26, color: 'ink'),
      node('sun', 'ellipse', 640, 90, w: 110, h: 110, color: 'accent'),
      node('sea', 'rectangle', 60, 330, w: 300, h: 120, color: 'primary'),
      node('seaLabel', 'text', 120, 380,
          text: 'البحر', fontSize: 22, color: 'ink'),
      node('cloud', 'ellipse', 380, 150, w: 240, h: 110, color: 'muted'),
      node('cloudLabel', 'text', 430, 185,
          text: 'بخار متكثف', fontSize: 20, color: 'ink'),
      node('up', 'arrow', 250, 300, x2: 400, y2: 230, color: 'success'),
      node('upLabel', 'text', 200, 250,
          text: 'تبخر', fontSize: 20, color: 'success'),
      node('down', 'arrow', 470, 270, x2: 330, y2: 350, color: 'primary'),
      node('downLabel', 'text', 520, 320,
          text: 'مطر', fontSize: 20, color: 'primary'),
      node('note', 'text', 60, 490,
          text: 'نفس الماء بيلف في نفس الدورة من غير ما يخلص.',
          fontSize: 18,
          color: 'muted'),
    ],
  );

  return WhiteboardLesson(
    id: 'locked-preview',
    title: 'دورة الماء في الطبيعة',
    lang: 'ar',
    canvasW: 800,
    canvasH: 560,
    steps: <LessonStep>[step],
  );
}
