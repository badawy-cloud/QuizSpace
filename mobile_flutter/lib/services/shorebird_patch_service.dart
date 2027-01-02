import 'dart:async';

import 'package:flutter/services.dart';
import 'package:shorebird_code_push/shorebird_code_push.dart';

/// Drives Shorebird patches the way Ohda does: check in the background,
/// download automatically, then tell the user a restart applies it.
class ShorebirdPatchService {
  ShorebirdPatchService(
      {ShorebirdUpdater? updater,
      Duration checkTimeout = const Duration(seconds: 90),
      Duration hardTimeout = const Duration(minutes: 10)})
      : _updater = updater ?? ShorebirdUpdater(),
        _checkTimeout = checkTimeout,
        _hardTimeout = hardTimeout;

  final ShorebirdUpdater _updater;
  final Duration _checkTimeout;

  /// The longest the shared slot below may be held. A check that never
  /// answers (a wedged native patcher) used to hold it for the life of
  /// the process, so every later check joined the same hung future and
  /// no patch was ever checked for again. Past this, the check is
  /// treated as dead and the next caller may start a fresh one.
  final Duration _hardTimeout;
  static const _channel = MethodChannel('io.quizspace.mobile/update');

  /// One check at a time, shared by every instance: the gate's service, a
  /// resume, the periodic foreground check and the settings row each used to
  /// hold their own in-flight future (settings builds a fresh instance per
  /// tap), so they raced parallel downloads against each other. Callers
  /// arriving mid-check share the running one's answer, whichever instance
  /// they arrived through. The updater itself is a stateless wrapper over
  /// the platform patcher, so sharing across instances changes nothing else.
  static Future<bool>? _inFlight;

  static const _readTimeout = Duration(seconds: 10);

  /// Returns true when a patch is downloaded and waiting for a restart.
  /// Throws [TimeoutException] when the check outlives the check timeout,
  /// so callers can say «could not check» instead of «no patch». The
  /// timeout only releases the caller: the shared in-flight slot is held
  /// until the underlying check really finishes, because freeing it on
  /// timeout let the next caller start a second patch download alongside
  /// the one still running. A generous timeout, because downloading the
  /// patch is part of the check and a slow network is not a failure.
  Future<bool> checkAndDownload() {
    final existing = _inFlight;
    if (existing != null) return existing.timeout(_checkTimeout);
    // The hard cap bounds the shared future itself, not just the caller:
    // when it fires the slot frees (below) even though the underlying
    // native call may still be outstanding.
    final running = _checkAndDownload().timeout(_hardTimeout);
    _inFlight = running;
    running.whenComplete(() {
      if (identical(_inFlight, running)) _inFlight = null;
    }).ignore();
    return running.timeout(_checkTimeout);
  }

  Future<bool> _checkAndDownload() async {
    if (!_updater.isAvailable) return false;
    var status = await _updater.checkForUpdate();
    // At most two downloads: a second, newer patch can appear while the
    // first downloads, but a status that stays outdated after that is a
    // failed download, not «no patch» — say so instead of reporting the
    // member current.
    for (var attempt = 0;
        status == UpdateStatus.outdated && attempt < 2;
        attempt++) {
      await _updater.update();
      status = await _updater.checkForUpdate();
    }
    return switch (status) {
      UpdateStatus.restartRequired => true,
      UpdateStatus.upToDate => false,
      UpdateStatus.outdated => throw StateError('PATCH_DOWNLOAD_INCOMPLETE'),
      // Unavailable (or any future status): the check did not answer, so
      // it must not read as «no patch waiting».
      _ => throw StateError('PATCH_CHECK_UNAVAILABLE'),
    };
  }

  /// The patch this boot is actually running, or null on the base release
  /// (and anywhere Shorebird is unavailable). Shown in settings so a patch
  /// arriving is visible proof, not a claim.
  Future<int?> currentPatchNumber() async => (await currentPatch()).number;

  /// The running patch, keeping «none» apart from «could not read»: a
  /// failed or unavailable read is unknown, never proof of no patch.
  Future<({bool known, int? number})> currentPatch() async {
    if (!_updater.isAvailable) return (known: false, number: null);
    try {
      return (
        known: true,
        number:
            (await _updater.readCurrentPatch().timeout(_readTimeout))?.number
      );
    } catch (_) {
      return (known: false, number: null);
    }
  }

  /// The patch waiting for the next restart, so a dismissal can be keyed
  /// to that patch and a later one still announces itself.
  Future<int?> nextPatchNumber() async {
    if (!_updater.isAvailable) return null;
    try {
      return (await _updater.readNextPatch().timeout(_readTimeout))?.number;
    } catch (_) {
      return null;
    }
  }

  Future<void> restartApp() =>
      _channel.invokeMethod<void>('restartApp').timeout(_readTimeout);
}
