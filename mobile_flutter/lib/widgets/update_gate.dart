import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

import '../security/update_url_policy.dart';
import '../services/app_update_service.dart';
import '../services/native_release_policy.dart';
import '../services/background_download_service.dart';
import '../services/permissions_service.dart';
import '../services/shorebird_patch_service.dart';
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

  /// Stall tracking for the active download: how many status polls in a
  /// row saw the same received byte count. A DownloadManager job can sit
  /// «running» with no bytes arriving for as long as the member stares
  /// at it; without this the card offered only «refresh status» forever,
  /// and enqueue alone returns the same stuck job. Polls are counted
  /// rather than clock time, so only time with the card on screen and
  /// polling counts toward the stall.
  int? _lastReceived;
  int _unchangedPolls = 0;
  bool _downloadStalled = false;

  /// Polls run every two seconds, so this is about five minutes.
  static const _stallAfterPolls = 150;

  /// Records a download state for stall purposes. Paused downloads are
  /// the system's decision and already explain themselves, so they never
  /// count as stalled; neither does a finished or failed one. Only timer
  /// polls advance the count: a member tapping «refresh» is not five
  /// minutes passing.
  void _noteDownloadState(CachedUpdateDownload? state,
      {bool fromPoll = false}) {
    if (state == null ||
        !state.isActive ||
        state.status == CachedUpdateDownloadStatus.paused) {
      _lastReceived = null;
      _unchangedPolls = 0;
      _downloadStalled = false;
      return;
    }
    if (_lastReceived != state.received) {
      _lastReceived = state.received;
      _unchangedPolls = 0;
      _downloadStalled = false;
    } else if (fromPoll && ++_unchangedPolls >= _stallAfterPolls) {
      _downloadStalled = true;
    }
  }
  bool _checking = true;
  bool _busy = false;
  bool _installPermissionBlocked = false;
  bool _optionalDismissed = false;
  bool _optionalExpanded = false;
  int? _dismissedRun;
  String? _error;
  final _patch = ShorebirdPatchService();
  bool _patchReady = false;

  /// The patch waiting for a restart, and the one the member put away.
  /// Keyed by number: dismissing patch 5 must not hide patch 6.
  int? _readyPatchNumber;
  int? _dismissedPatchNumber;
  bool _restarting = false;
  Timer? _patchTimer;
  bool _foreground = true;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _splashTimer = Timer(const Duration(milliseconds: 1500), () {
      if (mounted && !_firstCheckDone) {
        setState(() => _splashTimedOut = true);
      }
    });
    _checkForUpdate();
    _checkPatch();
    // A long foreground session used to learn about a patch only on the
    // next resume, which might be hours away. Re-check while foregrounded.
    _patchTimer = Timer.periodic(const Duration(minutes: 10), (_) {
      if (_foreground) _checkPatch();
    });
  }

  @override
  void dispose() {
    _downloadPoller?.cancel();
    _patchTimer?.cancel();
    _splashTimer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  /// The last time the update check actually answered. Coming back to the
  /// app re-checked the server every single time; the release table does not
  /// change that often, so a foreground now reuses a recent answer instead
  /// of spending the user's data. A check that timed out or could not answer
  /// stamps nothing, so the next resume tries again.
  DateTime? _lastCheck;
  static const _recheckAfter = Duration(minutes: 30);

  /// The patch check has its own, shorter throttle: it is one small
  /// request, and a patch is exactly what should not wait half an hour.
  DateTime? _lastPatchCheck;
  static const _patchRecheckAfter = Duration(minutes: 5);

  /// True once the first check has answered (or timed out). Only that
  /// first check may hold the splash; a resume re-check runs behind the
  /// living app instead of tearing its state down for a splash.
  bool _firstCheckDone = false;
  bool _checkInFlight = false;

  /// The splash may hold the app only briefly: on a slow network the
  /// member gets the living app after this and a mandatory answer, if
  /// one arrives, replaces it then — instead of staring at a splash
  /// for the whole 12s check timeout on every cold start.
  bool _splashTimedOut = false;
  Timer? _splashTimer;

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _foreground = state == AppLifecycleState.resumed;
    if (state != AppLifecycleState.resumed) return;
    final last = _lastCheck;
    if (last == null || DateTime.now().difference(last) >= _recheckAfter) {
      _checkForUpdate();
    }
    _checkPatch();
  }

  bool _patchCheckInFlight = false;

  Future<void> _checkPatch() async {
    if (_patchCheckInFlight) return;
    final last = _lastPatchCheck;
    if (last != null && DateTime.now().difference(last) < _patchRecheckAfter) {
      return;
    }
    _patchCheckInFlight = true;
    _lastPatchCheck = DateTime.now();
    try {
      final ready = await _patch.checkAndDownload();
      if (!mounted || !ready) return;
      final number = await _patch.nextPatchNumber();
      if (!mounted) return;
      setState(() {
        _patchReady = true;
        _readyPatchNumber = number;
      });
    } catch (_) {
      // A check that could not answer stamps nothing, like the update
      // check above: the next resume retries instead of the throttle
      // hiding a waiting patch for five minutes after one failure.
      _lastPatchCheck = null;
    } finally {
      _patchCheckInFlight = false;
    }
  }

  Future<void> _restartForPatch() async {
    if (_restarting) return;
    setState(() => _restarting = true);
    try {
      await _patch.restartApp();
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
            content: Text(
                'تعذر إعادة فتح التطبيق من هنا. اقفله وافتحه بنفسك عشان التحديث يشتغل.')));
      }
    } finally {
      if (mounted) setState(() => _restarting = false);
    }
  }

  Widget _withPatchBanner(Widget child) {
    if (!_patchReady || _dismissedPatchNumber == (_readyPatchNumber ?? -1)) {
      return child;
    }
    return Column(children: [
      MaterialBanner(
        content: Text(_readyPatchNumber == null
            ? 'نزل تحديث سريع، أعد فتح التطبيق عشان يشتغل'
            : 'نزل تحديث سريع (باتش رقم $_readyPatchNumber)، أعد فتح التطبيق عشان يشتغل'),
        actions: [
          TextButton(
              onPressed: _restarting
                  ? null
                  : () => setState(
                      () => _dismissedPatchNumber = _readyPatchNumber ?? -1),
              child: const Text('بعدين')),
          FilledButton(
              onPressed: _restarting ? null : _restartForPatch,
              child: Text(_restarting ? 'جاري إعادة الفتح...' : 'أعد الفتح')),
        ],
      ),
      Expanded(child: child),
    ]);
  }

  /// The optional banner's put-away/expanded state belongs to one build.
  /// A different build arriving on a re-check must start from its banner:
  /// inheriting «expanded» from the previous optional update threw the
  /// member straight onto the full-screen card for an update they had
  /// never opened, and inheriting «dismissed» hid it altogether.
  void _resetOptionalForNewBuild(int? buildNumber) {
    if (_update?.buildNumber == buildNumber) return;
    _optionalExpanded = false;
    if (_dismissedRun != buildNumber) _optionalDismissed = false;
  }

  Future<void> _checkForUpdate() async {
    if (!mounted || _checkInFlight) return;
    _checkInFlight = true;
    setState(() {
      _checking = true;
      _error = null;
      _downloadStatusError = false;
      _installPermissionBlocked = false;
    });
    try {
      // Capped here as well as in the service, but longer than the
      // service's own cap: the service answers a timeout with the cached
      // mandatory update, and an equal cap here used to fire first and
      // discard that answer. _lastCheck is stamped only when a check
      // actually answers — stamping it at the start let the 30-minute
      // throttle keep a forced update unblocked for the whole session
      // after one slow or failed check.
      final result = await _service
          .checkForUpdateDetailed()
          .timeout(const Duration(seconds: 20));
      if (!mounted) return;
      switch (result.kind) {
        case UpdateCheckKind.unknown:
          // Could not check: keep whatever is on screen (the app, or a
          // mandatory card already shown) and say nothing here. The cause
          // is reported where the member asks: «عن التطبيق». No stamp, so
          // the next resume checks again instead of trusting this silence.
          _lastCheck = null;
          return;
        case UpdateCheckKind.upToDate:
          _lastCheck = DateTime.now();
          _downloadPoller?.cancel();
          _downloadGeneration++;
          _noteDownloadState(null);
          _resetOptionalForNewBuild(null);
          setState(() {
            _update = null;
            _download = null;
          });
          return;
        case UpdateCheckKind.update:
          final update = result.info!;
          if (update.mandatory &&
              (!isTrustedUpdateUrl(update.apkUrl) ||
                  !isTrustedUpdateUrl(update.checksumUrl))) {
            // A mandatory card whose stored URLs fail the allowlist can
            // never download: showing it traps the member with no way
            // forward. Keep the app open, stamp nothing, and let the next
            // resume re-check for a corrected release instead.
            _lastCheck = null;
            return;
          }
          _lastCheck = DateTime.now();
          // The update is published first: reading the download cache is a
          // native call that can fail, and when it threw before this line
          // the catch below left _update null, so an update that had been
          // found was never shown.
          _downloadGeneration++;
          final generation = _downloadGeneration;
          _resetOptionalForNewBuild(update.buildNumber);
          setState(() => _update = update);
          CachedUpdateDownload? cached;
          try {
            cached = await _service.cachedDownload(update);
          } catch (_) {
            // No download this device can see: the card offers to start one.
            cached = null;
          }
          if (!mounted) return;
          // The member may already have started the download from the
          // card this check just published; applying this older read now
          // would overwrite that state and cancel its polling.
          if (generation != _downloadGeneration ||
              !identical(_update, update)) {
            return;
          }
          if (cached != null && cached.version != update.version) {
            cached = null;
          }
          _noteDownloadState(cached);
          setState(() => _download = cached);
          _startDownloadPollingIfNeeded();
      }
    } on TimeoutException {
      // Even this longer wait ran out. A mandatory update already cached
      // on the device still blocks — timing out must not discard it — and
      // nothing is stamped, so the next resume checks again.
      _lastCheck = null;
      await _showCachedMandatoryIfAny();
    } catch (_) {
      _lastCheck = null;
      if (mounted && _update != null) {
        setState(() => _error =
            'تعذر التحقق من التحديث الآن. تحقق من اتصال الإنترنت وحاول مرة أخرى.');
      }
    } finally {
      _checkInFlight = false;
      if (mounted) {
        setState(() {
          _checking = false;
          _firstCheckDone = true;
        });
      }
    }
  }

  /// Shows the cached mandatory update after a timed-out check, when the
  /// device already knows about one. Its URLs are held to the same
  /// allowlist as any mandatory card.
  Future<void> _showCachedMandatoryIfAny() async {
    if (!mounted || _update != null) return;
    AppUpdateInfo? cached;
    try {
      cached = await _service
          .cachedMandatoryUpdate()
          .timeout(const Duration(seconds: 3));
    } catch (_) {
      return;
    }
    if (!mounted || cached == null) return;
    if (!isTrustedUpdateUrl(cached.apkUrl) ||
        !isTrustedUpdateUrl(cached.checksumUrl)) {
      return;
    }
    _downloadGeneration++;
    final generation = _downloadGeneration;
    _resetOptionalForNewBuild(cached.buildNumber);
    setState(() => _update = cached);
    try {
      final download = await _service.cachedDownload(cached);
      if (!mounted ||
          generation != _downloadGeneration ||
          !identical(_update, cached)) {
        return;
      }
      final state = download?.version == cached.version ? download : null;
      _noteDownloadState(state);
      setState(() => _download = state);
      _startDownloadPollingIfNeeded();
    } catch (_) {}
  }

  void _startDownloadPollingIfNeeded() {
    _downloadPoller?.cancel();
    if (!(_download?.isActive ?? false)) return;
    _downloadPoller = Timer.periodic(
        const Duration(seconds: 2), (_) => _refreshDownloadStatus());
  }

  int _pollFailures = 0;

  /// True while [_error] is the download-status read failure, so a later
  /// successful read clears exactly that message and never an install
  /// or start error that still needs the member.
  bool _downloadStatusError = false;

  /// Guards the download state against its own readers: a timer poll, a
  /// manual refresh and the post-install refresh can all be in flight at
  /// once, and a slow read used to land after a newer one and resurrect a
  /// stale «ready» for a file verification had already deleted. Each read
  /// takes a sequence number and applies only if no newer read has landed;
  /// [_downloadGeneration] bumps whenever the update or the download is
  /// replaced, so a read started for the old one is discarded whole.
  int _pollsInFlight = 0;
  int _downloadGeneration = 0;
  int _downloadReadSeq = 0;
  int _downloadAppliedSeq = 0;

  /// [reportFailure] is for the member's own tap on «refresh»: the
  /// post-install re-read is internal bookkeeping and must not replace
  /// the install error it follows with a status-read error.
  Future<void> _refreshDownloadStatus(
      {bool manual = false, bool? reportFailure}) async {
    final update = _update;
    if (update == null || !mounted) return;
    // Timer polls never stack; a manual tap (or the post-install refresh)
    // may run beside one, and the sequence guard orders their answers.
    if (_pollsInFlight > 0 && !manual) return;
    _pollsInFlight++;
    final generation = _downloadGeneration;
    final seq = ++_downloadReadSeq;
    bool stillCurrent() =>
        mounted &&
        generation == _downloadGeneration &&
        identical(_update, update) &&
        seq > _downloadAppliedSeq;
    try {
      final state = await _service.refreshBackgroundDownload(update);
      if (!stillCurrent()) return;
      _downloadAppliedSeq = seq;
      _pollFailures = 0;
      // A ready state for a different version is not this update's file:
      // never offer its install prompt here.
      final applied = state?.version == update.version ? state : null;
      _noteDownloadState(applied, fromPoll: !manual);
      setState(() {
        _download = applied;
        if (_downloadStatusError) {
          _downloadStatusError = false;
          _error = null;
        }
      });
      if (!(state?.isActive ?? false)) _downloadPoller?.cancel();
    } catch (_) {
      if (!stillCurrent()) return;
      _downloadAppliedSeq = seq;
      // DownloadManager remains the authority. A transient status read
      // failure must not cancel a download continuing outside Flutter —
      // but polling a dead channel forever helps nobody either. A manual
      // tap is answered at once (tapping «refresh» and seeing nothing
      // change read as a dead button) and never counts toward killing
      // the poller; only timer polls do.
      if (reportFailure ?? manual) {
        setState(() {
          _downloadStatusError = true;
          _error =
              'تعذر قراءة حالة التنزيل. اضغط «تحديث حالة التنزيل» عشان نجرّب تاني.';
        });
      } else if (!manual && ++_pollFailures >= 5) {
        _downloadPoller?.cancel();
        setState(() {
          _downloadStatusError = true;
          _error =
              'تعذر قراءة حالة التنزيل. اضغط «تحديث حالة التنزيل» عشان نجرّب تاني.';
        });
      }
    } finally {
      _pollsInFlight--;
    }
  }

  Future<void> _downloadOrInstall() async {
    final update = _update;
    if (update == null || _busy) return;
    // Only this update's own finished download may be installed; a ready
    // state naming another version is re-read, never installed from.
    // installCachedUpdate then verifies checksum and APK identity before
    // Android's installer prompt ever appears.
    if (_download?.isReady == true && _download!.version == update.version) {
      await _installCached(update);
    } else if (_download?.isReady == true) {
      await _refreshDownloadStatus(manual: true);
    } else {
      await _startBackgroundDownload(update);
    }
  }

  Future<void> _startBackgroundDownload(AppUpdateInfo update) =>
      _beginDownload(update, restart: false);

  /// A stalled download's way forward: clear the stuck job and enqueue a
  /// fresh one, instead of refreshing the same frozen state forever.
  Future<void> _restartDownload() async {
    final update = _update;
    if (update == null || _busy) return;
    await _beginDownload(update, restart: true);
  }

  Future<void> _beginDownload(AppUpdateInfo update,
      {required bool restart}) async {
    setState(() {
      _busy = true;
      _error = null;
      _downloadStatusError = false;
      _installPermissionBlocked = false;
    });
    try {
      final state = restart
          ? await _service.restartBackgroundDownload(update)
          : await _service.startBackgroundDownload(update);
      if (!mounted) return;
      // A re-check may have replaced the update while this was starting;
      // the old download's state must not land on the new card.
      if (!identical(_update, update)) return;
      _downloadGeneration++;
      _lastReceived = null;
      _unchangedPolls = 0;
      _downloadStalled = false;
      final applied = state.version == update.version ? state : null;
      _noteDownloadState(applied);
      setState(() => _download = applied);
      _startDownloadPollingIfNeeded();
    } on StateError catch (error) {
      if (error.message == 'UNTRUSTED_UPDATE_URL') {
        // The stored URL is the problem, so the next resume must re-check
        // for a corrected release instead of trusting this answer.
        _lastCheck = null;
      }
      if (mounted && identical(_update, update)) {
        setState(() => _error = error.message == 'UNTRUSTED_UPDATE_URL'
            ? updateInstallErrorAr('UNTRUSTED_UPDATE_URL')
            : 'تعذر بدء التنزيل في الخلفية. حاول مرة أخرى.');
      }
    } on PlatformException catch (error) {
      // The native bridge refused the URL (its allowlist disagreed with the
      // Dart one): that is not an internet problem, so do not say it is.
      if (error.code == 'INVALID_UPDATE') _lastCheck = null;
      if (mounted && identical(_update, update)) {
        setState(() => _error = error.code == 'INVALID_UPDATE'
            ? 'رابط التحديث غير موثوق. نزّل النسخة من صفحة التحميل في المتصفح.'
            : 'تعذر بدء تنزيل التحديث على الجهاز. حاول مرة أخرى.');
      }
    } on TimeoutException {
      if (mounted && identical(_update, update)) {
        setState(() => _error =
            'بدء تنزيل التحديث خد وقت طويل ووقف. حاول مرة أخرى.');
      }
    } catch (_) {
      if (mounted) {
        setState(
            () => _error = 'تعذر بدء تنزيل التحديث. حاول مرة أخرى.');
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _installCached(AppUpdateInfo update) async {
    setState(() {
      _busy = true;
      _error = null;
      _downloadStatusError = false;
      _installPermissionBlocked = false;
    });
    try {
      await _service.installCachedUpdate(update);
    } on StateError catch (error) {
      if (!mounted || !identical(_update, update)) return;
      setState(() {
        _installPermissionBlocked =
            error.message == 'INSTALL_PERMISSION_REQUIRED';
        _error = updateInstallErrorAr(error.message);
      });
    } catch (_) {
      if (mounted && identical(_update, update)) {
        setState(() => _error = 'تعذر تثبيت التحديث الآن. حاول مرة أخرى.');
      }
    } finally {
      // A failed verification deletes the cached file; the card must stop
      // offering «تثبيت» for a file that is gone and offer the download
      // again instead of looping on the same dead button. Bumping the
      // generation first discards any poll read that started before the
      // install attempt and could resurrect the deleted file as «ready».
      _downloadGeneration++;
      try {
        await _refreshDownloadStatus(manual: true, reportFailure: false);
      } catch (_) {}
      if (mounted) setState(() => _busy = false);
    }
  }

  /// The way forward that does not depend on the in-app download: the release
  /// page in the browser, where the APK can be downloaded and opened by hand.
  bool _openingReleasePage = false;

  Future<void> _openReleasePage() async {
    final update = _update;
    // A double-tap opened the browser twice; the second launch landed
    // on top of the first and could bounce the member back here.
    if (update == null || _openingReleasePage) return;
    _openingReleasePage = true;
    try {
      await _openReleasePageNow(update);
    } finally {
      _openingReleasePage = false;
    }
  }

  Future<void> _openReleasePageNow(AppUpdateInfo update) async {
    final target =
        update.releaseUrl.isNotEmpty ? update.releaseUrl : update.apkUrl;
    // Only our own release page (or a trusted APK URL) may be opened: a
    // stored row must not turn this button into a door to anywhere.
    final uri = Uri.tryParse(target);
    // Host and the owner/repository segments compare without case, the
    // same rule the download allowlist applies: a stored URL's
    // capitalisation must not close the one door out of a mandatory card.
    final trustedPage = uri != null &&
        uri.scheme.toLowerCase() == 'https' &&
        uri.host.toLowerCase() == 'github.com' &&
        uri.path.toLowerCase().startsWith('/badawy-cloud/quizspace/releases');
    if (!trustedPage && !isTrustedUpdateUrl(target)) {
      _lastCheck = null;
      setState(() => _error = 'رابط صفحة التحميل غير موثوق، فمش هنفتحه.');
      return;
    }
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
    if (!_firstCheckDone && !_splashTimedOut && _checking && _update == null) {
      return const QsSplashView();
    }
    final update = _update;
    if (update == null) return _withPatchBanner(widget.child);
    final optional = !update.mandatory;
    if (optional &&
        (_optionalDismissed && _dismissedRun == update.buildNumber) &&
        !_optionalExpanded) {
      return _withPatchBanner(widget.child);
    }
    if (optional && !_optionalExpanded) {
      // The patch-ready banner rides above this state too: an optional
      // update banner used to suppress it entirely, so a downloaded patch
      // waited for a restart nobody was told about. Both show — the patch
      // restart at the top, the optional update at the bottom.
      return _withPatchBanner(Stack(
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
      ));
    }
    final view = _UpdateRequiredView(
      update: update,
      // A block has two causes and the player deserves the right one: a release
      // the admin marked, or this install being too many releases behind.
      forcedByCount:
          update.mandatory && update.releasesBehind > maxOptionalReleasesBehind,
      download: _download,
      downloadStalled: _downloadStalled,
      busy: _busy,
      error: _error,
      installPermissionBlocked: _installPermissionBlocked,
      onDownloadOrInstall: _downloadOrInstall,
      onRetry: _checkForUpdate,
      onRefreshDownload: () => _refreshDownloadStatus(manual: true),
      onRestartDownload: _restartDownload,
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
    // An expanded optional update keeps the patch banner above it; a
    // mandatory card does not — a Dart patch cannot satisfy a forced
    // native update, and its restart button there would only loop back
    // to the same card.
    return PopScope(
        canPop: optional, child: optional ? _withPatchBanner(view) : view);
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
    required this.downloadStalled,
    required this.busy,
    required this.error,
    required this.installPermissionBlocked,
    required this.onDownloadOrInstall,
    required this.onRetry,
    required this.onRefreshDownload,
    required this.onRestartDownload,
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

  /// The active download's byte count has not moved for minutes.
  final bool downloadStalled;
  final bool busy;
  final String? error;
  final bool installPermissionBlocked;
  final VoidCallback onDownloadOrInstall;
  final VoidCallback onRetry;

  /// Reads the download's state again. A progress bar that has stopped
  /// moving used to be the end of the page: the only ways on were a button
  /// that starts a second download or one that opens the browser.
  final VoidCallback onRefreshDownload;

  /// Clears the stuck job and starts the download over.
  final VoidCallback onRestartDownload;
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
                      const SizedBox(height: 18),
                      _UpdateNotes(notes: update.notes),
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
                      if (download?.reasonAr != null) ...[
                        const SizedBox(height: 6),
                        Text(download!.reasonAr!,
                            textAlign: TextAlign.center,
                            style: QsType.small(t)
                                .copyWith(color: t.brick, height: 1.4)),
                      ],
                      Text(
                          'تقدر تقفل التطبيق عادي. Android هيكمل التنزيل، ولما ترجع هتلاقيه جاهز للتثبيت.',
                          textAlign: TextAlign.center,
                          style: QsType.micro(t)
                              .copyWith(height: 1.45, fontSize: 12)),
                      const SizedBox(height: 4),
                      TextButton.icon(
                          key: const ValueKey('update-refresh-status'),
                          style:
                              TextButton.styleFrom(foregroundColor: t.accent),
                          onPressed: busy ? null : onRefreshDownload,
                          icon: const Icon(Icons.refresh_rounded),
                          label: const Text('تحديث حالة التنزيل')),
                      if (downloadStalled) ...[
                        const SizedBox(height: 6),
                        Text(
                            'التنزيل واقف من فترة ومفيش حاجة بتنزل. تقدر تبدأه من جديد.',
                            textAlign: TextAlign.center,
                            style: QsType.small(t)
                                .copyWith(color: t.brick, height: 1.4)),
                        const SizedBox(height: 8),
                        SizedBox(
                            width: double.infinity,
                            child: OutlinedButton.icon(
                                key: const ValueKey(
                                    'update-restart-download'),
                                onPressed: busy ? null : onRestartDownload,
                                icon: const Icon(Icons.restart_alt_rounded),
                                label: const Text('إعادة بدء التنزيل'),
                                style: OutlinedButton.styleFrom(
                                    minimumSize: const Size.fromHeight(48),
                                    foregroundColor: t.ink,
                                    side: BorderSide(color: t.lineStrong),
                                    shape: RoundedRectangleBorder(
                                        borderRadius:
                                            BorderRadius.circular(16))))),
                      ],
                    ] else ...[
                      if (isFailed && download?.reasonAr != null) ...[
                        Text(download!.reasonAr!,
                            textAlign: TextAlign.center,
                            style: QsType.small(t)
                                .copyWith(color: t.brick, height: 1.4)),
                        const SizedBox(height: 12),
                      ],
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
                    ],
                    // These two belong to the page, not to one branch of it:
                    // a failed install used to leave the settings link and the
                    // retry behind in the branch it came from, so the state
                    // that most needs them offered neither.
                    if (installPermissionBlocked) ...[
                      const SizedBox(height: 4),
                      TextButton.icon(
                          key: const ValueKey('update-install-settings'),
                          style:
                              TextButton.styleFrom(foregroundColor: t.accent),
                          onPressed: onOpenInstallSettings,
                          icon: const Icon(Icons.settings_rounded),
                          label: const Text('فتح إعدادات التثبيت')),
                    ],
                    if (error != null) ...[
                      const SizedBox(height: 4),
                      TextButton.icon(
                          key: const ValueKey('update-retry'),
                          style:
                              TextButton.styleFrom(foregroundColor: t.accent),
                          onPressed: busy ? null : onRetry,
                          icon: const Icon(Icons.refresh_rounded),
                          label: const Text('إعادة المحاولة')),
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

/// The release notes, read the way they are written: one change per line,
/// each opening with its own category — «إضافة: …»، «تحديث في: …»،
/// «تحديث أمني: …»، «إصلاح: …».
///
/// The page used to print the whole body as one faded, centered paragraph cut
/// at fourteen lines, so the member who tapped تحديث saw an unshaped block of
/// text and never the change they were updating for. Each category is now its
/// own section with its own mark, and nothing is cut.
class _UpdateNotes extends StatelessWidget {
  const _UpdateNotes({required this.notes});

  final String notes;

  /// The order the sections are shown in, whatever order the body used.
  static const _categories = <String>[
    'إضافة',
    'تحديث في',
    'تحديث أمني',
    'إصلاح',
  ];

  static const _marks = <String, IconData>{
    'إضافة': Icons.add_circle_outline_rounded,
    'تحديث في': Icons.tune_rounded,
    'تحديث أمني': Icons.shield_outlined,
    'إصلاح': Icons.build_outlined,
  };

  /// «إضافة: نص» -> (إضافة, نص). A bare «إصلاح:» is the heading of a
  /// grouped body: it reads as (إصلاح, '') so the lines under it keep
  /// their category instead of falling into the uncategorized bucket.
  /// A line with no category of its own is kept rather than thrown away.
  static MapEntry<String, String>? _read(String line) {
    var text = line.trim();
    if (text.isEmpty) return null;
    // Markdown dressing from a GitHub body (headings, bullets, bold
    // categories) is not part of the change.
    text = text.replaceFirst(RegExp(r'^#{1,6}\s*'), '');
    // Bold first: stripping a bullet marker first would eat one star of
    // a bold category («**إضافة:**») and leave the other behind.
    text = text.replaceAll('**', '').trim();
    text = text.replaceFirst(RegExp(r'^[-•*]\s*'), '');
    if (text.isEmpty) return null;
    // The versionCode marker a fallback release body carries is metadata
    // for the updater, not a change to show the member.
    if (RegExp(r'^versionCode\s*:\s*\d+$').hasMatch(text)) return null;
    for (final category in _categories) {
      final match =
          RegExp('^${RegExp.escape(category)}\\s*[:：]\\s*(.*)\$')
              .firstMatch(text);
      if (match != null) {
        return MapEntry(category, match.group(1)!.trim());
      }
    }
    return MapEntry('', text);
  }

  /// The stored notes as sections, in the order above.
  static List<MapEntry<String, List<String>>> sections(String raw) {
    final grouped = <String, List<String>>{};
    // The category a grouped body is currently under: plain lines after
    // a category heading (or a categorized line) belong to it, so a
    // wrapped or grouped change is not reclassified as uncategorized.
    var current = '';
    for (final line in raw.split('\n')) {
      final entry = _read(line);
      if (entry == null) continue;
      if (entry.key.isNotEmpty) {
        current = entry.key;
        if (entry.value.isEmpty) continue;
        grouped.putIfAbsent(entry.key, () => <String>[]).add(entry.value);
      } else {
        grouped.putIfAbsent(current, () => <String>[]).add(entry.value);
      }
    }
    final ordered = <MapEntry<String, List<String>>>[];
    for (final category in _categories) {
      final changes = grouped.remove(category);
      if (changes != null && changes.isNotEmpty) {
        ordered.add(MapEntry(category, changes));
      }
    }
    final uncategorized = grouped.remove('');
    if (uncategorized != null && uncategorized.isNotEmpty) {
      ordered.add(MapEntry('اللي اتغير', uncategorized));
    }
    return ordered;
  }

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    final groups = sections(notes);
    if (groups.isEmpty) return const SizedBox.shrink();
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 6),
      decoration: BoxDecoration(
        color: t.paperDeep,
        borderRadius: BorderRadius.circular(QsRadius.card),
        border: Border.all(color: t.lineStrong),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('اللي اتغير في الإصدار ده',
              style: QsType.cardTitle(t).copyWith(fontSize: 15)),
          const SizedBox(height: 10),
          for (final group in groups) ...[
            Row(
              children: [
                Icon(_marks[group.key] ?? Icons.circle_outlined,
                    size: 16, color: t.accent),
                const SizedBox(width: 6),
                Text(group.key,
                    style: QsType.small(t).copyWith(
                        fontWeight: FontWeight.w800, color: t.accent)),
              ],
            ),
            const SizedBox(height: 6),
            for (final change in group.value)
              Padding(
                padding: const EdgeInsets.only(bottom: 6),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Container(
                      margin: const EdgeInsets.only(top: 7),
                      width: 6,
                      height: 6,
                      decoration: BoxDecoration(
                          color: t.inkFaint, shape: BoxShape.circle),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(change,
                          style:
                              QsType.small(t).copyWith(color: t.ink, height: 1.5)),
                    ),
                  ],
                ),
              ),
            const SizedBox(height: 8),
          ],
        ],
      ),
    );
  }
}
