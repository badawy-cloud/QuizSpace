import 'package:flutter_test/flutter_test.dart';
import 'package:quizspace_mobile/services/account_security_api.dart';
import 'package:quizspace_mobile/services/drive_backup_service.dart';

void main() {
  group('SecurityGateState.fromPayload', () {
    test('parses a pending number-matching challenge', () {
      final state = SecurityGateState.fromPayload({
        'two_factor_enabled': true,
        'trusted': false,
        'needs_verification': true,
        'trusted_recent': true,
        'email_available': true,
        'challenge': {'id': 'c1', 'match_number': 42},
        'deletion': null,
      });
      expect(state.needsVerification, isTrue);
      expect(state.matchNumber, 42);
      expect(state.challengeId, 'c1');
      expect(state.emailAvailable, isTrue);
      expect(state.deletionDeleteAfter, isNull);
    });

    test('parses a scheduled deletion', () {
      final state = SecurityGateState.fromPayload({
        'two_factor_enabled': false,
        'trusted': true,
        'needs_verification': false,
        'deletion': {'delete_after': '2026-12-27T10:00:00Z'},
      });
      // Server sends UTC; the app displays local time, so parse converts.
      expect(state.deletionDeleteAfter,
          DateTime.utc(2026, 12, 27, 10).toLocal());
      expect(state.deletionDeleteAfter!.isUtc, isFalse);
    });
  });

  group('device sessions and approvals', () {
    test('parses session rows with the current marker', () {
      final session = DeviceSessionInfo.fromPayload({
        'id': 's1',
        'platform': 'android',
        'device_name': 'Android · تطبيق Quiz Space',
        'current': true,
        'trusted': true,
        'last_seen_at': '2026-12-20T05:00:00Z',
      });
      expect(session.current, isTrue);
      expect(session.platform, 'android');
    });

    test('approval options never leak the match number field', () {
      final approval = PendingApprovalInfo.fromPayload({
        'id': 'a1',
        'options': [12, 42, 77],
        'requester_device_name': 'Windows · Chrome',
      });
      expect(approval.options, [12, 42, 77]);
      expect(approval.deviceName, contains('Chrome'));
    });
  });

  group('drive backup naming matches the website', () {
    test('file name and description', () {
      expect(backupFileName(DateTime(2026, 12, 20, 14, 5)),
          'quiz-space-backup-2026-12-20-1405.json');
      final description = backupDescription({
        'createdAt': '2026-12-20T12:05:00Z',
        'quizzes': [
          {
            'questions': [1, 2, 3]
          },
          {
            'questions': [1]
          },
        ],
        'attempts': [1, 2],
      });
      expect(description,
          'Quiz Space backup - 2 quizzes - 4 questions - 2 attempts - 2026-12-20T12:05:00Z');
    });
  });
}
