import 'dart:async';
import 'dart:io' show exit;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'pinned_http.dart';

/// The Android package the released app is built as.
const String expectedPackageName = 'com.quizspace.badawy';

/// SHA-256 of the certificate the released APK is signed with, lowercase hex
/// with the colons stripped. The same fingerprint CI checks against the
/// keystore and the built APK before anything is published.
const String releaseSigningCertificateSha256 =
    'f2a1d8d7baad1954579ead3a52454e957cc1523053f16749c7e71b5fe0d6cc68';

/// The certificate subject, for the report and for a clearer mismatch message.
const String releaseSigningCertificateSubject = 'CN=QuizSpace, O=QuizSpace, C=EG';

/// Returned to callers that would otherwise reach the backend from a build
/// that is not ours.
const String tamperedBuildMessage =
    'النسخة دي من التطبيق اتعدّلت، ومش هنوصل حسابك بالخادم منها. نزّل النسخة الرسمية من صفحة الإصدارات.';

/// Where a fresh APK can always be fetched, whatever state the app is in.
const String officialReleasesUrl = 'https://github.com/badawy-cloud/QuizSpace/releases';

enum IntegrityVerdict {
  /// The running APK carries the release certificate.
  genuine,

  /// The running APK is signed with something else, or is another package.
  modified,

  /// A debug or profile build: the certificate check does not apply.
  debugBuild,

  /// The platform side could not report the certificate.
  unverifiable,
}

class IntegrityReport {
  const IntegrityReport({
    required this.verdict,
    this.signatureSha256 = const <String>[],
    this.certificateSubject = '',
    this.packageName = '',
    this.pinningDegraded = false,
    this.deviceSignals = const <String, bool>{},
  });

  final IntegrityVerdict verdict;
  final List<String> signatureSha256;
  final String certificateSubject;
  final String packageName;
  final bool pinningDegraded;

  /// Root, emulator and hook evidence. Never a reason to block anyone on its
  /// own: a rooted phone is a normal phone for a lot of people.
  final Map<String, bool> deviceSignals;

  /// A definite mismatch ends the process before the first frame. It is not a
  /// screen and not a fallback: there is nothing in the UI to patch out first.
  bool get blocksApp => verdict == IntegrityVerdict.modified;

  String get reason {
    switch (verdict) {
      case IntegrityVerdict.genuine:
        return 'release certificate verified';
      case IntegrityVerdict.modified:
        return 'signing certificate does not match the release certificate';
      case IntegrityVerdict.debugBuild:
        return 'debug build: certificate check skipped';
      case IntegrityVerdict.unverifiable:
        return 'the platform did not report a signing certificate';
    }
  }
}

const MethodChannel _integrityChannel = MethodChannel('io.quizspace.mobile/integrity');

/// Reads the APK's signing certificate and compares it with the release one.
///
/// Release builds only: a debug or profile build is signed by the debug key and
/// must keep working for development and UAT.
Future<IntegrityReport> inspectAppIntegrity() async {
  if (kDebugMode || !kReleaseMode) {
    return const IntegrityReport(verdict: IntegrityVerdict.debugBuild);
  }
  Map<Object?, Object?>? identity;
  try {
    identity = await _integrityChannel
        .invokeMethod<Map<Object?, Object?>>('signingIdentity')
        .timeout(const Duration(seconds: 4));
  } catch (_) {
    return const IntegrityReport(verdict: IntegrityVerdict.unverifiable);
  }
  if (identity == null) {
    return const IntegrityReport(verdict: IntegrityVerdict.unverifiable);
  }

  final digests = <String>[
    for (final value in (identity['sha256'] as List<Object?>? ?? const <Object?>[]))
      if (value is String) value.toLowerCase(),
  ];
  final packageName = (identity['packageName'] as String? ?? '').trim();
  final subject = (identity['subject'] as String? ?? '').trim();

  Map<String, bool> signals = const <String, bool>{};
  try {
    final raw = await _integrityChannel
        .invokeMethod<Map<Object?, Object?>>('deviceSignals')
        .timeout(const Duration(seconds: 2));
    if (raw != null) {
      signals = {
        for (final entry in raw.entries)
          if (entry.key is String && entry.value is bool) entry.key as String: entry.value as bool,
      };
    }
  } catch (_) {
    signals = const <String, bool>{};
  }

  // Two decisions, not one: the platform-side verdict is computed in compiled
  // native code (see tool/prepare_native_permissions.py) and this side computes
  // its own. Either saying "modified" is enough to block, so a patch that
  // changes only the Dart rule leaves the native answer standing and the other
  // way round. An absent native verdict is not evidence of tampering.
  final nativeVerdict = (identity['verdict'] as String? ?? '').trim();
  final verdict = combineVerdicts(
    dartVerdict: decideIntegrityVerdict(
      packageName: packageName,
      signatureSha256: digests,
      debuggable: identity['debuggable'] == true,
    ),
    nativeVerdict: nativeVerdict,
  );
  return IntegrityReport(
    verdict: verdict,
    signatureSha256: digests,
    certificateSubject: subject,
    packageName: packageName,
    pinningDegraded: pinningDegraded,
    deviceSignals: signals,
  );
}

/// The whole rule, with no platform calls, so it can be tested.
///
/// Genuine means: the app is the expected package and every signer carries the
/// release certificate. An APK with no reported signature is not treated as
/// modified, because that would lock out a phone whose package manager answers
/// oddly, which is the failure mode we refuse to cause.
IntegrityVerdict decideIntegrityVerdict({
  required String packageName,
  required List<String> signatureSha256,
  bool debuggable = false,
}) {
  if (signatureSha256.isEmpty) return IntegrityVerdict.unverifiable;
  final normalizedPackage = packageName.trim();
  if (normalizedPackage.isNotEmpty && normalizedPackage != expectedPackageName) {
    return IntegrityVerdict.modified;
  }
  // A released APK is never debuggable, so a release build that reports itself
  // debuggable was rebuilt from other sources. Only consulted in release builds,
  // so a debug build run from the IDE is unaffected.
  if (debuggable) return IntegrityVerdict.modified;
  final matches = signatureSha256.every((digest) => digest.toLowerCase() == releaseSigningCertificateSha256);
  return matches ? IntegrityVerdict.genuine : IntegrityVerdict.modified;
}

/// Two verdicts, one answer. The native side decides the same question in
/// compiled Kotlin (tool/prepare_native_permissions.py); this side decides it
/// here. Either saying "modified" blocks the app, so patching one of them out
/// leaves the other standing. A native answer that is missing or not understood
/// never blocks on its own: that would be the false positive this design exists
/// to avoid.
IntegrityVerdict combineVerdicts({
  required IntegrityVerdict dartVerdict,
  required String nativeVerdict,
}) {
  if (dartVerdict == IntegrityVerdict.modified) return IntegrityVerdict.modified;
  if (nativeVerdict.trim().toLowerCase() == 'modified') return IntegrityVerdict.modified;
  return dartVerdict;
}

/// Ends the process of a build whose signature is not ours.
///
/// No screen and no graceful fallback: a repackaged APK must not open at all,
/// so nothing is drawn that a repackager could patch out first. The native side
/// kills the process while the engine is still attaching; this is the second,
/// independent way to the same end, for a mismatch only the Dart rule caught.
/// The verdict is definite by the time this is called, so if the channel is
/// unreachable the process still ends.
Future<void> terminateModifiedBuild() async {
  try {
    await _integrityChannel.invokeMethod<void>('terminate').timeout(const Duration(seconds: 2));
  } catch (_) {
    // No platform side to ask: end it from here instead.
  }
  exit(0);
}

/// Thrown by the API layer when the app was started from a modified build.
class TamperedBuildException implements Exception {
  const TamperedBuildException();

  @override
  String toString() => 'The running app is not the released build.';
}

/// Holds the startup verdict for the rest of the app.
class AppIntegrityGuard {
  AppIntegrityGuard._();

  static IntegrityReport? _report;

  static IntegrityReport? get report => _report;

  static bool get isBlocked => _report?.blocksApp ?? false;

  static void record(IntegrityReport report) => _report = report;

  /// Called before any request that carries the user's identity or writes
  /// through the backend.
  static void ensureGenuine() {
    if (isBlocked) throw const TamperedBuildException();
  }
}
