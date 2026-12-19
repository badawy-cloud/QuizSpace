// Shared pieces for the Parity Pack 2 screens (offers, public profile,
// daily tasks): the pushed-route back door, the screen header, and the
// countdown/date wording they all print the same way.
import 'package:flutter/material.dart';

import '../design/qs_motion.dart';
import '../design/qs_tokens.dart';
import '../design/qs_widgets.dart';

/// The back door on a pushed route, matching the legal pages': a ghost
/// button at the start side. Renders nothing when there is nowhere to
/// pop to (the screen is a shell tab).
class ParityBackButton extends StatelessWidget {
  const ParityBackButton({super.key});

  @override
  Widget build(BuildContext context) {
    if (!Navigator.of(context).canPop()) return const SizedBox.shrink();
    return Align(
      alignment: AlignmentDirectional.centerStart,
      child: const QsBackButton(),
    );
  }
}

/// Screen header: stamped icon tile, hero title, one honest line under
/// it, and an optional trailing pill.
class ParityHeader extends StatelessWidget {
  const ParityHeader({
    super.key,
    required this.icon,
    required this.title,
    required this.subtitle,
    this.trailing,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    return QsRise(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          QsIconTile(icon: icon, size: 48),
          const SizedBox(width: QsSpace.sm),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, style: QsType.hero(t).copyWith(fontSize: 24)),
                const SizedBox(height: 2),
                Text(subtitle, style: QsType.small(t)),
              ],
            ),
          ),
          if (trailing != null) ...[
            const SizedBox(width: QsSpace.sm),
            trailing!,
          ],
        ],
      ),
    );
  }
}

/// A duration in words: «يوم و٣ ساعات» style, Arabic units, no clock
/// digits to bidi-flip. Used for daily-quiz and box countdowns.
String parityCountdownLabel(int totalSeconds) {
  final seconds = totalSeconds < 0 ? 0 : totalSeconds;
  if (seconds <= 0) return 'متاح دلوقتي';
  final days = seconds ~/ 86400;
  final hours = (seconds % 86400) ~/ 3600;
  final minutes = (seconds % 3600) ~/ 60;
  if (days > 0) {
    return hours > 0 ? 'بعد $days يوم و$hours ساعة' : 'بعد $days يوم';
  }
  if (hours > 0) {
    return minutes > 0 ? 'بعد $hours ساعة و$minutes دقيقة' : 'بعد $hours ساعة';
  }
  if (minutes > 0) return 'بعد $minutes دقيقة';
  return 'بعد أقل من دقيقة';
}

/// A ledger/profile date as «١٣ ديسمبر»-style day + Arabic month, with
/// the year when it is not this one. Local time, as the member reads it.
String parityDateLabel(DateTime? value, {DateTime? now}) {
  if (value == null) return '';
  final local = value.toLocal();
  const months = [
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
  final base = '${local.day} ${months[local.month - 1]}';
  final reference = now ?? DateTime.now();
  return local.year == reference.year ? base : '$base ${local.year}';
}
