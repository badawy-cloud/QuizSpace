import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quizspace_mobile/services/account_security_api.dart';
import 'package:quizspace_mobile/services/account_security_service.dart';

class _FakeStorage extends FlutterSecureStorage {
  _FakeStorage(this.values);

  final Map<String, String> values;
  bool failReads = false;

  @override
  Future<String?> read({
    required String key,
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
    WindowsOptions? wOptions,
  }) async {
    if (failReads) throw StateError('keystore unavailable');
    return values[key];
  }

  @override
  Future<void> write({
    required String key,
    required String? value,
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
    WindowsOptions? wOptions,
  }) async {
    if (value == null) {
      values.remove(key);
    } else {
      values[key] = value;
    }
  }

  @override
  Future<void> delete({
    required String key,
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
    WindowsOptions? wOptions,
  }) async {
    values.remove(key);
  }
}

void main() {
  group('legacy token ownership', () {
    test('a trusted answer alone never claims the legacy token', () {
      expect(
        qsLegacyTokenClaimAllowed(
          {'trusted': true, 'needs_verification': false},
          presentedLegacy: true,
        ),
        isFalse,
      );
    });

    test('only an explicit server validation claims it', () {
      expect(
        qsLegacyTokenClaimAllowed({'legacy_token_valid': true},
            presentedLegacy: true),
        isTrue,
      );
      expect(
        qsLegacyTokenClaimAllowed({'legacy_token_valid': true},
            presentedLegacy: false),
        isFalse,
      );
      expect(
        qsLegacyTokenClaimAllowed({'legacy_token_valid': 'true'},
            presentedLegacy: true),
        isFalse,
      );
    });

    test('the legacy token is never the signed-in account token', () async {
      final storage = _FakeStorage({
        'qs_security_device_id': 'android-device',
        'qs_security_session_token': 'legacy-token',
      });
      final api = AccountSecurityApi(
        storage: storage,
        currentUid: () => 'uid-a',
      );
      expect(await api.sessionToken(), isEmpty);
    });
  });

  group('gate failure states', () {
    test('missing client configuration fails closed without a token', () {
      final state = securityGateFailureState(
        code: 'security_config_missing',
        message: 'إعدادات ناقصة',
        hasToken: false,
      );
      expect(state.unverified, isTrue);
      expect(state.notReady, isFalse);
    });

    test('missing configuration keeps a proven installation browsing', () {
      final state = securityGateFailureState(
        code: 'security_config_missing',
        message: 'إعدادات ناقصة',
        hasToken: true,
      );
      expect(state.unverified, isFalse);
      expect(state.trusted, isTrue);
    });

    test('server not switched on still never blocks a fresh install', () {
      final state = securityGateFailureState(
        code: 'security_not_ready',
        message: 'لسه',
        hasToken: false,
      );
      expect(state.unverified, isFalse);
      expect(state.notReady, isTrue);
    });
  });

  group('malformed payloads', () {
    test('gate challenge with a string match number does not throw', () {
      final state = SecurityGateState.fromPayload({
        'two_factor_enabled': true,
        'needs_verification': true,
        'challenge': {'id': 'c1', 'match_number': '42'},
      });
      expect(state.challengeId, 'c1');
      expect(state.matchNumber, isNull);
    });

    test('approval options skip non-numeric entries', () {
      final approval = PendingApprovalInfo.fromPayload({
        'id': 'a1',
        'options': [12, '42', null, -3, 77],
        'requester_device_name': 'Windows',
      });
      expect(approval.options, [12, 77]);
    });

    test('session rows with malformed fields do not throw', () {
      final session = DeviceSessionInfo.fromPayload({
        'id': {'nested': true},
        'platform': ['android'],
        'last_seen_at': 123,
      });
      expect(session.id, isEmpty);
      expect(session.platform, 'web');
      expect(session.lastSeenAt, isNull);
    });

    test('recovery codes keep only non-empty strings', () {
      expect(
        qsRecoveryCodesFromPayload([' code-1 ', '', 42, null, 'code-2']),
        ['code-1', 'code-2'],
      );
      expect(qsRecoveryCodesFromPayload('not-a-list'), isEmpty);
      expect(qsRecoveryCodesFromPayload(null), isEmpty);
    });
  });

  group('call payload protection', () {
    test('extra cannot override action, device or session token', () {
      final payload = qsSecurityCallPayload(
        action: 'sessions',
        deviceId: 'device-1',
        sessionToken: 'token-1',
        extra: {
          'action': 'revoke_others',
          'device_id': 'device-2',
          'session_token': 'token-2',
          'session_id': 's1',
        },
      );
      expect(payload['action'], 'sessions');
      expect(payload['device_id'], 'device-1');
      expect(payload['session_token'], 'token-1');
      expect(payload['session_id'], 's1');
    });
  });

  group('per-account forget', () {
    test('revoking the current account keeps other accounts', () async {
      final storage = _FakeStorage({
        'qs_security_device_id': 'android-shared',
        'qs_security_session_tokens':
            jsonEncode({'uid-a': 'tok-a', 'uid-b': 'tok-b'}),
        'qs_security_session_token': 'legacy-token',
      });
      var uid = 'uid-a';
      final api = AccountSecurityApi(storage: storage, currentUid: () => uid);

      expect(await api.deviceId(), 'android-shared');
      await api.forgetInstallation(onlyUid: 'uid-a');

      // Other account: token and shared device id untouched.
      uid = 'uid-b';
      expect(await api.sessionToken(), 'tok-b');
      expect(await api.deviceId(), 'android-shared');

      // Revoked account: token gone, device id rotated.
      uid = 'uid-a';
      expect(await api.sessionToken(), isEmpty);
      expect(await api.deviceId(), isNot('android-shared'));

      final storedTokens =
          decodeSessionTokens(storage.values['qs_security_session_tokens']);
      expect(storedTokens, {'uid-b': 'tok-b'});
      expect(storage.values.containsKey('qs_security_session_token'), isFalse);
    });
  });

  group('keystore read failure', () {
    test('a failed read never overwrites stored identity or tokens', () async {
      final storedTokens = jsonEncode({'uid-a': 'tok-a', 'uid-b': 'tok-b'});
      final storage = _FakeStorage({
        'qs_security_device_id': 'android-real',
        'qs_security_session_tokens': storedTokens,
      })
        ..failReads = true;
      final api =
          AccountSecurityApi(storage: storage, currentUid: () => 'uid-a');

      // In-memory identity for this run, stored copy untouched.
      final ephemeral = await api.deviceId();
      expect(ephemeral, isNotEmpty);
      expect(storage.values['qs_security_device_id'], 'android-real');
      expect(storage.values['qs_security_session_tokens'], storedTokens);

      // Once the keystore answers again, the stored tokens are read
      // back instead of the empty in-memory map having replaced them.
      storage.failReads = false;
      expect(await api.sessionToken(), 'tok-a');
      expect(storage.values['qs_security_session_tokens'], storedTokens);
    });
  });

  group('service error copy', () {
    test('user-mismatch explains the wrong Google account in Arabic', () {
      final message =
          accountSecurityErrorMessage('user-mismatch', fallback: 'x');
      expect(message, contains('مش هو الحساب'));
    });

    test('requires-recent-login is not password-change specific', () {
      final message =
          accountSecurityErrorMessage('requires-recent-login', fallback: 'x');
      expect(message, contains('حاول مرة أخرى'));
      expect(message, isNot(contains('غيّر كلمة المرور')));
    });
  });
}
