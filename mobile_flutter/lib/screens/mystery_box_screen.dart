// «صندوق الغموض» — one chest ever per account (owner's ruling; the
// seven-day table below is the server's cycle table the claim pays from),
// and the server owns all of it: the app asks for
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
import '../design/qs_plural.dart';
import '../design/qs_tokens.dart';
import '../models/reward_models.dart';

/// The seven-day cycle, exactly as public.mobile_claim_daily_gift pays it.
const List<int> mysteryBoxPoints = [10, 15, 20, 25, 35, 50, 100];
const List<int> mysteryBoxCoins = [20, 25, 35, 45, 60, 80, 150];

/// Index into the seven-day table for a server/preview [day]. A day the
/// table does not know (0, negative, past the cycle) reads the nearest
/// rung instead of indexing past the list.
int mysteryBoxTableIndex(int day) => (day - 1).clamp(0, 6);

/// The paid line naming only the amounts that actually arrived, each with
/// its correct Arabic count word: a box that paid coins alone never
/// claims «و0 خبرة». Both zero is the caller's separate honest note.
String mysteryBoxPaidNote(int coins, int points) {
  final parts = <String>[
    if (coins > 0) '$coins ${arabicCoins(coins)}',
    if (points > 0) '$points ${arabicXp(points)}',
  ];
  return 'فتحت الصندوق: ${parts.join(' و')}.';
}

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

  /// The ask's answer was lost (ambiguous timeout, a 5xx/truncated reply,
  /// or an error that is not a judged refusal): the claim may already be
  /// recorded and paid, so this visit must not offer the box again.
  /// Leaving and re-entering is the retry — the server then answers
  /// spent or pays, once.
  bool _uncertain = false;

  /// The account this visit's result/lock belongs to. A switch while the
  /// screen is open must neither show nor spend the other account's box.
  String? _seenUid;
  StreamSubscription<dynamic>? _authSub;

  /// Bumped whenever account-bound state is reset, so a claim that lands
  /// after a switch/reset cannot write its result (or clear a newer
  /// claim's busy flag) over the new account's screen.
  int _claimGeneration = 0;

  /// Set when the server pays something the local seven-day table does not
  /// predict. The table below is a copy, so a mismatch is the only warning
  /// anyone gets that the copy has gone stale — it must never stay silent.
  String? _drift;

  @override
  void initState() {
    super.initState();
    _seenUid = widget.repository.currentUser?.uid;
    _watchAccount();
  }

  void _watchAccount() {
    try {
      _authSub = widget.repository.authChanges.listen(
        (user) {
          final uid = user?.uid;
          if (uid == _seenUid) return;
          _seenUid = uid;
          // Nothing account-bound on screen yet: just follow the account.
          if (_result == null && !_uncertain && !_claiming) return;
          _claimGeneration++;
          if (mounted) {
            setState(() {
              _started = false;
              _result = null;
              _claiming = false;
              _uncertain = false;
              _note = null;
              _drift = null;
            });
          }
        },
        onError: (_) {},
      );
    } catch (_) {
      // Firebase not ready yet (cold start, tests): no stream to watch;
      // the claim itself still checks the account when it lands.
      _authSub = null;
    }
  }

  @override
  void didUpdateWidget(MysteryBoxScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.repository, widget.repository)) {
      unawaited(_authSub?.cancel() ?? Future<void>.value());
      _claimGeneration++;
      _seenUid = widget.repository.currentUser?.uid;
      _started = false;
      _result = null;
      _claiming = false;
      _uncertain = false;
      _note = null;
      _drift = null;
      _watchAccount();
    }
  }

  @override
  void dispose() {
    unawaited(_authSub?.cancel() ?? Future<void>.value());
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

  /// The server said the one chest was already opened: spent, not
  /// ready — the button must not offer it
  /// again and the heading must not call it ready.
  bool get _spentToday => _result != null && !_result!.claimed;

  bool get _doneToday => _claimedToday || _spentToday;

  // Void seam: the button never holds the Future (async-safety rule).
  void _onClaimPressed() {
    unawaited(_claim());
  }

  Future<void> _claim() async {
    if (_claiming || _doneToday || _uncertain) return;
    final generation = _claimGeneration;
    final claimUid = widget.repository.currentUser?.uid;
    bool stillMine() =>
        mounted &&
        generation == _claimGeneration &&
        widget.repository.currentUser?.uid == claimUid;
    setState(() {
      _claiming = true;
      _note = null;
      _drift = null;
    });
    // Anticipation runs beside the server ask, never instead of it.
    if (!qsReduceMotion(context)) {
      unawaited(_anticipation.forward(from: 0).then((_) {}, onError: (_) {}));
    }
    try {
      final result = await widget.repository.claimDailyGift();
      if (!stillMine()) return;
      final coins = result.coins < 0 ? 0 : result.coins;
      final points = result.points < 0 ? 0 : result.points;
      setState(() {
        _result = result;
        _note = !result.claimed
            ? 'الصندوق ده اتفتح خلاص، مرة واحدة بس لكل حساب.'
            : coins == 0 && points == 0
                ? 'اتفتح الصندوق، بس ما وصلش مبلغ جايزة في الرد. راجع رصيدك.'
                : mysteryBoxPaidNote(coins, points);
        if (result.claimed && result.dayNumber >= 1 && result.dayNumber <= 7) {
          final day = result.dayNumber - 1;
          // Coins may legitimately be higher than the table because a VIP tier
          // adds its bonus on top. Paying less than the table, or a different
          // XP figure, means the copy is wrong.
          if (mysteryBoxPoints[day] != result.points ||
              result.coins < mysteryBoxCoins[day]) {
            _drift = 'أرقام السلسلة في التطبيق مش مطابقة للسيرفر '
                '(السيرفر دفع $coins ${arabicCoins(coins)} و$points ${arabicXp(points)} في اليوم ${result.dayNumber}).';
          }
        }
      });
    } catch (error) {
      if (!stillMine()) return;
      // A judged refusal (a plain session exception: offline pre-check,
      // sign-in, the server saying no) never spent the box and stays
      // retryable. Anything else — an ambiguous timeout, a transient
      // 5xx/truncated reply, or an unknown error after the ask — may
      // already be recorded and paid, so this visit locks instead of
      // offering a second ask; leaving and re-entering is the retry.
      final uncertain = (error is OfflineNetworkException && error.ambiguous) ||
          (error is MobileSessionException && error.transient) ||
          error is! MobileSessionException;
      final refusal =
          error is MobileSessionException ? error.message.trim() : '';
      setState(() {
        _uncertain = uncertain;
        _note = uncertain
            ? 'الرد اتأخر، وممكن يكون الصندوق اتفتح وجايزته نزلت في رصيدك. راجع رصيدك، ولو منزلتش اخرج وادخل تاني وحاول.'
            : refusal.isNotEmpty
                ? refusal
                : 'تعذر فتح الصندوق دلوقتي.';
      });
    } finally {
      if (stillMine()) setState(() => _claiming = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!_started) {
      return QsGameStartScreen(
        logo: const QsMysteryBoxLogo(size: 96),
        title: 'صندوق الغموض',
        howTo:
            'صندوق واحد بس لكل حساب، والسيرفر هو اللي بيحدد اللي جواه ويصرفه.',
        playPolicy: QsGamePolicy.oneShotGames,
        stats: const [
          QsGameStartStat(
            label: 'الصندوق',
            value: Text('مرة واحدة بس'),
          ),
          QsGameStartStat(
            label: 'القاعدة',
            value: Text('اتعملت خلاص بعد الفتح'),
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
    // A prize is never negative: a malformed amount renders as zero,
    // never as «+-50». A claimed box that paid nothing in the reply
    // gets no prize panel and no celebration — only the honest note.
    final paidCoins = (paid != null && paid.coins > 0) ? paid.coins : 0;
    final paidPoints = (paid != null && paid.points > 0) ? paid.points : 0;
    final showPrize = widget.previewClaimed ||
        (paid != null && paid.claimed && (paidCoins > 0 || paidPoints > 0));
    final points = (paid != null && paid.claimed)
        ? paidPoints
        : mysteryBoxPoints[mysteryBoxTableIndex(day)];
    final coins = (paid != null && paid.claimed)
        ? paidCoins
        : mysteryBoxCoins[mysteryBoxTableIndex(day)];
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
                          Text('صندوق الغموض',
                              style: GameType.heading(t,
                                  size: 20,
                                  color: g.ink,
                                  weight: FontWeight.w800)),
                          Text('صندوق واحد بس لكل حساب.',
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
                                : _uncertain
                                    ? 'الصندوق مش مؤكد'
                                    : 'الصندوق جاهز',
                        style: GameType.heading(t,
                            size: 19, color: g.ink, weight: FontWeight.w800),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        _doneToday
                            ? 'اتعملت خلاص، مرة واحدة بس لكل حساب.'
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
                        ? 'اتعملت خلاص'
                        : _claiming
                            ? 'الصندوق بيفتح'
                            : _uncertain
                                ? 'راجع رصيدك'
                                : 'افتح الصندوق',
                    icon: Icon(_doneToday
                        ? Icons.check_rounded
                        : Icons.lock_open_rounded),
                    onPressed: (_doneToday || _claiming || _uncertain)
                        ? null
                        : _onClaimPressed,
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
          if ((_result?.claimed ?? false) &&
              ((_result!.coins > 0) || (_result!.points > 0)))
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
      {required this.coins, required this.points, required this.day});

  final int coins;
  final int points;
  final int? day;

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
              const QsGameStamp(text: 'صندوقك'),
              if (day != null) ...[
                const SizedBox(width: QsSpace.md),
                Flexible(
                  child: Text(
                    'اتعملت خلاص، مرة واحدة بس',
                    style: GameType.heading(t,
                        size: 16, color: g.ink, weight: FontWeight.w800),
                  ),
                ),
              ],
            ],
          ),
          const SizedBox(height: QsSpace.md),
          // Only amounts that arrived are shown (a coins-only box never
          // prints «+0 خبرة»), and each shrinks to its share of the row
          // instead of overflowing on an absurd server amount.
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceAround,
            children: [
              if (coins > 0)
                Flexible(
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: _PrizeNumber(
                        label: 'عملات', value: coins, color: g.brick),
                  ),
                ),
              if (points > 0)
                Flexible(
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: _PrizeNumber(
                        label: 'خبرة', value: points, color: g.success),
                  ),
                ),
            ],
          ),
          const SizedBox(height: QsSpace.sm),
          Text('مرة واحدة بس لكل حساب.',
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

  int get _safeValue => widget.value < 0 ? 0 : widget.value;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) setState(() => _shown = _safeValue);
    });
  }

  @override
  void didUpdateWidget(_PrizeNumber oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.value != widget.value) _shown = _safeValue;
  }

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    final g = t.game;
    return Semantics(
      container: true,
      label: '${widget.label} $_safeValue',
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
