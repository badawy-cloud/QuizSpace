import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// Keeps the Supabase session in the Android keystore instead of plain
/// SharedPreferences.
///
/// The app authenticates with Firebase ID tokens, so a Supabase session is rare,
/// but when one exists its refresh token is a credential and belongs behind the
/// keystore. If the keystore is unavailable on a device, the session is kept in
/// memory for the run instead of the app failing to start: losing a stored
/// session is harmless here, an app that will not open is not.
class SecureSessionStorage extends LocalStorage {
  SecureSessionStorage({required this.persistSessionKey, FlutterSecureStorage? storage})
      : _storage = storage ?? const FlutterSecureStorage();

  final String persistSessionKey;
  final FlutterSecureStorage _storage;

  bool _usable = true;
  String? _memoryOnly;

  bool get isKeystoreAvailable => _usable;

  @override
  Future<void> initialize() async {
    try {
      await _storage.containsKey(key: persistSessionKey);
    } catch (_) {
      _usable = false;
    }
  }

  @override
  Future<bool> hasAccessToken() async => (await accessToken()) != null;

  @override
  Future<String?> accessToken() async {
    if (!_usable) return _memoryOnly;
    try {
      return await _storage.read(key: persistSessionKey);
    } catch (_) {
      _usable = false;
      return _memoryOnly;
    }
  }

  @override
  Future<void> persistSession(String persistSessionString) async {
    _memoryOnly = persistSessionString;
    if (!_usable) return;
    try {
      await _storage.write(key: persistSessionKey, value: persistSessionString);
    } catch (_) {
      _usable = false;
    }
  }

  @override
  Future<void> removePersistedSession() async {
    _memoryOnly = null;
    if (!_usable) return;
    try {
      await _storage.delete(key: persistSessionKey);
    } catch (_) {
      _usable = false;
    }
  }
}
