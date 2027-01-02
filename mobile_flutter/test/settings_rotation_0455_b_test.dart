import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shorebird_code_push/shorebird_code_push.dart';

import 'package:quizspace_mobile/services/app_icon_service.dart';
import 'package:quizspace_mobile/services/app_update_service.dart';
import 'package:quizspace_mobile/services/background_download_service.dart';
import 'package:quizspace_mobile/services/native_release_policy.dart';
import 'package:quizspace_mobile/services/shorebird_patch_service.dart';

const _apkUrl =
    'https://github.com/badawy-cloud/QuizSpace/releases/download/flutter-v3.4.13/quizspace-flutter.apk';
const _checksumUrl = '$_apkUrl.sha256';
const _updateChannel = MethodChannel('io.quizspace.mobile/update');
const _iconChannel = MethodChannel(AppIconService.channelName);

AppUpdateInfo _update(String version) => AppUpdateInfo(
      version: version,
      tagName: 'flutter-v$version',
      apkUrl: _apkUrl,
      checksumUrl: _checksumUrl,
      releaseUrl: '',
      notes: '',
      buildNumber: 13,
      channel: ReleaseChannel.flutter,
      versionCode: 3001013,
    );

NativeReleaseRow _row({
  int versionCode = 3001013,
  int seq = 1,
  bool mandatory = false,
  ReleaseChannel channel = ReleaseChannel.flutter,
}) =>
    NativeReleaseRow(
      run: versionCode - 3000000,
      tag: 'flutter-v3.4.13',
      seq: seq,
      mandatory: mandatory,
      apkUrl: _apkUrl,
      checksumUrl: _checksumUrl,
      channel: channel,
      versionCode: versionCode,
    );

void _mockChannel(
  MethodChannel channel,
  Future<dynamic>? Function(MethodCall call)? handler,
) {
  TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      .setMockMethodCallHandler(channel, handler);
}

class _FakeUpdater implements ShorebirdUpdater {
  _FakeUpdater(this.statuses);

  final List<UpdateStatus> statuses;
  Completer<UpdateStatus>? gate;
  int checks = 0;
  int updates = 0;

  @override
  bool get isAvailable => true;

  @override
  Future<UpdateStatus> checkForUpdate({UpdateTrack? track}) {
    checks++;
    final pending = gate;
    if (pending != null) return pending.future;
    return Future<UpdateStatus>.value(statuses.removeAt(0));
  }

  @override
  Future<void> update({UpdateTrack? track}) async {
    updates++;
  }

  @override
  Future<Patch?> readCurrentPatch() async => null;

  @override
  Future<Patch?> readNextPatch() async => null;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  tearDown(() {
    _mockChannel(_updateChannel, null);
    _mockChannel(_iconChannel, null);
  });

  group('native release policy', () {
    test('duplicated rows count as one release, not three behind', () {
      final decision = decideUpdate(
        installedVersionCode: 3001012,
        releases: [_row(seq: 1), _row(seq: 2), _row(seq: 3)],
      );
      expect(decision.kind, UpdateKind.optional);
      expect(decision.behind, 1);
      expect(decision.latest?.seq, 3);
    });

    test('mandatory on any duplicate copy stays mandatory', () {
      final decision = decideUpdate(
        installedVersionCode: 3001012,
        releases: [_row(seq: 1, mandatory: true), _row(seq: 2)],
      );
      expect(decision.kind, UpdateKind.mandatory);
      expect(decision.behind, 1);
    });

    test('three distinct newer releases still force the update', () {
      final decision = decideUpdate(
        installedVersionCode: 3001012,
        releases: [
          _row(versionCode: 3001013),
          _row(versionCode: 3001014),
          _row(versionCode: 3001015),
        ],
      );
      expect(decision.kind, UpdateKind.mandatory);
      expect(decision.behind, 3);
    });

    test('a row whose versionCode is in the other channel range is not offered',
        () {
      final decision = decideUpdate(
        installedVersionCode: 3000012,
        releases: [
          _row(
            versionCode: 3001013,
            mandatory: true,
            channel: ReleaseChannel.native,
          ),
        ],
      );
      expect(decision.kind, UpdateKind.none);
      expect(decision.latest, isNull);
    });

    test('fallback: an optional cached row cannot force the update', () {
      final optional = decideFallbackUpdate(
        installedVersionCode: 3001012,
        releases: [_row()],
        cachedMandatory: _row(mandatory: false),
      );
      expect(optional.kind, UpdateKind.optional);

      final forced = decideFallbackUpdate(
        installedVersionCode: 3001012,
        releases: [_row()],
        cachedMandatory: _row(mandatory: true),
      );
      expect(forced.kind, UpdateKind.mandatory);
    });

    test('fromJson refuses unknown channels and impossible numbers', () {
      Map<String, dynamic> json() => <String, dynamic>{
            'run': 1013,
            'tag': 'flutter-v3.4.13',
            'seq': 1,
            'mandatory': false,
            'apk_url': _apkUrl,
            'checksum_url': _checksumUrl,
            'channel': 'flutter',
            'version_code': 3001013,
          };
      expect(NativeReleaseRow.fromJson(json()).channel, ReleaseChannel.flutter);
      expect(
        () => NativeReleaseRow.fromJson(json()..['channel'] = 'beta'),
        throwsFormatException,
      );
      expect(
        () => NativeReleaseRow.fromJson(json()..['run'] = 0),
        throwsFormatException,
      );
      expect(
        () => NativeReleaseRow.fromJson(json()..['version_code'] = 0),
        throwsFormatException,
      );
    });
  });

  group('background download state', () {
    test('a truncated complete download is not ready; the path is trimmed',
        () {
      final truncated = CachedUpdateDownload.fromMap(<dynamic, dynamic>{
        'version': '3.4.13',
        'status': 'complete',
        'received': 5,
        'total': 10,
        'filePath': ' /tmp/update.apk ',
      });
      expect(truncated.filePath, '/tmp/update.apk');
      expect(truncated.isReady, isFalse);

      final whole = CachedUpdateDownload.fromMap(<dynamic, dynamic>{
        'version': '3.4.13',
        'status': 'complete',
        'received': 10,
        'total': 10,
        'filePath': '/tmp/update.apk',
      });
      expect(whole.isReady, isTrue);
    });

    test('negative byte counts read as unknown, not as negative progress', () {
      final state = CachedUpdateDownload.fromMap(<dynamic, dynamic>{
        'version': '3.4.13',
        'status': 'running',
        'received': -3,
        'total': -1,
      });
      expect(state.received, 0);
      expect(state.total, 0);
      expect(state.progress, isNull);
    });

    test('concurrent enqueues share one native job; the file name is safe',
        () async {
      final gate = Completer<Map<String, Object?>>();
      var calls = 0;
      String? fileName;
      _mockChannel(_updateChannel, (call) async {
        calls++;
        fileName = (call.arguments as Map)['fileName'] as String?;
        if (calls == 1) return gate.future;
        return <String, Object?>{
          'version': '3.4.13/../../x',
          'status': 'pending',
          'received': 0,
          'total': 0,
        };
      });
      final update = _update('3.4.13/../../x');
      final first = BackgroundUpdateDownloadService().enqueue(update);
      final second = BackgroundUpdateDownloadService().enqueue(update);
      await Future<void>.delayed(const Duration(milliseconds: 10));
      expect(calls, 1);
      expect(fileName, 'quizspace-update-3.4.13_.._.._x.apk');

      gate.complete(<String, Object?>{
        'version': '3.4.13/../../x',
        'status': 'pending',
        'received': 0,
        'total': 0,
      });
      await first;
      await second;

      // After it settles, a fresh enqueue really enqueues (retry works).
      await BackgroundUpdateDownloadService().enqueue(update);
      expect(calls, 2);
    });

    test('a native call that never answers times out', () async {
      _mockChannel(
        _updateChannel,
        (call) => Completer<Map<String, Object?>>().future,
      );
      final service = BackgroundUpdateDownloadService(
        channelTimeout: const Duration(milliseconds: 30),
      );
      await expectLater(
        service.status(_update('3.4.13')),
        throwsA(isA<TimeoutException>()),
      );
    });
  });

  group('app icon', () {
    test('a deferred automatic switch is not recorded as applied', () async {
      SharedPreferences.setMockInitialValues(<String, Object>{
        'app_icon_auto': true,
        'app_icon_variant': 'winter',
      });
      final calls = <String>[];
      _mockChannel(_iconChannel, (call) async {
        calls.add(call.method);
        if (call.method == 'getCurrentIcon') return 'winter';
        return true;
      });
      await AppIconService().applyAutoOnLaunch(today: DateTime(2027, 7, 15));
      expect(calls, contains('setAutoIcon'));
      final prefs = await SharedPreferences.getInstance();
      // Still winter: the switch only lands when the app leaves the
      // screen, so the next launch must ask again if it never did.
      expect(prefs.getString('app_icon_variant'), 'winter');
    });

    test('an already-current icon is recorded, healing a stale choice',
        () async {
      SharedPreferences.setMockInitialValues(<String, Object>{
        'app_icon_auto': true,
        'app_icon_variant': 'winter',
      });
      final calls = <String>[];
      _mockChannel(_iconChannel, (call) async {
        calls.add(call.method);
        if (call.method == 'getCurrentIcon') return 'summer';
        return true;
      });
      await AppIconService().applyAutoOnLaunch(today: DateTime(2027, 7, 15));
      expect(calls, isNot(contains('setAutoIcon')));
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString('app_icon_variant'), 'summer');
    });

    test('an unknown native icon id falls back to the remembered choice',
        () async {
      SharedPreferences.setMockInitialValues(<String, Object>{
        'app_icon_variant': 'spring',
      });
      _mockChannel(_iconChannel, (call) async => 'future_icon');
      expect(await AppIconService().currentVariant(), AppIconVariant.spring);
    });

    test('manual picks apply in tap order, never interleaved', () async {
      SharedPreferences.setMockInitialValues(<String, Object>{
        'app_icon_auto': true,
      });
      final gate = Completer<bool>();
      final applied = <String>[];
      _mockChannel(_iconChannel, (call) async {
        if (call.method != 'setIcon') return true;
        final variant = (call.arguments as Map)['variant'] as String;
        applied.add(variant);
        if (applied.length == 1) return gate.future;
        return true;
      });
      final service = AppIconService();
      final first = service.selectManually(AppIconVariant.winter);
      final second = service.selectManually(AppIconVariant.summer);
      await Future<void>.delayed(const Duration(milliseconds: 10));
      expect(applied, <String>['winter']);
      gate.complete(true);
      expect(await first, isTrue);
      expect(await second, isTrue);
      expect(applied, <String>['winter', 'summer']);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString('app_icon_variant'), 'summer');
      expect(prefs.getBool('app_icon_auto'), isFalse);
    });
  });

  group('shorebird patch check', () {
    test('a caller timeout does not start a parallel second download',
        () async {
      final updater = _FakeUpdater(<UpdateStatus>[])
        ..gate = Completer<UpdateStatus>();
      final service = ShorebirdPatchService(
        updater: updater,
        checkTimeout: const Duration(milliseconds: 30),
      );
      await expectLater(
        service.checkAndDownload(),
        throwsA(isA<TimeoutException>()),
      );
      final second = service.checkAndDownload();
      expect(updater.checks, 1);
      updater.gate!.complete(UpdateStatus.upToDate);
      await expectLater(second, completion(isFalse));
    });

    test('still outdated after downloading is a failure, not «no patch»',
        () async {
      final updater = _FakeUpdater(<UpdateStatus>[
        UpdateStatus.outdated,
        UpdateStatus.outdated,
        UpdateStatus.outdated,
      ]);
      final service = ShorebirdPatchService(updater: updater);
      await expectLater(
        service.checkAndDownload(),
        throwsA(isA<StateError>()),
      );
      expect(updater.updates, 2);
    });

    test('outdated then restartRequired reports a waiting patch', () async {
      final updater = _FakeUpdater(<UpdateStatus>[
        UpdateStatus.outdated,
        UpdateStatus.restartRequired,
      ]);
      expect(await ShorebirdPatchService(updater: updater).checkAndDownload(), isTrue);
      expect(updater.updates, 1);
    });
  });

  group('app update install', () {
    test('a double tap shares one install verification', () async {
      final gate = Completer<Map<String, Object?>>();
      var statusCalls = 0;
      _mockChannel(_updateChannel, (call) async {
        statusCalls++;
        return gate.future;
      });
      final service = AppUpdateService();
      final first = service.installCachedUpdate(_update('3.4.13'));
      final second = service.installCachedUpdate(_update('3.4.13'));
      final firstExpect = expectLater(
        first,
        throwsA(
          isA<StateError>().having(
            (error) => error.message,
            'message',
            'UPDATE_DOWNLOAD_NOT_READY',
          ),
        ),
      );
      final secondExpect = expectLater(second, throwsA(isA<StateError>()));
      await Future<void>.delayed(const Duration(milliseconds: 10));
      expect(statusCalls, 1);
      gate.complete(<String, Object?>{
        'version': '3.4.13',
        'status': 'running',
        'received': 1,
        'total': 10,
      });
      await firstExpect;
      await secondExpect;

      // Settled: a retry verifies afresh instead of replaying the failure.
      await expectLater(
        service.installCachedUpdate(_update('3.4.13')),
        throwsA(isA<StateError>()),
      );
      expect(statusCalls, 2);
    });

    test('a different update cannot race an install already running',
        () async {
      final gate = Completer<Map<String, Object?>>();
      _mockChannel(_updateChannel, (call) async => gate.future);
      final service = AppUpdateService();
      final first = service.installCachedUpdate(_update('3.4.13'));
      final firstExpect = expectLater(first, throwsA(isA<StateError>()));
      await expectLater(
        service.installCachedUpdate(_update('3.4.14')),
        throwsA(
          isA<StateError>().having(
            (error) => error.message,
            'message',
            'UPDATE_INSTALL_IN_PROGRESS',
          ),
        ),
      );
      gate.complete(<String, Object?>{
        'version': '3.4.13',
        'status': 'running',
        'received': 1,
        'total': 10,
      });
      await firstExpect;
    });

    test('version comparison counts every part and suffixed numbers', () {
      expect(compareVersions('3.4.12.1', '3.4.12.2'), isNegative);
      expect(compareVersions('3.4.12', '3.4.12.0'), 0);
      expect(compareVersions('3.4.13-beta', '3.4.12'), isPositive);
      expect(compareVersions('3.4.9', '3.4.12'), isNegative);
    });

    test('install error copy does not call a started download a failure', () {
      expect(
        updateInstallErrorAr('DOWNLOAD_STARTED_IN_BACKGROUND'),
        contains('بدأ تنزيل'),
      );
      expect(
        updateInstallErrorAr('APK_IDENTITY_UNAVAILABLE'),
        contains('لسه موجود'),
      );
      expect(
        updateInstallErrorAr('UPDATE_INSTALL_IN_PROGRESS'),
        contains('شغال'),
      );
    });
  });
}
