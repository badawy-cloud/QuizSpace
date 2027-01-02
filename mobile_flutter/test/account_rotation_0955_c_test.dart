// Account-rotation fixes (09:55 audit, notifications/push slice):
// empty-string payload fields must not hide their fallbacks (owner
// check included), epoch expiries, duplicate-id pages, and the
// load-more offset after a page of pure repeats.
import 'package:flutter_test/flutter_test.dart';
import 'package:quizspace_mobile/models/inbox_models.dart';
import 'package:quizspace_mobile/screens/notifications_screen.dart';
import 'package:quizspace_mobile/services/push_service.dart';

AppNotification _note(String id, {bool isRead = false}) => AppNotification(
      id: id,
      title: 'إشعار $id',
      isRead: isRead,
      createdAt: DateTime(2027, 1, 1, 12),
    );

void main() {
  group('pushDataFirstNonEmpty', () {
    test('skips empty and blank values, trims the winner', () {
      expect(
        pushDataFirstNonEmpty(
            {'uid': '', 'user_id': '  ', 'owner_uid': ' u9 '},
            const ['uid', 'user_id', 'owner_uid']),
        'u9',
      );
      expect(pushDataFirstNonEmpty({}, const ['uid']), '');
      expect(pushDataFirstNonEmpty({'uid': 42}, const ['uid']), '42');
    });
  });

  group('pushPayloadForOtherAccount with blank first keys', () {
    test('an empty uid does not hide a foreign user_id', () {
      expect(
        pushPayloadForOtherAccount({'uid': '', 'user_id': 'old'}, 'new'),
        isTrue,
      );
      expect(
        pushPayloadForOtherAccount({'uid': ' ', 'owner_uid': 'same'}, 'same'),
        isFalse,
      );
      expect(pushPayloadForOtherAccount({'uid': '', 'user_id': ''}, 'new'),
          isFalse);
    });
  });

  group('pushLinkFromData / approval routing', () {
    test('an empty link does not hide url', () {
      expect(pushLinkFromData({'link': '', 'url': '/#/rewards'}), '/#/rewards');
      expect(pushLinkFromData({'link': '  '}), '');
    });

    test('approval id is read past a blank type and blank link', () {
      expect(
        approvalChallengeIdFromPushData({
          'type': '',
          'category': 'security_approval',
          'challenge_id': 'abc123',
        }),
        'abc123',
      );
      expect(
        approvalChallengeIdFromPushData({
          'link': '',
          'url': 'quizspace://security-approval/xyz9',
        }),
        'xyz9',
      );
    });

    test('a quiz challenge_id without the approval type is not approval', () {
      expect(
        approvalChallengeIdFromPushData(
            {'type': 'quiz_challenge', 'challenge_id': 'abc123'}),
        isNull,
      );
    });
  });

  group('pushTrayTag with blank first key', () {
    test('an empty notification_id falls through to id', () {
      expect(pushTrayTag({'notification_id': '', 'id': 'n8'}),
          'quizspace-notification-n8');
      expect(pushTrayTag({'notification_id': ' ', 'id': ''}, messageId: 'm1'),
          'quizspace-push-m1');
    });
  });

  group('pushExpiryFromData / pushDataExpired', () {
    final now = DateTime.utc(2027, 1, 2, 12);

    test('ISO timestamps still parse', () {
      expect(
        pushDataExpired({'expires_at': '2027-01-02T11:00:00Z'}, now: now),
        isTrue,
      );
      expect(
        pushDataExpired({'expires_at': '2027-01-02T13:00:00Z'}, now: now),
        isFalse,
      );
    });

    test('epoch seconds and milliseconds are expiries, not "no expiry"', () {
      final pastSeconds =
          now.subtract(const Duration(hours: 1)).millisecondsSinceEpoch ~/ 1000;
      final futureMillis =
          now.add(const Duration(hours: 1)).millisecondsSinceEpoch;
      expect(pushDataExpired({'expires_at': '$pastSeconds'}, now: now),
          isTrue);
      expect(pushDataExpired({'expires_at': '$futureMillis'}, now: now),
          isFalse);
      expect(pushExpiryFromData({'expires_at': '$futureMillis'}),
          DateTime.fromMillisecondsSinceEpoch(futureMillis, isUtc: true));
    });

    test('blank or garbage expiry means no expiry stated', () {
      expect(pushDataExpired({'expires_at': ''}, now: now), isFalse);
      expect(pushDataExpired({'expires_at': 'soon'}, now: now), isFalse);
      expect(pushExpiryFromData({}), isNull);
    });
  });

  group('dedupeNotificationsById', () {
    test('keeps the first copy of each id, order intact', () {
      final items = [
        _note('a'),
        _note('b', isRead: true),
        _note('a', isRead: true),
        _note('c'),
        _note('b'),
      ];
      final deduped = dedupeNotificationsById(items);
      expect(deduped.map((row) => row.id), ['a', 'b', 'c']);
      expect(deduped.first.isRead, isFalse);
      expect(dedupeNotificationsById(const []), isEmpty);
    });
  });

  group('fetchedCountAfterPage', () {
    test('fresh rows advance the offset, repeats do not', () {
      expect(
        fetchedCountAfterPage(fetchedCount: 50, freshCount: 49, rawCount: 50),
        99,
      );
    });

    test('a page of pure repeats still advances past itself', () {
      // Otherwise load-more re-requests the identical page forever.
      expect(
        fetchedCountAfterPage(fetchedCount: 50, freshCount: 0, rawCount: 50),
        100,
      );
      expect(
        fetchedCountAfterPage(fetchedCount: 50, freshCount: 0, rawCount: 0),
        50,
      );
    });
  });
}
