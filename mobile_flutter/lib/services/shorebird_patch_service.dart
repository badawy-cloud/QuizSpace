import 'dart:async';

import 'package:flutter/services.dart';
import 'package:shorebird_code_push/shorebird_code_push.dart';

/// Drives Shorebird patches the way Ohda does: check in the background,
/// download automatically, then tell the user a restart applies it.
class ShorebirdPatchService {
  ShorebirdPatchService([ShorebirdUpdater? updater])
      : _updater = updater ?? ShorebirdUpdater();

  final ShorebirdUpdater _updater;
  static const _channel = MethodChannel('io.quizspace.mobile/update');

  /// One check at a time, shared by every instance: the gate's service, a
  /// resume, the periodic foreground check and the settings row each used to
  /// hold their own in-flight future (settings builds a fresh instance per
  /// tap), so they raced parallel downloads against each other. Callers
  /// arriving mid-check share the running one's answer, whichever instance
  /// they arrived through. The updater itself is a stateless wrapper over
  /// the platform patcher, so sharing across instances changes nothing else.
  static Future<bool>? _inFlight;

  /// A check that never answers must not hold the settings row (or the
  /// shared in-flight slot) forever. Generous, because downloading the patch
  /// is part of the check and a slow network is not a failure.
  static const _checkTimeout = Duration(seconds: 90);
  static const _readTimeout = Duration(seconds: 10);

  /// Returns true when a patch is downloaded and waiting for a restart.
  /// Throws [TimeoutException] when the check outlives [_checkTimeout], so
  /// callers can say «could not check» instead of «no patch».
  Future<bool> checkAndDownload() {
    final running = _inFlight;
    if (running != null) return running;
    final future = _checkAndDownload().timeout(_checkTimeout);
    _inFlight = future;
    future.whenComplete(() {
      if (identical(_inFlight, future)) _inFlight = null;
    }).ignore();
    return future;
  }

  Future<bool> _checkAndDownload() async {
    if (!_updater.isAvailable) return false;
    var status = await _updater.checkForUpdate();
    if (status == UpdateStatus.outdated) {
      await _updater.update();
      status = await _updater.checkForUpdate();
    }
    return status == UpdateStatus.restartRequired;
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

  Future<void> restartApp() => _channel.invokeMethod<void>('restartApp');
}
