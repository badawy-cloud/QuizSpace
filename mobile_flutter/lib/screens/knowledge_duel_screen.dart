import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../data/quizspace_repository.dart';
import '../design/qs_motion.dart';
import '../design/qs_tokens.dart';
import '../design/qs_widgets.dart';
import '../models/parity_depth3_models.dart';

/// «تحدي المعرفة»: the web's private 1v1 duel — create a duel, share the
/// 8-character code, a real second member joins, both answer the same 5
/// server-dealt rounds, and the result appears only when both finish.
/// There is no simulated opponent: waiting is shown as waiting.
class KnowledgeDuelScreen extends StatefulWidget {
  const KnowledgeDuelScreen({super.key, required this.repository});

  final QuizSpaceRepository repository;

  @override
  State<KnowledgeDuelScreen> createState() => _KnowledgeDuelScreenState();
}

class _KnowledgeDuelScreenState extends State<KnowledgeDuelScreen> {
  final _codeController = TextEditingController();
  DuelState? _state;
  bool _busy = false;
  bool _answering = false;
  String? _error;
  Timer? _poll;

  @override
  void dispose() {
    _poll?.cancel();
    _codeController.dispose();
    super.dispose();
  }

  void _startPolling(String duelId) {
    _poll?.cancel();
    _poll = Timer.periodic(const Duration(seconds: 3), (_) {
      _refresh(duelId, quiet: true);
    });
  }

  Future<void> _refresh(String duelId, {bool quiet = false}) async {
    try {
      final state = await widget.repository.loadKnowledgeDuelState(duelId);
      if (!mounted) return;
      setState(() {
        _state = state;
        if (!quiet) _error = null;
      });
      if (state.isCompleted || state.isExpired) _poll?.cancel();
    } catch (error) {
      if (!mounted || quiet) return;
      setState(() {
        _error = error is MobileSessionException
            ? error.message
            : 'تعذر تحميل حالة التحدي دلوقتي. حاول مرة أخرى.';
      });
    }
  }

  Future<void> _create() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final created = await widget.repository.createKnowledgeDuel();
      if (!mounted) return;
      await _refresh(created.duelId);
      if (!mounted) return;
      setState(() => _busy = false);
      _startPolling(created.duelId);
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = error is MobileSessionException
            ? error.message
            : 'تعذر إنشاء التحدي دلوقتي. حاول مرة أخرى.';
      });
    }
  }

  Future<void> _join() async {
    final code = _codeController.text.trim().toUpperCase();
    if (_busy) return;
    if (code.length != 8) {
      setState(() => _error = 'كود التحدي ٨ حروف وأرقام. راجعه وجرّب تاني.');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final duelId = await widget.repository.joinKnowledgeDuel(code);
      if (!mounted) return;
      await _refresh(duelId);
      if (!mounted) return;
      setState(() => _busy = false);
      _startPolling(duelId);
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = error is MobileSessionException
            ? error.message
            : 'تعذر دخول التحدي دلوقتي. حاول مرة أخرى.';
      });
    }
  }

  Future<void> _answer(String answer) async {
    final state = _state;
    final round = state?.round;
    if (state == null || round == null || _answering) return;
    setState(() {
      _answering = true;
      _error = null;
    });
    try {
      await widget.repository.answerKnowledgeDuel(
        duelId: state.duelId,
        sequence: round.sequence,
        answer: answer,
      );
      if (!mounted) return;
      await _refresh(state.duelId, quiet: true);
      if (!mounted) return;
      setState(() => _answering = false);
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _answering = false;
        _error = error is MobileSessionException
            ? error.message
            : 'تعذر تسجيل إجابتك دلوقتي. حاول مرة أخرى.';
      });
      await _refresh(state.duelId, quiet: true);
    }
  }

  void _leave() {
    _poll?.cancel();
    setState(() {
      _state = null;
      _error = null;
      _codeController.clear();
    });
  }

  @override
  Widget build(BuildContext context) {
    return KnowledgeDuelView(
      state: _state,
      codeController: _codeController,
      busy: _busy,
      answering: _answering,
      error: _error,
      onCreate: _create,
      onJoin: _join,
      onAnswer: _answer,
      onLeave: _leave,
    );
  }
}

/// Pure view for the capture harness and tests.
class KnowledgeDuelView extends StatelessWidget {
  const KnowledgeDuelView({
    super.key,
    required this.state,
    required this.codeController,
    required this.busy,
    required this.answering,
    required this.error,
    required this.onCreate,
    required this.onJoin,
    required this.onAnswer,
    required this.onLeave,
  });

  final DuelState? state;
  final TextEditingController codeController;
  final bool busy;
  final bool answering;
  final String? error;
  final VoidCallback onCreate;
  final VoidCallback onJoin;
  final ValueChanged<String> onAnswer;
  final VoidCallback onLeave;

  @override
  Widget build(BuildContext context) {
    return QsPaper(
      child: ListView(
        padding: const EdgeInsetsDirectional.fromSTEB(
            QsSpace.page, QsSpace.lg, QsSpace.page, QsSpace.xl),
        children: [
          if (Navigator.of(context).canPop()) const _BackRow(),
          const QsRise(
            child: QsSectionHeader(
              title: 'تحدي المعرفة',
              subtitle:
                  'تحدي خاص بينك وبين صاحبك: ٥ أسئلة، نفس الأسئلة للاتنين، والنتيجة لما تخلصوا أنتوا الاتنين.',
            ),
          ),
          const SizedBox(height: QsSpace.md),
          if (state == null) _lobby(context) else _duel(context, state!),
          if (error != null) ...[
            const SizedBox(height: QsSpace.md),
            _DuelError(message: error!),
          ],
        ],
      ),
    );
  }

  Widget _lobby(BuildContext context) {
    final t = context.qs;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        QsCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  const QsIconTile(icon: Icons.sports_kabaddi_rounded),
                  const SizedBox(width: QsSpace.sm),
                  Expanded(
                    child:
                        Text('ابدأ تحديًا جديدًا', style: QsType.cardTitle(t)),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              Text(
                'هنعملك كود من ٨ حروف تبعته لصاحبك، والتحدي بيبدأ أول ما يدخل. الكود صالح ١٥ دقيقة، وبحد أقصى ٣ تحديات في اليوم.',
                style: QsType.small(t).copyWith(height: 1.6),
              ),
              const SizedBox(height: QsSpace.md),
              QsPrimaryButton(
                label: busy ? 'بنجهّز التحدي…' : 'إنشاء تحدي',
                icon: busy ? null : Icons.bolt_rounded,
                busy: busy,
                onPressed: busy ? null : onCreate,
              ),
            ],
          ),
        ),
        const SizedBox(height: QsSpace.md),
        QsCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  const QsIconTile(icon: Icons.key_rounded),
                  const SizedBox(width: QsSpace.sm),
                  Expanded(
                    child: Text('عندك كود؟ ادخل التحدي',
                        style: QsType.cardTitle(t)),
                  ),
                ],
              ),
              const SizedBox(height: QsSpace.md),
              TextField(
                controller: codeController,
                enabled: !busy,
                textCapitalization: TextCapitalization.characters,
                maxLength: 8,
                textAlign: TextAlign.center,
                style: QsType.cardTitle(t).copyWith(letterSpacing: 4),
                decoration: const InputDecoration(
                  labelText: 'كود التحدي',
                  hintText: 'مثال: AB12CD34',
                  counterText: '',
                  prefixIcon: Icon(Icons.key_rounded),
                ),
              ),
              const SizedBox(height: QsSpace.md),
              QsGhostButton(
                label: 'دخول التحدي',
                icon: Icons.login_rounded,
                onPressed: busy ? null : onJoin,
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _duel(BuildContext context, DuelState duel) {
    final t = context.qs;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (duel.isWaiting) ...[
          QsCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    const QsIconTile(icon: Icons.hourglass_top_rounded),
                    const SizedBox(width: QsSpace.sm),
                    Expanded(
                      child: Text('مستنيين صاحبك يدخل',
                          style: QsType.cardTitle(t)),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                Text(
                  'ابعتله الكود ده. التحدي هيبدأ لوحده أول ما يدخل، والكود صالح ١٥ دقيقة من إنشائه.',
                  style: QsType.small(t).copyWith(height: 1.6),
                ),
                if (duel.inviteCode != null) ...[
                  const SizedBox(height: QsSpace.md),
                  _InviteCode(code: duel.inviteCode!),
                ],
              ],
            ),
          ),
        ] else if (duel.isActive && duel.round != null) ...[
          _RoundCard(
            duel: duel,
            answering: answering,
            onAnswer: onAnswer,
          ),
        ] else if (duel.isActive && duel.iFinished) ...[
          QsCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    const QsIconTile(icon: Icons.flag_rounded),
                    const SizedBox(width: QsSpace.sm),
                    Expanded(
                      child: Text('خلّصت أسئلتك', style: QsType.cardTitle(t)),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                Text(
                  duel.opponentFinished
                      ? 'صاحبك خلّص كمان، بنحسب النتيجة…'
                      : 'مستنيين صاحبك يخلّص أسئلته. النتيجة هتظهر هنا لوحدها، ومحدش بيشوف نتيجة التاني قبل ما الاتنين يخلصوا.',
                  style: QsType.small(t).copyWith(height: 1.6),
                ),
                const SizedBox(height: QsSpace.md),
                QsProgressBar(
                  value: duel.answeredCount,
                  total: duel.questionCount,
                  remainingLabel:
                      'جاوبت ${duel.answeredCount} من ${duel.questionCount}',
                ),
              ],
            ),
          ),
        ] else if (duel.isCompleted) ...[
          _ResultCard(duel: duel),
        ] else if (duel.isExpired) ...[
          const QsEmptyState(
            icon: Icons.timer_off_outlined,
            title: 'التحدي ده وقته خلص',
            body:
                'الكود كان صالح ١٥ دقيقة. اعمل تحديًا جديدًا وابعت كودًا جديدًا لصاحبك.',
          ),
        ],
        const SizedBox(height: QsSpace.md),
        QsGhostButton(
          label: duel.isCompleted || duel.isExpired
              ? 'تحدي جديد'
              : 'سيب التحدي وارجع',
          icon: Icons.refresh_rounded,
          onPressed: onLeave,
        ),
      ],
    );
  }
}

class _InviteCode extends StatelessWidget {
  const _InviteCode({required this.code});

  final String code;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    return Container(
      padding: const EdgeInsets.symmetric(
          horizontal: QsSpace.md, vertical: QsSpace.sm),
      decoration: BoxDecoration(
        color: t.paperDeep,
        borderRadius: BorderRadius.circular(QsRadius.tile),
        border: Border.all(color: t.brass),
      ),
      child: Row(
        children: [
          Expanded(
            child: Text(
              code,
              textAlign: TextAlign.center,
              style: QsType.metric(t).copyWith(letterSpacing: 6),
            ),
          ),
          QsPressable(
            borderRadius: 999,
            semanticLabel: 'انسخ كود التحدي',
            onTap: () async {
              await Clipboard.setData(ClipboardData(text: code));
              if (context.mounted) {
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(content: Text('اتنسخ كود التحدي')),
                );
              }
            },
            child: Container(
              width: 44,
              height: 44,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: t.paperRaised,
                border: Border.all(color: t.lineStrong),
              ),
              child: Icon(Icons.copy_rounded, size: 19, color: t.inkSoft),
            ),
          ),
        ],
      ),
    );
  }
}

class _RoundCard extends StatelessWidget {
  const _RoundCard({
    required this.duel,
    required this.answering,
    required this.onAnswer,
  });

  final DuelState duel;
  final bool answering;
  final ValueChanged<String> onAnswer;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    final round = duel.round!;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                'سؤال ${round.sequence} من ${duel.questionCount}',
                style: QsType.cardTitle(t).copyWith(fontSize: 15),
              ),
            ),
            QsPill(
              label: duel.opponentFinished ? 'صاحبك خلّص' : 'صاحبك لسه بيجاوب',
              icon: Icons.person_rounded,
            ),
          ],
        ),
        const SizedBox(height: QsSpace.sm),
        QsProgressBar(
          value: duel.answeredCount,
          total: duel.questionCount,
          remainingLabel:
              'جاوبت ${duel.answeredCount} من ${duel.questionCount}',
        ),
        const SizedBox(height: QsSpace.md),
        QsCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              QsBidiText(
                round.promptAr,
                style: QsType.body(t).copyWith(fontSize: 17, height: 1.7),
              ),
              const SizedBox(height: QsSpace.md),
              for (var i = 0; i < round.options.length; i++) ...[
                if (i > 0) const SizedBox(height: QsSpace.sm),
                QsPressable(
                  borderRadius: QsRadius.tile,
                  semanticLabel: round.options[i],
                  onTap: answering ? null : () => onAnswer(round.options[i]),
                  child: Container(
                    constraints: const BoxConstraints(minHeight: 52),
                    padding: const EdgeInsets.symmetric(
                        horizontal: QsSpace.md, vertical: QsSpace.sm),
                    decoration: BoxDecoration(
                      color: t.paper,
                      borderRadius: BorderRadius.circular(QsRadius.tile),
                      border: Border.all(color: t.lineStrong),
                    ),
                    child: Row(
                      children: [
                        Expanded(
                          child: QsBidiText(
                            round.options[i],
                            style: QsType.body(t)
                                .copyWith(fontWeight: FontWeight.w800),
                          ),
                        ),
                        if (answering)
                          SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(
                                strokeWidth: 2, color: t.accent),
                          ),
                      ],
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }
}

class _ResultCard extends StatelessWidget {
  const _ResultCard({required this.duel});

  final DuelState duel;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    final (icon, title, body) = switch (duel.outcome) {
      'win' => (
          Icons.emoji_events_rounded,
          'كسبت التحدي',
          'نتيجتك ${duel.myScore ?? 0} من ${duel.questionCount}، وصاحبك ${duel.opponentScore ?? 0}.',
        ),
      'tie' => (
          Icons.handshake_rounded,
          'تعادل',
          'أنتوا الاتنين جبتوا ${duel.myScore ?? 0} من ${duel.questionCount}.',
        ),
      _ => (
          Icons.flag_rounded,
          'صاحبك كسب المرة دي',
          'نتيجتك ${duel.myScore ?? 0} من ${duel.questionCount}، وصاحبك ${duel.opponentScore ?? 0}.',
        ),
    };
    return QsCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Center(
            child: Container(
              width: 64,
              height: 64,
              decoration: BoxDecoration(
                color: t.primaryFill,
                borderRadius: BorderRadius.circular(18),
                border: Border.all(color: t.brass),
                boxShadow: t.hardShadow(),
              ),
              child: Icon(icon, color: t.onPrimary, size: 30),
            ),
          ),
          const SizedBox(height: QsSpace.md),
          Text(title, textAlign: TextAlign.center, style: QsType.title(t)),
          const SizedBox(height: 6),
          Text(body,
              textAlign: TextAlign.center,
              style: QsType.small(t).copyWith(height: 1.6)),
          const SizedBox(height: QsSpace.md),
          Row(
            children: [
              Expanded(
                child: _ScoreTile(
                    label: 'أنت', score: duel.myScore ?? 0, mine: true),
              ),
              const SizedBox(width: QsSpace.sm),
              Expanded(
                child: _ScoreTile(
                    label: 'صاحبك',
                    score: duel.opponentScore ?? 0,
                    mine: false),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _ScoreTile extends StatelessWidget {
  const _ScoreTile({
    required this.label,
    required this.score,
    required this.mine,
  });

  final String label;
  final int score;
  final bool mine;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    return Container(
      padding: const EdgeInsets.all(QsSpace.md),
      decoration: BoxDecoration(
        color: mine ? t.primaryFill : t.paperDeep,
        borderRadius: BorderRadius.circular(QsRadius.tile),
        border: Border.all(color: mine ? t.brass : t.lineStrong),
      ),
      child: Column(
        children: [
          Text(
            '$score',
            style: QsType.metric(t).copyWith(color: mine ? t.onPrimary : t.ink),
          ),
          const SizedBox(height: 2),
          Text(
            label,
            style: QsType.micro(t).copyWith(
              color: mine ? t.onPrimary.withValues(alpha: .85) : t.inkSoft,
              fontWeight: FontWeight.w800,
            ),
          ),
        ],
      ),
    );
  }
}

class _BackRow extends StatelessWidget {
  const _BackRow();

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: QsSpace.md),
      child: Align(
        alignment: AlignmentDirectional.centerStart,
        child: const QsBackButton(),
      ),
    );
  }
}

class _DuelError extends StatelessWidget {
  const _DuelError({required this.message});

  final String message;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    return Container(
      padding: const EdgeInsets.all(QsSpace.md),
      decoration: BoxDecoration(
        color: t.brick.withValues(alpha: t.isDark ? .16 : .10),
        borderRadius: BorderRadius.circular(QsRadius.tile),
        border: Border.all(color: t.brick.withValues(alpha: .45)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(Icons.error_outline_rounded, size: 19, color: t.brick),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              message,
              style: QsType.small(t).copyWith(
                  color: t.brick, fontWeight: FontWeight.w800, height: 1.6),
            ),
          ),
        ],
      ),
    );
  }
}
