import 'dart:async';

import 'package:flutter/services.dart';

import '../security/update_url_policy.dart';
import 'app_update_service.dart';

class CachedUpdateDownload {
  const CachedUpdateDownload({
    required this.version,
    required this.status,
    required this.received,
    required this.total,
    this.filePath,
    this.reason,
  });

  final String version;
  final CachedUpdateDownloadStatus status;
  final int received;
  final int total;
  final String? filePath;
  final int? reason;

  /// Complete means the whole file arrived: a «complete» row whose byte
  /// count is still short of the total is a truncated download, not a
  /// ready install (the checksum would only condemn it later, after the
  /// member was told it was ready).
  bool get isReady =>
      status == CachedUpdateDownloadStatus.complete &&
      filePath != null &&
      filePath!.isNotEmpty &&
      (total <= 0 || received >= total);
  bool get isActive => status == CachedUpdateDownloadStatus.pending || status == CachedUpdateDownloadStatus.running || status == CachedUpdateDownloadStatus.paused;

  double? get progress => total > 0 ? (received / total).clamp(0, 1).toDouble() : null;

  /// Why DownloadManager paused or failed, in Arabic the member can act
  /// on. Reason codes are Android's: paused 1–4, failed 1000–1009.
  String? get reasonAr {
    if (status == CachedUpdateDownloadStatus.paused) {
      return switch (reason) {
        1 => 'التنزيل واقف مؤقتًا وهيكمل لوحده.',
        2 => 'التنزيل مستني الشبكة ترجع.',
        3 => 'التنزيل مستني Wi-Fi.',
        _ => 'التنزيل واقف مؤقتًا من نظام الهاتف.',
      };
    }
    if (status == CachedUpdateDownloadStatus.failed) {
      return switch (reason) {
        1006 => 'مساحة التخزين مش كفاية لتنزيل التحديث. فضّي مساحة وجرّب تاني.',
        1007 => 'وحدة التخزين مش متاحة دلوقتي. جرّب تاني.',
        1002 || 1004 => 'السيرفر قطع التنزيل. جرّب تاني.',
        1008 => 'التنزيل ما قدرش يكمل من مكانه. نزّله من جديد.',
        1001 || 1009 => 'في مشكلة في ملف التنزيل على الجهاز. نزّله من جديد.',
        _ => 'التنزيل فشل. جرّب تاني.',
      };
    }
    return null;
  }

  factory CachedUpdateDownload.fromMap(Map<dynamic, dynamic> map) {
    final rawStatus = (map['status'] ?? 'unknown').toString().trim().toLowerCase();
    return CachedUpdateDownload(
      version: _asVersion(map['version']),
      status: CachedUpdateDownloadStatus.values.firstWhere(
        (value) => value.name == rawStatus,
        orElse: () => CachedUpdateDownloadStatus.unknown,
      ),
      received: _asInt(map['received']),
      total: _asInt(map['total']),
      // Trimmed, not just trim-checked: a padded path handed to File()
      // does not exist, and the install path would clear a good download.
      filePath: (map['filePath'] ?? '').toString().trim().isEmpty
          ? null
          : (map['filePath'] ?? '').toString().trim(),
      reason: map['reason'] == null ? null : _asInt(map['reason']),
    );
  }

  /// A version that arrives as a number (a native run, 200) must read as
  /// «200», not «200.0»: the state is matched against the update's version
  /// string, and a mismatch makes a finished download invisible.
  static String _asVersion(dynamic value) {
    if (value is num && value.isFinite && value == value.truncateToDouble()) {
      return value.toInt().toString();
    }
    return (value ?? '').toString().trim();
  }

  static int _asInt(dynamic value) {
    // A non-finite number is not a byte count; converting it throws, and
    // a malformed native answer must read as unknown, not crash the poll.
    if (value is num && !value.isFinite) return 0;
    final parsed = value is num ? value.toInt() : int.tryParse(value?.toString() ?? '') ?? 0;
    // Byte counts are never negative; a native -1 («unknown») shown raw
    // reads as a broken download instead of an unknown size.
    return parsed < 0 ? 0 : parsed;
  }
}

enum CachedUpdateDownloadStatus { none, pending, running, paused, complete, failed, unknown }

class BackgroundUpdateDownloadService {
  BackgroundUpdateDownloadService({Duration channelTimeout = const Duration(seconds: 15)})
      : _channelTimeout = channelTimeout;

  static const _channel = MethodChannel('io.quizspace.mobile/update');

  /// A native call that never answers must not hold the update card (or
  /// the install button) forever.
  final Duration _channelTimeout;

  /// One enqueue per update at a time, across instances: a double tap (or
  /// the gate and the settings row together) used to queue two
  /// DownloadManager jobs for the same APK. Callers arriving mid-enqueue
  /// share the running one's answer; a later call, after it settled,
  /// enqueues afresh (a retry after failure still works).
  static final _enqueueInFlight = <String, Future<CachedUpdateDownload>>{};

  Future<CachedUpdateDownload?> status(AppUpdateInfo update) async {
    final result = await _channel
        .invokeMethod<dynamic>('status', {'version': update.version}).timeout(_channelTimeout);
    if (result is! Map) return null;
    final state = CachedUpdateDownload.fromMap(result);
    return state.version == update.version ? state : null;
  }

  Future<CachedUpdateDownload> enqueue(AppUpdateInfo update) {
    final key = '${update.version}\n${update.apkUrl}';
    final running = _enqueueInFlight[key];
    if (running != null) return running;
    final future = _enqueue(update);
    _enqueueInFlight[key] = future;
    future.whenComplete(() {
      if (identical(_enqueueInFlight[key], future)) _enqueueInFlight.remove(key);
    }).ignore();
    return future;
  }

  /// The URL as the native bridge's allowlist expects it. The Dart
  /// allowlist compares the owner/repository segments without case, but
  /// the native one compares the path as written, so a stored URL with
  /// different capitalisation passed here and was refused there as
  /// untrusted — a mandatory card whose download could never start.
  /// Canonicalising those two segments (GitHub treats them without case)
  /// makes the two allowlists agree.
  static String canonicalUpdateUrl(String rawUrl) {
    final uri = Uri.tryParse(rawUrl.trim());
    if (uri == null || uri.host.toLowerCase() != 'github.com') return rawUrl;
    final segments = uri.pathSegments;
    if (segments.length < 3 ||
        segments[0].toLowerCase() != 'badawy-cloud' ||
        segments[1].toLowerCase() != 'quizspace' ||
        segments[2].toLowerCase() != 'releases') {
      return rawUrl;
    }
    return uri
        .replace(pathSegments: [
          'badawy-cloud',
          'QuizSpace',
          'releases',
          ...segments.skip(3),
        ])
        .toString();
  }

  Future<CachedUpdateDownload> _enqueue(AppUpdateInfo update) async {
    // The version becomes part of a file name; anything path-like in it
    // (a malformed tag) must not turn into directories on disk.
    final safeVersion = update.version.replaceAll(RegExp(r'[^A-Za-z0-9._-]'), '_');
    final result = await _channel.invokeMethod<dynamic>('enqueue', {
      'version': update.version,
      'url': canonicalUpdateUrl(update.apkUrl),
      'fileName': 'quizspace-update-$safeVersion.apk',
      'extraHosts': updateExtraHosts.toList(growable: false),
    }).timeout(_channelTimeout);
    if (result is! Map) throw StateError('BACKGROUND_DOWNLOAD_UNAVAILABLE');
    return CachedUpdateDownload.fromMap(result);
  }

  Future<void> clear(AppUpdateInfo update) async {
    await _channel
        .invokeMethod<void>('clear', {'version': update.version}).timeout(_channelTimeout);
  }
}
