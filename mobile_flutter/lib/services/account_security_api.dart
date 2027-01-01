// Client for the unified account-security Edge Function: the same TOTP,
// device sessions, number-matching approval, email-code fallback, scheduled
// deletion and backup snapshot the website uses. This phone keeps a stable
// device id and, once trusted, the session token the server issued it —
// both in the keystore, never in plain preferences.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:firebase_auth/firebase_auth.dart' as firebase;
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../security/pinned_http.dart';

class AccountSecurityApiException implements Exception {
  const AccountSecurityApiException(this.code, this.message);

  final String code;
  final String message;

  @override
  String toString() => message;
}

/// What register_session answered: whether this phone must still prove
/// itself, the number a trusted device must pick, and any scheduled
/// deletion the member can cancel.
class SecurityGateState {
  const SecurityGateState({
    required this.twoFactorEnabled,
    required this.trusted,
    required this.needsVerification,
    this.challengeId,
    this.matchNumber,
    this.trustedRecent = false,
    this.emailAvailable = false,
    this.trustedDeviceAvailable = true,
    this.verificationChannel = 'approval',
    this.deletionDeleteAfter,
    this.notReady = false,
    this.revoked = false,
    this.unverified = false,
    this.unverifiedMessage,
  });

  final bool twoFactorEnabled;
  final bool trusted;
  final bool needsVerification;
  final String? challengeId;
  final int? matchNumber;
  final bool trustedRecent;
  final bool emailAvailable;

  /// Another trusted device exists that could approve by number matching.
  final bool trustedDeviceAvailable;

  /// The one live verification channel: 'approval' or 'email', never both.
  final String verificationChannel;
  final DateTime? deletionDeleteAfter;

  /// Server side not switched on yet: the app behaves exactly as before.
  final bool notReady;

  /// This installation was revoked from another device.
  final bool revoked;

  /// The gate could not reach the server AND this installation holds no
  /// session token for the signed-in account, so it cannot know whether
  /// two-factor verification is owed. Fail closed with a retry door
  /// instead of opening the app: a fresh device that blocks the security
  /// endpoint must not walk past the second factor. An installation that
  /// already holds a token (verified before) keeps offline browsing —
  /// sensitive actions stay server-checked either way.
  final bool unverified;
  final String? unverifiedMessage;

  static SecurityGateState fromPayload(Map<String, dynamic> body) {
    final challenge = body['challenge'];
    final deletion = body['deletion'];
    return SecurityGateState(
      twoFactorEnabled: body['two_factor_enabled'] == true,
      trusted: body['trusted'] == true,
      needsVerification: body['needs_verification'] == true,
      challengeId:
          challenge is Map ? challenge['id']?.toString() : null,
      matchNumber: challenge is Map
          ? (challenge['match_number'] as num?)?.toInt()
          : null,
      trustedRecent: body['trusted_recent'] == true,
      emailAvailable: body['email_available'] == true,
      trustedDeviceAvailable: body['trusted_device_available'] != false,
      verificationChannel:
          body['verification_channel'] == 'email' ? 'email' : 'approval',
      deletionDeleteAfter: deletion is Map
          ? DateTime.tryParse(deletion['delete_after']?.toString() ?? '')?.toLocal()
          : null,
    );
  }
}

/// What a failed register means for the gate. [hasToken] is whether this
/// installation already holds a session token for the signed-in account
/// (it proved itself before). A server that is simply not switched on
/// yet never blocks the app; a transient failure on an installation
/// with no token fails closed, because whether two-factor is owed is
/// exactly what the failed call was supposed to answer.
SecurityGateState securityGateFailureState({
  required String code,
  required String message,
  required bool hasToken,
}) {
  if (code == 'security_not_ready' || hasToken) {
    return const SecurityGateState(
      twoFactorEnabled: false,
      trusted: true,
      needsVerification: false,
      notReady: true,
    );
  }
  return SecurityGateState(
    twoFactorEnabled: false,
    trusted: false,
    needsVerification: false,
    unverified: true,
    unverifiedMessage: message,
  );
}

/// Per-account session tokens as stored in the keystore: one JSON map
/// uid -> token, so two accounts sharing a phone never present (or
/// overwrite) each other's device-session credential. Decoding is
/// forgiving: a corrupt value reads as no tokens, never a crash.
Map<String, String> decodeSessionTokens(String? raw) {
  if (raw == null || raw.trim().isEmpty) return {};
  try {
    final decoded = jsonDecode(raw);
    if (decoded is! Map) return {};
    return {
      for (final entry in decoded.entries)
        if (entry.key.toString().isNotEmpty &&
            entry.value.toString().isNotEmpty)
          entry.key.toString(): entry.value.toString(),
    };
  } catch (_) {
    return {};
  }
}

String encodeSessionTokens(Map<String, String> tokens) => jsonEncode(tokens);

class DeviceSessionInfo {
  const DeviceSessionInfo({
    required this.id,
    required this.platform,
    required this.deviceName,
    required this.current,
    required this.trusted,
    this.ipAddress,
    this.location,
    this.lastSeenAt,
  });

  final String id;
  final String platform;
  final String deviceName;
  final bool current;
  final bool trusted;
  final String? ipAddress;
  final String? location;
  final DateTime? lastSeenAt;

  static DeviceSessionInfo fromPayload(Map<String, dynamic> row) {
    return DeviceSessionInfo(
      id: row['id']?.toString() ?? '',
      platform: row['platform']?.toString() ?? 'web',
      deviceName: row['device_name']?.toString() ?? '',
      current: row['current'] == true,
      trusted: row['trusted'] == true,
      ipAddress: row['ip_address']?.toString(),
      location: row['location']?.toString(),
      lastSeenAt: DateTime.tryParse(row['last_seen_at']?.toString() ?? '')?.toLocal(),
    );
  }
}

class PendingApprovalInfo {
  const PendingApprovalInfo({
    required this.id,
    required this.options,
    required this.deviceName,
    this.ipAddress,
    this.expiresAt,
  });

  final String id;
  final List<int> options;
  final String deviceName;
  final String? ipAddress;

  /// When the request dies server-side; the overlay clears itself then
  /// instead of offering choices for a challenge that can no longer pass.
  final DateTime? expiresAt;

  static PendingApprovalInfo fromPayload(Map<String, dynamic> row) {
    final rawOptions = row['options'];
    return PendingApprovalInfo(
      id: row['id']?.toString() ?? '',
      options: rawOptions is List
          ? rawOptions
              .map((value) => (value as num?)?.toInt() ?? 0)
              .where((value) => value > 0)
              .toList()
          : const [],
      deviceName: row['requester_device_name']?.toString() ?? '',
      ipAddress: row['requester_ip']?.toString(),
      expiresAt: DateTime.tryParse(row['expires_at']?.toString() ?? '')?.toLocal(),
    );
  }
}

class AccountSecurityApi {
  AccountSecurityApi({
    String? supabaseUrl,
    String? supabaseAnonKey,
    FlutterSecureStorage? storage,
    String? Function()? currentUid,
  })  : _supabaseUrl = supabaseUrl ??
            const String.fromEnvironment('SUPABASE_URL'),
        _supabaseAnonKey = supabaseAnonKey ??
            const String.fromEnvironment('SUPABASE_ANON_KEY'),
        _storage = storage ?? const FlutterSecureStorage(),
        _currentUidOverride = currentUid;

  static final AccountSecurityApi instance = AccountSecurityApi();

  static const String _deviceKey = 'qs_security_device_id';

  /// Legacy single-token key, from before tokens were kept per account.
  /// It is presented only to register_session until a trusted answer
  /// claims it for the signed-in account; it is never handed to another
  /// account's calls.
  static const String _tokenKey = 'qs_security_session_token';
  static const String _tokensKey = 'qs_security_session_tokens';

  final String _supabaseUrl;
  final String _supabaseAnonKey;
  final FlutterSecureStorage _storage;
  final String? Function()? _currentUidOverride;

  String? _deviceId;
  Map<String, String> _tokens = {};
  String? _legacyToken;
  Future<void>? _loadFuture;

  String? get _currentUid {
    final override = _currentUidOverride;
    if (override != null) return override();
    try {
      return firebase.FirebaseAuth.instance.currentUser?.uid;
    } catch (_) {
      return null;
    }
  }

  /// The token this installation may present for [uid]: that account's
  /// own, never another account's. The legacy token counts only while
  /// registering, until it is claimed.
  String _tokenFor(String? uid, {bool forRegister = false}) {
    if (uid != null && (_tokens[uid] ?? '').isNotEmpty) return _tokens[uid]!;
    if (forRegister && (_legacyToken ?? '').isNotEmpty) return _legacyToken!;
    return '';
  }

  bool _hasTokenFor(String? uid) =>
      _tokenFor(uid, forRegister: true).isNotEmpty;

  /// Memoized: gate register, push bind and shell bootstrap all fire at
  /// sign-in, and the old flag was set before the first await, so
  /// concurrent callers read a null device id (crash in [deviceId], or
  /// 'device_id': null on the wire) and an empty session token.
  Future<void> _load() => _loadFuture ??= _doLoad();

  Future<void> _doLoad() async {
    try {
      _deviceId = await _storage.read(key: _deviceKey);
      _tokens = decodeSessionTokens(await _storage.read(key: _tokensKey));
      _legacyToken = await _storage.read(key: _tokenKey);
    } catch (_) {
      // Keystore unavailable: in-memory identity for this run only.
    }
    if (_deviceId == null || _deviceId!.isEmpty) {
      final random = Random.secure();
      final suffix = List.generate(
          16, (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0'))
          .join();
      _deviceId = 'android-$suffix';
      try {
        await _storage.write(key: _deviceKey, value: _deviceId);
      } catch (_) {}
    }
  }

  Future<String> deviceId() async {
    await _load();
    return _deviceId!;
  }

  /// The signed-in account's own session token, or empty. Another
  /// account's token is never returned here, so the worker handshake
  /// and the mobile session can no longer present the previous
  /// account's credential after a switch on a shared phone.
  Future<String> sessionToken() async {
    await _load();
    return _tokenFor(_currentUid);
  }

  Future<void> _persistTokens() async {
    try {
      await _storage.write(
          key: _tokensKey, value: encodeSessionTokens(_tokens));
    } catch (_) {}
  }

  Future<void> _keepToken(Object? token, String? uid) async {
    if (token is String && token.isNotEmpty && uid != null && uid.isNotEmpty) {
      _tokens = {..._tokens, uid: token};
      await _persistTokens();
    }
  }

  /// A trusted register answer proves the legacy token belongs to the
  /// signed-in account: file it under that account and drop the legacy
  /// slot, so it can never be presented for anyone else again.
  Future<void> _claimLegacyToken(String? uid) async {
    final legacy = _legacyToken;
    if (legacy == null || legacy.isEmpty || uid == null || uid.isEmpty) {
      return;
    }
    _legacyToken = null;
    if ((_tokens[uid] ?? '').isEmpty) {
      _tokens = {..._tokens, uid: legacy};
      await _persistTokens();
    }
    try {
      await _storage.delete(key: _tokenKey);
    } catch (_) {}
  }

  /// After revocation: drop every token and rotate the device id so the
  /// next deliberate sign-in registers as a fresh device.
  Future<void> forgetInstallation() async {
    _tokens = {};
    _legacyToken = null;
    _loadFuture = null;
    _deviceId = null;
    try {
      await _storage.delete(key: _tokenKey);
      await _storage.delete(key: _tokensKey);
      await _storage.delete(key: _deviceKey);
    } catch (_) {}
    await _load();
  }

  Future<Map<String, dynamic>> call(String action,
      [Map<String, dynamic> extra = const {}]) async {
    await _load();
    final user = firebase.FirebaseAuth.instance.currentUser;
    if (user == null) {
      throw const AccountSecurityApiException(
          'unauthorized', 'سجّل الدخول مرة أخرى.');
    }
    if (_supabaseUrl.trim().isEmpty || _supabaseAnonKey.trim().isEmpty) {
      throw const AccountSecurityApiException(
          'security_not_ready', 'أدوات الأمان لسه بتتفعّل على السيرفر.');
    }
    final String? idToken;
    try {
      idToken = await user.getIdToken();
    } catch (_) {
      throw const AccountSecurityApiException(
          'unauthorized', 'جلستك انتهت. سجّل الدخول مرة أخرى.');
    }
    final endpoint = Uri.parse(
        '${_supabaseUrl.replaceFirst(RegExp(r'/+$'), '')}/functions/v1/account-security');
    final client =
        createPinnedHttpClient(connectionTimeout: const Duration(seconds: 8));
    try {
      final request = await client.postUrl(endpoint)
          .timeout(const Duration(seconds: 12));
      request.headers
        ..set(HttpHeaders.contentTypeHeader, 'application/json')
        ..set(HttpHeaders.acceptHeader, 'application/json')
        ..set('apikey', _supabaseAnonKey)
        ..set(HttpHeaders.authorizationHeader, 'Bearer $idToken')
        ..set('x-qs-auth', 'firebase');
      request.add(utf8.encode(jsonEncode({
        'action': action,
        'device_id': _deviceId,
        // Only this account's own token; the legacy slot rides along
        // solely while registering, until a trusted answer claims it.
        'session_token':
            _tokenFor(user.uid, forRegister: action == 'register_session'),
        ...extra,
      })));
      final httpResponse =
          await request.close().timeout(const Duration(seconds: 18));
      final rawBody = await httpResponse
          .transform(utf8.decoder)
          .join()
          .timeout(const Duration(seconds: 8));
      Map<String, dynamic> body = <String, dynamic>{};
      if (rawBody.trim().isNotEmpty) {
        final decoded = jsonDecode(rawBody);
        if (decoded is Map) body = Map<String, dynamic>.from(decoded);
      }
      if (httpResponse.statusCode < 200 || httpResponse.statusCode >= 300) {
        // The server's Arabic sentence when it sent one; an English
        // refusal code must never reach the member raw.
        final serverError = body['error']?.toString().trim() ?? '';
        throw AccountSecurityApiException(
          body['code']?.toString() ?? 'server_error',
          serverError.isNotEmpty &&
                  RegExp(r'[\u0600-\u06FF]').hasMatch(serverError)
              ? serverError
              : 'حصلت مشكلة. حاول مرة أخرى.',
        );
      }
      await _keepToken(body['session_token'], user.uid);
      return body;
    } on AccountSecurityApiException {
      rethrow;
    } on SocketException {
      throw const AccountSecurityApiException(
          'offline', 'مفيش اتصال بالإنترنت. راجع الشبكة وحاول مرة أخرى.');
    } on TimeoutException {
      throw const AccountSecurityApiException(
          'offline', 'الخادم اتأخر في الرد. حاول مرة أخرى.');
    } on HandshakeException {
      throw const AccountSecurityApiException(
          'offline', 'تعذر الاتصال الآمن بالخادم. حاول مرة أخرى.');
    } on FormatException {
      // A non-JSON error page (proxy 502 and friends) used to escape raw
      // and the gate's handlers, catching only the typed exception, showed
      // nothing at all — the button looked dead.
      throw const AccountSecurityApiException(
          'server_error', 'الخادم رد ردًا غير مفهوم. حاول مرة أخرى.');
    } finally {
      client.close(force: true);
    }
  }

  /// Heartbeat + gate check. Never blocks the app while the server side
  /// is not switched on yet, and an installation that already proved
  /// itself keeps browsing through a transient failure; a revoked
  /// installation is reported, not hidden. But a transient failure on
  /// an installation holding no token for this account fails closed
  /// (see [SecurityGateState.unverified]): opening the app there would
  /// let a fresh device skip the second factor by blocking this
  /// endpoint, and sensitive actions are server-checked either way.
  Future<SecurityGateState> register() async {
    final uid = _currentUid;
    try {
      final body = await call('register_session', {
        'platform': Platform.isIOS ? 'ios' : 'android',
        'device_name':
            Platform.isIOS ? 'iPhone · تطبيق Quiz Space' : 'Android · تطبيق Quiz Space',
        'location': DateTime.now().timeZoneName,
      });
      final state = SecurityGateState.fromPayload(body);
      if (state.trusted && !state.needsVerification) {
        await _claimLegacyToken(uid);
      }
      return state;
    } on AccountSecurityApiException catch (error) {
      if (error.code == 'session_revoked') {
        await forgetInstallation();
        return const SecurityGateState(
          twoFactorEnabled: false,
          trusted: false,
          needsVerification: false,
          revoked: true,
        );
      }
      if (error.code == 'account_deleted') rethrow;
      await _load();
      return securityGateFailureState(
        code: error.code,
        message: error.message,
        hasToken: _hasTokenFor(uid),
      );
    } catch (_) {
      // Firebase/keystore unavailable (or any surprise): same rule as a
      // transient failure — a proven installation browses on, an
      // unproven one waits at the retry door.
      await _load();
      return securityGateFailureState(
        code: 'server_error',
        message: 'تعذر التأكد من أمان الجهاز دلوقتي. حاول مرة أخرى.',
        hasToken: _hasTokenFor(uid),
      );
    }
  }

  Future<void> verifyCode(String method, String code,
      {String? challengeId}) async {
    await call('verify_code', {
      'method': method,
      'code': code,
      if (challengeId != null) 'challenge_id': challengeId,
    });
  }

  Future<String> requestEmailCode() async {
    final body = await call('request_email_code');
    return body['challenge_id']?.toString() ?? '';
  }

  /// Switch the one live channel back to trusted-device approval.
  Future<({String challengeId, int? matchNumber})> requestApproval() async {
    final body = await call('request_approval');
    final challenge = body['challenge'];
    return (
      challengeId: challenge is Map ? challenge['id']?.toString() ?? '' : '',
      matchNumber: challenge is Map
          ? (challenge['match_number'] as num?)?.toInt()
          : null,
    );
  }

  Future<String> pollChallenge(String challengeId) async {
    final body = await call('poll_challenge', {'challenge_id': challengeId});
    return body['status']?.toString() ?? 'pending';
  }

  Future<List<PendingApprovalInfo>> pendingApprovals() async {
    final body = await call('pending_approvals');
    final rows = body['approvals'];
    if (rows is! List) return const [];
    return rows
        .whereType<Map>()
        .map((row) =>
            PendingApprovalInfo.fromPayload(Map<String, dynamic>.from(row)))
        .toList();
  }

  /// Binds this phone's FCM token to its device session so an approval
  /// request can push to it while the app is closed. The server re-checks
  /// that the session is trusted at send time, so binding before this
  /// phone has passed verification grants nothing.
  Future<void> registerPushToken(String token, {required String platform}) async {
    await call('register_push_token', {'token': token, 'platform': platform});
  }

  Future<void> unregisterPushToken(String token, {required String platform}) async {
    await call('unregister_push_token', {'token': token, 'platform': platform});
  }

  Future<void> resolveApproval(String challengeId,
      {int? selectedNumber, bool deny = false}) async {
    await call('resolve_approval', {
      'challenge_id': challengeId,
      if (deny) 'deny': true,
      if (selectedNumber != null) 'selected_number': selectedNumber,
    });
  }

  Future<
      ({
        List<DeviceSessionInfo> sessions,
        bool twoFactorEnabled,
        int recoveryCodesLeft,
        DateTime? deletionDeleteAfter,
      })> sessions() async {
    final body = await call('sessions');
    final rows = body['sessions'];
    final deletion = body['deletion'];
    return (
      sessions: rows is List
          ? rows
              .whereType<Map>()
              .map((row) =>
                  DeviceSessionInfo.fromPayload(Map<String, dynamic>.from(row)))
              .toList()
          : const <DeviceSessionInfo>[],
      twoFactorEnabled: body['two_factor_enabled'] == true,
      recoveryCodesLeft:
          (body['recovery_codes_left'] as num?)?.toInt() ?? 0,
      deletionDeleteAfter: deletion is Map
          ? DateTime.tryParse(deletion['delete_after']?.toString() ?? '')?.toLocal()
          : null,
    );
  }

  Future<bool> revokeSession(String sessionId) async {
    final body = await call('revoke_session', {'session_id': sessionId});
    final wasCurrent = body['was_current'] == true;
    if (wasCurrent) {
      // Ending your own session revokes this installation server-side;
      // keeping its device id would make the next deliberate sign-in
      // read session_revoked and sign straight back out, so the member
      // had to sign in twice. Rotate now, exactly as a remote
      // revocation does when the gate notices it.
      await forgetInstallation();
    }
    return wasCurrent;
  }

  Future<void> revokeOthers() async {
    await call('revoke_others');
  }

  Future<({String secret, String otpauthUrl})> totpEnrollStart() async {
    final body = await call('totp_enroll_start');
    return (
      secret: body['secret']?.toString() ?? '',
      otpauthUrl: body['otpauth_url']?.toString() ?? '',
    );
  }

  Future<List<String>> totpEnrollConfirm(String code) async {
    final body = await call('totp_enroll_confirm', {'code': code});
    final codes = body['recovery_codes'];
    return codes is List ? codes.map((value) => value.toString()).toList() : const [];
  }

  Future<void> totpDisable(String code) async {
    await call('totp_disable', {'code': code});
  }

  Future<List<String>> recoveryRegenerate(String code) async {
    final body = await call('recovery_regenerate', {'code': code});
    final codes = body['recovery_codes'];
    return codes is List ? codes.map((value) => value.toString()).toList() : const [];
  }

  Future<DateTime?> deletionRequest(String confirmEmail,
      {String? code}) async {
    final body = await call('deletion_request', {
      'confirm_email': confirmEmail,
      if (code != null && code.isNotEmpty) 'code': code,
    });
    return DateTime.tryParse(body['delete_after']?.toString() ?? '');
  }

  Future<void> deletionCancel() async {
    await call('deletion_cancel');
  }

  Future<Map<String, dynamic>> backupSnapshot() async {
    final body = await call('backup_snapshot');
    final snapshot = body['snapshot'];
    if (snapshot is Map) return Map<String, dynamic>.from(snapshot);
    throw const AccountSecurityApiException(
        'invalid_backup', 'تعذر تجهيز النسخة الاحتياطية.');
  }

  Future<Map<String, dynamic>> backupRestore(
      Map<String, dynamic> snapshot,
      {bool restoreProfile = false}) {
    return call('backup_restore', {
      'snapshot': snapshot,
      'restore_profile': restoreProfile,
    });
  }
}

/// Adds the device handshake to a request the app makes to the Cloudflare
/// worker.
///
/// The worker works out who an app caller is by asking the session function for
/// its bootstrap, and that function refuses a member with two-factor on unless
/// the request names this device and its session. Without these two headers the
/// worker saw a signed-in member as a guest and answered his Cosmo question with
/// "Sign in to create quizzes or chat with Cosmo" (Youssef, 22 Dec 12:17). A
/// failure to read the handshake is not fatal: the call goes as it did before.
Future<void> attachWorkerDeviceHeaders(HttpHeaders headers) async {
  try {
    final api = AccountSecurityApi.instance;
    headers
      ..set('x-qs-device-id', await api.deviceId())
      ..set('x-qs-device-token', await api.sessionToken());
  } catch (_) {
    // No handshake on this install yet.
  }
}
