import 'package:flutter_test/flutter_test.dart';

import 'package:quizspace_mobile/security/app_integrity.dart';

void main() {
  const release = 'f2a1d8d7baad1954579ead3a52454e957cc1523053f16749c7e71b5fe0d6cc68';

  group('decideIntegrityVerdict', () {
    test('a release certificate on the release package is genuine', () {
      expect(
        decideIntegrityVerdict(packageName: expectedPackageName, signatureSha256: [release]),
        IntegrityVerdict.genuine,
      );
    });

    test('digests compare case-insensitively', () {
      expect(
        decideIntegrityVerdict(packageName: expectedPackageName, signatureSha256: [release.toUpperCase()]),
        IntegrityVerdict.genuine,
      );
    });

    test('a repackaged APK reports its own certificate and is refused', () {
      expect(
        decideIntegrityVerdict(
          packageName: expectedPackageName,
          signatureSha256: ['00' * 32],
        ),
        IntegrityVerdict.modified,
      );
    });

    test('one wrong signer among several is refused', () {
      expect(
        decideIntegrityVerdict(packageName: expectedPackageName, signatureSha256: [release, 'ab' * 32]),
        IntegrityVerdict.modified,
      );
    });

    test('a release build that reports itself debuggable is refused', () {
      expect(
        decideIntegrityVerdict(packageName: expectedPackageName, signatureSha256: [release], debuggable: true),
        IntegrityVerdict.modified,
      );
    });

    test('another package is refused even with the same certificate', () {
      expect(
        decideIntegrityVerdict(packageName: 'com.quizspace.mobile', signatureSha256: [release]),
        IntegrityVerdict.modified,
      );
    });

    test('no reported certificate is unknown, never a block', () {
      expect(
        decideIntegrityVerdict(packageName: expectedPackageName, signatureSha256: const []),
        IntegrityVerdict.unverifiable,
      );
      expect(
        decideIntegrityVerdict(packageName: '', signatureSha256: const []),
        IntegrityVerdict.unverifiable,
      );
    });

    test('an empty package name with the release certificate is still genuine', () {
      expect(
        decideIntegrityVerdict(packageName: '', signatureSha256: [release]),
        IntegrityVerdict.genuine,
      );
    });
  });

  group('combineVerdicts', () {
    test('either side saying modified blocks the app', () {
      expect(
        combineVerdicts(dartVerdict: IntegrityVerdict.genuine, nativeVerdict: 'modified'),
        IntegrityVerdict.modified,
      );
      expect(
        combineVerdicts(dartVerdict: IntegrityVerdict.modified, nativeVerdict: 'genuine'),
        IntegrityVerdict.modified,
      );
    });

    test('a native answer that is missing or unknown never blocks on its own', () {
      for (final native in <String>['', 'unknown', 'something else']) {
        expect(
          combineVerdicts(dartVerdict: IntegrityVerdict.genuine, nativeVerdict: native),
          IntegrityVerdict.genuine,
          reason: 'native verdict "$native" must not block a genuine build',
        );
      }
    });

    test('the native side is compared without caring about case or spacing', () {
      expect(
        combineVerdicts(dartVerdict: IntegrityVerdict.genuine, nativeVerdict: ' Modified '),
        IntegrityVerdict.modified,
      );
    });
  });

  test('the pinned certificate constant is a lowercase sha256 digest', () {
    expect(releaseSigningCertificateSha256, matches(RegExp(r'^[0-9a-f]{64}$')));
    expect(releaseSigningCertificateSha256, release);
  });

  test('only a modified build blocks the app', () {
    AppIntegrityGuard.record(const IntegrityReport(verdict: IntegrityVerdict.genuine));
    expect(AppIntegrityGuard.isBlocked, isFalse);
    AppIntegrityGuard.ensureGenuine();

    AppIntegrityGuard.record(const IntegrityReport(verdict: IntegrityVerdict.unverifiable));
    expect(AppIntegrityGuard.isBlocked, isFalse);

    AppIntegrityGuard.record(const IntegrityReport(verdict: IntegrityVerdict.debugBuild));
    expect(AppIntegrityGuard.isBlocked, isFalse);

    AppIntegrityGuard.record(const IntegrityReport(verdict: IntegrityVerdict.modified));
    expect(AppIntegrityGuard.isBlocked, isTrue);
    expect(() => AppIntegrityGuard.ensureGenuine(), throwsA(isA<TamperedBuildException>()));

    AppIntegrityGuard.record(const IntegrityReport(verdict: IntegrityVerdict.genuine));
  });
}
