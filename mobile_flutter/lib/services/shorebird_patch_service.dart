import 'package:flutter/services.dart';
import 'package:shorebird_code_push/shorebird_code_push.dart';

/// Drives Shorebird patches the way Ohda does: check in the background,
/// download automatically, then tell the user a restart applies it.
class ShorebirdPatchService {
  ShorebirdPatchService([ShorebirdUpdater? updater])
      : _updater = updater ?? ShorebirdUpdater();

  final ShorebirdUpdater _updater;
  static const _channel = MethodChannel('io.quizspace.mobile/update');

  /// Returns true when a patch is downloaded and waiting for a restart.
  Future<bool> checkAndDownload() async {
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
  Future<int?> currentPatchNumber() async {
    if (!_updater.isAvailable) return null;
    try {
      return (await _updater.readCurrentPatch())?.number;
    } catch (_) {
      return null;
    }
  }

  Future<void> restartApp() => _channel.invokeMethod<void>('restartApp');
}
