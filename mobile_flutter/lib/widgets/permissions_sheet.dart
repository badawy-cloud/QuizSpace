import 'package:flutter/material.dart';

import '../design/qs_motion.dart';
import '../design/qs_tokens.dart';
import '../design/qs_widgets.dart';
import '../services/native_permissions.dart';
import '../services/permissions_service.dart';

/// App permissions on the paper sheet.
///
/// The sheet paints its own raised-paper ground, so it stays readable on
/// every ground a caller hands it. Both callers (profile and settings)
/// open it through [QsSheet.show], already raised paper and seamless.
class PermissionsSheet extends StatefulWidget {
  const PermissionsSheet({super.key});

  @override
  State<PermissionsSheet> createState() => _PermissionsSheetState();
}

class _PermissionsSheetState extends State<PermissionsSheet> {
  final _service = AppPermissionsService();
  NativePermissionType? _loading;
  final _statuses = <NativePermissionType, bool>{};

  @override
  void initState() {
    super.initState();
    _refreshStatuses();
  }

  Future<void> _refreshStatuses() async {
    for (final permission in NativePermissionType.values) {
      try {
        final granted = await _service.isGranted(permission);
        if (mounted) setState(() => _statuses[permission] = granted);
      } catch (_) {
        // Unsupported platform permissions remain unknown.
      }
    }
  }

  Future<void> _request(
      NativePermissionType permission, Future<bool> Function() action) async {
    setState(() => _loading = permission);
    try {
      final granted = await action();
      if (mounted) setState(() => _statuses[permission] = granted);
    } finally {
      if (mounted) setState(() => _loading = null);
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    var index = 0;
    QsRise rise(Widget child) => QsRise(index: index++, child: child);
    return Container(
      width: double.infinity,
      decoration: BoxDecoration(
        color: t.paperRaised,
        borderRadius: const BorderRadius.vertical(
            top: Radius.circular(QsRadius.cardLarge)),
      ),
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(
              QsSpace.page, QsSpace.lg, QsSpace.page, QsSpace.xl),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              rise(Text('صلاحيات التطبيق', style: QsType.title(t))),
              const SizedBox(height: 6),
              rise(Text(
                'نطلب كل صلاحية وقت احتياج الميزة فقط، ولا نستخدم تخزين الهاتف بالكامل.',
                style: QsType.small(t).copyWith(height: 1.55),
              )),
              const SizedBox(height: QsSpace.md),
              rise(_PermissionRow(
                icon: Icons.notifications_outlined,
                title: 'الإشعارات',
                subtitle: 'لتنبيهات التحديث والأحداث المهمة',
                granted: _statuses[NativePermissionType.notifications],
                loading: _loading == NativePermissionType.notifications,
                onPressed: () => _request(NativePermissionType.notifications,
                    () => _service.requestNotificationsFromSheet()),
              )),
              rise(_PermissionRow(
                icon: Icons.photo_camera_outlined,
                title: 'الكاميرا',
                subtitle: 'لما تستخدم تصوير أو رفع صورة',
                granted: _statuses[NativePermissionType.camera],
                loading: _loading == NativePermissionType.camera,
                onPressed: () => _request(
                    NativePermissionType.camera, _service.requestCamera),
              )),
              rise(_PermissionRow(
                icon: Icons.photo_library_outlined,
                title: 'الصور',
                subtitle: 'لاختيار صورة من معرض الهاتف',
                granted: _statuses[NativePermissionType.photos],
                loading: _loading == NativePermissionType.photos,
                onPressed: () => _request(
                    NativePermissionType.photos, _service.requestPhotos),
              )),
              const SizedBox(height: QsSpace.sm),
              rise(Container(
                padding: const EdgeInsets.all(QsSpace.md),
                decoration: BoxDecoration(
                  color: t.paperDeep,
                  borderRadius: BorderRadius.circular(QsRadius.tile),
                  border: Border.all(color: t.line),
                ),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    QsIconTile(icon: Icons.folder_outlined, size: 38),
                    const SizedBox(width: QsSpace.sm),
                    Expanded(
                      child: Text(
                        'الملفات: سيتم استخدام منتقي ملفات ${qsIsolate('Android')} عند إضافة ملف، لذلك لا نطلب صلاحية قراءة كل الملفات.',
                        style: QsType.small(t).copyWith(height: 1.55),
                      ),
                    ),
                  ],
                ),
              )),
            ],
          ),
        ),
      ),
    );
  }
}

class _PermissionRow extends StatelessWidget {
  const _PermissionRow({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.granted,
    required this.loading,
    required this.onPressed,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final bool? granted;
  final bool loading;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    final allowed = granted == true;
    return Padding(
      padding: const EdgeInsets.only(bottom: QsSpace.sm),
      child: Row(
        children: [
          QsIconTile(
              icon: icon, size: 44, tone: allowed ? t.success : t.accent),
          const SizedBox(width: QsSpace.sm),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, style: QsType.cardTitle(t).copyWith(fontSize: 15)),
                const SizedBox(height: 2),
                if (allowed)
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.check_circle_rounded,
                          size: 14, color: t.success),
                      const SizedBox(width: 4),
                      Flexible(
                        child: Text('مسموح',
                            style: QsType.micro(t).copyWith(
                                color: t.success, fontWeight: FontWeight.w800)),
                      ),
                    ],
                  )
                else
                  Text(subtitle, style: QsType.micro(t)),
              ],
            ),
          ),
          const SizedBox(width: QsSpace.sm),
          _AllowButton(
              allowed: allowed, loading: loading, onPressed: onPressed),
        ],
      ),
    );
  }
}

/// The row's one action: ink/brass-filled while the permission is still
/// to ask for, a quiet stamped «تم» once it is granted. Tapping a granted
/// row re-asks, exactly as before the restyle.
class _AllowButton extends StatelessWidget {
  const _AllowButton({
    required this.allowed,
    required this.loading,
    required this.onPressed,
  });

  final bool allowed;
  final bool loading;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    final label = allowed ? 'تم' : 'السماح';
    return QsPressable(
      borderRadius: QsRadius.chip,
      semanticLabel: label,
      onTap: loading ? null : onPressed,
      child: Container(
        constraints: const BoxConstraints(minHeight: 44, minWidth: 76),
        padding: const EdgeInsets.symmetric(horizontal: QsSpace.md),
        decoration: BoxDecoration(
          color: allowed ? t.paperDeep : t.primaryFill,
          borderRadius: BorderRadius.circular(QsRadius.chip),
          border: Border.all(color: allowed ? t.lineStrong : t.brass),
          boxShadow: allowed ? null : t.hardShadow(dx: 2, dy: 2),
        ),
        child: Center(
          child: loading
              ? SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: allowed ? t.inkSoft : t.onPrimary,
                  ),
                )
              : Text(
                  label,
                  maxLines: 1,
                  style: QsType.button(t,
                      color: allowed ? t.inkSoft : t.onPrimary),
                ),
        ),
      ),
    );
  }
}
