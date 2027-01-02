import 'package:flutter_test/flutter_test.dart';
import 'package:quizspace_mobile/services/account_security_api.dart';
import 'package:quizspace_mobile/services/account_security_service.dart';
import 'package:quizspace_mobile/services/push_service.dart';

void main() {
  group('qsNormalizeSecurityCode invisible/fullwidth passengers', () {
    test('BOM, zero-width and bidi marks are dropped', () {
      expect(qsNormalizeSecurityCode('\uFEFF12\u200B34\u200F56'), '123456');
      expect(qsNormalizeSecurityCode('\u2060ab\u200D12'), 'AB12');
    });

    test('fullwidth digits become ASCII', () {
      expect(qsNormalizeSecurityCode('１２３４５６'), '123456');
    });
  });

  group('qsSecurityEndpointAllowed', () {
    test('https anywhere, http only on loopback', () {
      expect(
          qsSecurityEndpointAllowed(
              Uri.parse('https://example.supabase.co/functions/v1/x')),
          isTrue);
      expect(qsSecurityEndpointAllowed(Uri.parse('http://localhost:54321/x')),
          isTrue);
      expect(qsSecurityEndpointAllowed(Uri.parse('http://127.0.0.1:54321/x')),
          isTrue);
      expect(
          qsSecurityEndpointAllowed(
              Uri.parse('http://example.supabase.co/x')),
          isFalse);
      expect(qsSecurityEndpointAllowed(Uri.parse('ftp://example.com/x')),
          isFalse);
      expect(qsSecurityEndpointAllowed(null), isFalse);
    });
  });

  group('session rows', () {
    test('boolean revoked_at drops the row', () {
      final sessions = qsDeviceSessionsFromPayload([
        {'id': 's1', 'revoked_at': true},
        {'id': 's2', 'revoked_at': false},
        {'id': 's3'},
      ]);
      expect(sessions.map((s) => s.id), ['s2', 's3']);
    });
  });

  group('local guards never reach the server', () {
    final api = AccountSecurityApi(
      supabaseUrl: 'https://offline.invalid',
      supabaseAnonKey: 'offline',
    );

    test('empty poll challenge is refused locally', () async {
      await expectLater(
        api.pollChallenge('  '),
        throwsA(isA<AccountSecurityApiException>()
            .having((e) => e.code, 'code', 'challenge_missing')),
      );
    });

    test('blank push token: register refused, unregister is a no-op',
        () async {
      await expectLater(
        api.registerPushToken(' ', platform: 'android'),
        throwsA(isA<AccountSecurityApiException>()
            .having((e) => e.code, 'code', 'push_token_missing')),
      );
      await api.unregisterPushToken('', platform: 'android');
    });

    test('deletion needs an email and a full-length code', () async {
      await expectLater(
        api.deletionRequest('  ', code: '123456'),
        throwsA(isA<AccountSecurityApiException>()
            .having((e) => e.code, 'code', 'invalid_email')),
      );
      await expectLater(
        api.deletionRequest('a@example.com', code: '123'),
        throwsA(isA<AccountSecurityApiException>()
            .having((e) => e.code, 'code', 'invalid_code')),
      );
    });

    test('empty backup snapshot is refused locally', () async {
      await expectLater(
        api.backupRestore(const {}),
        throwsA(isA<AccountSecurityApiException>()
            .having((e) => e.code, 'code', 'invalid_backup')),
      );
    });

    test('uninitialised Firebase reads as unauthorized, not a raw throw',
        () async {
      await expectLater(
        api.call('sessions'),
        throwsA(isA<AccountSecurityApiException>()
            .having((e) => e.code, 'code', 'unauthorized')),
      );
    });
  });

  group('qsIsPlausibleEmail length limits', () {
    test('over-long local part, label and address are implausible', () {
      expect(qsIsPlausibleEmail('${'a' * 65}@example.com'), isFalse);
      expect(qsIsPlausibleEmail('a@${'b' * 64}.com'), isFalse);
      expect(
          qsIsPlausibleEmail(
              '${'a' * 64}@${'b' * 63}.${'c' * 63}.${'d' * 63}.com'),
          isFalse);
      expect(qsIsPlausibleEmail('name@example.com'), isTrue);
    });
  });

  group('push payload scalars', () {
    test('map/list/bool values are absent, numbers count', () {
      expect(
          pushDataFirstNonEmpty(
              {'uid': true, 'user_id': 'u2'}, const ['uid', 'user_id']),
          'u2');
      expect(
          pushDataFirstNonEmpty(
              {'link': {'x': 1}, 'url': 'https://example.com'},
              const ['link', 'url']),
          'https://example.com');
      expect(pushDataFirstNonEmpty({'id': 42}, const ['id']), '42');
      expect(
          pushDataFirstNonEmpty({'id': double.nan}, const ['id']), isEmpty);
    });

    test('a bool owner does not judge the push another account\'s', () {
      expect(pushPayloadForOtherAccount({'uid': true}, 'me'), isFalse);
      expect(pushPayloadForOtherAccount({'uid': 'other'}, 'me'), isTrue);
    });
  });

  group('pushExpiryFromData epoch shapes', () {
    test('microsecond and nanosecond epochs truncate to milliseconds', () {
      final expected =
          DateTime.fromMillisecondsSinceEpoch(1735689600000, isUtc: true);
      expect(pushExpiryFromData({'expires_at': '1735689600000000'}), expected);
      expect(
          pushExpiryFromData({'expires_at': '1735689600000000000'}), expected);
    });

    test('fractional epoch seconds parse', () {
      expect(
        pushExpiryFromData({'expires_at': '1735689600.5'}),
        DateTime.fromMillisecondsSinceEpoch(1735689600500, isUtc: true),
      );
    });

    test('seconds and milliseconds still parse; junk is absent', () {
      final expected =
          DateTime.fromMillisecondsSinceEpoch(1735689600000, isUtc: true);
      expect(pushExpiryFromData({'expires_at': '1735689600'}), expected);
      expect(pushExpiryFromData({'expires_at': '1735689600000'}), expected);
      expect(pushExpiryFromData({'expires_at': true}), isNull);
      expect(pushExpiryFromData(const {}), isNull);
    });
  });

  group('pushForegroundChannelId', () {
    test('approval always lands on the security channel', () {
      expect(
          pushForegroundChannelId(
              approvalId: 'c1', payloadChannelId: pushChannelId),
          securityPushChannelId);
      expect(
          pushForegroundChannelId(approvalId: null, payloadChannelId: 'x'),
          'x');
      expect(pushForegroundChannelId(approvalId: null, payloadChannelId: ' '),
          pushChannelId);
      expect(pushForegroundChannelId(approvalId: null, payloadChannelId: null),
          pushChannelId);
    });
  });
}
