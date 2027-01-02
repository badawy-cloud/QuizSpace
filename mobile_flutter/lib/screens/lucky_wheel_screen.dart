// «عجلة الحظ» — one spin ever per account, and the server picks the slice: the app asks
// for the winning index first and only animates to it. Nothing here decides
// a prize or credits one, and there is no pre-read for "already spun",
// so the start screen promises only the once-ever rule itself.
//
// The room is the games family's paper sheet: brass-rimmed paper wheel, ink
// dividers, a brick pointer. Slice colours are roles in `context.qsGame`,
// never literal hex, so light and dark are the same wheel re-inked.
import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../arcade/game_logos.dart';
import '../data/quizspace_repository.dart';
import '../design/qs_game_type.dart';
import '../design/qs_game_widgets.dart';
import '../design/qs_motion.dart';
import '../design/qs_tokens.dart';
import '../models/reward_models.dart';

/// One slice of the wheel. The label is what the slice says; the payout for
/// the same index is decided by the server. [tone] is only which paper role
/// the slice is printed in (see `_WheelPainter`), cycling every four.
class WheelSlice {
  const WheelSlice({required this.label, required this.tone});
  final String label;
  final int tone;
}

/// Slice order and labels are the server contract: `segmentIndex` from the
/// claim indexes straight into this list. Do not reorder or relabel.
const List<WheelSlice> wheelSlices = [
  WheelSlice(label: '+10 عملات', tone: 0),
  WheelSlice(label: '+25 XP', tone: 1),
  WheelSlice(label: '+50 عملة', tone: 2),
  WheelSlice(label: '+40 XP', tone: 3),
  WheelSlice(label: '+100 XP', tone: 0),
  WheelSlice(label: '+75 عملة', tone: 1),
  WheelSlice(label: '+15 عملة', tone: 2),
  WheelSlice(label: '+60 XP', tone: 3),
];

/// Whether a failed ask may already have spent the one spin: an ambiguous
/// timeout, a transient (5xx/truncated) reply, or any error that is not a
/// judged session refusal — e.g. the reply broke while being read after
/// the server had already paid. Those lock this visit instead of offering
/// a second ask; a plain refusal (offline pre-check, account changed, the
/// server saying no) never spent the spin and stays retryable. Same rule
/// the mystery box already applies.
bool luckyWheelAskIsUncertain(Object error) =>
    (error is OfflineNetworkException && error.ambiguous) ||
    (error is MobileSessionException && error.transient) ||
    error is! MobileSessionException;

class LuckyWheelScreen extends StatefulWidget {
  const LuckyWheelScreen({super.key, this.spin, this.restingIndex = 0});

  /// Asks the server to roll and grant. Null until a claim is wired, and then
  /// the wheel does not spin at all rather than showing a prize it cannot pay.
  final Future<LuckyWheelResult> Function()? spin;

  /// Capture only: the angle the wheel rests at.
  final int restingIndex;

  @override
  State<LuckyWheelScreen> createState() => _LuckyWheelScreenState();
}

class _LuckyWheelScreenState extends State<LuckyWheelScreen>
    with TickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
      vsync: this, duration: const Duration(milliseconds: 4800));

  /// The wind-up dip before the launch: the wheel gathers itself for a beat
  /// while the server is being asked, then the spin proper takes over.
  late final AnimationController _anticipation = AnimationController(
      vsync: this, duration: const Duration(milliseconds: 220));
  late Animation<double> _turn = const AlwaysStoppedAnimation(0);
  bool _started = false;
  int? _landed;
  LuckyWheelResult? _result;
  bool _asking = false;
  String? _note;

  /// The server said the one spin was already taken: spent, not ready —
  /// the button stays off and the card must not call the wheel waiting.
  bool _spent = false;

  /// The ask's answer never arrived (ambiguous timeout / transient 5xx):
  /// the spin may already be recorded and paid, so this visit must not
  /// ask again. Leaving and re-entering is the honest retry — the server
  /// then either spins or says the one spin is spent.
  bool _uncertain = false;

  @override
  void dispose() {
    // The curved animation listens to the controller; release it first.
    if (_turn case final CurvedAnimation curved) curved.dispose();
    _controller.dispose();
    _anticipation.dispose();
    super.dispose();
  }

  bool get _spinning => _controller.isAnimating;

  // Void seam: the button never holds the Future (async-safety rule).
  void _onSpinPressed() {
    unawaited(_spin());
  }

  Future<void> _spin() async {
    final ask = widget.spin;
    if (ask == null ||
        _spinning ||
        _asking ||
        _landed != null ||
        _spent ||
        _uncertain ||
        _result != null) {
      return;
    }
    setState(() {
      _asking = true;
      _note = null;
    });
    // Anticipation runs beside the server ask, never instead of it: the
    // server still rolls first, the dip is only the wheel gathering itself.
    if (!qsReduceMotion(context)) {
      // Leaving mid-dip cancels the ticker; that cancellation is not an
      // error worth reporting.
      unawaited(_anticipation.forward(from: 0).then((_) {}, onError: (_) {}));
    }
    LuckyWheelResult result;
    try {
      result = await ask();
    } catch (error) {
      if (!mounted) return;
      // A truncated/5xx reply is as unknown as an ambiguous timeout:
      // the claim may have landed before the answer was lost.
      final uncertain = luckyWheelAskIsUncertain(error);
      setState(() {
        _asking = false;
        _uncertain = uncertain;
        _note = uncertain
            ? 'الرد اتأخر، وممكن تكون اللفة اتسجلت وجايزتها نزلت في رصيدك. راجع رصيدك، ولو منزلتش اخرج وادخل تاني وحاول.'
            : error is MobileSessionException && error.message.trim().isNotEmpty
                ? error.message
                : 'مقدرناش نلف العجلة دلوقتي. جرّب تاني.';
      });
      return;
    }
    if (!mounted) return;
    setState(() => _asking = false);
    if (result.alreadyClaimed) {
      // Spent is the server's explicit word, whatever `claimed` says:
      // never celebrate a prize this ask did not pay.
      setState(() {
        _spent = true;
        _note = 'العجلة دي اتعملت خلاص، مرة واحدة بس لكل حساب.';
      });
      return;
    }
    if (!result.claimed) {
      // Refused without saying the spin is spent (e.g. unavailable):
      // that is a retryable failure, not a spent wheel.
      setState(() => _note = 'مقدرناش نلف العجلة دلوقتي. جرّب تاني.');
      return;
    }
    final index = result.segmentIndex;
    if (index < 0 || index >= wheelSlices.length) {
      // The claim already paid; a slice index this build does not know
      // must not swallow the prize. Show the server's amounts without
      // pretending the wheel landed on a slice it did not draw.
      setState(() => _result = result);
      return;
    }
    final from = _controller.value;
    final sliceAngle = 2 * math.pi / wheelSlices.length;
    // Turn so the winning slice sits under the pointer, with three full
    // turns so it reads as a spin. The wheel is painted with slice i
    // centred at -90deg + i*sliceAngle and rotated by -turn, so
    // turn = 3 turns + i*sliceAngle centres slice i at the top.
    final target = 2 * math.pi * 3 + index * sliceAngle;
    final tween = Tween<double>(begin: from, end: from + target);
    setState(() => _turn =
        CurvedAnimation(parent: _controller, curve: const Cubic(.16, 1, .3, 1))
            .drive(tween));
    if (qsReduceMotion(context)) {
      // Same landing slice, no 4.8 seconds of travel to watch.
      _controller.value = 1;
    } else {
      try {
        await _controller.forward(from: 0).orCancel;
      } on TickerCanceled {
        // Left mid-spin: the claim already paid server-side and a
        // re-entry will be told the spin is spent. Nothing to land.
        return;
      }
    }
    if (!mounted) return;
    setState(() {
      _landed = index;
      _result = result;
    });
  }

  @override
  Widget build(BuildContext context) {
    if (!_started) {
      return QsGameStartScreen(
        logo: const QsLuckyWheelLogo(size: 96),
        title: 'عجلة الحظ',
        howTo: 'لفة واحدة بس لكل حساب، والسيرفر هو اللي بيحدد الجايزة ويصرفها.',
        playPolicy: QsGamePolicy.oneShotGames,
        stats: const [
          QsGameStartStat(
            label: 'لفاتك',
            value: Text('مرة واحدة'),
          ),
          QsGameStartStat(
            label: 'القاعدة',
            value: Text('مرة واحدة بس'),
          ),
        ],
        onStart: () => setState(() => _started = true),
        extra: const _BackToLobby(),
      );
    }
    return _buildRoom(context);
  }

  Widget _buildRoom(BuildContext context) {
    final t = context.qs;
    final g = t.game;
    final slice =
        wheelSlices[_landed ?? widget.restingIndex % wheelSlices.length];
    final ready = widget.spin != null;
    final result = _result;
    return QsPaper(
      child: Stack(
        children: [
          ListView(
            padding: const EdgeInsetsDirectional.fromSTEB(
                QsSpace.page, QsSpace.lg, QsSpace.page, QsSpace.xl),
            children: [
              QsRise(
                index: 0,
                child: Row(
                  children: [
                    const _BackToLobby(),
                    const SizedBox(width: QsSpace.sm),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text('عجلة الحظ',
                              style: GameType.heading(t,
                                  size: 20,
                                  color: g.ink,
                                  weight: FontWeight.w800)),
                          Text('لفة واحدة بس لكل حساب.',
                              style:
                                  GameType.body(t, size: 12.5, color: g.inkSoft)
                                      .copyWith(fontWeight: FontWeight.w600)),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: QsSpace.lg),
              QsRise(
                index: 1,
                child: Center(
                  child: Semantics(
                    label: result != null && _landed != null
                        ? 'العجلة وقفت على ${slice.label}'
                        : 'عجلة الحظ، لفة واحدة بس',
                    child: ExcludeSemantics(
                      child: SizedBox(
                        width: 292,
                        height: 292,
                        child: Stack(
                          alignment: Alignment.center,
                          children: [
                            // Letterpress offset under the whole wheel.
                            Positioned.fill(
                              child: Padding(
                                padding: const EdgeInsetsDirectional.only(
                                    top: 4, start: 4),
                                child: DecoratedBox(
                                  decoration: BoxDecoration(
                                    shape: BoxShape.circle,
                                    color: g.shadowHard,
                                  ),
                                ),
                              ),
                            ),
                            AnimatedBuilder(
                              animation: Listenable.merge(
                                  [_controller, _anticipation]),
                              builder: (context, _) {
                                // Dip: squash and a counter-turn, settling
                                // back to true before the launch reads.
                                final dip =
                                    math.sin(_anticipation.value * math.pi);
                                return Transform.rotate(
                                  angle: -_turn.value - dip * 0.035,
                                  child: Transform.scale(
                                    scale: 1 - dip * 0.03,
                                    child: CustomPaint(
                                      size: const Size(292, 292),
                                      painter: _WheelPainter(
                                          tokens: g, landed: _landed),
                                    ),
                                  ),
                                );
                              },
                            ),
                            // Hub and pointer.
                            DecoratedBox(
                              decoration: BoxDecoration(
                                color: g.paperRaised,
                                shape: BoxShape.circle,
                                border: Border.all(color: g.brass, width: 3),
                                boxShadow: g.hardShadow(dx: 0, dy: 3),
                              ),
                              child: SizedBox(
                                width: 54,
                                height: 54,
                                child: Icon(Icons.star_rounded,
                                    color: g.brass, size: 26),
                              ),
                            ),
                            Positioned(
                              top: 0,
                              child: CustomPaint(
                                  size: const Size(24, 28),
                                  painter: _PointerPainter(
                                      fill: g.brick, edge: g.ink)),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(height: QsSpace.lg),
              if (result != null)
                QsRise(
                    index: 2,
                    child: _PrizePanel(
                        result: result, slice: _landed != null ? slice : null))
              else
                QsRise(
                  index: 2,
                  child: QsGameCard(
                    padding: const EdgeInsets.symmetric(
                        horizontal: QsSpace.md, vertical: QsSpace.sm),
                    child: Row(
                      children: [
                        Icon(Icons.schedule_rounded, size: 18, color: g.brass),
                        const SizedBox(width: QsSpace.xs),
                        Flexible(
                          child: Text('لفة واحدة بس',
                              style: GameType.label(t, size: 13, color: g.ink)
                                  .copyWith(fontWeight: FontWeight.w700)),
                        ),
                        const SizedBox(width: QsSpace.sm),
                        Flexible(
                          child: Text(
                            _asking || _spinning
                                ? 'العجلة بتلف'
                                : _spent
                                    ? 'اللفة اتعملت خلاص'
                                    : _uncertain
                                        ? 'اللفة مش مؤكدة'
                                        : ready
                                            ? 'العجلة مستنية'
                                            : 'هنفعّلها قريب',
                            textAlign: TextAlign.end,
                            style:
                                GameType.body(t, size: 12.5, color: g.inkSoft)
                                    .copyWith(fontWeight: FontWeight.w600),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              const SizedBox(height: QsSpace.md),
              QsRise(
                index: 3,
                child: SizedBox(
                  width: double.infinity,
                  child: QsGameButton(
                    label: _landed != null || _spent || _result != null
                        ? 'اتعملت خلاص'
                        : _uncertain
                            ? 'راجع رصيدك'
                            : _asking || _spinning
                                ? 'العجلة بتلف'
                                : 'لف العجلة',
                    icon: const Icon(Icons.refresh_rounded),
                    onPressed: (!ready ||
                            _landed != null ||
                            _spent ||
                            _uncertain ||
                            _result != null ||
                            _asking ||
                            _spinning)
                        ? null
                        : _onSpinPressed,
                  ),
                ),
              ),
              if (_note != null) ...[
                const SizedBox(height: QsSpace.sm),
                Text(_note!,
                    style: GameType.body(t, size: 13, color: g.brick)
                        .copyWith(fontWeight: FontWeight.w700),
                    textAlign: TextAlign.center),
              ],
              if (!ready) ...[
                const SizedBox(height: QsSpace.sm),
                Text(
                  'السيرفر هو اللي بيحدد الجايزة ويصرفها، والتطبيق بيلف على السلايس اللي رجعتله.',
                  style: GameType.body(t, size: 12.5, color: g.inkSoft),
                  textAlign: TextAlign.center,
                ),
              ],
            ],
          ),
          if (result != null)
            const Positioned.fill(
              child: QsPaperConfetti(seed: 11),
            ),
        ],
      ),
    );
  }
}

/// The peak-end moment: stamp, the slice it stopped on, and the server's
/// numbers rolling up. Only numbers the claim returned are shown.
class _PrizePanel extends StatelessWidget {
  const _PrizePanel({required this.result, required this.slice});

  final LuckyWheelResult result;

  /// Null when the paid claim named a slice this build does not draw:
  /// the amounts still show, the landing claim does not.
  final WheelSlice? slice;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    final g = t.game;
    return QsGameCard(
      padding: const EdgeInsets.all(QsSpace.md),
      child: Column(
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              const QsGameStamp(text: 'جائزتك'),
              const SizedBox(width: QsSpace.md),
              Flexible(
                child: Text(
                  slice != null ? 'وقفت على ${slice!.label}' : 'جايزتك اتسجلت',
                  style: GameType.heading(t,
                      size: 18, color: g.ink, weight: FontWeight.w800),
                ),
              ),
            ],
          ),
          const SizedBox(height: QsSpace.md),
          if (result.coinsAwarded > 0 ||
              result.pointsAwarded > 0 ||
              result.starsAwarded > 0)
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceAround,
              children: [
                if (result.coinsAwarded > 0)
                  Flexible(
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: _PrizeNumber(
                          label: 'عملات',
                          value: result.coinsAwarded,
                          color: g.brick),
                    ),
                  ),
                if (result.pointsAwarded > 0)
                  Flexible(
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: _PrizeNumber(
                          label: 'خبرة',
                          value: result.pointsAwarded,
                          color: g.success),
                    ),
                  ),
                if (result.starsAwarded > 0)
                  Flexible(
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: _PrizeNumber(
                          label: 'نجوم',
                          value: result.starsAwarded,
                          color: g.brass),
                    ),
                  ),
              ],
            )
          else
            // Claimed, but the answer carried no positive amount to
            // roll up: say where the prize is, invent no number.
            Text('جايزتك اتسجلت في رصيدك.',
                style: GameType.body(t, size: 13, color: g.inkSoft)
                    .copyWith(fontWeight: FontWeight.w700)),
          const SizedBox(height: QsSpace.sm),
          Text('مرة واحدة بس لكل حساب، واتعملت خلاص.',
              style: GameType.body(t, size: 12.5, color: g.inkSoft)
                  .copyWith(fontWeight: FontWeight.w600)),
        ],
      ),
    );
  }
}

/// A server number that rolls up from zero when the panel lands.
class _PrizeNumber extends StatefulWidget {
  const _PrizeNumber(
      {required this.label, required this.value, required this.color});

  final String label;
  final int value;
  final Color color;

  @override
  State<_PrizeNumber> createState() => _PrizeNumberState();
}

class _PrizeNumberState extends State<_PrizeNumber> {
  int _shown = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) setState(() => _shown = widget.value);
    });
  }

  @override
  void didUpdateWidget(_PrizeNumber oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.value != widget.value) _shown = widget.value;
  }

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    final g = t.game;
    return Semantics(
      container: true,
      label: '${widget.label} ${widget.value}',
      child: ExcludeSemantics(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Directionality(
              textDirection: TextDirection.ltr,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text('+',
                      style: GameType.number(t, size: 22, color: widget.color)),
                  QsOdometer(
                    value: _shown,
                    style: GameType.number(t, size: 22, color: widget.color),
                  ),
                ],
              ),
            ),
            Text(widget.label,
                style: GameType.label(t, size: 12, color: g.inkSoft)
                    .copyWith(fontWeight: FontWeight.w700)),
          ],
        ),
      ),
    );
  }
}

class _BackToLobby extends StatelessWidget {
  const _BackToLobby();

  @override
  Widget build(BuildContext context) {
    return QsGameGhostButton(
      label: 'العودة للردهة',
      icon: const Icon(Icons.arrow_forward_rounded),
      onPressed: () => Navigator.maybePop(context),
    );
  }
}

class _WheelPainter extends CustomPainter {
  const _WheelPainter({required this.tokens, required this.landed});

  final QsGameTokens tokens;
  final int? landed;

  /// Paper roles per tone: ink, brass, brick, raised paper — the family's
  /// four inks, repeating around the wheel. Text is the paired on-colour.
  (Color, Color) _sliceColors(int tone) => switch (tone % 4) {
        0 => (tokens.ink, tokens.onInk),
        1 => (tokens.brass, tokens.onBrass),
        2 => (tokens.brick, tokens.onInk),
        _ => (tokens.paperRaised, tokens.ink),
      };

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final radius = size.width / 2;
    final sliceAngle = 2 * math.pi / wheelSlices.length;
    final rect = Rect.fromCircle(center: center, radius: radius);
    for (var index = 0; index < wheelSlices.length; index++) {
      final slice = wheelSlices[index];
      final (fill, ink) = _sliceColors(slice.tone);
      final start = -math.pi / 2 - sliceAngle / 2 + index * sliceAngle;
      canvas.drawArc(rect, start, sliceAngle, true, Paint()..color = fill);
      // Ink divider between slices, printed over the fills.
      final edge = center + Offset(math.cos(start), math.sin(start)) * radius;
      canvas.drawLine(
          center,
          edge,
          Paint()
            ..color = tokens.ink.withValues(alpha: .55)
            ..strokeWidth = 1.6);
      // Label, laid along the slice.
      final labelPainter = TextPainter(
        text: TextSpan(
          text: slice.label,
          style: TextStyle(
              fontFamily: gameBodyFamily,
              fontSize: 12.5,
              fontWeight: FontWeight.w800,
              color: ink),
        ),
        textDirection: TextDirection.rtl,
      )..layout();
      // Sit the label in the middle of its slice, then run the text along the
      // rim. A label whose run would face left gets a half turn, the way a
      // printed wheel does it.
      final labelAngle = start + sliceAngle / 2;
      final flip = math.cos(labelAngle + math.pi / 2) < 0;
      canvas.save();
      canvas.translate(center.dx, center.dy);
      canvas.rotate(labelAngle);
      canvas.translate(radius * .6, 0);
      canvas.rotate(math.pi / 2 + (flip ? math.pi : 0));
      labelPainter.paint(
          canvas, Offset(-labelPainter.width / 2, -labelPainter.height / 2));
      labelPainter.dispose();
      canvas.restore();
    }
    // The landed slice keeps a brass-bright edge so the eye stays on it.
    if (landed != null) {
      final start = -math.pi / 2 - sliceAngle / 2 + landed! * sliceAngle;
      canvas.drawArc(
          Rect.fromCircle(center: center, radius: radius - 5),
          start + 0.012,
          sliceAngle - 0.024,
          false,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = 4
            ..color = tokens.brassBright);
    }
    // Brass rim, then an ink hairline inside it.
    canvas.drawCircle(
        center,
        radius - 2,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 4
          ..color = tokens.brass);
    canvas.drawCircle(
        center,
        radius - 6,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.2
          ..color = tokens.ink.withValues(alpha: .5));
    for (var index = 0; index < wheelSlices.length; index++) {
      final angle = -math.pi / 2 - sliceAngle / 2 + index * sliceAngle;
      final dot =
          center + Offset(math.cos(angle), math.sin(angle)) * (radius - 13);
      canvas.drawCircle(dot, 2.8, Paint()..color = tokens.brassBright);
    }
  }

  @override
  bool shouldRepaint(covariant _WheelPainter oldDelegate) =>
      oldDelegate.tokens != tokens || oldDelegate.landed != landed;
}

class _PointerPainter extends CustomPainter {
  const _PointerPainter({required this.fill, required this.edge});

  final Color fill;
  final Color edge;

  @override
  void paint(Canvas canvas, Size size) {
    final path = Path()
      ..moveTo(size.width / 2, size.height)
      ..lineTo(0, 0)
      ..lineTo(size.width, 0)
      ..close();
    canvas.drawPath(path, Paint()..color = fill);
    canvas.drawPath(
        path,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.6
          ..strokeJoin = StrokeJoin.round
          ..color = edge.withValues(alpha: .65));
  }

  @override
  bool shouldRepaint(covariant _PointerPainter oldDelegate) =>
      oldDelegate.fill != fill || oldDelegate.edge != edge;
}
