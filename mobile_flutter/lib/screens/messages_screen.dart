// «الرسائل» — direct messages, the app's door to the web's MessageInbox:
// thread list with unread counts (unread first, as on the web), a
// conversation with read receipts and sender-only delete, and polling
// refresh (the contract on both sides; there is no realtime channel the
// app can join without a Supabase session).
//
// Report/block is new here as in the community — the web has neither.
// A failed send keeps its bubble in a failed state with a retry and the
// same idempotency key; it is never dressed as sent.
import 'dart:async';

import 'package:flutter/material.dart';

import '../data/quizspace_repository.dart';
import '../design/qs_motion.dart';
import '../design/qs_tokens.dart';
import '../design/qs_widgets.dart';
import '../models/community_models.dart';
import '../widgets/community_widgets.dart';
import '../widgets/parity_widgets.dart';
import 'public_profile_screen.dart';

class MessagesScreen extends StatefulWidget {
  const MessagesScreen({
    super.key,
    required this.repository,
    this.onUnreadChanged,
  });

  final QuizSpaceRepository repository;

  /// Reports the unread total so the drawer badge stays honest.
  final ValueChanged<int>? onUnreadChanged;

  @override
  State<MessagesScreen> createState() => _MessagesScreenState();
}

class _MessagesScreenState extends State<MessagesScreen> {
  List<DmThread> _threads = const [];
  bool _loading = true;
  bool _failed = false;
  bool _blocksAvailable = true;
  DateTime _now = DateTime.now();
  Timer? _poll;

  @override
  void initState() {
    super.initState();
    _load();
    // Inbox polling, the web's 10s metrics rhythm rounded to 15s.
    _poll = Timer.periodic(const Duration(seconds: 15), (_) {
      if (mounted && !_loading) _load(silent: true);
    });
  }

  @override
  void dispose() {
    _poll?.cancel();
    super.dispose();
  }

  Future<void> _load({bool silent = false}) async {
    if (!silent && mounted) {
      setState(() {
        _loading = true;
        _failed = false;
      });
    }
    try {
      final result = await widget.repository.loadDmThreads();
      if (!mounted) return;
      // A silent poll that found the same inbox skips the rebuild; the
      // unread total still reports (the shell ignores an unchanged count).
      final unchanged = silent &&
          !_loading &&
          !_failed &&
          _blocksAvailable == result.blocksAvailable &&
          _threadsUnchanged(result.threads);
      if (!unchanged) {
        setState(() {
          _threads = result.threads;
          _blocksAvailable = result.blocksAvailable;
          _failed = false;
          _now = DateTime.now();
        });
      }
      widget.onUnreadChanged?.call(result.unreadTotal);
    } catch (_) {
      // A silent poll failure keeps the list on screen; the first load
      // failure is the honest error state with a retry.
      if (!silent && mounted) setState(() => _failed = true);
    } finally {
      if (!silent && mounted) setState(() => _loading = false);
    }
  }

  /// Same threads in the same order, with nothing the row shows changed.
  bool _threadsUnchanged(List<DmThread> next) {
    if (_threads.length != next.length) return false;
    for (var i = 0; i < next.length; i++) {
      final current = _threads[i];
      final incoming = next[i];
      if (current.contact.uid != incoming.contact.uid ||
          current.contact.name != incoming.contact.name ||
          current.contact.photoUrl != incoming.contact.photoUrl ||
          current.contact.customId != incoming.contact.customId ||
          current.contact.frameId != incoming.contact.frameId ||
          current.lastText != incoming.lastText ||
          current.lastAt != incoming.lastAt ||
          current.lastIsMine != incoming.lastIsMine ||
          current.unreadCount != incoming.unreadCount) {
        return false;
      }
    }
    return true;
  }

  void _notice(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _openThread(DmThread thread) async {
    await Navigator.of(context).push(QsRoute(
      builder: (_) => ConversationScreen(
        repository: widget.repository,
        contact: thread.contact,
      ),
    ));
    if (mounted) _load(silent: true);
  }

  Future<void> _openBlocked() async {
    List<SocialMember> blocked;
    try {
      blocked = await widget.repository.loadBlockedUsers();
    } catch (error) {
      if (mounted) {
        _notice(error is MobileSessionException
            ? error.message
            : 'تعذر تحميل قائمة المحظورين دلوقتي. جرّب تاني.');
      }
      return;
    }
    if (!mounted) return;
    await QsSheet.show<void>(
      context,
      builder: (_) => _BlockedSheet(
        initial: blocked,
        onUnblock: (member) async {
          await widget.repository.setUserBlocked(member.uid, blocked: false);
          if (mounted) _load(silent: true);
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return MessagesView(
      threads: _threads,
      loading: _loading,
      failed: _failed,
      blocksAvailable: _blocksAvailable,
      now: _now,
      onRefresh: () => _load(),
      onOpenThread: _openThread,
      onOpenBlocked: _openBlocked,
    );
  }
}

/// Pure inbox view for captures, with the web's member search kept as a
/// local filter over the threads that exist.
class MessagesView extends StatefulWidget {
  const MessagesView({
    super.key,
    required this.threads,
    required this.loading,
    required this.failed,
    required this.blocksAvailable,
    required this.now,
    required this.onRefresh,
    required this.onOpenThread,
    required this.onOpenBlocked,
  });

  final List<DmThread> threads;
  final bool loading;
  final bool failed;
  final bool blocksAvailable;
  final DateTime now;
  final Future<void> Function() onRefresh;
  final ValueChanged<DmThread> onOpenThread;
  final VoidCallback onOpenBlocked;

  @override
  State<MessagesView> createState() => _MessagesViewState();
}

class _MessagesViewState extends State<MessagesView> {
  final _search = TextEditingController();
  String _query = '';

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  List<DmThread> get _visible {
    final query = _query.trim();
    if (query.isEmpty) return widget.threads;
    return widget.threads
        .where((thread) =>
            thread.contact.name.contains(query) ||
            thread.contact.customId.contains(query) ||
            thread.lastText.contains(query))
        .toList(growable: false);
  }

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    final unread =
        widget.threads.fold(0, (sum, thread) => sum + thread.unreadCount);
    final visible = _visible;
    return QsPaper(
      child: RefreshIndicator(
        onRefresh: widget.onRefresh,
        color: t.accent,
        backgroundColor: t.paperRaised,
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.fromLTRB(
              QsSpace.page, QsSpace.lg, QsSpace.page, QsSpace.xl),
          children: [
            ParityHeader(
              icon: Icons.mail_outline_rounded,
              title: 'الرسائل',
              subtitle:
                  'محادثاتك المباشرة مع الأعضاء، وتبدأ محادثة جديدة من ملف أي عضو.',
              trailing: unread > 0
                  ? QsPill(
                      label: '${qsIsolate('$unread')} غير مقروءة',
                      icon: Icons.markunread_rounded,
                      tone: QsPillTone.brick,
                      filled: true,
                    )
                  : null,
            ),
            const SizedBox(height: QsSpace.md),
            Row(
              children: [
                Expanded(
                  child: QsSearchField(
                    controller: _search,
                    hint: 'ابحث في محادثاتك…',
                    onChanged: (value) => setState(() => _query = value),
                  ),
                ),
                if (widget.blocksAvailable) ...[
                  const SizedBox(width: QsSpace.sm),
                  QsPressable(
                    borderRadius: QsRadius.chip,
                    minHitSize: 44,
                    semanticLabel: 'قائمة المحظورين',
                    onTap: widget.onOpenBlocked,
                    child: Container(
                      height: 48,
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        color: t.paperDeep,
                        borderRadius:
                            BorderRadius.circular(QsRadius.chip),
                        border: Border.all(color: t.lineStrong),
                      ),
                      // It opens the blocked-members list, and it used to be
                      // a bare circle with a «no entry» sign: a door with no
                      // name on it.
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(Icons.block_rounded, size: 18, color: t.inkSoft),
                          const SizedBox(width: 4),
                          Text('المحظورين',
                              style: QsType.micro(t)
                                  .copyWith(color: t.inkSoft, fontSize: 11)),
                        ],
                      ),
                    ),
                  ),
                ],
              ],
            ),
            const SizedBox(height: QsSpace.lg),
            if (widget.loading)
              const QsCatalogSkeleton(cards: 3, label: 'نجهّز رسائلك…')
            else if (widget.failed)
              QsErrorState(
                title: 'تعذر تحميل الرسائل',
                body:
                    'يمكن الاتصال أو الخدمة لسه بتتفعّل على السيرفر. اتأكد من الإنترنت وجرّب تاني.',
                onRetry: () => widget.onRefresh(),
              )
            else if (widget.threads.isEmpty)
              const QsEmptyState(
                icon: Icons.mail_outline_rounded,
                title: 'لسه مفيش محادثات',
                body:
                    'افتح ملف أي عضو من المجتمع أو المتصدرين واضغط «راسل العضو» عشان تبدأ أول محادثة.',
              )
            else if (visible.isEmpty)
              const QsEmptyState(
                icon: Icons.search_off_rounded,
                title: 'مفيش محادثة بالاسم ده',
                body: 'جرّب اسم تاني، أو امسح البحث عشان تشوف كل محادثاتك.',
              )
            else
              for (var i = 0; i < visible.length; i++)
                QsRise(
                  key: visible[i].contact.uid.isEmpty
                      ? null
                      : ValueKey(visible[i].contact.uid),
                  index: i.clamp(0, 5),
                  child: Padding(
                    padding: const EdgeInsets.only(bottom: QsSpace.sm),
                    child: _ThreadCard(
                      thread: visible[i],
                      now: widget.now,
                      onTap: () => widget.onOpenThread(visible[i]),
                    ),
                  ),
                ),
          ],
        ),
      ),
    );
  }
}

class _ThreadCard extends StatelessWidget {
  const _ThreadCard({
    required this.thread,
    required this.now,
    required this.onTap,
  });

  final DmThread thread;
  final DateTime now;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    final unread = thread.unreadCount > 0;
    return QsCard(
      padding: const EdgeInsets.symmetric(
          horizontal: QsSpace.page, vertical: QsSpace.md),
      borderColor: unread ? t.brass : null,
      onTap: onTap,
      semanticLabel:
          'محادثة ${thread.contact.name}${unread ? '، ${thread.unreadCount} غير مقروءة' : ''}',
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: SocialMemberLine(
              name: thread.contact.name,
              photoUrl: thread.contact.photoUrl,
              frameId: thread.contact.frameId,
              subtitle: thread.lastText.isEmpty
                  ? 'ابدأ المحادثة'
                  : '${thread.lastIsMine ? 'أنت: ' : ''}${thread.lastText}',
              avatarRadius: 23,
            ),
          ),
          const SizedBox(width: QsSpace.sm),
          Column(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Text(
                socialTimeLabel(thread.lastAt, now: now),
                style: QsType.micro(t).copyWith(
                  fontWeight: unread ? FontWeight.w900 : FontWeight.w600,
                  color: unread ? t.accent : t.inkFaint,
                ),
              ),
              if (unread) ...[
                const SizedBox(height: 6),
                Container(
                  constraints:
                      const BoxConstraints(minWidth: 24, minHeight: 24),
                  padding: const EdgeInsets.symmetric(horizontal: 7),
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: t.brick,
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: Text(
                    thread.unreadCount > 99
                        ? '99+'
                        : qsIsolate('${thread.unreadCount}'),
                    style: QsType.micro(t).copyWith(
                      color: t.isDark ? t.paper : t.paperRaised,
                      fontWeight: FontWeight.w900,
                      height: 1.1,
                    ),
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

class _BlockedSheet extends StatefulWidget {
  const _BlockedSheet({required this.initial, required this.onUnblock});

  final List<SocialMember> initial;
  final Future<void> Function(SocialMember member) onUnblock;

  @override
  State<_BlockedSheet> createState() => _BlockedSheetState();
}

class _BlockedSheetState extends State<_BlockedSheet> {
  late List<SocialMember> _blocked = widget.initial;
  final Set<String> _busy = {};

  Future<void> _unblock(SocialMember member) async {
    final confirmed = await confirmBlockChange(
      context,
      memberName: member.name,
      blocking: false,
    );
    if (!confirmed || !mounted) return;
    setState(() => _busy.add(member.uid));
    try {
      await widget.onUnblock(member);
      if (!mounted) return;
      setState(() {
        _blocked = [
          for (final row in _blocked)
            if (row.uid != member.uid) row,
        ];
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('اتلغى حظر ${member.name}.')),
      );
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(error is MobileSessionException
              ? error.message
              : 'تعذر إلغاء الحظر دلوقتي. جرّب تاني.'),
        ));
      }
    } finally {
      if (mounted) setState(() => _busy.remove(member.uid));
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    return QsSheetSurface(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(
            QsSpace.page, QsSpace.sm, QsSpace.page, QsSpace.lg),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                QsIconTile(icon: Icons.block_rounded, tone: t.brick),
                const SizedBox(width: QsSpace.sm),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('المحظورون', style: QsType.cardTitle(t)),
                      Text(
                        'المحظور مش بيقدر يبعت لك رسائل ولا يشوف منشوراتك.',
                        style: QsType.micro(t).copyWith(height: 1.5),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: QsSpace.md),
            if (_blocked.isEmpty)
              Text('مفيش حد محظور دلوقتي.', style: QsType.small(t))
            else
              for (final member in _blocked)
                Padding(
                  padding: const EdgeInsets.only(bottom: QsSpace.sm),
                  child: Row(
                    children: [
                      Expanded(
                        child: SocialMemberLine(
                          name: member.name,
                          photoUrl: member.photoUrl,
                          frameId: member.frameId,
                          subtitle: member.customId.isEmpty
                              ? null
                              : qsIsolate('@${member.customId}'),
                          avatarRadius: 19,
                        ),
                      ),
                      const SizedBox(width: QsSpace.sm),
                      SizedBox(
                        width: 118,
                        child: QsGhostButton(
                          label: 'إلغاء الحظر',
                          height: 44,
                          onPressed: _busy.contains(member.uid)
                              ? null
                              : () => _unblock(member),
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

/// One conversation. Polls every 4 seconds while open (the web polls at
/// 8s), marks read on open and whenever new messages land, and keeps
/// failed bubbles retryable with their original idempotency key.
class ConversationScreen extends StatefulWidget {
  const ConversationScreen({
    super.key,
    required this.repository,
    required this.contact,
  });

  final QuizSpaceRepository repository;
  final SocialMember contact;

  @override
  State<ConversationScreen> createState() => _ConversationScreenState();
}

class _ConversationScreenState extends State<ConversationScreen> {
  List<DmMessage> _messages = const [];
  SocialMember? _contact;
  bool _loading = true;
  String? _error;
  bool _loadingOlder = false;
  String? _cursorCreatedAt;
  String? _cursorId;
  DateTime _now = DateTime.now();
  Timer? _poll;

  SocialMember get _member => _contact ?? widget.contact;

  @override
  void initState() {
    super.initState();
    _load();
    _poll = Timer.periodic(const Duration(seconds: 4), (_) {
      if (mounted && !_loading) _pollLatest();
    });
  }

  @override
  void dispose() {
    _poll?.cancel();
    super.dispose();
  }

  void _notice(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
  }

  String _errorText(Object error, String fallback) =>
      error is MobileSessionException ? error.message : fallback;

  Future<void> _load() async {
    if (mounted) {
      setState(() {
        _loading = true;
        _error = null;
      });
    }
    try {
      final page = await widget.repository.loadDmMessages(widget.contact.uid);
      if (!mounted) return;
      setState(() {
        _contact = page.contact;
        _messages = page.messages;
        _cursorCreatedAt = page.nextCursorCreatedAt;
        _cursorId = page.nextCursorId;
        _now = DateTime.now();
      });
      _markRead();
    } catch (error) {
      if (mounted) {
        setState(() => _error =
            _errorText(error, 'تعذر تحميل المحادثة دلوقتي. جرّب تاني.'));
      }
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _markRead() async {
    // Nothing incoming unread: the thread is already read, so the server
    // call (and its rebuild) would change nothing.
    final unreadIds = {
      for (final message in _messages)
        if (!message.isMine && !message.isRead) message.id,
    };
    if (unreadIds.isEmpty) return;
    try {
      await widget.repository.markDmRead(widget.contact.uid);
      if (!mounted) return;
      // Only the entries this call covered flip; anything that landed
      // while it was in flight keeps its own state until its own mark.
      if (!_messages.any(
          (message) => unreadIds.contains(message.id) && !message.isRead)) {
        return;
      }
      setState(() {
        _messages = [
          for (final message in _messages)
            if (unreadIds.contains(message.id) && !message.isRead)
              message.copyWith(isRead: true)
            else
              message,
        ];
      });
    } catch (_) {
      // Read receipts catch up on the next poll; the thread stays usable.
    }
  }

  Future<void> _pollLatest() async {
    try {
      final page = await widget.repository.loadDmMessages(widget.contact.uid);
      if (!mounted) return;
      final existingById = {for (final m in _messages) m.id: m};
      final fresh = page.messages
          .where((message) => !existingById.containsKey(message.id))
          .toList(growable: false);
      final readChanged = page.messages.any((message) =>
          message.isMine &&
          message.isRead &&
          existingById[message.id]?.isRead == false);
      if (fresh.isEmpty && !readChanged) return;
      setState(() {
        final byId = {for (final m in page.messages) m.id: m};
        _messages = [
          // Only entries whose read state actually changed are swapped
          // for the server's copy; the rest keep their identity.
          for (final message in _messages)
            if (!message.pending &&
                !message.failed &&
                byId[message.id] != null &&
                byId[message.id]!.isRead != message.isRead)
              byId[message.id]!
            else
              message,
          ...fresh,
        ];
        _now = DateTime.now();
      });
      if (fresh.any((message) => !message.isMine)) _markRead();
    } catch (_) {
      // Polling is best-effort; the composer still reports real failures.
    }
  }

  Future<void> _loadOlder() async {
    if (_loadingOlder || _cursorId == null || _cursorCreatedAt == null) {
      return;
    }
    setState(() => _loadingOlder = true);
    try {
      final page = await widget.repository.loadDmMessages(
        widget.contact.uid,
        cursorCreatedAt: _cursorCreatedAt,
        cursorId: _cursorId,
      );
      if (!mounted) return;
      final known = _messages.map((message) => message.id).toSet();
      setState(() {
        _messages = [
          ...page.messages.where((message) => !known.contains(message.id)),
          ..._messages,
        ];
        _cursorCreatedAt = page.nextCursorCreatedAt;
        _cursorId = page.nextCursorId;
      });
    } catch (error) {
      if (mounted) {
        _notice(_errorText(error, 'تعذر تحميل رسائل أقدم دلوقتي. جرّب تاني.'));
      }
    } finally {
      if (mounted) setState(() => _loadingOlder = false);
    }
  }

  Future<bool> _send(String text) async {
    final key = newQuizAttemptKey();
    final local = DmMessage(
      id: 'local-$key',
      senderId: '',
      receiverId: widget.contact.uid,
      text: text,
      isMine: true,
      createdAt: DateTime.now(),
      pending: true,
      clientKey: key,
    );
    setState(() => _messages = [..._messages, local]);
    return _deliver(local);
  }

  Future<bool> _deliver(DmMessage local) async {
    try {
      final sent = await widget.repository.sendDm(
        widget.contact.uid,
        local.text,
        clientRequestId: local.clientKey ?? newQuizAttemptKey(),
      );
      if (!mounted) return true;
      setState(() {
        _messages = [
          for (final message in _messages)
            if (message.id == local.id) sent else message,
        ];
        _now = DateTime.now();
      });
      return true;
    } catch (error) {
      if (!mounted) return false;
      setState(() {
        _messages = [
          for (final message in _messages)
            if (message.id == local.id)
              message.copyWith(pending: false, failed: true)
            else
              message,
        ];
      });
      _notice(_errorText(error, 'تعذر إرسال الرسالة دلوقتي. جرّب تاني.'));
      return false;
    }
  }

  Future<void> _retry(DmMessage message) async {
    setState(() {
      _messages = [
        for (final row in _messages)
          if (row.id == message.id)
            row.copyWith(pending: true, failed: false)
          else
            row,
      ];
    });
    await _deliver(message.copyWith(pending: true, failed: false));
  }

  Future<void> _delete(DmMessage message) async {
    if (message.failed || message.pending) {
      setState(() => _messages = [
            for (final row in _messages)
              if (row.id != message.id) row,
          ]);
      return;
    }
    final confirmed = await confirmSocialDelete(
      context,
      title: 'حذف الرسالة؟',
      body: 'الرسالة هتتشال من المحادثة عندك وعند ${_member.name} نهائيًا.',
    );
    if (!confirmed || !mounted) return;
    final previous = _messages;
    setState(() => _messages = [
          for (final row in _messages)
            if (row.id != message.id) row,
        ]);
    try {
      await widget.repository.deleteDm(message.id);
      if (mounted) _notice('اتحذفت الرسالة.');
    } catch (error) {
      if (!mounted) return;
      setState(() => _messages = previous);
      _notice(_errorText(error, 'تعذر حذف الرسالة دلوقتي. جرّب تاني.'));
    }
  }

  Future<void> _reportMessage(DmMessage message) async {
    final choice = await showReportSheet(context, title: 'الإبلاغ عن الرسالة');
    if (choice == null || !mounted) return;
    try {
      await widget.repository.reportContent(
        targetType: 'message',
        targetId: message.id,
        reason: choice.reason,
        details: choice.details,
      );
      if (mounted) _notice('وصل بلاغك للإدارة. شكرًا إنك حافظت على المجتمع.');
    } catch (error) {
      if (mounted) {
        _notice(_errorText(error, 'تعذر إرسال البلاغ دلوقتي. جرّب تاني.'));
      }
    }
  }

  Future<void> _headerActions() async {
    final action = await showSocialActions(
      context,
      title: _member.name,
      actions: const [
        (
          key: 'profile',
          icon: Icons.person_outline_rounded,
          label: 'عرض ملف العضو',
          danger: false,
        ),
        (
          key: 'report',
          icon: Icons.flag_outlined,
          label: 'الإبلاغ عن العضو',
          danger: false,
        ),
        (
          key: 'block',
          icon: Icons.block_rounded,
          label: 'حظر العضو',
          danger: true,
        ),
      ],
    );
    if (!mounted || action == null) return;
    switch (action) {
      case 'profile':
        Navigator.of(context).push(QsRoute(
          builder: (_) => PublicProfileScreen(
            repository: widget.repository,
            userId: _member.uid,
          ),
        ));
      case 'report':
        final choice =
            await showReportSheet(context, title: 'الإبلاغ عن العضو');
        if (choice == null || !mounted) return;
        try {
          await widget.repository.reportContent(
            targetType: 'user',
            targetId: _member.uid,
            reason: choice.reason,
            details: choice.details,
          );
          if (mounted) _notice('وصل بلاغك للإدارة.');
        } catch (error) {
          if (mounted) {
            _notice(_errorText(error, 'تعذر إرسال البلاغ دلوقتي. جرّب تاني.'));
          }
        }
      case 'block':
        final confirmed = await confirmBlockChange(
          context,
          memberName: _member.name,
          blocking: true,
        );
        if (!confirmed || !mounted) return;
        try {
          await widget.repository.setUserBlocked(_member.uid, blocked: true);
          if (!mounted) return;
          _notice('اتحظر ${_member.name}.');
          Navigator.of(context).pop();
        } catch (error) {
          if (mounted) {
            _notice(_errorText(error, 'تعذر حظر العضو دلوقتي. جرّب تاني.'));
          }
        }
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    return Scaffold(
      backgroundColor: t.paper,
      body: SafeArea(
        child: ConversationView(
          contact: _member,
          messages: _messages,
          loading: _loading,
          errorMessage: _error,
          loadingOlder: _loadingOlder,
          hasOlder: _cursorId != null,
          now: _now,
          onRetry: _load,
          onLoadOlder: _loadOlder,
          onSend: _send,
          onRetryMessage: _retry,
          onDeleteMessage: _delete,
          onReportMessage: _reportMessage,
          onHeaderActions: _headerActions,
        ),
      ),
    );
  }
}

/// Pure conversation view for captures: header, bubbles, composer.
class ConversationView extends StatefulWidget {
  const ConversationView({
    super.key,
    required this.contact,
    required this.messages,
    required this.loading,
    required this.errorMessage,
    required this.loadingOlder,
    required this.hasOlder,
    required this.now,
    required this.onRetry,
    required this.onLoadOlder,
    required this.onSend,
    required this.onRetryMessage,
    required this.onDeleteMessage,
    required this.onReportMessage,
    required this.onHeaderActions,
  });

  final SocialMember contact;
  final List<DmMessage> messages;
  final bool loading;
  final String? errorMessage;
  final bool loadingOlder;
  final bool hasOlder;
  final DateTime now;
  final Future<void> Function() onRetry;
  final VoidCallback onLoadOlder;
  final Future<bool> Function(String text) onSend;
  final ValueChanged<DmMessage> onRetryMessage;
  final ValueChanged<DmMessage> onDeleteMessage;
  final ValueChanged<DmMessage> onReportMessage;
  final VoidCallback onHeaderActions;

  @override
  State<ConversationView> createState() => _ConversationViewState();
}

class _ConversationViewState extends State<ConversationView> {
  final _composer = TextEditingController();
  final _scroll = ScrollController();
  bool _sending = false;

  @override
  void dispose() {
    _composer.dispose();
    _scroll.dispose();
    super.dispose();
  }

  @override
  void didUpdateWidget(ConversationView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.messages.length > oldWidget.messages.length) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!_scroll.hasClients) return;
        _scroll.animateTo(
          _scroll.position.maxScrollExtent,
          duration: QsMotion.sheet,
          curve: QsMotion.easeEnter,
        );
      });
    }
  }

  Future<void> _send() async {
    final text = _composer.text.trim();
    if (text.isEmpty || _sending) return;
    setState(() => _sending = true);
    _composer.clear();
    await widget.onSend(text);
    if (mounted) setState(() => _sending = false);
  }

  Future<void> _messageActions(DmMessage message) async {
    final action = await showSocialActions(
      context,
      title: message.isMine ? 'رسالتك' : 'رسالة ${widget.contact.name}',
      actions: [
        if (message.failed)
          (
            key: 'retry',
            icon: Icons.refresh_rounded,
            label: 'إعادة الإرسال',
            danger: false,
          ),
        if (message.isMine)
          (
            key: 'delete',
            icon: Icons.delete_outline_rounded,
            label: message.failed ? 'حذف المسودة' : 'حذف الرسالة',
            danger: true,
          ),
        if (!message.isMine)
          (
            key: 'report',
            icon: Icons.flag_outlined,
            label: 'الإبلاغ عن الرسالة',
            danger: false,
          ),
      ],
    );
    if (!mounted || action == null) return;
    switch (action) {
      case 'retry':
        widget.onRetryMessage(message);
      case 'delete':
        widget.onDeleteMessage(message);
      case 'report':
        widget.onReportMessage(message);
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    final lastMineId = widget.messages.reversed
        .where((message) => message.isMine && !message.failed)
        .map((message) => message.id)
        .firstOrNull;
    return QsPaper(
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(
                QsSpace.page, QsSpace.md, QsSpace.page, QsSpace.sm),
            child: Row(
              children: [
                if (Navigator.of(context).canPop()) ...[
                  QsPressable(
                    borderRadius: QsRadius.chip,
                    minHitSize: 44,
                    semanticLabel: 'رجوع',
                    onTap: () => Navigator.of(context).pop(),
                    child: Container(
                      width: 42,
                      height: 42,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        color: t.paperDeep,
                        shape: BoxShape.circle,
                        border: Border.all(color: t.lineStrong),
                      ),
                      child: Icon(Icons.arrow_forward_rounded,
                          size: 20, color: t.inkSoft),
                    ),
                  ),
                  const SizedBox(width: QsSpace.sm),
                ],
                Expanded(
                  child: SocialMemberLine(
                    name: widget.contact.name,
                    photoUrl: widget.contact.photoUrl,
                    frameId: widget.contact.frameId,
                    subtitle: widget.contact.customId.isEmpty
                        ? 'رسائل مباشرة'
                        : qsIsolate('@${widget.contact.customId}'),
                    avatarRadius: 21,
                  ),
                ),
                QsPressable(
                  borderRadius: QsRadius.chip,
                  minHitSize: 44,
                  semanticLabel: 'خيارات المحادثة',
                  onTap: widget.onHeaderActions,
                  child: Container(
                    width: 42,
                    height: 42,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: t.paperDeep,
                      shape: BoxShape.circle,
                      border: Border.all(color: t.lineStrong),
                    ),
                    child: Icon(Icons.more_horiz_rounded,
                        size: 20, color: t.inkSoft),
                  ),
                ),
              ],
            ),
          ),
          Divider(height: 1, color: t.line),
          Expanded(
            child: widget.loading
                ? const Padding(
                    padding: EdgeInsets.all(QsSpace.page),
                    child: QsCatalogSkeleton(cards: 3, label: 'نفتح المحادثة…'),
                  )
                : widget.errorMessage != null
                    ? ListView(
                        padding: const EdgeInsets.all(QsSpace.page),
                        children: [
                          QsErrorState(
                            title: 'تعذر فتح المحادثة',
                            body: widget.errorMessage!,
                            onRetry: () => widget.onRetry(),
                          ),
                        ],
                      )
                    : widget.messages.isEmpty
                        ? ListView(
                            padding: const EdgeInsets.all(QsSpace.page),
                            children: [
                              QsEmptyState(
                                icon: Icons.chat_bubble_outline_rounded,
                                title: 'ابدأ محادثتك مع ${widget.contact.name}',
                                body:
                                    'اكتب أول رسالة تحت، وهتوصل له في صندوق رسائله وإشعاراته.',
                              ),
                            ],
                          )
                        : ListView(
                            controller: _scroll,
                            padding: const EdgeInsets.fromLTRB(QsSpace.page,
                                QsSpace.md, QsSpace.page, QsSpace.md),
                            children: [
                              if (widget.hasOlder)
                                Padding(
                                  padding:
                                      const EdgeInsets.only(bottom: QsSpace.md),
                                  child: Center(
                                    child: SizedBox(
                                      width: 190,
                                      child: QsGhostButton(
                                        label: widget.loadingOlder
                                            ? 'نحمّل…'
                                            : 'رسائل أقدم',
                                        icon: Icons.history_rounded,
                                        height: 44,
                                        onPressed: widget.loadingOlder
                                            ? null
                                            : widget.onLoadOlder,
                                      ),
                                    ),
                                  ),
                                ),
                              for (final message in widget.messages)
                                _MessageBubble(
                                  message: message,
                                  contact: widget.contact,
                                  showReceipt: message.id == lastMineId,
                                  onLongPress: () => _messageActions(message),
                                  onRetry: () => widget.onRetryMessage(message),
                                ),
                            ],
                          ),
          ),
          Divider(height: 1, color: t.line),
          Padding(
            padding: const EdgeInsets.fromLTRB(
                QsSpace.page, QsSpace.sm, QsSpace.page, QsSpace.md),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Expanded(
                  child: TextField(
                    controller: _composer,
                    maxLines: 4,
                    minLines: 1,
                    maxLength: 4000,
                    style: QsType.body(t).copyWith(height: 1.55),
                    decoration: InputDecoration(
                      hintText: 'اكتب رسالتك المباشرة هنا…',
                      hintStyle: QsType.small(t),
                      counterText: '',
                      filled: true,
                      fillColor: t.paperDeep,
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(QsRadius.tile),
                        borderSide: BorderSide(color: t.lineStrong),
                      ),
                      enabledBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(QsRadius.tile),
                        borderSide: BorderSide(color: t.lineStrong),
                      ),
                      focusedBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(QsRadius.tile),
                        borderSide: BorderSide(color: t.brass, width: 1.6),
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: QsSpace.sm),
                ValueListenableBuilder<TextEditingValue>(
                  valueListenable: _composer,
                  builder: (context, value, _) {
                    final enabled = value.text.trim().isNotEmpty && !_sending;
                    return QsPressable(
                      borderRadius: QsRadius.tile,
                      minHitSize: 52,
                      semanticLabel: 'إرسال الرسالة',
                      onTap: enabled ? _send : null,
                      child: Container(
                        width: 52,
                        height: 52,
                        alignment: Alignment.center,
                        decoration: BoxDecoration(
                          color: enabled ? t.primaryFill : t.paperDeep,
                          borderRadius: BorderRadius.circular(QsRadius.tile),
                          border: Border.all(
                              color: enabled ? t.brass : t.lineStrong),
                          boxShadow:
                              enabled ? t.hardShadow(dx: 2, dy: 2) : null,
                        ),
                        child: Icon(
                          Icons.send_rounded,
                          size: 22,
                          color: enabled ? t.onPrimary : t.inkFaint,
                        ),
                      ),
                    );
                  },
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _MessageBubble extends StatelessWidget {
  const _MessageBubble({
    required this.message,
    required this.contact,
    required this.showReceipt,
    required this.onLongPress,
    required this.onRetry,
  });

  final DmMessage message;
  final SocialMember contact;
  final bool showReceipt;
  final VoidCallback onLongPress;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    final mine = message.isMine;
    final bubble = Container(
      constraints: BoxConstraints(
        maxWidth: MediaQuery.sizeOf(context).width * 0.78,
      ),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: mine ? t.primaryFill : t.paperRaised,
        borderRadius: BorderRadiusDirectional.only(
          topStart: const Radius.circular(QsRadius.card),
          topEnd: const Radius.circular(QsRadius.card),
          bottomStart: Radius.circular(mine ? QsRadius.card : 6),
          bottomEnd: Radius.circular(mine ? 6 : QsRadius.card),
        ),
        border: Border.all(
          color: message.failed
              ? t.brick
              : mine
                  ? t.brass
                  : t.lineStrong,
          width: message.failed ? 1.6 : 1,
        ),
        boxShadow: t.hardShadow(dx: 2, dy: 2),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SelectableText(
            message.text,
            style: QsType.body(t).copyWith(
              color: mine ? t.onPrimary : t.ink,
              height: 1.65,
              fontSize: 14.5,
            ),
          ),
          const SizedBox(height: 4),
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                message.pending
                    ? 'جارٍ الإرسال…'
                    : message.failed
                        ? 'ما اتبعتتش'
                        : socialClockLabel(message.createdAt),
                style: QsType.micro(t).copyWith(
                  color: message.failed
                      ? t.brick
                      : mine
                          ? t.onPrimary.withValues(alpha: .75)
                          : t.inkFaint,
                  fontWeight: FontWeight.w700,
                ),
              ),
              if (showReceipt && !message.pending && !message.failed) ...[
                const SizedBox(width: 5),
                Icon(
                  message.isRead ? Icons.done_all_rounded : Icons.done_rounded,
                  size: 15,
                  color: message.isRead
                      ? t.brassBright
                      : t.onPrimary.withValues(alpha: .75),
                ),
                const SizedBox(width: 3),
                Text(
                  message.isRead ? 'اتقرت' : 'وصلت',
                  style: QsType.micro(t).copyWith(
                    color: t.onPrimary.withValues(alpha: .85),
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ],
            ],
          ),
          if (message.failed) ...[
            const SizedBox(height: 6),
            QsPressable(
              borderRadius: QsRadius.chip,
              semanticLabel: 'إعادة إرسال الرسالة',
              onTap: onRetry,
              child: Container(
                constraints: const BoxConstraints(minHeight: 44),
                padding:
                    const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                decoration: BoxDecoration(
                  color: t.paperRaised,
                  borderRadius: BorderRadius.circular(QsRadius.chip),
                  border: Border.all(color: t.brick),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.refresh_rounded, size: 15, color: t.brick),
                    const SizedBox(width: 5),
                    Text(
                      'حاول تاني',
                      style: QsType.micro(t).copyWith(
                        color: t.brick,
                        fontWeight: FontWeight.w900,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ],
      ),
    );
    return Padding(
      padding: const EdgeInsets.only(bottom: QsSpace.sm),
      child: Row(
        // The web puts own messages at the end side (left in RTL).
        mainAxisAlignment:
            mine ? MainAxisAlignment.end : MainAxisAlignment.start,
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          GestureDetector(
            onLongPress: onLongPress,
            child: bubble,
          ),
        ],
      ),
    );
  }
}
