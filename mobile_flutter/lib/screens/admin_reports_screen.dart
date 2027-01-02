import 'package:flutter/material.dart';

import '../data/quizspace_repository.dart';
import '../design/qs_motion.dart';
import '../design/qs_tokens.dart';
import '../design/qs_widgets.dart';
import '../models/admin_models.dart';
import 'admin_widgets.dart';

/// One card per report id, first row wins. A duplicated id in the
/// server payload rendered two actionable cards for one report:
/// resolving either removed both, and the twin's confirm could still
/// be open over a report that no longer existed.
List<AdminContentReport> dedupeAdminReports(List<AdminContentReport> reports) {
  final seen = <String>{};
  return [
    for (final report in reports)
      // An empty id is not actionable (every such row would share
      // one busy key and resolve against nothing), and ids that
      // differ only by padding are the same report twice.
      if (report.id.trim().isNotEmpty && seen.add(report.id.trim())) report,
  ];
}

/// Whether the row still listed is the report the confirm sheet
/// described. A refresh landing under the sheet could replace the
/// reported text (edited post, new details) behind the same id, and
/// an id-only check then deleted content the admin never read.
bool adminReportUnchanged(AdminContentReport a, AdminContentReport b) =>
    a.id == b.id &&
    a.reporterName == b.reporterName &&
    a.targetType == b.targetType &&
    a.targetId == b.targetId &&
    a.targetUserName == b.targetUserName &&
    a.reason == b.reason &&
    a.details == b.details &&
    a.targetText == b.targetText &&
    a.targetExists == b.targetExists;

/// Content reports queue: open reports with the reported words beside
/// the complaint. Resolve keeps the content, dismiss closes without
/// action, and delete removes the post/message in the same server
/// transaction as the closure. Account suspension stays on the web.
class AdminReportsScreen extends StatefulWidget {
  const AdminReportsScreen({super.key, required this.repository});

  final QuizSpaceRepository repository;

  @override
  State<AdminReportsScreen> createState() => _AdminReportsScreenState();
}

class _AdminReportsScreenState extends State<AdminReportsScreen> {
  List<AdminContentReport> _reports = const [];
  bool _loading = true;
  String? _error;

  /// A refresh failed over rows from the last good read: they stay for
  /// context with their buttons locked (see AdminStaleBanner).
  bool _stale = false;
  final Set<String> _busy = <String>{};

  /// Bumped by every load and by every successful resolve:
  /// overlapping refreshes used to land in network order, so an
  /// older answer could overwrite newer rows — and a refresh that
  /// started before a resolve could resurrect the resolved report
  /// (delete button live again) after the server had closed it.
  int _loadGeneration = 0;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final generation = ++_loadGeneration;
    final uid = widget.repository.currentUser?.uid ?? '';
    bool current() =>
        mounted &&
        generation == _loadGeneration &&
        (widget.repository.currentUser?.uid ?? '') == uid;
    if (_reports.isEmpty) {
      setState(() {
        _loading = true;
        _error = null;
      });
    }
    try {
      final reports = await widget.repository.loadAdminReportsQueue();
      if (current()) {
        setState(() {
          _reports = dedupeAdminReports(reports);
          _error = null;
          _stale = false;
        });
      }
    } catch (error) {
      if (current()) {
        setState(() {
          _error = adminErrorText(
              error, 'تعذر تحميل البلاغات. اسحب لتحت أو اضغط إعادة المحاولة.');
          _stale = _reports.isNotEmpty;
        });
      }
    } finally {
      if (current()) setState(() => _loading = false);
    }
  }

  Future<void> _resolve(
    AdminContentReport report, {
    required bool reviewed,
    required bool deleteTarget,
  }) async {
    // Buttons lock while busy/stale, but the lock is only as good as
    // the tap that read it: refuse here too, so no path (a second
    // tap racing the rebuild, a stale row) opens a confirm at all.
    if (_busy.contains(report.id) ||
        _stale ||
        report.id.trim().isEmpty ||
        // The delete button only renders for a deletable target, but
        // refuse here too: no path may ask the server to delete a
        // user report or an already-gone target as a side effect.
        (deleteTarget && !report.canDeleteTarget)) {
      return;
    }
    final uid = widget.repository.currentUser?.uid ?? '';
    final targetLabel = adminReportTargetLabel(report.targetType);
    final confirmed = await showAdminConfirm(
      context,
      title: deleteTarget
          ? 'حذف الـ$targetLabel وإغلاق البلاغ؟'
          : reviewed
              ? 'إغلاق البلاغ بعد المراجعة؟'
              : 'تجاهل البلاغ؟',
      body: deleteTarget
          ? 'المحتوى هيتحذف نهائيًا والبلاغ هيتقفل كمُراجَع، في خطوة واحدة على الخادم. الحذف ده مش بيتراجع فيه.'
          : reviewed
              ? 'البلاغ هيتقفل كمُراجَع والمحتوى هيفضل زي ما هو.'
              : 'البلاغ هيتقفل من غير أي إجراء على المحتوى.',
      confirmLabel: deleteTarget
          ? 'احذف واقفل'
          : reviewed
              ? 'اقفل كمُراجَع'
              : 'تجاهل البلاغ',
      icon:
          deleteTarget ? Icons.delete_forever_rounded : Icons.task_alt_rounded,
      danger: deleteTarget,
    );
    if (!confirmed || !mounted) return;
    // The sheet was open while the world moved: a refresh failed
    // (rows stale, buttons locked), another admin closed this
    // report, or the account changed. The confirm the admin tapped
    // described the old rows, so it must not execute against the new
    // state — above all not the irreversible delete.
    if (_busy.contains(report.id) ||
        _stale ||
        (widget.repository.currentUser?.uid ?? '') != uid ||
        !_reports.any((row) => adminReportUnchanged(row, report)) ||
        (deleteTarget && !report.canDeleteTarget)) {
      adminSnack(context,
          'البلاغ ده اتغيّر وانت بتأكد، فمفيش حاجة اتنفذت. حدّث القائمة وراجعه من جديد.');
      return;
    }
    setState(() => _busy.add(report.id));
    try {
      final deleted = await widget.repository.resolveAdminReport(
        reportId: report.id,
        reviewed: reviewed,
        deleteTarget: deleteTarget,
      );
      if (!mounted) return;
      // Invalidate any refresh still in flight from before the
      // resolve: its snapshot still holds this report.
      _loadGeneration++;
      if ((widget.repository.currentUser?.uid ?? '') != uid) return;
      setState(() => _reports =
          _reports.where((row) => row.id != report.id).toList(growable: false));
      adminSnack(
        context,
        deleteTarget
            ? deleted
                ? 'اتحذف المحتوى واتقفل البلاغ.'
                : 'اتقفل البلاغ؛ المحتوى كان محذوف أصلًا.'
            : reviewed
                ? 'اتقفل البلاغ كمُراجَع.'
                : 'اتجاهل البلاغ واتقفل.',
      );
    } catch (error) {
      if (mounted && (widget.repository.currentUser?.uid ?? '') == uid) {
        adminSnack(context,
            adminErrorText(error, 'تعذر حسم البلاغ دلوقتي. جرّب تاني.'));
      }
    } finally {
      if (mounted) setState(() => _busy.remove(report.id));
    }
  }

  @override
  Widget build(BuildContext context) {
    return AdminAccessGuard(
        repository: widget.repository, child: _buildQueue(context));
  }

  Widget _buildQueue(BuildContext context) {
    final t = context.qs;
    return AdminQueueScaffold(
      title: 'بلاغات المحتوى',
      onRefresh: _load,
      child: _loading && _reports.isEmpty
          ? const AdminQueueSkeleton(label: 'نجيب البلاغات المفتوحة…')
          : _error != null && _reports.isEmpty
              ? Padding(
                  padding: const EdgeInsets.all(QsSpace.page),
                  child: QsErrorState(
                    title: 'البلاغات ما اتفتحتش',
                    body: _error!,
                    onRetry: _load,
                  ),
                )
              : RefreshIndicator(
                  color: t.accent,
                  backgroundColor: t.paperRaised,
                  onRefresh: _load,
                  child: ListView(
                    physics: const AlwaysScrollableScrollPhysics(),
                    padding: const EdgeInsetsDirectional.fromSTEB(
                        QsSpace.page, QsSpace.lg, QsSpace.page, 32),
                    children: [
                      QsRise(
                        index: 0,
                        child: AdminQueueHeader(
                          title: 'بلاغات مستنية حسم',
                          body:
                              'كل بلاغ معروض بنص المحتوى المُبلَّغ عنه نفسه، عشان الحكم يبقى على الكلام لا على الشكوى. حذف منشور أو رسالة بيتم مع إغلاق البلاغ في خطوة واحدة؛ إيقاف الحسابات يفضل على الموقع.',
                          count: _reports.length,
                        ),
                      ),
                      if (_stale) ...[
                        const SizedBox(height: QsSpace.md),
                        AdminStaleBanner(onRetry: _load),
                      ],
                      const SizedBox(height: QsSpace.md),
                      if (_reports.isEmpty)
                        const QsRise(
                          index: 1,
                          child: QsEmptyState(
                            icon: Icons.shield_rounded,
                            title: 'مفيش بلاغات مفتوحة',
                            body:
                                'المجتمع والرسائل نضاف دلوقتي. أي بلاغ جديد من التطبيق هيظهر هنا ويوصلك تنبيه بيه.',
                          ),
                        )
                      else
                        for (var i = 0; i < _reports.length; i++) ...[
                          QsRise(
                            index: i + 1,
                            child: _ReportCard(
                              report: _reports[i],
                              busy: _busy.contains(_reports[i].id),
                              locked: _stale,
                              onKeep: () => _resolve(_reports[i],
                                  reviewed: true, deleteTarget: false),
                              onDismiss: () => _resolve(_reports[i],
                                  reviewed: false, deleteTarget: false),
                              onDelete: () => _resolve(_reports[i],
                                  reviewed: true, deleteTarget: true),
                            ),
                          ),
                          if (i < _reports.length - 1)
                            const SizedBox(height: QsSpace.sm),
                        ],
                    ],
                  ),
                ),
    );
  }
}

class _ReportCard extends StatelessWidget {
  const _ReportCard({
    required this.report,
    required this.busy,
    this.locked = false,
    required this.onKeep,
    required this.onDismiss,
    required this.onDelete,
  });

  final AdminContentReport report;
  final bool busy;

  /// Stale row (refresh failed): buttons lock without a busy spinner.
  final bool locked;
  final VoidCallback onKeep;
  final VoidCallback onDismiss;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    final age = adminRelativeTime(report.createdAt);
    return QsCard(
      borderColor: t.brick,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              QsIconTile(icon: Icons.flag_rounded, tone: t.brick, size: 40),
              const SizedBox(width: QsSpace.sm),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '${adminReportTargetLabel(report.targetType)} — ${adminReportReasonLabel(report.reason)}',
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: QsType.cardTitle(t),
                    ),
                    Text(
                      'بلّغ عنه ${report.reporterName.isEmpty ? 'عضو' : report.reporterName}'
                      '${report.targetUserName.isEmpty ? '' : ' ضد ${report.targetUserName}'}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: QsType.micro(t),
                    ),
                  ],
                ),
              ),
              if (age.isNotEmpty) QsPill(label: age, tone: QsPillTone.neutral),
            ],
          ),
          const SizedBox(height: QsSpace.md),
          if (report.targetType == 'user')
            Text(
              'البلاغ على الحساب نفسه. إيقاف الحسابات وحظرها بيتم من الموقع، وهنا تقدر تقفل البلاغ بعد المراجعة بس.',
              style: QsType.small(t).copyWith(height: 1.5),
            )
          else if (!report.targetExists || report.targetText == null)
            Text(
              'المحتوى المُبلَّغ عنه مش موجود خلاص — غالبًا اتحذف. اقفل البلاغ كمُراجَع.',
              style: QsType.small(t).copyWith(height: 1.5),
            )
          else
            Container(
              padding: const EdgeInsets.all(QsSpace.md),
              decoration: BoxDecoration(
                color: t.paperDeep,
                borderRadius: BorderRadius.circular(QsRadius.tile),
                border: Border.all(color: t.line),
              ),
              child: Text(
                report.targetText!.trim().isEmpty
                    ? '(محتوى من غير نص)'
                    : report.targetText!,
                style: QsType.body(t).copyWith(height: 1.6),
              ),
            ),
          if (report.details.isNotEmpty) ...[
            const SizedBox(height: QsSpace.sm),
            AdminFact(label: 'تفاصيل البلاغ', value: report.details),
          ],
          const SizedBox(height: QsSpace.md),
          if (report.canDeleteTarget) ...[
            QsPrimaryButton(
              label: report.targetType == 'post'
                  ? 'احذف المنشور واقفل البلاغ'
                  : 'احذف الرسالة واقفل البلاغ',
              icon: Icons.delete_forever_rounded,
              height: 48,
              busy: busy,
              onPressed: busy || locked ? null : onDelete,
            ),
            const SizedBox(height: QsSpace.sm),
          ],
          Row(
            children: [
              Expanded(
                child: QsGhostButton(
                  label: 'المحتوى سليم',
                  icon: Icons.task_alt_rounded,
                  height: 48,
                  onPressed: busy || locked ? null : onKeep,
                ),
              ),
              const SizedBox(width: QsSpace.sm),
              Expanded(
                child: QsGhostButton(
                  label: 'تجاهل',
                  icon: Icons.visibility_off_rounded,
                  height: 48,
                  onPressed: busy || locked ? null : onDismiss,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
