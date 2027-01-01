// Unified security cards in settings, mirroring the website: one TOTP
// enrollment for app and web, real device sessions with revocation,
// Google Drive backup in the same file format, and scheduled account
// deletion with a cancel window. All state is server-side through
// AccountSecurityApi; nothing here pretends while the server side is
// still being switched on.
import 'dart:async';
import 'dart:convert';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

import '../design/qs_tokens.dart';
import '../design/qs_widgets.dart';
import '../services/account_security_api.dart';
import '../services/drive_backup_service.dart';
import 'account_widgets.dart';

class QsUnifiedSecurityCards extends StatefulWidget {
  const QsUnifiedSecurityCards({
    super.key,
    required this.accountEmail,
    this.onSignOut,
    this.api,
    this.drive,
  });

  final String? accountEmail;
  final Future<void> Function()? onSignOut;
  final AccountSecurityApi? api;
  final DriveBackupService? drive;

  @override
  State<QsUnifiedSecurityCards> createState() =>
      _QsUnifiedSecurityCardsState();
}

class _QsUnifiedSecurityCardsState extends State<QsUnifiedSecurityCards> {
  late final AccountSecurityApi _api =
      widget.api ?? AccountSecurityApi.instance;
  late final DriveBackupService _drive = widget.drive ?? DriveBackupService();

  bool _loading = true;
  bool _notReady = false;
  bool _everLoaded = false;
  String? _loadError;
  bool _busy = false;
  String? _error;
  String? _notice;

  bool _twoFactorEnabled = false;
  int _recoveryLeft = 0;
  List<DeviceSessionInfo> _sessions = const [];
  DateTime? _deletionDeleteAfter;

  String? _enrollSecret;
  String? _enrollOtpauth;
  List<String> _recoveryCodes = const [];
  final TextEditingController _codeController = TextEditingController();

  List<DriveBackupFileInfo> _backups = const [];
  bool _showDelete = false;
  final TextEditingController _deleteEmailController =
      TextEditingController();
  final TextEditingController _deleteCodeController = TextEditingController();

  @override
  void initState() {
    super.initState();
    _load();
  }

  Timer? _loadTimer;

  /// Overlapping loads (init, after each action, retry) must not let
  /// a slow older answer overwrite newer state — e.g. 2FA showing
  /// enabled again after it was just disabled.
  int _loadGeneration = 0;

  @override
  void dispose() {
    _loadTimer?.cancel();
    _codeController.dispose();
    _deleteEmailController.dispose();
    _deleteCodeController.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final generation = ++_loadGeneration;
    bool stale() => !mounted || generation != _loadGeneration;
    try {
      // A hung keystore/network must not leave the card spinning: after
      // the deadline it says the tools are still being switched on. A
      // plain Timer (cancelled on dispose) instead of Future.timeout,
      // whose timer outlives the widget in tests.
      _loadTimer?.cancel();
      _loadTimer = Timer(const Duration(seconds: 6), () {
        // Never blank the cards once real state (or one-time recovery
        // codes from a just-finished enrollment) is on screen: those
        // codes are shown once and a slow reload must not eat them.
        if (mounted && _loading && !_everLoaded && _recoveryCodes.isEmpty) {
          setState(() {
            _notReady = true;
            _loading = false;
          });
        }
      });
      final gate = await _api.register();
      if (stale()) return;
      if (gate.revoked) {
        // This device was signed out from elsewhere: honour it here too
        // instead of misdiagnosing as "still activating".
        _loadTimer?.cancel();
        await widget.onSignOut?.call();
        return;
      }
      final result = await _api.sessions();
      if (stale()) return;
      _loadTimer?.cancel();
      setState(() {
        _sessions = result.sessions;
        _twoFactorEnabled = result.twoFactorEnabled;
        _recoveryLeft = result.recoveryCodesLeft;
        _deletionDeleteAfter = result.deletionDeleteAfter;
        _notReady = false;
        _loading = false;
        _everLoaded = true;
        _loadError = null;
      });
    } on AccountSecurityApiException catch (error) {
      if (stale()) return;
      _loadTimer?.cancel();
      if (error.code == 'session_revoked') {
        await widget.onSignOut?.call();
        return;
      }
      setState(() {
        // Only a genuinely unswitched server reads as "still activating";
        // offline/unauthorized/timeout say their real cause, with retry.
        _notReady = error.code == 'security_not_ready' && !_everLoaded;
        _loadError = _notReady ? null : error.message;
        _loading = false;
      });
    } catch (_) {
      if (stale()) return;
      _loadTimer?.cancel();
      setState(() {
        _notReady = !_everLoaded && _recoveryCodes.isEmpty;
        _loadError = _notReady ? null : 'حصلت مشكلة. حاول مرة أخرى.';
        _loading = false;
      });
    }
  }

  Future<void> _run(Future<void> Function() work) async {
    setState(() {
      _busy = true;
      _error = null;
      _notice = null;
    });
    try {
      await work();
    } on AccountSecurityApiException catch (error) {
      if (mounted) setState(() => _error = error.message);
    } on DriveBackupException catch (error) {
      if (mounted) setState(() => _error = error.message);
    } catch (_) {
      if (mounted) {
        setState(() => _error = 'حصلت مشكلة. حاول مرة أخرى.');
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  static String _clock12(DateTime time) {
    final hour = time.hour % 12 == 0 ? 12 : time.hour % 12;
    final minute = time.minute.toString().padLeft(2, '0');
    return '$hour:$minute ${time.hour < 12 ? 'صباحًا' : 'مساءً'}';
  }

  void _say(String message) {
    if (mounted) setState(() => _notice = message);
  }

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    if (_loading) {
      return QsCard(
        padding: const EdgeInsets.all(QsSpace.md),
        child: Row(
          children: [
            SizedBox(
              width: 18,
              height: 18,
              child: CircularProgressIndicator(
                  strokeWidth: 2.2, color: t.accent),
            ),
            const SizedBox(width: QsSpace.sm),
            Expanded(
              child: Text('بنقرأ حالة الأمان والجلسات...',
                  style: QsType.small(t)),
            ),
          ],
        ),
      );
    }
    if (_notReady) {
      return QsCard(
        padding: const EdgeInsets.all(QsSpace.md),
        child: Text(
          'أدوات الأمان الموحدة (التحقق بخطوتين للتطبيق والموقع، الجلسات، '
          'النسخ الاحتياطي، حذف الحساب) لسه بتتفعّل على السيرفر. '
          'أول ما تخلص هتظهر هنا وتشتغل من الموقع كمان.',
          style: QsType.small(t).copyWith(height: 1.6),
        ),
      );
    }
    if (!_everLoaded && _loadError != null) {
      return QsCard(
        padding: const EdgeInsets.all(QsSpace.md),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            QsAccountBanner(
                text: _loadError!,
                color: t.brick,
                icon: Icons.error_outline_rounded),
            const SizedBox(height: QsSpace.sm),
            QsPrimaryButton(
              label: 'حاول مرة أخرى',
              onPressed: () {
                setState(() => _loading = true);
                _load();
              },
            ),
          ],
        ),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // Notices/errors first: an error from the top card used to render
        // below all four cards, off-screen, reading as a silent failure.
        if (_loadError != null) ...[
          QsAccountBanner(
              text: _loadError!,
              color: t.brick,
              icon: Icons.error_outline_rounded),
          const SizedBox(height: QsSpace.sm),
        ],
        if (_notice != null) ...[
          QsAccountBanner(
              text: _notice!,
              color: t.success,
              icon: Icons.check_circle_outline_rounded),
          const SizedBox(height: QsSpace.sm),
        ],
        if (_error != null) ...[
          QsAccountBanner(
              text: _error!,
              color: t.brick,
              icon: Icons.error_outline_rounded),
          const SizedBox(height: QsSpace.sm),
        ],
        _twoFactorCard(context),
        const SizedBox(height: QsSpace.sm),
        _sessionsCard(context),
        const SizedBox(height: QsSpace.sm),
        _driveCard(context),
        const SizedBox(height: QsSpace.sm),
        _deletionCard(context),
      ],
    );
  }

  Widget _cardHeader(
      BuildContext context, IconData icon, String title, String subtitle) {
    final t = context.qs;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        QsIconTile(icon: icon, tone: t.accent, size: 38),
        const SizedBox(width: QsSpace.sm),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(title,
                  style: QsType.cardTitle(t).copyWith(fontSize: 15.5)),
              const SizedBox(height: 2),
              Text(subtitle,
                  style: QsType.small(t).copyWith(height: 1.6)),
            ],
          ),
        ),
      ],
    );
  }

  Widget _codeField(TextEditingController controller, String label) {
    return TextField(
      controller: controller,
      textAlign: TextAlign.center,
      textDirection: TextDirection.ltr,
      autofillHints: const [AutofillHints.oneTimeCode],
      decoration: InputDecoration(hintText: '000000', labelText: label),
    );
  }

  Widget _recoveryCodesBlock(BuildContext context) {
    final t = context.qs;
    if (_recoveryCodes.isEmpty) return const SizedBox.shrink();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SizedBox(height: QsSpace.sm),
        Text(
          'أكواد الاسترداد — كل كود بيشتغل مرة واحدة. احفظها بره الجهاز ده، مش هتظهر تاني:',
          style: QsType.small(t).copyWith(height: 1.6),
        ),
        const SizedBox(height: QsSpace.xs),
        Directionality(
          textDirection: TextDirection.ltr,
          child: Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final code in _recoveryCodes)
                Chip(label: Text(code, style: QsType.small(t))),
            ],
          ),
        ),
        const SizedBox(height: QsSpace.xs),
        QsGhostButton(
          label: 'نسخ أكواد الاسترداد',
          icon: Icons.copy_rounded,
          onPressed: () async {
            await Clipboard.setData(
                ClipboardData(text: _recoveryCodes.join('\n')));
            _say('اتنسخت أكواد الاسترداد. الصقها في مكان آمن.');
          },
        ),
      ],
    );
  }

  Widget _twoFactorCard(BuildContext context) {
    final t = context.qs;
    return QsCard(
      padding: const EdgeInsets.all(QsSpace.md),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _cardHeader(
            context,
            Icons.phonelink_lock_outlined,
            'التحقق بخطوتين (2FA)',
            'بيحمي دخول التطبيق والموقع معًا: جهاز جديد لازم يوافق عليه '
                'جهاز موثوق برقم مطابقة، أو يكتب كود تطبيق المصادقة، '
                'أو كود يوصله على البريد لو الجهاز الموثوق مش متصل.',
          ),
          const SizedBox(height: QsSpace.md),
          if (_twoFactorEnabled) ...[
            QsAccountBanner(
              text:
                  'مفعّل على التطبيق والموقع. أكواد الاسترداد المتبقية: $_recoveryLeft.',
              color: t.success,
              icon: Icons.verified_outlined,
            ),
            const SizedBox(height: QsSpace.sm),
            _codeField(_codeController, 'كود حالي أو كود استرداد'),
            const SizedBox(height: QsSpace.sm),
            QsGhostButton(
              label: 'أكواد استرداد جديدة',
              icon: Icons.refresh_rounded,
              onPressed: _busy
                  ? null
                  : () => _run(() async {
                        final codes = await _api
                            .recoveryRegenerate(_codeController.text.trim());
                        _codeController.clear();
                        setState(() => _recoveryCodes = codes);
                        _say('دي أكواد استرداد جديدة، والقديمة اتلغت.');
                        await _load();
                      }),
            ),
            const SizedBox(height: QsSpace.sm),
            QsGhostButton(
              label: 'إيقاف التحقق بخطوتين',
              icon: Icons.lock_open_outlined,
              onPressed: _busy
                  ? null
                  : () => _run(() async {
                        await _api.totpDisable(_codeController.text.trim());
                        _codeController.clear();
                        setState(() => _recoveryCodes = const []);
                        _say('اتقفل التحقق بخطوتين.');
                        await _load();
                      }),
            ),
          ] else if (_enrollSecret != null) ...[
            Text(
              '1. افتح تطبيق المصادقة واكتب المفتاح ده يدويًا، أو اضغط الزر اللي تحت عشان يفتح التطبيق جاهز:',
              style: QsType.small(t).copyWith(height: 1.6),
            ),
            const SizedBox(height: QsSpace.sm),
            Directionality(
              textDirection: TextDirection.ltr,
              child: SelectableText(
                _enrollSecret!,
                textAlign: TextAlign.center,
                style: QsType.cardTitle(t).copyWith(letterSpacing: 2),
              ),
            ),
            const SizedBox(height: QsSpace.sm),
            QsGhostButton(
              label: 'فتح في تطبيق المصادقة',
              icon: Icons.open_in_new_rounded,
              onPressed: _enrollOtpauth == null
                  ? null
                  : () async {
                      final opened =
                          await launchUrl(Uri.parse(_enrollOtpauth!));
                      if (!opened) {
                        _say(
                            'مفيش تطبيق مصادقة بيفتح الرابط. اكتب المفتاح يدويًا.');
                      }
                    },
            ),
            const SizedBox(height: QsSpace.sm),
            QsGhostButton(
              label: 'نسخ المفتاح',
              icon: Icons.copy_rounded,
              onPressed: () async {
                await Clipboard.setData(ClipboardData(text: _enrollSecret!));
                _say('اتنسخ المفتاح.');
              },
            ),
            const SizedBox(height: QsSpace.md),
            Text('2. اكتب الكود اللي ظهر في التطبيق للتأكيد:',
                style: QsType.small(t)),
            const SizedBox(height: QsSpace.xs),
            _codeField(_codeController, 'كود تطبيق المصادقة'),
            const SizedBox(height: QsSpace.sm),
            QsPrimaryButton(
              label: 'تفعيل التحقق بخطوتين',
              icon: Icons.lock_outline_rounded,
              busy: _busy,
              onPressed: _busy
                  ? null
                  : () => _run(() async {
                        final codes = await _api
                            .totpEnrollConfirm(_codeController.text.trim());
                        _codeController.clear();
                        setState(() {
                          _enrollSecret = null;
                          _enrollOtpauth = null;
                          _recoveryCodes = codes;
                        });
                        _say(
                            'اتفعّل التحقق بخطوتين على التطبيق والموقع معًا. احفظ أكواد الاسترداد.');
                        await _load();
                      }),
            ),
          ] else
            QsPrimaryButton(
              label: 'تفعيل التحقق بخطوتين',
              icon: Icons.phonelink_lock_outlined,
              busy: _busy,
              onPressed: _busy
                  ? null
                  : () => _run(() async {
                        final enrollment = await _api.totpEnrollStart();
                        setState(() {
                          _enrollSecret = enrollment.secret;
                          _enrollOtpauth = enrollment.otpauthUrl;
                          _recoveryCodes = const [];
                        });
                      }),
            ),
          _recoveryCodesBlock(context),
        ],
      ),
    );
  }

  Widget _sessionsCard(BuildContext context) {
    final t = context.qs;
    return QsCard(
      padding: const EdgeInsets.all(QsSpace.md),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _cardHeader(
            context,
            Icons.devices_outlined,
            'الأجهزة والجلسات النشطة',
            'التطبيق والموقع في قائمة واحدة. إنهاء جلسة بيخرّج الجهاز ده فورًا.',
          ),
          const SizedBox(height: QsSpace.md),
          if (_sessions.isEmpty)
            Text('لا توجد جلسات مسجلة بعد.', style: QsType.small(t))
          else
            for (final session in _sessions) ...[
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  QsIconTile(
                    icon: session.platform == 'web'
                        ? Icons.laptop_outlined
                        : Icons.smartphone_outlined,
                    tone: t.accent,
                    size: 36,
                  ),
                  const SizedBox(width: QsSpace.sm),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '${session.deviceName}'
                          '${session.current ? ' · الجهاز ده' : ''}'
                          '${_twoFactorEnabled && !session.trusted ? ' · لسه ما أكملش التحقق' : ''}',
                          style:
                              QsType.cardTitle(t).copyWith(fontSize: 14.5),
                        ),
                        Text(
                          [
                            session.platform == 'web' ? 'موقع' : 'تطبيق',
                            if (session.location != null &&
                                session.location!.isNotEmpty)
                              session.location!,
                            if (session.ipAddress != null &&
                                session.ipAddress!.isNotEmpty)
                              session.ipAddress!,
                            if (session.lastSeenAt != null)
                              'آخر نشاط ${session.lastSeenAt!.day}/${session.lastSeenAt!.month} '
                                  '${_clock12(session.lastSeenAt!)}',
                          ].join(' · '),
                          style: QsType.micro(t).copyWith(height: 1.6),
                        ),
                      ],
                    ),
                  ),
                  TextButton(
                    onPressed: _busy
                        ? null
                        : () => _run(() async {
                              final wasCurrent =
                                  await _api.revokeSession(session.id);
                              if (wasCurrent) {
                                await widget.onSignOut?.call();
                                return;
                              }
                              _say('اتلغت الجلسة، والجهاز ده هيخرج فورًا.');
                              await _load();
                            }),
                    child: Text(session.current
                        ? 'تسجيل خروج الجهاز ده'
                        : 'إنهاء الجلسة'),
                  ),
                ],
              ),
              const SizedBox(height: QsSpace.sm),
            ],
          if (_sessions.length > 1)
            QsGhostButton(
              label: 'تسجيل الخروج من كل الأجهزة التانية',
              icon: Icons.logout_rounded,
              onPressed: _busy
                  ? null
                  : () => _run(() async {
                        await _api.revokeOthers();
                        _say('خرجت من كل الأجهزة التانية.');
                        await _load();
                      }),
            ),
        ],
      ),
    );
  }

  Future<void> _refreshBackups() async {
    final backups = await _drive.listBackups();
    if (mounted) setState(() => _backups = backups);
  }

  Future<void> _restoreSnapshot(Map<String, dynamic> snapshot) async {
    final quizzes = snapshot['quizzes'];
    final count = quizzes is List ? quizzes.length : 0;
    final result = await _api.backupRestore(snapshot);
    _say('تمت الاستعادة: أُضيف ${result['quizzes_added'] ?? 0} من $count اختبار، '
        'و${result['bookmarks_added'] ?? 0} محفوظة. اللي موجود عندك أصلًا ما اتكررش.');
  }

  Widget _driveCard(BuildContext context) {
    final t = context.qs;
    return QsCard(
      padding: const EdgeInsets.all(QsSpace.md),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _cardHeader(
            context,
            Icons.cloud_upload_outlined,
            'النسخ الاحتياطي على Google Drive',
            'احفظ اختباراتك ومحاولاتك ومحفوظاتك في حسابك أنت، بنفس صيغة '
                'الموقع. التطبيق لا يرى إلا الملفات اللي أنشأها بنفسه، '
                'والاستعادة بتضيف بس وما بتحذفش حاجة.',
          ),
          const SizedBox(height: QsSpace.md),
          if (!_drive.connected)
            QsPrimaryButton(
              label: 'اربط Google Drive',
              icon: Icons.cloud_upload_outlined,
              busy: _busy,
              onPressed: _busy
                  ? null
                  : () => _run(() async {
                        await _drive.connect();
                        await _refreshBackups();
                        _say('تم ربط Google Drive.');
                      }),
            )
          else ...[
            QsPrimaryButton(
              label: 'احفظ نسخة الآن',
              icon: Icons.cloud_upload_outlined,
              busy: _busy,
              onPressed: _busy
                  ? null
                  : () => _run(() async {
                        final snapshot = await _api.backupSnapshot();
                        await _drive.uploadBackup(
                          fileName:
                              backupFileName(DateTime.now()),
                          description: backupDescription(snapshot),
                          jsonText: jsonEncode(snapshot),
                        );
                        await _refreshBackups();
                        _say('اتحفظت نسخة جديدة على Drive.');
                      }),
            ),
            const SizedBox(height: QsSpace.sm),
            QsGhostButton(
              label: 'تحديث قائمة النسخ',
              icon: Icons.refresh_rounded,
              onPressed: _busy ? null : () => _run(_refreshBackups),
            ),
            if (_backups.isEmpty) ...[
              const SizedBox(height: QsSpace.sm),
              Text(
                'لا توجد نسخ ظاهرة للتطبيق بعد. النسخ اللي الموقع عملها ممكن '
                'ما تظهرش هنا لأن Google بيعزل ملفات كل عميل، وساعتها '
                'الاستعادة من ملف تحت هي الجسر بينهم.',
                style: QsType.small(t).copyWith(height: 1.6),
              ),
            ],
            for (final file in _backups) ...[
              const SizedBox(height: QsSpace.sm),
              Row(
                children: [
                  Expanded(
                    child: Text(
                      file.createdTime != null
                          ? '${file.createdTime!.day}/${file.createdTime!.month}/${file.createdTime!.year}'
                          : file.name,
                      style: QsType.small(t),
                    ),
                  ),
                  TextButton(
                    onPressed: _busy
                        ? null
                        : () => _run(() async {
                              final text =
                                  await _drive.downloadBackup(file.id);
                              final decoded = jsonDecode(text);
                              if (decoded is! Map) {
                                throw const DriveBackupException(
                                    'الملف ده مش نسخة احتياطية من Quiz Space.');
                              }
                              await _restoreSnapshot(
                                  Map<String, dynamic>.from(decoded));
                            }),
                    child: const Text('استعادة'),
                  ),
                ],
              ),
            ],
            const SizedBox(height: QsSpace.sm),
            TextButton(
              onPressed: _busy
                  ? null
                  : () => setState(() {
                        _drive.disconnect();
                        _backups = const [];
                        _say('تم فصل Drive من الجهاز ده. نسخك باقية على حسابك.');
                      }),
              child: const Text('فصل Drive من الجهاز ده'),
            ),
          ],
          const SizedBox(height: QsSpace.sm),
          QsGhostButton(
            label: 'تنزيل ملف نسخة على الجهاز',
            icon: Icons.download_outlined,
            onPressed: _busy
                ? null
                : () => _run(() async {
                      final snapshot = await _api.backupSnapshot();
                      final path = await FilePicker.saveFile(
                        fileName: backupFileName(DateTime.now()),
                        bytes: utf8.encode(jsonEncode(snapshot)),
                      );
                      if (path != null) _say('نزل ملف النسخة الاحتياطية.');
                    }),
          ),
          const SizedBox(height: QsSpace.sm),
          QsGhostButton(
            label: 'استعادة من ملف',
            icon: Icons.upload_file_outlined,
            onPressed: _busy
                ? null
                : () => _run(() async {
                      final picked = await FilePicker.pickFiles(
                        type: FileType.custom,
                        allowedExtensions: const ['json'],
                        allowMultiple: false,
                        withData: true,
                      );
                      final bytes = picked?.files.firstOrNull?.bytes;
                      if (bytes == null) return;
                      final decoded = jsonDecode(utf8.decode(bytes));
                      if (decoded is! Map) {
                        throw const DriveBackupException(
                            'الملف ده مش نسخة احتياطية من Quiz Space.');
                      }
                      await _restoreSnapshot(
                          Map<String, dynamic>.from(decoded));
                    }),
          ),
        ],
      ),
    );
  }

  Widget _deletionCard(BuildContext context) {
    final t = context.qs;
    final deleteAfter = _deletionDeleteAfter;
    return QsCard(
      padding: const EdgeInsets.all(QsSpace.md),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _cardHeader(
            context,
            Icons.person_off_outlined,
            'حذف الحساب',
            'الحذف بيتم بعد 7 أيام من الطلب، وتقدر تلغي بتسجيل الدخول '
                'في أي وقت قبلها. بعدها اختباراتك وبياناتك بتتمسح نهائيًا.',
          ),
          const SizedBox(height: QsSpace.md),
          if (deleteAfter != null) ...[
            QsAccountBanner(
              text:
                  'الحذف مجدول ليوم ${deleteAfter.day}/${deleteAfter.month}/${deleteAfter.year}.',
              color: t.brick,
              icon: Icons.schedule_outlined,
            ),
            const SizedBox(height: QsSpace.sm),
            QsPrimaryButton(
              label: 'إلغاء حذف الحساب',
              busy: _busy,
              onPressed: _busy
                  ? null
                  : () => _run(() async {
                        await _api.deletionCancel();
                        _say('اتلغى حذف الحساب. حسابك زي ما هو.');
                        await _load();
                      }),
            ),
          ] else if (_showDelete) ...[
            Text(
              'للتأكيد اكتب بريد حسابك (${widget.accountEmail ?? ''})'
              '${_twoFactorEnabled ? ' وكود التحقق بخطوتين الحالي' : ''}.',
              style: QsType.small(t).copyWith(height: 1.6),
            ),
            const SizedBox(height: QsSpace.sm),
            TextField(
              controller: _deleteEmailController,
              textDirection: TextDirection.ltr,
              keyboardType: TextInputType.emailAddress,
              autofillHints: const [AutofillHints.email],
              decoration: InputDecoration(
                hintText: widget.accountEmail ?? 'you@example.com',
                labelText: 'بريد الحساب',
              ),
            ),
            if (_twoFactorEnabled) ...[
              const SizedBox(height: QsSpace.sm),
              _codeField(_deleteCodeController, 'كود التحقق بخطوتين'),
            ],
            const SizedBox(height: QsSpace.sm),
            QsPrimaryButton(
              label: 'جدولة حذف حسابي',
              icon: Icons.person_off_outlined,
              busy: _busy,
              onPressed: _busy
                  ? null
                  : () => _run(() async {
                        final after = await _api.deletionRequest(
                          _deleteEmailController.text.trim(),
                          code: _deleteCodeController.text.trim(),
                        );
                        _say(
                            'الحذف اتجدول${after != null ? ' ليوم ${after.day}/${after.month}/${after.year}' : ''}. '
                            'تقدر تلغي بتسجيل الدخول قبلها. هنخرجك دلوقتي من كل الأجهزة.');
                        await Future<void>.delayed(
                            const Duration(seconds: 2));
                        await widget.onSignOut?.call();
                      }),
            ),
            const SizedBox(height: QsSpace.sm),
            QsGhostButton(
              label: 'تراجع — خلي حسابي',
              onPressed:
                  _busy ? null : () => setState(() => _showDelete = false),
            ),
          ] else
            QsGhostButton(
              label: 'طلب حذف الحساب',
              icon: Icons.person_off_outlined,
              onPressed:
                  _busy ? null : () => setState(() => _showDelete = true),
            ),
        ],
      ),
    );
  }
}
