// Which URLs an app update may come from, and which downloaded APK may be
// handed to the installer.
//
// The release table (`app_releases`) and the GitHub fallback both carry the
// APK URL *and* the checksum URL, so a compromised row could otherwise point
// both at an attacker's server and the checksum would happily match the
// attacker's APK. Both URLs are therefore held to the same allowlist, and
// the downloaded APK's package and signer are verified natively before
// install (see `verifyApk` in MainActivity), so even a trusted-host URL
// serving the wrong file cannot install.

/// Extra https hosts a manual (Plan B) release may be hosted on, supplied at
/// build time, e.g. `--dart-define=UPDATE_EXTRA_HOSTS=quiz-space.live`.
/// Empty by default: GitHub releases only. Hosts only, comma-separated,
/// no scheme or path.
const String _extraHostsDefine = String.fromEnvironment('UPDATE_EXTRA_HOSTS');

/// The configured extra hosts, for the native download bridge, which holds
/// the same allowlist on its side of the channel.
Set<String> get updateExtraHosts => _extraHosts;

Set<String> get _extraHosts => _extraHostsDefine
    .split(',')
    .map((host) => host.trim().toLowerCase())
    .where((host) => host.isNotEmpty)
    .toSet();

/// True when [rawUrl] is an https URL this app may download an update (or its
/// checksum) from:
///
///   * `github.com/badawy-cloud/QuizSpace/releases/...` — the release assets as
///     `browser_download_url` and the `app_releases` table carry them;
///   * `objects.githubusercontent.com` — where GitHub redirects those
///     downloads, in case a stored row carries the resolved URL;
///   * a host named in the `UPDATE_EXTRA_HOSTS` build define (manual hosting).
///
/// Anything else — http, another repository, a lookalike subdomain, a URL
/// with credentials or a non-standard port — is refused.
bool isTrustedUpdateUrl(String rawUrl, {Set<String>? extraHosts}) {
  final uri = Uri.tryParse(rawUrl.trim());
  if (uri == null || uri.scheme != 'https' || uri.userInfo.isNotEmpty) {
    return false;
  }
  if (uri.hasPort && uri.port != 443) return false;
  final host = uri.host.toLowerCase();
  if (host == 'github.com') {
    return uri.path.startsWith('/badawy-cloud/QuizSpace/releases/');
  }
  if (host == 'objects.githubusercontent.com') return true;
  return (extraHosts ?? _extraHosts).contains(host);
}

/// Whether the APK at hand may be installed: it must be this app's package,
/// signed by the same certificate as the installed build (which the native
/// integrity check has already judged) or by the pinned release certificate,
/// and — when the release's versionCode is known — be exactly that build.
///
/// Comparing against the installed signer as well as the pinned one keeps a
/// manually re-signed release line (new key, clean reinstall) able to update
/// itself, without trusting any third certificate.
bool apkIdentityAcceptable({
  required String? archivePackage,
  required List<String> archiveSignerSha256,
  required List<String> installedSignerSha256,
  required String expectedPackage,
  required String pinnedSignerSha256,
  int? archiveVersionCode,
  int expectedVersionCode = 0,
}) {
  if (archivePackage != expectedPackage) return false;
  if (archiveSignerSha256.isEmpty) return false;
  final trusted = <String>{
    pinnedSignerSha256.toLowerCase(),
    ...installedSignerSha256.map((digest) => digest.toLowerCase()),
  };
  if (!archiveSignerSha256
      .every((digest) => trusted.contains(digest.toLowerCase()))) {
    return false;
  }
  if (expectedVersionCode > 0 &&
      archiveVersionCode != null &&
      archiveVersionCode != expectedVersionCode) {
    return false;
  }
  return true;
}
