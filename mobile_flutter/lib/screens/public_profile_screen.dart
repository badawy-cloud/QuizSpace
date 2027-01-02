// A member's public profile: cover, framed avatar, stats, badges,
// their public quizzes, and follow/unfollow with follower lists.
//
// Everything here is the server's composition (public_profile action);
// the screen never invents a count the server hid. A member who hid
// their social stats shows no counts and their lists refuse — the same
// rule the web reads from the location markers. Own profile is a
// different screen and is untouched; landing here on yourself shows
// the public face with no follow button.
import 'package:flutter/material.dart';

import '../data/quizspace_repository.dart';
import '../design/qs_frames.dart';
import '../design/qs_motion.dart';
import '../design/qs_tokens.dart';
import '../design/qs_widgets.dart';
import '../models/community_models.dart';
import '../models/parity_models.dart';
import '../widgets/community_widgets.dart';
import '../widgets/parity_widgets.dart';
import '../widgets/profile_snow_globe.dart';
import 'messages_screen.dart';
import 'quiz_solve_screen.dart';

class PublicProfileScreen extends StatefulWidget {
  const PublicProfileScreen({
    super.key,
    required this.repository,
    required this.userId,
    this.onOpenQuiz,
  });

  final QuizSpaceRepository repository;

  /// Uid or @handle; the server resolves either.
  final String userId;
  final ValueChanged<String>? onOpenQuiz;

  @override
  State<PublicProfileScreen> createState() => _PublicProfileScreenState();
}

class _PublicProfileScreenState extends State<PublicProfileScreen> {
  PublicProfile? _profile;
  bool _loading = true;
  String? _error;
  bool _followBusy = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    if (mounted) {
      setState(() {
        _loading = true;
        _error = null;
      });
    }
    try {
      final profile = await widget.repository.loadPublicProfile(widget.userId);
      if (!mounted) return;
      setState(() => _profile = profile);
    } on MobileSessionException catch (error) {
      if (mounted) setState(() => _error = error.message);
    } catch (_) {
      if (mounted) {
        setState(() => _error = 'تعذر تحميل ملف العضو دلوقتي. جرّب تاني.');
      }
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _toggleFollow() async {
    final profile = _profile;
    if (profile == null || _followBusy || profile.isSelf) return;
    // Optimistic, reverted with an honest message if the server refuses.
    setState(() {
      _followBusy = true;
      _profile = profile.copyWith(
        isFollowing: !profile.isFollowing,
        followersCount: profile.followersCount == null
            ? null
            : profile.followersCount! + (profile.isFollowing ? -1 : 1),
      );
    });
    try {
      final result = await widget.repository.toggleFollow(profile.uid);
      if (!mounted) return;
      setState(() {
        _profile = _profile?.copyWith(
          isFollowing: result.isFollowing,
          followersCount:
              _profile?.followersCount == null ? null : result.followersCount,
        );
      });
    } catch (_) {
      if (!mounted) return;
      setState(() => _profile = profile);
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('تعذر تحديث المتابعة دلوقتي. جرّب تاني.')),
      );
    } finally {
      if (mounted) setState(() => _followBusy = false);
    }
  }

  void _openFollowList({required bool followers}) {
    final profile = _profile;
    if (profile == null) return;
    Navigator.of(context).push(QsRoute(
      builder: (_) => FollowListScreen(
        repository: widget.repository,
        userId: profile.uid,
        followers: followers,
        memberName: profile.name,
      ),
    ));
  }

  void _notice(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
  }

  /// Start (or reopen) a direct conversation with this member.
  void _openMessage() {
    final profile = _profile;
    if (profile == null || profile.isSelf) return;
    Navigator.of(context).push(QsRoute(
      builder: (_) => ConversationScreen(
        repository: widget.repository,
        contact: SocialMember(
          uid: profile.uid,
          name: profile.name.trim().isEmpty
              ? 'عضو QuizSpace'
              : profile.name.trim(),
          photoUrl: profile.photoUrl,
          customId: profile.customId,
          frameId: profile.activeFrameId,
        ),
      ),
    ));
  }

  Future<void> _reportUser() async {
    final profile = _profile;
    if (profile == null || profile.isSelf) return;
    final choice = await showReportSheet(context, title: 'الإبلاغ عن العضو');
    if (choice == null || !mounted) return;
    try {
      await widget.repository.reportContent(
        targetType: 'user',
        targetId: profile.uid,
        reason: choice.reason,
        details: choice.details,
      );
      if (mounted) _notice('وصل بلاغك للإدارة. شكرًا إنك حافظت على المجتمع.');
    } catch (error) {
      if (mounted) {
        _notice(error is MobileSessionException
            ? error.message
            : 'تعذر إرسال البلاغ دلوقتي. جرّب تاني.');
      }
    }
  }

  Future<void> _blockUser() async {
    final profile = _profile;
    if (profile == null || profile.isSelf) return;
    final name = profile.name.trim().isEmpty ? 'العضو' : profile.name.trim();
    final confirmed = await confirmBlockChange(
      context,
      memberName: name,
      blocking: true,
    );
    if (!confirmed || !mounted) return;
    try {
      await widget.repository.setUserBlocked(profile.uid, blocked: true);
      if (!mounted) return;
      _notice('اتحظر $name. تقدر تلغي الحظر من قائمة المحظورين في الرسائل.');
      Navigator.of(context).pop();
    } catch (error) {
      if (mounted) {
        _notice(error is MobileSessionException
            ? error.message
            : 'تعذر حظر العضو دلوقتي. جرّب تاني.');
      }
    }
  }

  void _openQuiz(String quizId) {
    final hook = widget.onOpenQuiz;
    if (hook != null) {
      hook(quizId);
      return;
    }
    Navigator.of(context).push(QsRoute(
      builder: (_) =>
          QuizSolveScreen(repository: widget.repository, quizId: quizId),
    ));
  }

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    return Scaffold(
      backgroundColor: t.paper,
      body: SafeArea(
        child: PublicProfileView(
          profile: _profile,
          loading: _loading,
          errorMessage: _error,
          followBusy: _followBusy,
          onRetry: _load,
          onToggleFollow: _toggleFollow,
          onOpenFollowers: () => _openFollowList(followers: true),
          onOpenFollowing: () => _openFollowList(followers: false),
          onOpenQuiz: _openQuiz,
          onMessage: _openMessage,
          onReport: _reportUser,
          onBlock: _blockUser,
        ),
      ),
    );
  }
}

/// Pure profile view for captures.
class PublicProfileView extends StatelessWidget {
  const PublicProfileView({
    super.key,
    required this.profile,
    required this.loading,
    required this.errorMessage,
    required this.followBusy,
    required this.onRetry,
    required this.onToggleFollow,
    required this.onOpenFollowers,
    required this.onOpenFollowing,
    required this.onOpenQuiz,
    this.onMessage,
    this.onReport,
    this.onBlock,
  });

  final PublicProfile? profile;
  final bool loading;
  final String? errorMessage;
  final bool followBusy;
  final Future<void> Function() onRetry;
  final VoidCallback onToggleFollow;
  final VoidCallback onOpenFollowers;
  final VoidCallback onOpenFollowing;
  final ValueChanged<String> onOpenQuiz;

  /// Direct-message door and the report/block safety doors. Optional so
  /// captures and older callers keep rendering the profile alone.
  final VoidCallback? onMessage;
  final VoidCallback? onReport;
  final VoidCallback? onBlock;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    final current = profile;
    if (loading) {
      return const QsPaper(
        child: Padding(
          padding: EdgeInsets.fromLTRB(
              QsSpace.page, QsSpace.lg, QsSpace.page, QsSpace.xl),
          child: QsCatalogSkeleton(cards: 3, label: 'نفتح ملف العضو…'),
        ),
      );
    }
    if (errorMessage != null || current == null) {
      return QsPaper(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(
              QsSpace.page, QsSpace.lg, QsSpace.page, QsSpace.xl),
          children: [
            const ParityBackButton(),
            const SizedBox(height: QsSpace.md),
            QsErrorState(
              title: 'تعذر فتح الملف',
              body: errorMessage ?? 'ملف العضو ده مش موجود.',
              onRetry: () => onRetry(),
            ),
          ],
        ),
      );
    }
    final name =
        current.name.trim().isEmpty ? 'عضو QuizSpace' : current.name.trim();
    return QsPaper(
      child: RefreshIndicator(
        onRefresh: onRetry,
        color: t.accent,
        backgroundColor: t.paperRaised,
        child: ListView(
          padding: const EdgeInsets.only(bottom: QsSpace.xl),
          children: [
            QsCoverHeader(
              coverUrl: current.coverUrl.isEmpty ? null : current.coverUrl,
              height: 150,
              // Tapping the photo opens its snow globe, same as on the
              // owner's own profile.
              avatar: QsSnowGlobeAvatarTap(
                photoUrl: current.photoUrl,
                frameAsset: QsFrames.assetFor(current.activeFrameId),
                name: name,
                child: QsAvatar(
                  photoUrl: current.photoUrl,
                  frameAsset: QsFrames.assetFor(current.activeFrameId),
                  name: name,
                  radius: 38,
                  ringColor: t.paper,
                ),
              ),
              title: name,
              subtitle: current.customId.trim().isEmpty
                  ? null
                  : '@${current.customId.trim()}',
              trailing: _PlanPill(profile: current),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: QsSpace.page),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const ParityBackButton(),
                  if (current.bio.trim().isNotEmpty) ...[
                    const SizedBox(height: QsSpace.md),
                    Text(current.bio.trim(),
                        style: QsType.body(t).copyWith(height: 1.7)),
                  ],
                  if (current.location.trim().isNotEmpty ||
                      current.createdAt != null) ...[
                    const SizedBox(height: QsSpace.sm),
                    Wrap(
                      spacing: QsSpace.md,
                      runSpacing: 4,
                      children: [
                        if (current.location.trim().isNotEmpty)
                          _MetaLine(
                            icon: Icons.place_outlined,
                            text: current.location.trim(),
                          ),
                        if (current.createdAt != null)
                          _MetaLine(
                            icon: Icons.calendar_month_outlined,
                            text:
                                'عضو من ${parityDateLabel(current.createdAt)}',
                          ),
                      ],
                    ),
                  ],
                  const SizedBox(height: QsSpace.md),
                  if (current.isSelf)
                    const QsPill(
                      label: 'ده ملفك العام زي ما الناس بتشوفه',
                      icon: Icons.visibility_outlined,
                      tone: QsPillTone.ink,
                    )
                  else
                    Row(
                      children: [
                        Expanded(
                          child: current.isFollowing
                              ? QsGhostButton(
                                  label: 'بتتابعه — إلغاء المتابعة',
                                  icon: Icons.person_remove_outlined,
                                  onPressed: followBusy ? null : onToggleFollow,
                                )
                              : QsPrimaryButton(
                                  label: 'تابع العضو',
                                  icon: Icons.person_add_alt_1_rounded,
                                  busy: followBusy,
                                  onPressed: onToggleFollow,
                                ),
                        ),
                        if (onMessage != null) ...[
                          const SizedBox(width: QsSpace.sm),
                          Expanded(
                            child: QsGhostButton(
                              label: 'راسل العضو',
                              icon: Icons.mail_outline_rounded,
                              onPressed: onMessage,
                            ),
                          ),
                        ],
                      ],
                    ),
                  if (!current.isSelf &&
                      (onReport != null || onBlock != null)) ...[
                    const SizedBox(height: QsSpace.sm),
                    Row(
                      children: [
                        if (onReport != null)
                          Expanded(
                            child: QsGhostButton(
                              label: 'الإبلاغ عن العضو',
                              icon: Icons.flag_outlined,
                              height: 46,
                              onPressed: onReport,
                            ),
                          ),
                        if (onReport != null && onBlock != null)
                          const SizedBox(width: QsSpace.sm),
                        if (onBlock != null)
                          Expanded(
                            child: QsGhostButton(
                              label: 'حظر العضو',
                              icon: Icons.block_rounded,
                              height: 46,
                              onPressed: onBlock,
                            ),
                          ),
                      ],
                    ),
                  ],
                  const SizedBox(height: QsSpace.md),
                  _SocialRow(
                    profile: current,
                    onOpenFollowers: onOpenFollowers,
                    onOpenFollowing: onOpenFollowing,
                  ),
                  const SizedBox(height: QsSpace.md),
                  _StatsGrid(profile: current),
                  if (current.badges.isNotEmpty) ...[
                    const SizedBox(height: QsSpace.lg),
                    const QsSectionHeader(title: 'الشارات'),
                    const SizedBox(height: QsSpace.sm),
                    Wrap(
                      spacing: QsSpace.sm,
                      runSpacing: QsSpace.sm,
                      children: [
                        for (final badge in current.badges)
                          QsPill(
                            label: badge.name,
                            icon: Icons.workspace_premium_rounded,
                          ),
                      ],
                    ),
                  ],
                  const SizedBox(height: QsSpace.lg),
                  const QsSectionHeader(title: 'اختباراته العامة'),
                  const SizedBox(height: QsSpace.sm),
                  if (current.recentQuizzes.isEmpty)
                    const QsEmptyState(
                      icon: Icons.menu_book_outlined,
                      title: 'لسه مفيش اختبارات عامة',
                      body: 'أول ما العضو ينشر اختبار عام هيظهر هنا.',
                    )
                  else
                    for (var i = 0; i < current.recentQuizzes.length; i++)
                      QsRise(
                        index: i.clamp(0, 5),
                        child: Padding(
                          padding: const EdgeInsets.only(bottom: QsSpace.md),
                          child: QsQuizCard(
                            quiz: current.recentQuizzes[i],
                            onOpen: () =>
                                onOpenQuiz(current.recentQuizzes[i].id),
                          ),
                        ),
                      ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _PlanPill extends StatelessWidget {
  const _PlanPill({required this.profile});

  final PublicProfile profile;

  @override
  Widget build(BuildContext context) {
    final plan = profile.planName?.trim() ?? '';
    if (plan.isNotEmpty) {
      return QsPill(label: plan, icon: Icons.workspace_premium_rounded);
    }
    if (profile.isPremium) {
      return const QsPill(
          label: 'عضو مميز', icon: Icons.workspace_premium_rounded);
    }
    return const SizedBox.shrink();
  }
}

class _MetaLine extends StatelessWidget {
  const _MetaLine({required this.icon, required this.text});

  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 16, color: t.inkSoft),
        const SizedBox(width: 4),
        Flexible(child: QsBidiText(text, style: QsType.small(t))),
      ],
    );
  }
}

/// Followers / following doors. Hidden social stats print the honest
/// note instead of counts.
class _SocialRow extends StatelessWidget {
  const _SocialRow({
    required this.profile,
    required this.onOpenFollowers,
    required this.onOpenFollowing,
  });

  final PublicProfile profile;
  final VoidCallback onOpenFollowers;
  final VoidCallback onOpenFollowing;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    if (!profile.socialVisible) {
      return QsCard(
        padding: const EdgeInsets.all(QsSpace.md),
        child: Row(
          children: [
            Icon(Icons.visibility_off_outlined, size: 20, color: t.inkSoft),
            const SizedBox(width: QsSpace.sm),
            Expanded(
              child: Text(
                'العضو مخفي أعداد المتابعين وقوائمهم.',
                style: QsType.small(t),
              ),
            ),
          ],
        ),
      );
    }
    return Row(
      children: [
        Expanded(
          child: _SocialDoor(
            label: 'المتابِعون',
            count: profile.followersCount,
            onTap: onOpenFollowers,
          ),
        ),
        const SizedBox(width: QsSpace.sm),
        Expanded(
          child: _SocialDoor(
            label: 'بيتابع',
            count: profile.followingCount,
            onTap: onOpenFollowing,
          ),
        ),
      ],
    );
  }
}

class _SocialDoor extends StatelessWidget {
  const _SocialDoor({
    required this.label,
    required this.count,
    required this.onTap,
  });

  final String label;
  final int? count;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    return QsCard(
      padding: const EdgeInsets.all(QsSpace.md),
      onTap: onTap,
      semanticLabel: label,
      child: Column(
        children: [
          QsBidiText(
            count == null ? '—' : '$count',
            style: QsType.metric(t).copyWith(fontSize: 21),
          ),
          const SizedBox(height: 2),
          Text(label, style: QsType.micro(t)),
        ],
      ),
    );
  }
}

/// The stat tiles the server answered for; a stat it did not answer
/// for is absent, not zero.
class _StatsGrid extends StatelessWidget {
  const _StatsGrid({required this.profile});

  final PublicProfile profile;

  @override
  Widget build(BuildContext context) {
    final tiles = <Widget>[
      QsStatCard(
        value: '${profile.xp}',
        label: 'نقاط خبرة XP',
        icon: Icons.bolt_rounded,
      ),
      if (profile.level != null)
        QsStatCard(
          value: '${profile.level}',
          label: 'المستوى',
          icon: Icons.trending_up_rounded,
        ),
      if (profile.points != null)
        QsStatCard(
          value: '${profile.points}',
          label: 'نقطة مكافآت',
          icon: Icons.star_rounded,
        ),
      if (profile.quizzesCount != null)
        QsStatCard(
          value: '${profile.quizzesCount}',
          label: 'اختبار منشور',
          icon: Icons.menu_book_rounded,
        ),
      if (profile.completionsCount != null)
        QsStatCard(
          value: '${profile.completionsCount}',
          label: 'اختبار محلول',
          icon: Icons.task_alt_rounded,
        ),
      if (profile.accuracy != null)
        QsStatCard(
          value: '${profile.accuracy}%',
          label: 'دقة الحل',
          icon: Icons.my_location_rounded,
        ),
    ];
    return GridView.count(
      crossAxisCount: 2,
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      mainAxisSpacing: QsSpace.sm,
      crossAxisSpacing: QsSpace.sm,
      childAspectRatio: 1.85,
      children: tiles,
    );
  }
}

/// Followers or following of one member; rows open that member's
/// public profile, and the follow state is the server's.
class FollowListScreen extends StatefulWidget {
  const FollowListScreen({
    super.key,
    required this.repository,
    required this.userId,
    required this.followers,
    this.memberName = '',
  });

  final QuizSpaceRepository repository;
  final String userId;
  final bool followers;
  final String memberName;

  @override
  State<FollowListScreen> createState() => _FollowListScreenState();
}

class _FollowListScreenState extends State<FollowListScreen> {
  List<FollowUser> _users = const [];
  bool _loading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    if (mounted) {
      setState(() {
        _loading = true;
        _error = null;
      });
    }
    try {
      final users = widget.followers
          ? await widget.repository.loadFollowers(widget.userId)
          : await widget.repository.loadFollowing(widget.userId);
      if (!mounted) return;
      setState(() => _users = users);
    } on MobileSessionException catch (error) {
      if (mounted) setState(() => _error = error.message);
    } catch (_) {
      if (mounted) {
        setState(() => _error = 'تعذر تحميل القائمة دلوقتي. جرّب تاني.');
      }
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  void _open(FollowUser user) {
    Navigator.of(context).push(QsRoute(
      builder: (_) =>
          PublicProfileScreen(repository: widget.repository, userId: user.uid),
    ));
  }

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    return Scaffold(
      backgroundColor: t.paper,
      body: SafeArea(
        child: FollowListView(
          users: _users,
          loading: _loading,
          errorMessage: _error,
          followers: widget.followers,
          memberName: widget.memberName,
          onRetry: _load,
          onOpen: _open,
        ),
      ),
    );
  }
}

/// Pure follow-list view for captures.
class FollowListView extends StatelessWidget {
  const FollowListView({
    super.key,
    required this.users,
    required this.loading,
    required this.errorMessage,
    required this.followers,
    required this.memberName,
    required this.onRetry,
    required this.onOpen,
  });

  final List<FollowUser> users;
  final bool loading;
  final String? errorMessage;
  final bool followers;
  final String memberName;
  final Future<void> Function() onRetry;
  final ValueChanged<FollowUser> onOpen;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    final title = followers ? 'المتابِعون' : 'بيتابع';
    final name = memberName.trim();
    // Builder, not an eager children list: a popular member's follower
    // list is unbounded, and building every row (avatar included) up
    // front janked the open and held the whole list in the tree. Item 0
    // is the header; the rest are rows, or one state card.
    final showState = loading || errorMessage != null || users.isEmpty;
    return QsPaper(
      child: RefreshIndicator(
        onRefresh: onRetry,
        color: t.accent,
        backgroundColor: t.paperRaised,
        child: ListView.builder(
          padding: const EdgeInsets.fromLTRB(
              QsSpace.page, QsSpace.lg, QsSpace.page, QsSpace.xl),
          itemCount: 1 + (showState ? 1 : users.length),
          itemBuilder: (context, index) {
            if (index == 0) {
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const ParityBackButton(),
                  const SizedBox(height: QsSpace.md),
                  ParityHeader(
                    icon: Icons.people_alt_rounded,
                    title: title,
                    subtitle: name.isEmpty
                        ? 'اضغط على أي عضو عشان تشوف ملفه العام.'
                        : followers
                            ? 'الناس اللي بتتابع $name.'
                            : 'الناس اللي $name بيتابعهم.',
                  ),
                  const SizedBox(height: QsSpace.lg),
                ],
              );
            }
            if (loading) {
              return const QsCatalogSkeleton(
                  cards: 3, label: 'نجهّز القائمة…');
            }
            if (errorMessage != null) {
              return QsErrorState(
                title: 'تعذر تحميل القائمة',
                body: errorMessage!,
                onRetry: () => onRetry(),
              );
            }
            if (users.isEmpty) {
              return QsEmptyState(
                icon: Icons.people_outline_rounded,
                title: followers ? 'لسه مفيش متابِعين' : 'لسه مش بيتابع حد',
                body: 'أول ما يبقى في أعضاء هنا هيظهروا في القائمة.',
              );
            }
            final i = index - 1;
            final user = users[i];
            return QsRise(
              key: ValueKey(user.uid),
              index: i.clamp(0, 5),
              child: Padding(
                padding: const EdgeInsets.only(bottom: QsSpace.sm),
                child: _FollowRow(
                  user: user,
                  onTap: () => onOpen(user),
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}

class _FollowRow extends StatelessWidget {
  const _FollowRow({required this.user, required this.onTap});

  final FollowUser user;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    final name = user.name.trim().isEmpty ? 'عضو QuizSpace' : user.name.trim();
    return QsCard(
      padding: const EdgeInsets.all(QsSpace.md),
      onTap: onTap,
      semanticLabel: name,
      child: Row(
        children: [
          QsAvatar(
            photoUrl: user.photoUrl,
            frameAsset: QsFrames.assetFor(user.activeFrameId),
            name: name,
            radius: 22,
          ),
          const SizedBox(width: QsSpace.sm),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                QsBidiText(
                  name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: QsType.body(t).copyWith(fontWeight: FontWeight.w900),
                ),
                if (user.customId.trim().isNotEmpty)
                  QsBidiText('@${user.customId.trim()}',
                      style: QsType.micro(t)),
              ],
            ),
          ),
          if (user.isSelf)
            const QsPill(label: 'إنت', filled: true)
          else if (user.isFollowing)
            const QsPill(
              label: 'بتتابعه',
              icon: Icons.check_rounded,
              tone: QsPillTone.ink,
            ),
          const SizedBox(width: 4),
          Icon(Icons.chevron_left_rounded, size: 20, color: t.inkSoft),
        ],
      ),
    );
  }
}
