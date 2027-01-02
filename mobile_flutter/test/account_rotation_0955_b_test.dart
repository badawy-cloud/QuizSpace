import 'package:flutter_test/flutter_test.dart';
import 'package:quizspace_mobile/services/account_security_api.dart';
import 'package:quizspace_mobile/services/account_security_service.dart';

void main() {
  group('qsNormalizeSecurityCode', () {
    test('Arabic-Indic and Eastern digits become ASCII', () {
      expect(qsNormalizeSecurityCode('١٢٣٤٥٦'), '123456');
      expect(qsNormalizeSecurityCode('۱۲۳۴۵۶'), '123456');
    });

    test('whitespace anywhere is dropped, letters upper-cased', () {
      expect(qsNormalizeSecurityCode(' 12 34\t56 '), '123456');
      expect(qsNormalizeSecurityCode('ab12-cd34'), 'AB12-CD34');
      expect(qsNormalizeSecurityCode(' ١٢ ٣٤ '), '1234');
    });
  });

  group('gate/session/approval parsers vs malformed payloads', () {
    test('string match number parses; blank challenge id is absent', () {
      final state = SecurityGateState.fromPayload({
        'needs_verification': true,
        'challenge': {'id': '  ', 'match_number': '42'},
      });
      expect(state.matchNumber, 42);
      expect(state.challengeId, isNull);
    });

    test('NaN/Infinity/out-of-range match numbers do not crash or show', () {
      for (final bad in [double.nan, double.infinity, 5, 100, 'x', true]) {
        final state = SecurityGateState.fromPayload({
          'challenge': {'id': 'c1', 'match_number': bad},
        });
        expect(state.matchNumber, isNull, reason: '$bad');
      }
    });

    test('approval options: string numbers in, dupes and junk out', () {
      final approval = PendingApprovalInfo.fromPayload({
        'id': 'a1',
        'options': ['12', 42, 42, double.nan, 7, 100, null, 'x'],
      });
      expect(approval.options, [12, 42]);
    });

    test('sessions: dupes, empty ids, revoked rows, second current', () {
      final now = DateTime(2027, 1, 2, 12);
      final sessions = qsDeviceSessionsFromPayload([
        {'id': 's1', 'current': true, 'last_seen_at': '2027-01-02T10:00:00'},
        {'id': 's1', 'current': true},
        {'id': '', 'current': true},
        {'id': 's2', 'revoked_at': '2027-01-01T00:00:00Z'},
        {
          'id': 's3',
          'current': true,
          'last_seen_at': '2027-01-03T10:00:00', // far future
        },
        'garbage',
      ], now: now);
      expect(sessions.map((s) => s.id), ['s1', 's3']);
      expect(sessions.where((s) => s.current).length, 1);
      expect(sessions.first.current, isTrue);
      expect(sessions.last.lastSeenAt, isNull);
    });

    test('approvals: empty-id and duplicate challenges dropped', () {
      final approvals = qsPendingApprovalsFromPayload([
        {
          'id': 'a1',
          'options': [11, 22]
        },
        {
          'id': 'a1',
          'options': [33]
        },
        {
          'id': ' ',
          'options': [44]
        },
        42,
      ]);
      expect(approvals.map((a) => a.id), ['a1']);
      expect(qsPendingApprovalsFromPayload('nope'), isEmpty);
      expect(qsDeviceSessionsFromPayload(null), isEmpty);
    });

    test('recovery codes deduped case-insensitively', () {
      expect(
        qsRecoveryCodesFromPayload([' AB12-CD34 ', 'ab12-cd34', 'EF56-GH78']),
        ['AB12-CD34', 'EF56-GH78'],
      );
    });
  });

  group('decodeSessionTokens', () {
    test('null/map/number/bool values never become a bogus token', () {
      expect(decodeSessionTokens('{"a":null}'), isEmpty);
      expect(decodeSessionTokens('{"a":{"x":1}}'), isEmpty);
      expect(decodeSessionTokens('{"a":42}'), isEmpty);
      expect(decodeSessionTokens('{"a":true}'), isEmpty);
      expect(decodeSessionTokens('{"a":"  "}'), isEmpty);
      expect(decodeSessionTokens('{"a":" tok "}'), {'a': 'tok'});
    });

    test('encode drops blank entries', () {
      expect(decodeSessionTokens(encodeSessionTokens({'a': 't', 'b': ' '})),
          {'a': 't'});
    });
  });

  group('poll status + ambiguous actions', () {
    test('known statuses pass, case/space normalised', () {
      expect(qsPollChallengeStatus(' Approved '), 'approved');
      expect(qsPollChallengeStatus('pending'), 'pending');
    });

    test('unknown status re-registers via expired, never polls forever', () {
      expect(qsPollChallengeStatus('weird'), 'expired');
      expect(qsPollChallengeStatus(null), 'expired');
      expect(qsPollChallengeStatus(42), 'expired');
    });

    test('mutating actions are ambiguous, read-only are not', () {
      for (final action in [
        'verify_code',
        'totp_enroll_confirm',
        'recovery_regenerate',
        'deletion_request',
        'resolve_approval',
        'revoke_session',
      ]) {
        expect(qsIsAmbiguousSecurityAction(action), isTrue, reason: action);
      }
      for (final action in [
        'sessions',
        'pending_approvals',
        'poll_challenge',
        'register_session',
        'backup_snapshot',
      ]) {
        expect(qsIsAmbiguousSecurityAction(action), isFalse, reason: action);
      }
    });
  });

  group('qsIsValidTotpEnrollment', () {
    const secret = 'JBSWY3DPEHPK3PXP';
    test('matching secret in otpauth url passes', () {
      expect(
        qsIsValidTotpEnrollment(
            secret, 'otpauth://totp/QuizSpace:x?secret=$secret&issuer=Q'),
        isTrue,
      );
    });

    test('mismatched or garbled enrollment refused', () {
      expect(
        qsIsValidTotpEnrollment(
            secret, 'otpauth://totp/QuizSpace:x?secret=AAAAAAAAAAAAAAAA'),
        isFalse,
      );
      expect(
          qsIsValidTotpEnrollment('not base32!', 'otpauth://totp/x'), isFalse);
      expect(qsIsValidTotpEnrollment(secret, 'https://example.com'), isFalse);
      expect(qsIsValidTotpEnrollment('', ''), isFalse);
    });
  });

  group('service helpers', () {
    test('plausible email shapes', () {
      expect(qsIsPlausibleEmail('name@example.com'), isTrue);
      expect(qsIsPlausibleEmail(' first.last+tag@sub.example.co '), isTrue);
      for (final bad in [
        '',
        'a@b',
        '@example.com',
        'a@@example.com',
        'a b@example.com',
        'a@.example.com',
        'a@example.',
        'a@example.c',
        '.a@example.com',
        'a..b@example.com',
        'a@-example.com',
      ]) {
        expect(qsIsPlausibleEmail(bad), isFalse, reason: bad);
      }
    });

    test('provider ids deduped, unknown label never leaks raw id', () {
      expect(qsProviderIdsFrom(['password', ' password ', '', 'google.com']),
          ['password', 'google.com']);
      expect(qsProviderLabel('oidc.custom-provider'), 'طريقة دخول أخرى');
    });

    test('error codes normalised, new codes mapped', () {
      const fallback = 'fallback';
      expect(
        accountSecurityErrorMessage('auth/wrong-password', fallback: fallback),
        contains('كلمة المرور الحالية'),
      );
      expect(
        accountSecurityErrorMessage(' Invalid-Login-Credentials ',
            fallback: fallback),
        contains('كلمة المرور الحالية'),
      );
      expect(
        accountSecurityErrorMessage('user-token-expired', fallback: fallback),
        contains('جلستك انتهت'),
      );
      expect(
          accountSecurityErrorMessage('mystery', fallback: fallback), fallback);
    });
  });
}
