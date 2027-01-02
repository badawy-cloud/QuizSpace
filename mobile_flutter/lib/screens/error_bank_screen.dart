import 'dart:async';

import 'package:flutter/material.dart';

import '../data/quizspace_repository.dart';
import '../design/qs_motion.dart';
import '../design/qs_tokens.dart';
import '../design/qs_widgets.dart';
import '../models/parity_depth_models.dart';
import 'quiz_solve_screen.dart';

/// «بنك الأخطاء والمراجعة الذكية»: the wrong questions the server kept,
/// a retry session over them, and the weakest-topic cards. Retry is local
/// practice against the stored correct answer; answering right resolves
/// the row on the server, the web's behaviour.
class ErrorBankScreen extends StatefulWidget {
  const ErrorBankScreen({super.key, required this.repository});

  final QuizSpaceRepository repository;

  @override
  State<ErrorBankScreen> createState() => _ErrorBankScreenState();
}

class _ErrorBankScreenState extends State<ErrorBankScreen> {
  List<ErrorBankItem> _items = const [];
  SmartReviewData? _smart;
  bool _loading = true;
  String? _error;
  bool _smartFailed = false;

  /// Ids resolved on the server during this screen's life. A refresh
  /// that started before the resolve (or a stale server read after
  /// it) must never resurrect them into the bank.
  final Set<String> _resolvedIds = {};
  final Map<String, Future<bool>> _resolveInFlight = {};
  bool _clearing = false;

  /// The bank itself landed at least once: only before that may a
  /// load failure take the whole screen; afterwards the last known
  /// list (even an empty one) stays under a banner.
  bool _bankLoadedOnce = false;
  bool _sheetOpen = false;
  bool _navBusy = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  int _loadGeneration = 0;

  Future<void> _load() async {
    if (!mounted) return;
    final generation = ++_loadGeneration;
    setState(() {
      // Skeleton only before the bank first lands: an empty-but-known
      // bank refreshing used to flash the full skeleton (and drop
      // its error banner) where a non-empty bank kept its list.
      _loading = !_bankLoadedOnce;
      // Keep a previous refresh banner until a load actually lands;
      // clearing it at the start hid the failure behind a spinner.
      if (!_bankLoadedOnce) _error = null;
    });
    // Smart review rides beside the bank, not behind it: awaiting it
    // here kept pull-to-refresh spinning after the bank had landed
    // whenever the smart call was slow.
    unawaited(_loadSmart(generation));
    try {
      final items = await widget.repository.loadErrorBank();
      if (!mounted || generation != _loadGeneration) return;
      setState(() {
        _items = errorBankVisibleItems(items, _resolvedIds);
        _bankLoadedOnce = true;
        _loading = false;
        _error = null;
      });
    } catch (error) {
      if (!mounted || generation != _loadGeneration) return;
      setState(() {
        _loading = false;
        // With a list already on screen this becomes a banner over
        // it (see build), never a full error hiding the bank.
        _error = error is MobileSessionException
            ? error.message
            : 'تعذر تحميل بنك الأخطاء دلوقتي. حاول مرة أخرى.';
      });
    }
  }

  /// Smart review fails soft beside the bank, never instead of it.
  Future<void> _loadSmart(int generation) async {
    try {
      final smart = await widget.repository.loadSmartReview();
      if (mounted && generation == _loadGeneration) {
        setState(() {
          _smart = smart;
          _smartFailed = false;
        });
      }
    } catch (_) {
      if (mounted && generation == _loadGeneration) {
        setState(() => _smartFailed = true);
      }
    }
  }

  void _note(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..clearSnackBars()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  /// Resolves once per item even under duplicate taps: concurrent
  /// callers share the same in-flight future and its verdict.
  Future<bool> _resolve(ErrorBankItem item) {
    // One canonical id everywhere: a padded copy of a row must share
    // the in-flight/resolved bookkeeping with its unpadded twin.
    final id = item.id.trim();
    if (id.isEmpty) {
      _note('السؤال ده ناقص رقمه، فمش هينفع يخرج من البنك من هنا.');
      return Future.value(false);
    }
    // Already confirmed this screen-life: a late duplicate tap or a
    // sheet retry after success is a success, not a second server
    // call that could answer «not resolved» for a row already gone.
    if (_resolvedIds.contains(id)) return Future.value(true);
    return _resolveInFlight.putIfAbsent(id, () async {
      try {
        final resolved = await widget.repository.resolveErrorBankItem(id);
        if (!mounted) return resolved;
        if (resolved) {
          _resolvedIds.add(id);
          // A refresh still in flight from before the resolve keeps
          // its generation: its snapshot is filtered through
          // _resolvedIds when it lands, so it cannot resurrect this
          // row, and the rest of the refresh is not thrown away.
          setState(() =>
              _items = _items.where((row) => row.id.trim() != id).toList());
          _note('اتعلّم السؤال كاتصلح وخرج من البنك.');
        } else {
          _note('الخادم ما أكدش إن السؤال اتصلح، فلسه في البنك. جرّب تاني.');
        }
        return resolved;
      } catch (error) {
        _note(error is MobileSessionException
            ? error.message
            : 'تعذر تعليم السؤال كاتصلح. حاول مرة أخرى.');
        return false;
      } finally {
        _resolveInFlight.remove(id);
      }
    });
  }

  Future<void> _clearResolved() async {
    if (_clearing) return;
    setState(() => _clearing = true);
    try {
      final rawCleared = await widget.repository.clearResolvedErrorBank();
      final cleared = rawCleared < 0 ? 0 : rawCleared;
      _note(cleared > 0
          ? 'اتمسح $cleared سؤال متصلح من البنك.'
          : 'مفيش أسئلة متصلحة تتمسح دلوقتي.');
      // Rows the server just cleared may still be on screen as
      // stale unresolved copies; resync instead of trusting them.
      // Awaited under the same _clearing guard: a second clear tap
      // during the resync used to run against the pre-clear snapshot
      // and report «مفيش» over rows still being refreshed away.
      if (cleared > 0 && mounted) await _load();
    } catch (error) {
      _note(error is MobileSessionException
          ? error.message
          : 'تعذر مسح الأسئلة المتصلحة. حاول مرة أخرى.');
    } finally {
      if (mounted) {
        setState(() => _clearing = false);
      } else {
        _clearing = false;
      }
    }
  }

  Future<void> _retry(ErrorBankItem item) async {
    if (_sheetOpen) return;
    _sheetOpen = true;
    try {
      await QsSheet.show<void>(
        context,
        builder: (_) => ErrorRetrySheet(
          item: item,
          onResolved: () => unawaited(_resolve(item)),
          onResolveConfirmed: () => _resolve(item),
        ),
      );
    } finally {
      _sheetOpen = false;
    }
  }

  Future<void> _openQuiz(String quizId) async {
    if (_navBusy || quizId.trim().isEmpty) return;
    quizId = quizId.trim();
    _navBusy = true;
    try {
      await Navigator.of(context).push(QsRoute(
        builder: (_) =>
            QuizSolveScreen(repository: widget.repository, quizId: quizId),
      ));
      // Solving can add new mistakes (or fix old ones); the list
      // behind the quiz is stale the moment the member returns.
      if (mounted) unawaited(_load());
    } finally {
      _navBusy = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    return Scaffold(
      backgroundColor: t.paper,
      appBar: AppBar(
        backgroundColor: t.paperRaised,
        // Scales to the bar instead of truncating to «بنك الأخطاء والمراجـ…».
        title: const FittedBox(
          fit: BoxFit.scaleDown,
          alignment: AlignmentDirectional.centerStart,
          child: Text('بنك الأخطاء والمراجعة الذكية'),
        ),
      ),
      body: QsPaper(
        child: _loading
            ? const Padding(
                padding: EdgeInsets.all(QsSpace.page),
                child: QsPageSkeleton(label: 'بنفتح بنك أخطائك…'),
              )
            : _error != null && _items.isEmpty && !_bankLoadedOnce
                ? Padding(
                    padding: const EdgeInsets.all(QsSpace.page),
                    child: QsErrorState(
                      title: 'تعذر فتح بنك الأخطاء',
                      body: _error!,
                      onRetry: _load,
                    ),
                  )
                : ErrorBankView(
                    items: _items,
                    smart: _smart,
                    smartFailed: _smartFailed,
                    onRefresh: _load,
                    onRetry: _retry,
                    onResolve: _resolve,
                    onClearResolved: _clearResolved,
                    onOpenQuiz: _openQuiz,
                    refreshError: _error,
                    clearing: _clearing,
                  ),
      ),
    );
  }
}

/// Pure error-bank view for captures.
class ErrorBankView extends StatelessWidget {
  const ErrorBankView({
    super.key,
    required this.items,
    required this.smart,
    required this.smartFailed,
    required this.onRefresh,
    required this.onRetry,
    required this.onResolve,
    required this.onClearResolved,
    required this.onOpenQuiz,
    this.refreshError,
    this.clearing = false,
  });

  final List<ErrorBankItem> items;
  final SmartReviewData? smart;
  final bool smartFailed;
  final Future<void> Function() onRefresh;
  final ValueChanged<ErrorBankItem> onRetry;
  final ValueChanged<ErrorBankItem> onResolve;
  final VoidCallback onClearResolved;
  final ValueChanged<String> onOpenQuiz;

  /// A failed refresh over an existing list: shown as a banner, the
  /// list itself stays.
  final String? refreshError;

  /// A clear (plus its resync) is in flight: the button says so and
  /// stops taking taps instead of silently swallowing them.
  final bool clearing;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    final smartData = smart;
    return RefreshIndicator(
      onRefresh: onRefresh,
      color: t.accent,
      backgroundColor: t.paperRaised,
      child: ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(
            QsSpace.page, QsSpace.lg, QsSpace.page, QsSpace.xl),
        children: [
          QsRise(
            child: Text('غلطاتك، متجمعة عشان تتصلح',
                style: QsType.hero(t).copyWith(fontSize: 24)),
          ),
          const SizedBox(height: 6),
          QsRise(
            index: 1,
            child: Text(
              'كل سؤال غلطت فيه بيتحفظ هنا. جرّبه تاني، ولو جاوبت صح بيخرج من البنك.',
              style: QsType.small(t).copyWith(height: 1.6),
            ),
          ),
          if (refreshError != null) ...[
            const SizedBox(height: QsSpace.md),
            _RefreshErrorBanner(message: refreshError!),
          ],
          const SizedBox(height: QsSpace.lg),
          if (smartData != null && errorBankSmartHasVisibleData(smartData)) ...[
            if (smartFailed) ...[
              QsRise(
                index: 2,
                child: QsCard(
                  child: Row(
                    children: [
                      Icon(Icons.insights_outlined, size: 19, color: t.accent),
                      const SizedBox(width: QsSpace.sm),
                      Expanded(
                        child: Text(
                          'تعذر تحديث المراجعة الذكية، واللي تحت آخر نسخة وصلت. اسحب للتحديث.',
                          style: QsType.small(t).copyWith(height: 1.6),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: QsSpace.md),
            ],
            QsRise(
              index: 2,
              child: _SmartReviewCard(data: smartData, onOpenQuiz: onOpenQuiz),
            ),
          ] else if (smartFailed)
            QsRise(
              index: 2,
              child: QsCard(
                child: Row(
                  children: [
                    Icon(Icons.insights_outlined, size: 19, color: t.accent),
                    const SizedBox(width: QsSpace.sm),
                    Expanded(
                      child: Text(
                        'تعذر تحميل المراجعة الذكية دلوقتي. بنك الأخطاء شغال عادي، اسحب للتحديث.',
                        style: QsType.small(t).copyWith(height: 1.6),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          const SizedBox(height: QsSpace.lg),
          QsRise(
            index: 3,
            child: Row(
              children: [
                Expanded(
                    child:
                        Text('أسئلة مستنية تتصلح', style: QsType.section(t))),
                QsPill(
                    label: qsIsolate('${items.length}'),
                    tone: QsPillTone.brass,
                    filled: true),
              ],
            ),
          ),
          const SizedBox(height: QsSpace.md),
          if (items.isEmpty)
            QsRise(
              index: 4,
              child: const QsEmptyState(
                icon: Icons.fact_check_outlined,
                title: 'البنك فاضي، وده خبر حلو',
                body:
                    'مفيش أسئلة غلط مستنية. أول ما تغلط في سؤال هيتحفظ هنا عشان ترجعله.',
              ),
            )
          else
            for (var index = 0; index < items.length; index++)
              QsRise(
                index: 4 + index.clamp(0, 4),
                child: Padding(
                  padding: const EdgeInsets.only(bottom: QsSpace.md),
                  child: _ErrorBankCard(
                    item: items[index],
                    onRetry: () => onRetry(items[index]),
                    onResolve: () => onResolve(items[index]),
                    onOpenQuiz:
                        errorBankFirstQuizId([items[index].quizId]) == null
                            ? null
                            : () => onOpenQuiz(
                                errorBankFirstQuizId([items[index].quizId])!),
                  ),
                ),
              ),
          const SizedBox(height: QsSpace.sm),
          QsGhostButton(
            label: clearing ? 'بنمسح الأسئلة المتصلحة…' : 'امسح الأسئلة المتصلحة',
            icon: Icons.cleaning_services_rounded,
            onPressed: clearing ? null : onClearResolved,
          ),
        ],
      ),
    );
  }
}

class _RefreshErrorBanner extends StatelessWidget {
  const _RefreshErrorBanner({required this.message});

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
              'تعذر تحديث بنك الأخطاء، والقائمة اللي شايفها آخر نسخة وصلت. $message',
              style: QsType.small(t).copyWith(
                  color: t.brick, fontWeight: FontWeight.w800, height: 1.6),
            ),
          ),
        ],
      ),
    );
  }
}

class _SmartReviewCard extends StatelessWidget {
  const _SmartReviewCard({required this.data, required this.onOpenQuiz});

  final SmartReviewData data;
  final ValueChanged<String> onOpenQuiz;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    final change = errorBankDisplayAccuracyChange(
      currentCompleted: data.currentCompleted,
      currentAccuracy: data.currentAccuracy,
      previousCompleted: data.previousCompleted,
      previousAccuracy: data.previousAccuracy,
      serverChange: data.accuracyChange,
    );
    final cards = errorBankVisibleSmartCards(data.cards);
    return QsCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              const QsIconTile(icon: Icons.insights_rounded, size: 38),
              const SizedBox(width: QsSpace.sm),
              Expanded(
                child: Text('المراجعة الذكية',
                    style: QsType.section(t).copyWith(fontSize: 18)),
              ),
              QsPill(
                  label: 'آخر ${errorBankSafeWindowDays(data.windowDays)} يوم'),
            ],
          ),
          const SizedBox(height: QsSpace.md),
          Row(
            children: [
              Expanded(
                child: _PeriodStat(
                  label: 'آخر 28 يوم',
                  completed: data.currentCompleted,
                  accuracy: errorBankPeriodAccuracy(
                      data.currentCompleted, data.currentAccuracy),
                ),
              ),
              const SizedBox(width: QsSpace.sm),
              Expanded(
                child: _PeriodStat(
                  label: 'اللي قبلهم',
                  completed: data.previousCompleted,
                  accuracy: errorBankPeriodAccuracy(
                      data.previousCompleted, data.previousAccuracy),
                ),
              ),
            ],
          ),
          if (errorBankShowAccuracyChange(
              data.currentCompleted, data.previousCompleted)) ...[
            const SizedBox(height: QsSpace.sm),
            Text(
              change >= 0
                  ? 'دقتك زادت ${change.toStringAsFixed(1)} نقطة عن الفترة اللي فاتت. كمّل كده.'
                  : 'دقتك نزلت ${change.abs().toStringAsFixed(1)} نقطة. المواضيع اللي تحت دي أولوية المراجعة.',
              style: QsType.small(t).copyWith(
                color: change >= 0 ? t.success : t.brick,
                fontWeight: FontWeight.w800,
                height: 1.6,
              ),
            ),
          ],
          if (cards.isNotEmpty) ...[
            const SizedBox(height: QsSpace.md),
            Text('أضعف مواضيعك دلوقتي',
                style: QsType.small(t).copyWith(fontWeight: FontWeight.w800)),
            const SizedBox(height: QsSpace.sm),
            for (final card in cards)
              Padding(
                padding: const EdgeInsets.only(bottom: QsSpace.sm),
                child: QsPressable(
                  borderRadius: QsRadius.tile,
                  onTap: errorBankFirstQuizId(card.quizIds) == null
                      ? () {}
                      : () => onOpenQuiz(errorBankFirstQuizId(card.quizIds)!),
                  semanticLabel: 'راجع موضوع ${card.topic}',
                  child: Container(
                    padding: const EdgeInsets.all(QsSpace.md),
                    decoration: BoxDecoration(
                      color: t.paperDeep,
                      borderRadius: BorderRadius.circular(QsRadius.tile),
                      border: Border.all(color: t.lineStrong),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Row(
                          children: [
                            Expanded(
                              child: Text(card.topic,
                                  style: QsType.cardTitle(t)
                                      .copyWith(fontSize: 15)),
                            ),
                            QsPill(
                                label: qsIsolate(
                                    '${errorBankSafePercent(card.accuracy).toStringAsFixed(0)}%')),
                          ],
                        ),
                        const SizedBox(height: QsSpace.sm),
                        QsProgressBar(
                          value: errorBankSafePercent(card.accuracy).round(),
                          total: 100,
                          remainingLabel:
                              '${errorBankSafeCount(card.attempts)} محاولة في الموضوع ده',
                        ),
                        if (errorBankFirstQuizId(card.quizIds) != null) ...[
                          const SizedBox(height: 6),
                          Text('اضغط عشان تحل اختبار من الموضوع ده تاني.',
                              style: QsType.micro(t)),
                        ],
                      ],
                    ),
                  ),
                ),
              ),
          ],
        ],
      ),
    );
  }
}

class _PeriodStat extends StatelessWidget {
  const _PeriodStat({
    required this.label,
    required this.completed,
    required this.accuracy,
  });

  final String label;
  final int completed;
  final double accuracy;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    return Container(
      padding: const EdgeInsets.all(QsSpace.md),
      decoration: BoxDecoration(
        color: t.paperDeep,
        borderRadius: BorderRadius.circular(QsRadius.tile),
        border: Border.all(color: t.line),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label, style: QsType.micro(t)),
          const SizedBox(height: 4),
          Text(
            qsIsolate('${errorBankSafePercent(accuracy).toStringAsFixed(0)}%'),
            style: QsType.metric(t).copyWith(fontSize: 22),
          ),
          Text('${errorBankSafeCount(completed)} اختبار مكتمل',
              style: QsType.micro(t)),
        ],
      ),
    );
  }
}

class _ErrorBankCard extends StatelessWidget {
  const _ErrorBankCard({
    required this.item,
    required this.onRetry,
    required this.onResolve,
    required this.onOpenQuiz,
  });

  final ErrorBankItem item;
  final VoidCallback onRetry;
  final VoidCallback onResolve;
  final VoidCallback? onOpenQuiz;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    return QsCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  item.quizTitle.trim().isEmpty ? 'اختبار' : item.quizTitle,
                  style: QsType.micro(t).copyWith(fontWeight: FontWeight.w800),
                ),
              ),
              if (item.mistakeCount > 1)
                QsPill(
                    label:
                        'غلطت فيه ${errorBankSafeCount(item.mistakeCount)} مرات',
                    tone: QsPillTone.brick),
            ],
          ),
          const SizedBox(height: QsSpace.sm),
          Text(
              item.questionText.trim().isEmpty
                  ? 'سؤال من غير نص محفوظ'
                  : item.questionText,
              style: QsType.cardTitle(t).copyWith(fontSize: 15.5, height: 1.6)),
          if (item.userAnswer.trim().isNotEmpty) ...[
            const SizedBox(height: QsSpace.sm),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(Icons.close_rounded, size: 16, color: t.brick),
                const SizedBox(width: 6),
                Expanded(
                  child: Text('إجابتك: ${item.userAnswer}',
                      style: QsType.small(t).copyWith(color: t.brick)),
                ),
              ],
            ),
          ],
          const SizedBox(height: QsSpace.md),
          Row(
            children: [
              Expanded(
                child: QsPrimaryButton(
                  label: 'جرّبه تاني',
                  icon: Icons.replay_rounded,
                  onPressed: onRetry,
                ),
              ),
              const SizedBox(width: QsSpace.sm),
              Expanded(
                child: QsGhostButton(
                  label: 'أنا صلحته',
                  icon: Icons.check_rounded,
                  onPressed: onResolve,
                ),
              ),
            ],
          ),
          if (onOpenQuiz != null) ...[
            const SizedBox(height: QsSpace.sm),
            QsGhostButton(
              label: 'افتح الاختبار كله',
              icon: Icons.menu_book_outlined,
              onPressed: onOpenQuiz,
            ),
          ],
        ],
      ),
    );
  }
}

/// One retry: pick again, verdict at once, resolve on a correct pick.
class ErrorRetrySheet extends StatefulWidget {
  const ErrorRetrySheet({
    super.key,
    required this.item,
    required this.onResolved,
    this.onResolveConfirmed,
  });

  final ErrorBankItem item;
  final VoidCallback onResolved;

  /// When supplied, the sheet announces the question left the bank
  /// only after this confirms the server accepted the resolve; a
  /// refusal keeps it in the bank and offers a retry. Without it the
  /// legacy fire-and-forget [onResolved] runs (capture harnesses).
  final Future<bool> Function()? onResolveConfirmed;

  @override
  State<ErrorRetrySheet> createState() => _ErrorRetrySheetState();
}

class _ErrorRetrySheetState extends State<ErrorRetrySheet> {
  String? _picked;
  bool _resolvedSent = false;
  bool _confirming = false;
  bool? _confirmed;

  Future<void> _confirmResolve() async {
    final confirm = widget.onResolveConfirmed;
    if (confirm == null || _confirming || _confirmed == true) return;
    setState(() => _confirming = true);
    var ok = false;
    try {
      ok = await confirm();
    } catch (_) {
      ok = false;
    }
    if (!mounted) return;
    setState(() {
      _confirming = false;
      _confirmed = ok;
    });
  }

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    final item = widget.item;
    final options = errorBankRetryOptions(item.options, item.correctAnswer);
    final correctAnswer = item.correctAnswer.trim();
    final correct = _picked != null && _picked == correctAnswer;
    return SingleChildScrollView(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('جرّب السؤال تاني', style: QsType.title(t)),
          const SizedBox(height: QsSpace.sm),
          Text(
              item.questionText.trim().isEmpty
                  ? 'سؤال من غير نص محفوظ'
                  : item.questionText,
              style: QsType.cardTitle(t).copyWith(height: 1.7)),
          const SizedBox(height: QsSpace.md),
          if (correctAnswer.isEmpty) ...[
            Text(
              'السؤال ده ناقص إجابته الصحيحة المحفوظة، فمش هينفع يتحل من هنا. افتح الاختبار كله أو علّمه كمتصلح من القائمة.',
              style: QsType.small(t).copyWith(height: 1.6),
            ),
            const SizedBox(height: QsSpace.md),
            QsPrimaryButton(
              label: 'تمام',
              onPressed: () => Navigator.of(context).pop(),
            ),
          ],
          for (final option
              in correctAnswer.isEmpty ? const <String>[] : options)
            Padding(
              padding: const EdgeInsets.only(bottom: QsSpace.sm),
              child: QsPressable(
                borderRadius: QsRadius.tile,
                onTap: _picked == null
                    ? () {
                        setState(() => _picked = option);
                        if (option == correctAnswer && !_resolvedSent) {
                          _resolvedSent = true;
                          if (widget.onResolveConfirmed != null) {
                            unawaited(_confirmResolve());
                          } else {
                            widget.onResolved();
                          }
                        }
                      }
                    : () {},
                semanticLabel: 'اختيار $option',
                child: Container(
                  constraints: const BoxConstraints(minHeight: 48),
                  padding: const EdgeInsets.all(QsSpace.md),
                  decoration: BoxDecoration(
                    color: _picked == option
                        ? (correct
                            ? t.success.withValues(alpha: .16)
                            : t.brick.withValues(alpha: .14))
                        : t.paperDeep,
                    borderRadius: BorderRadius.circular(QsRadius.tile),
                    border: Border.all(
                      color: _picked == option
                          ? (correct ? t.success : t.brick)
                          : t.lineStrong,
                    ),
                  ),
                  child: Row(
                    children: [
                      Expanded(child: Text(option, style: QsType.small(t))),
                      if (_picked == option)
                        Icon(
                          correct
                              ? Icons.check_circle_rounded
                              : Icons.cancel_rounded,
                          size: 19,
                          color: correct ? t.success : t.brick,
                        ),
                    ],
                  ),
                ),
              ),
            ),
          if (_picked != null) ...[
            const SizedBox(height: QsSpace.sm),
            Text(
              !correct
                  ? 'لسه مش هي. الصح: $correctAnswer. هيفضل في البنك لحد ما تجيبه.'
                  : widget.onResolveConfirmed == null || _confirmed == true
                      ? 'صح كده. السؤال خرج من بنك أخطائك.'
                      : _confirming
                          ? 'صح كده. بنأكد خروج السؤال من بنك أخطائك…'
                          : 'صح كده، بس الخادم ما أكدش خروج السؤال من البنك. هيفضل موجود لحد ما التأكيد يوصل.',
              style: QsType.small(t).copyWith(
                color: correct && _confirmed != false ? t.success : t.brick,
                fontWeight: FontWeight.w800,
                height: 1.6,
              ),
            ),
            if (correct &&
                widget.onResolveConfirmed != null &&
                _confirmed == false) ...[
              const SizedBox(height: QsSpace.md),
              QsGhostButton(
                label: 'حاول تأكيد الخروج تاني',
                icon: Icons.refresh_rounded,
                onPressed: _confirming ? null : _confirmResolve,
              ),
            ],
            const SizedBox(height: QsSpace.md),
            QsPrimaryButton(
              label: 'تمام',
              onPressed: () => Navigator.of(context).pop(),
            ),
          ],
        ],
      ),
    );
  }
}

/// Rows the bank may show: unresolved, with a real id, once each,
/// and never one resolved earlier this screen-life (a stale refresh
/// snapshot must not resurrect it).
List<ErrorBankItem> errorBankVisibleItems(
  List<ErrorBankItem> items,
  Set<String> resolvedIds,
) {
  final seen = <String>{};
  final resolved = {for (final id in resolvedIds) id.trim()};
  return [
    for (final item in items)
      if (item.id.trim().isNotEmpty &&
          !item.resolved &&
          !resolved.contains(item.id.trim()) &&
          seen.add(item.id.trim()))
        item,
  ];
}

/// Retry options judged by text, so duplicates collapse to one tile
/// (two identical tiles both lighting up read as two answers), and
/// the stored correct answer is always among them — a payload whose
/// options omit it otherwise makes the question unresolvable here.
List<String> errorBankRetryOptions(
  List<String> options,
  String correctAnswer,
) {
  final seen = <String>{};
  final cleaned = [
    for (final option in options)
      if (option.trim().isNotEmpty && seen.add(option.trim())) option.trim(),
  ];
  final correct = correctAnswer.trim();
  if (correct.isNotEmpty && !cleaned.contains(correct)) {
    cleaned.add(correct);
  }
  return cleaned;
}

/// A percent the UI can print and round: NaN/infinity from a
/// malformed payload read as 0 instead of «NaN%» (or a round() crash).
double errorBankSafePercent(double value) =>
    value.isFinite ? value.clamp(0, 100).toDouble() : 0;

/// Signed accuracy change, same malformed-payload guard.
double errorBankSafeChange(double value) =>
    value.isFinite ? value.clamp(-100, 100).toDouble() : 0;

/// Counts never print negative.
int errorBankSafeCount(int value) => value < 0 ? 0 : value;

/// The smart-review window label stays a plausible day count.
int errorBankSafeWindowDays(int value) =>
    value < 1 ? 60 : (value > 366 ? 366 : value);

/// First usable quiz id on a smart-review card; blank ids in the
/// payload must not open the solver with an empty quiz.
String? errorBankFirstQuizId(List<String> quizIds) {
  for (final id in quizIds) {
    if (id.trim().isNotEmpty) return id.trim();
  }
  return null;
}

/// Weakest-topic cards worth printing: a topic with no attempts has
/// no accuracy to rank (0% over 0 tries read as the weakest topic),
/// and a duplicated topic keeps its fullest row once.
List<SmartReviewCard> errorBankVisibleSmartCards(
  List<SmartReviewCard> cards,
) {
  final byTopic = <String, SmartReviewCard>{};
  for (final card in cards) {
    final topic = card.topic.trim();
    if (topic.isEmpty || card.attempts <= 0) continue;
    final previous = byTopic[topic];
    if (previous == null || card.attempts > previous.attempts) {
      byTopic[topic] = card;
    }
  }
  final visible = byTopic.values.toList()
    // «أضعف مواضيعك» must read weakest first even when the payload
    // arrives unordered; more attempts break an accuracy tie (the
    // better-proven weakness ranks first).
    ..sort((a, b) {
      final byAccuracy = errorBankSafePercent(a.accuracy)
          .compareTo(errorBankSafePercent(b.accuracy));
      return byAccuracy != 0
          ? byAccuracy
          : b.attempts.compareTo(a.attempts);
    });
  return visible;
}

/// A period with nothing completed has no accuracy: printing the
/// payload's percent over «0 اختبار مكتمل» contradicted itself.
double errorBankPeriodAccuracy(int completed, double accuracy) =>
    completed <= 0 ? 0 : errorBankSafePercent(accuracy);

/// The accuracy-change sentence needs both periods real: with no
/// current completions there is no «دقتك نزلت» to report.
bool errorBankShowAccuracyChange(int currentCompleted, int previousCompleted) =>
    currentCompleted > 0 && previousCompleted > 0;

/// The smart-review card earns its place only with something real to
/// print: a payload whose cards are all attempt-less and whose
/// periods completed nothing used to render a card of zeroes.
bool errorBankSmartHasVisibleData(SmartReviewData data) =>
    data.currentCompleted > 0 ||
    data.previousCompleted > 0 ||
    errorBankVisibleSmartCards(data.cards).isNotEmpty;

/// Accuracy change that agrees with the two period percents printed
/// beside it: a payload change contradicting its own periods
/// («زادت 50» over 10% after 90%) must not be the sentence. With a
/// period missing there is nothing to derive from, so the guarded
/// server value stands (the sentence itself stays hidden then).
double errorBankDisplayAccuracyChange({
  required int currentCompleted,
  required double currentAccuracy,
  required int previousCompleted,
  required double previousAccuracy,
  required double serverChange,
}) {
  if (currentCompleted <= 0 || previousCompleted <= 0) {
    return errorBankSafeChange(serverChange);
  }
  final derived = errorBankSafePercent(currentAccuracy) -
      errorBankSafePercent(previousAccuracy);
  return derived.clamp(-100, 100).toDouble();
}
