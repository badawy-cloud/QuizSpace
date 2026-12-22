import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:http/io_client.dart';

import 'pinned_roots.dart';

/// HTTPS clients that trust only the certificate authorities in
/// `pinned_roots.dart`.
///
/// Every request the app makes to Quiz Space goes through one of these, so a
/// certificate signed by any other CA is refused even when Android would accept
/// it: a proxy CA installed on the phone (Charles, mitmproxy, Burp, a corporate
/// or school interception profile) cannot read or rewrite API traffic.
///
/// The trust anchors cover the hosts the app talks to today:
///
///   * Google Trust Services R1/R4 - quiz-space.live (Cloudflare) and
///     *.supabase.co
///   * ISRG Root X1 - objects.githubusercontent.com (APK downloads)
///   * Sectigo Public Server Authentication Root E46 - api.github.com
///
/// Rotation: see docs/SECURITY.md. A stale bundle makes the app refuse to
/// connect, so the release that changes a CA must ship before the CA changes.

/// Shown when the pinned handshake fails. Not a crash: the app says what
/// happened and offers the official download page.
const String pinnedTransportMessage =
    'الاتصال الآمن بالخادم اتوقف. النسخة اللي معاك مش متطابقة مع شهادة الخادم الحالية. حدّث التطبيق من صفحة الإصدارات الرسمية وجرّب تاني.';

/// Set when the bundle could not be loaded, which would leave the app on the
/// platform trust store. Kept for diagnostics and tests; never logged in release.
bool _pinningDegraded = false;

bool get pinningDegraded => _pinningDegraded;

/// Whether pinning is enforced this run. Set once at launch from the remote
/// switch in lib/security/security_flags.dart, which fails closed: an
/// unreadable flag falls back to the last cached answer, then to pinning on.
bool _pinningAllowed = true;

bool get pinningAllowed => _pinningAllowed;

void setPinningAllowed(bool value) => _pinningAllowed = value;

SecurityContext? _context;

/// The trust store built from [pinnedCertificateAuthorities].
///
/// Built once. If the bundle cannot be read (a corrupted build), this falls
/// back to the platform trust store instead of leaving the app unable to
/// connect at all; [pinningDegraded] records that so it is not silent to code
/// that asks.
SecurityContext pinnedSecurityContext() {
  final existing = _context;
  if (existing != null) return existing;
  try {
    final context = SecurityContext(withTrustedRoots: false)
      ..setTrustedCertificatesBytes(utf8.encode(pinnedCertificateAuthorities));
    _pinningDegraded = false;
    return _context = context;
  } catch (_) {
    _pinningDegraded = true;
    return _context = SecurityContext(withTrustedRoots: true);
  }
}

/// A `dart:io` client that only accepts the pinned authorities, unless the
/// remote switch has turned pinning off for this run.
HttpClient createPinnedHttpClient({String? userAgent, Duration? connectionTimeout}) {
  final client = HttpClient(context: _pinningAllowed ? pinnedSecurityContext() : null);
  if (connectionTimeout != null) client.connectionTimeout = connectionTimeout;
  if (userAgent != null) client.userAgent = userAgent;
  return client;
}

/// The same pinning for libraries that take a `package:http` client, such as
/// the Supabase SDK.
http.Client createPinnedHttpPackageClient() => SwitchingHttpClient();

/// Test-only observation point: every request that leaves through a pinned
/// `package:http` client is reported here, method and URL, before it is sent.
///
/// The emulator drives use it to prove that a tap reached the server instead of
/// reading the screen and guessing: a card can draw a cached list or a constant
/// and look identical either way, and only the request says the backend
/// answered. Nothing in the app writes this, so it is null in every build a
/// member installs, and it never changes what is sent - the request goes out
/// whether the observer is set, throws, or is null.
void Function(String method, Uri url)? pinnedRequestObserver;

/// A client that decides pinned or plain per request, so the remote switch can
/// land after the first frame without the app having to wait for it. The SDK
/// takes its client once, at initialize time; without this it would keep
/// whatever decision was current in that instant.
class SwitchingHttpClient extends http.BaseClient {
  IOClient? _pinned;
  IOClient? _plain;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) {
    final observer = pinnedRequestObserver;
    if (observer != null) {
      try {
        observer(request.method, request.url);
      } catch (_) {
        // An observer that throws is a broken drive, never a broken request.
      }
    }
    if (pinningAllowed) {
      _pinned ??= IOClient(createPinnedHttpClient());
      return _pinned!.send(request);
    }
    _plain ??= IOClient(HttpClient());
    return _plain!.send(request);
  }

  @override
  void close() {
    _pinned?.close();
    _plain?.close();
  }
}

/// True when [error] is a refused handshake rather than a network failure, so
/// callers can say the connection was blocked instead of "no internet".
bool isPinnedTransportFailure(Object error) => error is HandshakeException || error is TlsException;
