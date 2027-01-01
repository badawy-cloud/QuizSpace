import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:path_provider/path_provider.dart';

import '../models/parity_depth3b_models.dart' show qsAbsoluteAssetUrl;
import '../security/pinned_http.dart';

/// A photo that is fetched once and kept on disk.
///
/// [NetworkImage] only holds decoded bytes in memory, so every cold start
/// downloaded every avatar again. That is the data he was paying for without
/// asking. A URL seen once is now read from the cache directory on the next
/// launch, and the network is only touched when the file is missing.
///
/// The cache is bounded: [PhotoCache.maxBytes] caps it, oldest files go first,
/// and a different app version starts from an empty directory so a release can
/// never inherit files written by an older build.
class CachedPhoto extends ImageProvider<CachedPhoto> {
  const CachedPhoto(this.url, {this.scale = 1.0});

  final String url;
  final double scale;

  @override
  Future<CachedPhoto> obtainKey(ImageConfiguration configuration) =>
      SynchronousFuture<CachedPhoto>(this);

  @override
  ImageStreamCompleter loadImage(CachedPhoto key, ImageDecoderCallback decode) {
    return MultiFrameImageStreamCompleter(
      codec: _load(key, decode),
      scale: key.scale,
      debugLabel: key.url,
      informationCollector: () =>
          <DiagnosticsNode>[DiagnosticsProperty<String>('URL', key.url)],
    );
  }

  Future<ui.Codec> _load(CachedPhoto key, ImageDecoderCallback decode) async {
    final bytes = await PhotoCache.instance.read(key.url);
    if (bytes != null) {
      try {
        return await decode(await ui.ImmutableBuffer.fromUint8List(bytes));
      } catch (_) {
        // A truncated or half-written file is not an image: drop it and fetch.
        await PhotoCache.instance.discard(key.url);
      }
    }
    final fetched = await PhotoCache.instance.fetch(key.url);
    try {
      return await decode(await ui.ImmutableBuffer.fromUint8List(fetched));
    } catch (_) {
      // A 200 that is not an image must not stay cached: every cold
      // start would re-read it, fail, and refetch it forever.
      await PhotoCache.instance.discard(key.url);
      rethrow;
    }
  }

  @override
  bool operator ==(Object other) =>
      other is CachedPhoto && other.url == url && other.scale == scale;

  @override
  int get hashCode => Object.hash(url, scale);

  @override
  String toString() => 'CachedPhoto("$url")';
}

/// Hosts a photo may be fetched from: the site itself (preset avatars and
/// covers), Supabase storage (uploads), and Google's avatar/storage hosts
/// (Google sign-in photos). All are served under the pinned authorities.
///
/// A photo URL is user-controlled data — anyone can put a URL in their
/// profile — so the app fetches https only, from these hosts only, through
/// the pinned client only. There is no plain-client fallback: that fallback
/// is exactly what would let a hostile or intercepted host answer instead.
/// A URL outside the list simply does not load, and the drawn placeholder
/// stands in its place.
bool isAllowedPhotoUrl(String rawUrl) {
  final uri = Uri.tryParse(rawUrl.trim());
  if (uri == null || uri.scheme != 'https' || uri.userInfo.isNotEmpty) {
    return false;
  }
  if (uri.hasPort && uri.port != 443) return false;
  final host = uri.host.toLowerCase();
  return host == 'quiz-space.live' ||
      host == 'www.quiz-space.live' ||
      host.endsWith('.supabase.co') ||
      host.endsWith('.googleusercontent.com') ||
      host == 'storage.googleapis.com' ||
      host.endsWith('.firebasestorage.app');
}

/// Disk cache behind [CachedPhoto].
class PhotoCache {
  PhotoCache._();

  static final PhotoCache instance = PhotoCache._();

  /// Cap on the whole directory. Avatars are small, so this holds thousands.
  static const int maxBytes = 40 * 1024 * 1024;

  /// Files older than this are dropped even when the cap is not reached.
  static const Duration maxAge = Duration(days: 60);

  static const String _versionFile = '.app-version';

  final Map<String, Future<Uint8List>> _inFlight =
      <String, Future<Uint8List>>{};

  /// The one directory open for this process, shared by every caller.
  /// Memoizing the future (not just the result) means concurrent first
  /// reads cannot each run the version check — which deletes files —
  /// over each other, and the check itself runs once per process.
  Future<Directory>? _directoryFuture;

  /// Approximate bytes on disk, learned at each trim and grown by each
  /// store. Null until the first trim of the process measures it.
  /// Overwrites and discards only ever leave it high, which trims a
  /// little early — never late past the cap.
  int? _approxBytes;
  int _savesSinceTrim = 0;

  /// Bytes stored while a trim is listing, so its measured total —
  /// which may have passed those files by — does not undercount them.
  int _storedDuringTrim = 0;
  Future<void>? _trimInFlight;

  /// Trim at most every this many stores while under the cap, so a
  /// burst of avatars does not list and stat the whole directory for
  /// every single photo. Over the cap, a trim runs at once.
  static const int _trimEverySaves = 32;

  Future<Directory> _directory() {
    final existing = _directoryFuture;
    if (existing != null) return existing;
    final future = _openDirectory();
    _directoryFuture = future;
    // A failed open is not cached: the next caller retries instead of
    // inheriting one bad launch moment for the whole process.
    future.then<void>((_) {}, onError: (_) {
      if (identical(_directoryFuture, future)) _directoryFuture = null;
    });
    return future;
  }

  Future<Directory> _openDirectory() async {
    final base = await getApplicationCacheDirectory();
    final dir = Directory('${base.path}/photos');
    if (!dir.existsSync()) await dir.create(recursive: true);
    await _resetForVersion(dir);
    return dir;
  }

  /// A new build starts clean, so nothing written by an older app version can
  /// outlive it.
  Future<void> _resetForVersion(Directory dir) async {
    String stamp;
    try {
      final info = await PackageInfo.fromPlatform();
      stamp = '${info.version}+${info.buildNumber}';
    } catch (_) {
      stamp = 'unknown';
    }
    final marker = File('${dir.path}/$_versionFile');
    String? current;
    try {
      if (marker.existsSync()) current = marker.readAsStringSync().trim();
    } catch (_) {
      current = null;
    }
    if (current == stamp) return;
    await for (final entity in dir.list(followLinks: false)) {
      if (entity.path.endsWith(_versionFile)) continue;
      try {
        await entity.delete(recursive: true);
      } catch (_) {
        // A file in use is not worth failing the launch over.
      }
    }
    try {
      await marker.writeAsString(stamp, flush: false);
    } catch (_) {
      // Best effort: without the marker the next launch just trims again.
    }
  }

  File _fileFor(Directory dir, String url) =>
      File('${dir.path}/${_keyFor(url)}.img');

  /// FNV-1a over the URL plus its length: stable across runs and platforms,
  /// unlike String.hashCode, and short enough for a file name.
  static String _keyFor(String url) {
    var hash = 0x811c9dc5;
    for (final unit in url.codeUnits) {
      hash = (hash ^ unit) & 0xffffffff;
      hash = (hash * 0x01000193) & 0xffffffff;
    }
    return '${hash.toRadixString(16).padLeft(8, '0')}_${url.length}';
  }

  /// The cached bytes for [url], or null when it has never been stored.
  Future<Uint8List?> read(String rawUrl) async {
    try {
      // Resolve exactly as fetch does: site-relative preset paths
      // were stored under the absolute URL and read under the raw
      // one, so they never hit the cache and re-downloaded on every
      // cold start.
      final url = qsAbsoluteAssetUrl(rawUrl);
      final dir = await _directory();
      final file = _fileFor(dir, url);
      if (!file.existsSync()) return null;
      final bytes = await file.readAsBytes();
      if (bytes.isEmpty) {
        await file.delete();
        return null;
      }
      return bytes;
    } catch (_) {
      return null;
    }
  }

  Future<void> discard(String rawUrl) async {
    try {
      final dir = await _directory();
      final file = _fileFor(dir, qsAbsoluteAssetUrl(rawUrl));
      if (file.existsSync()) await file.delete();
    } catch (_) {
      // Nothing to do: a stale file is dropped by the trim.
    }
  }

  /// Fetches [url] once even when several widgets ask at the same time.
  /// Site-relative preset paths (what the web stores) resolve against the
  /// site origin first, so a preset avatar set on the web renders here.
  Future<Uint8List> fetch(String rawUrl) {
    final url = qsAbsoluteAssetUrl(rawUrl);
    final existing = _inFlight[url];
    if (existing != null) return existing;
    final future = _download(url);
    _inFlight[url] = future;
    future.whenComplete(() => _inFlight.remove(url)).ignore();
    return future;
  }

  Future<Uint8List> _download(String url) async {
    final uri = Uri.tryParse(url);
    if (uri == null || !isAllowedPhotoUrl(url)) {
      throw ArgumentError.value(url, 'url', 'photo URL is not allowed');
    }
    final client = createPinnedHttpPackageClient();
    try {
      final response =
          await client.get(uri).timeout(const Duration(seconds: 20));
      if (response.statusCode != 200 || response.bodyBytes.isEmpty) {
        throw NetworkImageLoadException(
            statusCode: response.statusCode, uri: uri);
      }
      // A photo URL is user-controlled: an allowed host can still
      // serve an enormous file, and buffering/caching it unbounded
      // fills the disk the trim is supposed to bound.
      if (response.bodyBytes.length > 8 * 1024 * 1024) {
        throw NetworkImageLoadException(
            statusCode: response.statusCode, uri: uri);
      }
      await _store(url, response.bodyBytes);
      return response.bodyBytes;
    } finally {
      client.close();
    }
  }

  Future<void> _store(String url, Uint8List bytes) async {
    try {
      final dir = await _directory();
      await _fileFor(dir, url).writeAsBytes(bytes, flush: false);
      final approx = _approxBytes;
      if (approx != null) _approxBytes = approx + bytes.length;
      if (_trimInFlight != null) _storedDuringTrim += bytes.length;
      _savesSinceTrim++;
      // Listing and stat-ing the whole directory after every avatar
      // cost more than the photos. Trim when the approximate size is
      // over the cap, every _trimEverySaves stores (which also sweeps
      // expired files), or once to learn the size this process.
      if (approx == null ||
          _approxBytes! > maxBytes ||
          _savesSinceTrim >= _trimEverySaves) {
        await _trim(dir);
      }
    } catch (_) {
      // The photo is already in memory; a failed write only costs a refetch.
    }
  }

  /// One trim at a time; concurrent stores over the cap share it.
  Future<void> _trim(Directory dir) {
    final existing = _trimInFlight;
    if (existing != null) return existing;
    final future = _trimNow(dir);
    _trimInFlight = future;
    future.whenComplete(() {
      if (identical(_trimInFlight, future)) _trimInFlight = null;
    }).ignore();
    return future;
  }

  Future<void> _trimNow(Directory dir) async {
    _storedDuringTrim = 0;
    // Size and modified time are captured once, here: the sort below
    // used to statSync both files on every comparison.
    final files = <({File file, int size, DateTime modified})>[];
    final now = DateTime.now();
    var total = 0;
    await for (final entity in dir.list(followLinks: false)) {
      if (entity is! File) continue;
      if (entity.path.endsWith(_versionFile)) continue;
      try {
        final stat = await entity.stat();
        if (now.difference(stat.modified) > maxAge) {
          await entity.delete();
          continue;
        }
        total += stat.size;
        files.add((file: entity, size: stat.size, modified: stat.modified));
      } catch (_) {
        // Vanished mid-listing: nothing to trim.
      }
    }
    if (total > maxBytes) {
      files.sort((a, b) => a.modified.compareTo(b.modified));
      for (final entry in files) {
        if (total <= maxBytes * 0.8) break;
        try {
          await entry.file.delete();
          total -= entry.size;
        } catch (_) {
          // Already gone; its bytes stay counted, so the next trim
          // re-measures rather than trusting this total.
        }
      }
    }
    // Files stored during the listing may already be in [total];
    // counting them again only trims a little early next time.
    _approxBytes = total + _storedDuringTrim;
    _savesSinceTrim = 0;
  }

  /// Drops everything. Exposed for tests and for a "free up space" action.
  @visibleForTesting
  Future<void> clear() async {
    try {
      final dir = await _directory();
      await for (final entity in dir.list(followLinks: false)) {
        if (entity.path.endsWith(_versionFile)) continue;
        try {
          await entity.delete(recursive: true);
        } catch (_) {
          // Keep going: one locked file must not stop the rest.
        }
      }
      _approxBytes = 0;
      _savesSinceTrim = 0;
    } catch (_) {
      // Nothing cached, or the size is unknown again: re-measure on
      // the next store rather than trusting a stale approximation.
      _approxBytes = null;
    }
  }
}
