// The cards of «كلمة السر»: a sealed envelope on the games family's paper.
//
// The screen keeps the game: which stage is open, what has been found, what
// the hints have filled. These cards only draw. Their material is the
// envelope the secret travels in — raised paper, a brass flap line, a wax
// seal on the password card, ink-stamp pills — and every colour is read from
// `context.qsGame` (paper/ink/brass) through [SwPalette], so the light sheet
// and the dark sheet are the same drawing re-inked. No hex lives here.
import 'package:flutter/material.dart';

import '../design/qs_game_type.dart';
import '../design/qs_motion.dart';
import '../design/qs_tokens.dart';
import 'game_logos.dart';

/// The cards' geometry: radii and the board's largest side. Colours are not
/// geometry; they live in [SwPalette], which reads the game tokens.
class SwDesign {
  const SwDesign._();

  static const double cardRadius = 22;
  static const double boardRadius = 16;
  static const double boardMaxSide = 470;
  static const double markSize = 48;
  static const double markRadius = 14;

  /// The letters on the board: 1.12rem to 1.52rem, 700.
  static double letterSize(double width) {
    final size = width * .035;
    if (size < 17.92) return 17.92;
    if (size > 24.32) return 24.32;
    return size;
  }
}

/// Every colour the cards need, resolved from the games palette.
///
/// The roles keep their old names so the screen reads the same; the values
/// are the paper/ink/brass tokens in those roles: the page is the sheet,
/// cards are raised paper with a letterpress offset, hints and the key wear
/// the brass marker, a hint-filled slot wears success. Brass is an accent
/// for rims and seals, never small text, so words that must be read are ink.
@immutable
class SwPalette {
  const SwPalette({
    required this.page,
    required this.card,
    required this.cardBorder,
    required this.cardShadow,
    required this.markFill,
    required this.markBorder,
    required this.markInk,
    required this.hintFill,
    required this.hintBorder,
    required this.hintText,
    required this.boardBorder,
    required this.cellHairline,
    required this.keyFill,
    required this.keyBorder,
    required this.keyText,
    required this.slotDashed,
    required this.hintSlotFill,
    required this.hintSlotBorder,
    required this.hintSlotText,
    required this.trayFill,
    required this.trayEdge,
    required this.trayShadow,
    required this.passwordBorder,
    required this.passwordOpenTop,
    required this.passwordOpenBottom,
    required this.liveBarBorder,
  });

  final Color page;
  final Color card;
  final Color cardBorder;
  final List<BoxShadow> cardShadow;
  final Color markFill;
  final Color markBorder;
  final Color markInk;
  final Color hintFill;
  final Color hintBorder;
  final Color hintText;
  final Color boardBorder;
  final Color cellHairline;
  final Color keyFill;
  final Color keyBorder;
  final Color keyText;
  final Color slotDashed;
  final Color hintSlotFill;
  final Color hintSlotBorder;
  final Color hintSlotText;
  final Color trayFill;
  final Color trayEdge;
  final Color trayShadow;
  final Color passwordBorder;
  final Color passwordOpenTop;
  final Color passwordOpenBottom;
  final Color liveBarBorder;

  static SwPalette of(BuildContext context) {
    final g = context.qsGame;
    return SwPalette(
      page: g.paper,
      card: g.paperRaised,
      cardBorder: g.lineStrong,
      cardShadow: const [],
      markFill: g.paperDeep,
      markBorder: g.brass,
      markInk: g.ink,
      hintFill: g.marker,
      hintBorder: g.brass,
      hintText: g.ink,
      boardBorder: g.lineStrong,
      cellHairline: g.line,
      keyFill: g.brass,
      keyBorder: g.ink,
      keyText: g.onBrass,
      slotDashed: g.lineStrong,
      hintSlotFill: g.success.withValues(alpha: .16),
      hintSlotBorder: g.success,
      hintSlotText: g.success,
      trayFill: g.paperRaised,
      trayEdge: g.lineStrong,
      trayShadow: g.shadowHard,
      passwordBorder: g.brass,
      passwordOpenTop: g.paperRaised,
      passwordOpenBottom: g.paper,
      liveBarBorder: g.brass,
    );
  }
}

/// The accent the board and pills are inked with: the sheet's ink, which
/// reads at pill size in both themes where brass would not.
Color swAccent(QsTokens t) => t.game.ink;

/// One card of the envelope: raised paper, a firm edge, the letterpress
/// offset. One level of boxes only.
class SwCard extends StatelessWidget {
  const SwCard(
      {super.key,
      required this.child,
      this.padding,
      this.border,
      this.gradient});

  final Widget child;
  final EdgeInsetsGeometry? padding;
  final Color? border;
  final Gradient? gradient;

  @override
  Widget build(BuildContext context) {
    final p = SwPalette.of(context);
    return DecoratedBox(
      decoration: BoxDecoration(
        color: gradient == null ? p.card : null,
        gradient: gradient,
        borderRadius: BorderRadius.circular(SwDesign.cardRadius),
        border: Border.all(
            color: border ?? p.cardBorder, width: border == null ? 1 : 1.5),
        boxShadow: p.cardShadow,
      ),
      child:
          Padding(padding: padding ?? const EdgeInsets.all(14), child: child),
    );
  }
}

/// The envelope's flap: two brass diagonals meeting over the card's top
/// edge, drawn behind the content so it reads as the fold, not a divider.
class _EnvelopeFlap extends StatelessWidget {
  const _EnvelopeFlap();

  @override
  Widget build(BuildContext context) {
    return IgnorePointer(
      child: SizedBox(
        height: 16,
        width: double.infinity,
        child: CustomPaint(
          painter: _FlapPainter(context.qsGame.brass.withValues(alpha: .55)),
        ),
      ),
    );
  }
}

class _FlapPainter extends CustomPainter {
  const _FlapPainter(this.color);

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..strokeWidth = 1.2
      ..style = PaintingStyle.stroke;
    final path = Path()
      ..moveTo(0, 0)
      ..lineTo(size.width / 2, size.height)
      ..lineTo(size.width, 0);
    canvas.drawPath(path, paint);
  }

  @override
  bool shouldRepaint(_FlapPainter old) => old.color != color;
}

/// A 48dp icon door on paper: back, sound, close. The label is spoken, the
/// glyph is drawn, and the target never shrinks below a fingertip.
class SwIconButton extends StatelessWidget {
  const SwIconButton({
    super.key,
    required this.icon,
    required this.label,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final g = context.qsGame;
    return Semantics(
      button: true,
      enabled: onTap != null,
      label: label,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(14),
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: g.paperRaised,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: g.lineStrong),
          ),
          child: SizedBox(
            width: 48,
            height: 48,
            child: Icon(icon, size: 20, color: g.ink),
          ),
        ),
      ),
    );
  }
}

/// The header: the sealed-envelope logo, the stage line, the way back, and
/// under them how much of the ladder is already open.
class SwHeaderCard extends StatelessWidget {
  const SwHeaderCard({
    super.key,
    required this.title,
    required this.subtitle,
    required this.hintsUsed,
    required this.clearedCount,
    required this.stageCount,
    required this.onStages,
    required this.onSound,
    this.soundOn = true,
    this.onBack,
    this.compact = false,
  });

  final String title;
  final String subtitle;
  final int hintsUsed;
  final int clearedCount;
  final int stageCount;
  final VoidCallback onStages;
  final VoidCallback onSound;
  final bool soundOn;

  /// The way out of the room, when the room was pushed onto a stack.
  final VoidCallback? onBack;

  /// One row instead of two: the page has to fit a phone with the board and
  /// the word bank on it, so the ladder's progress bar gives its height to
  /// the board. The stage line and the way into the ladder stay.
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    final g = t.game;
    final p = SwPalette.of(context);
    final fraction =
        stageCount == 0 ? 0.0 : (clearedCount / stageCount).clamp(0.0, 1.0);
    if (compact) {
      return SwCard(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
        child: Row(
          children: [
            if (onBack != null) ...[
              SwIconButton(
                icon: Icons.arrow_back_rounded,
                label: 'رجوع',
                onTap: onBack,
              ),
              const SizedBox(width: QsSpace.sm),
            ],
            const QsSecretWordLogo(size: 40),
            const SizedBox(width: QsSpace.sm),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: GameType.heading(t,
                          size: 18, color: g.ink, weight: FontWeight.w800)),
                  Text(subtitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: GameType.label(t, size: 12, color: g.inkSoft)),
                ],
              ),
            ),
            if (hintsUsed > 0) ...[
              DecoratedBox(
                decoration: BoxDecoration(
                  color: p.hintFill,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: p.hintBorder),
                ),
                child: Padding(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 9, vertical: 6),
                  child: Text('تلميحات $hintsUsed',
                      style: GameType.label(t, size: 12, color: p.hintText)),
                ),
              ),
              const SizedBox(width: QsSpace.xs),
            ],
            _SwPill(label: 'المراحل', onTap: onStages),
          ],
        ),
      );
    }
    return SwCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              if (onBack != null) ...[
                // The back arrow mirrors with the reading direction, so in
                // this Arabic room it points back to the start side.
                SwIconButton(
                  icon: Icons.arrow_back_rounded,
                  label: 'رجوع',
                  onTap: onBack,
                ),
                const SizedBox(width: QsSpace.sm),
              ],
              const QsSecretWordLogo(size: SwDesign.markSize),
              const SizedBox(width: QsSpace.sm),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: GameType.heading(t,
                            size: 20, color: g.ink, weight: FontWeight.w800)),
                    Text(subtitle,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: GameType.label(t, size: 12.5, color: g.inkSoft)),
                  ],
                ),
              ),
              const SizedBox(width: QsSpace.xs),
              SwIconButton(
                icon: soundOn
                    ? Icons.volume_up_rounded
                    : Icons.volume_off_rounded,
                label: soundOn ? 'الصوت' : 'صامت',
                onTap: onSound,
              ),
            ],
          ),
          const SizedBox(height: QsSpace.sm),
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('خلصت $clearedCount من $stageCount مرحلة',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: GameType.label(t, size: 12.5, color: g.inkSoft)),
                    const SizedBox(height: 5),
                    // The ladder's progress as a brass rule filling over the
                    // pressed-paper track: honest, and it starts where the
                    // member actually stands.
                    ClipRRect(
                      borderRadius: BorderRadius.circular(999),
                      child: SizedBox(
                        height: 7,
                        child: Stack(
                          children: [
                            Positioned.fill(child: ColoredBox(color: g.line)),
                            FractionallySizedBox(
                              alignment: AlignmentDirectional.centerStart,
                              widthFactor: fraction,
                              child: ColoredBox(color: g.brass),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              if (hintsUsed > 0) ...[
                const SizedBox(width: QsSpace.sm),
                DecoratedBox(
                  decoration: BoxDecoration(
                    color: p.hintFill,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: p.hintBorder),
                  ),
                  child: Padding(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 9, vertical: 6),
                    child: Text('تلميحات $hintsUsed',
                        style: GameType.label(t, size: 12, color: p.hintText)),
                  ),
                ),
              ],
              const SizedBox(width: QsSpace.sm),
              _SwPill(label: 'المراحل', onTap: onStages),
            ],
          ),
        ],
      ),
    );
  }
}

/// A pill door: raised paper, firm edge, never under 48dp tall. [primary]
/// is the one filled action (the password's تأكيد), ink in light and brass
/// in dark through the tokens.
class _SwPill extends StatelessWidget {
  const _SwPill({required this.label, this.onTap, this.primary = false});

  final String label;
  final VoidCallback? onTap;
  final bool primary;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    final g = t.game;
    final enabled = onTap != null;
    final fill = primary ? g.primaryFill : g.paperRaised;
    final ink = primary ? g.onPrimary : g.ink;
    return Semantics(
      button: true,
      enabled: enabled,
      label: label,
      child: Opacity(
        opacity: enabled ? 1 : .5,
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(14),
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: fill,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: primary ? g.brass : g.lineStrong),
            ),
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 48),
              child: Padding(
                padding:
                    const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Flexible(
                      child: Text(label,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: GameType.label(t, size: 13.6, color: ink)
                              .copyWith(
                                  fontWeight: primary
                                      ? FontWeight.w800
                                      : FontWeight.w600)),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// The board card: the stage's name and its pills, the board itself under
/// the envelope flap, and the line under it that names what the finger has
/// picked up.
class SwBoardCard extends StatelessWidget {
  const SwBoardCard({
    super.key,
    required this.stageName,
    required this.typeLabel,
    required this.difficulty,
    required this.foundCount,
    required this.wordCount,
    required this.liveLabel,
    required this.accent,
    required this.board,
    this.compact = false,
  });

  final String stageName;
  final String typeLabel;
  final String difficulty;
  final int foundCount;
  final int wordCount;
  final String? liveLabel;
  final Color accent;
  final Widget board;

  /// Tighter chrome (no envelope flap, slimmer live bar) so the board and
  /// the word bank share one phone screen without scrolling.
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    final g = t.game;
    final p = SwPalette.of(context);
    return SwCard(
      padding: compact ? const EdgeInsets.all(10) : null,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(stageName,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: GameType.heading(t, size: 18.4, color: g.ink)),
              ),
              const SizedBox(width: QsSpace.xs),
              Flexible(
                child: Wrap(
                  spacing: 4,
                  runSpacing: 4,
                  alignment: WrapAlignment.end,
                  children: [
                    // Compact keeps only the count: type and difficulty
                    // pills wrapped the title row to two lines on the
                    // largest stages and pushed the bank off screen.
                    if (!compact && typeLabel.isNotEmpty)
                      _SwTintPill(label: typeLabel, accent: accent),
                    if (!compact && difficulty.isNotEmpty)
                      _SwTintPill(label: difficulty, accent: accent),
                    _SwTintPill(
                        label: '$foundCount / $wordCount كلمات',
                        accent: accent),
                  ],
                ),
              ),
            ],
          ),
          if (compact) const SizedBox(height: 6) else const _EnvelopeFlap(),
          Center(
            // The board brings its own size: the card frames whatever square
            // it is handed, so a short phone can give the board less room
            // without the card overflowing. The frame is the sheet itself,
            // pressed into the raised card.
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: g.paper,
                borderRadius: BorderRadius.circular(SwDesign.boardRadius),
                border: Border.all(color: p.boardBorder, width: 1.5),
              ),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(SwDesign.boardRadius),
                child: ConstrainedBox(
                  constraints:
                      const BoxConstraints(maxWidth: SwDesign.boardMaxSide),
                  child: board,
                ),
              ),
            ),
          ),
          SizedBox(height: compact ? 8 : QsSpace.sm),
          DecoratedBox(
            decoration: BoxDecoration(
              color: g.paperDeep,
              borderRadius: BorderRadius.circular(999),
              border: Border.all(color: p.liveBarBorder),
            ),
            child: SizedBox(
              height: compact ? 30 : 36,
              width: double.infinity,
              child: Center(
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 10),
                  child: Text(
                    liveLabel ?? 'اسحب على حروف الكلمة',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: GameType.label(t, size: 15.2, color: g.ink)
                        .copyWith(fontWeight: FontWeight.w700),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _SwTintPill extends StatelessWidget {
  const _SwTintPill({required this.label, required this.accent});

  final String label;
  final Color accent;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    final g = t.game;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: g.marker,
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: g.brass.withValues(alpha: .6)),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
        child: Text(label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: GameType.label(t, size: 11.8, color: accent)),
      ),
    );
  }
}

/// The word bank: what is still wanted, the chips, and the two hints under
/// a hairline.
class SwWordBankCard extends StatelessWidget {
  const SwWordBankCard({
    super.key,
    required this.remaining,
    required this.chips,
    required this.accent,
    required this.onRevealWord,
    required this.onRevealLetter,
    required this.canRevealLetter,
    this.onRestart,
  });

  final int remaining;
  final List<Widget> chips;
  final Color accent;
  final VoidCallback onRevealWord;
  final VoidCallback onRevealLetter;
  final bool canRevealLetter;

  /// Restarting lives in the bank's own row: a separate full-width button
  /// under the card was one of the things pushing the words off screen.
  final VoidCallback? onRestart;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    final g = t.game;
    return SwCard(
      padding: const EdgeInsets.all(10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text('الكلمات المطلوبة',
                    style: GameType.label(t, size: 14, color: g.ink)
                        .copyWith(fontWeight: FontWeight.w700)),
              ),
              _SwTintPill(label: 'متبقي $remaining', accent: accent),
            ],
          ),
          const SizedBox(height: 6),
          Wrap(spacing: 6, runSpacing: 6, children: chips),
          const SizedBox(height: 6),
          Container(height: 1, color: g.line),
          const SizedBox(height: 6),
          Row(
            children: [
              Expanded(
                child: _SwHintButton(
                    label: 'كشف كلمة',
                    icon: Icons.lightbulb_outline_rounded,
                    onTap: onRevealWord),
              ),
              const SizedBox(width: QsSpace.sm),
              Expanded(
                child: _SwHintButton(
                  label: 'كشف حرف',
                  icon: Icons.key_rounded,
                  onTap: canRevealLetter ? onRevealLetter : null,
                ),
              ),
              if (onRestart != null) ...[
                const SizedBox(width: QsSpace.sm),
                Expanded(
                  child: _SwHintButton(
                    label: 'من الأول',
                    icon: Icons.refresh_rounded,
                    onTap: onRestart,
                  ),
                ),
              ],
            ],
          ),
        ],
      ),
    );
  }
}

class _SwHintButton extends StatelessWidget {
  const _SwHintButton(
      {super.key, required this.label, required this.icon, this.onTap});

  final String label;
  final IconData icon;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    final g = t.game;
    final enabled = onTap != null;
    return Semantics(
      button: true,
      enabled: enabled,
      label: label,
      child: Opacity(
        opacity: enabled ? 1 : .5,
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(14),
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: g.paper,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: g.lineStrong),
            ),
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 48),
              child: Padding(
                padding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Icon(icon, size: 16, color: g.ink),
                    const SizedBox(width: 5),
                    Flexible(
                      child: Text(label,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: GameType.label(t, size: 13.3, color: g.ink)),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// The password card: the wax seal, the clue, the slots the answer goes
/// into, and the tray the letters are picked from.
///
/// A slot is one of three things and the card only draws which: empty,
/// filled by the player, or filled by the second hint and then locked. The
/// tray is the leftover letters, each one spent once it is in a slot.
class SwPasswordCard extends StatelessWidget {
  const SwPasswordCard({
    super.key,
    required this.clue,
    required this.sub,
    required this.slots,
    required this.hintSlots,
    required this.tray,
    required this.open,
    required this.accent,
    required this.onPick,
    required this.onUndo,
    required this.onClear,
    required this.onCheck,
    this.flash,
    this.finished = false,
  });

  /// The clue line, and the small line under it.
  final String clue;
  final String sub;

  /// What each slot holds, or null for an empty one.
  final List<String?> slots;

  /// How many slots the second hint has filled and locked.
  final int hintSlots;

  /// The letters to pick from, and whether each has been spent.
  final List<({String letter, bool spent})> tray;

  /// Whether the password phase is open. Closed, the card is plain paper
  /// and says what is still owed.
  final bool open;
  final bool finished;
  final Color accent;
  final String? flash;

  final ValueChanged<int> onPick;
  final VoidCallback onUndo;
  final VoidCallback onClear;
  final VoidCallback onCheck;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    final g = t.game;
    final p = SwPalette.of(context);
    return SwCard(
      border: p.passwordBorder,
      gradient: open
          ? LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [p.passwordOpenTop, p.passwordOpenBottom],
            )
          : null,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              // The wax seal: brass pressed with the key, ink rim.
              DecoratedBox(
                decoration: BoxDecoration(
                  color: p.keyFill,
                  shape: BoxShape.circle,
                  border: Border.all(color: p.keyBorder, width: 1.5),
                ),
                child: SizedBox(
                  width: SwDesign.markSize,
                  height: SwDesign.markSize,
                  child: Icon(Icons.key_rounded, size: 20, color: p.keyText),
                ),
              ),
              const SizedBox(width: QsSpace.sm),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(clue,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: GameType.label(t, size: 14.7, color: g.ink)
                            .copyWith(fontWeight: FontWeight.w600)),
                    Text(sub,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: GameType.label(t, size: 12.5, color: g.inkSoft)),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: QsSpace.sm),
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              for (var i = 0; i < slots.length; i++) ...[
                if (i > 0) const SizedBox(width: 6),
                Flexible(
                  child: _SwSlot(
                    letter: slots[i],
                    hintFilled: i < hintSlots,
                    accent: accent,
                  ),
                ),
              ],
            ],
          ),
          const SizedBox(height: QsSpace.sm),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            alignment: WrapAlignment.center,
            children: [
              for (var i = 0; i < tray.length; i++)
                _SwTile(
                  // The same key the other layout's pool uses, so a drive can
                  // pick a letter without knowing which layout it is looking
                  // at.
                  key: ValueKey('bank-$i'),
                  letter: tray[i].letter,
                  spent: tray[i].spent,
                  onTap: tray[i].spent ? null : () => onPick(i),
                ),
            ],
          ),
          if (flash != null) ...[
            const SizedBox(height: QsSpace.xs),
            Text(flash!, style: GameType.label(t, size: 12.5, color: g.brick)),
          ],
          const SizedBox(height: QsSpace.sm),
          Row(
            children: [
              Expanded(child: _SwPill(label: 'تراجع', onTap: onUndo)),
              const SizedBox(width: QsSpace.sm),
              Expanded(child: _SwPill(label: 'مسح الخانات', onTap: onClear)),
              const SizedBox(width: QsSpace.sm),
              Expanded(
                child: _SwPill(
                  label: finished ? 'خلصت' : 'تحقق من كلمة السر',
                  primary: true,
                  onTap: finished ? null : onCheck,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// One slot of the answer: pressed paper while empty, marker-filled once
/// the player puts a letter there, success-tinted when the hint did.
class _SwSlot extends StatelessWidget {
  const _SwSlot(
      {required this.letter, required this.hintFilled, required this.accent});

  final String? letter;
  final bool hintFilled;
  final Color accent;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    final g = t.game;
    final p = SwPalette.of(context);
    final filled = letter != null;
    // An empty slot has to read as a place in both modes. On paperDeep in
    // dark it sat within a few values of the page and the row - the shape of
    // the answer, which is the puzzle - nearly vanished (main, 2026-12-27).
    final fill = hintFilled
        ? p.hintSlotFill
        : (filled ? g.marker : (t.isDark ? g.paperRaised : g.paperDeep));
    final edge = hintFilled
        ? p.hintSlotBorder
        : (filled
            ? g.brass
            : (t.isDark ? g.brass.withValues(alpha: .55) : p.slotDashed));
    final text = hintFilled ? p.hintSlotText : g.ink;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: fill,
        borderRadius: BorderRadius.circular(11),
        border: Border.all(color: edge, width: filled || hintFilled ? 1.5 : 1),
      ),
      child: SizedBox(
        width: 40,
        height: 48,
        child: Center(
          child: Text(letter ?? '',
              style: GameType.letter(t,
                  size: 20, color: text, weight: FontWeight.w700)),
        ),
      ),
    );
  }
}

/// A letter in the tray: a letterpress tile, 48dp square, dimmed once it is
/// in a slot.
class _SwTile extends StatelessWidget {
  const _SwTile(
      {super.key, required this.letter, required this.spent, this.onTap});

  final String letter;
  final bool spent;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    final g = t.game;
    final p = SwPalette.of(context);
    return Semantics(
      button: true,
      enabled: onTap != null,
      label: letter,
      child: Opacity(
        opacity: spent ? .35 : 1,
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(12),
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: p.trayFill,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: p.trayEdge),
            ),
            child: SizedBox(
              width: 48,
              height: 48,
              child: Center(
                child: Text(letter,
                    style: GameType.letter(t,
                        size: 19, color: g.ink, weight: FontWeight.w700)),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// The end of the board, alone on the sheet.
///
/// Once every word is found the whole page clears away and this is all that
/// is left: the clue, the answer's cubes above, and under them only the
/// letters that remained, arranged to be picked. No card around it and no
/// board behind it — the remaining letters are the whole screen, big enough
/// to be the subject (motion-edit-craft: the subject fills the frame, one
/// element at a time). Cubes rise first, then the letters stagger in after
/// them; [QsRise] is transform/opacity only and shows the final state at
/// once under reduced motion.
class SwSecretReveal extends StatelessWidget {
  const SwSecretReveal({
    super.key,
    required this.clue,
    required this.slots,
    required this.hintSlots,
    required this.tray,
    required this.accent,
    required this.onPick,
    required this.onUndo,
    required this.onClear,
    required this.onCheck,
    required this.canRevealLetter,
    required this.onRevealLetter,
    this.flash,
    this.finished = false,
    this.footer,
  });

  final String clue;

  /// What each cube holds, or null for an empty one.
  final List<String?> slots;

  /// How many cubes the hint has filled and locked.
  final int hintSlots;

  /// The remaining letters, and whether each is already in a cube.
  final List<({String letter, bool spent})> tray;

  final Color accent;
  final String? flash;
  final bool finished;
  final bool canRevealLetter;

  final ValueChanged<int> onPick;
  final VoidCallback onUndo;
  final VoidCallback onClear;
  final VoidCallback onCheck;
  final VoidCallback onRevealLetter;

  /// What stands under the actions once the stage is finished (the note,
  /// the way to the next stage), drawn by the screen.
  final Widget? footer;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    final g = t.game;
    return Padding(
      padding: const EdgeInsets.fromLTRB(
          QsSpace.page, QsSpace.md, QsSpace.page, QsSpace.lg),
      child: Column(
        children: [
          // The clue, the cubes and the letters take the middle of the page
          // with even air above and below, and the actions keep the bottom.
          // The page still never scrolls - the player asked to reach the
          // words without a scroll, and the actions must never hide below a
          // fold - so the middle is measured against the height it is given
          // and steps down (mark, gaps, clue, then the pieces themselves)
          // until it fits. A short phone is 320x568 (main, 2026-12-27).
          Expanded(
            child: LayoutBuilder(
              builder: (context, box) {
                const gap = 6.0;
                final scaler = MediaQuery.textScalerOf(context);
                final letterRow =
                    tray.isEmpty ? 1 : (tray.length > 5 ? 5 : tray.length);
                final letterRows = tray.isEmpty
                    ? 1
                    : ((tray.length + letterRow - 1) ~/ letterRow);
                final perCube =
                    slots.isEmpty ? 1 : (slots.length > 1 ? slots.length : 1);

                double clueHeight(double size) {
                  final painter = TextPainter(
                    text: TextSpan(
                        text: clue,
                        style: GameType.heading(t, size: size, color: g.ink)
                            .copyWith(height: 1.35)),
                    textDirection: TextDirection.rtl,
                    textScaler: scaler,
                  )..layout(maxWidth: box.maxWidth);
                  final height = painter.height;
                  painter.dispose();
                  return height;
                }

                double pieceWidth(
                        double room, int count, double lo, double hi) =>
                    ((room - gap * (count - 1)) / count).clamp(lo, hi);

                // Everything the middle needs at one set of sizes.
                double needed({
                  required double mark,
                  required double air,
                  required double clueSize,
                  required bool hintLine,
                  required double scale,
                }) {
                  final cube =
                      pieceWidth(box.maxWidth, perCube, 34, 56) * scale;
                  final tile =
                      pieceWidth(box.maxWidth, letterRow, 44, 72) * scale;
                  return mark +
                      QsSpace.md +
                      18 + // the الفزورة label
                      2 +
                      clueHeight(clueSize) +
                      4 +
                      (hintLine ? 18 : 0) +
                      air +
                      (cube + 8) +
                      air +
                      (letterRows * tile + (letterRows - 1) * gap) +
                      (flash != null ? QsSpace.md + 18 : 0);
                }

                // Steps down in a fixed order and takes the first set of
                // sizes that fits: the mark and the air first, because they
                // are decoration, then the pieces, because they are the
                // puzzle. The margin covers what the estimate does not
                // measure - the label's line box, the wrap's run spacing,
                // the rise's own offsets. Stage eight on a 320x568 phone is
                // what settled it (main, 2026-12-27).
                const plans = [
                  (
                    mark: 52.0,
                    air: QsSpace.xl,
                    clue: 20.0,
                    hint: true,
                    scale: 1.0
                  ),
                  (
                    mark: 40.0,
                    air: QsSpace.md,
                    clue: 17.5,
                    hint: false,
                    scale: 1.0
                  ),
                  (mark: 34.0, air: 10.0, clue: 16.0, hint: false, scale: .85),
                  (mark: 30.0, air: 8.0, clue: 15.0, hint: false, scale: .72),
                ];
                final room = box.maxHeight - 30;
                var plan = plans.last;
                for (final candidate in plans) {
                  plan = candidate;
                  if (needed(
                        mark: candidate.mark,
                        air: candidate.air,
                        clueSize: candidate.clue,
                        hintLine: candidate.hint,
                        scale: candidate.scale,
                      ) <=
                      room) {
                    break;
                  }
                }
                final mark = plan.mark;
                final air = plan.air;
                final clueSize = plan.clue;
                final hintLine = plan.hint;
                final scale = plan.scale;
                final cubeSide =
                    pieceWidth(box.maxWidth, perCube, 34, 56) * scale;
                final tileSide =
                    pieceWidth(box.maxWidth, letterRow, 44, 72) * scale;
                return Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    QsRise(
                      index: 0,
                      child: Column(
                        children: [
                          DecoratedBox(
                            decoration: BoxDecoration(
                              color: g.brass,
                              shape: BoxShape.circle,
                              border: Border.all(color: g.ink, width: 1.5),
                            ),
                            child: SizedBox(
                              width: mark,
                              height: mark,
                              child: Icon(Icons.key_rounded,
                                  size: mark * .42, color: g.onBrass),
                            ),
                          ),
                          const SizedBox(height: QsSpace.md),
                          Text('الفزورة',
                              style: GameType.label(t,
                                      size: 12.5, color: g.inkSoft)
                                  .copyWith(fontWeight: FontWeight.w700)),
                          const SizedBox(height: 2),
                          Text(
                            clue,
                            textAlign: TextAlign.center,
                            style: GameType.heading(t,
                                    size: clueSize, color: g.ink)
                                .copyWith(height: 1.35),
                          ),
                          if (hintLine) ...[
                            const SizedBox(height: 4),
                            Text('دي الحروف اللي فضلت — رتّبها في المكعبات',
                                textAlign: TextAlign.center,
                                style: GameType.label(t,
                                    size: 12.5, color: g.inkSoft)),
                          ],
                        ],
                      ),
                    ),
                    SizedBox(height: air),
                    // The cubes, above the letters they are filled from.
                    Wrap(
                      spacing: gap,
                      runSpacing: gap,
                      alignment: WrapAlignment.center,
                      children: [
                        for (var i = 0; i < slots.length; i++)
                          QsRise(
                            key: ValueKey('reveal-cube-$i'),
                            index: i + 1,
                            offset: 18,
                            child: _SwCube(
                              letter: slots[i],
                              hintFilled: i < hintSlots,
                              accent: accent,
                              size: cubeSide,
                            ),
                          ),
                      ],
                    ),
                    SizedBox(height: air),
                    // Only the remaining letters, nothing else on the sheet.
                    Wrap(
                      spacing: gap,
                      runSpacing: gap,
                      alignment: WrapAlignment.center,
                      children: [
                        for (var i = 0; i < tray.length; i++)
                          QsRise(
                            key: ValueKey('reveal-letter-$i'),
                            index: i + 3,
                            offset: 22,
                            child: _SwRevealTile(
                              // The same key every layout's pool uses, so a
                              // drive can pick a letter without knowing which
                              // page it is on.
                              key: ValueKey('bank-$i'),
                              letter: tray[i].letter,
                              spent: tray[i].spent,
                              size: tileSide,
                              onTap: tray[i].spent || finished
                                  ? null
                                  : () => onPick(i),
                            ),
                          ),
                      ],
                    ),
                    if (flash != null) ...[
                      const SizedBox(height: QsSpace.md),
                      Text(flash!,
                          textAlign: TextAlign.center,
                          style: GameType.label(t, size: 13, color: g.brick)),
                    ],
                  ],
                );
              },
            ),
          ),
          if (canRevealLetter && !finished) ...[
            SizedBox(
              width: double.infinity,
              child: _SwHintButton(
                key: const ValueKey('reveal-secret-letter'),
                label: 'كشف حرف من السر',
                icon: Icons.key_rounded,
                onTap: onRevealLetter,
              ),
            ),
            const SizedBox(height: QsSpace.sm),
          ],
          Row(
            children: [
              Expanded(
                  child:
                      _SwPill(label: 'تراجع', onTap: finished ? null : onUndo)),
              const SizedBox(width: QsSpace.sm),
              Expanded(
                  child: _SwPill(
                      label: 'مسح الخانات', onTap: finished ? null : onClear)),
            ],
          ),
          const SizedBox(height: QsSpace.sm),
          SizedBox(
            width: double.infinity,
            child: _SwPill(
              label: finished ? 'خلصت' : 'تحقق من كلمة السر',
              primary: true,
              onTap: finished ? null : onCheck,
            ),
          ),
          if (footer != null) ...[
            const SizedBox(height: QsSpace.md),
            footer!,
          ],
        ],
      ),
    );
  }
}

/// One cube of the answer, larger than the card's slot: on the reveal page
/// the cubes are the subject, not a row inside a card.
class _SwCube extends StatelessWidget {
  const _SwCube(
      {required this.letter,
      required this.hintFilled,
      required this.accent,
      this.size = 58});

  final String? letter;
  final bool hintFilled;
  final Color accent;
  final double size;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    final g = t.game;
    final p = SwPalette.of(context);
    final filled = letter != null;
    // The same rule as the card's slot: an empty cube has to read as a place
    // in both modes. On paperDeep in dark it sat within a few values of the
    // page and the cubes - the shape of the answer - nearly vanished. This
    // page draws its own cube, so the fix has to live here too (main,
    // 2026-12-27: the dark frame still showed the old fill).
    final fill = hintFilled
        ? p.hintSlotFill
        : (filled ? g.marker : (t.isDark ? g.paperRaised : g.paperDeep));
    final edge = hintFilled
        ? p.hintSlotBorder
        : (filled
            ? g.brass
            : (t.isDark ? g.brass.withValues(alpha: .55) : p.slotDashed));
    final text = hintFilled ? p.hintSlotText : g.ink;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: fill,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: edge, width: filled || hintFilled ? 2 : 1.5),
      ),
      child: SizedBox(
        width: size,
        height: size + 8,
        child: Center(
          child: Text(letter ?? '',
              style: GameType.letter(t,
                  size: size * .5, color: text, weight: FontWeight.w700)),
        ),
      ),
    );
  }
}

/// A remaining letter on the reveal page: a big letterpress tile, dimmed
/// once it sits in a cube.
class _SwRevealTile extends StatelessWidget {
  const _SwRevealTile(
      {super.key,
      required this.letter,
      required this.spent,
      this.size = 62,
      this.onTap});

  final String letter;
  final bool spent;
  final double size;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    final g = t.game;
    final p = SwPalette.of(context);
    return Semantics(
      button: true,
      enabled: onTap != null,
      label: letter,
      child: AnimatedOpacity(
        duration: qsReduceMotion(context)
            ? Duration.zero
            : const Duration(milliseconds: 160),
        opacity: spent ? .3 : 1,
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(14),
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: p.trayFill,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: p.trayEdge, width: 1.5),
              // Flat, like every other card in the app. This was the one
              // site of the old letterpress offsets that survived the sweep:
              // the card's own tile lost its shadow and the reveal page's
              // tile kept a hard 3dp band in the same shadow colour, which
              // read as a soft drop only because the frame is 1.6x (main,
              // 2026-12-27).
            ),
            child: SizedBox(
              width: size,
              height: size,
              child: Center(
                child: Text(letter,
                    style: GameType.letter(t,
                        size: size * .39,
                        color: g.ink,
                        weight: FontWeight.w700)),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
