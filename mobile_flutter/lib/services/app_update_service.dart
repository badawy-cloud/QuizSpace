import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:apk_sideload/install_apk.dart';
import 'package:flutter/services.dart';
import 'package:crypto/crypto.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../security/app_integrity.dart';
import '../security/pinned_http.dart';
import '../security/update_url_policy.dart';
import 'background_download_service.dart';
import 'native_release_policy.dart';
import 'permissions_service.dart';

class AppUpdateInfo {
  const AppUpdateInfo({
    required this.version,
    required this.tagName,
    required this.apkUrl,
    required this.checksumUrl,
    required this.releaseUrl,
    required this.notes,
    required this.buildNumber,
    this.mandatory = true,
    this.channel = ReleaseChannel.native,
    this.versionCode = 0,
    this.releasesBehind = 0,
  });

  final ReleaseChannel channel;
  final int versionCode;

  /// True when the app must be updated before it can be used. A release read
  /// without its stored state (the GitHub fallback) is treated as mandatory.
  final bool mandatory;

  /// How many releases newer than the installed build exist. A block is a
  /// different thing when it is a flagged release than when it is the
  /// three-releases-behind rule, and the card says which.
  final int releasesBehind;

  factory AppUpdateInfo.fromRow(NativeReleaseRow row, {required bool mandatory, int releasesBehind = 0}) => AppUpdateInfo(
        // A flutter release is shown by its version name (flutter-v3.2.0 reads 3.2.0);
        // a native one by its CI run.
        version: row.channel == ReleaseChannel.flutter ? row.tag.replaceFirst('flutter-v', '') : '${row.run}',
        channel: row.channel,
        versionCode: row.versionCode,
        tagName: row.tag,
        apkUrl: row.apkUrl,
        checksumUrl: row.checksumUrl,
        releaseUrl: trustedReleasePageUrl(row.releaseUrl),
        notes: row.notes,
        buildNumber: row.run,
        mandatory: mandatory,
        releasesBehind: releasesBehind,
      );

  Map<String, dynamic> toCacheJson() => {
        'run': buildNumber,
        'tag': tagName,
        'apk_url': apkUrl,
        'checksum_url': checksumUrl,
        'release_url': releaseUrl,
        'notes': notes,
        'channel': channel.name,
        'version_code': versionCode,
        // The flag itself: without it the cached row read back as optional,
        // and the GitHub fallback — which only lets a row flagged mandatory
        // force the update — offered a known forced update as skippable.
        'mandatory': mandatory,
      };

  final String version;
  final String tagName;
  final String apkUrl;
  final String checksumUrl;
  final String releaseUrl;
  final String notes;

  /// Native CI run number this release was built from; the APK's Android
  /// versionCode is 3000000 + run (see mobile-native-ci.yml), so installs
  /// compare channels without any wrapper version ever matching.
  final int buildNumber;

  /// The native app updates ONLY from native releases: tags native-uat-RUN
  /// carrying quizspace-native-uat-RUN.apk + its .sha256. Wrapper releases
  /// (mobile-vX.Y.Z on /releases/latest) are a different channel and are
  /// never considered here.
  factory AppUpdateInfo.fromNativeRelease(Map<String, dynamic> json) {
    // A draft or prerelease is not a release for members, however new its
    // tag: offering one would push a test build to every install.
    if (json['draft'] == true || json['prerelease'] == true) {
      throw const FormatException('Release is not published');
    }
    final assets = releaseAssets(json);
    String? assetUrl(String name) {
      for (final asset in assets) {
        if (asset['name'] == name && asset['browser_download_url'] is String) {
          return asset['browser_download_url'] as String;
        }
      }
      return null;
    }

    final rawTag = json['tag_name'];
    final tagName = rawTag is String ? rawTag : '';
    final run = parseRunFromTag(tagName);
    final apkUrl = run == null ? null : assetUrl('quizspace-native-uat-$run.apk');
    final checksumUrl = run == null ? null : assetUrl('quizspace-native-uat-$run.apk.sha256');
    if (run == null || apkUrl == null || checksumUrl == null) {
      throw const FormatException('Invalid native release metadata');
    }
    if (!isTrustedUpdateUrl(apkUrl) || !isTrustedUpdateUrl(checksumUrl)) {
      throw const FormatException('Untrusted release URL');
    }

    return AppUpdateInfo(
      version: '$run',
      tagName: tagName,
      apkUrl: apkUrl,
      checksumUrl: checksumUrl,
      releaseUrl: trustedReleasePageUrl(
          json['html_url'] is String ? json['html_url'] as String : ''),
      notes: json['body'] is String ? json['body'] as String : '',
      buildNumber: run,
      versionCode: 3000000 + run,
    );
  }

  static int? parseRunFromTag(String tag) {
    final match = RegExp(r'^native-uat-(\d+)$').firstMatch(tag.trim());
    return match == null ? null : int.tryParse(match.group(1)!);
  }
}

/// The release page URL that may be handed to the browser, or '' when the
/// stored value is not this repository's own releases page. The APK and
/// checksum URLs were allowlisted while this one was carried verbatim, so
/// a compromised table row (or a tampered GitHub answer) could turn the
/// card's «open the download page» door into any site — with credentials
/// or a non-standard port dressing it up as github.com. Blank is safe:
/// the card falls back to the allowlisted APK URL.
String trustedReleasePageUrl(String rawUrl) {
  final trimmed = rawUrl.trim();
  if (RegExp(r'[\s\x00-\x1f\x7f]').hasMatch(trimmed)) return '';
  final uri = Uri.tryParse(trimmed);
  if (uri == null ||
      uri.scheme.toLowerCase() != 'https' ||
      uri.host.toLowerCase() != 'github.com' ||
      uri.userInfo.isNotEmpty ||
      uri.fragment.isNotEmpty ||
      (uri.hasPort && uri.port != 443)) {
    return '';
  }
  final path = uri.path.toLowerCase();
  if (path.contains('%2f') || path.contains('%5c') || path.contains('%00')) {
    return '';
  }
  const prefix = '/badawy-cloud/quizspace/releases';
  return (path == prefix || path.startsWith('$prefix/')) ? trimmed : '';
}

/// The usable assets of a GitHub release answer. A malformed `assets`
/// value (not a list) is a FormatException, not a TypeError escaping past
/// the callers that already handle malformed metadata. An asset whose
/// upload has not finished (`state` other than `uploaded`) or that is
/// empty is not offered: its download URL exists before its bytes do, and
/// offering it only earns a truncated download and a checksum deletion.
List<Map<String, dynamic>> releaseAssets(Map<String, dynamic> json) {
  final raw = json['assets'];
  if (raw == null) return const [];
  if (raw is! List) {
    throw const FormatException('Invalid release assets');
  }
  return raw.whereType<Map<String, dynamic>>().where((asset) {
    final state = asset['state'];
    if (state != null && state != 'uploaded') return false;
    final size = asset['size'];
    if (size is num && size <= 0) return false;
    return true;
  }).toList(growable: false);
}

/// The versionCode a release body states, or null when it states none
/// usable. Only an exact seven-digit marker counts: `versionCode:
/// 30010123` used to match its first seven digits and exact-match install
/// identity against a number nobody published, and two different markers
/// are a contradiction, not a first-wins race. Either way the code is
/// unknown and identity falls back to package, signer, checksum and a
/// code newer than the install.
int? parseVersionCodeMarker(String body) {
  // The marker must stand alone: `xversionCode: 3001013` is some other
  // field, and `versionCode: 3001013abc` is a malformed value whose
  // leading digits are not a code anybody published.
  final values = <String>{
    for (final match in RegExp(r'(?<![A-Za-z])versionCode:\s*(\d+)(?![0-9A-Za-z])')
        .allMatches(body))
      match.group(1)!,
  };
  if (values.length != 1) return null;
  final value = values.single;
  if (value.length != 7) return null;
  return int.tryParse(value);
}

/// The expected checksum in a fetched `.sha256` body, or null when the
/// body does not state exactly one. A body naming two different hashes
/// (a multi-file checksum list) is ambiguous: picking the first condemned
/// a good download as a mismatch and deleted it, when the honest answer
/// is that the checksum that arrived is not usable and the file stays.
String? parseExpectedChecksum(String text) {
  final values = <String>{
    for (final match in RegExp(r'\b[a-fA-F0-9]{64}\b').allMatches(text))
      match.group(0)!.toLowerCase(),
  };
  return values.length == 1 ? values.single : null;
}

enum UpdateCheckKind { upToDate, update, unknown }

/// What a check actually learned. «No update» and «could not check» used to
/// be the same null, so a dead network read exactly like being current.
/// [reasonAr] names the real cause when the answer is unknown.
class UpdateCheckResult {
  const UpdateCheckResult._(this.kind, {this.info, this.reasonAr});

  const UpdateCheckResult.upToDate() : this._(UpdateCheckKind.upToDate);
  const UpdateCheckResult.update(AppUpdateInfo info)
      : this._(UpdateCheckKind.update, info: info);
  const UpdateCheckResult.unknown(String reasonAr)
      : this._(UpdateCheckKind.unknown, reasonAr: reasonAr);

  final UpdateCheckKind kind;
  final AppUpdateInfo? info;
  final String? reasonAr;
}

/// The Arabic cause of a failed check, from what actually failed: offline,
/// a timeout, a refused request (403), or the server's own status.
String updateCheckReasonAr({int? statusCode, bool timedOut = false, bool offline = false}) {
  if (offline) return 'مفيش اتصال بالإنترنت، فمعرفناش نتحقق من التحديثات.';
  if (timedOut) return 'التحقق من التحديثات خد وقت طويل ووقف. جرّب تاني.';
  if (statusCode == 429) {
    return 'طلبات التحقق من التحديثات كتير دلوقتي والسيرفر وقّفها مؤقتًا (429). جرّب تاني بعد شوية.';
  }
  if (statusCode == 401 || statusCode == 403) {
    return 'السيرفر رفض طلب التحقق من التحديثات ($statusCode). جرّب تاني بعد شوية.';
  }
  if (statusCode != null && statusCode >= 500) {
    return 'سيرفر التحديثات مش بيرد دلوقتي ($statusCode). جرّب تاني بعد شوية.';
  }
  if (statusCode != null) {
    return 'تعذر التحقق من التحديثات (رد السيرفر $statusCode). جرّب تاني.';
  }
  return 'تعذر التحقق من التحديثات دلوقتي. جرّب تاني.';
}

/// Whether finishing a check may delete the cached mandatory update. Only
/// the release table is authoritative about mandatory state; a GitHub
/// fallback answer (optional, or nothing newer) must never clear a
/// mandatory update this device already knows about.
bool shouldClearCachedMandatory({required bool authoritative, required UpdateKind kind}) =>
    authoritative && kind != UpdateKind.mandatory;

/// The Arabic line for an install failure code. A checksum that could not
/// be *fetched* keeps the downloaded file and says so; only a file that
/// failed verification is deleted, and the line says it must re-download.
String updateInstallErrorAr(String code) => switch (code) {
      'INSTALL_PERMISSION_REQUIRED' =>
        'السماح بالتثبيت مطلوب من إعدادات Android. فعّله ثم اضغط تثبيت مرة أخرى.',
      'UPDATE_DOWNLOAD_NOT_READY' =>
        'التحديث لسه بيتنزّل. اقفل التطبيق عادي، ولما تفتحه هتلاقيه جاهز أو اضغط تحديث الحالة.',
      'CHECKSUM_FETCH_FAILED' =>
        'تعذر جلب بصمة التحقق من ملف التحديث. الملف اللي اتنزّل لسه موجود، اتأكد من الإنترنت واضغط تثبيت تاني.',
      'CHECKSUM_INVALID' =>
        'بصمة التحقق اللي وصلت مش سليمة. الملف اللي اتنزّل لسه موجود، اضغط تثبيت تاني.',
      'CHECKSUM_MISMATCH' =>
        'ملف التحديث اللي اتنزّل مش مطابق لبصمة التحقق، فاتمسح للحماية. نزّله من جديد.',
      'APK_IDENTITY_FAILED' =>
        'ملف التحديث مش هو نسخة QuizSpace المتوقعة، فاتمسح للحماية. نزّله من جديد.',
      'APK_IDENTITY_UNAVAILABLE' =>
        'معرفناش نتحقق من هوية ملف التحديث دلوقتي. الملف اللي اتنزّل لسه موجود، اضغط تثبيت تاني.',
      'UNTRUSTED_UPDATE_URL' =>
        'رابط التحديث غير موثوق. نزّل النسخة من صفحة التحميل في المتصفح.',
      // Not a failure: the download started and continues with the app
      // closed. The generic line used to call this «could not install».
      'DOWNLOAD_STARTED_IN_BACKGROUND' =>
        'بدأ تنزيل التحديث في الخلفية. اقفل التطبيق عادي، ولما تفتحه هتلاقيه جاهز للتثبيت.',
      'UPDATE_INSTALL_IN_PROGRESS' =>
        'تثبيت تحديث تاني شغال دلوقتي. استناه يخلص وجرّب تاني.',
      'UPDATE_STATUS_UNAVAILABLE' =>
        'معرفناش نقرا حالة ملف التحديث على الجهاز دلوقتي. اضغط تثبيت تاني.',
      _ => 'تعذر بدء تثبيت التحديث. جرّب تاني.',
    };

/// GETs [url], following at most five redirects by hand so every hop
/// stays on https. `HttpClient`'s built-in following would happily take
/// a trusted checksum URL's redirect down to plain http — or to any host
/// at all — so the allowlist checked the first URL while the bytes came
/// from somewhere never checked. GitHub's own redirect to its asset CDN
/// is https and keeps working; a downgrade or a redirect loop fails as
/// an [HttpException] instead of being followed.
Future<HttpClientResponse> getWithHttpsRedirects(
  HttpClient client,
  Uri url, {
  Map<String, String> headers = const {},
  Duration timeout = const Duration(seconds: 10),
}) async {
  var current = url;
  for (var hop = 0;; hop++) {
    if (current.scheme.toLowerCase() != 'https') {
      throw const HttpException('Refused non-https update request');
    }
    final request = await client.getUrl(current).timeout(timeout);
    request.followRedirects = false;
    headers.forEach(request.headers.set);
    final response = await request.close().timeout(timeout);
    if (!const {301, 302, 303, 307, 308}.contains(response.statusCode)) {
      return response;
    }
    final location = response.headers.value(HttpHeaders.locationHeader);
    // The redirect body is never read; cancelling closes that connection
    // instead of draining a body nobody asked for.
    await response.listen((_) {}).cancel();
    if (location == null || location.trim().isEmpty) {
      throw const HttpException('Update redirect without a location');
    }
    if (hop >= 5) {
      throw const HttpException('Too many update redirects');
    }
    current = current.resolve(location.trim());
  }
}

class AppUpdateService {
  // Native channel only: tags native-uat-<run>. The web wrapper's channel (mobile-vX.Y.Z)
  // is never consulted, and its releases are never offered to this app.
  final _background = BackgroundUpdateDownloadService();

  /// The installed APK's Android versionCode. Native builds are 3000000 + their
  /// CI run, flutter builds 3001000 + theirs. Below 3000000 is a dev build.
  Future<int> currentVersionCode() async {
    final packageInfo = await PackageInfo.fromPlatform();
    return int.tryParse(packageInfo.buildNumber) ?? 0;
  }

  /// Run number of a native install (versionCode - 3000000). 0 for dev builds
  /// and for flutter-channel builds. Kept for callers that only know native runs.
  Future<int> currentNativeRun() async {
    final code = await currentVersionCode();
    if (channelOfVersionCode(code) != ReleaseChannel.native) return 0;
    final run = code - 3000000;
    return run > 0 ? run : 0;
  }

  static const _cacheKey = 'native_update_pending_mandatory_v2';

  /// One check at a time across every instance (the gate and the settings
  /// row each build their own service): callers arriving mid-check share
  /// the running one's answer instead of racing two checks — and two cache
  /// writes — against each other.
  static Future<UpdateCheckResult>? _inFlightCheck;

  /// Bumped when a check starts and again when one times out. A check that
  /// finishes late (after its timeout already answered the caller, or after
  /// a newer check began) may still return its answer to whoever is left
  /// listening, but it must not write or clear the cached mandatory update:
  /// that cache belongs to the newest completed check.
  static int _checkGeneration = 0;

  /// Decides what the user is told, for the installed build's own channel only.
  /// Order of sources:
  /// 1. the release table (it carries each release's stored mandatory state);
  /// 2. if the table cannot be read, GitHub's tags for this channel, every one
  ///    treated as mandatory because their stored state is unknown;
  /// 3. if neither answers, the last mandatory update this device was shown, so a
  ///    network failure never lets a forced build through. With nothing cached the
  ///    app opens: no source has said an update is waiting.
  /// Returns null only when a source positively says nothing newer exists, or when
  /// no source answered and no forced update is known.
  Future<AppUpdateInfo?> checkForUpdate() async =>
      (await checkForUpdateDetailed()).info;

  /// The same check, keeping «up to date» apart from «could not check».
  /// The whole check is capped: a hung source answers unknown instead of
  /// holding the splash (or the settings row) forever, and a mandatory
  /// update already cached on this device still blocks.
  Future<UpdateCheckResult> checkForUpdateDetailed() {
    final running = _inFlightCheck;
    if (running != null) return running;
    final future = _checkDetailedOnce();
    _inFlightCheck = future;
    future.whenComplete(() {
      if (identical(_inFlightCheck, future)) _inFlightCheck = null;
    }).ignore();
    return future;
  }

  Future<UpdateCheckResult> _checkDetailedOnce() async {
    if (!Platform.isAndroid) return const UpdateCheckResult.upToDate();
    final int current;
    try {
      // Even reading the installed version is capped and answered as
      // «could not check»: a hung or failing platform read used to hold
      // the splash forever, or throw past callers expecting a result.
      current = await currentVersionCode().timeout(const Duration(seconds: 5));
    } on TimeoutException {
      return UpdateCheckResult.unknown(updateCheckReasonAr(timedOut: true));
    } catch (_) {
      return UpdateCheckResult.unknown(updateCheckReasonAr());
    }
    if (current < 3000000) return const UpdateCheckResult.upToDate();
    final generation = ++_checkGeneration;
    try {
      return await _checkNow(current, generation)
          .timeout(const Duration(seconds: 12));
    } on TimeoutException {
      // The caller gets the cached answer now; the timed-out check keeps
      // running in the background, so invalidate its generation before
      // answering — its late finish must not mutate the cache this answer
      // just relied on.
      if (_checkGeneration == generation) _checkGeneration++;
      // Capped like the check it answers for: a hung preferences read here
      // would hold the splash past every timeout above it.
      AppUpdateInfo? cached;
      try {
        cached = await _cachedMandatory(current)
            .timeout(const Duration(seconds: 3));
      } catch (_) {
        cached = null;
      }
      if (cached != null) return UpdateCheckResult.update(cached);
      return UpdateCheckResult.unknown(updateCheckReasonAr(timedOut: true));
    }
  }

  /// The mandatory update already cached on this device, if one is waiting.
  /// For a caller whose own wait for the full check ran out: timing out
  /// must not discard a forced update the device already knows about.
  Future<AppUpdateInfo?> cachedMandatoryUpdate() async {
    if (!Platform.isAndroid) return null;
    try {
      // Capped and fail-soft like the check it backs up: this is the
      // splash's fallback when its own wait ran out, so a hung platform
      // or preferences read here must answer «nothing cached» instead
      // of holding the splash past every timeout above it, and a throw
      // must not escape past a caller expecting an answer.
      final current =
          await currentVersionCode().timeout(const Duration(seconds: 5));
      if (current < 3000000) return null;
      return await _cachedMandatory(current)
          .timeout(const Duration(seconds: 3));
    } catch (_) {
      return null;
    }
  }

  Future<UpdateCheckResult> _checkNow(int current, int generation) async {
    final channel = channelOfVersionCode(current);

    final table = await _readReleaseTable(channel);
    if (table.rows != null) {
      final decision =
          decideUpdate(installedVersionCode: current, releases: table.rows!);
      final info = await _finish(decision.latest, decision.kind, current,
          behind: decision.behind, authoritative: true, generation: generation);
      return info == null
          ? const UpdateCheckResult.upToDate()
          : UpdateCheckResult.update(info);
    }

    // The table could not be read, so a release's stored state is unknown. That
    // used to make every GitHub release mandatory, which turned a timed-out read
    // into a blocking card with no way past it. Unknown is offered as a normal
    // update now, and only a mandatory update already cached on this device can
    // still force one.
    final github = await _readGithubReleases(channel, current);
    if (github.row != null || github.nothingNewer) {
      if (github.nothingNewer) {
        // GitHub seeing nothing newer is not proof the cached mandatory
        // update went away; only the table can clear it.
        final cached = await _cachedMandatory(current, generation: generation);
        return cached == null
            ? const UpdateCheckResult.upToDate()
            : UpdateCheckResult.update(cached);
      }
      final latest = github.row!;
      final cachedRow =
          await _cachedMandatoryRow(current, generation: generation);
      // A fallback release whose versionCode the body never stated carries
      // a placeholder code for sorting only, so «is the cached mandatory at
      // least this new» is answered by version name, not by that number.
      final decision = github.versionCodeUnknown
          ? _unknownCodeDecision(latest, cachedRow)
          : decideFallbackUpdate(
              installedVersionCode: current,
              releases: [latest],
              cachedMandatory: cachedRow,
            );
      final info = await _finish(decision.latest, decision.kind, current,
          behind: github.behind,
          authoritative: false,
          generation: generation,
          versionCodeUnknown:
              github.versionCodeUnknown && decision.latest == latest);
      return info == null
          ? const UpdateCheckResult.upToDate()
          : UpdateCheckResult.update(info);
    }

    final cached = await _cachedMandatory(current, generation: generation);
    if (cached != null) return UpdateCheckResult.update(cached);
    return UpdateCheckResult.unknown(
        github.reasonAr ?? table.reasonAr ?? updateCheckReasonAr());
  }

  /// The fallback decision when the newest release's versionCode is unknown:
  /// the cached mandatory still forces the update unless the newest release
  /// is a later version than the cached one, in which case installing it
  /// satisfies the block and it is offered as a normal update.
  UpdateDecision _unknownCodeDecision(
      NativeReleaseRow latest, NativeReleaseRow? cachedMandatory) {
    if (cachedMandatory != null) {
      final cachedName = cachedMandatory.tag.replaceFirst('flutter-v', '');
      final latestName = latest.tag.replaceFirst('flutter-v', '');
      if (compareVersions(cachedName, latestName) >= 0) {
        return UpdateDecision(UpdateKind.mandatory, cachedMandatory, 1);
      }
    }
    return UpdateDecision(UpdateKind.optional, latest, 1);
  }

  Future<AppUpdateInfo?> _finish(
      NativeReleaseRow? latest, UpdateKind kind, int current,
      {int behind = 0,
      required bool authoritative,
      required int generation,
      bool versionCodeUnknown = false}) async {
    AppUpdateInfo? info;
    if (latest != null && kind != UpdateKind.none) {
      final fromRow = AppUpdateInfo.fromRow(latest,
          mandatory: kind == UpdateKind.mandatory, releasesBehind: behind);
      // An unknown versionCode is reported as 0, never as the placeholder
      // the row sorted by: install identity must not exact-match a number
      // nobody published.
      info = versionCodeUnknown
          ? AppUpdateInfo(
              version: fromRow.version,
              tagName: fromRow.tagName,
              apkUrl: fromRow.apkUrl,
              checksumUrl: fromRow.checksumUrl,
              releaseUrl: fromRow.releaseUrl,
              notes: fromRow.notes,
              buildNumber: fromRow.buildNumber,
              mandatory: fromRow.mandatory,
              channel: fromRow.channel,
              versionCode: 0,
              releasesBehind: fromRow.releasesBehind,
            )
          : fromRow;
    }
    // The cache write is bookkeeping, not the decision: a preferences
    // failure (or a check that already timed out / was superseded) must
    // not discard a mandatory answer the caller is waiting on.
    if (generation == _checkGeneration) {
      try {
        final prefs = await SharedPreferences.getInstance();
        // Re-checked after the await: this check may have timed out (or
        // been superseded) while preferences were loading, and its stale
        // answer must not overwrite the newest check's cache.
        if (generation == _checkGeneration) {
          if (info != null && info.mandatory && info.versionCode > 0) {
            final encoded = jsonEncode(info.toCacheJson());
            // A write that reports failure is retried once: losing this
            // cache is what lets a forced build through on a later
            // launch with no network.
            if (!await prefs.setString(_cacheKey, encoded)) {
              await prefs.setString(_cacheKey, encoded);
            }
          } else if (shouldClearCachedMandatory(
              authoritative: authoritative, kind: kind)) {
            if (!await prefs.remove(_cacheKey)) {
              await prefs.remove(_cacheKey);
            }
          }
        }
      } catch (_) {}
    }
    return info;
  }

  Future<AppUpdateInfo?> _cachedMandatory(int current,
      {int? generation}) async {
    final row = await _cachedMandatoryRow(current, generation: generation);
    return row == null ? null : AppUpdateInfo.fromRow(row, mandatory: true);
  }

  Future<NativeReleaseRow?> _cachedMandatoryRow(int current,
      {int? generation}) async {
    final SharedPreferences prefs;
    try {
      prefs = await SharedPreferences.getInstance();
    } catch (_) {
      return null;
    }
    final String? raw;
    try {
      raw = prefs.getString(_cacheKey);
    } catch (_) {
      // A wrong-typed value under this key (an older build, a wedged
      // store) throws on read; that must not escape past every caller
      // expecting «no cached update» and wedge each future check. Drop
      // the value so the next check starts clean.
      if (generation == null || generation == _checkGeneration) {
        try {
          await prefs.remove(_cacheKey);
        } catch (_) {}
      }
      return null;
    }
    if (raw == null) return null;
    // A late check (timed out or superseded) reads the cache but does not
    // clean it; that belongs to the newest check. Judged when the clean
    // runs, not when the read began: a check superseded mid-read must not
    // delete the cache its successor just wrote.
    Future<void> clean() async {
      if (generation != null && generation != _checkGeneration) return;
      try {
        await prefs.remove(_cacheKey);
      } catch (_) {}
    }

    final NativeReleaseRow row;
    try {
      row = NativeReleaseRow.fromJson(jsonDecode(raw) as Map<String, dynamic>);
    } catch (_) {
      // A stored mandatory whose URLs no longer pass the allowlist (or
      // whose JSON is corrupt) must not trap the member on a card that can
      // never download: drop it and let a fresh check answer instead.
      await clean();
      return null;
    }
    if (row.channel != channelOfVersionCode(current) ||
        row.versionCode <= current) {
      await clean();
      return null;
    }
    // This cache only ever holds a mandatory update, but caches written
    // before the flag was stored read back optional — and the fallback
    // decision only lets a flagged row force the update. Presence in
    // this cache is the flag.
    if (row.mandatory) return row;
    return NativeReleaseRow(
      run: row.run,
      tag: row.tag,
      seq: row.seq,
      mandatory: true,
      apkUrl: row.apkUrl,
      checksumUrl: row.checksumUrl,
      releaseUrl: row.releaseUrl,
      notes: row.notes,
      channel: row.channel,
      versionCode: row.versionCode,
    );
  }

  /// Asks the sync function to register any release GitHub has that the table
  /// lacks (best effort, a failure only means the table may be a little behind),
  /// then reads the table. Null means the table could not be read — and an
  /// empty or malformed table counts as not read, never as «no releases»:
  /// treating it as authoritative used to clear the cached mandatory update
  /// and report up-to-date on the strength of a broken answer. One malformed
  /// row poisons the whole read for the same reason: the row that failed to
  /// parse might be the mandatory one.
  Future<({List<NativeReleaseRow>? rows, String? reasonAr})> _readReleaseTable(
      ReleaseChannel channel) async {
    const malformedAr =
        'بيانات الإصدارات اللي وصلت من السيرفر مش سليمة، فمعرفناش نتحقق من التحديثات. جرّب تاني.';
    try {
      final client = Supabase.instance.client;
      try {
        await client.functions
            .invoke('sync-native-releases')
            .timeout(const Duration(seconds: 3));
      } catch (_) {}
      final data = await client
          .from('app_releases')
          .select(
              'run,tag,seq,mandatory,apk_url,checksum_url,release_url,notes,channel,version_code')
          .order('run', ascending: false)
          .limit(200)
          .timeout(const Duration(seconds: 5));
      if (data.isEmpty) return (rows: null, reasonAr: malformedAr);
      final rows = <NativeReleaseRow>[];
      for (final entry in data) {
        try {
          final json = Map<String, dynamic>.from(entry);
          // A flutter row without its version_code would sort by a number
          // derived from its run, which is not its versionCode; that row is
          // malformed, not a release to offer or to clear a block with.
          if (json['channel'] == 'flutter' && json['version_code'] == null) {
            return (rows: null, reasonAr: malformedAr);
          }
          rows.add(NativeReleaseRow.fromJson(json));
        } on FormatException {
          return (rows: null, reasonAr: malformedAr);
        } on TypeError {
          return (rows: null, reasonAr: malformedAr);
        }
      }
      // A table with nothing for this build's own channel has not answered
      // the question this check asked.
      if (!rows.any((row) => row.channel == channel)) {
        return (rows: null, reasonAr: malformedAr);
      }
      return (rows: rows, reasonAr: null);
    } catch (error) {
      return (rows: null, reasonAr: _reasonOf(error));
    }
  }

  /// The Arabic cause behind a thrown read: a socket failure is offline, a
  /// timeout is a timeout, a Postgrest/HTTP status keeps its number.
  static String _reasonOf(Object error) {
    if (error is TimeoutException) return updateCheckReasonAr(timedOut: true);
    if (error is SocketException) return updateCheckReasonAr(offline: true);
    // A refused secure handshake (pinned CA mismatch, an intercepting
    // proxy) is not «no internet» and not a generic failure: name it, or
    // the member retries a connection that can never succeed as-is.
    if (isPinnedTransportFailure(error)) {
      return 'الاتصال الآمن بسيرفر التحديثات اتوقف، فمعرفناش نتحقق منها. حدّث التطبيق من صفحة الإصدارات الرسمية وجرّب تاني.';
    }
    if (error is HttpException) {
      return 'سيرفر التحديثات قفل الاتصال قبل ما يرد. جرّب تاني بعد شوية.';
    }
    if (error is FormatException) {
      return 'بيانات التحديثات اللي وصلت مش سليمة، فمعرفناش نتحقق منها. جرّب تاني.';
    }
    final text = error.toString();
    final status =
        RegExp(r'\b(401|403|404|429|5\d\d)\b').firstMatch(text)?.group(1);
    if (status != null) return updateCheckReasonAr(statusCode: int.parse(status));
    if (text.contains('SocketException') ||
        text.contains('Failed host lookup')) {
      return updateCheckReasonAr(offline: true);
    }
    return updateCheckReasonAr();
  }

  /// GitHub fallback for the installed build's own channel. Uses the tag list, not
  /// the releases list: that list is newest-first by date and the web wrapper's
  /// releases push every other release off its first page.
  ///
  /// Only the newest newer tag's release is fetched: it is the only one ever
  /// offered, and the tag count alone says how far behind the install is.
  /// Fetching every newer tag in parallel used to fire an unbounded burst of
  /// requests, and each tag's failure collapsed into «nothing newer» — a
  /// failed read of the newest release reported up-to-date. Now that failure
  /// is unknown, with its real cause, and a cached mandatory still blocks.
  Future<
      ({
        NativeReleaseRow? row,
        bool nothingNewer,
        int behind,
        bool versionCodeUnknown,
        String? reasonAr
      })> _readGithubReleases(ReleaseChannel channel, int current) async {
    ({
      NativeReleaseRow? row,
      bool nothingNewer,
      int behind,
      bool versionCodeUnknown,
      String? reasonAr
    }) failure(String? reasonAr) => (
          row: null,
          nothingNewer: false,
          behind: 0,
          versionCodeUnknown: false,
          reasonAr: reasonAr ?? updateCheckReasonAr()
        );
    try {
      final prefix =
          channel == ReleaseChannel.flutter ? 'flutter-v' : 'native-uat-';
      final refs = await _getJsonList(
          'https://api.github.com/repos/badawy-cloud/QuizSpace/git/matching-refs/tags/$prefix');
      if (refs.data == null) return failure(refs.reasonAr);
      final installedName = (await PackageInfo.fromPlatform()).version;
      final newerTags = <String>[];
      var sawChannelTag = false;
      for (final ref in refs.data!) {
        if (ref is! Map<String, dynamic>) continue;
        final rawRef = ref['ref'];
        if (rawRef is! String) continue;
        final tag = rawRef.replaceFirst('refs/tags/', '');
        if (channel == ReleaseChannel.native) {
          final run = AppUpdateInfo.parseRunFromTag(tag);
          if (run == null) continue;
          sawChannelTag = true;
          if (run <= current - 3000000) continue;
        } else {
          final name =
              RegExp(r'^flutter-v(\d+\.\d+\.\d+)$').firstMatch(tag)?.group(1);
          if (name == null) continue;
          sawChannelTag = true;
          if (compareVersions(name, installedName) <= 0) continue;
        }
        newerTags.add(tag);
      }
      // A non-empty answer with no recognisable tag for this channel is a
      // malformed answer, not proof that nothing is newer.
      if (refs.data!.isNotEmpty && !sawChannelTag) {
        return failure(
            'بيانات الإصدارات اللي وصلت من GitHub مش سليمة، فمعرفناش نتحقق من التحديثات. جرّب تاني.');
      }
      if (newerTags.isEmpty) {
        return (
          row: null,
          nothingNewer: true,
          behind: 0,
          versionCodeUnknown: false,
          reasonAr: null
        );
      }
      newerTags.sort((a, b) => channel == ReleaseChannel.native
          ? AppUpdateInfo.parseRunFromTag(a)!
              .compareTo(AppUpdateInfo.parseRunFromTag(b)!)
          : compareVersions(a.replaceFirst('flutter-v', ''),
              b.replaceFirst('flutter-v', '')));
      final latest = await _githubReleaseRow(channel, current, newerTags.last);
      if (latest.row == null) return failure(latest.reasonAr);
      return (
        row: latest.row,
        nothingNewer: false,
        behind: newerTags.length,
        versionCodeUnknown: latest.versionCodeUnknown,
        reasonAr: null
      );
    } catch (error) {
      return failure(_reasonOf(error));
    }
  }

  /// The newest GitHub release as a row. A release that cannot be offered
  /// (draft, missing assets, untrusted URLs, a failed read) comes back with
  /// the Arabic cause, so the caller reports unknown instead of up-to-date.
  Future<({NativeReleaseRow? row, bool versionCodeUnknown, String? reasonAr})>
      _githubReleaseRow(ReleaseChannel channel, int current, String tag) async {
    ({
      NativeReleaseRow? row,
      bool versionCodeUnknown,
      String? reasonAr
    }) failure(String reasonAr) =>
        (row: null, versionCodeUnknown: false, reasonAr: reasonAr);
    final release = await _getJsonObject(
        'https://api.github.com/repos/badawy-cloud/QuizSpace/releases/tags/$tag');
    if (release.data == null) {
      return failure(release.reasonAr ?? updateCheckReasonAr());
    }
    final json = release.data!;
    if (json['draft'] == true) {
      return failure(
          'أحدث إصدار على GitHub لسه مسودة ومتنشرش، فمعرفناش نتحقق من التحديثات. جرّب تاني بعد شوية.');
    }
    if (json['prerelease'] == true) {
      // A prerelease is a test build, not an update for members: offering
      // it (as a normal update, or worse under a cached mandatory) would
      // push an unfinished build to everyone who taps through.
      return failure(
          'أحدث إصدار على GitHub لسه نسخة تجريبية، فمعرفناش نتحقق من التحديثات. جرّب تاني بعد شوية.');
    }
    if (channel == ReleaseChannel.native) {
      final run = AppUpdateInfo.parseRunFromTag(tag);
      if (run == null) {
        return failure(
            'بيانات أحدث إصدار على GitHub مش سليمة، فمعرفناش نتحقق من التحديثات. جرّب تاني.');
      }
      try {
        final info = AppUpdateInfo.fromNativeRelease(json);
        return (
          row: NativeReleaseRow(
              run: run,
              tag: tag,
              seq: 0,
              mandatory: true,
              apkUrl: info.apkUrl,
              checksumUrl: info.checksumUrl,
              releaseUrl: info.releaseUrl,
              notes: info.notes),
          versionCodeUnknown: false,
          reasonAr: null
        );
      } on FormatException {
        return failure(
            'ملفات أحدث إصدار على GitHub ناقصة أو روابطها غير موثوقة، فمعرفناش نتحقق من التحديثات. جرّب تاني بعد شوية.');
      }
    }
    final List<Map<String, dynamic>> assets;
    try {
      assets = releaseAssets(json);
    } on FormatException {
      return failure(
          'بيانات أحدث إصدار على GitHub مش سليمة، فمعرفناش نتحقق من التحديثات. جرّب تاني.');
    }
    String? asset(String n) {
      for (final a in assets) {
        if (a['name'] == n && a['browser_download_url'] is String) {
          return a['browser_download_url'] as String;
        }
      }
      return null;
    }

    final apk = asset('quizspace-flutter.apk');
    final sum = asset('quizspace-flutter.apk.sha256');
    if (apk == null || sum == null) {
      return failure(
          'ملفات أحدث إصدار على GitHub لسه ما اكتملتش، فمعرفناش نتحقق من التحديثات. جرّب تاني بعد شوية.');
    }
    if (!isTrustedUpdateUrl(apk) || !isTrustedUpdateUrl(sum)) {
      return failure(
          'روابط أحدث إصدار على GitHub غير موثوقة، فمعرفناش نتحقق من التحديثات. جرّب تاني بعد شوية.');
    }
    final body = json['body'] is String ? json['body'] as String : '';
    final code = parseVersionCodeMarker(body);
    if (code != null && code <= current) {
      // The body claims a build no newer than the install while the tag
      // claims a newer version: one of them is wrong, so offer neither.
      return failure(
          'بيانات أحدث إصدار على GitHub متعارضة، فمعرفناش نتحقق من التحديثات. جرّب تاني بعد شوية.');
    }
    // The version name decided it is newer. Without a marker the real
    // versionCode is unknown — the placeholder below only sorts the row
    // above the install and is reported as unknown (0) to the caller, so
    // install identity verifies package, signer, checksum and a code newer
    // than the install instead of exact-matching an invented number. The
    // run number encodes the version name so dismissals and download state
    // stay keyed to this release, not to the placeholder.
    final nameParts = tag
        .replaceFirst('flutter-v', '')
        .split('.')
        .map((part) => int.tryParse(part) ?? 0)
        .toList();
    final run = (nameParts.isNotEmpty ? nameParts[0] : 0) * 1000000 +
        (nameParts.length > 1 ? nameParts[1] : 0) * 1000 +
        (nameParts.length > 2 ? nameParts[2] : 0);
    return (
      row: NativeReleaseRow(
        run: code == null ? run : code - 3000000,
        tag: tag,
        seq: 0,
        mandatory: true,
        apkUrl: apk,
        checksumUrl: sum,
        releaseUrl:
            json['html_url'] is String ? json['html_url'] as String : '',
        notes: body,
        channel: ReleaseChannel.flutter,
        versionCode: code ?? current + 1,
      ),
      versionCodeUnknown: code == null,
      reasonAr: null
    );
  }

  Future<CachedUpdateDownload?> cachedDownload(AppUpdateInfo update) {
    return _background.status(update);
  }

  /// Queues an app-specific Android DownloadManager job. The job survives
  /// Flutter process death and is resumed/reported when the app opens again.
  Future<CachedUpdateDownload> startBackgroundDownload(
      AppUpdateInfo update) async {
    _validateDownloadUrl(update.apkUrl);
    _validateDownloadUrl(update.checksumUrl);
    return _background.enqueue(update);
  }

  Future<CachedUpdateDownload?> refreshBackgroundDownload(
      AppUpdateInfo update) {
    return _background.status(update);
  }

  /// Starts a stalled download over: the stuck job is cleared first,
  /// because enqueue alone returns the existing active job unchanged and
  /// a member staring at a frozen progress bar would stay frozen.
  Future<CachedUpdateDownload> restartBackgroundDownload(
      AppUpdateInfo update) async {
    _validateDownloadUrl(update.apkUrl);
    _validateDownloadUrl(update.checksumUrl);
    await _background.clear(update);
    return _background.enqueue(update);
  }

  /// One install verification at a time, across instances: a double tap
  /// used to hash the whole APK twice and open the installer twice (and
  /// a checksum failure in one could clear the file under the other).
  /// The same update arriving again shares the running install; a
  /// different update is told to wait instead of racing it.
  static Future<void>? _installInFlight;
  static String? _installInFlightKey;

  /// Verifies the cached APK before opening Android's installer. Downloading
  /// and installing are deliberately separate user actions.
  Future<void> installCachedUpdate(AppUpdateInfo update) {
    // The checksum and versionCode are part of the identity: a corrected
    // release reusing the version and APK URL must not share an install
    // that is verifying against the old checksum.
    final key =
        '${update.version}\n${update.apkUrl}\n${update.checksumUrl}\n${update.versionCode}';
    final running = _installInFlight;
    if (running != null) {
      if (_installInFlightKey == key) return running;
      return Future<void>.error(StateError('UPDATE_INSTALL_IN_PROGRESS'));
    }
    final future = _installCachedUpdate(update);
    _installInFlight = future;
    _installInFlightKey = key;
    future.whenComplete(() {
      if (identical(_installInFlight, future)) {
        _installInFlight = null;
        _installInFlightKey = null;
      }
    }).ignore();
    return future;
  }

  /// Clearing a condemned download is best effort: if the native clear
  /// itself fails, the member must still hear why the file was condemned
  /// (checksum, identity), not a generic failure that hides the cause and
  /// invites tapping the same dead install again.
  Future<void> _clearQuietly(AppUpdateInfo update) async {
    try {
      await _background.clear(update);
    } catch (_) {}
  }

  Future<void> _installCachedUpdate(AppUpdateInfo update) async {
    _validateDownloadUrl(update.apkUrl);
    _validateDownloadUrl(update.checksumUrl);
    final CachedUpdateDownload? cached;
    try {
      cached = await _background.status(update);
    } catch (_) {
      throw StateError('UPDATE_STATUS_UNAVAILABLE');
    }
    // The ready file must be this update's download, not a leftover from
    // another version that a status read happened to surface.
    if (cached == null ||
        cached.version != update.version ||
        !cached.isReady ||
        cached.filePath == null) {
      throw StateError('UPDATE_DOWNLOAD_NOT_READY');
    }

    final apkFile = File(cached.filePath!);
    if (!await apkFile.exists()) {
      await _clearQuietly(update);
      throw StateError('UPDATE_DOWNLOAD_NOT_READY');
    }

    final expected = await _fetchExpectedChecksum(update.checksumUrl);
    final actual =
        (await sha256.bind(apkFile.openRead()).last).toString().toLowerCase();
    if (actual != expected) {
      await _clearQuietly(update);
      throw StateError('CHECKSUM_MISMATCH');
    }

    await _verifyApkIdentity(update, apkFile);

    final permissions = AppPermissionsService();
    if (!await permissions.requestInstallPackages()) {
      throw StateError('INSTALL_PERMISSION_REQUIRED');
    }
    await InstallApk().installApk(apkFile.path);
  }

  /// Kept for callers from older builds. New UI uses the two-step background
  /// API so closing the app never cancels the download.
  Future<void> downloadAndInstall(
    AppUpdateInfo update, {
    required void Function(int received, int total) onProgress,
  }) async {
    final state = await startBackgroundDownload(update);
    onProgress(state.received, state.total);
    if (!state.isReady) throw StateError('DOWNLOAD_STARTED_IN_BACKGROUND');
    await installCachedUpdate(update);
  }

  /// Fetches the expected checksum. A fetch that fails (offline, a server
  /// error, a timeout) is NOT a bad file: it throws CHECKSUM_FETCH_FAILED
  /// and the caller keeps the downloaded APK for a retry. Only a fetched
  /// checksum that does not match condemns the file.
  Future<String> _fetchExpectedChecksum(String url) async {
    final httpClient =
        createPinnedHttpClient(userAgent: 'QuizSpace-Mobile-Updater');
    try {
      final response = await getWithHttpsRedirects(
        httpClient,
        Uri.parse(url),
        headers: const {HttpHeaders.acceptHeader: 'text/plain'},
      );
      if (response.statusCode != HttpStatus.ok) {
        throw StateError('CHECKSUM_FETCH_FAILED');
      }
      // A checksum file is one hex line; anything larger is not a checksum
      // and must not be read into memory whole.
      final checksumText = await _readBodyCapped(response, maxBytes: 4096);
      final expected = parseExpectedChecksum(checksumText);
      if (expected == null) throw StateError('CHECKSUM_INVALID');
      return expected;
    } on StateError {
      rethrow;
    } on FormatException {
      // Oversized or undecodable body: the checksum that arrived is not
      // usable, but the downloaded file is not condemned by it.
      throw StateError('CHECKSUM_INVALID');
    } catch (_) {
      throw StateError('CHECKSUM_FETCH_FAILED');
    } finally {
      httpClient.close(force: true);
    }
  }

  /// Reads a response body up to [maxBytes]. Update metadata and checksums
  /// are small; an unbounded body from a trusted host is still a memory
  /// hazard, so reading stops and fails as malformed past the cap.
  Future<String> _readBodyCapped(HttpClientResponse response,
      {required int maxBytes}) async {
    // A declared length already past the cap is refused before a byte is
    // read; the streaming check below still guards a lying or absent one.
    if (response.contentLength > maxBytes) {
      throw const FormatException('Update response larger than expected');
    }
    final bytes = <int>[];
    final deadline = DateTime.now().add(const Duration(seconds: 10));
    await for (final chunk in response.timeout(const Duration(seconds: 10))) {
      if (DateTime.now().isAfter(deadline)) {
        throw TimeoutException('Update response took too long');
      }
      if (bytes.length + chunk.length > maxBytes) {
        throw const FormatException('Update response larger than expected');
      }
      bytes.addAll(chunk);
    }
    return utf8.decode(bytes);
  }

  void _validateDownloadUrl(String rawUrl) {
    if (!isTrustedUpdateUrl(rawUrl)) {
      throw StateError('UNTRUSTED_UPDATE_URL');
    }
  }

  /// The checksum proves the file matches what the checksum URL said; this
  /// proves the file is actually our app, signed by our certificate, at the
  /// version the release claimed. Checked natively from the APK archive
  /// itself, before the installer ever sees it. Fails closed: a platform
  /// that cannot answer does not get an install.
  Future<void> _verifyApkIdentity(AppUpdateInfo update, File apkFile) async {
    final Map<dynamic, dynamic>? identity;
    try {
      identity = await const MethodChannel('io.quizspace.mobile/update')
          .invokeMapMethod<dynamic, dynamic>('verifyApk', {'path': apkFile.path})
          .timeout(const Duration(seconds: 15));
    } catch (_) {
      // The platform could not answer — that condemns the check, not the
      // file. Keep the download and let the member retry, instead of
      // deleting a verified APK and forcing a full re-download.
      throw StateError('APK_IDENTITY_UNAVAILABLE');
    }
    if (identity == null) throw StateError('APK_IDENTITY_UNAVAILABLE');
    final checked = identity;
    // Every field is read defensively: a native answer with unexpected
    // types must fail closed as a bad identity, not escape as a
    // TypeError past the install error handling.
    List<String> digests(String key) {
      final raw = checked[key];
      if (raw is! List) return const [];
      return raw.map((value) => value.toString()).toList(growable: false);
    }

    String? text(String key) {
      final raw = checked[key];
      return raw is String ? raw : null;
    }

    final rawCode = checked['versionCode'];
    final int installedCode;
    try {
      installedCode = await currentVersionCode();
    } catch (_) {
      throw StateError('APK_IDENTITY_UNAVAILABLE');
    }
    final acceptable = apkIdentityAcceptable(
      archivePackage: text('packageName'),
      archiveSignerSha256: digests('sha256'),
      installedSignerSha256: digests('installedSha256'),
      expectedPackage: expectedPackageName,
      pinnedSignerSha256: releaseSigningCertificateSha256,
      archiveVersionCode: rawCode is num ? rawCode.toInt() : null,
      // 0 when the release never stated its code: identity then rests
      // on package, signer, the checksum already matched above, and a
      // code newer than the install — never on an invented number.
      expectedVersionCode: update.versionCode,
      installedVersionCode: installedCode,
      archiveVersionName: text('versionName'),
      expectedVersionName:
          update.channel == ReleaseChannel.flutter ? update.version : null,
    );
    if (!acceptable) {
      await _clearQuietly(update);
      throw StateError('APK_IDENTITY_FAILED');
    }
  }

  Future<({Map<String, dynamic>? data, String? reasonAr})> _getJsonObject(
      String url) async {
    final httpClient =
        createPinnedHttpClient(userAgent: 'QuizSpace-Mobile-Updater');
    try {
      final response = await getWithHttpsRedirects(
        httpClient,
        Uri.parse(url),
        headers: const {
          HttpHeaders.acceptHeader: 'application/vnd.github+json'
        },
        timeout: const Duration(seconds: 5),
      );
      if (response.statusCode != HttpStatus.ok) {
        return (
          data: null,
          reasonAr: updateCheckReasonAr(statusCode: response.statusCode)
        );
      }
      final decoded =
          jsonDecode(await _readBodyCapped(response, maxBytes: 1024 * 1024));
      if (decoded is! Map<String, dynamic>) {
        return (data: null, reasonAr: _reasonOf(const FormatException()));
      }
      return (data: decoded, reasonAr: null);
    } catch (error) {
      return (data: null, reasonAr: _reasonOf(error));
    } finally {
      httpClient.close(force: true);
    }
  }

  Future<({List<dynamic>? data, String? reasonAr})> _getJsonList(
      String url) async {
    final httpClient =
        createPinnedHttpClient(userAgent: 'QuizSpace-Mobile-Updater');
    try {
      final response = await getWithHttpsRedirects(
        httpClient,
        Uri.parse(url),
        headers: const {
          HttpHeaders.acceptHeader: 'application/vnd.github+json',
          'X-GitHub-Api-Version': '2022-11-28',
        },
        timeout: const Duration(seconds: 5),
      );
      if (response.statusCode != HttpStatus.ok) {
        return (
          data: null,
          reasonAr: updateCheckReasonAr(statusCode: response.statusCode)
        );
      }
      final body = await _readBodyCapped(response, maxBytes: 1024 * 1024);
      final decoded = jsonDecode(body);
      if (decoded is! List<dynamic>) {
        return (data: null, reasonAr: _reasonOf(const FormatException()));
      }
      return (data: decoded, reasonAr: null);
    } catch (error) {
      return (data: null, reasonAr: _reasonOf(error));
    } finally {
      httpClient.close(force: true);
    }
  }
}

/// Numeric version-name comparison. Every dotted part counts (a fourth
/// part used to be ignored, so 3.4.12.1 read as current against
/// 3.4.12.2), and a part's leading digits are its number, so a suffixed
/// part («12-beta») compares as 12 instead of collapsing to 0 and making
/// a newer release look older than the install.
///
/// A prerelease is older than its release: 3.4.12-beta used to compare
/// equal to 3.4.12, so an install on the beta was never offered the
/// finished build. Prerelease identifiers compare in order (numeric
/// ones numerically), and a `+build` suffix breaks a remaining tie, so
/// 3.4.12+12 is newer than 3.4.12+9. A leading `v` is not part of the
/// version.
int compareVersions(String left, String right) {
  // BigInt throughout: a part past int64 (`99999999999999999999.0`) used
  // to fail int.tryParse, collapse to 0, and make that release compare
  // older than every install.
  ({List<BigInt> core, List<String> prerelease, BigInt build}) parse(
      String raw) {
    var version = raw.trim();
    if (version.length > 1 &&
        (version.startsWith('v') || version.startsWith('V')) &&
        RegExp(r'^\d').hasMatch(version.substring(1))) {
      version = version.substring(1);
    }
    var build = BigInt.zero;
    final plus = version.indexOf('+');
    if (plus >= 0) {
      build = BigInt.tryParse(
              RegExp(r'^\d+').firstMatch(version.substring(plus + 1))?.group(0) ??
                  '') ??
          BigInt.zero;
      version = version.substring(0, plus);
    }
    var prerelease = const <String>[];
    final dash = version.indexOf('-');
    if (dash >= 0) {
      prerelease = version
          .substring(dash + 1)
          .split('.')
          .map((part) => part.trim())
          .where((part) => part.isNotEmpty)
          .toList(growable: false);
      version = version.substring(0, dash);
    }
    final core = version
        .split('.')
        .map((part) =>
            BigInt.tryParse(
                RegExp(r'^\d+').firstMatch(part.trim())?.group(0) ?? '') ??
            BigInt.zero)
        .toList(growable: false);
    return (core: core, prerelease: prerelease, build: build);
  }

  final a = parse(left);
  final b = parse(right);
  final length = a.core.length > b.core.length ? a.core.length : b.core.length;
  for (var index = 0; index < length; index++) {
    final comparison =
        (a.core.length > index ? a.core[index] : BigInt.zero)
            .compareTo(b.core.length > index ? b.core[index] : BigInt.zero);
    if (comparison != 0) return comparison;
  }
  if (a.prerelease.isEmpty != b.prerelease.isEmpty) {
    return a.prerelease.isEmpty ? 1 : -1;
  }
  final preLength = a.prerelease.length > b.prerelease.length
      ? a.prerelease.length
      : b.prerelease.length;
  for (var index = 0; index < preLength; index++) {
    if (index >= a.prerelease.length) return -1;
    if (index >= b.prerelease.length) return 1;
    final aPart = a.prerelease[index];
    final bPart = b.prerelease[index];
    final aNum = BigInt.tryParse(aPart);
    final bNum = BigInt.tryParse(bPart);
    final comparison = switch ((aNum, bNum)) {
      (final BigInt x, final BigInt y) => x.compareTo(y),
      // Numeric identifiers sort before alphanumeric ones (semver).
      (BigInt _, null) => -1,
      (null, BigInt _) => 1,
      _ => aPart.compareTo(bPart),
    };
    if (comparison != 0) return comparison;
  }
  return a.build.compareTo(b.build);
}
