// Shared pieces of «مذاكرتي» subjects: the subject colour/icon keys
// the server stores, and the notice banner that carries plan-cap
// refusals with their upgrade door (the web v2 wording and palette).
import 'package:flutter/material.dart';

import '../design/qs_tokens.dart';
import '../design/qs_widgets.dart';
import '../services/study_subjects_controller.dart';

/// The web v2 subject palette (STUDY_COLORS in studyHubV2.ts): the
/// colour is member data chosen per subject, so it cannot come from
/// the theme tokens — turquoise/orange are the brand pair, the rest
/// match the web chips so a subject looks the same on both.
const Map<String, Color> studySubjectColors = {
  'turquoise': Color(0xFF007472),
  'orange': Color(0xFFEE8361),
  'amber': Color(0xFFF59E0B),
  'rose': Color(0xFFF43F5E),
  'violet': Color(0xFF8B5CF6),
  'sky': Color(0xFF0EA5E9),
  'emerald': Color(0xFF10B981),
  'slate': Color(0xFF64748B),
};

const Color studyTurquoise = Color(0xFF007472);
const Color studyOrange = Color(0xFFEE8361);

Color studySubjectColor(String colorKey) =>
    studySubjectColors[colorKey] ?? studyTurquoise;

/// Server icon_key → a glyph that already ships in the app. A Shorebird
/// patch must not introduce a new icon glyph (asset diff), so every
/// value here is an Icons.* already used elsewhere in lib/.
const Map<String, IconData> studySubjectIcons = {
  'book': Icons.menu_book_rounded,
  'flask': Icons.lightbulb_outline_rounded,
  'calculator': Icons.calculate_rounded,
  'languages': Icons.title_rounded,
  'globe': Icons.public_rounded,
  'heart': Icons.favorite_rounded,
  'scale': Icons.account_balance_rounded,
  'code': Icons.smart_toy_outlined,
  'palette': Icons.palette_rounded,
  'music': Icons.headset_mic_rounded,
  'dumbbell': Icons.local_fire_department_rounded,
  'leaf': Icons.eco_rounded,
};

IconData studySubjectIcon(String iconKey) =>
    studySubjectIcons[iconKey] ?? Icons.menu_book_rounded;

const List<String> studyColorKeys = [
  'turquoise',
  'orange',
  'amber',
  'rose',
  'violet',
  'sky',
  'emerald',
  'slate',
];

const List<String> studyIconKeys = [
  'book',
  'flask',
  'calculator',
  'languages',
  'globe',
  'heart',
  'scale',
  'code',
  'palette',
  'music',
  'dumbbell',
  'leaf',
];

/// Arabic month name for a `YYYY-MM` key («يناير 2027»).
String studyMonthLabel(String monthKey) {
  const names = [
    'يناير',
    'فبراير',
    'مارس',
    'أبريل',
    'مايو',
    'يونيو',
    'يوليو',
    'أغسطس',
    'سبتمبر',
    'أكتوبر',
    'نوفمبر',
    'ديسمبر',
  ];
  final parts = monthKey.split('-');
  if (parts.length != 2) return monthKey;
  final month = int.tryParse(parts[1]) ?? 0;
  if (month < 1 || month > 12) return monthKey;
  return '${names[month - 1]} ${parts[0]}';
}

/// The refusal/info banner: the Arabic line, the upgrade door when the
/// server said the plan cap is the problem, and a close button.
class StudyNoticeBanner extends StatelessWidget {
  const StudyNoticeBanner({
    super.key,
    required this.text,
    required this.upgrade,
    required this.onUpgrade,
    required this.onClose,
  });

  final String text;
  final bool upgrade;
  final VoidCallback? onUpgrade;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    return Container(
      padding: const EdgeInsets.all(QsSpace.md),
      decoration: BoxDecoration(
        color: studyOrange.withValues(alpha: t.isDark ? .16 : .14),
        borderRadius: BorderRadius.circular(QsRadius.card),
        border: Border.all(color: studyOrange.withValues(alpha: .55)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(Icons.workspace_premium_rounded,
              size: 20, color: t.isDark ? studyOrange : t.ink),
          const SizedBox(width: QsSpace.sm),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(text,
                    style: QsType.small(t).copyWith(color: t.ink, height: 1.6)),
                if (upgrade && onUpgrade != null) ...[
                  const SizedBox(height: QsSpace.sm),
                  QsPrimaryButton(
                    label: 'شوف الباقات ورقّي',
                    icon: Icons.workspace_premium_rounded,
                    height: 44,
                    onPressed: onUpgrade,
                  ),
                ],
              ],
            ),
          ),
          IconButton(
            onPressed: onClose,
            icon: const Icon(Icons.close_rounded, size: 20),
            color: t.inkSoft,
            tooltip: 'اقفل التنبيه',
          ),
        ],
      ),
    );
  }
}

/// Shows a write result as a notice when it carries one. Returns true
/// when the write succeeded, so callers can close their sheet.
bool studyResultOk(
  StudyWriteResult result,
  void Function(String text, bool upgrade) showNotice,
) {
  final error = result.error;
  if (error == null) return true;
  showNotice(error, result.upgrade);
  return false;
}

/// «متأكد؟» before a delete, in the app's dialog language.
Future<bool> confirmStudyDelete(
  BuildContext context, {
  required String title,
  required String body,
  String confirmLabel = 'احذف',
}) async {
  final confirmed = await QsDialog.show<bool>(
    context,
    builder: (dialogContext) {
      final t = dialogContext.qs;
      return Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(title, style: QsType.cardTitle(t)),
          const SizedBox(height: QsSpace.sm),
          Text(body, style: QsType.small(t).copyWith(height: 1.6)),
          const SizedBox(height: QsSpace.lg),
          QsPrimaryButton(
            label: confirmLabel,
            icon: Icons.delete_outline_rounded,
            onPressed: () => Navigator.of(dialogContext).pop(true),
          ),
          const SizedBox(height: QsSpace.sm),
          QsGhostButton(
            label: 'إلغاء',
            onPressed: () => Navigator.of(dialogContext).pop(false),
          ),
        ],
      );
    },
  );
  return confirmed ?? false;
}

/// A labelled text field for the subject/material sheets.
class StudyField extends StatelessWidget {
  const StudyField({
    super.key,
    required this.label,
    required this.controller,
    this.hint,
    this.maxLength,
    this.maxLines = 1,
    this.keyboardType,
    this.autofocus = false,
  });

  final String label;
  final TextEditingController controller;
  final String? hint;
  final int? maxLength;
  final int maxLines;
  final TextInputType? keyboardType;
  final bool autofocus;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(label,
            style: QsType.small(t).copyWith(fontWeight: FontWeight.w800)),
        const SizedBox(height: 6),
        TextField(
          controller: controller,
          maxLength: maxLength,
          maxLines: maxLines,
          keyboardType: keyboardType,
          autofocus: autofocus,
          style: QsType.body(t),
          decoration: InputDecoration(hintText: hint, counterText: ''),
        ),
      ],
    );
  }
}
