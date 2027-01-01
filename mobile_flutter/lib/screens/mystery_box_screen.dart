// «صندوق الغموض» — one chest a day, a seven-day cycle that pays more the
// longer the streak runs, and the server owns all of it: the app asks for
// the claim and shows what came back. There is no pre-read for today's day
// in the cycle, so before the claim the strip is labelled as the cycle and
// its prizes — never as «يومك النهاردة». The numbers below are the same
// table the database pays from, so the strip is never promising something
// the claim will not give.
//
// The room is the games family's paper sheet; the chest itself stays the
// web's rendered model, sitting on raised paper with a brass glow.
import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../arcade/game_logos.dart';
import '../data/quizspace_repository.dart';
import '../design/qs_chest_frames.dart';
import '../design/qs_game_type.dart';
import '../design/qs_game_widgets.dart';
import '../design/qs_motion.dart';
import '../design/qs_tokens.dart';
import '../models/reward_models.dart';

/// The seven-day cycle, exactly as public.mobile_claim_daily_gift pays it.
const List<int> mysteryBoxPoints = [10, 15, 20, 25, 35, 50, 100];
const List<int> mysteryBoxCoins = [20, 25, 35, 45, 60, 80, 150];

class MysteryBoxScreen extends StatefulWidget {
  const MysteryBoxScreen(
      {super.key,
      required this.repository,
      this.previewDay,
      this.previewClaimed = false});

  final QuizSpaceRepository repository;

  /// Capture only: renders the strip on this day instead of waiting for a claim.
  final int? previewDay;
  final bool previewClaimed;

  @override
  State<MysteryBoxScreen> createState() => _MysteryBoxScreenState();
}

class _MysteryBoxScreenState extends State<MysteryBoxScreen>
    with SingleTickerProviderStateMixin {
  /// The wind-up before the lid moves: the chest gathers itself for a beat
  /// while the server is being asked, then it opens on the answer.
  late final AnimationController _anticipation = AnimationController(
      vsync: this, duration: const Duration(milliseconds: 240));
  bool _started = false;
  DailyGiftResult? _result;
  bool _claiming = false;
  String? _note;

  /// Set when the server pays something the local seven-day table does not
  /// predict. The table below is a copy, so a mismatch is the only warning
  /// anyone gets that the copy has gone stale — it must never stay silent.
  String? _drift;

  @override
  void dispose() {
    _anticipation.dispose();
    super.dispose();
  }

  int get _day {
    if (_result != null && _result!.dayNumber > 0) return _result!.dayNumber;
    if (widget.previewDay != null) return widget.previewDay!;
    return 1;
  }

  /// Whether [_day] is a day the server (or a capture preview) actually
  /// named, as opposed to the pre-claim default. Only a known day may be
  /// marked on the strip or spoken of as the player's day.
  bool get _dayKnown =>
      (_result != null && _result!.dayNumber > 0) || widget.previewDay != null;

  bool get _claimedToday =>
      (_result?.claimed ?? false) || widget.previewClaimed;

  /// The server said today's chest was already opened (elsewhere, or
  /// earlier today): spent, not ready — the button must not offer it
  /// again and the heading must not call it ready.
  bool get _spentToday => _result != null && !_result!.claimed;

  bool get _doneToday => _claimedToday || _spentToday;

  // Void seam: the button never holds the Future (async-safety rule).
  void _onClaimPressed() {
    unawaited(_claim());
  }

  Future<void> _claim() async {
    if (_claiming || _doneToday) return;
    setState(() {
      _claiming = true;
      _note = null;
      _drift = null;
    });
    // Anticipation runs beside the server ask, never instead of it.
    if (!qsReduceMotion(context)) {
      unawaited(_anticipation.forward(from: 0));
    }
    try {
      final result = await widget.repository.claimDailyGift();
      if (!mounted) return;
      setState(() {
        _result = result;
        _note = result.claimed
            ? 'فتحت صندوق النهاردة: ${result.coins} عملة و${result.points} خبرة.'
            : 'صندوق النهاردة اتفتح قبل كده. ارجع بكرة للصندوق اللي بعده.';
        if (result.claimed && result.dayNumber >= 1 && result.dayNumber <= 7) {
          final day = result.dayNumber - 1;
          // Coins may legitimately be higher than the table because a VIP tier
          // adds its bonus on top. Paying less than the table, or a different
          // XP figure, means the copy is wrong.
          if (mysteryBoxPoints[day] != result.points ||
              result.coins < mysteryBoxCoins[day]) {
            _drift = 'أرقام السلسلة في التطبيق مش مطابقة للسيرفر '
                '(السيرفر دفع ${result.coins} عملة و${result.points} خبرة في اليوم ${result.dayNumber}).';
          }
        }
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _note = error is OfflineNetworkException && error.ambiguous
            ? 'الرد اتأخر، وممكن يكون الصندوق اتفتح وجايزته نزلت في رصيدك. راجع رصيدك قبل ما تحاول تاني.'
            : error is MobileSessionException &&
                    error.message.trim().isNotEmpty
                ? error.message
                : 'تعذر فتح الصندوق دلوقتي.';
      });
    } finally {
      if (mounted) setState(() => _claiming = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!_started) {
      return QsGameStartScreen(
        logo: const QsMysteryBoxLogo(size: 96),
        title: 'صندوق الغموض',
        howTo: 'صندوق واحد كل يوم، وكل يوم في سلسلة السبع أيام بيكبر اللي '
            'جواه. الصندوق بيتجدد نص الليل UTC.',
        playPolicy: QsGamePolicy.oneShotGames,
        stats: const [
          QsGameStartStat(
            label: 'الصندوق',
            value: Text('مرة كل يوم'),
          ),
          QsGameStartStat(
            label: 'السلسلة',
            value: Text('7 أيام'),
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
    final day = _day;
    final paid = _result;
    // Server numbers when the server paid; the table's numbers only for a
    // capture preview of a claimed day. Pre-claim there is no honest
    // «جايزة النهاردة» to print, so none is printed.
    final showPrize = (paid != null && paid.claimed) || widget.previewClaimed;
    final points = (paid != null && paid.claimed)
        ? paid.points
        : mysteryBoxPoints[(day - 1).clamp(0, 6)];
    final coins = (paid != null && paid.claimed)
        ? paid.coins
        : mysteryBoxCoins[(day - 1).clamp(0, 6)];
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
                          Text('صندوق الغموض اليومي',
                              style: GameType.heading(t,
                                  size: 20,
                                  color: g.ink,
                                  weight: FontWeight.w800)),
                          Text('صندوق واحد كل يوم، من نص الليل UTC.',
                              style:
                                  GameType.body(t, size: 12.5, color: g.inkSoft)
                                      .copyWith(fontWeight: FontWeight.w600)),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: QsSpace.md),
              QsRise(
                index: 1,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('سلسلة السبع أيام',
                        style: GameType.heading(t,
                            size: 16, color: g.ink, weight: FontWeight.w800)),
                    const SizedBox(height: 2),
                    Text(
                      _doneToday && _dayKnown
                          ? 'يوم $day من سبعة. كمّل كل يوم ووصل لصندوق الـ150 عملة.'
                          : 'دي أيام السلسلة وجوايزها بالعملات. يومك في السلسلة بيبان بعد ما تفتح الصندوق.',
                      style: GameType.body(t, size: 12.5, color: g.inkSoft)
                          .copyWith(fontWeight: FontWeight.w600),
                    ),
                    const SizedBox(height: QsSpace.sm),
                    _CycleStrip(
                        day: day,
                        dayKnown: _dayKnown,
                        claimedToday: _doneToday),
                  ],
                ),
              ),
              const SizedBox(height: QsSpace.md),
              QsRise(
                index: 2,
                child: QsGameCard(
                  padding: const EdgeInsets.symmetric(
                      vertical: QsSpace.md, horizontal: QsSpace.lg),
                  child: Column(
                    children: [
                      // A soft brass light behind the chest so it sits
                      // inside the card rather than on a flat field.
                      SizedBox(
                        height: _doneToday ? 150 : 182,
                        child: Stack(
                          alignment: Alignment.center,
                          children: [
                            DecoratedBox(
                              decoration: BoxDecoration(
                                shape: BoxShape.circle,
                                gradient: RadialGradient(
                                  colors: [
                                    g.marker,
                                    g.marker.withValues(alpha: 0),
                                  ],
                                  stops: const [0.05, 1],
                                ),
                              ),
                              child: const SizedBox(width: 280, height: 280),
                            ),
                            AnimatedBuilder(
                              animation: _anticipation,
                              builder: (context, child) {
                                // Gather, then a small overshoot: squash
                                // down, stretch back past true, settle.
                                final v = _anticipation.value;
                                final squash = v == 0
                                    ? 0.0
                                    : math.sin(v * math.pi * 1.5) *
                                        (1 - v) *
                                        0.06;
                                return Transform.translate(
                                  offset: Offset(0, squash * 60),
                                  child: Transform(
                                    alignment: Alignment.bottomCenter,
                                    transform: Matrix4.diagonal3Values(
                                        1 + squash, 1 - squash, 1),
                                    child: child,
                                  ),
                                );
                              },
                              child: QsChestFrames(
                                  open: _doneToday,
                                  size: _doneToday ? 146 : 176),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: QsSpace.sm),
                      Text(
                        _doneToday
                            ? 'الصندوق اتفتح'
                            : _claiming
                                ? 'الصندوق بيفتح'
                                : 'صندوق النهاردة جاهز',
                        style: GameType.heading(t,
                            size: 19, color: g.ink, weight: FontWeight.w800),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        _doneToday
                            ? 'ارجع بكرة للصندوق اللي بعده في السلسلة.'
                            : 'اللي جواه بيبان بعد الفتح، والسيرفر هو اللي بيحدده.',
                        style: GameType.body(t, size: 12.5, color: g.inkSoft)
                            .copyWith(fontWeight: FontWeight.w600),
                        textAlign: TextAlign.center,
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: QsSpace.md),
              if (showPrize) ...[
                QsRise(
                  index: 3,
                  child: _PrizePanel(
                    coins: coins,
                    points: points,
                    day: _dayKnown ? day : null,
                    streak: (paid != null && paid.claimed && paid.streak > 0)
                        ? paid.streak
                        : null,
                  ),
                ),
                const SizedBox(height: QsSpace.md),
              ],
              QsRise(
                index: 4,
                child: SizedBox(
                  width: double.infinity,
                  child: QsGameButton(
                    label: _doneToday
                        ? 'تعالى بكرة'
                        : _claiming
                            ? 'الصندوق بيفتح'
                            : 'افتح الصندوق',
                    icon: Icon(_doneToday
                        ? Icons.check_rounded
                        : Icons.lock_open_rounded),
                    onPressed:
                        (_doneToday || _claiming) ? null : _onClaimPressed,
                  ),
                ),
              ),
              if (_drift != null) ...[
                const SizedBox(height: QsSpace.sm),
                Text(_drift!,
                    style: GameType.body(t, size: 13, color: g.brick)
                        .copyWith(fontWeight: FontWeight.w700),
                    textAlign: TextAlign.center),
              ],
              if (_note != null) ...[
                const SizedBox(height: QsSpace.sm),
                Text(_note!,
                    style: GameType.body(t, size: 13, color: g.inkSoft)
                        .copyWith(fontWeight: FontWeight.w700),
                    textAlign: TextAlign.center),
              ],
            ],
          ),
          if (_result?.claimed ?? false)
            const Positioned.fill(
              child: QsPaperConfetti(seed: 23),
            ),
        ],
      ),
    );
  }
}

/// The peak-end moment: stamp, and the numbers the server paid rolling up.
/// A capture preview shows the table's numbers for its day instead.
class _PrizePanel extends StatelessWidget {
  const _PrizePanel(
      {required this.coins,
      required this.points,
      required this.day,
      required this.streak});

  final int coins;
  final int points;
  final int? day;
  final int? streak;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    final g = t.game;
    return QsGameCard(
      padding: const EdgeInsets.all(QsSpace.sm),
      child: Column(
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              const QsGameStamp(text: 'صندوق النهاردة'),
              if (day != null) ...[
                const SizedBox(width: QsSpace.md),
                Flexible(
                  child: Text(
                    streak != null ? 'سلسلتك $streak يوم' : 'يوم $day من سبعة',
                    style: GameType.heading(t,
                        size: 16, color: g.ink, weight: FontWeight.w800),
                  ),
                ),
              ],
            ],
          ),
          const SizedBox(height: QsSpace.md),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceAround,
            children: [
              _PrizeNumber(label: 'عملات', value: coins, color: g.brick),
              _PrizeNumber(label: 'خبرة', value: points, color: g.success),
            ],
          ),
          const SizedBox(height: QsSpace.sm),
          Text('الصندوق الجاي بعد نص الليل UTC.',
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

/// The seven-day strip: what each day of the cycle pays, in coins.
///
/// Before a claim no cell is marked as the player's day — the day is the
/// server's to name. Once it has (or in a capture preview), days behind
/// are checked and the claimed day is brass.
class _CycleStrip extends StatelessWidget {
  const _CycleStrip(
      {required this.day, required this.dayKnown, required this.claimedToday});

  final int day;
  final bool dayKnown;
  final bool claimedToday;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    final g = t.game;
    return Row(
      children: [
        for (var index = 0; index < 7; index++) ...[
          if (index > 0) const SizedBox(width: QsSpace.xs),
          Expanded(
            child: QsRise(
              index: index,
              child: Builder(
                builder: (context) {
                  final number = index + 1;
                  final done = dayKnown &&
                      (number < day || (number == day && claimedToday));
                  final current = dayKnown && number == day && !claimedToday;
                  final fill = current
                      ? g.primaryFill
                      : done
                          ? g.paperDeep
                          : g.paperRaised;
                  final ink = current ? g.onPrimary : g.ink;
                  return Semantics(
                    container: true,
                    label: 'يوم $number: ${mysteryBoxCoins[index]} عملة'
                        '${done ? '، اتفتح' : ''}',
                    child: ExcludeSemantics(
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          color: fill,
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(
                              color: current || done ? g.brass : g.lineStrong,
                              width: current ? 1.6 : 1),
                          boxShadow: g.hardShadow(dx: 0, dy: 3),
                        ),
                        child: Padding(
                          padding:
                              const EdgeInsets.symmetric(vertical: QsSpace.sm),
                          child: Column(
                            children: [
                              Text(
                                '$number',
                                style: GameType.number(t, size: 15, color: ink),
                              ),
                              const SizedBox(height: 2),
                              Icon(
                                done
                                    ? Icons.check_circle_rounded
                                    : Icons.toll_rounded,
                                size: 15,
                                color: current
                                    ? g.onPrimary
                                    : done
                                        ? g.success
                                        : g.brass,
                              ),
                              const SizedBox(height: 2),
                              Text(
                                '${mysteryBoxCoins[index]}',
                                style: GameType.number(t,
                                    size: 12,
                                    color: current ? g.onPrimary : g.inkSoft),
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
          ),
        ],
      ],
    );
  }
}
