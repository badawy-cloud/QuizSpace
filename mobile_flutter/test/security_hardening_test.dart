// The H1/M1/M2/M3/M5 hardening rules, each as the pure decision it is:
// update URLs and APK identity, photo hosts, payment links, and the
// uid-scoped device caches sign-out clears.
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:quizspace_mobile/data/photo_cache.dart';
import 'package:quizspace_mobile/models/billing_models.dart';
import 'package:quizspace_mobile/security/update_url_policy.dart';
import 'package:quizspace_mobile/services/creator_draft_store.dart';
import 'package:quizspace_mobile/services/native_release_policy.dart';
import 'package:quizspace_mobile/services/onboarding_store.dart';
import 'package:quizspace_mobile/services/profile_store.dart';

void main() {
  group('H1 update URL allowlist', () {
    const apk =
        'https://github.com/badawy-cloud/QuizSpace/releases/download/flutter-v3.4.0/quizspace-flutter.apk';
    const sum = '$apk.sha256';

    test('accepts this repo\'s release assets and the redirect host', () {
      expect(isTrustedUpdateUrl(apk), isTrue);
      expect(isTrustedUpdateUrl(sum), isTrue);
      expect(
          isTrustedUpdateUrl(
              'https://objects.githubusercontent.com/github-production-release-asset/1/abc?sig=x'),
          isTrue);
    });

    test('refuses http, other repos, lookalikes, credentials, odd ports', () {
      expect(isTrustedUpdateUrl(apk.replaceFirst('https', 'http')), isFalse);
      expect(
          isTrustedUpdateUrl(
              'https://github.com/attacker/quiz-space/releases/download/v1/a.apk'),
          isFalse);
      expect(isTrustedUpdateUrl('https://github.com.evil.example/badawy-cloud/QuizSpace/releases/a.apk'),
          isFalse);
      expect(isTrustedUpdateUrl('https://evil.example/a.apk'), isFalse);
      expect(
          isTrustedUpdateUrl(
              'https://user@github.com/badawy-cloud/QuizSpace/releases/download/v1/a.apk'),
          isFalse);
      expect(
          isTrustedUpdateUrl(
              'https://github.com:8443/badawy-cloud/QuizSpace/releases/download/v1/a.apk'),
          isFalse);
      expect(isTrustedUpdateUrl('https://raw.githubusercontent.com/badawy-cloud/QuizSpace/main/a.apk'),
          isFalse);
    });

    test('the redirect host is trusted only on release-asset paths', () {
      expect(
          isTrustedUpdateUrl(
              'https://objects.githubusercontent.com/github-production-release-asset/42/9f2c1a.apk?sig=x'),
          isTrue);
      expect(
          isTrustedUpdateUrl(
              'https://objects.githubusercontent.com/some-other-content/a.apk'),
          isFalse);
      expect(isTrustedUpdateUrl('https://objects.githubusercontent.com/'),
          isFalse);
    });

    test('scheme, host and owner/repository case do not trap a stored URL',
        () {
      expect(
          isTrustedUpdateUrl(
              'HTTPS://GITHUB.COM/Badawy-Cloud/QuizSpace/releases/download/flutter-v3.4.0/quizspace-flutter.apk'),
          isTrue);
      expect(
          isTrustedUpdateUrl('https://QUIZ-SPACE.LIVE/releases/a.apk',
              extraHosts: {'Quiz-Space.Live'}),
          isTrue);
    });

    test('a manual-hosting build define can add a host, https only', () {
      expect(
          isTrustedUpdateUrl('https://quiz-space.live/releases/a.apk',
              extraHosts: {'quiz-space.live'}),
          isTrue);
      expect(
          isTrustedUpdateUrl('http://quiz-space.live/releases/a.apk',
              extraHosts: {'quiz-space.live'}),
          isFalse);
    });

    test('a release row with an untrusted checksum URL is refused whole', () {
      expect(
        () => NativeReleaseRow.fromJson({
          'run': 9,
          'apk_url': apk,
          'checksum_url': 'https://evil.example/a.apk.sha256',
        }),
        throwsFormatException,
      );
      expect(
        () => NativeReleaseRow.fromJson({
          'run': 9,
          'apk_url': 'https://evil.example/a.apk',
          'checksum_url': sum,
        }),
        throwsFormatException,
      );
    });
  });

  group('H1 downloaded APK identity', () {
    const pinned = 'aa11';
    bool verdict({
      String? pkg = 'com.quizspace.badawy',
      List<String> archive = const [pinned],
      List<String> installed = const [pinned],
      int? code = 3001009,
      int expected = 3001009,
      int installedCode = 3001000,
      String? archiveName,
      String? expectedName,
    }) =>
        apkIdentityAcceptable(
          archivePackage: pkg,
          archiveSignerSha256: archive,
          installedSignerSha256: installed,
          expectedPackage: 'com.quizspace.badawy',
          pinnedSignerSha256: pinned,
          archiveVersionCode: code,
          expectedVersionCode: expected,
          installedVersionCode: installedCode,
          archiveVersionName: archiveName,
          expectedVersionName: expectedName,
        );

    test('our package, our signer, the claimed version: install', () {
      expect(verdict(), isTrue);
    });

    test('a re-signed line updates itself (installed signer trusted)', () {
      expect(verdict(archive: const ['bb22'], installed: const ['bb22']), isTrue);
    });

    test('wrong package, foreign signer, no signer, wrong version: refuse', () {
      expect(verdict(pkg: 'com.evil.app'), isFalse);
      expect(verdict(archive: const ['cc33']), isFalse);
      expect(verdict(archive: const []), isFalse);
      expect(verdict(pkg: null), isFalse);
      expect(verdict(code: 3001010), isFalse);
    });

    test('an unreadable archive versionCode is refused, never skipped', () {
      expect(verdict(code: null), isFalse);
      expect(verdict(code: 0), isFalse);
    });

    test('unknown expected code: newer than the install, name must match',
        () {
      // A fallback release that never stated its code: no invented number
      // to exact-match, so a newer archive from our signer installs and
      // anything at or below the install does not.
      expect(verdict(expected: 0, code: 3001010), isTrue);
      expect(verdict(expected: 0, code: 3001000), isFalse);
      expect(verdict(expected: 0, code: 3000999), isFalse);
      expect(
          verdict(
              expected: 0,
              code: 3001010,
              archiveName: '3.4.1',
              expectedName: '3.4.1'),
          isTrue);
      expect(
          verdict(
              expected: 0,
              code: 3001010,
              archiveName: '3.4.2',
              expectedName: '3.4.1'),
          isFalse);
    });
  });

  group('M2 photo hosts', () {
    test('https on the site, Supabase, and Google avatar hosts only', () {
      expect(isAllowedPhotoUrl('https://quiz-space.live/avatars/a.png'), isTrue);
      expect(isAllowedPhotoUrl('https://xyz.supabase.co/storage/v1/object/public/a.png'), isTrue);
      expect(isAllowedPhotoUrl('https://lh3.googleusercontent.com/a/photo'), isTrue);
      expect(isAllowedPhotoUrl('http://quiz-space.live/avatars/a.png'), isFalse);
      expect(isAllowedPhotoUrl('https://evil.example/a.png'), isFalse);
      expect(isAllowedPhotoUrl('https://quiz-space.live.evil.example/a.png'), isFalse);
      expect(isAllowedPhotoUrl('data:image/png;base64,AAAA'), isFalse);
    });
  });

  group('M5 payment links', () {
    test('https ipn.eg / vf.eg only; stored http on those hosts upgrades', () {
      expect(sanitizedPaymentLink('https://ipn.eg/S/someone/instapay/ABC'),
          'https://ipn.eg/S/someone/instapay/ABC');
      expect(sanitizedPaymentLink('http://vf.eg/vfcash?id=mt&qrId=xyz'),
          'https://vf.eg/vfcash?id=mt&qrId=xyz');
      expect(sanitizedPaymentLink('https://ipn.eg.evil.example/S/x'), isNull);
      expect(sanitizedPaymentLink('https://evil.example/pay'), isNull);
      expect(sanitizedPaymentLink('javascript:alert(1)'), isNull);
      expect(sanitizedPaymentLink(''), isNull);
      expect(sanitizedPaymentLink(null), isNull);
    });

    test('a destinations row drops untrusted links but keeps the handle', () {
      final destinations = PaymentDestinations.fromMap({
        'instapay_handle': 'someone',
        'instapay_link': 'https://evil.example/pay',
        'vodafone_number': '01000000000',
        'vodafone_link': 'http://vf.eg/vfcash?id=mt',
      });
      expect(destinations.instapayLink, isNull);
      expect(destinations.hasInstapay, isTrue);
      expect(destinations.vodafoneLink, startsWith('https://vf.eg/'));
    });
  });

  group('M3 uid-scoped device caches', () {
    setUp(() => SharedPreferences.setMockInitialValues({}));

    Map<String, dynamic> envelope(String owner, String name) => {
          'app_user_uid': 'app-$owner',
          'owner_uid': owner,
          'profile': {
            'user': {'name': name},
            'quizzes': <dynamic>[],
            'completions': <dynamic>[],
          },
        };

    test('one account\'s cached profile never answers for another', () async {
      const store = ProfileStore();
      await store.save(envelope('uid-a', 'A'));
      expect(await store.load(ownerUid: 'uid-b'), isNull);
      final own = await store.load(ownerUid: 'uid-a');
      expect(((own!['profile'] as Map)['user'] as Map)['name'], 'A');
      // The second account saving does not disturb the first slot, and each
      // still reads only its own.
      await store.save(envelope('uid-b', 'B'));
      expect(((await store.load(ownerUid: 'uid-a'))!['profile'] as Map)['user'],
          containsPair('name', 'A'));
      expect(((await store.load(ownerUid: 'uid-b'))!['profile'] as Map)['user'],
          containsPair('name', 'B'));
    });

    test('clearAll drops profile, onboarding, and draft (sign-out)', () async {
      const profiles = ProfileStore();
      await profiles.save(envelope('uid-a', 'A'));
      const onboarding = OnboardingStore();
      await onboarding.save(
          const OnboardingAnswers(name: 'A', gender: 'male', birthdate: '2000-01-01'));
      const drafts = CreatorDraftStore();
      await drafts.save(CreatorDraft(
        title: 'مسودة',
        description: '',
        category: 'عام',
        timeLimit: 0,
        essayGradingMode: 'manual',
        coverUrl: '',
        questions: const [
          {'text': 'سؤال؟'}
        ],
        savedAt: DateTime(2026, 12, 18),
      ), memberId: 'uid-a');
      expect(await drafts.load(memberId: 'uid-a'), isNotNull);

      await profiles.clearAll();
      await onboarding.clearAll();
      await drafts.clear(memberId: 'uid-a');

      expect(await profiles.load(ownerUid: 'uid-a'), isNull);
      expect(await profiles.load(), isNull);
      expect(await onboarding.isDone(), isFalse);
      expect((await onboarding.answers()).name, isEmpty);
      expect(await onboarding.pendingName(), isNull);
      expect(await drafts.load(memberId: 'uid-a'), isNull);
    });
  });
}
