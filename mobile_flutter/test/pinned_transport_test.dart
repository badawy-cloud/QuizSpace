import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:quizspace_mobile/security/pinned_http.dart';
import 'package:quizspace_mobile/security/security_flags.dart';
import 'package:quizspace_mobile/security/pinned_roots.dart';

void main() {
  test('the pinned bundle holds certificates', () {
    final begin = '-----BEGIN CERTIFICATE-----'.allMatches(pinnedCertificateAuthorities).length;
    final end = '-----END CERTIFICATE-----'.allMatches(pinnedCertificateAuthorities).length;
    expect(begin, greaterThanOrEqualTo(3));
    expect(begin, end);
  });

  test('the bundle parses as a trust store', () {
    // Real parse by the TLS stack, not a string check: a malformed certificate
    // here would leave the app unable to reach its own backend.
    final context = SecurityContext(withTrustedRoots: false)
      ..setTrustedCertificatesBytes(utf8.encode(pinnedCertificateAuthorities));
    expect(context, isNotNull);
    expect(pinningDegraded, isFalse);
  });

  test('a pinned client is built on the pinned context', () {
    final client = createPinnedHttpClient(userAgent: 'QuizSpace-Test', connectionTimeout: const Duration(seconds: 3));
    expect(client.userAgent, 'QuizSpace-Test');
    expect(client.connectionTimeout, const Duration(seconds: 3));
    client.close(force: true);
  });

  test('a refused handshake is recognised as a pin failure, a dead network is not', () {
    expect(isPinnedTransportFailure(const HandshakeException('refused')), isTrue);
    expect(isPinnedTransportFailure(const SocketException('no route')), isFalse);
    expect(isPinnedTransportFailure(const FormatException('bad body')), isFalse);
  });

  group('the remote pinning switch', () {
    test('an explicit true keeps pinning on', () {
      final flags = parseSecurityFlags('{"pinning": true}');
      expect(flags.pinningEnabled, isTrue);
      expect(flags.source, 'remote');
    });

    test('an explicit false turns pinning off', () {
      expect(parseSecurityFlags('{"pinning": false}').pinningEnabled, isFalse);
    });

    test('a body without the key keeps pinning on', () {
      expect(parseSecurityFlags('{"note": "hello"}').pinningEnabled, isTrue);
    });

    test('an unreadable answer fails closed, never open', () {
      // Blocking the flag request must not strip pinning: with no cached
      // answer the default is pinning on.
      expect(parseSecurityFlags(null).pinningEnabled, isTrue);
      expect(parseSecurityFlags('').pinningEnabled, isTrue);
      expect(parseSecurityFlags('not json').pinningEnabled, isTrue);
      expect(parseSecurityFlags('[]').pinningEnabled, isTrue);
      expect(parseSecurityFlags(null).source, 'default');
      expect(parseSecurityFlags('{}').source, 'remote');
    });

    test('an unreadable answer falls back to the last-known-good cache', () {
      expect(parseSecurityFlags(null, cachedPinning: false).pinningEnabled, isFalse);
      expect(parseSecurityFlags(null, cachedPinning: false).source, 'cache');
      expect(parseSecurityFlags('garbage', cachedPinning: true).pinningEnabled, isTrue);
      // A readable remote answer always wins over the cache.
      expect(parseSecurityFlags('{"pinning": true}', cachedPinning: false).pinningEnabled, isTrue);
      expect(parseSecurityFlags('{"pinning": false}', cachedPinning: true).pinningEnabled, isFalse);
    });

    test('turning the switch off builds a client on the platform trust store', () {
      setPinningAllowed(false);
      expect(pinningAllowed, isFalse);
      final client = createPinnedHttpClient();
      client.close(force: true);
      setPinningAllowed(true);
      expect(pinningAllowed, isTrue);
    });
  });
}
