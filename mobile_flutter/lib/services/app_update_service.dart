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
        releaseUrl: row.releaseUrl,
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
    final assets = (json['assets'] as List<dynamic>? ?? const [])
        .whereType<Map<String, dynamic>>()
        .toList(growable: false);
    String? assetUrl(String name) {
      for (final asset in assets) {
        if (asset['name'] == name && asset['browser_download_url'] is String) {
          return asset['browser_download_url'] as String;
        }
      }
      return null;
    }

    final tagName = json['tag_name'] as String? ?? '';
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
      releaseUrl: json['html_url'] as String? ?? '',
      notes: json['body'] as String? ?? '',
      buildNumber: run,
      versionCode: 3000000 + run,
    );
  }

  static int? parseRunFromTag(String tag) {
    final match = RegExp(r'^native-uat-(\d+)$').firstMatch(tag.trim());
    return match == null ? null : int.tryParse(match.group(1)!);
  }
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
      'UNTRUSTED_UPDATE_URL' =>
        'رابط التحديث غير موثوق. نزّل النسخة من صفحة التحميل في المتصفح.',
      _ => 'تعذر بدء تثبيت التحديث. جرّب تاني.',
    };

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
  Future<UpdateCheckResult> checkForUpdateDetailed() async {
    if (!Platform.isAndroid) return const UpdateCheckResult.upToDate();
    final current = await currentVersionCode();
    if (current < 3000000) return const UpdateCheckResult.upToDate();
    try {
      return await _checkNow(current).timeout(const Duration(seconds: 12));
    } on TimeoutException {
      final cached = await _cachedMandatory(current);
      if (cached != null) return UpdateCheckResult.update(cached);
      return UpdateCheckResult.unknown(updateCheckReasonAr(timedOut: true));
    }
  }

  Future<UpdateCheckResult> _checkNow(int current) async {
    final channel = channelOfVersionCode(current);

    final table = await _readReleaseTable();
    if (table.rows != null) {
      final decision = decideUpdate(installedVersionCode: current, releases: table.rows!);
      final info = await _finish(decision.latest, decision.kind, current,
          behind: decision.behind, authoritative: true);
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
    if (github.rows != null) {
      if (github.rows!.isEmpty) {
        // GitHub seeing nothing newer is not proof the cached mandatory
        // update went away; only the table can clear it.
        final cached = await _cachedMandatory(current);
        return cached == null
            ? const UpdateCheckResult.upToDate()
            : UpdateCheckResult.update(cached);
      }
      final decision = decideFallbackUpdate(
        installedVersionCode: current,
        releases: github.rows!,
        cachedMandatory: await _cachedMandatoryRow(current),
      );
      final info = await _finish(decision.latest, decision.kind, current,
          behind: decision.behind, authoritative: false);
      return info == null
          ? const UpdateCheckResult.upToDate()
          : UpdateCheckResult.update(info);
    }

    final cached = await _cachedMandatory(current);
    if (cached != null) return UpdateCheckResult.update(cached);
    return UpdateCheckResult.unknown(
        github.reasonAr ?? table.reasonAr ?? updateCheckReasonAr());
  }

  Future<AppUpdateInfo?> _finish(NativeReleaseRow? latest, UpdateKind kind, int current,
      {int behind = 0, required bool authoritative}) async {
    final prefs = await SharedPreferences.getInstance();
    if (latest == null || kind == UpdateKind.none) {
      if (shouldClearCachedMandatory(authoritative: authoritative, kind: kind)) {
        await prefs.remove(_cacheKey);
      }
      return null;
    }
    final info = AppUpdateInfo.fromRow(latest,
        mandatory: kind == UpdateKind.mandatory, releasesBehind: behind);
    if (info.mandatory) {
      await prefs.setString(_cacheKey, jsonEncode(info.toCacheJson()));
    } else if (shouldClearCachedMandatory(authoritative: authoritative, kind: kind)) {
      await prefs.remove(_cacheKey);
    }
    return info;
  }

  Future<AppUpdateInfo?> _cachedMandatory(int current) async {
    final row = await _cachedMandatoryRow(current);
    return row == null ? null : AppUpdateInfo.fromRow(row, mandatory: true);
  }

  Future<NativeReleaseRow?> _cachedMandatoryRow(int current) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_cacheKey);
      if (raw == null) return null;
      final row = NativeReleaseRow.fromJson(jsonDecode(raw) as Map<String, dynamic>);
      if (row.channel != channelOfVersionCode(current) || row.versionCode <= current) {
        await prefs.remove(_cacheKey);
        return null;
      }
      return row;
    } catch (_) {
      return null;
    }
  }

  /// Asks the sync function to register any release GitHub has that the table
  /// lacks (best effort, a failure only means the table may be a little behind),
  /// then reads the table. Null means the table could not be read.
  Future<({List<NativeReleaseRow>? rows, String? reasonAr})> _readReleaseTable() async {
    try {
      final client = Supabase.instance.client;
      try {
        await client.functions.invoke('sync-native-releases').timeout(const Duration(seconds: 3));
      } catch (_) {}
      final data = await client
          .from('app_releases')
          .select('run,tag,seq,mandatory,apk_url,checksum_url,release_url,notes,channel,version_code')
          .order('run', ascending: false)
          .limit(200)
          .timeout(const Duration(seconds: 5));
      final rows = <NativeReleaseRow>[];
      for (final entry in data) {
        try {
          rows.add(NativeReleaseRow.fromJson(Map<String, dynamic>.from(entry)));
        } on FormatException {
          continue;
        }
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
    final text = error.toString();
    final status = RegExp(r'\b(401|403|404|429|5\d\d)\b').firstMatch(text)?.group(1);
    if (status != null) return updateCheckReasonAr(statusCode: int.parse(status));
    if (text.contains('SocketException') || text.contains('Failed host lookup')) {
      return updateCheckReasonAr(offline: true);
    }
    return updateCheckReasonAr();
  }

  /// GitHub fallback for the installed build's own channel. Uses the tag list, not
  /// the releases list: that list is newest-first by date and the web wrapper's
  /// releases push every other release off its first page. Returns the releases
  /// newer than the install, or null when GitHub cannot be read.
  Future<({List<NativeReleaseRow>? rows, String? reasonAr})> _readGithubReleases(
      ReleaseChannel channel, int current) async {
    try {
      final prefix = channel == ReleaseChannel.flutter ? 'flutter-v' : 'native-uat-';
      final refs = await _getJsonList(
          'https://api.github.com/repos/badawy-cloud/QuizSpace/git/matching-refs/tags/$prefix');
      if (refs.data == null) {
        return (rows: null, reasonAr: refs.reasonAr ?? updateCheckReasonAr());
      }
      final installedName = (await PackageInfo.fromPlatform()).version;
      // Only tags newer than the install are fetched, and they are fetched
      // together: one slow release used to hold every tag behind it.
      final tags = <String>[];
      for (final ref in refs.data!) {
        if (ref is! Map<String, dynamic>) continue;
        final tag = (ref['ref'] as String? ?? '').replaceFirst('refs/tags/', '');
        if (channel == ReleaseChannel.native) {
          final run = AppUpdateInfo.parseRunFromTag(tag);
          if (run == null || run <= current - 3000000) continue;
        } else {
          final name = RegExp(r'^flutter-v(\d+\.\d+\.\d+)$').firstMatch(tag)?.group(1);
          if (name == null || compareVersions(name, installedName) <= 0) continue;
        }
        tags.add(tag);
      }
      final fetched = await Future.wait(
          tags.map((tag) => _githubReleaseRow(channel, current, tag)));
      return (
        rows: fetched.whereType<NativeReleaseRow>().toList(growable: false),
        reasonAr: null
      );
    } catch (error) {
      return (rows: null, reasonAr: _reasonOf(error));
    }
  }

  /// One GitHub release as a row, or null when it cannot be offered (draft,
  /// missing assets, untrusted URLs, a failed read of that one tag).
  Future<NativeReleaseRow?> _githubReleaseRow(
      ReleaseChannel channel, int current, String tag) async {
    final release = await _getJsonObject(
        'https://api.github.com/repos/badawy-cloud/QuizSpace/releases/tags/$tag');
    if (release.data == null || release.data!['draft'] == true) return null;
    final json = release.data!;
    if (channel == ReleaseChannel.native) {
      final run = AppUpdateInfo.parseRunFromTag(tag);
      if (run == null) return null;
      try {
        final info = AppUpdateInfo.fromNativeRelease(json);
        return NativeReleaseRow(
            run: run,
            tag: tag,
            seq: 0,
            mandatory: true,
            apkUrl: info.apkUrl,
            checksumUrl: info.checksumUrl,
            releaseUrl: info.releaseUrl,
            notes: info.notes);
      } on FormatException {
        return null;
      }
    }
    final assets = (json['assets'] as List<dynamic>? ?? const [])
        .whereType<Map<String, dynamic>>();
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
    if (apk == null || sum == null) return null;
    if (!isTrustedUpdateUrl(apk) || !isTrustedUpdateUrl(sum)) return null;
    final marker =
        RegExp(r'versionCode:\s*(\d{7})').firstMatch(json['body'] as String? ?? '');
    // The version name decided it is newer; the code only has to sort above the install.
    final code = int.tryParse(marker?.group(1) ?? '') ?? current + 1;
    return NativeReleaseRow(
      run: code - 3000000,
      tag: tag,
      seq: 0,
      mandatory: true,
      apkUrl: apk,
      checksumUrl: sum,
      releaseUrl: json['html_url'] as String? ?? '',
      notes: json['body'] as String? ?? '',
      channel: ReleaseChannel.flutter,
      versionCode: code > current ? code : current + 1,
    );
  }

  Future<CachedUpdateDownload?> cachedDownload(AppUpdateInfo update) {
    return _background.status(update);
  }

  /// Queues an app-specific Android DownloadManager job. The job survives
  /// Flutter process death and is resumed/reported when the app opens again.
  Future<CachedUpdateDownload> startBackgroundDownload(AppUpdateInfo update) async {
    _validateDownloadUrl(update.apkUrl);
    _validateDownloadUrl(update.checksumUrl);
    return _background.enqueue(update);
  }

  Future<CachedUpdateDownload?> refreshBackgroundDownload(AppUpdateInfo update) {
    return _background.status(update);
  }

  /// Verifies the cached APK before opening Android's installer. Downloading
  /// and installing are deliberately separate user actions.
  Future<void> installCachedUpdate(AppUpdateInfo update) async {
    _validateDownloadUrl(update.apkUrl);
    _validateDownloadUrl(update.checksumUrl);
    final cached = await _background.status(update);
    if (cached == null || !cached.isReady || cached.filePath == null) {
      throw StateError('UPDATE_DOWNLOAD_NOT_READY');
    }

    final apkFile = File(cached.filePath!);
    if (!await apkFile.exists()) {
      await _background.clear(update);
      throw StateError('UPDATE_DOWNLOAD_NOT_READY');
    }

    final expected = await _fetchExpectedChecksum(update.checksumUrl);
    final actual = (await sha256.bind(apkFile.openRead()).last).toString().toLowerCase();
    if (actual != expected) {
      await _background.clear(update);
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
    final httpClient = createPinnedHttpClient(userAgent: 'QuizSpace-Mobile-Updater');
    try {
      final request = await httpClient
          .getUrl(Uri.parse(url))
          .timeout(const Duration(seconds: 10));
      request.headers.set(HttpHeaders.acceptHeader, 'text/plain');
      final response =
          await request.close().timeout(const Duration(seconds: 10));
      if (response.statusCode != HttpStatus.ok) {
        throw StateError('CHECKSUM_FETCH_FAILED');
      }
      final checksumText = await response
          .transform(utf8.decoder)
          .join()
          .timeout(const Duration(seconds: 10));
      final expected = RegExp(r'\b[a-fA-F0-9]{64}\b')
          .firstMatch(checksumText)
          ?.group(0)
          ?.toLowerCase();
      if (expected == null) throw StateError('CHECKSUM_INVALID');
      return expected;
    } on StateError {
      rethrow;
    } catch (_) {
      throw StateError('CHECKSUM_FETCH_FAILED');
    } finally {
      httpClient.close(force: true);
    }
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
    Map<dynamic, dynamic>? identity;
    try {
      identity = await const MethodChannel('io.quizspace.mobile/update')
          .invokeMapMethod<dynamic, dynamic>('verifyApk', {'path': apkFile.path});
    } catch (_) {
      identity = null;
    }
    List<String> digests(String key) => (identity?[key] as List<dynamic>? ?? const [])
        .map((value) => value.toString())
        .toList(growable: false);
    final acceptable = identity != null &&
        apkIdentityAcceptable(
          archivePackage: identity['packageName'] as String?,
          archiveSignerSha256: digests('sha256'),
          installedSignerSha256: digests('installedSha256'),
          expectedPackage: expectedPackageName,
          pinnedSignerSha256: releaseSigningCertificateSha256,
          archiveVersionCode: (identity['versionCode'] as num?)?.toInt(),
          expectedVersionCode: update.versionCode,
        );
    if (!acceptable) {
      await _background.clear(update);
      throw StateError('APK_IDENTITY_FAILED');
    }
  }

  Future<({Map<String, dynamic>? data, String? reasonAr})> _getJsonObject(
      String url) async {
    final httpClient = createPinnedHttpClient(userAgent: 'QuizSpace-Mobile-Updater');
    try {
      final request = await httpClient
          .getUrl(Uri.parse(url))
          .timeout(const Duration(seconds: 5));
      request.headers.set(HttpHeaders.acceptHeader, 'application/vnd.github+json');
      final response =
          await request.close().timeout(const Duration(seconds: 5));
      if (response.statusCode != HttpStatus.ok) {
        return (
          data: null,
          reasonAr: updateCheckReasonAr(statusCode: response.statusCode)
        );
      }
      final decoded = jsonDecode(await response
          .transform(utf8.decoder)
          .join()
          .timeout(const Duration(seconds: 5)));
      return (
        data: decoded is Map<String, dynamic> ? decoded : null,
        reasonAr: null
      );
    } catch (error) {
      return (data: null, reasonAr: _reasonOf(error));
    } finally {
      httpClient.close(force: true);
    }
  }

  Future<({List<dynamic>? data, String? reasonAr})> _getJsonList(
      String url) async {
    final httpClient = createPinnedHttpClient(userAgent: 'QuizSpace-Mobile-Updater');
    try {
      final request = await httpClient
          .getUrl(Uri.parse(url))
          .timeout(const Duration(seconds: 5));
      request.headers.set(HttpHeaders.acceptHeader, 'application/vnd.github+json');
      request.headers.set('X-GitHub-Api-Version', '2022-11-28');
      final response =
          await request.close().timeout(const Duration(seconds: 5));
      if (response.statusCode != HttpStatus.ok) {
        return (
          data: null,
          reasonAr: updateCheckReasonAr(statusCode: response.statusCode)
        );
      }
      final body = await response
          .transform(utf8.decoder)
          .join()
          .timeout(const Duration(seconds: 5));
      final decoded = jsonDecode(body);
      return (data: decoded is List<dynamic> ? decoded : null, reasonAr: null);
    } catch (error) {
      return (data: null, reasonAr: _reasonOf(error));
    } finally {
      httpClient.close(force: true);
    }
  }
}

int compareVersions(String left, String right) {
  final a = left.split('.').map((part) => int.tryParse(part) ?? 0).toList();
  final b = right.split('.').map((part) => int.tryParse(part) ?? 0).toList();
  for (var index = 0; index < 3; index++) {
    final comparison = (a.length > index ? a[index] : 0).compareTo(b.length > index ? b[index] : 0);
    if (comparison != 0) return comparison;
  }
  return 0;
}
