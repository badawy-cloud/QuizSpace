// The games' shared skin in Flutter: paper, ink and brass.
//
// This is the native twin of the web's `src/components/games/shared.tsx` +
// `games.css` (Phase 1). One family, one motion language: letterpress tiles
// with a hard offset shadow and no blur, a squash on press, staggered
// entrances, an odometer score, a scramble-decode title, an ink stamp and
// paper confetti. Every colour comes from `context.qs.game`
// (`QsGameTokens` in qs_tokens.dart) — a game widget never names a hex, so
// light paper and the dark sheet are the same drawing re-inked.
//
// Phase 3 (Slice A) promoted the shared pieces to the app system: the
// paper sheet, pressable and rise now live in `qs_motion.dart` as
// [QsPaper], [QsPressable] and [QsRise], and the odometer, scramble
// title, stamp and confetti are re-exported from `qs_widgets.dart` for
// app screens. The game names below are aliases; behaviour is unchanged.
//
// Reduced motion (`MediaQuery.disableAnimations`, via [qsReduceMotion])
// swaps every move for its final state immediately: the title is whole, the
// odometer sits on its value, the stamp is already landed and no confetti
// falls. Nothing here blocks input while it moves.

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'qs_game_type.dart';
import 'qs_motion.dart';
import 'qs_tokens.dart';
import '../widgets/mascot/cosmo_mascot.dart';

/// How often a game may be played, as the owner ruled on 2026-12-13.
///
/// Level/stage games (كلمة السر، صياد الكلمات، الذاكرة، الكلمة الناقصة،
/// تحدي التسلسل) are [unlimited]: play and rewards stay open all the time,
/// with no daily cap and no exhausted-attempts lockout. Only the one-shot
/// stations (عجلة الحظ، صندوق الغموض) are [onceOnly].
///
/// The start screen takes this as documentation of intent, never as a gate:
/// [QsGameStartScreen] does not disable its hero button for either policy.
/// A once-only game that has already paid today says so in its own copy
/// (stats/extra slot); a level game must not imply a daily limit anywhere.
enum QsGamePlayPolicy { unlimited, onceOnly }

/// The one place the play/reward policy switches live, so a future ruling
/// changes one constant instead of hunting through game screens.
abstract final class QsGamePolicy {
  /// Level/stage games: always playable.
  static const QsGamePlayPolicy levelGames = QsGamePlayPolicy.unlimited;

  /// عجلة الحظ and صندوق الغموض: one paid play a day.
  static const QsGamePlayPolicy oneShotGames = QsGamePlayPolicy.onceOnly;

  /// Whether level-game coins/XP are capped per day. They are not: rewards
  /// stay open with play. Payout plumbing reads the same ruling server-side;
  /// this constant is the client copy of the switch, never a play gate.
  static const bool levelGameRewardsDailyCapped = false;
}

/// A raised paper card: brass-firm edge, letterpress offset, no blur.
///
/// One level of boxes only — a card inside this card stops meaning anything
/// (the family rule). When [onTap] is set the whole card is the target
/// (≥48dp by construction of its content; pad it so) and presses with the
/// family squash.
class QsGameCard extends StatelessWidget {
  const QsGameCard({
    super.key,
    required this.child,
    this.onTap,
    this.padding = const EdgeInsets.all(QsSpace.lg),
    this.semanticLabel,
  });

  final Widget child;
  final VoidCallback? onTap;
  final EdgeInsetsGeometry padding;

  /// Read instead of the card's own text when the card is one action.
  final String? semanticLabel;

  @override
  Widget build(BuildContext context) {
    final g = context.qs.game;
    final card = DecoratedBox(
      decoration: BoxDecoration(
        color: g.paperRaised,
        borderRadius: BorderRadius.circular(24),
        border: Border.all(color: g.lineStrong),
        boxShadow: g.hardShadow(dx: 4, dy: 4),
      ),
      child: Padding(padding: padding, child: child),
    );
    if (onTap == null) return card;
    return QsPressable(
      onTap: onTap,
      semanticLabel: semanticLabel,
      borderRadius: 24,
      squashX: 1.008,
      squashY: 0.985,
      ringPadding: 3,
      child: card,
    );
  }
}

/// The one hero action: ink-filled in light, brass-filled in dark (the
/// tokens carry both), brass edge, letterpress offset, squash press.
///
/// Minimum height 52dp. A null [onPressed] is the disabled state — used for
/// a genuinely unavailable action, never for a daily cap on a level game.
class QsGameButton extends StatelessWidget {
  const QsGameButton({
    super.key,
    required this.label,
    required this.onPressed,
    this.icon,
  });

  final String label;
  final VoidCallback? onPressed;

  /// Optional leading glyph (an [Icon], never an emoji).
  final Widget? icon;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    final g = t.game;
    final enabled = onPressed != null;
    return QsPressable(
      onTap: onPressed,
      semanticLabel: label,
      borderRadius: 16,
      squashX: 1.03,
      squashY: 0.94,
      ringPadding: 3,
      child: Opacity(
        opacity: enabled ? 1 : 0.55,
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: g.primaryFill,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: g.brass),
            boxShadow: g.hardShadow(),
          ),
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 52),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 28, vertical: 12),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  if (icon != null) ...[
                    IconTheme(
                      data: IconThemeData(color: g.onPrimary, size: 20),
                      child: icon!,
                    ),
                    const SizedBox(width: QsSpace.sm),
                  ],
                  Flexible(
                    child: Text(
                      label,
                      textAlign: TextAlign.center,
                      style: GameType.label(t, size: 17, color: g.onPrimary)
                          .copyWith(fontWeight: FontWeight.w800),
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

/// The quiet second door: raised paper, ink text, same press. Never a
/// second hero next to [QsGameButton].
class QsGameGhostButton extends StatelessWidget {
  const QsGameGhostButton({
    super.key,
    required this.label,
    required this.onPressed,
    this.icon,
  });

  final String label;
  final VoidCallback? onPressed;
  final Widget? icon;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    final g = t.game;
    final enabled = onPressed != null;
    return QsPressable(
      onTap: onPressed,
      semanticLabel: label,
      borderRadius: 14,
      squashX: 0.97,
      squashY: 0.97,
      ringPadding: 3,
      child: Opacity(
        opacity: enabled ? 1 : 0.5,
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: g.paperRaised,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: g.lineStrong),
            boxShadow: g.hardShadow(dx: 2, dy: 2),
          ),
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 48),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  if (icon != null) ...[
                    IconTheme(
                      data: IconThemeData(color: g.ink, size: 18),
                      child: icon!,
                    ),
                    const SizedBox(width: 6),
                  ],
                  Flexible(
                    child: Text(
                      label,
                      textAlign: TextAlign.center,
                      style: GameType.label(t, size: 13, color: g.ink)
                          .copyWith(fontWeight: FontWeight.w700),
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

/// A letterpress tile: raised paper, one ink edge, hard offset below.
///
/// The press squashes (scaleX up, scaleY down) so a letter feels stamped
/// rather than scaled. [selected] firms the edge to brass; [used] fades the
/// tile out of play. Tiles are at least 48dp in both axes.
class QsGameTile extends StatelessWidget {
  const QsGameTile({
    super.key,
    required this.child,
    this.onTap,
    this.selected = false,
    this.used = false,
    this.semanticLabel,
  });

  final Widget child;
  final VoidCallback? onTap;
  final bool selected;
  final bool used;
  final String? semanticLabel;

  @override
  Widget build(BuildContext context) {
    final g = context.qs.game;
    final tile = Opacity(
      opacity: used ? 0.28 : 1,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: g.paperRaised,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(
            color: selected ? g.brass : g.lineStrong,
            width: selected ? 1.6 : 1,
          ),
          boxShadow: g.hardShadow(dx: 0, dy: 3),
        ),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
          child: Center(child: child),
        ),
      ),
    );
    if (onTap == null || used) return tile;
    return QsPressable(
      onTap: onTap,
      semanticLabel: semanticLabel,
      borderRadius: 14,
      squashX: 1.05,
      squashY: 0.92,
      ringPadding: 3,
      child: tile,
    );
  }
}

const String _scrambleSet = 'ابتثجحخدذرزسشصضطظعغفقكلمنهوي';

/// A title that decodes: whole words scramble, then lock in one by one from
/// the reading start, the locking word flashing brass.
///
/// Whole words, never split letters: Arabic letters join inside a word, and
/// per-letter spans would break the joins (the web scrambles a joined string
/// for the same reason; here each word stays one shaped run). The visual
/// scramble is decoration — semantics carry the full [text] once, whole.
/// Reduced motion shows the final title immediately.
class QsScrambleTitle extends StatefulWidget {
  const QsScrambleTitle({
    super.key,
    required this.text,
    this.style,
    this.textAlign = TextAlign.center,
  });

  final String text;
  final TextStyle? style;
  final TextAlign textAlign;

  @override
  State<QsScrambleTitle> createState() => _QsScrambleTitleState();
}

class _QsScrambleTitleState extends State<QsScrambleTitle> {
  Timer? _timer;
  late List<String> _words;
  late List<String> _shown;
  int _locked = 0;
  bool _started = false;

  @override
  void initState() {
    super.initState();
    _reset(widget.text);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (qsReduceMotion(context)) {
      _timer?.cancel();
      _timer = null;
      _locked = _words.length;
      _shown = List.of(_words);
    } else if (!_started) {
      _started = true;
      _start();
    }
  }

  @override
  void didUpdateWidget(covariant QsScrambleTitle oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.text != widget.text) {
      _reset(widget.text);
      if (!qsReduceMotion(context)) _start();
    }
  }

  void _reset(String text) {
    _words = text.split(' ').where((word) => word.isNotEmpty).toList();
    _shown = List.of(_words);
    _locked = 0;
  }

  void _start() {
    _timer?.cancel();
    // Seeded from the title so the scramble is the same dance every visit
    // and tests can rely on it settling.
    final random = math.Random(widget.text.hashCode);
    // Ticks, not a stopwatch: the timer is the clock, so fake-async tests
    // settle the title exactly when the device would.
    var ticks = 0;
    _timer = Timer.periodic(const Duration(milliseconds: 42), (timer) {
      if (!mounted) {
        timer.cancel();
        return;
      }
      ticks++;
      final progress = math.min(
        1.0,
        ticks * 42 / QsMotion.scramble.inMilliseconds,
      );
      final locked = (progress * _words.length).floor();
      setState(() {
        _locked = locked;
        _shown = [
          for (var i = 0; i < _words.length; i++)
            if (i < locked)
              _words[i]
            else
              String.fromCharCodes([
                for (var j = 0; j < _words[i].runes.length; j++)
                  _scrambleSet.codeUnitAt(
                    random.nextInt(_scrambleSet.length),
                  ),
              ]),
        ];
      });
      if (progress >= 1) {
        timer.cancel();
        if (mounted) {
          setState(() {
            _locked = _words.length;
            _shown = List.of(_words);
          });
        }
      }
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    final g = t.game;
    final base = widget.style ??
        GameType.heading(t, size: 30, color: g.ink)
            .copyWith(fontWeight: FontWeight.w800);
    return Semantics(
      label: widget.text,
      child: ExcludeSemantics(
        child: Text.rich(
          TextSpan(
            children: [
              for (var i = 0; i < _shown.length; i++) ...[
                if (i > 0) const TextSpan(text: ' '),
                TextSpan(
                  text: _shown[i],
                  style: base.copyWith(
                    color: i < _locked
                        ? (i == _locked - 1 && _locked < _words.length
                            ? g.brass
                            : base.color)
                        : g.inkSoft,
                  ),
                ),
              ],
            ],
          ),
          textAlign: widget.textAlign,
          style: base,
        ),
      ),
    );
  }
}

/// Rolling digits for a score the player is watching change.
///
/// Each digit is its own 0–9 column; the least-significant digit starts
/// first, the rest follow 30ms apart, and a falling number rolls its
/// columns back down (direction is the information). Tabular figures keep
/// the width still. The number is bidi-isolated LTR inside Arabic lines and
/// semantics read the whole value once. Reduced motion swaps at once.
class QsOdometer extends StatefulWidget {
  const QsOdometer({
    super.key,
    required this.value,
    this.style,
    this.semanticsLabel,
  });

  /// Non-negative; a negative value reads as zero, as on the web.
  final int value;
  final TextStyle? style;

  /// Overrides the spoken value, e.g. «النقاط 120».
  final String? semanticsLabel;

  @override
  State<QsOdometer> createState() => _QsOdometerState();
}

class _QsOdometerState extends State<QsOdometer>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: QsMotion.odometer,
  );

  /// Column positions before/after the roll. A position may sit outside
  /// 0–9 mid-roll (9 → 10 is the next 0) so direction never flips.
  List<double> _from = const [];
  List<double> _to = const [];
  double _digitWidth = 0;
  double _digitHeight = 0;

  int get _value => math.max(0, widget.value);

  List<int> _digitsOf(int value, int length) {
    final text = value.toString().padLeft(length, '0');
    return [for (final unit in text.codeUnits) unit - 0x30];
  }

  @override
  void initState() {
    super.initState();
    final digits = _digitsOf(_value, _value.toString().length);
    _from = [for (final d in digits) d.toDouble()];
    _to = List.of(_from);
    _controller.value = 1;
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _measure();
  }

  @override
  void didUpdateWidget(covariant QsOdometer oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.style != widget.style) _measure();
    if (oldWidget.value == widget.value) return;
    final oldValue = math.max(0, oldWidget.value);
    final length = math.max(
      oldValue.toString().length,
      _value.toString().length,
    );
    final fromDigits = _digitsOf(oldValue, length);
    final toDigits = _digitsOf(_value, length);
    final rising = _value >= oldValue;
    _from = [for (final d in fromDigits) d.toDouble()];
    _to = [
      for (var i = 0; i < length; i++)
        if (rising && toDigits[i] < fromDigits[i])
          toDigits[i] + 10.0
        else if (!rising && toDigits[i] > fromDigits[i])
          toDigits[i] - 10.0
        else
          toDigits[i].toDouble(),
    ];
    _controller.duration =
        QsMotion.odometer + QsMotion.odometerStagger * (length - 1);
    if (qsReduceMotion(context)) {
      _from = List.of(_to);
      _controller.value = 1;
    } else {
      _controller.forward(from: 0);
    }
  }

  void _measure() {
    final style = _style(context);
    final painter = TextPainter(
      text: TextSpan(text: '8', style: style),
      textDirection: TextDirection.ltr,
      textScaler: MediaQuery.textScalerOf(context),
    )..layout();
    _digitWidth = painter.width;
    _digitHeight = (style.fontSize ?? 16) * 1.15;
    painter.dispose();
  }

  TextStyle _style(BuildContext context) {
    final t = context.qs;
    final base =
        widget.style ?? GameType.number(t, size: 20, color: t.game.ink);
    return base.copyWith(
      height: 1.15,
      fontFeatures: const [FontFeature.tabularFigures()],
    );
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final style = _style(context);
    final length = _to.length;
    return Semantics(
      label: widget.semanticsLabel ?? '$_value',
      child: ExcludeSemantics(
        child: Directionality(
          textDirection: TextDirection.ltr,
          child: AnimatedBuilder(
            animation: _controller,
            builder: (context, _) {
              return Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  for (var i = 0; i < length; i++)
                    _OdometerDigit(
                      position: _positionAt(i),
                      width: _digitWidth,
                      height: _digitHeight,
                      style: style,
                    ),
                ],
              );
            },
          ),
        ),
      ),
    );
  }

  double _positionAt(int index) {
    final fromRight = _to.length - 1 - index;
    final total = _controller.duration!.inMilliseconds;
    final start = (fromRight * QsMotion.odometerStagger.inMilliseconds / total)
        .clamp(0.0, 0.8);
    final t = Interval(start, 1, curve: QsMotion.easeTravel)
        .transform(_controller.value);
    return _from[index] + (_to[index] - _from[index]) * t;
  }
}

/// One digit column: a clipped strip of 0–9 repeated, rolled by transform.
class _OdometerDigit extends StatelessWidget {
  const _OdometerDigit({
    required this.position,
    required this.width,
    required this.height,
    required this.style,
  });

  final double position;
  final double width;
  final double height;
  final TextStyle style;

  @override
  Widget build(BuildContext context) {
    // Only the two digits the window can show are built. The old strip
    // laid out 31 Text widgets per digit column on every mount — a
    // home screen of odometers paid hundreds of text layouts before
    // its first frame, for digits that were never visible.
    final base = position.floor();
    final fraction = position - base;
    return SizedBox(
      width: width,
      height: height,
      child: ClipRect(
        child: OverflowBox(
          alignment: Alignment.topCenter,
          minHeight: 0,
          maxHeight: double.infinity,
          child: Transform.translate(
            offset: Offset(0, -fraction * height),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                for (var n = base; n <= base + 1; n++)
                  SizedBox(
                    height: height,
                    child: Text(
                      '${n % 10}',
                      textAlign: TextAlign.center,
                      style: style,
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// The ink stamp that lands on a win or a new record: double rule, slight
/// tilt, stamped in with a settle. Brick by default, brass for the gentler
/// verdict. Reduced motion shows it already landed.
class QsGameStamp extends StatefulWidget {
  const QsGameStamp({super.key, required this.text, this.brass = false});

  final String text;
  final bool brass;

  @override
  State<QsGameStamp> createState() => _QsGameStampState();
}

class _QsGameStampState extends State<QsGameStamp>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: QsMotion.stamp,
  );

  @override
  void initState() {
    super.initState();
    _controller.forward();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (qsReduceMotion(context)) _controller.value = 1;
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    final g = t.game;
    final color = widget.brass ? g.brass : g.brick;
    return AnimatedBuilder(
      animation: _controller,
      builder: (context, child) {
        final t01 = _controller.value;
        final eased = QsMotion.easeEnter.transform(t01);
        final scale = t01 < 0.6
            ? 1.6 - 0.64 * QsMotion.easeEnter.transform(t01 / 0.6)
            : 0.96 + 0.04 * QsMotion.easeEnter.transform((t01 - 0.6) / 0.4);
        return Opacity(
          opacity: math.min(1, t01 * 1.7),
          child: Transform.rotate(
            angle: (-10 + 6 * eased) * math.pi / 180,
            child: Transform.scale(scale: scale, child: child),
          ),
        );
      },
      child: DecoratedBox(
        decoration: BoxDecoration(
          border: Border.all(color: color, width: 2.5),
          borderRadius: BorderRadius.circular(8),
        ),
        child: Padding(
          padding: const EdgeInsets.all(3),
          child: DecoratedBox(
            decoration: BoxDecoration(
              border: Border.all(color: color),
              borderRadius: BorderRadius.circular(5),
            ),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
              child: Text(
                widget.text,
                style: GameType.heading(t, size: 16, color: color)
                    .copyWith(fontWeight: FontWeight.w800),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// The stamp's app-wide name (purchase success, achievement, win).
typedef QsStamp = QsGameStamp;

/// One honest number on a start screen: a label and its value. Only numbers
/// the game truly tracks — omit the row when unknown, never invent one.
class QsGameStartStat {
  const QsGameStartStat({required this.label, required this.value});

  final String label;

  /// Usually a [QsOdometer] or a short [Text].
  final Widget value;
}

/// The start screen every game opens on: logo, decoding title, one how-to
/// line, the tracked numbers when there are any, and ONE big «ابدأ اللعب»
///
/// The hero button is reachable without scrolling at phone width, items
/// rise in staggered, and [playPolicy] never gates the button (see
/// [QsGamePlayPolicy]): level games are always playable, and their copy
/// must not imply a daily limit. A secondary door (stage list, how to
/// play) goes in [extra], quieter than the hero.
class QsGameStartScreen extends StatelessWidget {
  const QsGameStartScreen({
    super.key,
    required this.logo,
    required this.title,
    required this.howTo,
    required this.onStart,
    this.stats = const [],
    this.startLabel = 'ابدأ اللعب',
    this.extra,
    this.playPolicy = QsGamePolicy.levelGames,
  });

  final Widget logo;
  final String title;

  /// One short line: how to play.
  final String howTo;
  final VoidCallback onStart;
  final List<QsGameStartStat> stats;
  final String startLabel;
  final Widget? extra;
  final QsGamePlayPolicy playPolicy;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    final g = t.game;
    return QsPaper(
      child: SafeArea(
        child: LayoutBuilder(
          builder: (context, constraints) {
            return SingleChildScrollView(
              child: ConstrainedBox(
                constraints: BoxConstraints(minHeight: constraints.maxHeight),
                child: Center(
                  child: Padding(
                    padding: const EdgeInsets.all(QsSpace.page),
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 384),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          QsRise(
                            index: 0,
                            child: Stack(
                              clipBehavior: Clip.none,
                              children: [
                                logo,
                                // The circular mascot rides every game's
                                // start screen, same avatar shape as
                                // everywhere else.
                                const PositionedDirectional(
                                  end: -28,
                                  bottom: -8,
                                  child: CosmoMascot(
                                    state: MascotState.welcome,
                                    size: 52,
                                    circular: true,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(height: 12),
                          QsRise(
                            index: 1,
                            child: QsScrambleTitle(text: title),
                          ),
                          const SizedBox(height: 8),
                          QsRise(
                            index: 2,
                            child: ConstrainedBox(
                              constraints: const BoxConstraints(maxWidth: 300),
                              child: Text(
                                howTo,
                                textAlign: TextAlign.center,
                                style:
                                    GameType.body(t, size: 14, color: g.inkSoft)
                                        .copyWith(fontWeight: FontWeight.w600),
                              ),
                            ),
                          ),
                          if (stats.isNotEmpty) ...[
                            const SizedBox(height: 16),
                            QsRise(
                              index: 3,
                              // Full width, or the Wrap shrink-wraps to its
                              // widest chip and stacks the stats in a column.
                              child: SizedBox(
                                width: double.infinity,
                                child: Wrap(
                                  alignment: WrapAlignment.center,
                                  spacing: 8,
                                  runSpacing: 8,
                                  children: [
                                    for (final stat in stats)
                                      _StartStatChip(stat: stat),
                                  ],
                                ),
                              ),
                            ),
                          ],
                          const SizedBox(height: 24),
                          QsRise(
                            index: 4,
                            child: ConstrainedBox(
                              constraints: const BoxConstraints(maxWidth: 280),
                              child: SizedBox(
                                width: double.infinity,
                                child: QsGameButton(
                                  label: startLabel,
                                  onPressed: onStart,
                                ),
                              ),
                            ),
                          ),
                          if (extra != null) ...[
                            const SizedBox(height: 12),
                            QsRise(index: 5, child: extra!),
                          ],
                        ],
                      ),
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

class _StartStatChip extends StatelessWidget {
  const _StartStatChip({required this.stat});

  final QsGameStartStat stat;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    final g = t.game;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: g.paperRaised,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: g.line),
        boxShadow: g.hardShadow(dx: 2, dy: 2),
      ),
      child: ConstrainedBox(
        constraints: const BoxConstraints(minWidth: 92),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                stat.label,
                style: GameType.label(t, size: 11, color: g.inkFaint)
                    .copyWith(fontWeight: FontWeight.w700),
              ),
              const SizedBox(height: 2),
              DefaultTextStyle(
                style: GameType.number(t, size: 16, color: g.ink),
                child: stat.value,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Paper confetti: cream, brass, brick and ink-green squares, never neon.
///
/// Plays once when mounted — remount with a new [Key] to burst again. Place
/// it filling its stack (`Positioned.fill`) over the win panel; it never
/// takes touches. Pieces are seeded, so the same burst falls every time a
/// given [seed] wins. Reduced motion: nothing falls, the win still counts.
class QsPaperConfetti extends StatefulWidget {
  const QsPaperConfetti({
    super.key,
    this.particleCount = 90,
    this.seed = 7,
    this.onDone,
  });

  final int particleCount;
  final int seed;

  /// Called once the burst has landed (not called under reduced motion,
  /// where there is no burst to wait for).
  final VoidCallback? onDone;

  @override
  State<QsPaperConfetti> createState() => _QsPaperConfettiState();
}

class _QsPaperConfettiState extends State<QsPaperConfetti>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: QsMotion.confetti,
  );
  late final List<_ConfettiPiece> _pieces;

  @override
  void initState() {
    super.initState();
    final random = math.Random(widget.seed);
    _pieces = [
      for (var i = 0; i < widget.particleCount; i++)
        _ConfettiPiece(
          // Burst from just below centre, spread like the web's 85°.
          vx: (random.nextDouble() - 0.5) * 0.9,
          vy: -(0.55 + random.nextDouble() * 0.75),
          size: 6 + random.nextDouble() * 5,
          rotation: random.nextDouble() * math.pi,
          spin: (random.nextDouble() - 0.5) * 9,
          colorIndex: random.nextInt(5),
          delay: random.nextDouble() * 0.12,
        ),
    ];
    _controller.addStatusListener(_onStatus);
    _controller.forward();
  }

  void _onStatus(AnimationStatus status) {
    if (status == AnimationStatus.completed && mounted) {
      widget.onDone?.call();
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (qsReduceMotion(context)) _controller.stop();
  }

  @override
  void dispose() {
    _controller.removeStatusListener(_onStatus);
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (qsReduceMotion(context)) {
      return const IgnorePointer(child: SizedBox.expand());
    }
    final g = context.qs.game;
    final colors = [g.paper, g.brassBright, g.brass, g.brick, g.success];
    return IgnorePointer(
      child: RepaintBoundary(
        child: AnimatedBuilder(
          animation: _controller,
          builder: (context, _) {
            return CustomPaint(
              size: Size.infinite,
              painter: _ConfettiPainter(
                pieces: _pieces,
                colors: colors,
                progress: _controller.value,
              ),
            );
          },
        ),
      ),
    );
  }
}

class _ConfettiPiece {
  const _ConfettiPiece({
    required this.vx,
    required this.vy,
    required this.size,
    required this.rotation,
    required this.spin,
    required this.colorIndex,
    required this.delay,
  });

  final double vx;
  final double vy;
  final double size;
  final double rotation;
  final double spin;
  final int colorIndex;
  final double delay;
}

class _ConfettiPainter extends CustomPainter {
  const _ConfettiPainter({
    required this.pieces,
    required this.colors,
    required this.progress,
  });

  final List<_ConfettiPiece> pieces;
  final List<Color> colors;
  final double progress;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final origin = Offset(size.width / 2, size.height * 0.62);
    final paint = Paint();
    for (final piece in pieces) {
      final t = ((progress - piece.delay) / (1 - piece.delay)).clamp(0.0, 1.0);
      if (t <= 0) continue;
      // Simple paper physics: launch, gravity, fade on landing.
      final x = origin.dx + piece.vx * t * size.width;
      final y = origin.dy +
          piece.vy * t * size.height * 0.62 +
          0.85 * t * t * size.height;
      final opacity = t < 0.72 ? 1.0 : 1 - (t - 0.72) / 0.28;
      paint.color = colors[piece.colorIndex % colors.length]
          .withValues(alpha: opacity.clamp(0.0, 1.0));
      canvas.save();
      canvas.translate(x, y);
      canvas.rotate(piece.rotation + piece.spin * t);
      // Squash one axis as it tumbles, like paper catching air.
      final squash = 0.35 + 0.65 * math.cos(piece.spin * t).abs();
      canvas.drawRect(
        Rect.fromCenter(
          center: Offset.zero,
          width: piece.size,
          height: piece.size * squash,
        ),
        paint,
      );
      canvas.restore();
    }
  }

  @override
  bool shouldRepaint(_ConfettiPainter oldDelegate) =>
      oldDelegate.progress != progress ||
      oldDelegate.pieces != pieces ||
      oldDelegate.colors != colors;
}
