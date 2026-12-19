import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:shared_preferences/shared_preferences.dart';

/// The switch that can turn transport pinning off without shipping a build.
///
/// A pinned app that meets a certificate it does not trust refuses to connect.
/// If a host ever moves to another authority, that refusal would take the app
/// down for everyone until a new APK reached them. This flag is read at launch
/// so that can be undone by editing one file in the repository.
///
/// It is deliberately read with a plain client: a check that depends on pinning
/// could never report that pinning should be off.
///
/// Blocking this one request must not be enough to turn pinning off: the
/// last answer the server actually gave is cached on the device, and an
/// unreadable flag falls back to that cache — or, on a device that has never
/// read one, to pinning ON. The switch can still rescue a bricked app (the
/// remote answer is honoured and cached the moment it can be read), but a
/// network attacker who merely blocks the flag changes nothing.
const String securityFlagsUrl =
    'https://raw.githubusercontent.com/badawy-cloud/QuizSpace/main/mobile_flutter/config/security.json';

class SecurityFlags {
  const SecurityFlags({required this.pinningEnabled, required this.source});

  final bool pinningEnabled;

  /// Where the answer came from: `remote`, `cache` (the last remote answer
  /// this device read), or `default` (never read one: pinning on).
  final String source;

  /// What the app does when it cannot read the flag and has no cached
  /// answer: it pins. Failing closed here cannot brick a fresh install —
  /// the pinned bundle is the one the build shipped with — while failing
  /// open let anyone who could block one request strip the pinning.
  static const SecurityFlags failClosed =
      SecurityFlags(pinningEnabled: true, source: 'default');
}

/// The whole rule, free of I/O, so it can be tested.
///
/// A readable JSON object is the remote answer (a missing `pinning` key is
/// not a reason to stop pinning). Anything unreadable falls back to
/// [cachedPinning] — the last remote answer this device read — and with no
/// cache, to pinning on. Never to pinning off on its own.
SecurityFlags parseSecurityFlags(String? body, {bool? cachedPinning}) {
  SecurityFlags fallback() => cachedPinning == null
      ? SecurityFlags.failClosed
      : SecurityFlags(pinningEnabled: cachedPinning, source: 'cache');
  if (body == null) return fallback();
  try {
    final decoded = jsonDecode(body);
    if (decoded is! Map) return fallback();
    return SecurityFlags(pinningEnabled: decoded['pinning'] != false, source: 'remote');
  } catch (_) {
    return fallback();
  }
}

const String _cachedPinningKey = 'qs_security_flags_pinning_v1';

Future<bool?> _readCachedPinning() async {
  try {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getBool(_cachedPinningKey);
  } catch (_) {
    return null;
  }
}

Future<void> _cachePinning(bool enabled) async {
  try {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_cachedPinningKey, enabled);
  } catch (_) {
    // A cache that cannot be written costs the fallback, not the launch.
  }
}

/// Reads the remote switch at launch. Never throws. A remote answer is
/// cached as the last-known-good; an unreadable one falls back to the cache,
/// then to pinning on.
Future<SecurityFlags> loadSecurityFlags({HttpClient? client}) async {
  final cached = await _readCachedPinning();
  final ownsClient = client == null;
  final httpClient = client ?? HttpClient();
  if (ownsClient) httpClient.connectionTimeout = const Duration(seconds: 4);
  try {
    final request = await httpClient.getUrl(Uri.parse(securityFlagsUrl)).timeout(const Duration(seconds: 4));
    request.headers.set(HttpHeaders.cacheControlHeader, 'no-cache');
    final response = await request.close().timeout(const Duration(seconds: 6));
    if (response.statusCode != HttpStatus.ok) {
      await response.drain<void>();
      return parseSecurityFlags(null, cachedPinning: cached);
    }
    final body = await response.transform(utf8.decoder).join().timeout(const Duration(seconds: 4));
    final flags = parseSecurityFlags(body, cachedPinning: cached);
    if (flags.source == 'remote') await _cachePinning(flags.pinningEnabled);
    return flags;
  } catch (_) {
    return parseSecurityFlags(null, cachedPinning: cached);
  } finally {
    if (ownsClient) httpClient.close(force: true);
  }
}
