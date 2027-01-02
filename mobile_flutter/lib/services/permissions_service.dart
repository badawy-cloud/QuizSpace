import 'dart:async';

import 'package:shared_preferences/shared_preferences.dart';

import 'native_permissions.dart';

class AppPermissionsService {
  static const _notificationPromptKey = 'notification_permission_prompted_v1';
  final _native = NativePermissionService();

  /// One notification prompt at a time, across every service instance:
  /// two callers racing (sheet + automatic prompt) used to stack two
  /// system dialogs, and the second answer overwrote the first.
  static Future<bool>? _notificationPromptInFlight;

  Future<bool> requestNotificationsOnce() async {
    if (await _wasPrompted()) {
      return isGranted(NativePermissionType.notifications);
    }
    return _promptNotifications();
  }

  /// The explicit tap in the permissions sheet. The once-guard above is for
  /// automatic prompts; reusing it here made the button dead for anyone who
  /// had denied once — no dialog, no settings door, no way back. After the
  /// first prompt Android will not show the dialog again reliably, so the
  /// honest door is the app's system settings page.
  Future<bool> requestNotificationsFromSheet() async {
    if (await isGranted(NativePermissionType.notifications)) {
      return true;
    }
    if (await _wasPrompted()) {
      await openAppSettings();
      return false;
    }
    return _promptNotifications();
  }

  /// Shows the system dialog and only then records that the member was
  /// prompted. The flag used to be written before the request: a channel
  /// failure (or the process dying with the dialog up) left it set for a
  /// prompt that never happened, and every later door treated the member
  /// as someone who had already denied. A failed request returns false
  /// with the flag untouched, so the next attempt can still prompt.
  Future<bool> _promptNotifications() {
    final inFlight = _notificationPromptInFlight;
    if (inFlight != null) return inFlight;
    final prompt = () async {
      try {
        final granted =
            await _native.request(NativePermissionType.notifications);
        // The dialog was shown and answered (granted or denied): only
        // now is «prompted» true.
        try {
          final preferences = await SharedPreferences.getInstance();
          await preferences.setBool(_notificationPromptKey, true);
        } catch (_) {
          // Losing the flag only means one more prompt next time; the
          // answer the member just gave still stands.
        }
        return granted;
      } catch (_) {
        return false;
      }
    }();
    _notificationPromptInFlight = prompt;
    unawaited(prompt.whenComplete(() {
      if (identical(_notificationPromptInFlight, prompt)) {
        _notificationPromptInFlight = null;
      }
    }));
    return prompt;
  }

  /// Type-tolerant and failure-tolerant flag read: a wrong-typed
  /// stored value made `getBool` throw out of both doors above (the
  /// automatic prompt crashed its caller; the sheet showed a generic
  /// error instead of prompting). Unreadable means "not prompted",
  /// so the member still gets the dialog / settings door.
  Future<bool> _wasPrompted() async {
    try {
      final preferences = await SharedPreferences.getInstance();
      return preferences.get(_notificationPromptKey) == true;
    } catch (_) {
      return false;
    }
  }

  Future<bool> requestCamera() => _request(NativePermissionType.camera);

  Future<bool> requestPhotos() => _request(NativePermissionType.photos);

  Future<bool> requestInstallPackages() =>
      _request(NativePermissionType.installPackages);

  /// A channel failure is a «not granted», not a crash for the caller:
  /// these booleans gate features, and an uncaught PlatformException
  /// took the whole tap down with it.
  Future<bool> _request(NativePermissionType permission) async {
    try {
      return await _native.request(permission);
    } catch (_) {
      return false;
    }
  }

  Future<bool> isGranted(NativePermissionType permission) async {
    try {
      return await _native.isGranted(permission);
    } catch (_) {
      return false;
    }
  }

  Future<void> openAppSettings() async {
    try {
      await _native.openAppSettings();
    } catch (_) {}
  }

  Future<void> openInstallSettings() async {
    try {
      await _native.openInstallSettings();
    } catch (_) {}
  }
}
