// «لوحة المتصدرين» — the ranked board on the paper/ink/brass family: a
// stamped podium for the top three, the rest as rows, and the member's own
// row pinned at the foot of the screen (and marked in place) so they never
// have to hunt for themselves.
//
// The ranking itself is the server's (`public.get_leaderboard`); the three
// criteria re-sort the rows already loaded, exactly as before. Podium
// avatars wear the member's equipped store frame when the payload names
// one, inside the drawn brass ring and rank seal of their place.
import 'package:flutter/material.dart';

import '../data/quizspace_repository.dart';
import '../design/qs_motion.dart';
import '../design/qs_plural.dart';
import '../design/qs_frames.dart';
import '../design/qs_tokens.dart';
import '../design/qs_widgets.dart';
import '../models/profile_models.dart';
import 'public_profile_screen.dart';

enum LeaderboardCriteria { xp, accuracy, solved }

/// One member's figure for [criteria], sanitised: a malformed row
/// must never print a negative XP/solved count or an accuracy past
/// 100% (the model clamps, the view does not trust it blindly).
int leaderboardValue(LeaderboardUser user, LeaderboardCriteria criteria) =>
    switch (criteria) {
      LeaderboardCriteria.xp => user.xp < 0 ? 0 : user.xp,
      LeaderboardCriteria.accuracy => user.accuracy.clamp(0, 100),
      LeaderboardCriteria.solved =>
        user.quizzesSolved < 0 ? 0 : user.quizzesSolved,
    };

/// The unit after a figure, counted the Arabic way for solved
/// quizzes («5 اختبارات», not «5 اختبار»).
String leaderboardValueSuffix(LeaderboardCriteria criteria, int value) =>
    switch (criteria) {
      LeaderboardCriteria.xp => 'XP',
      LeaderboardCriteria.accuracy => '%',
      LeaderboardCriteria.solved => arabicCount(value < 0 ? 0 : value,
          one: 'اختبار', two: 'اختباران', few: 'اختبارات', many: 'اختبار'),
    };

/// The board as it prints: duplicate ids folded to their strongest
/// row (the same member twice took two places and collided on its
/// row key), a deterministic order for exact ties (Dart's sort is
/// not stable, so tied rows shuffled between rebuilds), and
/// competition ranks — members level on the criterion and on XP
/// share a rank instead of one being stamped above the other.
List<({LeaderboardUser user, int rank})> leaderboardRanked(
  List<LeaderboardUser> users,
  LeaderboardCriteria criteria,
) {
  int strength(LeaderboardUser user) =>
      leaderboardValue(user, LeaderboardCriteria.xp);
  final byId = <String, LeaderboardUser>{};
  final anonymous = <LeaderboardUser>[];
  for (final user in users) {
    if (user.userId.isEmpty) {
      anonymous.add(user);
      continue;
    }
    final previous = byId[user.userId];
    if (previous == null ||
        strength(user) > strength(previous) ||
        (strength(user) == strength(previous) &&
            leaderboardValue(user, LeaderboardCriteria.solved) >
                leaderboardValue(previous, LeaderboardCriteria.solved))) {
      byId[user.userId] = user;
    }
  }
  final list = [...byId.values, ...anonymous];
  list.sort((a, b) {
    var order =
        leaderboardValue(b, criteria).compareTo(leaderboardValue(a, criteria));
    if (order != 0) return order;
    order = strength(b).compareTo(strength(a));
    if (order != 0) return order;
    order = leaderboardValue(b, LeaderboardCriteria.solved)
        .compareTo(leaderboardValue(a, LeaderboardCriteria.solved));
    if (order != 0) return order;
    order = leaderboardValue(b, LeaderboardCriteria.accuracy)
        .compareTo(leaderboardValue(a, LeaderboardCriteria.accuracy));
    if (order != 0) return order;
    order = a.name.trim().compareTo(b.name.trim());
    if (order != 0) return order;
    return a.userId.compareTo(b.userId);
  });
  final ranked = <({LeaderboardUser user, int rank})>[];
  for (var i = 0; i < list.length; i++) {
    final tiedWithPrevious = i > 0 &&
        leaderboardValue(list[i], criteria) ==
            leaderboardValue(list[i - 1], criteria) &&
        strength(list[i]) == strength(list[i - 1]);
    ranked.add(
        (user: list[i], rank: tiedWithPrevious ? ranked[i - 1].rank : i + 1));
  }
  return ranked;
}

class LeaderboardScreen extends StatefulWidget {
  const LeaderboardScreen({super.key, required this.repository});

  final QuizSpaceRepository repository;

  @override
  State<LeaderboardScreen> createState() => _LeaderboardScreenState();
}

class _LeaderboardScreenState extends State<LeaderboardScreen> {
  List<LeaderboardUser> _users = const [];
  String _ownUserId = '';
  bool _loading = true;
  String? _error;

  /// A refresh / «عرض المزيد» that failed while the board was on
  /// screen: the rows stay, the member is told why they may be
  /// stale instead of the tap silently doing nothing.
  String? _notice;
  LeaderboardCriteria _criteria = LeaderboardCriteria.xp;
  int _limit = 35;
  bool _hasMore = false;
  bool _loadingMore = false;

  /// Generation guard: a retry or pull-refresh racing an earlier
  /// load (or a «عرض المزيد») must not let the older answer land
  /// last and shrink the board back.
  int _loadGeneration = 0;

  /// A double tap on a row must not stack two profile routes.
  bool _openingProfile = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(LeaderboardScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.repository != widget.repository) {
      // Account switch reusing this State: the previous account's
      // board and own-row marking must not show for the new one,
      // and in-flight reads must not land.
      _loadGeneration++;
      _users = const [];
      _ownUserId = '';
      _error = null;
      _notice = null;
      _limit = 35;
      _hasMore = false;
      _loadingMore = false;
      _loading = true;
      _load();
    }
  }

  Future<void> _openProfile(LeaderboardUser user) async {
    if (user.userId.isEmpty || _openingProfile) return;
    _openingProfile = true;
    try {
      await Navigator.of(context).push(QsRoute(
        builder: (_) => PublicProfileScreen(
            repository: widget.repository, userId: user.userId),
      ));
    } finally {
      _openingProfile = false;
    }
  }

  Future<void> _load() async {
    final generation = ++_loadGeneration;
    if (mounted) {
      setState(() {
        // A refresh keeps the board on screen; only a first load
        // with nothing to show becomes the skeleton. This load
        // also invalidates an in-flight «عرض المزيد», so its flag
        // clears here or the button wedges on «جاري التحميل…».
        _loading = _users.isEmpty;
        _error = null;
        _notice = null;
        _loadingMore = false;
      });
    }
    // The board and who "you" are on it are independent reads, so they
    // travel together. A profile read that fails must not take the
    // board down with it — the rows simply go unmarked, never marked
    // with a previous account's id.
    final ownIdFuture = widget.repository
        .loadOwnProfile()
        .then((profile) => profile.id)
        .catchError((_) => '');
    try {
      final users =
          await widget.repository.loadGlobalLeaderboard(limit: _limit);
      final ownUserId = await ownIdFuture;
      if (!mounted || generation != _loadGeneration) return;
      setState(() {
        _users = users;
        _ownUserId = ownUserId;
        _hasMore = users.length >= _limit && _limit < 200;
        _loading = false;
        _error = null;
        _notice = null;
      });
    } catch (error) {
      if (!mounted || generation != _loadGeneration) return;
      final message = error is MobileSessionException
          ? error.message
          : 'مش قادرين نجيب لوحة المتصدرين دلوقتي. اتأكد من الاتصال وجرّب تاني.';
      setState(() {
        _loading = false;
        if (_users.isEmpty) {
          _error = message;
        } else {
          _notice =
              'التحديث ما كملش، والترتيب اللي شايفه ممكن يكون قديم. $message';
        }
      });
    }
  }

  /// The board is a top-N read with no offset on the server, so «عرض
  /// المزيد» asks for a taller board and replaces the rows — ranks stay
  /// the server's, nothing duplicates.
  Future<void> _loadMore() async {
    if (_loadingMore || _limit >= 200) return;
    final generation = _loadGeneration;
    setState(() => _loadingMore = true);
    try {
      final nextLimit = (_limit + 35).clamp(0, 200);
      final users =
          await widget.repository.loadGlobalLeaderboard(limit: nextLimit);
      if (!mounted || generation != _loadGeneration) return;
      setState(() {
        _limit = nextLimit;
        _users = users;
        _hasMore = users.length >= nextLimit && nextLimit < 200;
        _loadingMore = false;
        _notice = null;
      });
    } catch (error) {
      if (!mounted || generation != _loadGeneration) return;
      setState(() {
        _loadingMore = false;
        _notice = error is MobileSessionException
            ? error.message
            : 'تعذر تحميل باقي الترتيب دلوقتي. اتأكد من الاتصال وجرّب تاني.';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return LeaderboardView(
      users: _users,
      ownUserId: _ownUserId,
      loading: _loading,
      errorMessage: _error,
      noticeMessage: _notice,
      onRetry: _load,
      onRefresh: _load,
      criteria: _criteria,
      onCriteria: (criteria) => setState(() => _criteria = criteria),
      onOpenProfile: _openProfile,
      hasMore: _hasMore,
      loadingMore: _loadingMore,
      onLoadMore: _loadMore,
    );
  }
}

/// Pure view for the capture harness and tests.
class LeaderboardView extends StatelessWidget {
  const LeaderboardView({
    super.key,
    required this.users,
    this.ownUserId = '',
    required this.loading,
    required this.errorMessage,
    this.noticeMessage,
    required this.onRetry,
    this.onRefresh,
    required this.criteria,
    required this.onCriteria,
    this.onOpenProfile,
    this.hasMore = false,
    this.loadingMore = false,
    this.onLoadMore,
  });

  final List<LeaderboardUser> users;

  /// The signed-in member's id, so their row can be marked and pinned.
  /// Empty when unknown — then nothing is marked, nothing is invented.
  final String ownUserId;
  final bool loading;
  final String? errorMessage;

  /// Why the board on screen may be stale (a failed refresh or
  /// «عرض المزيد»), shown above the rows it could not update.
  final String? noticeMessage;
  final VoidCallback onRetry;

  /// Pull-to-refresh; null in captures, which render one fixed state.
  final Future<void> Function()? onRefresh;
  final LeaderboardCriteria criteria;
  final ValueChanged<LeaderboardCriteria> onCriteria;

  /// Row tap opens the member's public profile. Null in captures that
  /// only render the board.
  final ValueChanged<LeaderboardUser>? onOpenProfile;

  /// «عرض المزيد»: a taller board exists / is loading.
  final bool hasMore;
  final bool loadingMore;
  final VoidCallback? onLoadMore;

  static const _criteriaLabels = ['XP', 'الدقة', 'المحلولة'];

  int _valueOf(LeaderboardUser user) => leaderboardValue(user, criteria);

  String _suffixOf(LeaderboardUser user) =>
      leaderboardValueSuffix(criteria, _valueOf(user));

  String get _criteriaName => switch (criteria) {
        LeaderboardCriteria.xp => 'نقاط الخبرة',
        LeaderboardCriteria.accuracy => 'الدقة',
        LeaderboardCriteria.solved => 'الاختبارات المحلولة',
      };

  bool _isOwn(LeaderboardUser user) =>
      ownUserId.isNotEmpty && user.userId == ownUserId;

  @override
  Widget build(BuildContext context) {
    final ranked = leaderboardRanked(users, criteria);
    final podium = ranked.take(3).toList();
    final restCount = ranked.length > 3 ? ranked.length - 3 : 0;
    final ownIndex = ranked.indexWhere((entry) => _isOwn(entry.user));
    // Pinned only when the member is below the podium: on the podium they
    // are already the first thing on the screen.
    final pinned = ownIndex >= 3 ? ranked[ownIndex] : null;

    final showRows = !loading && errorMessage == null && restCount > 0;
    final showFooter = onLoadMore != null &&
        !loading &&
        errorMessage == null &&
        ranked.isNotEmpty;
    // Header (title, criteria, podium) is cheap; the rank rows build
    // lazily near the viewport. The old ListView(children:) built
    // every row on the board — up to ~197, each with a QsRise
    // animation controller and an avatar — on the first frame.
    final header = <Widget>[
      QsRise(
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const QsIconTile(icon: Icons.emoji_events_rounded, size: 44),
            const SizedBox(width: QsSpace.sm),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('لوحة المتصدرين', style: QsType.title(context.qs)),
                  const SizedBox(height: 2),
                  Text(
                    'ترتيب المتعلمين على المنصة. اضغط على أي عضو عشان تشوف ملفه، وصفّك مثبّت تحت.',
                    style: QsType.small(context.qs),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
      const SizedBox(height: QsSpace.md),
      QsSegmentedTabs(
        labels: _criteriaLabels,
        selectedIndex: criteria.index,
        onSelect: (index) => onCriteria(LeaderboardCriteria.values[index]),
      ),
      const SizedBox(height: QsSpace.md),
      if (noticeMessage != null && !loading && errorMessage == null) ...[
        _NoticeCard(message: noticeMessage!),
        const SizedBox(height: QsSpace.md),
      ],
      if (loading)
        const QsCatalogSkeleton(cards: 3, label: 'نجهّز لوحة المتصدرين…')
      else if (errorMessage != null)
        QsErrorState(
            title: 'تعذّر تحميل اللوحة', body: errorMessage!, onRetry: onRetry)
      else if (ranked.isEmpty)
        QsEmptyState(
          icon: Icons.emoji_events_outlined,
          title: 'لسه مفيش متصدرين',
          body: 'أول ما يبدأ الناس يحلوا اختبارات، الترتيب هيظهر هنا.',
          action: QsPrimaryButton(
            label: 'حدّث اللوحة',
            icon: Icons.refresh_rounded,
            expand: false,
            onPressed: onRetry,
          ),
        )
      else ...[
        Semantics(
          label: 'الترتيب حسب $_criteriaName',
          child: ExcludeSemantics(
            child: Text('الترتيب حسب $_criteriaName',
                style: QsType.small(context.qs)
                    .copyWith(fontWeight: FontWeight.w800)),
          ),
        ),
        const SizedBox(height: QsSpace.sm),
        // RTL: the first child sits at the start (right), so second place
        // stands right of the winner and third to the left.
        Row(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            if (podium.length > 1)
              Expanded(
                key: podium[1].user.userId.isEmpty
                    ? null
                    : ValueKey(podium[1].user.userId),
                child: QsRise(
                  index: 2,
                  child: _PodiumCard(
                    user: podium[1].user,
                    rank: podium[1].rank,
                    position: 2,
                    value: _valueOf(podium[1].user),
                    suffix: _suffixOf(podium[1].user),
                    isOwn: _isOwn(podium[1].user),
                    onTap: onOpenProfile == null
                        ? null
                        : () => onOpenProfile!(podium[1].user),
                  ),
                ),
              ),
            if (podium.length > 1) const SizedBox(width: QsSpace.sm),
            Expanded(
              key: podium[0].user.userId.isEmpty
                  ? null
                  : ValueKey(podium[0].user.userId),
              child: QsRise(
                index: 1,
                child: _PodiumCard(
                  user: podium[0].user,
                  rank: podium[0].rank,
                  position: 1,
                  value: _valueOf(podium[0].user),
                  suffix: _suffixOf(podium[0].user),
                  isOwn: _isOwn(podium[0].user),
                  onTap: onOpenProfile == null
                      ? null
                      : () => onOpenProfile!(podium[0].user),
                ),
              ),
            ),
            if (podium.length > 2) const SizedBox(width: QsSpace.sm),
            if (podium.length > 2)
              Expanded(
                key: podium[2].user.userId.isEmpty
                    ? null
                    : ValueKey(podium[2].user.userId),
                child: QsRise(
                  index: 3,
                  child: _PodiumCard(
                    user: podium[2].user,
                    rank: podium[2].rank,
                    position: 3,
                    value: _valueOf(podium[2].user),
                    suffix: _suffixOf(podium[2].user),
                    isOwn: _isOwn(podium[2].user),
                    onTap: onOpenProfile == null
                        ? null
                        : () => onOpenProfile!(podium[2].user),
                  ),
                ),
              ),
          ],
        ),
        if (restCount > 0) const SizedBox(height: QsSpace.md),
      ],
    ];
    final list = ListView.builder(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsetsDirectional.fromSTEB(
          QsSpace.page, QsSpace.lg, QsSpace.page, QsSpace.xl),
      itemCount:
          header.length + (showRows ? restCount : 0) + (showFooter ? 1 : 0),
      itemBuilder: (context, index) {
        if (index < header.length) return header[index];
        final i = index - header.length;
        if (showRows && i < restCount) {
          final entry = ranked[i + 3];
          final user = entry.user;
          return Padding(
            padding: EdgeInsets.only(top: i > 0 ? 6 : 0),
            child: QsRise(
              key: user.userId.isEmpty ? null : ValueKey(user.userId),
              index: 4 + i,
              child: _RankRow(
                user: user,
                rank: entry.rank,
                value: _valueOf(user),
                suffix: _suffixOf(user),
                isOwn: _isOwn(user),
                onTap:
                    onOpenProfile == null ? null : () => onOpenProfile!(user),
              ),
            ),
          );
        }
        return Padding(
          padding: const EdgeInsets.only(top: QsSpace.md),
          child: QsShowMoreButton(
            hasMore: hasMore,
            loading: loadingMore,
            onPressed: onLoadMore,
            label: 'عرض المزيد من المتصدرين',
            endLabel: ranked.isEmpty ? null : 'ده آخر الترتيب',
          ),
        );
      },
    );

    // Kept-alive tab: ranks go stale while the member solves
    // elsewhere, so the board answers pull-to-refresh like its
    // siblings instead of waiting for a fresh shell.
    final refresh = onRefresh;
    final board = refresh == null
        ? list
        : RefreshIndicator(
            onRefresh: refresh,
            color: context.qs.accent,
            backgroundColor: context.qs.paperRaised,
            child: list,
          );
    if (pinned == null || loading || errorMessage != null) return board;
    return Column(
      children: [
        Expanded(child: board),
        _PinnedOwnRow(
          user: pinned.user,
          rank: pinned.rank,
          value: _valueOf(pinned.user),
          suffix: _suffixOf(pinned.user),
          onTap:
              onOpenProfile == null ? null : () => onOpenProfile!(pinned.user),
        ),
      ],
    );
  }
}

/// The stale-board note: what failed, in Arabic, above the rows.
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

/// A name that may mix Arabic, Latin and digits, isolated so its order
/// never flips inside the row, with the handle under it when there is one.
class _NameBlock extends StatelessWidget {
  const _NameBlock({
    required this.user,
    required this.nameColor,
    required this.handleColor,
    this.centered = false,
  });

  final LeaderboardUser user;
  final Color nameColor;
  final Color handleColor;
  final bool centered;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    final name = user.name.trim().isEmpty ? 'متعلم' : user.name.trim();
    final handle = user.customId.trim();
    return Column(
      crossAxisAlignment:
          centered ? CrossAxisAlignment.center : CrossAxisAlignment.start,
      children: [
        QsBidiText(
          name,
          maxLines: centered ? 2 : 1,
          overflow: TextOverflow.ellipsis,
          textAlign: centered ? TextAlign.center : TextAlign.start,
          style: QsType.small(t)
              .copyWith(color: nameColor, fontWeight: FontWeight.w800),
        ),
        if (handle.isNotEmpty) ...[
          const SizedBox(height: 1),
          FittedBox(
            fit: BoxFit.scaleDown,
            child: QsBidiText(
              '@$handle',
              maxLines: 1,
              textAlign: centered ? TextAlign.center : TextAlign.start,
              style: QsType.micro(t).copyWith(color: handleColor),
            ),
          ),
        ],
      ],
    );
  }
}

/// The rolling value with its unit, bidi-safe as one island.
class _Value extends StatelessWidget {
  const _Value({
    required this.value,
    required this.suffix,
    required this.color,
    required this.semanticsLabel,
    this.fontSize = 15,
  });

  final int value;
  final String suffix;
  final Color color;
  final String semanticsLabel;
  final double fontSize;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    return FittedBox(
      fit: BoxFit.scaleDown,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          QsOdometer(
            value: value,
            style: QsType.metric(t).copyWith(color: color, fontSize: fontSize),
            semanticsLabel: semanticsLabel,
          ),
          const SizedBox(width: 3),
          Text(
            suffix,
            style: QsType.micro(t)
                .copyWith(color: color, fontWeight: FontWeight.w800),
          ),
        ],
      ),
    );
  }
}

/// One podium place: stamped card, framed avatar with its rank seal, and a
/// pedestal whose height is the rank. First place is the ink card.
class _PodiumCard extends StatelessWidget {
  const _PodiumCard({
    required this.user,
    required this.rank,
    required this.position,
    required this.value,
    required this.suffix,
    required this.isOwn,
    this.onTap,
  });

  final LeaderboardUser user;

  /// The competition rank printed on the seal (ties share it).
  final int rank;

  /// The podium step this card stands on (1–3), which drives its
  /// height and styling even when [rank] is shared.
  final int position;
  final int value;
  final String suffix;
  final bool isOwn;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    final first = position == 1;
    final nameColor = first ? t.onPrimary : t.ink;
    final handleColor = first ? t.onPrimary : t.inkSoft;
    final pedestalHeight =
        switch (position) { 1 => 46.0, 2 => 34.0, _ => 26.0 };
    final displayName = user.name.trim().isEmpty ? 'متعلم' : user.name.trim();
    final card = Semantics(
      label:
          'المركز $rank: $displayName${isOwn ? '، إنت' : ''}، $value $suffix',
      child: ExcludeSemantics(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: double.infinity,
              padding: EdgeInsetsDirectional.fromSTEB(QsSpace.sm,
                  first ? QsSpace.md : QsSpace.sm, QsSpace.sm, QsSpace.sm),
              decoration: BoxDecoration(
                color: first ? t.primaryFill : t.paperRaised,
                borderRadius: const BorderRadius.vertical(
                    top: Radius.circular(QsRadius.card)),
                border: Border.all(
                  color: isOwn || first ? t.brass : t.lineStrong,
                  width: isOwn ? 2 : (first ? 1.4 : 1),
                ),
                boxShadow: first ? t.hardShadow(dx: 2, dy: 2) : null,
              ),
              child: Column(
                children: [
                  if (first)
                    Icon(Icons.workspace_premium_rounded,
                        color: t.brassBright, size: 26),
                  if (first) const SizedBox(height: 4),
                  _FramedAvatar(user: user, rank: rank, position: position),
                  const SizedBox(height: QsSpace.sm),
                  _NameBlock(
                    user: user,
                    nameColor: nameColor,
                    handleColor: handleColor,
                    centered: true,
                  ),
                  const SizedBox(height: 4),
                  _Value(
                    value: value,
                    suffix: suffix,
                    color: first ? t.onPrimary : t.accent,
                    semanticsLabel: '$value $suffix',
                    fontSize: first ? 18 : 15,
                  ),
                  if (isOwn) ...[
                    const SizedBox(height: 6),
                    const QsPill(
                        label: 'إنت', tone: QsPillTone.brass, filled: true),
                  ],
                ],
              ),
            ),
            Container(
              width: double.infinity,
              height: pedestalHeight,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: first ? t.brass : t.paperDeep,
                borderRadius: const BorderRadius.vertical(
                    bottom: Radius.circular(QsRadius.tile)),
                border: Border.all(color: first ? t.brass : t.lineStrong),
              ),
              child: Text(
                '$rank',
                style: QsType.metric(t).copyWith(
                  fontSize: first ? 22 : 17,
                  color: first ? t.onPrimary : t.inkSoft,
                ),
              ),
            ),
          ],
        ),
      ),
    );
    if (onTap == null) return card;
    return QsPressable(
      borderRadius: QsRadius.card,
      onTap: onTap,
      semanticLabel: 'ملف $displayName العام',
      child: card,
    );
  }
}

/// The avatar inside its rank frame: the member's equipped store frame
/// when named, a brass ring, and a stamped rank seal at the corner.
class _FramedAvatar extends StatelessWidget {
  const _FramedAvatar(
      {required this.user, required this.rank, required this.position});

  final LeaderboardUser user;
  final int rank;
  final int position;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    final first = position == 1;
    final radius = first ? 27.0 : 22.0;
    return Stack(
      clipBehavior: Clip.none,
      children: [
        Container(
          padding: const EdgeInsets.all(3),
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            border: Border.all(
              color: first ? t.brassBright : t.brass,
              width: first ? 2.4 : 1.6,
            ),
          ),
          child: QsAvatar(
            photoUrl: user.photoUrl,
            frameAsset: QsFrames.assetFor(user.activeFrameId),
            name: user.name,
            radius: radius,
            ringColor: first ? t.brassBright : t.brass,
          ),
        ),
        PositionedDirectional(
          end: -5,
          bottom: -5,
          child: Container(
            width: 24,
            height: 24,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: first ? t.brass : t.paperRaised,
              shape: BoxShape.circle,
              border: Border.all(color: t.brass),
              boxShadow: t.hardShadow(dx: 1, dy: 1),
            ),
            child: Text(
              '$rank',
              style: QsType.micro(t).copyWith(
                color: first ? t.onPrimary : t.accent,
                fontWeight: FontWeight.w900,
                fontSize: 12,
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _RankRow extends StatelessWidget {
  const _RankRow({
    required this.user,
    required this.rank,
    required this.value,
    required this.suffix,
    required this.isOwn,
    this.onTap,
  });

  final LeaderboardUser user;
  final int rank;
  final int value;
  final String suffix;
  final bool isOwn;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    final displayName = user.name.trim().isEmpty ? 'متعلم' : user.name.trim();
    final row = Semantics(
      label:
          'المركز $rank: $displayName${isOwn ? '، إنت' : ''}، $value $suffix',
      child: ExcludeSemantics(
        child: Container(
          constraints: const BoxConstraints(minHeight: 56),
          padding: const EdgeInsetsDirectional.fromSTEB(
              QsSpace.md, QsSpace.sm, QsSpace.md, QsSpace.sm),
          decoration: BoxDecoration(
            color: isOwn ? t.paperDeep : t.paperRaised,
            borderRadius: BorderRadius.circular(QsRadius.panel),
            border: Border.all(
              color: isOwn ? t.brass : t.line,
              width: isOwn ? 1.8 : 1,
            ),
            boxShadow: isOwn ? t.hardShadow(dx: 2, dy: 2) : null,
          ),
          child: Row(
            children: [
              SizedBox(
                width: 30,
                child: QsBidiText(
                  '$rank',
                  style: QsType.metric(t).copyWith(
                    fontSize: 16,
                    color: isOwn ? t.accent : t.inkFaint,
                  ),
                ),
              ),
              QsAvatar(
                photoUrl: user.photoUrl,
                frameAsset: QsFrames.assetFor(user.activeFrameId),
                name: user.name,
                radius: 19,
                ringColor: isOwn ? t.brass : t.lineStrong,
              ),
              const SizedBox(width: QsSpace.sm),
              Expanded(
                child: _NameBlock(
                  user: user,
                  nameColor: t.ink,
                  handleColor: t.inkSoft,
                ),
              ),
              if (isOwn) ...[
                const QsPill(
                    label: 'إنت', tone: QsPillTone.brass, filled: true),
                const SizedBox(width: QsSpace.sm),
              ],
              _Value(
                value: value,
                suffix: suffix,
                color: t.accent,
                semanticsLabel: '$value $suffix',
              ),
            ],
          ),
        ),
      ),
    );
    if (onTap == null) return row;
    return QsPressable(
      borderRadius: QsRadius.panel,
      onTap: onTap,
      semanticLabel: 'ملف $displayName العام',
      child: row,
    );
  }
}

/// The member's own row, pinned under the board so it is always in reach
/// however far down the ranking they sit.
class _PinnedOwnRow extends StatelessWidget {
  const _PinnedOwnRow({
    required this.user,
    required this.rank,
    required this.value,
    required this.suffix,
    this.onTap,
  });

  final LeaderboardUser user;
  final int rank;
  final int value;
  final String suffix;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    return Container(
      key: const Key('leaderboard-own-pinned'),
      padding: const EdgeInsetsDirectional.fromSTEB(
          QsSpace.page, QsSpace.sm, QsSpace.page, QsSpace.md),
      decoration: BoxDecoration(
        color: t.paper,
        border: Border(top: BorderSide(color: t.lineStrong)),
      ),
      child: _RankRow(
        user: user,
        rank: rank,
        value: value,
        suffix: suffix,
        isOwn: true,
        onTap: onTap,
      ),
    );
  }
}
