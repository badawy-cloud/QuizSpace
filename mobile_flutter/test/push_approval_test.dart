import 'package:flutter_test/flutter_test.dart';
import 'package:quizspace_mobile/services/deep_link_service.dart';
import 'package:quizspace_mobile/services/push_service.dart';

void main() {
  const challengeId = '123e4567-e89b-12d3-a456-426614174000';

  group('security approval deep link', () {
    test('parses the custom-scheme link the server sends', () {
      expect(
        securityApprovalChallengeIdFromLink(
            'quizspace://security-approval/$challengeId'),
        challengeId,
      );
      expect(securityApprovalLink(challengeId),
          'quizspace://security-approval/$challengeId');
    });

    test('parses hash routes on trusted hosts and stored routes', () {
      expect(
        securityApprovalChallengeIdFromLink(
            'https://www.quiz-space.live/#/security-approval/$challengeId'),
        challengeId,
      );
      expect(
        securityApprovalChallengeIdFromLink(
            '/#/security-approval/$challengeId'),
        challengeId,
      );
    });

    test('rejects foreign hosts and non-approval links', () {
      expect(
        securityApprovalChallengeIdFromLink(
            'https://example.com/#/security-approval/$challengeId'),
        isNull,
      );
      expect(securityApprovalChallengeIdFromLink('quizspace://quiz/abc'),
          isNull);
      expect(securityApprovalChallengeIdFromLink(''), isNull);
      expect(
        securityApprovalChallengeIdFromLink(
            'quizspace://security-approval/not a valid id!'),
        isNull,
      );
    });

    test('the shell router still treats it as a no-op destination', () {
      // No DeepLinkKind for approvals: the security gate owns the tap.
      expect(parseDeepLink('quizspace://security-approval/$challengeId'),
          isNull);
    });
  });

  group('approval push data', () {
    test('reads type + challenge_id', () {
      expect(
        approvalChallengeIdFromPushData({
          'type': 'security_approval',
          'challenge_id': challengeId,
          'link': 'quizspace://security-approval/$challengeId',
        }),
        challengeId,
      );
    });

    test('falls back to the deep link', () {
      expect(
        approvalChallengeIdFromPushData({
          'category': 'security',
          'link': 'quizspace://security-approval/$challengeId',
        }),
        challengeId,
      );
    });

    test('ignores general pushes and malformed ids', () {
      expect(
        approvalChallengeIdFromPushData(
            {'category': 'reward', 'link': '/#/rewards'}),
        isNull,
      );
      expect(
        approvalChallengeIdFromPushData(
            {'type': 'security_approval', 'challenge_id': 'bad id!'}),
        isNull,
      );
    });

    test('expiry is read from the payload', () {
      final now = DateTime.utc(2026, 12, 31, 12);
      expect(
        pushDataExpired(
            {'expires_at': '2026-12-31T12:05:00.000Z'}, now: now),
        isFalse,
      );
      expect(
        pushDataExpired(
            {'expires_at': '2026-12-31T11:59:00.000Z'}, now: now),
        isTrue,
      );
      expect(pushDataExpired({}, now: now), isFalse);
    });
  });
}
