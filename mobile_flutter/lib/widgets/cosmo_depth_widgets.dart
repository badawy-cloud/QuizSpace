import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

import '../data/quizspace_repository.dart';
import '../design/qs_motion.dart';
import '../design/qs_tokens.dart';
import '../design/qs_widgets.dart';
import '../models/parity_depth3_models.dart';
import '../services/cosmo_pdf.dart';
import '../services/mobile_ai_service.dart';

/// Cosmo depth surfaces: the conversation list (new/rename/delete/archive/
/// search), memory settings + items, the generated-file card with its
/// chart, and the quiz-studio sheet. All paper/ink/brass, all fail-soft:
/// a refused read says so in Arabic and leaves the chat standing.

String _relativeDay(DateTime? when) {
  if (when == null) return '';
  final local = when.toLocal();
  final now = DateTime.now();
  final today = DateTime(now.year, now.month, now.day);
  final day = DateTime(local.year, local.month, local.day);
  final diff = today.difference(day).inDays;
  if (diff <= 0) return 'النهاردة';
  if (diff == 1) return 'امبارح';
  return '${local.day}/${local.month}/${local.year}';
}

/// The conversation list sheet. Returns the conversation to open, or null
/// when the member just closed it. [onNew] starts a fresh conversation.
Future<CosmoConversation?> showCosmoConversations(
  BuildContext context, {
  required QuizSpaceRepository repository,
  required String currentId,
  required VoidCallback onNew,
  VoidCallback? onCurrentDeleted,
}) {
  return QsSheet.show<CosmoConversation>(
    context,
    builder: (sheetContext) => Material(
      type: MaterialType.transparency,
      child: _ConversationsSheet(
        repository: repository,
        currentId: currentId,
        onNew: () {
          Navigator.of(sheetContext).pop();
          onNew();
        },
        onCurrentDeleted: onCurrentDeleted,
      ),
    ),
  );
}

class _ConversationsSheet extends StatefulWidget {
  const _ConversationsSheet({
    required this.repository,
    required this.currentId,
    required this.onNew,
    this.onCurrentDeleted,
  });

  final QuizSpaceRepository repository;
  final String currentId;
  final VoidCallback onNew;

  /// The conversation behind the sheet was deleted inside it, so the chat
  /// screen can stop writing into the deleted row.
  final VoidCallback? onCurrentDeleted;

  @override
  State<_ConversationsSheet> createState() => _ConversationsSheetState();
}

class _ConversationsSheetState extends State<_ConversationsSheet> {
  final _searchController = TextEditingController();
  List<CosmoConversation> _conversations = const [];
  List<CosmoSearchHit>? _hits;
  bool _loading = true;
  bool _searching = false;
  String? _error;

  /// Counted up at every search (and every clear), so a slower earlier
  /// query landing after a newer one cannot overwrite its results.
  int _searchSequence = 0;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final conversations = await widget.repository.loadCosmoConversations();
      if (!mounted) return;
      setState(() {
        _conversations = conversations;
        _loading = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = error is MobileSessionException
            ? error.message
            : 'تعذر تحميل محادثاتك دلوقتي. حاول مرة أخرى.';
      });
    }
  }

  Future<void> _search(String raw) async {
    final query = raw.trim();
    if (query.length < 2) {
      _searchSequence += 1;
      setState(() {
        _hits = null;
        _searching = false;
      });
      return;
    }
    final sequence = ++_searchSequence;
    setState(() {
      _searching = true;
      _error = null;
    });
    try {
      final hits = await widget.repository.searchCosmoContent(query);
      if (!mounted || sequence != _searchSequence) return;
      setState(() {
        _hits = hits;
        _searching = false;
      });
    } catch (error) {
      if (!mounted || sequence != _searchSequence) return;
      setState(() {
        _searching = false;
        _error = error is MobileSessionException
            ? error.message
            : 'تعذر البحث في محادثاتك دلوقتي. حاول مرة أخرى.';
      });
    }
  }

  Future<void> _rename(CosmoConversation conversation) async {
    final controller = TextEditingController(text: conversation.title);
    final title = await QsDialog.show<String>(
      context,
      builder: (dialogContext) => Material(
        type: MaterialType.transparency,
        child: Padding(
          padding: const EdgeInsets.all(QsSpace.page),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text('إعادة تسمية المحادثة',
                  style: QsType.cardTitle(dialogContext.qs)),
              const SizedBox(height: QsSpace.md),
              TextField(
                controller: controller,
                autofocus: true,
                maxLength: 120,
                decoration: const InputDecoration(
                  labelText: 'اسم المحادثة',
                  counterText: '',
                ),
              ),
              const SizedBox(height: QsSpace.md),
              QsPrimaryButton(
                label: 'حفظ الاسم',
                icon: Icons.check_rounded,
                onPressed: () =>
                    Navigator.of(dialogContext).pop(controller.text.trim()),
              ),
            ],
          ),
        ),
      ),
    );
    controller.dispose();
    if (title == null || title.isEmpty || title == conversation.title) return;
    try {
      await widget.repository.renameCosmoConversation(conversation.id, title);
      if (!mounted) return;
      setState(() {
        _conversations = [
          for (final item in _conversations)
            item.id == conversation.id ? item.copyWith(title: title) : item,
        ];
      });
    } catch (error) {
      if (!mounted) return;
      setState(() => _error = error is MobileSessionException
          ? error.message
          : 'تعذر إعادة تسمية المحادثة دلوقتي.');
    }
  }

  Future<void> _toggleArchive(CosmoConversation conversation) async {
    try {
      await widget.repository.archiveCosmoConversation(conversation.id,
          archived: !conversation.archived);
      if (!mounted) return;
      setState(() {
        _conversations = [
          for (final item in _conversations)
            item.id == conversation.id
                ? item.copyWith(archived: !conversation.archived)
                : item,
        ];
      });
    } catch (error) {
      if (!mounted) return;
      setState(() => _error = error is MobileSessionException
          ? error.message
          : 'تعذر تحديث أرشيف المحادثة دلوقتي.');
    }
  }

  Future<void> _delete(CosmoConversation conversation) async {
    final confirmed = await QsDialog.show<bool>(
      context,
      builder: (dialogContext) => Material(
        type: MaterialType.transparency,
        child: Padding(
          padding: const EdgeInsets.all(QsSpace.page),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text('حذف المحادثة؟', style: QsType.cardTitle(dialogContext.qs)),
              const SizedBox(height: QsSpace.sm),
              Text(
                '«${conversation.title}» هتتمسح من قائمتك على التطبيق والموقع. مفيش تراجع بعد الحذف.',
                style: QsType.small(dialogContext.qs).copyWith(height: 1.6),
              ),
              const SizedBox(height: QsSpace.md),
              QsPrimaryButton(
                label: 'احذف المحادثة',
                icon: Icons.delete_outline_rounded,
                onPressed: () => Navigator.of(dialogContext).pop(true),
              ),
              const SizedBox(height: QsSpace.sm),
              QsGhostButton(
                label: 'إلغاء',
                onPressed: () => Navigator.of(dialogContext).pop(false),
              ),
            ],
          ),
        ),
      ),
    );
    if (confirmed != true) return;
    try {
      await widget.repository.deleteCosmoConversation(conversation.id);
      if (!mounted) return;
      setState(() {
        _conversations = _conversations
            .where((item) => item.id != conversation.id)
            .toList(growable: false);
        _hits = _hits
            ?.where((hit) => hit.conversationId != conversation.id)
            .toList(growable: false);
      });
      if (conversation.id == widget.currentId) {
        widget.onCurrentDeleted?.call();
      }
    } catch (error) {
      if (!mounted) return;
      setState(() => _error = error is MobileSessionException
          ? error.message
          : 'تعذر حذف المحادثة دلوقتي.');
    }
  }

  @override
  Widget build(BuildContext context) {
    final active =
        _conversations.where((item) => !item.archived).toList(growable: false);
    final archived =
        _conversations.where((item) => item.archived).toList(growable: false);
    return CosmoConversationsView(
      loading: _loading,
      searching: _searching,
      error: _error,
      active: active,
      archived: archived,
      hits: _hits,
      currentId: widget.currentId,
      searchController: _searchController,
      onSearch: _search,
      onNew: widget.onNew,
      onOpen: (conversation) => Navigator.of(context).pop(conversation),
      onOpenHit: (hit) => Navigator.of(context).pop(
        CosmoConversation(id: hit.conversationId, title: hit.title),
      ),
      onRename: _rename,
      onToggleArchive: _toggleArchive,
      onDelete: _delete,
      onRetry: _load,
    );
  }
}

/// Pure conversation-list view for the capture harness and tests.
class CosmoConversationsView extends StatelessWidget {
  const CosmoConversationsView({
    super.key,
    required this.loading,
    required this.searching,
    required this.error,
    required this.active,
    required this.archived,
    required this.hits,
    required this.currentId,
    required this.searchController,
    required this.onSearch,
    required this.onNew,
    required this.onOpen,
    required this.onOpenHit,
    required this.onRename,
    required this.onToggleArchive,
    required this.onDelete,
    required this.onRetry,
  });

  final bool loading;
  final bool searching;
  final String? error;
  final List<CosmoConversation> active;
  final List<CosmoConversation> archived;
  final List<CosmoSearchHit>? hits;
  final String currentId;
  final TextEditingController searchController;
  final ValueChanged<String> onSearch;
  final VoidCallback onNew;
  final ValueChanged<CosmoConversation> onOpen;
  final ValueChanged<CosmoSearchHit> onOpenHit;
  final ValueChanged<CosmoConversation> onRename;
  final ValueChanged<CosmoConversation> onToggleArchive;
  final ValueChanged<CosmoConversation> onDelete;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    return ConstrainedBox(
      constraints: BoxConstraints(
        maxHeight: MediaQuery.sizeOf(context).height * 0.82,
      ),
      child: Padding(
        padding: const EdgeInsetsDirectional.fromSTEB(
            QsSpace.page, QsSpace.sm, QsSpace.page, QsSpace.lg),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text('محادثات Cosmo', style: QsType.cardTitle(t)),
                ),
                QsPressable(
                  borderRadius: QsRadius.chip,
                  semanticLabel: 'محادثة جديدة',
                  onTap: onNew,
                  child: Container(
                    constraints: const BoxConstraints(minHeight: 44),
                    padding: const EdgeInsets.symmetric(horizontal: 14),
                    decoration: BoxDecoration(
                      color: t.primaryFill,
                      borderRadius: BorderRadius.circular(QsRadius.chip),
                      border: Border.all(color: t.brass),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.add_rounded, size: 18, color: t.onPrimary),
                        const SizedBox(width: 4),
                        Text('محادثة جديدة',
                            style: QsType.micro(t).copyWith(
                                color: t.onPrimary,
                                fontWeight: FontWeight.w800)),
                      ],
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: QsSpace.md),
            TextField(
              controller: searchController,
              textInputAction: TextInputAction.search,
              onSubmitted: onSearch,
              onChanged: (value) {
                if (value.trim().length < 2) onSearch(value);
              },
              decoration: InputDecoration(
                labelText: 'ابحث في كلام محادثاتك',
                hintText: 'كلمة قلتها أو قالها Cosmo…',
                prefixIcon: const Icon(Icons.search_rounded),
                suffixIcon: searching
                    ? const Padding(
                        padding: EdgeInsets.all(14),
                        child: SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        ),
                      )
                    : null,
              ),
            ),
            const SizedBox(height: QsSpace.md),
            Flexible(
              child: loading
                  ? const QsCatalogSkeleton(cards: 3, label: 'بنجهّز محادثاتك…')
                  : error != null && active.isEmpty && archived.isEmpty
                      ? QsErrorState(
                          title: 'تعذّر تحميل المحادثات',
                          body: error!,
                          onRetry: onRetry,
                        )
                      : ListView(
                          shrinkWrap: true,
                          children: [
                            if (error != null) ...[
                              _SheetError(message: error!),
                              const SizedBox(height: QsSpace.sm),
                            ],
                            if (hits != null) ...[
                              Text('نتائج البحث',
                                  style: QsType.cardTitle(t)
                                      .copyWith(fontSize: 15)),
                              const SizedBox(height: QsSpace.sm),
                              if (hits!.isEmpty)
                                Text(
                                  'مفيش محادثة فيها الكلمة دي. جرّب كلمة تانية.',
                                  style: QsType.small(t),
                                ),
                              for (final hit in hits!)
                                _HitTile(hit: hit, onTap: () => onOpenHit(hit)),
                            ] else ...[
                              if (active.isEmpty && archived.isEmpty)
                                Text(
                                  'لسه مفيش محادثات محفوظة. ابدأ محادثة وهتلاقيها هنا وعلى الموقع.',
                                  style: QsType.small(t).copyWith(height: 1.6),
                                ),
                              for (final conversation in active)
                                _ConversationTile(
                                  conversation: conversation,
                                  current: conversation.id == currentId,
                                  onOpen: () => onOpen(conversation),
                                  onRename: () => onRename(conversation),
                                  onToggleArchive: () =>
                                      onToggleArchive(conversation),
                                  onDelete: () => onDelete(conversation),
                                ),
                              if (archived.isNotEmpty) ...[
                                const SizedBox(height: QsSpace.md),
                                Text('الأرشيف',
                                    style: QsType.cardTitle(t)
                                        .copyWith(fontSize: 15)),
                                const SizedBox(height: QsSpace.sm),
                                for (final conversation in archived)
                                  _ConversationTile(
                                    conversation: conversation,
                                    current: conversation.id == currentId,
                                    onOpen: () => onOpen(conversation),
                                    onRename: () => onRename(conversation),
                                    onToggleArchive: () =>
                                        onToggleArchive(conversation),
                                    onDelete: () => onDelete(conversation),
                                  ),
                              ],
                            ],
                          ],
                        ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ConversationTile extends StatelessWidget {
  const _ConversationTile({
    required this.conversation,
    required this.current,
    required this.onOpen,
    required this.onRename,
    required this.onToggleArchive,
    required this.onDelete,
  });

  final CosmoConversation conversation;
  final bool current;
  final VoidCallback onOpen;
  final VoidCallback onRename;
  final VoidCallback onToggleArchive;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    return Padding(
      padding: const EdgeInsets.only(bottom: QsSpace.sm),
      child: Container(
        decoration: BoxDecoration(
          color: current ? t.paperDeep : t.paperRaised,
          borderRadius: BorderRadius.circular(QsRadius.tile),
          border: Border.all(color: current ? t.brass : t.lineStrong),
        ),
        child: Row(
          children: [
            Expanded(
              child: QsPressable(
                borderRadius: QsRadius.tile,
                semanticLabel: 'افتح محادثة ${conversation.title}',
                onTap: onOpen,
                child: Container(
                  constraints: const BoxConstraints(minHeight: 56),
                  padding: const EdgeInsets.symmetric(
                      horizontal: QsSpace.md, vertical: QsSpace.sm),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Text(
                        conversation.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: QsType.body(t)
                            .copyWith(fontWeight: FontWeight.w800),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        [
                          if (current) 'المحادثة الحالية',
                          if (conversation.archived) 'في الأرشيف',
                          _relativeDay(conversation.lastMessageAt ??
                              conversation.updatedAt),
                        ].where((part) => part.isNotEmpty).join(' · '),
                        style: QsType.micro(t),
                      ),
                    ],
                  ),
                ),
              ),
            ),
            PopupMenuButton<String>(
              tooltip: 'إجراءات المحادثة',
              icon: Icon(Icons.more_vert_rounded, color: t.inkSoft),
              onSelected: (value) {
                switch (value) {
                  case 'rename':
                    onRename();
                  case 'archive':
                    onToggleArchive();
                  case 'delete':
                    onDelete();
                }
              },
              itemBuilder: (context) => [
                const PopupMenuItem(
                  value: 'rename',
                  child: ListTile(
                    leading: Icon(Icons.edit_outlined),
                    title: Text('إعادة تسمية'),
                  ),
                ),
                PopupMenuItem(
                  value: 'archive',
                  child: ListTile(
                    leading: Icon(conversation.archived
                        ? Icons.unarchive_outlined
                        : Icons.archive_outlined),
                    title: Text(
                        conversation.archived ? 'إخراج من الأرشيف' : 'أرشفة'),
                  ),
                ),
                const PopupMenuItem(
                  value: 'delete',
                  child: ListTile(
                    leading: Icon(Icons.delete_outline_rounded),
                    title: Text('حذف'),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _HitTile extends StatelessWidget {
  const _HitTile({required this.hit, required this.onTap});

  final CosmoSearchHit hit;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    return Padding(
      padding: const EdgeInsets.only(bottom: QsSpace.sm),
      child: QsPressable(
        borderRadius: QsRadius.tile,
        semanticLabel: 'افتح ${hit.title}',
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.all(QsSpace.md),
          decoration: BoxDecoration(
            color: t.paperRaised,
            borderRadius: BorderRadius.circular(QsRadius.tile),
            border: Border.all(color: t.lineStrong),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      hit.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style:
                          QsType.body(t).copyWith(fontWeight: FontWeight.w800),
                    ),
                  ),
                  Text(_relativeDay(hit.createdAt), style: QsType.micro(t)),
                ],
              ),
              const SizedBox(height: 4),
              QsBidiText(
                hit.snippet,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: QsType.small(t),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// The memory sheet: settings switches + the remembered items with delete.
Future<void> showCosmoMemory(
  BuildContext context, {
  required QuizSpaceRepository repository,
}) {
  return QsSheet.show<void>(
    context,
    builder: (_) => Material(
        type: MaterialType.transparency,
        child: _MemorySheet(repository: repository)),
  );
}

class _MemorySheet extends StatefulWidget {
  const _MemorySheet({required this.repository});

  final QuizSpaceRepository repository;

  @override
  State<_MemorySheet> createState() => _MemorySheetState();
}

class _MemorySheetState extends State<_MemorySheet> {
  CosmoMemorySettings _settings = const CosmoMemorySettings();
  List<CosmoMemoryItem> _items = const [];
  bool _loading = true;
  bool _saving = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final settings = await widget.repository.loadCosmoMemorySettings();
      final items = await widget.repository.loadCosmoMemoryItems();
      if (!mounted) return;
      setState(() {
        _settings = settings;
        _items = items;
        _loading = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = error is MobileSessionException
            ? error.message
            : 'تعذر تحميل ذاكرة Cosmo دلوقتي. حاول مرة أخرى.';
      });
    }
  }

  Future<void> _save(CosmoMemorySettings next) async {
    final previous = _settings;
    setState(() {
      _settings = next;
      _saving = true;
      _error = null;
    });
    try {
      final saved = await widget.repository.saveCosmoMemorySettings(next);
      if (!mounted) return;
      setState(() {
        _settings = saved;
        _saving = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _settings = previous;
        _saving = false;
        _error = error is MobileSessionException
            ? error.message
            : 'تعذر حفظ إعدادات الذاكرة دلوقتي.';
      });
    }
  }

  Future<void> _deleteItem(CosmoMemoryItem item) async {
    try {
      await widget.repository.deleteCosmoMemoryItem(item.id);
      if (!mounted) return;
      setState(() {
        _items = _items.where((entry) => entry.id != item.id).toList();
      });
    } catch (error) {
      if (!mounted) return;
      setState(() => _error = error is MobileSessionException
          ? error.message
          : 'تعذر حذف الذاكرة دي دلوقتي.');
    }
  }

  @override
  Widget build(BuildContext context) {
    return CosmoMemoryView(
      loading: _loading,
      saving: _saving,
      error: _error,
      settings: _settings,
      items: _items,
      onChanged: _save,
      onDeleteItem: _deleteItem,
      onRetry: _load,
    );
  }
}

/// Pure memory view for the capture harness and tests.
class CosmoMemoryView extends StatelessWidget {
  const CosmoMemoryView({
    super.key,
    required this.loading,
    required this.saving,
    required this.error,
    required this.settings,
    required this.items,
    required this.onChanged,
    required this.onDeleteItem,
    required this.onRetry,
  });

  final bool loading;
  final bool saving;
  final String? error;
  final CosmoMemorySettings settings;
  final List<CosmoMemoryItem> items;
  final ValueChanged<CosmoMemorySettings> onChanged;
  final ValueChanged<CosmoMemoryItem> onDeleteItem;
  final VoidCallback onRetry;

  static const _retentionChoices = <(String, int?)>[
    ('من غير حد', null),
    ('٣٠ يوم', 30),
    ('٩٠ يوم', 90),
    ('سنة', 365),
  ];

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    return ConstrainedBox(
      constraints: BoxConstraints(
        maxHeight: MediaQuery.sizeOf(context).height * 0.82,
      ),
      child: Padding(
        padding: const EdgeInsetsDirectional.fromSTEB(
            QsSpace.page, QsSpace.sm, QsSpace.page, QsSpace.lg),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text('ذاكرة Cosmo', style: QsType.cardTitle(t)),
            const SizedBox(height: 4),
            Text(
              'اللي Cosmo يفتكره عنك بين المحادثات، على التطبيق والموقع. أنت اللي بتتحكم فيه وتمسح منه اللي يعجبك.',
              style: QsType.small(t).copyWith(height: 1.6),
            ),
            const SizedBox(height: QsSpace.md),
            Flexible(
              child: loading
                  ? const QsCatalogSkeleton(
                      cards: 2, label: 'بنجهّز ذاكرة Cosmo…')
                  : error != null && items.isEmpty && !settings.enabled
                      ? QsErrorState(
                          title: 'تعذّر تحميل الذاكرة',
                          body: error!,
                          onRetry: onRetry,
                        )
                      : ListView(
                          shrinkWrap: true,
                          children: [
                            if (error != null) ...[
                              _SheetError(message: error!),
                              const SizedBox(height: QsSpace.sm),
                            ],
                            _MemorySwitch(
                              title: 'تفعيل الذاكرة',
                              body:
                                  'Cosmo يستخدم اللي افتكره عنك عشان يرد عليك بشكل يناسبك.',
                              value: settings.enabled,
                              enabled: !saving,
                              onChanged: (value) =>
                                  onChanged(settings.copyWith(enabled: value)),
                            ),
                            _MemorySwitch(
                              title: 'الالتقاط التلقائي',
                              body:
                                  'Cosmo يفتكر تلقائيًا الحاجات المفيدة من كلامك، زي هدفك أو مادتك المفضلة.',
                              value: settings.autoCaptureEnabled,
                              enabled: !saving && settings.enabled,
                              onChanged: (value) => onChanged(
                                  settings.copyWith(autoCaptureEnabled: value)),
                            ),
                            _MemorySwitch(
                              title: 'حماية المعلومات الحساسة',
                              body:
                                  'Cosmo ميلتقطش المعلومات الحساسة في الذاكرة أبدًا.',
                              value: settings.sensitiveCaptureDisabled,
                              enabled: !saving,
                              onChanged: (value) => onChanged(settings.copyWith(
                                  sensitiveCaptureDisabled: value)),
                            ),
                            const SizedBox(height: QsSpace.md),
                            Text('مدة الاحتفاظ بالذاكرة',
                                style:
                                    QsType.cardTitle(t).copyWith(fontSize: 15)),
                            const SizedBox(height: QsSpace.sm),
                            Wrap(
                              spacing: QsSpace.sm,
                              runSpacing: QsSpace.sm,
                              children: [
                                for (final choice in _retentionChoices)
                                  _RetentionChip(
                                    label: choice.$1,
                                    selected:
                                        settings.retentionDays == choice.$2,
                                    onTap: saving
                                        ? null
                                        : () => onChanged(choice.$2 == null
                                            ? settings.copyWith(
                                                clearRetention: true)
                                            : settings.copyWith(
                                                retentionDays: choice.$2)),
                                  ),
                              ],
                            ),
                            const SizedBox(height: QsSpace.lg),
                            Text('اللي Cosmo فاكره عنك',
                                style:
                                    QsType.cardTitle(t).copyWith(fontSize: 15)),
                            const SizedBox(height: QsSpace.sm),
                            if (items.isEmpty)
                              Text(
                                settings.enabled
                                    ? 'لسه مفيش حاجة محفوظة. كلم Cosmo وهيبدأ يفتكر اللي يفيدك.'
                                    : 'الذاكرة مقفولة، فمفيش حاجة بتتحفظ. فعّلها من فوق لو عايز Cosmo يفتكرك.',
                                style: QsType.small(t).copyWith(height: 1.6),
                              ),
                            for (final item in items)
                              _MemoryItemTile(
                                item: item,
                                onDelete: () => onDeleteItem(item),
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

class _MemorySwitch extends StatelessWidget {
  const _MemorySwitch({
    required this.title,
    required this.body,
    required this.value,
    required this.enabled,
    required this.onChanged,
  });

  final String title;
  final String body;
  final bool value;
  final bool enabled;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    return Padding(
      padding: const EdgeInsets.only(bottom: QsSpace.sm),
      child: Container(
        padding: const EdgeInsets.symmetric(
            horizontal: QsSpace.md, vertical: QsSpace.sm),
        decoration: BoxDecoration(
          color: t.paperRaised,
          borderRadius: BorderRadius.circular(QsRadius.tile),
          border: Border.all(color: t.lineStrong),
        ),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title,
                      style:
                          QsType.body(t).copyWith(fontWeight: FontWeight.w800)),
                  const SizedBox(height: 2),
                  Text(body, style: QsType.small(t).copyWith(height: 1.5)),
                ],
              ),
            ),
            const SizedBox(width: QsSpace.sm),
            Switch(
              value: value,
              onChanged: enabled ? onChanged : null,
            ),
          ],
        ),
      ),
    );
  }
}

class _RetentionChip extends StatelessWidget {
  const _RetentionChip({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    return Semantics(
      button: true,
      selected: selected,
      label: label,
      child: QsPressable(
        borderRadius: QsRadius.chip,
        semanticLabel: label,
        onTap: onTap,
        child: AnimatedContainer(
          duration: QsMotion.tabSwitch,
          constraints: const BoxConstraints(minHeight: 44, minWidth: 44),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
          decoration: BoxDecoration(
            color: selected ? t.primaryFill : t.paperRaised,
            borderRadius: BorderRadius.circular(QsRadius.chip),
            border: Border.all(color: selected ? t.brass : t.lineStrong),
          ),
          child: Text(
            label,
            style: QsType.micro(t).copyWith(
              fontSize: 12.5,
              fontWeight: FontWeight.w800,
              color: selected ? t.onPrimary : t.ink,
            ),
          ),
        ),
      ),
    );
  }
}

class _MemoryItemTile extends StatelessWidget {
  const _MemoryItemTile({required this.item, required this.onDelete});

  final CosmoMemoryItem item;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    return Padding(
      padding: const EdgeInsets.only(bottom: QsSpace.sm),
      child: Container(
        padding: const EdgeInsetsDirectional.fromSTEB(
            QsSpace.md, QsSpace.sm, QsSpace.sm, QsSpace.sm),
        decoration: BoxDecoration(
          color: t.paperRaised,
          borderRadius: BorderRadius.circular(QsRadius.tile),
          border: Border.all(color: t.lineStrong),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  QsPill(label: item.categoryLabel),
                  const SizedBox(height: 6),
                  QsBidiText(item.content,
                      style: QsType.body(t).copyWith(height: 1.6)),
                ],
              ),
            ),
            QsPressable(
              borderRadius: 999,
              semanticLabel: 'امسح الذاكرة دي',
              onTap: onDelete,
              child: Container(
                width: 44,
                height: 44,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  border: Border.all(color: t.lineStrong),
                ),
                child: Icon(Icons.delete_outline_rounded,
                    size: 19, color: t.brick),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// A generated file Cosmo made, with download/save/copy as the platform
/// allows: a live server link opens externally, text content saves to the
/// app documents folder and copies, and a chart draws natively.
class CosmoFileCard extends StatefulWidget {
  const CosmoFileCard({super.key, required this.file});

  final CosmoFileAction file;

  @override
  State<CosmoFileCard> createState() => _CosmoFileCardState();
}

class _CosmoFileCardState extends State<CosmoFileCard> {
  bool _busy = false;
  String? _note;

  @override
  void didUpdateWidget(CosmoFileCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    // The message list reuses this state by position across conversations:
    // a different file must not inherit the previous card's busy/note, and
    // a download still in flight for it must not report onto this card.
    if (!identical(oldWidget.file, widget.file)) {
      _busy = false;
      _note = null;
    }
  }

  bool _stillThisFile(CosmoFileAction file) =>
      mounted && identical(widget.file, file);

  Future<void> _download() async {
    final file = widget.file;
    if (_busy) return;
    setState(() {
      _busy = true;
      _note = null;
    });
    try {
      if (file.linkLive) {
        final opened = await launchUrl(
          Uri.parse(file.linkUrl!),
          mode: LaunchMode.externalApplication,
        );
        if (!_stillThisFile(file)) return;
        setState(() {
          _busy = false;
          _note = opened
              ? 'الملف اتفتح بره التطبيق عشان تنزّله.'
              : 'تعذر فتح رابط الملف. انسخ المحتوى بدل كده.';
        });
        return;
      }
      // A PDF with its content on the phone is drawn here as the styled
      // document (cover, contents, coloured sections), not saved as text.
      if (file.format.toLowerCase() == 'pdf' &&
          file.content.trim().isNotEmpty) {
        final saved = await saveCosmoStyledPdf(
          title: file.title,
          markdown: file.content,
        );
        if (!_stillThisFile(file)) return;
        setState(() {
          _busy = false;
          _note = saved == null
              ? 'مفيش ملف اتحفظ. اضغط تاني واختار مكان الحفظ.'
              : 'اتحفظ «${saved.split('/').last}» في المكان اللي اخترته، PDF ملوّن جاهز للمذاكرة والطباعة.';
        });
        return;
      }
      final text = file.savableText;
      if (text.isEmpty) {
        setState(() {
          _busy = false;
          _note = 'رابط الملف انتهى بعد ساعة. اطلب من Cosmo يعمله تاني.';
        });
        return;
      }
      final saved = await FilePicker.saveFile(
        dialogTitle: 'احفظ الملف',
        fileName: file.fileName,
        bytes: Uint8List.fromList(utf8.encode(text)),
      );
      if (!_stillThisFile(file)) return;
      setState(() {
        _busy = false;
        _note = saved == null
            ? 'مفيش ملف اتحفظ. اضغط تاني واختار مكان الحفظ.'
            : 'اتحفظ «${saved.split('/').last}» في المكان اللي اخترته.';
      });
    } catch (_) {
      if (!_stillThisFile(file)) return;
      setState(() {
        _busy = false;
        _note = 'تعذر حفظ الملف دلوقتي. انسخ المحتوى بدل كده.';
      });
    }
  }

  Future<void> _copy() async {
    final file = widget.file;
    final text = file.savableText;
    if (text.isEmpty) {
      setState(() => _note = 'مفيش محتوى يتنسخ، الملف ده ورا رابط التنزيل بس.');
      return;
    }
    await Clipboard.setData(ClipboardData(text: text));
    if (!_stillThisFile(file)) return;
    setState(() => _note = 'اتنسخ محتوى الملف.');
  }

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    final file = widget.file;
    return Container(
      margin: const EdgeInsets.only(top: QsSpace.sm),
      padding: const EdgeInsets.all(QsSpace.md),
      decoration: BoxDecoration(
        color: t.paper,
        borderRadius: BorderRadius.circular(QsRadius.tile),
        border: Border.all(color: t.brass),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              QsIconTile(
                icon: file.chart != null
                    ? Icons.bar_chart_rounded
                    : Icons.description_outlined,
                size: 38,
              ),
              const SizedBox(width: QsSpace.sm),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    QsBidiText(
                      file.title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style:
                          QsType.body(t).copyWith(fontWeight: FontWeight.w800),
                    ),
                    Text(
                      file.linkLive
                          ? 'ملف ${file.format.toUpperCase()} · الرابط صالح ساعة'
                          : 'ملف ${file.format.toUpperCase()}',
                      style: QsType.micro(t),
                    ),
                  ],
                ),
              ),
            ],
          ),
          if (file.chart != null) ...[
            const SizedBox(height: QsSpace.md),
            CosmoChartView(spec: file.chart!),
          ],
          const SizedBox(height: QsSpace.md),
          Row(
            children: [
              Expanded(
                child: QsPrimaryButton(
                  label: _busy
                      ? 'بنجهّز الملف…'
                      : file.format.toLowerCase() == 'pdf' &&
                              file.content.trim().isNotEmpty &&
                              !file.linkLive
                          ? 'تحميل PDF'
                          : 'حفظ الملف',
                  icon: _busy ? null : Icons.download_rounded,
                  busy: _busy,
                  height: 48,
                  onPressed: _busy ? null : _download,
                ),
              ),
              const SizedBox(width: QsSpace.sm),
              Expanded(
                child: QsGhostButton(
                  label: 'نسخ المحتوى',
                  icon: Icons.copy_rounded,
                  height: 48,
                  onPressed: _copy,
                ),
              ),
            ],
          ),
          if (_note != null) ...[
            const SizedBox(height: QsSpace.sm),
            Text(_note!, style: QsType.micro(t).copyWith(color: t.inkSoft)),
          ],
        ],
      ),
    );
  }
}

/// How the image card asks after its job. The app's real service in the
/// app, a stand-in in a test, so the square can be driven without a
/// network.
typedef CosmoImageJobPoller = Future<CosmoImageJobResult> Function(
  CosmoImageAction image,
);

/// A picture Cosmo generated, in its square: a preparing state while the
/// job runs, the picture itself when it lands, and the original behind
/// the download button — opened externally, the same door a generated
/// file's live link takes. Polling follows the web card: first ask after
/// three seconds, then every five, forty tries before it gives up and
/// says so.
class CosmoImageCard extends StatefulWidget {
  const CosmoImageCard({
    super.key,
    required this.image,
    this.poller,
    this.opener,
    this.firstPollDelay = const Duration(seconds: 3),
    this.pollInterval = const Duration(seconds: 5),
    this.maxTries = 40,
  });

  final CosmoImageAction image;
  final CosmoImageJobPoller? poller;

  /// Opens the original for download. Null in the app, where the link
  /// opens externally the way a file card's does.
  final Future<bool> Function(String url)? opener;
  final Duration firstPollDelay;
  final Duration pollInterval;
  final int maxTries;

  @override
  State<CosmoImageCard> createState() => _CosmoImageCardState();
}

class _CosmoImageCardState extends State<CosmoImageCard> {
  /// One service for the card's whole life, so its polls share the
  /// session token it keeps instead of minting one per ask.
  late final MobileAiService _service = MobileAiService();
  Timer? _timer;
  int _tries = 0;
  CosmoImageJobStatus _status = CosmoImageJobStatus.processing;
  String? _url;
  bool _downloading = false;
  String? _note;

  /// Counted up whenever the card's job changes, so a poll still in flight
  /// for the previous picture cannot fill this square with its result when
  /// the message list reuses the state for another conversation's card.
  int _pollGeneration = 0;

  @override
  void initState() {
    super.initState();
    _begin(_pollGeneration);
  }

  @override
  void didUpdateWidget(CosmoImageCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.image.jobId != widget.image.jobId ||
        oldWidget.image.keyIndex != widget.image.keyIndex) {
      _timer?.cancel();
      _tries = 0;
      _note = null;
      _downloading = false;
      _begin(++_pollGeneration);
      return;
    }
    // Same job, but the finished address arrived with the update (a
    // restored card): draw it instead of polling for what is already here.
    final ready = widget.image.readyUrl;
    if (ready != null && ready != _url) {
      _timer?.cancel();
      _pollGeneration += 1;
      _status = CosmoImageJobStatus.succeeded;
      _url = ready;
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  /// A finished picture already in hand draws at once; anything else —
  /// a fresh job, or a restored card whose link died — asks the job.
  void _begin(int generation) {
    final ready = widget.image.readyUrl;
    if (ready != null) {
      _status = CosmoImageJobStatus.succeeded;
      _url = ready;
      return;
    }
    _status = CosmoImageJobStatus.processing;
    _url = null;
    _timer = Timer(widget.firstPollDelay, () => _poll(generation));
  }

  Future<void> _poll(int generation) async {
    if (!mounted || generation != _pollGeneration) return;
    _tries += 1;
    CosmoImageJobResult? result;
    try {
      result = await (widget.poller ?? _service.pollCosmoImageJob)(
        widget.image,
      );
    } catch (_) {
      // A refused or unreachable ask is not the picture failing; the web
      // card keeps asking until its tries run out, and so does this one.
      result = null;
    }
    if (!mounted || generation != _pollGeneration) return;
    if (result != null &&
        result.status == CosmoImageJobStatus.succeeded &&
        result.imageUrl != null) {
      setState(() {
        _status = CosmoImageJobStatus.succeeded;
        _url = result!.imageUrl;
      });
      return;
    }
    if (result != null &&
        (result.status == CosmoImageJobStatus.failed ||
            result.status == CosmoImageJobStatus.blocked)) {
      setState(() => _status = result!.status);
      return;
    }
    if (_tries >= widget.maxTries) {
      setState(() => _status = CosmoImageJobStatus.failed);
      return;
    }
    _timer = Timer(widget.pollInterval, () => _poll(generation));
  }

  Future<void> _download() async {
    final url = _url;
    final generation = _pollGeneration;
    if (url == null || _downloading) return;
    setState(() {
      _downloading = true;
      _note = null;
    });
    var opened = false;
    try {
      opened =
          await (widget.opener ??
              (String target) => launchUrl(
                Uri.parse(target),
                mode: LaunchMode.externalApplication,
              ))(url);
    } catch (_) {
      opened = false;
    }
    if (!mounted || generation != _pollGeneration) return;
    setState(() {
      _downloading = false;
      _note = opened
          ? 'الصورة اتفتحت بره التطبيق عشان تنزّلها بالأصلية.'
          : 'تعذر فتح الصورة الأصلية. جرّب تاني.';
    });
  }

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    final caption = widget.image.caption.trim();
    return Container(
      margin: const EdgeInsets.only(top: QsSpace.sm),
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: t.paper,
        borderRadius: BorderRadius.circular(QsRadius.tile),
        border: Border.all(color: t.brass),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          AspectRatio(
            aspectRatio: 1,
            child: switch (_status) {
              CosmoImageJobStatus.processing => _ImageSquareNotice(
                icon: null,
                message: 'بجهّز الصورة دلوقتي... ممكن تاخد دقيقة',
              ),
              CosmoImageJobStatus.blocked => const _ImageSquareNotice(
                icon: Icons.block_outlined,
                message: 'الصورة اترفضت لأسباب أمان، جرّب وصفًا مختلفًا',
              ),
              CosmoImageJobStatus.failed => const _ImageSquareNotice(
                icon: Icons.image_not_supported_outlined,
                message: 'ما قدرتش أولّد الصورة، جرّب تاني',
              ),
              CosmoImageJobStatus.succeeded => Image.network(
                _url!,
                fit: BoxFit.cover,
                // The square is drawn from the original's address; the
                // decode is held near phone width so a large picture
                // does not sit in memory at full size.
                cacheWidth: 1080,
                semanticLabel: caption.isEmpty ? 'صورة من Cosmo' : caption,
                loadingBuilder: (context, child, progress) => progress == null
                    ? child
                    : const _ImageSquareNotice(
                        icon: null,
                        message: 'بجهّز الصورة دلوقتي... ممكن تاخد دقيقة',
                      ),
                errorBuilder: (context, error, stackTrace) =>
                    const _ImageSquareNotice(
                      icon: Icons.broken_image_outlined,
                      message: 'تعذر عرض الصورة هنا. نزّلها بالأصلية من الزر اللي تحت.',
                    ),
              ),
            },
          ),
          Padding(
            padding: const EdgeInsets.all(QsSpace.md),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: QsBidiText(
                        caption.isEmpty ? 'صورة من Cosmo' : caption,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: QsType.body(t)
                            .copyWith(fontWeight: FontWeight.w800),
                      ),
                    ),
                    if (_status == CosmoImageJobStatus.succeeded) ...[
                      const SizedBox(width: QsSpace.sm),
                      QsPrimaryButton(
                        label: _downloading ? 'بنفتحها…' : 'تنزيل الأصلية',
                        icon: _downloading ? null : Icons.download_rounded,
                        busy: _downloading,
                        height: 44,
                        expand: false,
                        onPressed: _downloading ? null : _download,
                      ),
                    ],
                  ],
                ),
                if (_note != null) ...[
                  const SizedBox(height: QsSpace.sm),
                  Text(
                    _note!,
                    style: QsType.micro(t).copyWith(color: t.inkSoft),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// What fills the square before the picture does — or instead of it: a
/// spinner while it is being made, an icon and the reason when it cannot
/// be shown.
class _ImageSquareNotice extends StatelessWidget {
  const _ImageSquareNotice({required this.icon, required this.message});

  final IconData? icon;
  final String message;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    return ColoredBox(
      color: t.paperDeep,
      child: Center(
        child: Padding(
          padding: const EdgeInsets.all(QsSpace.lg),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (icon == null)
                CircularProgressIndicator(color: t.accent)
              else
                Icon(icon, size: 34, color: t.brick),
              const SizedBox(height: QsSpace.md),
              Text(
                message,
                textAlign: TextAlign.center,
                style: QsType.body(t).copyWith(fontWeight: FontWeight.w700),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Questions Cosmo designed as pages: page cards side by side in the
/// chat, the answers on their own last page when they were asked for,
/// and one styled PDF of the whole set through the same saver a
/// generated file uses.
class CosmoQuestionPagesCard extends StatefulWidget {
  const CosmoQuestionPagesCard({super.key, required this.spec, this.pdfSaver});

  final CosmoQuestionPagesAction spec;

  /// Saves the PDF. Null in the app, where the styled-PDF door does it.
  final Future<String?> Function({
    required String title,
    required String markdown,
  })?
  pdfSaver;

  @override
  State<CosmoQuestionPagesCard> createState() => _CosmoQuestionPagesCardState();
}

class _CosmoQuestionPagesCardState extends State<CosmoQuestionPagesCard> {
  bool _busy = false;
  String? _note;

  @override
  void didUpdateWidget(CosmoQuestionPagesCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.spec, widget.spec)) {
      _busy = false;
      _note = null;
    }
  }

  Future<void> _downloadPdf() async {
    final spec = widget.spec;
    if (_busy) return;
    setState(() {
      _busy = true;
      _note = null;
    });
    try {
      final saved = await (widget.pdfSaver ?? saveCosmoStyledPdf)(
        title: spec.title,
        markdown: spec.toMarkdown(),
      );
      if (!mounted || !identical(widget.spec, spec)) return;
      setState(() {
        _busy = false;
        _note = saved == null
            ? 'مفيش ملف اتحفظ. اضغط تاني واختار مكان الحفظ.'
            : 'اتحفظ «${saved.split('/').last}» في المكان اللي اخترته، PDF جاهز للمذاكرة والطباعة.';
      });
    } catch (_) {
      if (!mounted || !identical(widget.spec, spec)) return;
      setState(() {
        _busy = false;
        _note = 'تعذر إنشاء الـPDF دلوقتي. جرّب تاني.';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    final spec = widget.spec;
    final pages = <List<int>>[
      for (var start = 0; start < spec.questions.length; start += 5)
        [
          for (
            var i = start;
            i < math.min(start + 5, spec.questions.length);
            i++
          )
            i,
        ],
    ];
    final answered = [
      for (var i = 0; i < spec.questions.length; i++)
        if ((spec.questions[i].answer ?? '').trim().isNotEmpty) i,
    ];
    final showAnswers = spec.includeAnswers && answered.isNotEmpty;
    final pageCount = pages.length + (showAnswers ? 1 : 0);
    return Container(
      margin: const EdgeInsets.only(top: QsSpace.sm),
      padding: const EdgeInsets.all(QsSpace.md),
      decoration: BoxDecoration(
        color: t.paper,
        borderRadius: BorderRadius.circular(QsRadius.tile),
        border: Border.all(color: t.brass),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              const QsIconTile(icon: Icons.fact_check_outlined, size: 38),
              const SizedBox(width: QsSpace.sm),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    QsBidiText(
                      spec.title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: QsType.body(t)
                          .copyWith(fontWeight: FontWeight.w800),
                    ),
                    Text(
                      '${spec.questions.length} سؤال · ${spec.includeAnswers ? 'الإجابات في آخر صفحة' : 'أسئلة بس'}',
                      style: QsType.micro(t),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: QsSpace.md),
          LayoutBuilder(
            builder: (context, constraints) {
              final pageWidth = (constraints.maxWidth * 0.88).clamp(
                240.0,
                320.0,
              );
              return SizedBox(
                height: 430,
                child: ListView.separated(
                  scrollDirection: Axis.horizontal,
                  itemCount: pageCount,
                  separatorBuilder: (context, index) =>
                      const SizedBox(width: QsSpace.sm),
                  itemBuilder: (context, index) => SizedBox(
                    width: pageWidth,
                    child: index < pages.length
                        ? _QuestionPage(
                            title: spec.title,
                            page: index + 1,
                            pageCount: pageCount,
                            children: [
                              for (final i in pages[index])
                                _PageQuestion(
                                  number: i + 1,
                                  question: spec.questions[i],
                                ),
                            ],
                          )
                        : _QuestionPage(
                            title: 'الإجابات',
                            page: index + 1,
                            pageCount: pageCount,
                            children: [
                              for (final i in answered)
                                _PageAnswer(
                                  number: i + 1,
                                  answer: spec.questions[i].answer!,
                                ),
                            ],
                          ),
                  ),
                ),
              );
            },
          ),
          const SizedBox(height: QsSpace.md),
          QsPrimaryButton(
            label: _busy ? 'بنجهّز الـPDF…' : 'تحميل PDF',
            icon: _busy ? null : Icons.picture_as_pdf_outlined,
            busy: _busy,
            height: 48,
            onPressed: _busy ? null : _downloadPdf,
          ),
          if (_note != null) ...[
            const SizedBox(height: QsSpace.sm),
            Text(_note!, style: QsType.micro(t).copyWith(color: t.inkSoft)),
          ],
        ],
      ),
    );
  }
}

/// One designed page: its title, its questions scrolling inside the page
/// when they run long, and its place in the set at the foot.
class _QuestionPage extends StatelessWidget {
  const _QuestionPage({
    required this.title,
    required this.page,
    required this.pageCount,
    required this.children,
  });

  final String title;
  final int page;
  final int pageCount;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    return Container(
      padding: const EdgeInsets.all(QsSpace.md),
      decoration: BoxDecoration(
        color: t.paperRaised,
        borderRadius: BorderRadius.circular(QsRadius.tile),
        border: Border.all(color: t.lineStrong),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          QsBidiText(
            title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            textAlign: TextAlign.center,
            style: QsType.cardTitle(t).copyWith(color: t.accent),
          ),
          const SizedBox(height: QsSpace.sm),
          Divider(height: 1, color: t.brass),
          const SizedBox(height: QsSpace.md),
          Expanded(
            child: SingleChildScrollView(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: children,
              ),
            ),
          ),
          const SizedBox(height: QsSpace.sm),
          Text(
            'صفحة $page من $pageCount',
            textAlign: TextAlign.center,
            style: QsType.micro(t).copyWith(color: t.inkFaint),
          ),
        ],
      ),
    );
  }
}

/// One question on its page: the number in its medallion, the words
/// exactly as Cosmo wrote them, the options lettered under them.
class _PageQuestion extends StatelessWidget {
  const _PageQuestion({required this.number, required this.question});

  final int number;
  final CosmoQuestionPageQuestion question;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    const letters = ['أ', 'ب', 'ج', 'د', 'هـ', 'و'];
    return Padding(
      padding: const EdgeInsets.only(bottom: QsSpace.md),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                width: 26,
                height: 26,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: t.primaryFill,
                  shape: BoxShape.circle,
                  border: Border.all(color: t.brass),
                ),
                child: Text(
                  '$number',
                  style: QsType.micro(
                    t,
                  ).copyWith(color: t.onPrimary, fontWeight: FontWeight.w800),
                ),
              ),
              const SizedBox(width: QsSpace.sm),
              Expanded(
                child: QsBidiText(
                  question.text,
                  style: QsType.body(t)
                      .copyWith(fontWeight: FontWeight.w700, height: 1.55),
                ),
              ),
            ],
          ),
          for (var i = 0; i < question.options.length; i++)
            Padding(
              padding: const EdgeInsetsDirectional.only(
                start: 36,
                top: QsSpace.xs,
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    i < letters.length ? '${letters[i]})' : '${i + 1})',
                    style: QsType.body(t)
                        .copyWith(color: t.accent, fontWeight: FontWeight.w800),
                  ),
                  const SizedBox(width: QsSpace.xs),
                  Expanded(
                    child: QsBidiText(
                      question.options[i],
                      style: QsType.body(t).copyWith(height: 1.55),
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

/// One answer on the answers page, numbered back to its question.
class _PageAnswer extends StatelessWidget {
  const _PageAnswer({required this.number, required this.answer});

  final int number;
  final String answer;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    return Padding(
      padding: const EdgeInsets.only(bottom: QsSpace.sm),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(Icons.check_circle_outline_rounded, size: 18, color: t.success),
          const SizedBox(width: QsSpace.xs),
          Expanded(
            child: QsBidiText(
              '$number. $answer',
              style: QsType.body(t).copyWith(height: 1.55),
            ),
          ),
        ],
      ),
    );
  }
}

/// The chart Cosmo specified, drawn natively: bars, a line, or a pie in
/// the paper/ink/brass family. Labels ride under the drawing as text, so
/// the numbers stay readable (and copyable) at phone width.
class CosmoChartView extends StatelessWidget {
  const CosmoChartView({super.key, required this.spec});

  final CosmoChartSpec spec;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    final palette = [t.accent, t.brass, t.brick, t.success];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SizedBox(
          height: 180,
          child: CustomPaint(
            painter:
                _CosmoChartPainter(spec: spec, palette: palette, tokens: t),
          ),
        ),
        if (spec.unit.isNotEmpty) ...[
          const SizedBox(height: 4),
          Text('الوحدة: ${spec.unit}',
              textAlign: TextAlign.center, style: QsType.micro(t)),
        ],
        const SizedBox(height: QsSpace.sm),
        Wrap(
          spacing: QsSpace.sm,
          runSpacing: 4,
          children: [
            for (var s = 0; s < spec.series.length; s++)
              if (spec.series[s].name.isNotEmpty)
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      width: 10,
                      height: 10,
                      decoration: BoxDecoration(
                        color: palette[s % palette.length],
                        borderRadius: BorderRadius.circular(3),
                      ),
                    ),
                    const SizedBox(width: 4),
                    Text(spec.series[s].name, style: QsType.micro(t)),
                  ],
                ),
          ],
        ),
        const SizedBox(height: 4),
        for (var i = 0; i < spec.labels.length; i++)
          Text(
            '${spec.labels[i]}: ${[
              for (final series in spec.series)
                if (i < series.values.length) _numberLabel(series.values[i]),
            ].join(' · ')}',
            style: QsType.micro(t),
          ),
      ],
    );
  }

  static String _numberLabel(double value) =>
      value == value.roundToDouble() ? '${value.round()}' : '$value';
}

class _CosmoChartPainter extends CustomPainter {
  const _CosmoChartPainter({
    required this.spec,
    required this.palette,
    required this.tokens,
  });

  final CosmoChartSpec spec;
  final List<Color> palette;
  final QsTokens tokens;

  @override
  void paint(Canvas canvas, Size size) {
    final maxValue = spec.maxValue;
    if (maxValue <= 0 || spec.labels.isEmpty) return;
    final axis = Paint()
      ..color = tokens.lineStrong
      ..strokeWidth = 1;
    if (spec.kind == 'pie') {
      _paintPie(canvas, size);
      return;
    }
    const top = 8.0;
    const bottom = 8.0;
    final height = size.height - top - bottom;
    canvas.drawLine(
      Offset(0, size.height - bottom),
      Offset(size.width, size.height - bottom),
      axis,
    );
    final groupWidth = size.width / spec.labels.length;
    if (spec.kind == 'line') {
      for (var s = 0; s < spec.series.length; s++) {
        final values = spec.series[s].values;
        final paint = Paint()
          ..color = palette[s % palette.length]
          ..strokeWidth = 2.5
          ..style = PaintingStyle.stroke;
        final path = Path();
        for (var i = 0; i < values.length && i < spec.labels.length; i++) {
          final x = groupWidth * i + groupWidth / 2;
          final y = top + height * (1 - values[i] / maxValue);
          if (i == 0) {
            path.moveTo(x, y);
          } else {
            path.lineTo(x, y);
          }
          canvas.drawCircle(
            Offset(x, y),
            3.5,
            Paint()..color = palette[s % palette.length],
          );
        }
        canvas.drawPath(path, paint);
      }
      return;
    }
    // Bars: one group per label, one bar per series inside it.
    final seriesCount = spec.series.length;
    final barWidth = math.min(26.0, groupWidth / (seriesCount + 1));
    for (var i = 0; i < spec.labels.length; i++) {
      final groupStart =
          groupWidth * i + (groupWidth - barWidth * seriesCount) / 2;
      for (var s = 0; s < seriesCount; s++) {
        final values = spec.series[s].values;
        if (i >= values.length) continue;
        final barHeight = height * (values[i] / maxValue);
        final rect = Rect.fromLTWH(
          groupStart + barWidth * s,
          top + height - barHeight,
          barWidth - 3,
          barHeight,
        );
        canvas.drawRRect(
          RRect.fromRectAndCorners(
            rect,
            topLeft: const Radius.circular(4),
            topRight: const Radius.circular(4),
          ),
          Paint()..color = palette[s % palette.length],
        );
      }
    }
  }

  void _paintPie(Canvas canvas, Size size) {
    final values = spec.series.first.values;
    final total = values.fold<double>(0, (sum, value) => sum + value);
    if (total <= 0) return;
    final diameter = math.min(size.width, size.height) - 16;
    final rect = Rect.fromCenter(
      center: Offset(size.width / 2, size.height / 2),
      width: diameter,
      height: diameter,
    );
    var start = -math.pi / 2;
    for (var i = 0; i < values.length; i++) {
      final sweep = values[i] / total * math.pi * 2;
      canvas.drawArc(
        rect,
        start,
        sweep,
        true,
        Paint()..color = palette[i % palette.length],
      );
      start += sweep;
    }
  }

  @override
  bool shouldRepaint(_CosmoChartPainter oldDelegate) =>
      oldDelegate.spec != spec || oldDelegate.tokens != tokens;
}

/// The quiz-studio sheet: the web CosmoQuizStudioModal's settings
/// (topic, count, difficulty, types, focus) before generation starts.
/// Returns the confirmed settings, or null on cancel.
class CosmoQuizStudioSettings {
  const CosmoQuizStudioSettings({
    required this.topic,
    required this.amount,
    required this.difficulty,
    required this.types,
    required this.focusMode,
    required this.mode,
  });

  final String topic;

  /// 0 is «تلقائي».
  final int amount;
  final String difficulty;
  final Set<String> types;

  /// comprehensive | exam_prep | challenging
  final String focusMode;

  /// generate | extract
  final String mode;

  String get focusInstruction => switch (focusMode) {
        'exam_prep' => 'ركّز على مراجعة ليلة الامتحان والأسئلة المتوقعة.',
        'challenging' => 'ركّز على نقاط الضعف والمفاهيم الصعبة.',
        _ => 'غطِّ المنهج كاملًا تغطية شاملة.',
      };
}

Future<CosmoQuizStudioSettings?> showCosmoQuizStudio(
  BuildContext context, {
  required CosmoQuizAction request,
  String? attachmentName,
}) {
  return QsSheet.show<CosmoQuizStudioSettings>(
    context,
    builder: (_) => Material(
      type: MaterialType.transparency,
      child: _QuizStudioSheet(
        request: request,
        attachmentName: attachmentName,
      ),
    ),
  );
}

class _QuizStudioSheet extends StatefulWidget {
  const _QuizStudioSheet({required this.request, this.attachmentName});

  final CosmoQuizAction request;
  final String? attachmentName;

  @override
  State<_QuizStudioSheet> createState() => _QuizStudioSheetState();
}

class _QuizStudioSheetState extends State<_QuizStudioSheet> {
  late final _topicController =
      TextEditingController(text: widget.request.topic);
  late int _amount = widget.request.amount;
  late String _difficulty =
      const {'سهل', 'متوسط', 'صعب'}.contains(widget.request.difficulty)
          ? widget.request.difficulty
          : 'متوسط';
  final Set<String> _types = {'mcq', 'tf'};
  String _focusMode = 'comprehensive';

  static const _counts = [0, 5, 10, 15, 20, 30, 50];
  static const _difficulties = [
    ('سهل', 'سهل ومباشر'),
    ('متوسط', 'متوسط ومتوازن'),
    ('صعب', 'متقدم وتحدي'),
  ];
  static const _typeLabels = {
    'mcq': 'اختيار من متعدد',
    'tf': 'صح وخطأ',
    'essay': 'مقالي',
  };
  static const _focusModes = [
    ('comprehensive', 'تغطية شاملة'),
    ('exam_prep', 'مراجعة ليلة الامتحان'),
    ('challenging', 'نقاط الضعف والصعب'),
  ];

  @override
  void dispose() {
    _topicController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    final extract = widget.request.mode == 'extract';
    return ConstrainedBox(
      constraints: BoxConstraints(
        maxHeight: MediaQuery.sizeOf(context).height * 0.86,
      ),
      child: Padding(
        padding: const EdgeInsetsDirectional.fromSTEB(
            QsSpace.page, QsSpace.sm, QsSpace.page, QsSpace.lg),
        child: ListView(
          shrinkWrap: true,
          children: [
            Row(
              children: [
                const QsIconTile(icon: Icons.bolt_rounded),
                const SizedBox(width: QsSpace.sm),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('تأكيد إعدادات الاختبار',
                          style: QsType.cardTitle(t)),
                      Text(
                        extract
                            ? 'استخراج الأسئلة من مصدرك، وبعدين تراجعها وتعدلها قبل النشر.'
                            : 'توليد أسئلة بخيارات ذكية وتفسيرات، وبعدين تراجعها وتعدلها قبل النشر.',
                        style: QsType.small(t),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: QsSpace.md),
            TextField(
              controller: _topicController,
              maxLength: 300,
              decoration: const InputDecoration(
                labelText: 'موضوع أو مجال الاختبار',
                hintText: 'اكتب موضوع الدرس أو المفاهيم…',
                counterText: '',
              ),
            ),
            if (widget.attachmentName != null) ...[
              const SizedBox(height: QsSpace.sm),
              Container(
                padding: const EdgeInsets.all(QsSpace.md),
                decoration: BoxDecoration(
                  color: t.paperDeep,
                  borderRadius: BorderRadius.circular(QsRadius.tile),
                  border: Border.all(color: t.lineStrong),
                ),
                child: Row(
                  children: [
                    Icon(Icons.description_outlined, size: 18, color: t.accent),
                    const SizedBox(width: QsSpace.sm),
                    Expanded(
                      child: QsBidiText(
                        'الأسئلة هتتولد في ضوء ملفك: ${widget.attachmentName}',
                        style: QsType.small(t),
                      ),
                    ),
                  ],
                ),
              ),
            ],
            const SizedBox(height: QsSpace.md),
            Text('عدد الأسئلة المطلوبة',
                style: QsType.cardTitle(t).copyWith(fontSize: 15)),
            const SizedBox(height: QsSpace.sm),
            Wrap(
              spacing: QsSpace.sm,
              runSpacing: QsSpace.sm,
              children: [
                for (final count in _counts)
                  _RetentionChip(
                    label: count == 0 ? 'تلقائي' : '$count أسئلة',
                    selected: _amount == count,
                    onTap: () => setState(() => _amount = count),
                  ),
              ],
            ),
            const SizedBox(height: QsSpace.md),
            Text('مستوى الصعوبة',
                style: QsType.cardTitle(t).copyWith(fontSize: 15)),
            const SizedBox(height: QsSpace.sm),
            Wrap(
              spacing: QsSpace.sm,
              runSpacing: QsSpace.sm,
              children: [
                for (final difficulty in _difficulties)
                  _RetentionChip(
                    label: difficulty.$2,
                    selected: _difficulty == difficulty.$1,
                    onTap: () => setState(() => _difficulty = difficulty.$1),
                  ),
              ],
            ),
            const SizedBox(height: QsSpace.md),
            Text('نوعية الأسئلة',
                style: QsType.cardTitle(t).copyWith(fontSize: 15)),
            const SizedBox(height: QsSpace.sm),
            Wrap(
              spacing: QsSpace.sm,
              runSpacing: QsSpace.sm,
              children: [
                for (final entry in _typeLabels.entries)
                  _RetentionChip(
                    label: entry.value,
                    selected: _types.contains(entry.key),
                    onTap: () => setState(() {
                      if (_types.contains(entry.key)) {
                        if (_types.length > 1) _types.remove(entry.key);
                      } else {
                        _types.add(entry.key);
                      }
                    }),
                  ),
              ],
            ),
            const SizedBox(height: QsSpace.md),
            Text('وضع التركيز',
                style: QsType.cardTitle(t).copyWith(fontSize: 15)),
            const SizedBox(height: QsSpace.sm),
            Wrap(
              spacing: QsSpace.sm,
              runSpacing: QsSpace.sm,
              children: [
                for (final focus in _focusModes)
                  _RetentionChip(
                    label: focus.$2,
                    selected: _focusMode == focus.$1,
                    onTap: () => setState(() => _focusMode = focus.$1),
                  ),
              ],
            ),
            const SizedBox(height: QsSpace.lg),
            QsPrimaryButton(
              label: _amount == 0
                  ? 'توليد الاختبار بالعدد المناسب تلقائيًا'
                  : 'توليد الاختبار الآن ($_amount أسئلة)',
              icon: Icons.bolt_rounded,
              onPressed: () {
                final topic = _topicController.text.trim();
                if (topic.isEmpty) return;
                Navigator.of(context).pop(CosmoQuizStudioSettings(
                  topic: topic,
                  amount: _amount,
                  difficulty: _difficulty,
                  types: Set.of(_types),
                  focusMode: _focusMode,
                  mode: widget.request.mode,
                ));
              },
            ),
            const SizedBox(height: QsSpace.sm),
            QsGhostButton(
              label: 'إلغاء',
              onPressed: () => Navigator.of(context).pop(),
            ),
          ],
        ),
      ),
    );
  }
}

class _SheetError extends StatelessWidget {
  const _SheetError({required this.message});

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
