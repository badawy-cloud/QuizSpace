// Parity Pack 1: deep-link parser extension — profile, offer, classroom
// join, tab and legal targets beside the original quiz links, with
// fail-soft unknowns. Stored notification links (`/#/rewards`) parse too.
import 'package:flutter_test/flutter_test.dart';
import 'package:quizspace_mobile/services/deep_link_service.dart';

void main() {
  group('quiz links keep working', () {
    test('hash, query, path and share hosts', () {
      expect(parseDeepLink('https://quiz-space.live/#/quiz/quiz-1'),
          const DeepLinkTarget(DeepLinkKind.quiz, 'quiz-1'));
      expect(
          parseDeepLink(
              'https://quiz-space-share.pages.dev/share/quiz?quiz=quiz-2'),
          const DeepLinkTarget(DeepLinkKind.quiz, 'quiz-2'));
      expect(parseDeepLink('quizspace://quiz/quiz-3'),
          const DeepLinkTarget(DeepLinkKind.quiz, 'quiz-3'));
      expect(quizIdFromLink('https://quiz-space.live/#/quiz/quiz-1'), 'quiz-1');
    });
  });

  group('new targets', () {
    test('profile, bare and by id', () {
      expect(parseDeepLink('https://quiz-space.live/#/profile/member-9'),
          const DeepLinkTarget(DeepLinkKind.profile, 'member-9'));
      expect(parseDeepLink('/#/profile'),
          const DeepLinkTarget(DeepLinkKind.profile, ''));
      expect(parseDeepLink('https://quiz-space.live/profile/member-9'),
          const DeepLinkTarget(DeepLinkKind.profile, 'member-9'));
    });

    test('offer slug and offers list', () {
      expect(parseDeepLink('https://quiz-space.live/#/offer/winter-sale'),
          const DeepLinkTarget(DeepLinkKind.offer, 'winter-sale'));
      expect(parseDeepLink('/#/offer/winter-sale'),
          const DeepLinkTarget(DeepLinkKind.offer, 'winter-sale'));
      expect(parseDeepLink('/#/dashboard/offers'),
          const DeepLinkTarget(DeepLinkKind.tab, 'offers'));
      expect(parseDeepLink('/#/offers'),
          const DeepLinkTarget(DeepLinkKind.offer, ''));
    });

    test('classroom join code', () {
      expect(parseDeepLink('https://quiz-space.live/#/join/ABC123'),
          const DeepLinkTarget(DeepLinkKind.classroomJoin, 'ABC123'));
      expect(parseDeepLink('/#/join/XYZ-9'),
          const DeepLinkTarget(DeepLinkKind.classroomJoin, 'XYZ-9'));
    });

    test('dashboard tabs, query tab and aliases', () {
      expect(parseDeepLink('https://quiz-space.live/#/dashboard/explore'),
          const DeepLinkTarget(DeepLinkKind.tab, 'explore'));
      expect(parseDeepLink('https://quiz-space.live/?tab=bookmarks'),
          const DeepLinkTarget(DeepLinkKind.tab, 'bookmarks'));
      expect(parseDeepLink('/#/rewards'),
          const DeepLinkTarget(DeepLinkKind.tab, 'rewards'));
      expect(parseDeepLink('/#/dashboard/notifications'),
          const DeepLinkTarget(DeepLinkKind.tab, 'notifications'));
      expect(parseDeepLink('/#/saved'),
          const DeepLinkTarget(DeepLinkKind.tab, 'bookmarks'));
      expect(parseDeepLink('/#/admin'),
          const DeepLinkTarget(DeepLinkKind.tab, 'admin'));
    });

    test('legal pages', () {
      expect(parseDeepLink('https://quiz-space.live/#/legal/privacy'),
          const DeepLinkTarget(DeepLinkKind.legal, 'privacy'));
      expect(parseDeepLink('/#/legal/acceptable-use'),
          const DeepLinkTarget(DeepLinkKind.legal, 'acceptable-use'));
    });
  });

  group('fail-soft unknowns', () {
    test('foreign hosts, bad schemes and unknown routes parse to null', () {
      expect(parseDeepLink('https://example.com/#/quiz/quiz-1'), isNull);
      expect(parseDeepLink('https://example.com/#/profile/member-9'), isNull);
      expect(parseDeepLink('http://quiz-space.live/#/quiz/quiz-1'), isNull);
      expect(parseDeepLink('https://quiz-space.live/#/nope/whatever'), isNull);
      expect(parseDeepLink('/#/dashboard/nope'), isNull);
      expect(parseDeepLink('/#/legal/refund'), isNull);
      expect(parseDeepLink(''), isNull);
      expect(parseDeepLink('not a link'), isNull);
      expect(parseDeepLink('https://quiz-space.live/#/quiz/'), isNull);
      expect(parseDeepLink('/#/join/'), isNull);
    });

    test('ids with unsafe characters are refused', () {
      expect(parseDeepLink('/#/quiz/abc%20def'), isNull);
      expect(parseDeepLink('/#/profile/<script>'), isNull);
    });
  });
}
