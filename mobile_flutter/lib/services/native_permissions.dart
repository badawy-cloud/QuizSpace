import 'package:flutter/services.dart';

enum NativePermissionType { notifications, camera, photos, installPackages }

/// Thin door to the native permission handler. Deliberately throws on a
/// channel failure (missing handler, lost activity result) instead of
/// answering false: «the dialog never happened» and «the member denied»
/// are different facts, and callers that record a prompt must be able
/// to tell them apart. [AppPermissionsService] is the layer that turns
/// a failure into a plain false for feature gates.
class NativePermissionService {
  static const _channel = MethodChannel('io.quizspace.mobile/permissions');

  Future<bool> request(NativePermissionType permission) async {
    final result = await _channel.invokeMethod<bool>('request', {'permission': permission.name});
    return result ?? false;
  }

  Future<bool> isGranted(NativePermissionType permission) async {
    final result = await _channel.invokeMethod<bool>('isGranted', {'permission': permission.name});
    return result ?? false;
  }

  Future<void> openAppSettings() => _channel.invokeMethod<void>('openAppSettings');

  Future<void> openInstallSettings() => _channel.invokeMethod<void>('openInstallSettings');
}
