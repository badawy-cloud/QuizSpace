// Shared pieces for the community + direct-message screens (Parity
// Pack 4): the six-reaction row, the report sheet, the block confirm,
// and the member row both lists print the same way.
//
// The web's reaction picker is hover/long-press plus a row of count
// chips; on the phone the chips themselves are the picker — one tap
// toggles, the selected chip is stamped brass. Icons are drawn Material
// glyphs in the family material, never emoji.
import 'package:flutter/material.dart';

import '../design/qs_frames.dart';
import '../design/qs_motion.dart';
import '../design/qs_tokens.dart';
import '../design/qs_widgets.dart';
import '../models/community_models.dart';

/// Reaction name → icon, the web's Lucide set in Material terms.
const communityReactionIcons = <String, IconData>{
  'like': Icons.thumb_up_alt_outlined,
  'love': Icons.favorite_border_rounded,
  'laugh': Icons.sentiment_very_satisfied_rounded,
  'wow': Icons.sentiment_satisfied_alt_rounded,
  'sad': Icons.sentiment_dissatisfied_rounded,
  'fire': Icons.local_fire_department_rounded,
};

const _communityReactionSelectedIcons = <String, IconData>{
  'like': Icons.thumb_up_alt_rounded,
  'love': Icons.favorite_rounded,
  'laugh': Icons.sentiment_very_satisfied_rounded,
  'wow': Icons.sentiment_satisfied_alt_rounded,
  'sad': Icons.sentiment_dissatisfied_rounded,
  'fire': Icons.local_fire_department_rounded,
};

/// The six stamped reaction chips under a post. Every chip shows its
/// count (zero included, as on the web) so the row reads as one set.
class CommunityReactionRow extends StatelessWidget {
  const CommunityReactionRow({
    super.key,
    required this.post,
    required this.onReact,
  });

  final CommunityPost post;
  final ValueChanged<String> onReact;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    return Wrap(
      spacing: 5,
      runSpacing: 6,
      children: [
        for (final reaction in communityReactionOrder)
          _ReactionChip(
            reaction: reaction,
            count: post.reactions[reaction] ?? 0,
            selected: post.myReaction == reaction,
            onTap: () => onReact(reaction),
          ),
        if (post.displayTotal > 0)
          Padding(
            padding: const EdgeInsetsDirectional.only(start: 2, top: 7),
            child: Text(
              '${qsIsolate('${post.displayTotal}')} تفاعل',
              style: QsType.micro(t).copyWith(fontWeight: FontWeight.w800),
            ),
          ),
      ],
    );
  }
}

class _ReactionChip extends StatelessWidget {
  const _ReactionChip({
    required this.reaction,
    required this.count,
    required this.selected,
    required this.onTap,
  });

  final String reaction;
  final int count;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    final label = communityReactionLabels[reaction] ?? reaction;
    // No minHitSize here: its Center expands inside a Wrap and each
    // chip would take a whole row. The chip itself is 44 tall.
    return QsPressable(
      borderRadius: QsRadius.chip,
      semanticLabel: selected ? '$label، اضغط للإلغاء' : label,
      onTap: onTap,
      child: AnimatedContainer(
        duration: QsMotion.press,
        constraints: const BoxConstraints(minHeight: 44, minWidth: 46),
        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 6),
        decoration: BoxDecoration(
          color: selected ? t.primaryFill : t.paperDeep,
          borderRadius: BorderRadius.circular(QsRadius.chip),
          border: Border.all(color: selected ? t.brass : t.lineStrong),
          boxShadow: selected ? t.hardShadow(dx: 2, dy: 2) : null,
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              selected
                  ? _communityReactionSelectedIcons[reaction]
                  : communityReactionIcons[reaction],
              size: 17,
              color: selected ? t.onPrimary : t.inkSoft,
            ),
            const SizedBox(width: 5),
            Text(
              qsIsolate('$count'),
              style: QsType.micro(t).copyWith(
                color: selected ? t.onPrimary : t.ink,
                fontWeight: FontWeight.w900,
                fontSize: 12.5,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// A member row: framed avatar, name, handle — the author line on a post
/// and the contact line in the inbox.
class SocialMemberLine extends StatelessWidget {
  const SocialMemberLine({
    super.key,
    required this.name,
    this.photoUrl = '',
    this.frameId = '',
    this.subtitle,
    this.avatarRadius = 20,
    this.onTap,
  });

  final String name;
  final String photoUrl;
  final String frameId;
  final String? subtitle;
  final double avatarRadius;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    final row = Row(
      children: [
        QsAvatar(
          photoUrl: photoUrl.isEmpty ? null : photoUrl,
          frameAsset: QsFrames.assetFor(frameId),
          name: name,
          radius: avatarRadius,
        ),
        const SizedBox(width: QsSpace.sm),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: QsType.body(t)
                    .copyWith(fontWeight: FontWeight.w900, fontSize: 14.5),
              ),
              if (subtitle != null && subtitle!.trim().isNotEmpty)
                Text(
                  subtitle!,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: QsType.micro(t),
                ),
            ],
          ),
        ),
      ],
    );
    if (onTap == null) return row;
    return QsPressable(
      borderRadius: QsRadius.tile,
      squashX: 1.005,
      squashY: 0.98,
      semanticLabel: 'ملف $name',
      onTap: onTap,
      child: row,
    );
  }
}

/// One row in a social action sheet (edit, delete, report, block…).
class SocialActionRow extends StatelessWidget {
  const SocialActionRow({
    super.key,
    required this.icon,
    required this.label,
    this.danger = false,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final bool danger;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    final color = danger ? t.brick : t.ink;
    return QsPressable(
      borderRadius: QsRadius.tile,
      squashX: 1.01,
      squashY: 0.97,
      semanticLabel: label,
      onTap: onTap,
      child: Container(
        constraints: const BoxConstraints(minHeight: 52),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        child: Row(
          children: [
            Icon(icon, size: 21, color: danger ? t.brick : t.inkSoft),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                label,
                style: QsType.body(t).copyWith(
                  fontWeight: FontWeight.w800,
                  color: color,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Shows the action sheet for a post/message/member and returns the
/// chosen action key, or null when dismissed.
Future<String?> showSocialActions(
  BuildContext context, {
  required String title,
  required List<({String key, IconData icon, String label, bool danger})>
      actions,
}) {
  return QsSheet.show<String>(
    context,
    builder: (sheetContext) {
      final t = sheetContext.qs;
      return QsSheetSurface(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(
              QsSpace.page, QsSpace.sm, QsSpace.page, QsSpace.lg),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(title, style: QsType.cardTitle(t)),
              const SizedBox(height: QsSpace.sm),
              for (final action in actions)
                SocialActionRow(
                  icon: action.icon,
                  label: action.label,
                  danger: action.danger,
                  onTap: () => Navigator.of(sheetContext).pop(action.key),
                ),
            ],
          ),
        ),
      );
    },
  );
}

/// The report sheet: one reason (required), optional details, one send.
/// Returns the chosen reason/details, or null when dismissed. The caller
/// owns the server call and its honest success/failure message.
Future<({String reason, String details})?> showReportSheet(
  BuildContext context, {
  required String title,
}) {
  return QsSheet.show<({String reason, String details})>(
    context,
    builder: (_) => _ReportSheet(title: title),
  );
}

class _ReportSheet extends StatefulWidget {
  const _ReportSheet({required this.title});

  final String title;

  @override
  State<_ReportSheet> createState() => _ReportSheetState();
}

class _ReportSheetState extends State<_ReportSheet> {
  String? _reason;
  final _details = TextEditingController();

  @override
  void dispose() {
    _details.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    return QsSheetSurface(
      child: Material(
        color: Colors.transparent,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(
              QsSpace.page, QsSpace.sm, QsSpace.page, QsSpace.lg),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  QsIconTile(icon: Icons.flag_outlined, tone: t.brick),
                  const SizedBox(width: QsSpace.sm),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(widget.title, style: QsType.cardTitle(t)),
                        Text(
                          'البلاغ بيروح للإدارة بس، وصاحب المحتوى مش هيعرف مين بلّغ.',
                          style: QsType.micro(t).copyWith(height: 1.5),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: QsSpace.md),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final entry in contentReportReasons.entries)
                    _ReasonChip(
                      label: entry.value,
                      selected: _reason == entry.key,
                      onTap: () => setState(() => _reason = entry.key),
                    ),
                ],
              ),
              const SizedBox(height: QsSpace.md),
              TextField(
                controller: _details,
                maxLines: 3,
                maxLength: 1000,
                style: QsType.body(t),
                decoration: InputDecoration(
                  hintText: 'تفاصيل إضافية (اختياري)',
                  hintStyle: QsType.small(t),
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
              const SizedBox(height: QsSpace.md),
              QsPrimaryButton(
                label: 'إرسال البلاغ',
                icon: Icons.flag_rounded,
                onPressed: _reason == null
                    ? null
                    : () => Navigator.of(context).pop((
                          reason: _reason!,
                          details: _details.text.trim(),
                        )),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ReasonChip extends StatelessWidget {
  const _ReasonChip({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    return QsPressable(
      borderRadius: QsRadius.chip,
      semanticLabel: label,
      onTap: onTap,
      child: Container(
        constraints: const BoxConstraints(minHeight: 44),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
        decoration: BoxDecoration(
          color: selected ? t.primaryFill : t.paperDeep,
          borderRadius: BorderRadius.circular(QsRadius.chip),
          border: Border.all(color: selected ? t.brass : t.lineStrong),
          boxShadow: selected ? t.hardShadow(dx: 2, dy: 2) : null,
        ),
        child: Text(
          label,
          style: QsType.small(t).copyWith(
            color: selected ? t.onPrimary : t.ink,
            fontWeight: FontWeight.w800,
          ),
        ),
      ),
    );
  }
}

/// Block/unblock confirmation. Blocking explains exactly what it does
/// (no DMs either way, posts hidden both ways) before it happens.
Future<bool> confirmBlockChange(
  BuildContext context, {
  required String memberName,
  required bool blocking,
}) async {
  final result = await QsDialog.show<bool>(
    context,
    builder: (dialogContext) {
      final t = dialogContext.qs;
      return Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              QsIconTile(
                icon: blocking ? Icons.block_rounded : Icons.lock_open_rounded,
                tone: blocking ? t.brick : t.success,
              ),
              const SizedBox(width: QsSpace.sm),
              Expanded(
                child: Text(
                  blocking ? 'حظر $memberName؟' : 'إلغاء حظر $memberName؟',
                  style: QsType.cardTitle(t),
                ),
              ),
            ],
          ),
          const SizedBox(height: QsSpace.md),
          Text(
            blocking
                ? 'مش هيقدر يبعت لك رسائل، ومش هتقدر تبعت له، ومنشورات كل واحد فيكم هتختفي عن التاني في المجتمع. تقدر تلغي الحظر في أي وقت من قائمة المحظورين.'
                : 'هيرجع يقدر يبعت لك رسائل وتشوفوا منشورات بعض في المجتمع من تاني.',
            style: QsType.body(t).copyWith(height: 1.7),
          ),
          const SizedBox(height: QsSpace.lg),
          QsPrimaryButton(
            label: blocking ? 'احظر العضو' : 'إلغاء الحظر',
            icon: blocking ? Icons.block_rounded : Icons.lock_open_rounded,
            onPressed: () => Navigator.of(dialogContext).pop(true),
          ),
          const SizedBox(height: QsSpace.sm),
          QsGhostButton(
            label: 'رجوع',
            onPressed: () => Navigator.of(dialogContext).pop(false),
          ),
        ],
      );
    },
  );
  return result == true;
}

/// Delete confirmation for a post or a message.
Future<bool> confirmSocialDelete(
  BuildContext context, {
  required String title,
  required String body,
}) async {
  final result = await QsDialog.show<bool>(
    context,
    builder: (dialogContext) {
      final t = dialogContext.qs;
      return Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              QsIconTile(icon: Icons.delete_outline_rounded, tone: t.brick),
              const SizedBox(width: QsSpace.sm),
              Expanded(child: Text(title, style: QsType.cardTitle(t))),
            ],
          ),
          const SizedBox(height: QsSpace.md),
          Text(body, style: QsType.body(t).copyWith(height: 1.7)),
          const SizedBox(height: QsSpace.lg),
          QsPrimaryButton(
            label: 'احذف',
            icon: Icons.delete_rounded,
            onPressed: () => Navigator.of(dialogContext).pop(true),
          ),
          const SizedBox(height: QsSpace.sm),
          QsGhostButton(
            label: 'رجوع',
            onPressed: () => Navigator.of(dialogContext).pop(false),
          ),
        ],
      );
    },
  );
  return result == true;
}
