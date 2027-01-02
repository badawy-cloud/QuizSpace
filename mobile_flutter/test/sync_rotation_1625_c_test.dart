// Sync rotation 16:25 (agent C), second pass over connectivity +
// photo cache.
//
// Defects pinned here:
// - A stopped ConnectivityService was resurrected by a queued
//   re-probe or a late traffic report, republishing a stale
//   online/offline answer and ticking a force-flush.
// - PhotoCache keyed files by 32-bit FNV-1a (collisions show one
//   member another's photo) and by raw URL spelling (the same
//   photo downloaded once per spelling).
// - Cache reads enforced neither expiry nor the size cap; both
//   waited for a trim that only stores trigger. Eviction tracked
//   download day, so a daily-used avatar expired under its owner.
// - Downloads buffered the whole body before the size check and
//   let the client follow redirects off the allow-list.
// - Stores wrote the final file directly, so a concurrent read
//   or a kill mid-write left a truncated entry; trim ignored
//   debris (old-format files, stale temp files, squatting dirs).
import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quizspace_mobile/data/photo_cache.dart';
import 'package:quizspace_mobile/services/connectivity_service.dart';

Future<void> _settle() =>
    Future<void>.delayed(const Duration(milliseconds: 30));

void main() {
  group('ConnectivityService stop', () {
    test('traffic reports after stop do not resurrect state', () async {
      final service = ConnectivityService(probe: () async => true);
      service.start();
      await service.checkNow();
      expect(service.isOnline, isTrue);

      service.stop();
      service.reportOnline();
      expect(service.online.value, isNull);
      expect(service.trafficConfirmedOnline, isFalse);
      expect(service.trafficOnlineTick.value, 0,
          reason: 'no force-flush tick from a stopped service');
      service.reportOffline();
      expect(service.online.value, isNull);
      expect(service.isOffline, isFalse);
    });

    test('checkNow after stop does not probe', () async {
      var probes = 0;
      final service = ConnectivityService(probe: () async {
        probes++;
        return true;
      });
      service.start();
      await service.checkNow();
      expect(probes, 1);

      service.stop();
      expect(await service.checkNow(), isFalse);
      expect(probes, 1);
      expect(service.online.value, isNull);
    });

    test('a re-probe queued before stop never runs after it', () async {
      final gates = <Completer<bool>>[];
      final service = ConnectivityService(probe: () {
        final gate = Completer<bool>();
        gates.add(gate);
        return gate.future;
      });
      service.start();
      expect(gates, hasLength(1));
      // Make probe 1 stale, then queue the explicit re-check.
      service.reportOffline();
      final checked = service.checkNow();
      service.stop();

      gates[0].complete(true);
      await _settle();
      expect(gates, hasLength(1),
          reason: 'the queued re-probe must not fire after stop');
      expect(await checked, isFalse);
      expect(service.online.value, isNull);

      // Restart still works and probes afresh.
      service.start();
      expect(gates, hasLength(2));
      gates[1].complete(true);
      await service.checkNow();
      expect(service.isOnline, isTrue);
      service.stop();
    });

    test('never-started service still answers one-shot checks', () async {
      final service = ConnectivityService(probe: () async => false);
      expect(await service.checkNow(), isFalse);
      expect(service.isOffline, isTrue);
      service.reportOnline();
      expect(service.isOnline, isTrue);
      service.stop();
    });
  });

  group('PhotoCache keys and allow-list', () {
    test('key is a full SHA-256, distinct per URL and query', () {
      final a = PhotoCache.cacheKeyFor('https://quiz-space.live/a.png');
      expect(a, matches(RegExp(r'^[0-9a-f]{64}$')));
      expect(
          PhotoCache.cacheKeyFor('https://quiz-space.live/b.png'), isNot(a));
      expect(
          PhotoCache.cacheKeyFor('https://quiz-space.live/a.png?token=1'),
          isNot(a),
          reason: 'signed URLs must not share an entry');
      expect(
          PhotoCache.cacheKeyFor('https://quiz-space.live/a.png?token=2'),
          isNot(
              PhotoCache.cacheKeyFor('https://quiz-space.live/a.png?token=1')));
    });

    test('spellings of the same photo share one key', () {
      final base = PhotoCache.cacheKeyFor('https://quiz-space.live/a.png');
      for (final spelling in <String>[
        'HTTPS://QUIZ-SPACE.LIVE/a.png',
        'https://quiz-space.live:443/a.png',
        'https://quiz-space.live./a.png',
        'https://quiz-space.live/a.png#fragment',
        '  https://quiz-space.live/a.png  ',
        'https://quiz-space.live/x/../a.png',
      ]) {
        expect(PhotoCache.cacheKeyFor(spelling), base, reason: spelling);
      }
    });

    test('trailing-dot host is allowed, lookalikes still are not', () {
      expect(isAllowedPhotoUrl('https://quiz-space.live./a.png'), isTrue);
      expect(isAllowedPhotoUrl('https://quiz-space.live.evil.example/a.png'),
          isFalse);
      expect(isAllowedPhotoUrl('https://evilquiz-space.live/a.png'), isFalse);
    });
  });

  group('PhotoCache.collectCapped', () {
    test('collects up to the cap exactly', () async {
      final bytes = await PhotoCache.collectCapped(
          Stream<List<int>>.fromIterable(<List<int>>[
            <int>[1, 2],
            <int>[3],
          ]),
          3);
      expect(bytes, <int>[1, 2, 3]);
    });

    test('returns null past the cap and stops consuming', () async {
      var produced = 0;
      Stream<List<int>> body() async* {
        for (var i = 0; i < 100; i++) {
          produced++;
          yield <int>[i, i, i, i];
        }
      }

      final bytes = await PhotoCache.collectCapped(body(), 10);
      expect(bytes, isNull);
      expect(produced, lessThan(10),
          reason: 'the subscription is cancelled, not drained');
    });
  });

  group('PhotoCache on disk', () {
    late Directory tempDir;
    late Directory photosDir;
    final cache = PhotoCache.instance;

    File seeded(String url, List<int> bytes, {Duration? age}) {
      final file =
          File('${photosDir.path}/${PhotoCache.cacheKeyFor(url)}.img');
      file.writeAsBytesSync(bytes);
      if (age != null) {
        file.setLastModifiedSync(DateTime.now().subtract(age));
      }
      return file;
    }

    setUpAll(() async {
      TestWidgetsFlutterBinding.ensureInitialized();
      tempDir = await Directory.systemTemp.createTemp('photo_cache_test');
      photosDir = Directory('${tempDir.path}/photos');
      const pathChannel = MethodChannel('plugins.flutter.io/path_provider');
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(pathChannel, (call) async => tempDir.path);
      const infoChannel =
          MethodChannel('dev.fluttercommunity.plus/package_info');
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
              infoChannel,
              (call) async => <String, dynamic>{
                    'appName': 'QuizSpace',
                    'packageName': 'quizspace',
                    'version': '1.0.0',
                    'buildNumber': '1',
                    'buildSignature': '',
                    'installerStore': '',
                  });
    });

    setUp(() async {
      await cache.clear();
    });

    tearDownAll(() async {
      await tempDir.delete(recursive: true);
    });

    test('store then read round-trips, leaving no temp file', () async {
      const url = 'https://quiz-space.live/avatar.png';
      await cache.debugStore(url, Uint8List.fromList(<int>[9, 8, 7]));
      expect(await cache.read(url), <int>[9, 8, 7]);
      final names = photosDir
          .listSync()
          .map((e) => e.path.split('/').last)
          .where((n) => n != '.app-version')
          .toList();
      expect(names, <String>['${PhotoCache.cacheKeyFor(url)}.img']);
    });

    test('expired entry is a miss on read and is deleted', () async {
      const url = 'https://quiz-space.live/old.png';
      final file = seeded(url, <int>[1, 2, 3],
          age: PhotoCache.maxAge + const Duration(days: 1));
      expect(await cache.read(url), isNull);
      expect(file.existsSync(), isFalse);
    });

    test('oversize entry is a miss on read and is deleted', () async {
      const url = 'https://quiz-space.live/huge.png';
      final file = seeded(
          url, List<int>.filled(PhotoCache.maxPhotoBytes + 1, 0));
      expect(await cache.read(url), isNull);
      expect(file.existsSync(), isFalse);
    });

    test('read refreshes last-used time at most daily', () async {
      const url = 'https://quiz-space.live/daily.png';
      final file =
          seeded(url, <int>[4, 5], age: const Duration(days: 2));
      expect(await cache.read(url), <int>[4, 5]);
      final touched = file.lastModifiedSync();
      expect(DateTime.now().difference(touched),
          lessThan(const Duration(minutes: 1)),
          reason: 'eviction/expiry now track last use');

      // A fresh entry is not rewritten on every read.
      final recent = DateTime.now().subtract(const Duration(hours: 1));
      file.setLastModifiedSync(recent);
      expect(await cache.read(url), <int>[4, 5]);
      // Filesystem timestamps carry second precision here.
      expect(file.lastModifiedSync().difference(recent).inSeconds.abs(),
          lessThan(2));
    });

    test('trim sweeps debris but keeps fresh temp files', () async {
      // Old-format orphan from the previous key scheme.
      final orphan = File('${photosDir.path}/deadbeef_42.img')
        ..writeAsBytesSync(<int>[1]);
      // A directory squatting where a cache file would go.
      final squatter = Directory('${photosDir.path}/squatter')
        ..createSync();
      File('${squatter.path}/inner').writeAsBytesSync(<int>[1]);
      // Stale temp write vs one another isolate may still own.
      final staleTmp = File('${photosDir.path}/x.1.0.tmp')
        ..writeAsBytesSync(<int>[1]);
      staleTmp.setLastModifiedSync(
          DateTime.now().subtract(const Duration(hours: 1)));
      final freshTmp = File('${photosDir.path}/y.1.0.tmp')
        ..writeAsBytesSync(<int>[1]);

      // Stores trim on a cadence (every 32) once the size is
      // known, so 32 stores guarantee one trim pass.
      for (var i = 0; i < 32; i++) {
        await cache.debugStore('https://quiz-space.live/p$i.png',
            Uint8List.fromList(<int>[i]));
      }

      expect(orphan.existsSync(), isFalse);
      expect(squatter.existsSync(), isFalse);
      expect(staleTmp.existsSync(), isFalse);
      expect(freshTmp.existsSync(), isTrue,
          reason: 'a fresh temp file may be a live write');
    });
  });
}
