import 'package:flutter/material.dart';

import '../data/quizspace_repository.dart';
import '../design/qs_motion.dart';
import '../design/qs_tokens.dart';
import '../design/qs_widgets.dart';
import '../models/admin_models.dart';
import 'admin_widgets.dart';

/// Broadcast + maintenance: the two platform-wide switches that make
/// sense from a phone. The broadcast contract is the web RPC's own —
/// title and body to every member except the sender, no narrower
/// target exists — behind a confirm sheet and a tight server rate
/// limit. Maintenance flips only that switch; the registration gate
/// is shown read-only and stays on the web.
class AdminBroadcastScreen extends StatefulWidget {
  const AdminBroadcastScreen({super.key, required this.repository});

  final QuizSpaceRepository repository;

  @override
  State<AdminBroadcastScreen> createState() => _AdminBroadcastScreenState();
}

class _AdminBroadcastScreenState extends State<AdminBroadcastScreen> {
  final TextEditingController _titleController = TextEditingController();
  final TextEditingController _bodyController = TextEditingController();
  AdminPlatformSettings? _settings;
  bool _settingsLoading = true;
  String? _settingsError;
  bool _sending = false;
  bool _toggling = false;

  /// A confirm sheet is up for the send/toggle. Claimed separately
  /// from [_sending] so the button does not spin behind the sheet.
  bool _confirmingSend = false;
  bool _confirmingToggle = false;

  /// Bumped by every settings read (and by a maintenance toggle, so a
  /// read started before it cannot land after and revert the switch
  /// display): only the newest generation may write the settings.
  int _settingsGeneration = 0;

  /// The server said this account is not an admin: the form and the
  /// maintenance switch lock at once. The guard closes the screen on
  /// the same signal; this keeps it unusable even in the frame before
  /// the pop, and if the route cannot pop.
  bool _accessLost = false;

  /// Settings refresh failed over the last good read: the switch locks
  /// rather than flipping a state it can no longer see.
  bool _settingsStale = false;

  @override
  void initState() {
    super.initState();
    _loadSettings();
  }

  @override
  void dispose() {
    _titleController.dispose();
    _bodyController.dispose();
    super.dispose();
  }

  Future<void> _loadSettings() async {
    final generation = ++_settingsGeneration;
    final uid = widget.repository.currentUser?.uid ?? '';
    bool current() =>
        mounted &&
        generation == _settingsGeneration &&
        (widget.repository.currentUser?.uid ?? '') == uid;
    setState(() {
      _settingsLoading = true;
      _settingsError = null;
    });
    try {
      final settings = await widget.repository.loadAdminPlatformSettings();
      if (current()) {
        setState(() {
          _settings = settings;
          _settingsStale = false;
          // A successful admin read proves access again: without
          // this, one transient forbidden locked the form for the
          // life of the screen even after the retry succeeded.
          _accessLost = false;
        });
      }
    } catch (error) {
      if (current()) {
        setState(() {
          _settingsError = adminErrorText(
              error, 'تعذر تحميل حالة المنصة دلوقتي. جرّب تاني.');
          _settingsStale = _settings != null;
          if (isAdminAccessLost(error)) _accessLost = true;
        });
      }
    } finally {
      if (current()) setState(() => _settingsLoading = false);
    }
  }

  Future<void> _send() async {
    final title = adminBroadcastCleanText(_titleController.text);
    final body = adminBroadcastCleanText(_bodyController.text);
    if (!adminBroadcastReady(title, body) ||
        _sending ||
        _confirmingSend ||
        _accessLost) {
      return;
    }
    // Claimed before the confirm sheet, not after it: two quick taps
    // used to stack two sheets and confirming both broadcast twice.
    final uid = widget.repository.currentUser?.uid ?? '';
    setState(() => _confirmingSend = true);
    final confirmed = await showAdminConfirm(
      context,
      title: 'إرسال لكل الأعضاء؟',
      body:
          '«$title» هيوصل إشعارًا في صندوق كل عضو على المنصة (عداك انت)، ومش هيتسترجع. الحد على الخادم 5 بثوث في اليوم.',
      confirmLabel: 'ابعت للكل',
      icon: Icons.campaign_rounded,
    );
    // Role revoked or account switched under the sheet: the confirm
    // was given by the previous holder and does not fire now.
    if (!confirmed ||
        !mounted ||
        _accessLost ||
        (widget.repository.currentUser?.uid ?? '') != uid) {
      if (mounted) setState(() => _confirmingSend = false);
      return;
    }
    setState(() {
      _confirmingSend = false;
      _sending = true;
    });
    try {
      final recipients = await widget.repository
          .broadcastAdminNotification(title: title, body: body);
      if (!mounted || (widget.repository.currentUser?.uid ?? '') != uid) {
        return;
      }
      // Only clear the draft that was sent: text typed while the
      // send was in flight is a new draft, not this broadcast.
      if (adminBroadcastDraftUnchanged(_titleController.text, title)) {
        _titleController.clear();
      }
      if (adminBroadcastDraftUnchanged(_bodyController.text, body)) {
        _bodyController.clear();
      }
      adminSnack(context, adminBroadcastRecipientsLabel(recipients));
    } catch (error) {
      if (mounted && (widget.repository.currentUser?.uid ?? '') == uid) {
        if (isAdminAccessLost(error)) setState(() => _accessLost = true);
        adminSnack(context,
            adminErrorText(error, 'تعذر إرسال الإشعار دلوقتي. جرّب تاني.'));
      }
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  Future<void> _toggleMaintenance(bool enabled) async {
    if (_toggling || _confirmingToggle || _accessLost || _settingsStale) {
      return;
    }
    // Claimed before the sheet, like the broadcast: stacked confirms
    // flipped maintenance twice.
    final uid = widget.repository.currentUser?.uid ?? '';
    setState(() => _confirmingToggle = true);
    final confirmed = await showAdminConfirm(
      context,
      title: enabled ? 'تشغيل وضع الصيانة؟' : 'إيقاف وضع الصيانة؟',
      body: enabled
          ? 'الموقع هيعرض شاشة الصيانة للأعضاء لحد ما توقفه. بوابة التسجيل مش هتتلمس.'
          : 'المنصة هترجع متاحة للأعضاء على الموقع فورًا.',
      confirmLabel: enabled ? 'شغّل الصيانة' : 'أوقف الصيانة',
      icon: Icons.construction_rounded,
      danger: enabled,
    );
    if (!confirmed ||
        !mounted ||
        _accessLost ||
        (widget.repository.currentUser?.uid ?? '') != uid) {
      if (mounted) setState(() => _confirmingToggle = false);
      return;
    }
    // Invalidate reads started before the toggle only now that it
    // will really run: bumping before the sheet meant a cancelled
    // confirm stranded an in-flight load (its finally could no
    // longer clear the loading state).
    _settingsGeneration++;
    setState(() {
      _confirmingToggle = false;
      _toggling = true;
    });
    try {
      final settings = await widget.repository.setAdminMaintenance(enabled);
      // Invalidate settings reads started while the toggle was in
      // flight: one landing after this success carried the
      // pre-toggle state and reverted the switch display, so the
      // next tap confirmed the opposite of what the admin meant.
      _settingsGeneration++;
      if (!mounted || (widget.repository.currentUser?.uid ?? '') != uid) {
        return;
      }
      setState(() {
        _settings = settings;
        _settingsLoading = false;
        _settingsStale = false;
        _accessLost = false;
      });
      adminSnack(
          context,
          settings.maintenanceMode
              ? 'وضع الصيانة اشتغل على المنصة.'
              : 'وضع الصيانة وقف، المنصة متاحة.');
    } catch (error) {
      if (mounted && (widget.repository.currentUser?.uid ?? '') == uid) {
        if (isAdminAccessLost(error)) setState(() => _accessLost = true);
        adminSnack(context,
            adminErrorText(error, 'تعذر تبديل وضع الصيانة دلوقتي. جرّب تاني.'));
      }
    } finally {
      if (mounted) setState(() => _toggling = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return AdminAccessGuard(
        repository: widget.repository, child: _buildBroadcast(context));
  }

  Widget _buildBroadcast(BuildContext context) {
    return AdminQueueScaffold(
      title: 'البث والصيانة',
      onRefresh: _loadSettings,
      child: ListView(
        padding: const EdgeInsetsDirectional.fromSTEB(
            QsSpace.page, QsSpace.lg, QsSpace.page, 32),
        children: [
          const QsRise(
            index: 0,
            child: AdminQueueHeader(
              title: 'كلمة للمنصة كلها',
              body:
                  'إشعار عام يوصل كل الأعضاء، ومفتاح صيانة يقفل الموقع وقت الشغل عليه. الاتنين بيتنفذوا على الخادم وبيتسجلوا باسمك.',
            ),
          ),
          if (_accessLost) ...[
            const SizedBox(height: QsSpace.md),
            AdminStaleBanner(
              onRetry: _loadSettings,
              message:
                  'الخادم قال إن الحساب ده مش مشرف، فالبث والصيانة اتقفلوا هنا.',
            ),
          ],
          const SizedBox(height: QsSpace.md),
          QsRise(index: 1, child: _broadcastCard(context)),
          const SizedBox(height: QsSpace.md),
          QsRise(index: 2, child: _maintenanceCard(context)),
        ],
      ),
    );
  }

  Widget _broadcastCard(BuildContext context) {
    final t = context.qs;
    return QsCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              const QsIconTile(icon: Icons.campaign_rounded, size: 40),
              const SizedBox(width: QsSpace.sm),
              Expanded(
                child:
                    Text('إشعار عام لكل الأعضاء', style: QsType.cardTitle(t)),
              ),
            ],
          ),
          const SizedBox(height: QsSpace.sm),
          Text(
            'الهدف الوحيد اللي عقد الموقع يعرفه هو كل الأعضاء — مفيش استهداف لفئة أو فصل من هنا، ومش هنمثل إن فيه.',
            style: QsType.small(t).copyWith(height: 1.5),
          ),
          const SizedBox(height: QsSpace.md),
          ValueListenableBuilder<TextEditingValue>(
            valueListenable: _titleController,
            builder: (context, titleValue, _) =>
                ValueListenableBuilder<TextEditingValue>(
              valueListenable: _bodyController,
              builder: (context, bodyValue, _) {
                final ready = adminBroadcastReady(
                    adminBroadcastCleanText(titleValue.text),
                    adminBroadcastCleanText(bodyValue.text));
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    TextField(
                      controller: _titleController,
                      enabled: !_accessLost && !_sending,
                      maxLength: 120,
                      style:
                          QsType.body(t).copyWith(fontWeight: FontWeight.w800),
                      decoration: adminFieldDecoration(t,
                          label: 'عنوان الإشعار',
                          hint: 'مثال: تحديث جديد وصل',
                          counter: qsIsolate(
                              '${adminBroadcastCleanText(titleValue.text).length} / 120')),
                    ),
                    const SizedBox(height: QsSpace.sm),
                    TextField(
                      controller: _bodyController,
                      enabled: !_accessLost && !_sending,
                      maxLines: 4,
                      minLines: 3,
                      maxLength: 800,
                      style: QsType.body(t).copyWith(height: 1.55),
                      decoration: adminFieldDecoration(t,
                          label: 'نص الإشعار',
                          hint: 'اكتب الخبر باختصار، سطرين يكفوا.',
                          counter: qsIsolate(
                              '${adminBroadcastCleanText(bodyValue.text).length} / 800')),
                    ),
                    const SizedBox(height: QsSpace.md),
                    QsPrimaryButton(
                      label: 'راجع وابعت للكل',
                      icon: Icons.campaign_rounded,
                      busy: _sending,
                      onPressed:
                          ready && !_sending && !_confirmingSend && !_accessLost
                              ? _send
                              : null,
                    ),
                  ],
                );
              },
            ),
          ),
        ],
      ),
    );
  }

  Widget _maintenanceCard(BuildContext context) {
    final t = context.qs;
    final settings = _settings;
    return QsCard(
      borderColor: settings?.maintenanceMode == true ? t.brick : null,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              QsIconTile(
                  icon: Icons.construction_rounded,
                  tone: settings?.maintenanceMode == true ? t.brick : null,
                  size: 40),
              const SizedBox(width: QsSpace.sm),
              Expanded(
                child: Text('وضع الصيانة', style: QsType.cardTitle(t)),
              ),
              if (settings != null)
                QsPill(
                  label: settings.maintenanceMode ? 'شغال دلوقتي' : 'مقفول',
                  tone: settings.maintenanceMode
                      ? QsPillTone.brick
                      : QsPillTone.brass,
                  filled: settings.maintenanceMode,
                ),
            ],
          ),
          const SizedBox(height: QsSpace.sm),
          if (_settingsLoading && settings == null)
            Row(
              children: [
                SizedBox(
                    width: 14,
                    height: 14,
                    child: CircularProgressIndicator(
                        strokeWidth: 2, color: t.accent)),
                const SizedBox(width: 8),
                Text('نجيب حالة المنصة…', style: QsType.micro(t)),
              ],
            )
          else if (_settingsError != null && settings == null) ...[
            Text(_settingsError!, style: QsType.small(t).copyWith(height: 1.5)),
            const SizedBox(height: QsSpace.md),
            QsGhostButton(
              label: 'حاول تاني',
              icon: Icons.refresh_rounded,
              height: 46,
              onPressed: _loadSettings,
            ),
          ] else if (settings != null) ...[
            Text(
              settings.maintenanceMode
                  ? 'الموقع بيعرض شاشة الصيانة للأعضاء دلوقتي. وقّفها لما الشغل يخلص.'
                  : 'المنصة متاحة للأعضاء. شغّل الصيانة بس وقت ما تكون بتشتغل على الموقع فعلًا.',
              style: QsType.small(t).copyWith(height: 1.5),
            ),
            const SizedBox(height: QsSpace.md),
            Row(
              children: [
                Expanded(
                  child: Text(
                    settings.maintenanceMode
                        ? 'الصيانة شغالة'
                        : 'تشغيل وضع الصيانة',
                    style: QsType.body(t).copyWith(fontWeight: FontWeight.w800),
                  ),
                ),
                Switch(
                  value: settings.maintenanceMode,
                  onChanged: _toggling ||
                          _confirmingToggle ||
                          _accessLost ||
                          _settingsStale
                      ? null
                      : _toggleMaintenance,
                ),
              ],
            ),
            if (_settingsStale) ...[
              const SizedBox(height: QsSpace.sm),
              Text(
                'آخر تحديث لحالة المنصة فشل، فالمفتاح مقفول لحد ما الحالة تتقرأ من جديد.',
                style: QsType.small(t).copyWith(height: 1.5),
              ),
              const SizedBox(height: QsSpace.sm),
              QsGhostButton(
                label: 'حدّث الحالة',
                icon: Icons.refresh_rounded,
                height: 46,
                onPressed: _loadSettings,
              ),
            ],
            const Divider(),
            AdminFact(
              label: 'تسجيل الأعضاء',
              value: settings.allowRegistrations
                  ? 'مفتوح (بيتغيّر من الموقع)'
                  : 'مقفل (بيتغيّر من الموقع)',
            ),
            if (adminRelativeTime(settings.updatedAt).isNotEmpty)
              AdminFact(
                  label: 'آخر تعديل',
                  value: adminRelativeTime(settings.updatedAt)),
          ],
        ],
      ),
    );
  }
}

/// Strips invisible/bidi control characters and trims. Trim alone
/// let a title of zero-width spaces count as content and broadcast
/// an apparently empty notification to every member.
String adminBroadcastCleanText(String raw) => raw
    .replaceAll(
        RegExp('[\u0000-\u0008\u000B\u000C\u000E-\u001F\u007F-\u009F'
            '\u00AD\u061C\u180E'
            '\u200B-\u200F\u202A-\u202E\u2060-\u2064\uFEFF]'),
        '')
    .trim();

/// Whether [text] holds anything a member would actually see.
/// Combining marks and variation selectors alone render as nothing,
/// so a title of Arabic diacritics passed the old non-empty check
/// and broadcast an apparently blank notification to everyone.
bool adminBroadcastHasVisibleText(String text) => text
    .replaceAll(
        RegExp('[\u0300-\u036F\u064B-\u065F\u0670\u06D6-\u06ED'
            '\uFE00-\uFE0F\\s]'),
        '')
    .isNotEmpty;

/// Sendable only with visible title and body inside the field caps
/// (the caps count raw text, so cleaned text is checked again).
bool adminBroadcastReady(String title, String body) {
  final cleanTitle = adminBroadcastCleanText(title);
  final cleanBody = adminBroadcastCleanText(body);
  return adminBroadcastHasVisibleText(cleanTitle) &&
      adminBroadcastHasVisibleText(cleanBody) &&
      cleanTitle.length <= 120 &&
      cleanBody.length <= 800;
}

/// Whether the field still holds exactly the text that was sent.
bool adminBroadcastDraftUnchanged(String current, String sent) =>
    adminBroadcastCleanText(current) == sent;

/// Recipients line; an implausible count is not shown as fact.
String adminBroadcastRecipientsLabel(int recipients) =>
    recipients >= 0 && recipients <= 10000000
        ? 'اتبعت الإشعار ووصل لـ$recipients عضو.'
        : 'اتبعت الإشعار لكل الأعضاء.';
