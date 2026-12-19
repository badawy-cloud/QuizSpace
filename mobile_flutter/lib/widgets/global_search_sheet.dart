// Global search / command sheet: quizzes, members and destinations in
// one door, opened from the shell's top bar. The web's command palette
// only jumps between tabs; the phone sheet searches the public catalog
// and the member directory too, with recent searches kept on the device.
// Member privacy and blocks are enforced server-side (member_search);
// this sheet only renders what it is given.

import 'dart:async';

import 'package:flutter/material.dart';

import '../data/quizspace_repository.dart';
import '../design/qs_tokens.dart';
import '../design/qs_widgets.dart';
import '../models/parity_depth3b_models.dart';
import '../models/profile_models.dart';
import '../services/parity_depth3b_stores.dart';

/// One jump target the sheet can offer.
class GlobalSearchDestination {
  const GlobalSearchDestination({
    required this.tabId,
    required this.label,
    required this.icon,
    this.keywords = '',
  });

  final String tabId;
  final String label;
  final IconData icon;

  /// Extra words the filter matches («نقاط» finds المكافآت).
  final String keywords;

  bool matches(String query) {
    final needle = query.trim().toLowerCase();
    if (needle.isEmpty) return true;
    return label.toLowerCase().contains(needle) ||
        keywords.toLowerCase().contains(needle) ||
        tabId.contains(needle);
  }
}

/// Opens the sheet; the callbacks route through the shell so navigation
/// stays the shell's business.
Future<void> showGlobalSearchSheet(
  BuildContext context, {
  required QuizSpaceRepository repository,
  required List<GlobalSearchDestination> destinations,
  required ValueChanged<String> onJumpToTab,
  required ValueChanged<QuizModel> onOpenQuiz,
  required ValueChanged<MemberSearchHit> onOpenMember,
}) {
  return QsSheet.show<void>(
    context,
    builder: (sheetContext) => GlobalSearchSheet(
      repository: repository,
      destinations: destinations,
      onJumpToTab: (tabId) {
        Navigator.of(sheetContext).pop();
        onJumpToTab(tabId);
      },
      onOpenQuiz: (quiz) {
        Navigator.of(sheetContext).pop();
        onOpenQuiz(quiz);
      },
      onOpenMember: (member) {
        Navigator.of(sheetContext).pop();
        onOpenMember(member);
      },
    ),
  );
}

class GlobalSearchSheet extends StatefulWidget {
  const GlobalSearchSheet({
    super.key,
    required this.repository,
    required this.destinations,
    required this.onJumpToTab,
    required this.onOpenQuiz,
    required this.onOpenMember,
    this.recentsStore = const RecentSearchesStore(),
  });

  final QuizSpaceRepository repository;
  final List<GlobalSearchDestination> destinations;
  final ValueChanged<String> onJumpToTab;
  final ValueChanged<QuizModel> onOpenQuiz;
  final ValueChanged<MemberSearchHit> onOpenMember;
  final RecentSearchesStore recentsStore;

  @override
  State<GlobalSearchSheet> createState() => _GlobalSearchSheetState();
}

class _GlobalSearchSheetState extends State<GlobalSearchSheet> {
  final _controller = TextEditingController();
  Timer? _debounce;
  int _requestSerial = 0;
  String _query = '';
  List<String> _recents = const [];
  List<QuizModel> _quizzes = const [];
  List<MemberSearchHit> _members = const [];
  bool _searching = false;
  String? _quizError;
  String? _memberError;

  @override
  void initState() {
    super.initState();
    _loadRecents();
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _controller.dispose();
    super.dispose();
  }

  Future<void> _loadRecents() async {
    final recents = await widget.recentsStore.load();
    if (!mounted) return;
    setState(() => _recents = recents);
  }

  void _onChanged(String value) {
    _debounce?.cancel();
    setState(() => _query = value);
    final query = value.trim();
    if (query.length < 2) {
      _requestSerial++;
      setState(() {
        _quizzes = const [];
        _members = const [];
        _searching = false;
        _quizError = null;
        _memberError = null;
      });
      return;
    }
    _debounce = Timer(const Duration(milliseconds: 350), () => _search(query));
  }

  Future<void> _search(String query) async {
    final serial = ++_requestSerial;
    setState(() {
      _searching = true;
      _quizError = null;
      _memberError = null;
    });
    // Two independent reads: one failing must not blank the other.
    final quizzesFuture = widget.repository
        .loadPublicQuizzes(search: query, limit: 8)
        .then((value) => (value, null as String?))
        .catchError((Object _) => (
              const <QuizModel>[],
              'تعذر البحث في الاختبارات دلوقتي. جرّب تاني.'
            ));
    final membersFuture = widget.repository
        .searchMembers(query)
        .then((value) => (value, null as String?))
        .catchError((Object _) => (
              const <MemberSearchHit>[],
              'تعذر البحث عن الأعضاء دلوقتي. جرّب تاني.'
            ));
    final (quizzes, quizError) = await quizzesFuture;
    final (members, memberError) = await membersFuture;
    if (!mounted || serial != _requestSerial) return;
    setState(() {
      _quizzes = quizzes;
      _members = members;
      _quizError = quizError;
      _memberError = memberError;
      _searching = false;
    });
  }

  Future<void> _remember(String query) async {
    final next = await widget.recentsStore.remember(query);
    if (!mounted) return;
    setState(() => _recents = next);
  }

  void _openQuiz(QuizModel quiz) {
    unawaited(_remember(_query));
    widget.onOpenQuiz(quiz);
  }

  void _openMember(MemberSearchHit member) {
    unawaited(_remember(_query));
    widget.onOpenMember(member);
  }

  @override
  Widget build(BuildContext context) {
    return GlobalSearchView(
      controller: _controller,
      query: _query,
      recents: _recents,
      destinations: widget.destinations
          .where((destination) => destination.matches(_query))
          .toList(growable: false),
      quizzes: _quizzes,
      members: _members,
      searching: _searching,
      quizError: _quizError,
      memberError: _memberError,
      onChanged: _onChanged,
      onSubmitted: (value) {
        if (value.trim().length >= 2) unawaited(_remember(value));
      },
      onRecentTap: (recent) {
        _controller.text = recent;
        _controller.selection = TextSelection.collapsed(offset: recent.length);
        _onChanged(recent);
      },
      onClearRecents: () async {
        await widget.recentsStore.clear();
        if (!mounted) return;
        setState(() => _recents = const []);
      },
      onJumpToTab: widget.onJumpToTab,
      onOpenQuiz: _openQuiz,
      onOpenMember: _openMember,
    );
  }
}

/// The sheet's pure view, so captures and tests render it without a
/// repository.
class GlobalSearchView extends StatelessWidget {
  const GlobalSearchView({
    super.key,
    required this.controller,
    required this.query,
    required this.recents,
    required this.destinations,
    required this.quizzes,
    required this.members,
    required this.searching,
    required this.onChanged,
    required this.onSubmitted,
    required this.onRecentTap,
    required this.onClearRecents,
    required this.onJumpToTab,
    required this.onOpenQuiz,
    required this.onOpenMember,
    this.quizError,
    this.memberError,
  });

  final TextEditingController controller;
  final String query;
  final List<String> recents;
  final List<GlobalSearchDestination> destinations;
  final List<QuizModel> quizzes;
  final List<MemberSearchHit> members;
  final bool searching;
  final String? quizError;
  final String? memberError;
  final ValueChanged<String> onChanged;
  final ValueChanged<String> onSubmitted;
  final ValueChanged<String> onRecentTap;
  final VoidCallback onClearRecents;
  final ValueChanged<String> onJumpToTab;
  final ValueChanged<QuizModel> onOpenQuiz;
  final ValueChanged<MemberSearchHit> onOpenMember;

  bool get _hasQuery => query.trim().length >= 2;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    return QsSheetSurface(
      child: Padding(
        padding: const EdgeInsetsDirectional.fromSTEB(
            QsSpace.page, 0, QsSpace.page, QsSpace.lg),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text('ابحث في QuizSpace', style: QsType.title(t)),
            const SizedBox(height: 4),
            Text('اختبار، عضو، أو أي مكان في التطبيق.', style: QsType.small(t)),
            const SizedBox(height: QsSpace.md),
            QsSearchField(
              controller: controller,
              hint: 'اسم اختبار، عضو، أو وجهة…',
              autofocus: true,
              onChanged: onChanged,
              onSubmitted: onSubmitted,
            ),
            if (!_hasQuery && recents.isNotEmpty) ...[
              const SizedBox(height: QsSpace.lg),
              Row(
                children: [
                  Expanded(
                    child: Text('عمليات بحث أخيرة', style: QsType.section(t)),
                  ),
                  TextButton(
                    onPressed: onClearRecents,
                    child: Text('مسح', style: QsType.small(t)),
                  ),
                ],
              ),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final recent in recents)
                    ActionChip(
                      avatar: const Icon(Icons.history_rounded, size: 16),
                      label: Text(recent),
                      onPressed: () => onRecentTap(recent),
                    ),
                ],
              ),
            ],
            if (searching) ...[
              const SizedBox(height: QsSpace.lg),
              const QsSkeletonBox(height: 54),
              const SizedBox(height: 10),
              const QsSkeletonBox(height: 54),
            ],
            if (_hasQuery && !searching) ...[
              const SizedBox(height: QsSpace.lg),
              Text('اختبارات', style: QsType.section(t)),
              const SizedBox(height: 8),
              if (quizError != null)
                _SearchNote(icon: Icons.cloud_off_rounded, text: quizError!)
              else if (quizzes.isEmpty)
                const _SearchNote(
                    icon: Icons.quiz_outlined,
                    text: 'مفيش اختبار عام مطابق. جرّب كلمة تانية.')
              else
                for (final quiz in quizzes)
                  _QuizHitRow(quiz: quiz, onTap: () => onOpenQuiz(quiz)),
              const SizedBox(height: QsSpace.lg),
              Text('أعضاء', style: QsType.section(t)),
              const SizedBox(height: 8),
              if (memberError != null)
                _SearchNote(icon: Icons.cloud_off_rounded, text: memberError!)
              else if (members.isEmpty)
                const _SearchNote(
                    icon: Icons.person_search_rounded,
                    text:
                        'مفيش عضو ظاهر بالاسم ده. اللي مخفيين ملفهم الاجتماعي مش بيظهروا في البحث.')
              else
                for (final member in members)
                  _MemberHitRow(
                      member: member, onTap: () => onOpenMember(member)),
            ],
            const SizedBox(height: QsSpace.lg),
            Text('روح لـ', style: QsType.section(t)),
            const SizedBox(height: 8),
            if (destinations.isEmpty)
              const _SearchNote(
                  icon: Icons.explore_off_rounded, text: 'مفيش وجهة بالاسم ده.')
            else
              for (final destination in destinations)
                _DestinationRow(
                  destination: destination,
                  onTap: () => onJumpToTab(destination.tabId),
                ),
          ],
        ),
      ),
    );
  }
}

class _SearchNote extends StatelessWidget {
  const _SearchNote({required this.icon, required this.text});

  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 18, color: t.inkFaint),
          const SizedBox(width: 8),
          Expanded(child: Text(text, style: QsType.small(t))),
        ],
      ),
    );
  }
}

class _QuizHitRow extends StatelessWidget {
  const _QuizHitRow({required this.quiz, required this.onTap});

  final QuizModel quiz;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    return ListTile(
      contentPadding: EdgeInsets.zero,
      leading: const QsIconTile(icon: Icons.quiz_rounded, size: 40),
      title: Text(quiz.title,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: QsType.cardTitle(t).copyWith(fontSize: 15)),
      subtitle: Text(
        [
          if (quiz.category.trim().isNotEmpty) quiz.category.trim(),
          if (quiz.creatorName.trim().isNotEmpty)
            'من ${quiz.creatorName.trim()}',
          '${quiz.totalPlays} حل',
        ].join(' · '),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: QsType.micro(t),
      ),
      trailing: Icon(Icons.chevron_left_rounded, color: t.inkFaint),
      onTap: onTap,
    );
  }
}

class _MemberHitRow extends StatelessWidget {
  const _MemberHitRow({required this.member, required this.onTap});

  final MemberSearchHit member;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    return ListTile(
      contentPadding: EdgeInsets.zero,
      leading: QsAvatar(
        photoUrl: member.photoUrl,
        name: member.name,
        radius: 20,
      ),
      title: Row(
        children: [
          Flexible(
            child: Text(
              member.name.isEmpty ? 'عضو QuizSpace' : member.name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: QsType.cardTitle(t).copyWith(fontSize: 15),
            ),
          ),
          if (member.isSelf) ...[
            const SizedBox(width: 6),
            const QsPill(label: 'أنت', tone: QsPillTone.neutral),
          ],
          if (member.isPremium) ...[
            const SizedBox(width: 6),
            const QsPill(label: 'بريميوم'),
          ],
        ],
      ),
      subtitle: member.customId.isEmpty
          ? null
          : QsBidiText('@${member.customId}', style: QsType.micro(t)),
      trailing: Icon(Icons.chevron_left_rounded, color: t.inkFaint),
      onTap: onTap,
    );
  }
}

class _DestinationRow extends StatelessWidget {
  const _DestinationRow({required this.destination, required this.onTap});

  final GlobalSearchDestination destination;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    return ListTile(
      contentPadding: EdgeInsets.zero,
      leading: QsIconTile(icon: destination.icon, size: 40),
      title: Text(destination.label,
          style: QsType.cardTitle(t).copyWith(fontSize: 15)),
      trailing: Icon(Icons.chevron_left_rounded, color: t.inkFaint),
      onTap: onTap,
    );
  }
}
