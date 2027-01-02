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

/// A JSON scalar as text; maps/lists/null/bools read as absent instead
/// of stringifying into a bogus id or code ("true", "null"). Blank
/// strings are absent too: an empty challenge id used to start a poll
/// loop against '' that could never resolve. Non-finite numbers
/// (NaN/Infinity from a malformed payload) are absent, not "NaN".
String? _scalarString(Object? value) {
  if (value is String) {
    final trimmed = value.trim();
    return trimmed.isEmpty ? null : trimmed;
  }
  if (value is num && value.isFinite) return value.toString();
  return null;
}

/// A JSON number as an int. String numbers ("42", as some JSON
/// encoders/proxies emit) parse instead of reading as absent, and
/// NaN/Infinity read as absent instead of throwing in [double.toInt].
int? _intOrNull(Object? value) {
  if (value is num) return value.isFinite ? value.toInt() : null;
  if (value is String) {
    final trimmed = value.trim();
    final asInt = int.tryParse(trimmed);
    if (asInt != null) return asInt;
    final asDouble = double.tryParse(trimmed);
    return asDouble != null && asDouble.isFinite ? asDouble.toInt() : null;
  }
  return null;
}

/// Normalises a code the member typed before it goes on the wire:
/// Arabic-Indic (٠-٩) and Eastern Arabic (۰-۹) digits become ASCII
/// (the server only matches ASCII, so a code typed on an Arabic
/// keyboard always failed and burned a lockout attempt), whitespace
/// anywhere is dropped, and letters are upper-cased for recovery
/// codes. Hyphens stay: the server strips them for recovery codes.
String qsNormalizeSecurityCode(String code) {
  final buffer = StringBuffer();
  for (final rune in code.runes) {
    if (rune >= 0x660 && rune <= 0x669) {
      buffer.writeCharCode(0x30 + rune - 0x660);
    } else if (rune >= 0x6F0 && rune <= 0x6F9) {
      buffer.writeCharCode(0x30 + rune - 0x6F0);
    } else if (rune >= 0xFF10 && rune <= 0xFF19) {
      // Fullwidth digits, as some keyboards/autofill emit.
      buffer.writeCharCode(0x30 + rune - 0xFF10);
    } else if (rune == 0xFEFF ||
        rune == 0x200B ||
        rune == 0x200C ||
        rune == 0x200D ||
        rune == 0x200E ||
        rune == 0x200F ||
        rune == 0x2060) {
      // Invisible copy-paste passengers (BOM, zero-width and bidi
      // marks around a code copied from mail/messages): the server
      // would refuse the code and burn a lockout attempt for them.
      continue;
    } else if (rune == 0x20 ||
        rune == 0xA0 ||
        rune == 0x2007 ||
        rune == 0x202F ||
        (rune >= 0x2000 && rune <= 0x200A) ||
        rune == 0x9 ||
        rune == 0xA ||
        rune == 0xD) {
      continue;
    } else {
      buffer.writeCharCode(rune);
    }
  }
  return buffer.toString().toUpperCase();
}

/// Poll status, whitelisted. An unknown/garbled status used to read as
/// "keep polling forever"; mapping it to 'expired' makes the gate
/// re-register, which is the source of truth either way.
String qsPollChallengeStatus(Object? raw) {
  final status = _scalarString(raw)?.toLowerCase();
  return switch (status) {
    'pending' || 'approved' || 'denied' || 'expired' || 'consumed' => status!,
    _ => 'expired',
  };
}

/// Actions whose completion cannot be safely re-asked after an
/// ambiguous failure (timeout / dropped reply once the request was
/// sent): the server may already have burned the recovery code,
/// rotated the recovery set, scheduled the deletion or trusted the
/// device, so a blind "try again" re-asks with a dead code or undoes
/// the member's intent. Read-only actions are not in this set.
bool qsIsAmbiguousSecurityAction(String action) => switch (action) {
      'verify_code' ||
      'request_email_code' ||
      'request_approval' ||
      'resolve_approval' ||
      'revoke_session' ||
      'revoke_others' ||
      'totp_enroll_start' ||
      'totp_enroll_confirm' ||
      'totp_disable' ||
      'recovery_regenerate' ||
      'deletion_request' ||
      'deletion_cancel' ||
      'backup_restore' =>
        true,
      _ => false,
    };

const String qsAmbiguousSecurityMessage =
    'الاتصال انقطع قبل ما يوصلنا تأكيد، فممكن تكون العملية تمت فعلًا. '
    'راجع حالة الأمان الأول قبل ما تعيد المحاولة أو تدخل الكود تاني.';

/// A TOTP enrollment the member can actually use: a base32 secret and
/// an otpauth URL carrying that same secret. A URL whose secret
/// differs from the displayed one would mint an authenticator entry
/// whose codes never match.
bool qsIsValidTotpEnrollment(String secret, String otpauthUrl) {
  final cleanSecret = secret.replaceAll(RegExp(r'\s'), '').toUpperCase();
  if (cleanSecret.length < 16 ||
      !RegExp(r'^[A-Z2-7]+={0,6}$').hasMatch(cleanSecret)) {
    return false;
  }
  final uri = Uri.tryParse(otpauthUrl.trim());
  if (uri == null || uri.scheme != 'otpauth') return false;
  final urlSecret = (uri.queryParameters['secret'] ?? '')
      .replaceAll(RegExp(r'\s'), '')
      .toUpperCase();
  return urlSecret == cleanSecret;
}

/// Recovery codes from a TOTP payload: only non-empty strings count.
/// A malformed list reads as no codes, never as "[object Object]"-style
/// text the member would save as a recovery code.
List<String> qsRecoveryCodesFromPayload(Object? raw) {
  if (raw is! List) return const [];
  // Duplicates dropped: a repeated code in the saved list reads as
  // two spare codes when only one exists server-side.
  final seen = <String>{};
  return [
    for (final value in raw)
      if (value is String &&
          value.trim().isNotEmpty &&
          seen.add(value.trim().toUpperCase()))
        value.trim(),
  ];
}

/// Whether a register answer may claim the legacy unowned token for the
/// signed-in account. Only the server saying so explicitly counts: a
/// trusted answer alone proves nothing about the presented legacy token
/// (an account without two-factor is trusted regardless, and a trusted
/// session can predate the token), so claiming on `trusted` filed one
/// account's token under another account sharing the phone.
bool qsLegacyTokenClaimAllowed(
  Map<String, dynamic> body, {
  required bool presentedLegacy,
}) =>
    presentedLegacy && body['legacy_token_valid'] == true;

/// The wire payload for one account-security call. [extra] is spread
/// first so a caller-supplied key can never override the protected
/// action / device / session-token fields.
Map<String, dynamic> qsSecurityCallPayload({
  required String action,
  required String? deviceId,
  required String sessionToken,
  Map<String, dynamic> extra = const {},
}) =>
    {
      ...extra,
      'action': action,
      'device_id': deviceId,
      'session_token': sessionToken,
    };

/// Whether [endpoint] may carry the Firebase ID token, the anon key
/// and the device session token. HTTPS only, except loopback for a
/// local dev server: a plain-http base URL in a build used to send
/// all three credentials in cleartext to whatever host was named.
bool qsSecurityEndpointAllowed(Uri? endpoint) {
  if (endpoint == null || endpoint.host.isEmpty) return false;
  if (endpoint.scheme == 'https') return true;
  if (endpoint.scheme != 'http') return false;
  final host = endpoint.host.toLowerCase();
  return host == 'localhost' || host == '127.0.0.1' || host == '::1';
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
      challengeId: challenge is Map ? _scalarString(challenge['id']) : null,
      // Number matching is two digits server-side; anything else is
      // a garbled payload, not a number to show the member.
      matchNumber: challenge is Map
          ? switch (_intOrNull(challenge['match_number'])) {
              final n? when n >= 10 && n <= 99 => n,
              _ => null,
            }
          : null,
      trustedRecent: body['trusted_recent'] == true,
      emailAvailable: body['email_available'] == true,
      trustedDeviceAvailable: body['trusted_device_available'] != false,
      verificationChannel:
          body['verification_channel'] == 'email' ? 'email' : 'approval',
      deletionDeleteAfter: deletion is Map
          ? DateTime.tryParse(_scalarString(deletion['delete_after']) ?? '')
              ?.toLocal()
          : null,
    );
  }
}

/// What a failed register means for the gate. [hasToken] is whether this
/// installation already holds a session token for the signed-in account
/// (it proved itself before) — that account's own token only, never the
/// legacy unowned one. A server that is simply not switched on yet
/// (`security_not_ready` from the server) never blocks the app; a
/// transient failure — or a build missing its security configuration
/// (`security_config_missing`, a client defect, not the server being
/// off) — on an installation with no token fails closed, because
/// whether two-factor is owed is exactly what the failed call was
/// supposed to answer. A proven installation keeps browsing either way,
/// so fresh installs on a correctly configured build and offline
/// trusted devices are not locked out.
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
    // String values only: a corrupt {"uid": null} used to decode to
    // the token "null", which counted as proof and let the gate fail
    // open offline; maps/numbers/bools stringified just as bogusly.
    return {
      for (final entry in decoded.entries)
        if (entry.key.toString().trim().isNotEmpty &&
            entry.value is String &&
            (entry.value as String).trim().isNotEmpty)
          entry.key.toString().trim(): (entry.value as String).trim(),
    };
  } catch (_) {
    return {};
  }
}

String encodeSessionTokens(Map<String, String> tokens) => jsonEncode({
      for (final entry in tokens.entries)
        if (entry.key.trim().isNotEmpty && entry.value.trim().isNotEmpty)
          entry.key.trim(): entry.value.trim(),
    });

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
      id: _scalarString(row['id']) ?? '',
      platform: _scalarString(row['platform']) ?? 'web',
      deviceName: _scalarString(row['device_name']) ?? '',
      current: row['current'] == true,
      trusted: row['trusted'] == true,
      ipAddress: _scalarString(row['ip_address']),
      location: _scalarString(row['location']),
      lastSeenAt: DateTime.tryParse(_scalarString(row['last_seen_at']) ?? '')
          ?.toLocal(),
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
      id: _scalarString(row['id']) ?? '',
      // Non-numeric entries are skipped, not cast: one malformed option
      // used to throw and take the whole approval overlay down.
      // Deduped two-digit options: a repeated number rendered two
      // identical buttons, and picking the "wrong" copy burned one
      // of the three approval attempts.
      options: rawOptions is List
          ? {
              for (final value in rawOptions)
                if (_intOrNull(value) case final option?
                    when option >= 10 && option <= 99)
                  option,
            }.toList()
          : const [],
      deviceName: _scalarString(row['requester_device_name']) ?? '',
      ipAddress: _scalarString(row['requester_ip']),
      expiresAt:
          DateTime.tryParse(_scalarString(row['expires_at']) ?? '')?.toLocal(),
    );
  }
}

/// Session rows as the member may act on them: rows with no id
/// (revoke would target ''), duplicate ids, and rows the server
/// marked revoked are dropped, and at most one row is "current" —
/// duplicates used to render two "this device" rows whose revoke
/// buttons disagreed. A last-seen far in the future (clock skew /
/// garbled payload) reads as unknown rather than a future activity.
List<DeviceSessionInfo> qsDeviceSessionsFromPayload(Object? rows,
    {DateTime? now}) {
  if (rows is! List) return const [];
  final seen = <String>{};
  var currentSeen = false;
  final reference = now ?? DateTime.now();
  final sessions = <DeviceSessionInfo>[];
  for (final row in rows.whereType<Map>()) {
    final map = Map<String, dynamic>.from(row);
    // A boolean true is a malformed timestamp but an unambiguous
    // revocation marker; it used to slip through because only
    // scalar timestamps counted.
    if (map['revoked_at'] == true ||
        (map['revoked_at'] != null &&
            _scalarString(map['revoked_at']) != null)) {
      continue;
    }
    final parsed = DeviceSessionInfo.fromPayload(map);
    if (parsed.id.isEmpty || !seen.add(parsed.id)) continue;
    final lastSeen = parsed.lastSeenAt;
    final saneLastSeen = lastSeen != null &&
            lastSeen.isAfter(reference.add(const Duration(minutes: 5)))
        ? null
        : lastSeen;
    final isCurrent = parsed.current && !currentSeen;
    if (parsed.current) currentSeen = true;
    sessions.add(DeviceSessionInfo(
      id: parsed.id,
      platform: parsed.platform,
      deviceName: parsed.deviceName,
      current: isCurrent,
      trusted: parsed.trusted,
      ipAddress: parsed.ipAddress,
      location: parsed.location,
      lastSeenAt: saneLastSeen,
    ));
  }
  return sessions;
}

/// Approval rows: empty-id and duplicate challenges dropped, so the
/// overlay never offers choices for a challenge resolve would target
/// at '' or shows the same request twice.
List<PendingApprovalInfo> qsPendingApprovalsFromPayload(Object? rows) {
  if (rows is! List) return const [];
  final seen = <String>{};
  return [
    for (final row in rows.whereType<Map>())
      if (PendingApprovalInfo.fromPayload(Map<String, dynamic>.from(row))
          case final approval
          when approval.id.isNotEmpty && seen.add(approval.id))
        approval,
  ];
}

class AccountSecurityApi {
  AccountSecurityApi({
    String? supabaseUrl,
    String? supabaseAnonKey,
    FlutterSecureStorage? storage,
    String? Function()? currentUid,
  })  : _supabaseUrl =
            supabaseUrl ?? const String.fromEnvironment('SUPABASE_URL'),
        _supabaseAnonKey = supabaseAnonKey ??
            const String.fromEnvironment('SUPABASE_ANON_KEY'),
        _storage = storage ?? const FlutterSecureStorage(),
        _currentUidOverride = currentUid;

  static final AccountSecurityApi instance = AccountSecurityApi();

  static const String _deviceKey = 'qs_security_device_id';

  /// Legacy single-token key, from before tokens were kept per account.
  /// It is presented only to register_session, and claimed for an
  /// account only when the server explicitly answers
  /// `legacy_token_valid` (see [qsLegacyTokenClaimAllowed]); until then
  /// it counts as proof for nobody.
  static const String _tokenKey = 'qs_security_session_token';
  static const String _tokensKey = 'qs_security_session_tokens';

  /// Per-account device ids (uid -> device id). Accounts start on the
  /// shared legacy device id — that is where their existing server
  /// sessions live — but a revocation rotates only that account's id,
  /// so one account ending its session no longer forgets every other
  /// account sharing the phone.
  static const String _deviceIdsKey = 'qs_security_device_ids';

  final String _supabaseUrl;
  final String _supabaseAnonKey;
  final FlutterSecureStorage _storage;
  final String? Function()? _currentUidOverride;

  String? _deviceId;
  Map<String, String> _deviceIds = {};
  Map<String, String> _tokens = {};
  String? _legacyToken;
  Future<void>? _loadFuture;

  /// Bumped by every forget: a call or load that started before a
  /// revocation must not resurrect the revoked token/device when it
  /// lands afterwards.
  int _generation = 0;

  /// Serializes token/device mutations so concurrent calls and a
  /// forget cannot interleave their keystore writes.
  Future<void> _mutationTail = Future<void>.value();

  /// Last call sequence that stored a token per account: a slow older
  /// response must not overwrite a newer token (the server rotates the
  /// hash on every issue, so the older one is already dead).
  final Map<String, int> _tokenSeq = {};
  int _callSeq = 0;

  /// Keystore reads that failed: while a value could not be read, its
  /// stored copy must not be overwritten with the in-memory guess.
  bool _deviceReadFailed = false;
  bool _deviceIdsReadFailed = false;
  bool _tokensReadFailed = false;
  bool _legacyReadFailed = false;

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
  /// own, never another account's. The legacy token rides along only
  /// while registering, so the server can say whether it is valid for
  /// this account; it is never presented anywhere else.
  String _tokenFor(String? uid, {bool forRegister = false}) {
    if (uid != null && (_tokens[uid] ?? '').isNotEmpty) return _tokens[uid]!;
    if (forRegister && (_legacyToken ?? '').isNotEmpty) return _legacyToken!;
    return '';
  }

  /// Whether this installation already proved itself for [uid]. Only
  /// that account's own token counts: the legacy token is unowned, so
  /// counting it let any account on the phone browse past a failed
  /// gate check on another account's proof.
  bool _hasTokenFor(String? uid) =>
      uid != null && (_tokens[uid] ?? '').isNotEmpty;

  Future<T> _serialized<T>(Future<T> Function() operation) {
    final result = _mutationTail.then((_) => operation());
    _mutationTail = result.then<void>((_) {}, onError: (_) {});
    return result;
  }

  static String _newDeviceId() {
    final random = Random.secure();
    final suffix = List.generate(
            16, (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0'))
        .join();
    return 'android-$suffix';
  }

  /// Memoized: gate register, push bind and shell bootstrap all fire at
  /// sign-in, and the old flag was set before the first await, so
  /// concurrent callers read a null device id (crash in [deviceId], or
  /// 'device_id': null on the wire) and an empty session token.
  Future<void> _load() {
    final existing = _loadFuture;
    if (existing != null) return existing;
    final generation = _generation;
    late final Future<void> future;
    future = _doLoad(generation).whenComplete(() {
      // A load that could not read the keystore is not memoized: the
      // next caller retries, instead of the whole run living on the
      // in-memory guess (and later persisting it over the real data).
      if (identical(_loadFuture, future) &&
          (_deviceReadFailed ||
              _deviceIdsReadFailed ||
              _tokensReadFailed ||
              _legacyReadFailed)) {
        _loadFuture = null;
      }
    });
    _loadFuture = future;
    return future;
  }

  Future<({String? value, bool ok})> _readKey(String key) async {
    try {
      return (value: await _storage.read(key: key), ok: true);
    } catch (_) {
      return (value: null, ok: false);
    }
  }

  Future<void> _doLoad(int generation) async {
    final device = await _readKey(_deviceKey);
    final deviceIds = await _readKey(_deviceIdsKey);
    final tokens = await _readKey(_tokensKey);
    final legacy = await _readKey(_tokenKey);
    // A forget landed while reading: its state wins, this stale read
    // must not resurrect the revoked identity or tokens.
    if (generation != _generation) return;
    _deviceReadFailed = !device.ok;
    _deviceIdsReadFailed = !deviceIds.ok;
    _tokensReadFailed = !tokens.ok;
    _legacyReadFailed = !legacy.ok;
    if (device.value != null && device.value!.isNotEmpty) {
      // Keep an identity already in use this run (a session may have
      // registered under it while the keystore was unreadable); the
      // stored one is never overwritten either way.
      _deviceId ??= device.value;
    }
    if (deviceIds.ok) {
      _deviceIds = {...decodeSessionTokens(deviceIds.value), ..._deviceIds};
    }
    if (tokens.ok) {
      _tokens = {...decodeSessionTokens(tokens.value), ..._tokens};
    }
    if (legacy.ok && (legacy.value ?? '').trim().isNotEmpty) {
      _legacyToken ??= legacy.value!.trim();
    }
    if (_deviceId == null || _deviceId!.isEmpty) {
      _deviceId = _newDeviceId();
      // Persist only when the read actually answered "nothing stored":
      // writing after a failed read would replace the real device
      // identity with this run's guess.
      if (!_deviceReadFailed) {
        try {
          await _storage.write(key: _deviceKey, value: _deviceId);
        } catch (_) {}
      }
    }
  }

  /// This account's device id, assigning the shared legacy id on first
  /// use (existing server sessions live under it). Serialized with the
  /// other mutations so a concurrent revocation rotation cannot be
  /// overwritten by a stale assignment.
  Future<String> _deviceIdFor(String? uid) async {
    await _load();
    if (uid == null || uid.isEmpty) return _deviceId!;
    final known = _deviceIds[uid];
    if (known != null && known.isNotEmpty) return known;
    return _serialized(() async {
      final assigned = _deviceIds[uid];
      if (assigned != null && assigned.isNotEmpty) return assigned;
      final deviceId = _deviceId!;
      _deviceIds = {..._deviceIds, uid: deviceId};
      await _persistDeviceIds();
      return deviceId;
    });
  }

  Future<String> deviceId() => _deviceIdFor(_currentUid);

  /// The signed-in account's own session token, or empty. Another
  /// account's token is never returned here, so the worker handshake
  /// and the mobile session can no longer present the previous
  /// account's credential after a switch on a shared phone.
  Future<String> sessionToken() async {
    await _load();
    return _tokenFor(_currentUid);
  }

  /// Callers hold the mutation lock. A map whose stored copy could not
  /// be read is never persisted: writing the partial in-memory map
  /// would erase the other accounts' stored tokens/device ids.
  Future<void> _persistTokens() async {
    if (_tokensReadFailed) return;
    try {
      await _storage.write(
          key: _tokensKey, value: encodeSessionTokens(_tokens));
    } catch (_) {}
  }

  Future<void> _persistDeviceIds() async {
    if (_deviceIdsReadFailed) return;
    try {
      await _storage.write(
          key: _deviceIdsKey, value: encodeSessionTokens(_deviceIds));
    } catch (_) {}
  }

  Future<void> _keepToken(
    Object? token,
    String? uid, {
    required int generation,
    required int sequence,
  }) {
    if (token is! String ||
        token.trim().isEmpty ||
        uid == null ||
        uid.isEmpty) {
      return Future<void>.value();
    }
    return _serialized(() async {
      // A forget (revocation) or a newer call landed first: this token
      // belongs to a dead session and must not resurrect it.
      if (generation != _generation) return;
      if (sequence < (_tokenSeq[uid] ?? 0)) return;
      _tokenSeq[uid] = sequence;
      _tokens = {..._tokens, uid: token.trim()};
      await _persistTokens();
    });
  }

  /// The server explicitly validated the legacy token for [uid]: file
  /// it under that account and drop the legacy slot, so it can never
  /// be presented for anyone else again.
  Future<void> _claimLegacyToken(String? uid, {required int generation}) {
    if (uid == null || uid.isEmpty) return Future<void>.value();
    return _serialized(() async {
      if (generation != _generation) return;
      final legacy = _legacyToken;
      if (legacy == null || legacy.isEmpty) return;
      _legacyToken = null;
      if ((_tokens[uid] ?? '').isEmpty) {
        _tokens = {..._tokens, uid: legacy};
        await _persistTokens();
      }
      try {
        await _storage.delete(key: _tokenKey);
      } catch (_) {}
    });
  }

  /// After revocation. With [onlyUid], only that account is forgotten:
  /// its token drops and its device id rotates so its next deliberate
  /// sign-in registers as a fresh device, while other accounts on the
  /// phone keep their tokens and device ids. The unowned legacy token
  /// drops too — it may be the revoked account's, and it counts as
  /// proof for nobody until the server validates it. Without
  /// [onlyUid] the whole installation is forgotten.
  ///
  /// Serialized and generation-guarded: a call still in flight when
  /// the revocation lands cannot write its token back afterwards.
  Future<void> forgetInstallation({String? onlyUid}) async {
    await _load();
    // One retry when the keystore read failed, so the forget can
    // actually reach the stored copy instead of only memory.
    if (_deviceReadFailed ||
        _deviceIdsReadFailed ||
        _tokensReadFailed ||
        _legacyReadFailed) {
      await _load();
    }
    await _serialized(() async {
      _generation++;
      _legacyToken = null;
      try {
        await _storage.delete(key: _tokenKey);
      } catch (_) {}
      if (onlyUid != null && onlyUid.isNotEmpty) {
        _tokens = {..._tokens}..remove(onlyUid);
        _tokenSeq.remove(onlyUid);
        _deviceIds = {..._deviceIds, onlyUid: _newDeviceId()};
        await _persistTokens();
        await _persistDeviceIds();
        return;
      }
      _tokens = {};
      _tokenSeq.clear();
      _deviceIds = {};
      _deviceId = _newDeviceId();
      _deviceReadFailed = false;
      _deviceIdsReadFailed = false;
      _tokensReadFailed = false;
      _legacyReadFailed = false;
      try {
        await _storage.delete(key: _tokensKey);
        await _storage.delete(key: _deviceIdsKey);
        await _storage.write(key: _deviceKey, value: _deviceId);
      } catch (_) {}
    });
  }

  Future<Map<String, dynamic>> call(String action,
      [Map<String, dynamic> extra = const {}]) async {
    await _load();
    firebase.User? user;
    try {
      user = firebase.FirebaseAuth.instance.currentUser;
    } catch (_) {
      // Firebase not initialised: the raw SDK throw escaped every
      // typed handler in the gate/settings, leaving a dead button.
      user = null;
    }
    if (user == null) {
      throw const AccountSecurityApiException(
          'unauthorized', 'سجّل الدخول مرة أخرى.');
    }
    if (_supabaseUrl.trim().isEmpty || _supabaseAnonKey.trim().isEmpty) {
      // A build defect, not the server being switched off: its own
      // code, so the gate does not fail open on it (see
      // [securityGateFailureState]).
      throw const AccountSecurityApiException('security_config_missing',
          'إعدادات الاتصال بخدمة الأمان ناقصة في النسخة دي. حدّث التطبيق أو تواصل مع الدعم.');
    }
    final generation = _generation;
    final deviceId = await _deviceIdFor(user.uid);
    final String? idToken;
    try {
      idToken = await user.getIdToken();
    } catch (_) {
      throw const AccountSecurityApiException(
          'unauthorized', 'جلستك انتهت. سجّل الدخول مرة أخرى.');
    }
    if (idToken == null || idToken.isEmpty) {
      // Sending "Bearer null" earned a generic server refusal that
      // hid the real cause: there is no live session to present.
      throw const AccountSecurityApiException(
          'unauthorized', 'جلستك انتهت. سجّل الدخول مرة أخرى.');
    }
    if (_currentUid != user.uid || generation != _generation) {
      // The account switched — or this installation was forgotten
      // (revocation) — while this call was being prepared: a
      // sensitive action captured for the old account/session must
      // not dispatch afterwards with the revoked device id, which
      // could re-register the very session that was just ended.
      throw const AccountSecurityApiException('account_changed',
          'اتغيّر الحساب المسجّل دخوله أثناء العملية. حاول مرة أخرى بالحساب الحالي.');
    }
    final endpoint = Uri.tryParse(
        '${_supabaseUrl.trim().replaceFirst(RegExp(r'/+$'), '')}/functions/v1/account-security');
    if (!qsSecurityEndpointAllowed(endpoint)) {
      throw const AccountSecurityApiException('security_config_missing',
          'إعدادات الاتصال بخدمة الأمان ناقصة في النسخة دي. حدّث التطبيق أو تواصل مع الدعم.');
    }
    final client =
        createPinnedHttpClient(connectionTimeout: const Duration(seconds: 8));
    // Once the request is on the wire, a lost reply no longer means
    // "nothing happened" for a mutating action (see
    // [qsIsAmbiguousSecurityAction]).
    var dispatched = false;
    bool ambiguous() => dispatched && qsIsAmbiguousSecurityAction(action);
    // Sequence at dispatch, not at preparation: a call held up in
    // getIdToken while a newer call dispatched and stored its token
    // used to have its own (live, later-rotated) token rejected as
    // stale, leaving the dead earlier token stored.
    final sequence = ++_callSeq;
    try {
      final request = await client
          .postUrl(endpoint!)
          .timeout(const Duration(seconds: 12));
      // Never follow a redirect with the Authorization/apikey
      // headers and the session token in the body: a 3xx from a
      // proxy or a moved function must surface as an error, not
      // re-send the credentials to the redirect target.
      request.followRedirects = false;
      request.headers
        ..set(HttpHeaders.contentTypeHeader, 'application/json')
        ..set(HttpHeaders.acceptHeader, 'application/json')
        ..set('apikey', _supabaseAnonKey)
        ..set(HttpHeaders.authorizationHeader, 'Bearer $idToken')
        ..set('x-qs-auth', 'firebase');
      request.add(utf8.encode(jsonEncode(qsSecurityCallPayload(
        action: action,
        deviceId: deviceId,
        // Only this account's own token; the legacy slot rides along
        // solely while registering, until the server validates it.
        sessionToken:
            _tokenFor(user.uid, forRegister: action == 'register_session'),
        extra: extra,
      ))));
      dispatched = true;
      final httpResponse =
          await request.close().timeout(const Duration(seconds: 18));
      final rawBody = await httpResponse
          .transform(utf8.decoder)
          .join()
          .timeout(const Duration(seconds: 8));
      Map<String, dynamic> body = <String, dynamic>{};
      if (rawBody.trim().isNotEmpty) {
        final decoded = jsonDecode(rawBody);
        if (decoded is Map) {
          body = Map<String, dynamic>.from(decoded);
        } else if (httpResponse.statusCode >= 200 &&
            httpResponse.statusCode < 300) {
          // A 2xx that is not a JSON object is not a success this
          // client can act on; treating it as an empty body hid it.
          throw const FormatException('non-object security response');
        }
      }
      if (httpResponse.statusCode < 200 || httpResponse.statusCode >= 300) {
        // The server's Arabic sentence when it sent one; an English
        // refusal code must never reach the member raw. The code is
        // accepted only in its expected shape, and the sentence is
        // capped so a garbled payload cannot flood the UI.
        final serverError = _scalarString(body['error']) ?? '';
        final rawCode = _scalarString(body['code'])?.toLowerCase();
        final code = rawCode != null &&
                RegExp(r'^[a-z0-9][a-z0-9_-]*$').hasMatch(rawCode)
            ? rawCode
            : null;
        if (code == null && httpResponse.statusCode >= 500 && ambiguous()) {
          // A bare 5xx after dispatch may follow a completed action
          // (the deletion was scheduled, then a later step failed):
          // do not invite a blind re-ask with a burned code.
          throw const AccountSecurityApiException(
              'ambiguous_result', qsAmbiguousSecurityMessage);
        }
        throw AccountSecurityApiException(
          code ?? 'server_error',
          serverError.isNotEmpty &&
                  RegExp(r'[\u0600-\u06FF]').hasMatch(serverError)
              ? (serverError.length > 300
                  ? serverError.substring(0, 300)
                  : serverError)
              : 'حصلت مشكلة. حاول مرة أخرى.',
        );
      }
      await _keepToken(body['session_token'], user.uid,
          generation: generation, sequence: sequence);
      return body;
    } on AccountSecurityApiException {
      rethrow;
    } on SocketException {
      if (ambiguous()) {
        throw const AccountSecurityApiException(
            'ambiguous_result', qsAmbiguousSecurityMessage);
      }
      throw const AccountSecurityApiException(
          'offline', 'مفيش اتصال بالإنترنت. راجع الشبكة وحاول مرة أخرى.');
    } on TimeoutException {
      if (ambiguous()) {
        throw const AccountSecurityApiException(
            'ambiguous_result', qsAmbiguousSecurityMessage);
      }
      throw const AccountSecurityApiException(
          'offline', 'الخادم اتأخر في الرد. حاول مرة أخرى.');
    } on HandshakeException {
      throw const AccountSecurityApiException(
          'offline', 'تعذر الاتصال الآمن بالخادم. حاول مرة أخرى.');
    } on FormatException {
      // A non-JSON error page (proxy 502 and friends) used to escape raw
      // and the gate's handlers, catching only the typed exception, showed
      // nothing at all — the button looked dead. After dispatch on a
      // mutating action it is ambiguous, not a plain failure.
      if (ambiguous()) {
        throw const AccountSecurityApiException(
            'ambiguous_result', qsAmbiguousSecurityMessage);
      }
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
    await _load();
    final generation = _generation;
    // The legacy token is presented only when this account has no
    // token of its own; remember that, so a claim can only follow a
    // presentation the server actually judged.
    final presentedLegacy = uid != null &&
        (_tokens[uid] ?? '').isEmpty &&
        (_legacyToken ?? '').isNotEmpty;
    try {
      final body = await call('register_session', {
        'platform': Platform.isIOS ? 'ios' : 'android',
        'device_name': Platform.isIOS
            ? 'iPhone · تطبيق Quiz Space'
            : 'Android · تطبيق Quiz Space',
        'location': DateTime.now().timeZoneName,
      });
      final state = SecurityGateState.fromPayload(body);
      if (uid != null && _currentUid != uid) {
        // Switched (or signed out) while registering: the old
        // account's gate state — challenge, match number, scheduled
        // deletion — must not be applied to the new session. The
        // gate's queued re-register answers for the new account.
        throw const AccountSecurityApiException('account_changed',
            'اتغيّر الحساب المسجّل دخوله أثناء العملية. حاول مرة أخرى بالحساب الحالي.');
      }
      if (_currentUid == uid &&
          qsLegacyTokenClaimAllowed(body, presentedLegacy: presentedLegacy)) {
        await _claimLegacyToken(uid, generation: generation);
      }
      return state;
    } on AccountSecurityApiException catch (error) {
      if (error.code == 'account_changed') rethrow;
      if (error.code == 'session_revoked') {
        // Only the revoked account is forgotten; other accounts on
        // this phone keep their sessions.
        if (uid != null && uid.isNotEmpty) {
          await forgetInstallation(onlyUid: uid);
        }
        if (uid != null && _currentUid != uid) {
          // Revoked account already left: reporting `revoked` now
          // would sign the new account out for the old one's fate.
          throw const AccountSecurityApiException('account_changed',
              'اتغيّر الحساب المسجّل دخوله أثناء العملية. حاول مرة أخرى بالحساب الحالي.');
        }
        return const SecurityGateState(
          twoFactorEnabled: false,
          trusted: false,
          needsVerification: false,
          revoked: true,
        );
      }
      if (error.code == 'account_deleted') rethrow;
      if (uid != null && _currentUid != uid) {
        throw const AccountSecurityApiException('account_changed',
            'اتغيّر الحساب المسجّل دخوله أثناء العملية. حاول مرة أخرى بالحساب الحالي.');
      }
      await _load();
      return securityGateFailureState(
        code: error.code,
        message: error.message,
        hasToken: _hasTokenFor(uid),
      );
    } catch (_) {
      if (uid != null && _currentUid != uid) {
        throw const AccountSecurityApiException('account_changed',
            'اتغيّر الحساب المسجّل دخوله أثناء العملية. حاول مرة أخرى بالحساب الحالي.');
      }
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

  /// A code too short to be real never reaches the server: the
  /// server counts every refusal toward the 15-minute lockout, so
  /// an empty/short submission burned an attempt for nothing.
  String _requireCode(String code) {
    final normalized = qsNormalizeSecurityCode(code);
    if (normalized.length < 6) {
      throw const AccountSecurityApiException(
          'invalid_code', 'اكتب الكود كامل الأول (6 خانات على الأقل).');
    }
    return normalized;
  }

  Future<void> verifyCode(String method, String code,
      {String? challengeId}) async {
    await call('verify_code', {
      'method': method,
      'code': _requireCode(code),
      if (challengeId != null && challengeId.trim().isNotEmpty)
        'challenge_id': challengeId.trim(),
    });
  }

  Future<String> requestEmailCode() async {
    final body = await call('request_email_code');
    final challengeId = _scalarString(body['challenge_id']) ?? '';
    if (challengeId.isEmpty) {
      throw const AccountSecurityApiException(
          'server_error', 'تعذر بدء التحقق بالبريد. حاول مرة أخرى.');
    }
    return challengeId;
  }

  /// Switch the one live channel back to trusted-device approval.
  Future<({String challengeId, int? matchNumber})> requestApproval() async {
    final body = await call('request_approval');
    final challenge = body['challenge'];
    final challengeId =
        challenge is Map ? _scalarString(challenge['id']) ?? '' : '';
    if (challengeId.isEmpty) {
      throw const AccountSecurityApiException(
          'server_error', 'تعذر بدء طلب الموافقة. حاول مرة أخرى.');
    }
    return (
      challengeId: challengeId,
      // Number matching is two digits server-side; anything else is
      // a garbled payload, not a number to show the member.
      matchNumber: challenge is Map
          ? switch (_intOrNull(challenge['match_number'])) {
              final n? when n >= 10 && n <= 99 => n,
              _ => null,
            }
          : null,
    );
  }

  Future<String> pollChallenge(String challengeId) async {
    if (challengeId.trim().isEmpty) {
      // Polling '' every few seconds could never resolve and kept
      // the gate spinning instead of re-registering.
      throw const AccountSecurityApiException(
          'challenge_missing', 'طلب الموافقة انتهى أو مش موجود.');
    }
    final body =
        await call('poll_challenge', {'challenge_id': challengeId.trim()});
    return qsPollChallengeStatus(body['status']);
  }

  Future<List<PendingApprovalInfo>> pendingApprovals() async {
    final body = await call('pending_approvals');
    return qsPendingApprovalsFromPayload(body['approvals']);
  }

  /// Binds this phone's FCM token to its device session so an approval
  /// request can push to it while the app is closed. The server re-checks
  /// that the session is trusted at send time, so binding before this
  /// phone has passed verification grants nothing.
  Future<void> registerPushToken(String token,
      {required String platform}) async {
    if (token.trim().isEmpty) {
      throw const AccountSecurityApiException(
          'push_token_missing', 'تعذر ربط إشعارات الجهاز. حاول مرة أخرى.');
    }
    await call('register_push_token',
        {'token': token.trim(), 'platform': platform});
  }

  Future<void> unregisterPushToken(String token,
      {required String platform}) async {
    // Nothing to remove: a blank token during sign-out must not
    // fail the sign-out path with a server refusal.
    if (token.trim().isEmpty) return;
    await call('unregister_push_token',
        {'token': token.trim(), 'platform': platform});
  }

  Future<void> resolveApproval(String challengeId,
      {int? selectedNumber, bool deny = false}) async {
    if (challengeId.trim().isEmpty) {
      throw const AccountSecurityApiException(
          'challenge_missing', 'طلب الموافقة انتهى أو مش موجود.');
    }
    await call('resolve_approval', {
      'challenge_id': challengeId.trim(),
      // Deny wins outright; a number riding along with it is dropped
      // so the payload can never read as both answers at once.
      if (deny) 'deny': true,
      if (!deny && selectedNumber != null) 'selected_number': selectedNumber,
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
    final deletion = body['deletion'];
    final recoveryLeft = _intOrNull(body['recovery_codes_left']) ?? 0;
    return (
      sessions: qsDeviceSessionsFromPayload(body['sessions']),
      twoFactorEnabled: body['two_factor_enabled'] == true,
      recoveryCodesLeft: recoveryLeft < 0 ? 0 : recoveryLeft,
      deletionDeleteAfter: deletion is Map
          ? DateTime.tryParse(_scalarString(deletion['delete_after']) ?? '')
              ?.toLocal()
          : null,
    );
  }

  Future<bool> revokeSession(String sessionId) async {
    if (sessionId.trim().isEmpty) {
      throw const AccountSecurityApiException(
          'session_missing', 'الجلسة دي مش موجودة.');
    }
    final uid = _currentUid;
    final body = await call('revoke_session', {'session_id': sessionId.trim()});
    final wasCurrent = body['was_current'] == true;
    if (wasCurrent && uid != null && uid.isNotEmpty) {
      // Ending your own session revokes this account's device session
      // server-side; keeping its device id would make the next
      // deliberate sign-in read session_revoked and sign straight back
      // out, so the member had to sign in twice. Rotate that
      // account's id now — other accounts sharing the phone keep
      // theirs, exactly as a remote revocation does when the gate
      // notices it.
      await forgetInstallation(onlyUid: uid);
    }
    return wasCurrent;
  }

  Future<void> revokeOthers() async {
    await call('revoke_others');
  }

  Future<({String secret, String otpauthUrl})> totpEnrollStart() async {
    final body = await call('totp_enroll_start');
    final secret = _scalarString(body['secret'])?.trim() ?? '';
    final otpauthUrl = _scalarString(body['otpauth_url'])?.trim() ?? '';
    if (!qsIsValidTotpEnrollment(secret, otpauthUrl)) {
      // Never show an empty/garbled secret as if enrollment could
      // proceed: the member would save an authenticator entry that
      // can never produce a valid code.
      throw const AccountSecurityApiException('invalid_totp_enrollment',
          'تعذر بدء تفعيل التحقق بخطوتين. حاول مرة أخرى.');
    }
    return (secret: secret, otpauthUrl: otpauthUrl);
  }

  Future<List<String>> _recoveryCodes(
      Map<String, dynamic> body, String failureMessage) async {
    final codes = qsRecoveryCodesFromPayload(body['recovery_codes']);
    if (codes.isEmpty) {
      throw AccountSecurityApiException(
          'invalid_recovery_codes', failureMessage);
    }
    return codes;
  }

  Future<List<String>> totpEnrollConfirm(String code) async {
    final body =
        await call('totp_enroll_confirm', {'code': _requireCode(code)});
    return _recoveryCodes(body,
        'اتفعّل التحقق بخطوتين لكن أكواد الاسترداد ما وصلتش. أعد توليدها من إعدادات الأمان.');
  }

  Future<void> totpDisable(String code) async {
    await call('totp_disable', {'code': _requireCode(code)});
  }

  Future<List<String>> recoveryRegenerate(String code) async {
    final body =
        await call('recovery_regenerate', {'code': _requireCode(code)});
    return _recoveryCodes(
        body, 'تعذر توليد أكواد استرداد جديدة. حاول مرة أخرى.');
  }

  Future<DateTime?> deletionRequest(String confirmEmail, {String? code}) async {
    if (confirmEmail.trim().isEmpty) {
      throw const AccountSecurityApiException(
          'invalid_email', 'اكتب بريدك الإلكتروني للتأكيد الأول.');
    }
    final normalizedCode = code == null ? null : qsNormalizeSecurityCode(code);
    if (normalizedCode != null &&
        normalizedCode.isNotEmpty &&
        normalizedCode.length < 6) {
      // Same lockout protection as verifyCode: a short code sent
      // alongside a mistyped email burned a verification attempt.
      throw const AccountSecurityApiException(
          'invalid_code', 'اكتب الكود كامل الأول (6 خانات على الأقل).');
    }
    final body = await call('deletion_request', {
      'confirm_email': confirmEmail.trim(),
      if (normalizedCode != null && normalizedCode.isNotEmpty)
        'code': normalizedCode,
    });
    // Local like every other deletion date in this client: the raw
    // UTC value showed the wrong calendar day near midnight.
    return DateTime.tryParse(_scalarString(body['delete_after']) ?? '')
        ?.toLocal();
  }

  Future<void> deletionCancel() async {
    await call('deletion_cancel');
  }

  Future<Map<String, dynamic>> backupSnapshot() async {
    final body = await call('backup_snapshot');
    final snapshot = body['snapshot'];
    if (snapshot is Map && snapshot.isNotEmpty) {
      return Map<String, dynamic>.from(snapshot);
    }
    throw const AccountSecurityApiException(
        'invalid_backup', 'تعذر تجهيز النسخة الاحتياطية.');
  }

  Future<Map<String, dynamic>> backupRestore(Map<String, dynamic> snapshot,
      {bool restoreProfile = false}) async {
    if (snapshot.isEmpty) {
      throw const AccountSecurityApiException(
          'invalid_backup', 'النسخة الاحتياطية دي فاضية أو مش صالحة للاسترداد.');
    }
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
    // Capture the account once: reading device id and token in two
    // calls let an account switch between them pair one account's
    // device with the other's token.
    final uid = api._currentUid;
    // Signed out: no handshake at all. The shared device id alone
    // still names this installation to the worker for a request
    // that has no account behind it.
    if (uid == null || uid.isEmpty) return;
    await api._load();
    final deviceId = await api._deviceIdFor(uid);
    // Switched while loading: attaching the captured account's
    // device/token to a request now made for the new account would
    // pair the new session with the old account's credential.
    if (api._currentUid != uid) return;
    final token = api._tokenFor(uid);
    headers.set('x-qs-device-id', deviceId);
    if (token.isNotEmpty) headers.set('x-qs-device-token', token);
  } catch (_) {
    // No handshake on this install yet.
  }
}
