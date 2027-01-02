// «الإنجازات» — the member's badge shelf on the paper/ink/brass family.
//
// The badges themselves are the shared ones (lib/widgets/badge_detail_sheet.dart,
// also the profile rail's), so a badge explains itself the same way wherever
// it is tapped: how it was earned, or what still remains. The level ladder
// reads the account's real XP (`profile.xp`) on the web roadmap's own
// thresholds (`lib/models/leveling.dart`, the same table the profile
// level card reads) — this screen used to invent a second total from
// badge rewards plus ten points a solve, and then a flat 500-XP step
// the site never had. One source now, and it matches the site.
import 'package:flutter/material.dart';

import '../data/quizspace_repository.dart';
import '../design/qs_motion.dart';
import '../design/qs_plural.dart';
import '../design/qs_tokens.dart';
import '../design/qs_widgets.dart';
import '../models/leveling.dart';
import '../models/profile_models.dart';
import '../widgets/badge_detail_sheet.dart';

/// Overall accuracy the same way «التحليلات» computes it — total
/// correct over total questions, each attempt clamped — so the two
/// screens never print different numbers under the same label. (The
/// profile model's mean-of-ratios read 50% for 1/1 plus 0/99 where
/// analytics read 1%.) Null when no attempt has questions: that is
/// «لسه», not a zero score.
int? achievementsAccuracy(List<CompletionModel> completions) {
  var correct = 0;
  var questions = 0;
  for (final item in completions) {
    if (item.totalQuestions <= 0) continue;
    questions += item.totalQuestions;
    correct += item.score < 0
        ? 0
        : (item.score > item.totalQuestions ? item.totalQuestions : item.score);
  }
  if (questions == 0) return null;
  return (correct / questions * 100).round().clamp(0, 100);
}

/// Best attempt percent, stopping at 100 — nothing can beat it.
/// Null when no attempt has questions.
int? achievementsBestPercent(List<CompletionModel> completions) {
  int? best;
  for (final item in completions) {
    if (item.totalQuestions <= 0) continue;
    final percent =
        ((item.score / item.totalQuestions) * 100).round().clamp(0, 100);
    if (best == null || percent > best) {
      best = percent;
      if (best == 100) break;
    }
  }
  return best;
}

/// «شارة» counted the Arabic way, for the shelf subtitle — the count
/// comes from the badges themselves, not a hardcoded «خمس».
String achievementsBadgesLabel(int count) {
  final n = count < 0 ? 0 : count;
  return '$n ${arabicCount(n, one: 'شارة', two: 'شارتان', few: 'شارات', many: 'شارة')}';
}

class AchievementsScreen extends StatefulWidget {
  const AchievementsScreen({super.key, required this.repository});

  final QuizSpaceRepository repository;

  @override
  State<AchievementsScreen> createState() => _AchievementsScreenState();
}

class _AchievementsScreenState extends State<AchievementsScreen> {
  ProfileModel? _profile;
  bool _loading = true;
  String? _error;

  /// A refresh that failed while the shelf was on screen: the
  /// badges stay, but the member is told they may be stale instead
  /// of the pull silently doing nothing.
  String? _refreshNotice;

  /// Generation guard: a pull-refresh racing an earlier load must not
  /// let the older answer land last on this kept-alive tab.
  int _loadGeneration = 0;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(AchievementsScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.repository != widget.repository) {
      // Account switch reusing this State: the previous account's
      // shelf must not show for the new account, and an in-flight
      // read must not land on it.
      _loadGeneration++;
      _profile = null;
      _error = null;
      _refreshNotice = null;
      _loading = true;
      _load();
    }
  }

  Future<void> _load() async {
    final generation = ++_loadGeneration;
    if (mounted) {
      setState(() {
        _loading = _profile == null;
        _error = null;
        _refreshNotice = null;
      });
    }
    try {
      final profile = await widget.repository.loadOwnProfile();
      if (!mounted || generation != _loadGeneration) return;
      setState(() {
        _profile = profile;
        _loading = false;
        _refreshNotice = null;
      });
    } catch (error) {
      if (!mounted || generation != _loadGeneration) return;
      setState(() {
        // A failed refresh keeps the shelf already on screen; the
        // error page is only for a first load with nothing to show.
        final message = error is MobileSessionException
            ? error.message
            : 'مش قادرين نجيب إنجازاتك دلوقتي. اتأكد من الاتصال وجرّب تاني.';
        _error = _profile == null ? message : null;
        _refreshNotice = _profile == null
            ? null
            : 'التحديث ما كملش، والإنجازات اللي شايفها ممكن تكون قديمة. $message';
        _loading = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return AchievementsView(
      profile: _profile,
      loading: _loading,
      errorMessage: _error,
      noticeMessage: _refreshNotice,
      onRetry: _load,
      onRefresh: _load,
    );
  }
}

/// Pure view for the capture harness and tests.
class AchievementsView extends StatelessWidget {
  const AchievementsView({
    super.key,
    required this.profile,
    required this.loading,
    required this.errorMessage,
    this.noticeMessage,
    required this.onRetry,
    this.onRefresh,
  });

  final ProfileModel? profile;
  final bool loading;
  final String? errorMessage;

  /// Why the shelf on screen may be stale (a failed refresh).
  final String? noticeMessage;
  final VoidCallback onRetry;

  /// Pull-to-refresh; null in captures, which render one fixed state.
  final Future<void> Function()? onRefresh;

  static const _padding = EdgeInsetsDirectional.fromSTEB(
      QsSpace.page, QsSpace.lg, QsSpace.page, QsSpace.xl);

  @override
  Widget build(BuildContext context) {
    if (loading) {
      return ListView(
        padding: _padding,
        children: [QsCatalogSkeleton(cards: 3, label: 'نجهّز إنجازاتك…')],
      );
    }
    final me = profile;
    if (errorMessage != null || me == null) {
      return _refreshable(
        context,
        ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: _padding,
          children: [
            QsErrorState(
              title: 'تعذّر تحميل الإنجازات',
              body:
                  errorMessage ?? 'مش قادرين نجيب إنجازاتك دلوقتي. جرّب تاني.',
              onRetry: onRetry,
            ),
          ],
        ),
      );
    }

    final badges = buildProfileBadges(me);
    final unlocked = badges.where((badge) => badge.unlocked).length;
    final xp = me.xp < 0 ? 0 : me.xp;
    // The closest locked badge is the next goal worth naming; a shelf with
    // nothing open still leads somewhere instead of reading as empty.
    final nextBadge = badges
        .where((badge) => !badge.unlocked)
        .fold<QsBadge?>(null, (best, badge) {
      if (best == null) return badge;
      return badge.progressFraction > best.progressFraction ? badge : best;
    });

    return _refreshable(
      context,
      ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: _padding,
        children: [
          if (noticeMessage != null) ...[
            _NoticeCard(message: noticeMessage!),
            const SizedBox(height: QsSpace.md),
          ],
          QsRise(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const QsIconTile(
                    icon: Icons.workspace_premium_rounded, size: 44),
                const SizedBox(width: QsSpace.sm),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('إنجازاتك وشاراتك', style: QsType.title(context.qs)),
                      const SizedBox(height: 2),
                      Text(
                        'اضغط على أي شارة، مفتوحة أو مقفولة، لتعرف إزاي تكسبها وإيه اللي باقي لك.',
                        style: QsType.small(context.qs),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: QsSpace.md),
          QsRise(index: 1, child: _LevelLadder(xp: xp)),
          const SizedBox(height: QsSpace.sm),
          QsRise(
            index: 2,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: _StatTile(
                    icon: Icons.track_changes_rounded,
                    label: 'الدقة الإجمالية',
                    value: achievementsAccuracy(me.completions),
                    suffix: '%',
                  ),
                ),
                const SizedBox(width: QsSpace.sm),
                Expanded(
                  child: _StatTile(
                    icon: Icons.emoji_events_rounded,
                    label: 'أعلى علامة مسجلة',
                    value: achievementsBestPercent(me.completions),
                    suffix: '%',
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: QsSpace.sm),
          QsRise(
            index: 3,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: _StatTile(
                    icon: Icons.workspace_premium_rounded,
                    label: 'شارات مفتوحة',
                    value: unlocked,
                    suffix: 'من ${badges.length}',
                  ),
                ),
                const SizedBox(width: QsSpace.sm),
                Expanded(
                  child: _StatTile(
                    icon: Icons.task_alt_rounded,
                    label: 'اختبارات محلولة',
                    value: me.completions.length,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: QsSpace.md),
          if (nextBadge != null)
            QsRise(index: 4, child: _NextBadgeCard(badge: nextBadge))
          else if (badges.isNotEmpty)
            const QsRise(index: 4, child: _AllBadgesCard()),
          const SizedBox(height: QsSpace.lg),
          QsSectionHeader(
            title: 'الشارات',
            subtitle:
                '${achievementsBadgesLabel(badges.length)}، وكل واحدة تحكي إزاي اتكسبت أو إيه اللي ناقصها.',
          ),
          const SizedBox(height: QsSpace.sm),
          LayoutBuilder(
            builder: (context, constraints) {
              const gap = QsSpace.sm;
              final width = (constraints.maxWidth - gap) / 2;
              return Wrap(
                spacing: gap,
                runSpacing: gap,
                children: [
                  for (var i = 0; i < badges.length; i++)
                    SizedBox(
                      width: width,
                      child: QsRise(
                        index: 5 + i,
                        child: _BadgeCard(badge: badges[i]),
                      ),
                    ),
                ],
              );
            },
          ),
        ],
      ),
    );
  }

  /// Kept-alive tab: badges earned elsewhere show on pull, like the
  /// sibling tabs, instead of waiting for a fresh shell.
  Widget _refreshable(BuildContext context, Widget list) {
    final refresh = onRefresh;
    if (refresh == null) return list;
    final t = context.qs;
    return RefreshIndicator(
      onRefresh: refresh,
      color: t.accent,
      backgroundColor: t.paperRaised,
      child: list,
    );
  }
}

/// The stale-shelf note: what failed, in Arabic, above the badges.
class _NoticeCard extends StatelessWidget {
  const _NoticeCard({required this.message});

  final String message;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    return QsCard(
      padding: const EdgeInsets.all(QsSpace.md),
      child: Row(
        children: [
          Icon(Icons.cloud_off_rounded, size: 20, color: t.brick),
          const SizedBox(width: QsSpace.sm),
          Expanded(child: Text(message, style: QsType.small(t))),
        ],
      ),
    );
  }
}

/// The level ladder: the rung you stand on, the one behind and the one
/// ahead, over a goal-gradient bar that names what remains.
class _LevelLadder extends StatelessWidget {
  const _LevelLadder({required this.xp});

  final int xp;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    final standing = qsLevelStanding(xp);
    final level = standing.level;
    final into = standing.intoLevel;
    final step = standing.levelSpan;
    final remaining = standing.remaining;
    return QsCard(
      padding: const EdgeInsets.all(QsSpace.md),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Container(
                width: 48,
                height: 48,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: t.primaryFill,
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: t.brass),
                  boxShadow: t.hardShadow(dx: 2, dy: 2),
                ),
                child: Text(
                  '$level',
                  style: QsType.metric(t)
                      .copyWith(color: t.onPrimary, fontSize: 21),
                ),
              ),
              const SizedBox(width: QsSpace.md),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('المستوى $level', style: QsType.cardTitle(t)),
                    const SizedBox(height: 2),
                    QsBidiText('$into / $step XP في المستوى ده',
                        style: QsType.micro(t)),
                  ],
                ),
              ),
              QsOdometer(
                value: xp,
                style: QsType.metric(t).copyWith(fontSize: 20),
                semanticsLabel: 'الخبرة $xp',
              ),
              const SizedBox(width: 4),
              Text('XP',
                  style: QsType.micro(t)
                      .copyWith(color: t.accent, fontWeight: FontWeight.w800)),
            ],
          ),
          const SizedBox(height: QsSpace.sm),
          QsProgressBar(
            value: into,
            total: step,
            remainingLabel: standing.isMax
                ? 'وصلت لأعلى مستوى'
                : 'باقي $remaining XP للمستوى ${level + 1}',
          ),
          const SizedBox(height: QsSpace.sm),
          Row(
            children: [
              if (level > 1) ...[
                Expanded(
                    child: _Rung(level: level - 1, state: _RungState.done)),
                const SizedBox(width: QsSpace.sm),
              ],
              Expanded(child: _Rung(level: level, state: _RungState.current)),
              const SizedBox(width: QsSpace.sm),
              if (!standing.isMax)
                Expanded(
                    child: _Rung(level: level + 1, state: _RungState.next)),
            ],
          ),
        ],
      ),
    );
  }
}

enum _RungState { done, current, next }

class _Rung extends StatelessWidget {
  const _Rung({required this.level, required this.state});

  final int level;
  final _RungState state;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    final current = state == _RungState.current;
    final threshold = qsLevelThreshold(level);
    final label = switch (state) {
      _RungState.done => 'عدّيته',
      _RungState.current => 'إنت هنا',
      _RungState.next => 'اللي جاي',
    };
    return Semantics(
      label: 'المستوى $level، $label، يبدأ من $threshold XP',
      child: ExcludeSemantics(
        child: Container(
          constraints: const BoxConstraints(minHeight: 44),
          padding: const EdgeInsets.symmetric(
              horizontal: QsSpace.sm, vertical: QsSpace.sm),
          decoration: BoxDecoration(
            color: current ? t.primaryFill : t.paperDeep,
            borderRadius: BorderRadius.circular(QsRadius.tile),
            border: Border.all(color: current ? t.brass : t.line),
          ),
          child: Column(
            children: [
              Text(
                '$level',
                style: QsType.metric(t).copyWith(
                  fontSize: 17,
                  color: current ? t.onPrimary : t.ink,
                ),
              ),
              Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: QsType.micro(t).copyWith(
                  color: current ? t.onPrimary : t.inkSoft,
                  fontWeight: FontWeight.w800,
                ),
              ),
              QsBidiText(
                '$threshold XP',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: QsType.micro(t).copyWith(
                  color: current ? t.onPrimary : t.inkFaint,
                  fontSize: 10.5,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// One honest number on a stamped tile; the digits roll, never jump.
class _StatTile extends StatelessWidget {
  const _StatTile({
    required this.icon,
    required this.label,
    required this.value,
    this.suffix = '',
  });

  final IconData icon;
  final String label;

  /// Null reads as «لسه» — no attempts yet is not a zero score.
  final int? value;
  final String suffix;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    return QsCard(
      padding: const EdgeInsets.all(QsSpace.md),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          QsIconTile(icon: icon),
          const SizedBox(width: QsSpace.sm),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (value == null)
                  Text('لسه', style: QsType.metric(t))
                else
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Flexible(
                        child: FittedBox(
                          fit: BoxFit.scaleDown,
                          alignment: AlignmentDirectional.centerStart,
                          child: QsOdometer(
                            value: value!,
                            semanticsLabel: '$label $value$suffix',
                          ),
                        ),
                      ),
                      if (suffix.isNotEmpty) ...[
                        const SizedBox(width: 3),
                        Text(suffix,
                            style: QsType.micro(t).copyWith(
                                color: t.accent, fontWeight: FontWeight.w800)),
                      ],
                    ],
                  ),
                const SizedBox(height: 2),
                Text(label,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: QsType.micro(t)),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// The next goal, named, with its one action: open the badge's own sheet.
class _NextBadgeCard extends StatefulWidget {
  const _NextBadgeCard({required this.badge});

  final QsBadge badge;

  @override
  State<_NextBadgeCard> createState() => _NextBadgeCardState();
}

class _NextBadgeCardState extends State<_NextBadgeCard> {
  /// A double tap on this card must not stack two badge sheets.
  bool _sheetOpen = false;

  void _openBadge() {
    if (_sheetOpen) return;
    _sheetOpen = true;
    showBadgeDetailSheet(context, widget.badge)
        .whenComplete(() => _sheetOpen = false);
  }

  @override
  Widget build(BuildContext context) {
    final badge = widget.badge;
    final t = context.qs;
    return QsCard(
      borderColor: t.brass,
      onTap: _openBadge,
      semanticLabel:
          'الشارة الجاية: ${badge.title}. ${badge.progressLabel}. اضغط لتعرف إزاي تكسبها',
      padding: const EdgeInsets.all(QsSpace.md),
      child: Row(
        children: [
          QsIconTile(icon: Icons.flag_rounded, size: 44),
          const SizedBox(width: QsSpace.sm),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('أقرب شارة ليك: ${badge.title}',
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: QsType.small(t)
                        .copyWith(color: t.ink, fontWeight: FontWeight.w800)),
                const SizedBox(height: 2),
                Text(badge.progressLabel,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: QsType.micro(t)),
              ],
            ),
          ),
          const SizedBox(width: QsSpace.sm),
          Icon(Icons.chevron_left_rounded, size: 20, color: t.inkFaint),
        ],
      ),
    );
  }
}

class _AllBadgesCard extends StatelessWidget {
  const _AllBadgesCard();

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    return QsCard(
      borderColor: t.brass,
      padding: const EdgeInsets.all(QsSpace.md),
      child: Row(
        children: [
          QsIconTile(
              icon: Icons.workspace_premium_rounded, size: 44, tone: t.success),
          const SizedBox(width: QsSpace.sm),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('فتحت كل الشارات',
                    style: QsType.small(t)
                        .copyWith(color: t.ink, fontWeight: FontWeight.w800)),
                const SizedBox(height: 2),
                Text('الرف كامل. كمّل حلّ عشان مستواك يفضل يطلع.',
                    style: QsType.micro(t)),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// One badge on the shelf. The whole card is the tap target (well past
/// 44dp) and opens the shared detail sheet, locked or not.
class _BadgeCard extends StatefulWidget {
  const _BadgeCard({required this.badge});

  final QsBadge badge;

  @override
  State<_BadgeCard> createState() => _BadgeCardState();
}

class _BadgeCardState extends State<_BadgeCard> {
  /// A double tap on this card must not stack two badge sheets.
  bool _sheetOpen = false;

  void _openBadge() {
    if (_sheetOpen) return;
    _sheetOpen = true;
    showBadgeDetailSheet(context, widget.badge)
        .whenComplete(() => _sheetOpen = false);
  }

  @override
  Widget build(BuildContext context) {
    final badge = widget.badge;
    final t = context.qs;
    final on = badge.unlocked;
    return QsPressable(
      borderRadius: QsRadius.card,
      onTap: _openBadge,
      semanticLabel:
          'شارة ${badge.title}، ${on ? 'مفتوحة' : 'مقفولة'}. ${badge.progressLabel}. اضغط للتفاصيل',
      child: Container(
        constraints: const BoxConstraints(minHeight: 44),
        padding: const EdgeInsets.all(QsSpace.md),
        decoration: BoxDecoration(
          color: t.paperRaised,
          borderRadius: BorderRadius.circular(QsRadius.card),
          border: Border.all(
            color: on ? t.brass : t.lineStrong,
            width: on ? 1.4 : 1,
          ),
          boxShadow: on ? t.hardShadow(dx: 2, dy: 2) : null,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _BadgeArt(badge: badge),
                const Spacer(),
                Icon(Icons.chevron_left_rounded, size: 20, color: t.inkFaint),
              ],
            ),
            const SizedBox(height: 10),
            Text(
              badge.title,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: QsType.small(t)
                  .copyWith(color: t.ink, fontWeight: FontWeight.w800),
            ),
            const SizedBox(height: 4),
            Text(
              badge.description,
              maxLines: 3,
              overflow: TextOverflow.ellipsis,
              style: QsType.micro(t),
            ),
            const SizedBox(height: QsSpace.sm),
            if (on)
              Row(
                children: [
                  Icon(Icons.check_circle_rounded, size: 15, color: t.success),
                  const SizedBox(width: 4),
                  Text(
                    'مفتوحة',
                    style: QsType.micro(t).copyWith(
                        color: t.success, fontWeight: FontWeight.w800),
                  ),
                  Expanded(
                    child: Align(
                      alignment: AlignmentDirectional.centerEnd,
                      child: QsPill(
                        label: qsIsolate(
                            '+${badge.rewardXp < 0 ? 0 : badge.rewardXp} XP'),
                        tone: QsPillTone.brass,
                        filled: true,
                      ),
                    ),
                  ),
                ],
              )
            else ...[
              QsProgressBar(
                value: badge.progressValue,
                total: badge.progressTotal,
                showLabel: false,
                height: 7,
              ),
              const SizedBox(height: 6),
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Flexible(
                    child: Align(
                      alignment: AlignmentDirectional.centerStart,
                      child: QsPill(
                        label: qsIsolate(
                            '+${badge.rewardXp < 0 ? 0 : badge.rewardXp} XP'),
                        tone: QsPillTone.neutral,
                      ),
                    ),
                  ),
                  const SizedBox(width: QsSpace.sm),
                  Icon(Icons.lock_rounded, size: 14, color: t.inkFaint),
                  const SizedBox(width: 4),
                  Expanded(
                    child: Text(
                      badge.progressLabel,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: QsType.micro(t),
                    ),
                  ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _BadgeArt extends StatelessWidget {
  const _BadgeArt({required this.badge});

  final QsBadge badge;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    final on = badge.unlocked;
    return Container(
      width: 52,
      height: 52,
      padding: const EdgeInsets.all(6),
      decoration: BoxDecoration(
        color: on ? t.paperRaised : t.paperDeep,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: on ? t.brass : t.line),
      ),
      child: Opacity(
        opacity: on ? 1 : .45,
        child: Image.asset(
          badge.artAsset,
          cacheWidth: (48 * MediaQuery.devicePixelRatioOf(context)).ceil(),
          filterQuality: FilterQuality.high,
          errorBuilder: (context, error, stack) => Icon(
            on ? badge.icon : Icons.lock_rounded,
            size: 24,
            color: on ? t.accent : t.inkFaint,
          ),
        ),
      ),
    );
  }
}
