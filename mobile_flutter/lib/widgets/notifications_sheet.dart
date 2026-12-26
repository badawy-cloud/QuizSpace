// «الإشعارات» as a panel over the screen, not a page of its own (Youssef,
// 2026-12-26). The bell opens this over whatever the member is doing: the
// same list, the same read state, the same tap-through, dismissible by drag,
// by tapping outside, or by the close button. The list itself is still
// `NotificationsScreen` — this file only gives it a frame, so the two can
// never drift apart.
import 'package:flutter/material.dart';

import '../data/quizspace_repository.dart';
import '../design/qs_motion.dart';
import '../design/qs_tokens.dart';
import '../design/qs_widgets.dart';
import '../screens/notifications_screen.dart';
import '../services/deep_link_service.dart';

/// Opens the inbox over the current screen. The future completes when the
/// member closes it — or, after a row sends them somewhere, once the panel is
/// gone and the shell has the target.
Future<void> showNotificationsSheet(
  BuildContext context, {
  required QuizSpaceRepository repository,
  required ValueChanged<DeepLinkTarget> onOpenTarget,
  ValueChanged<int>? onUnreadChanged,
}) {
  return QsSheet.show<void>(
    context,
    builder: (sheetContext) => _NotificationsPanel(
      repository: repository,
      onClose: () => Navigator.of(sheetContext).pop(),
      onOpenTarget: (target) {
        // The panel goes first: the row's target is a page, and the member
        // should arrive at it with nothing floating over it.
        Navigator.of(sheetContext).pop();
        onOpenTarget(target);
      },
      onUnreadChanged: onUnreadChanged,
    ),
  );
}

class _NotificationsPanel extends StatelessWidget {
  const _NotificationsPanel({
    required this.repository,
    required this.onClose,
    required this.onOpenTarget,
    this.onUnreadChanged,
  });

  final QuizSpaceRepository repository;
  final VoidCallback onClose;
  final ValueChanged<DeepLinkTarget> onOpenTarget;
  final ValueChanged<int>? onUnreadChanged;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    return SizedBox(
      // Most of the screen, never all of it: the page it floats over stays
      // visible behind the top edge, so it reads as a panel and not a route.
      height: MediaQuery.sizeOf(context).height * 0.72,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(
                QsSpace.page, 0, QsSpace.sm, QsSpace.sm),
            child: Row(
              children: [
                Expanded(
                  child: Text('الإشعارات',
                      style: QsType.cardTitle(t).copyWith(fontSize: 18)),
                ),
                QsPressable(
                  borderRadius: 999,
                  onTap: onClose,
                  semanticLabel: 'إغلاق',
                  minHitSize: 40,
                  child: Container(
                    width: 34,
                    height: 34,
                    decoration: BoxDecoration(
                      color: t.paperDeep,
                      shape: BoxShape.circle,
                      border: Border.all(color: t.line),
                    ),
                    child: Icon(Icons.close_rounded, size: 18, color: t.ink),
                  ),
                ),
              ],
            ),
          ),
          Expanded(
            child: NotificationsScreen(
              repository: repository,
              onOpenTarget: onOpenTarget,
              onUnreadChanged: onUnreadChanged,
              embedded: true,
            ),
          ),
        ],
      ),
    );
  }
}
