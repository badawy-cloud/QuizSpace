import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

import '../services/app_update_service.dart';
import '../services/native_release_policy.dart';
import '../services/background_download_service.dart';
import '../services/permissions_service.dart';
import '../design/qs_splash.dart';
import '../design/qs_tokens.dart';
import '../design/qs_widgets.dart';

// The update surfaces sit on the same paper/ink/brass sheet as the rest
// of the app (they used to be a hardcoded navy card in both themes).

class UpdateGate extends StatefulWidget {
  const UpdateGate({super.key, required this.child, this.service});

  final Widget child;

  /// Replaceable in tests.
  final AppUpdateService? service;

  @override
  State<UpdateGate> createState() => _UpdateGateState();
}

class _UpdateGateState extends State<UpdateGate> with WidgetsBindingObserver {
  late final AppUpdateService _service = widget.service ?? AppUpdateService();
  final _permissions = AppPermissionsService();
  AppUpdateInfo? _update;
  CachedUpdateDownload? _download;
  Timer? _downloadPoller;
  bool _checking = true;
  bool _busy = false;
  bool _installPermissionBlocked = false;
  bool _optionalDismissed = false;
  bool _optionalExpanded = false;
  int? _dismissedRun;
  String? _error;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _checkForUpdate();
  }

  @override
  void dispose() {
    _downloadPoller?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  /// The last time the update check ran. Coming back to the app re-checked the
  /// server every single time; the release table does not change that often, so
  /// a foreground now reuses a recent answer instead of spending the user's data.
  DateTime? _lastCheck;
  static const _recheckAfter = Duration(minutes: 30);

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) return;
    final last = _lastCheck;
    if (last != null && DateTime.now().difference(last) < _recheckAfter) return;
    _checkForUpdate();
  }

  Future<void> _checkForUpdate() async {
    if (!mounted) return;
    _lastCheck = DateTime.now();
    setState(() {
      _checking = true;
      _error = null;
      _installPermissionBlocked = false;
    });
    try {
      final update = await _service.checkForUpdate();
      if (!mounted) return;
      if (update == null) {
        _downloadPoller?.cancel();
        setState(() {
          _update = null;
          _download = null;
        });
        return;
      }

      // The update is published first: reading the download cache is a native
      // call that can fail, and when it threw before this line the catch below
      // left _update null, so an update that had been found was never shown.
      setState(() => _update = update);
      CachedUpdateDownload? cached;
      try {
        cached = await _service.cachedDownload(update);
      } catch (_) {
        // No download this device can see: the card offers to start one.
        cached = null;
      }
      if (!mounted) return;
      setState(() => _download = cached);
      _startDownloadPollingIfNeeded();
    } catch (_) {
      if (mounted) {
        setState(() => _error =
            'تعذر التحقق من التحديث الآن. تحقق من اتصال الإنترنت وحاول مرة أخرى.');
      }
    } finally {
      if (mounted) setState(() => _checking = false);
    }
  }

  void _startDownloadPollingIfNeeded() {
    _downloadPoller?.cancel();
    if (!(_download?.isActive ?? false)) return;
    _downloadPoller = Timer.periodic(
        const Duration(seconds: 2), (_) => _refreshDownloadStatus());
  }

  Future<void> _refreshDownloadStatus() async {
    final update = _update;
    if (update == null || !mounted) return;
    try {
      final state = await _service.refreshBackgroundDownload(update);
      if (!mounted) return;
      setState(() => _download = state);
      if (!(state?.isActive ?? false)) _downloadPoller?.cancel();
    } catch (_) {
      // DownloadManager remains the authority. A transient status read failure
      // must not cancel a download that is continuing outside Flutter.
    }
  }

  Future<void> _downloadOrInstall() async {
    final update = _update;
    if (update == null || _busy) return;
    if (_download?.isReady == true) {
      await _installCached(update);
    } else {
      await _startBackgroundDownload(update);
    }
  }

  Future<void> _startBackgroundDownload(AppUpdateInfo update) async {
    setState(() {
      _busy = true;
      _error = null;
      _installPermissionBlocked = false;
    });
    try {
      final state = await _service.startBackgroundDownload(update);
      if (!mounted) return;
      setState(() => _download = state);
      _startDownloadPollingIfNeeded();
    } on FormatException {
      if (mounted) {
        setState(() =>
            _error = 'رابط التحديث غير موثوق. حاول مرة أخرى من داخل التطبيق.');
      }
    } on PlatformException catch (error) {
      // The native bridge refused the URL (its allowlist disagreed with the
      // Dart one): that is not an internet problem, so do not say it is.
      if (mounted) {
        setState(() => _error = error.code == 'INVALID_UPDATE'
            ? 'رابط التحديث غير موثوق. نزّل النسخة من صفحة التحميل في المتصفح.'
            : 'تعذر بدء تنزيل التحديث. تحقق من الإنترنت وحاول مرة أخرى.');
      }
    } on StateError {
      if (mounted) {
        setState(() => _error = 'تعذر بدء التنزيل في الخلفية. حاول مرة أخرى.');
      }
    } catch (_) {
      if (mounted) {
        setState(() => _error =
            'تعذر بدء تنزيل التحديث. تحقق من الإنترنت وحاول مرة أخرى.');
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _installCached(AppUpdateInfo update) async {
    setState(() {
      _busy = true;
      _error = null;
      _installPermissionBlocked = false;
    });
    try {
      await _service.installCachedUpdate(update);
    } on StateError catch (error) {
      if (!mounted) return;
      final code = error.message;
      setState(() {
        _installPermissionBlocked = code == 'INSTALL_PERMISSION_REQUIRED';
        _error = switch (code) {
          'INSTALL_PERMISSION_REQUIRED' =>
            'السماح بالتثبيت مطلوب من إعدادات Android. فعّله ثم اضغط تثبيت مرة أخرى.',
          'UPDATE_DOWNLOAD_NOT_READY' =>
            'التحديث لسه بيتنزّل. اقفل التطبيق عادي، ولما تفتحه هتلاقيه جاهز أو اضغط تحديث الحالة.',
          _ => 'تعذر بدء تثبيت التحديث.',
        };
      });
    } on FormatException {
      if (mounted) {
        setState(() =>
            _error = 'فشل التحقق من ملف التحديث. بدأ تنزيله من جديد للحماية.');
      }
    } catch (_) {
      if (mounted) {
        setState(() => _error = 'تعذر تثبيت التحديث الآن. حاول مرة أخرى.');
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// The way forward that does not depend on the in-app download: the release
  /// page in the browser, where the APK can be downloaded and opened by hand.
  Future<void> _openReleasePage() async {
    final update = _update;
    if (update == null) return;
    final target =
        update.releaseUrl.isNotEmpty ? update.releaseUrl : update.apkUrl;
    try {
      final opened = await launchUrl(Uri.parse(target),
          mode: LaunchMode.externalApplication);
      if (!opened && mounted) {
        setState(() => _error =
            'تعذر فتح صفحة التحميل. انسخ الرابط وافتحه من المتصفح: $target');
      }
    } catch (_) {
      if (mounted) {
        setState(() => _error =
            'تعذر فتح صفحة التحميل. انسخ الرابط وافتحه من المتصفح: $target');
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    // Nothing of the app is built until the answer is known. Mounting the child
    // here meant the app booted, restored its session and loaded its data, and a
    // mandatory answer then threw all of that away and made the user load it
    // again after installing: two loads for one update. The splash is the only
    // thing on screen until the check answers.
    if (_checking && _update == null) {
      return const QsSplashView();
    }
    final update = _update;
    if (update == null) return widget.child;
    final optional = !update.mandatory;
    if (optional &&
        (_optionalDismissed && _dismissedRun == update.buildNumber) &&
        !_optionalExpanded) {
      return widget.child;
    }
    if (optional && !_optionalExpanded) {
      return Stack(
        children: [
          widget.child,
          Positioned(
            left: 12,
            right: 12,
            bottom: 12,
            child: SafeArea(
              child: _OptionalUpdateBanner(
                update: update,
                onLater: () => setState(() {
                  _optionalDismissed = true;
                  _dismissedRun = update.buildNumber;
                }),
                onUpdate: () => setState(() => _optionalExpanded = true),
              ),
            ),
          ),
        ],
      );
    }
    final view = _UpdateRequiredView(
      update: update,
      // A block has two causes and the player deserves the right one: a release
      // the admin marked, or this install being too many releases behind.
      forcedByCount:
          update.mandatory && update.releasesBehind > maxOptionalReleasesBehind,
      download: _download,
      busy: _busy,
      error: _error,
      installPermissionBlocked: _installPermissionBlocked,
      onDownloadOrInstall: _downloadOrInstall,
      onRetry: _checkForUpdate,
      onOpenInstallSettings: _permissions.openInstallSettings,
      onOpenReleasePage: _openReleasePage,
      // Only an optional update can be put away. A mandatory one has no way out
      // except installing.
      onDismiss: optional
          ? () => setState(() {
                _optionalExpanded = false;
                _optionalDismissed = true;
                _dismissedRun = update.buildNumber;
              })
          : null,
    );
    // The system back gesture must not leave a mandatory screen either.
    return PopScope(canPop: optional, child: view);
  }
}

class _OptionalUpdateBanner extends StatelessWidget {
  const _OptionalUpdateBanner(
      {required this.update, required this.onLater, required this.onUpdate});

  final AppUpdateInfo update;
  final VoidCallback onLater;
  final VoidCallback onUpdate;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    return Material(
      key: const ValueKey('optional-update-banner'),
      color: t.paperRaised,
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(QsRadius.card),
        side: BorderSide(color: t.lineStrong),
      ),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('تحديث جديد متاح (${update.version})',
                style: QsType.cardTitle(t).copyWith(fontSize: 16)),
            const SizedBox(height: 4),
            Text('تقدر تكمّل استخدام التطبيق وتحدّث وقت ما تحب.',
                style: QsType.small(t).copyWith(height: 1.4)),
            const SizedBox(height: 10),
            Row(
              children: [
                Expanded(
                  child: FilledButton(
                    key: const ValueKey('optional-update-now'),
                    onPressed: onUpdate,
                    style: FilledButton.styleFrom(
                      backgroundColor: t.primaryFill,
                      foregroundColor: t.onPrimary,
                      minimumSize: const Size.fromHeight(44),
                    ),
                    child: const Text('تحديث'),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: OutlinedButton(
                    key: const ValueKey('optional-update-later'),
                    onPressed: onLater,
                    style: OutlinedButton.styleFrom(
                      foregroundColor: t.ink,
                      side: BorderSide(color: t.lineStrong),
                      minimumSize: const Size.fromHeight(44),
                    ),
                    child: const Text('لاحقاً'),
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

class _UpdateRequiredView extends StatelessWidget {
  const _UpdateRequiredView({
    required this.update,
    required this.download,
    required this.busy,
    required this.error,
    required this.installPermissionBlocked,
    required this.onDownloadOrInstall,
    required this.onRetry,
    required this.onOpenInstallSettings,
    required this.onOpenReleasePage,
    required this.onDismiss,
    required this.forcedByCount,
  });

  final AppUpdateInfo update;

  /// True when the block comes from being too many releases behind rather than
  /// from a release the admin marked.
  final bool forcedByCount;
  final CachedUpdateDownload? download;
  final bool busy;
  final String? error;
  final bool installPermissionBlocked;
  final VoidCallback onDownloadOrInstall;
  final VoidCallback onRetry;
  final VoidCallback onOpenInstallSettings;
  final VoidCallback onOpenReleasePage;
  final VoidCallback? onDismiss;

  @override
  Widget build(BuildContext context) {
    final progress = download?.progress;
    final isReady = download?.isReady ?? false;
    final isActive = download?.isActive ?? false;
    final isFailed = download?.status == CachedUpdateDownloadStatus.failed;
    final t = context.qs;
    return Scaffold(
      backgroundColor: t.paper,
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: Container(
              decoration: BoxDecoration(
                color: t.paperRaised,
                borderRadius: BorderRadius.circular(QsRadius.cardLarge),
                border: Border.all(color: t.lineStrong),
                boxShadow: t.hardShadow(),
              ),
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const QsLogo(size: 86),
                    const SizedBox(height: 18),
                    Text(
                      onDismiss == null ? 'تحديث مهم متاح' : 'تحديث جديد متاح',
                      key: const ValueKey('update-title'),
                      style: QsType.title(t).copyWith(fontSize: 25),
                    ),
                    const SizedBox(height: 10),
                    Text(
                      onDismiss != null
                          ? 'في نسخة أحدث من QuizSpace. تحديثها اختياري.'
                          : forcedByCount
                              ? 'إنت على نسخة أقدم من ${update.releasesBehind} تحديثات، فلازم تحدّث قبل ما تكمل. النسخة اللي عندك مش هتقدر تكمّل مع السيرفر بشكل آمن.'
                              : 'لازم تحدّث QuizSpace قبل ما تكمل استخدام التطبيق.',
                      textAlign: TextAlign.center,
                      style: QsType.body(t)
                          .copyWith(color: t.inkSoft, height: 1.5),
                    ),
                    const SizedBox(height: 16),
                    Text('الإصدار الجديد ${update.version}',
                        style: QsType.body(t)
                            .copyWith(fontWeight: FontWeight.w800)),
                    if (update.notes.trim().isNotEmpty) ...[
                      const SizedBox(height: 12),
                      Text(update.notes.trim(),
                          maxLines: 14,
                          overflow: TextOverflow.ellipsis,
                          textAlign: TextAlign.center,
                          style: QsType.small(t)
                              .copyWith(color: t.inkFaint, height: 1.4)),
                    ],
                    if (error != null) ...[
                      const SizedBox(height: 18),
                      Container(
                        width: double.infinity,
                        padding: const EdgeInsets.all(13),
                        decoration: BoxDecoration(
                            color: t.brick.withValues(alpha: 0.12),
                            borderRadius: BorderRadius.circular(14),
                            border: Border.all(
                                color: t.brick.withValues(alpha: 0.45))),
                        child: Text(error!,
                            textAlign: TextAlign.center,
                            style: QsType.small(t)
                                .copyWith(color: t.brick, height: 1.4)),
                      ),
                    ],
                    const SizedBox(height: 22),
                    if (isReady) ...[
                      Container(
                        width: double.infinity,
                        padding: const EdgeInsets.all(13),
                        decoration: BoxDecoration(
                            color: t.success.withValues(alpha: 0.12),
                            borderRadius: BorderRadius.circular(14),
                            border: Border.all(
                                color: t.success.withValues(alpha: 0.45))),
                        child: Text('التحديث اتنزّل بالكامل وجاهز للتثبيت.',
                            textAlign: TextAlign.center,
                            style: QsType.small(t).copyWith(
                                color: t.success, fontWeight: FontWeight.w700)),
                      ),
                      const SizedBox(height: 12),
                      SizedBox(
                          width: double.infinity,
                          child: FilledButton.icon(
                              onPressed: busy ? null : onDownloadOrInstall,
                              icon: busy
                                  ? SizedBox(
                                      width: 20,
                                      height: 20,
                                      child: CircularProgressIndicator(
                                          strokeWidth: 2.2, color: t.onPrimary))
                                  : const Icon(Icons.install_mobile_rounded),
                              label: Text(busy
                                  ? 'جاري تجهيز التثبيت...'
                                  : 'تثبيت التحديث'),
                              style: FilledButton.styleFrom(
                                  minimumSize: const Size.fromHeight(52),
                                  backgroundColor: t.primaryFill,
                                  foregroundColor: t.onPrimary,
                                  shape: RoundedRectangleBorder(
                                      borderRadius:
                                          BorderRadius.circular(16))))),
                    ] else if (isActive) ...[
                      LinearProgressIndicator(
                          value: progress,
                          minHeight: 8,
                          borderRadius: BorderRadius.circular(8),
                          color: t.accent,
                          backgroundColor: t.paperDeep),
                      const SizedBox(height: 10),
                      Text(
                          progress != null
                              ? '${(progress * 100).round()}% — التحديث بيتنزّل في الخلفية'
                              : 'التحديث بيتنزّل في الخلفية...',
                          textAlign: TextAlign.center,
                          style: QsType.small(t).copyWith(color: t.inkSoft)),
                      const SizedBox(height: 8),
                      Text(
                          'تقدر تقفل التطبيق عادي. Android هيكمل التنزيل، ولما ترجع هتلاقيه جاهز للتثبيت.',
                          textAlign: TextAlign.center,
                          style: QsType.micro(t)
                              .copyWith(height: 1.45, fontSize: 12)),
                    ] else ...[
                      SizedBox(
                          width: double.infinity,
                          child: FilledButton.icon(
                              onPressed: busy ? null : onDownloadOrInstall,
                              icon: busy
                                  ? SizedBox(
                                      width: 20,
                                      height: 20,
                                      child: CircularProgressIndicator(
                                          strokeWidth: 2.2, color: t.onPrimary))
                                  : const Icon(Icons.download_rounded),
                              label: Text(busy
                                  ? 'جاري بدء التنزيل...'
                                  : isFailed
                                      ? 'إعادة تنزيل التحديث'
                                      : 'تحميل التحديث في الخلفية'),
                              style: FilledButton.styleFrom(
                                  minimumSize: const Size.fromHeight(52),
                                  backgroundColor: t.primaryFill,
                                  foregroundColor: t.onPrimary,
                                  shape: RoundedRectangleBorder(
                                      borderRadius:
                                          BorderRadius.circular(16))))),
                      if (installPermissionBlocked) ...[
                        const SizedBox(height: 10),
                        TextButton.icon(
                            style:
                                TextButton.styleFrom(foregroundColor: t.accent),
                            onPressed: onOpenInstallSettings,
                            icon: const Icon(Icons.settings_rounded),
                            label: const Text('فتح إعدادات التثبيت')),
                      ],
                      if (error != null) ...[
                        const SizedBox(height: 5),
                        TextButton(
                            style:
                                TextButton.styleFrom(foregroundColor: t.accent),
                            onPressed: onRetry,
                            child: const Text('إعادة المحاولة')),
                      ],
                    ],
                    const SizedBox(height: 8),
                    TextButton.icon(
                        key: const ValueKey('update-open-release'),
                        style: TextButton.styleFrom(foregroundColor: t.accent),
                        onPressed: onOpenReleasePage,
                        icon: const Icon(Icons.open_in_browser_rounded),
                        label: const Text('فتح صفحة التحميل في المتصفح')),
                    if (onDismiss != null)
                      TextButton(
                          key: const ValueKey('update-dismiss'),
                          style:
                              TextButton.styleFrom(foregroundColor: t.accent),
                          onPressed: onDismiss,
                          child: const Text('لاحقاً')),
                    const SizedBox(height: 15),
                    Text(
                        'سيتم تثبيت النسخة فوق القديمة، وبيانات الحساب لا تُحذف.',
                        textAlign: TextAlign.center,
                        style: QsType.micro(t)
                            .copyWith(fontSize: 12, height: 1.4)),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
