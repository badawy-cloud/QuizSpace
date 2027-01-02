import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shorebird_code_push/shorebird_code_push.dart';

import 'package:quizspace_mobile/services/app_update_service.dart';
import 'package:quizspace_mobile/services/background_download_service.dart';
import 'package:quizspace_mobile/services/native_release_policy.dart';
import 'package:quizspace_mobile/services/shorebird_patch_service.dart';
import 'package:quizspace_mobile/widgets/update_gate.dart';

const _apkUrl =
    'https://github.com/badawy-cloud/QuizSpace/releases/download/flutter-v3.4.13/quizspace-flutter.apk';
const _checksumUrl = '$_apkUrl.sha256';
const _updateChannel = MethodChannel('io.quizspace.mobile/update');

AppUpdateInfo _info({bool mandatory = true, String notes = ''}) =>
    AppUpdateInfo(
      version: '3.4.13',
      tagName: 'flutter-v3.4.13',
      apkUrl: _apkUrl,
      checksumUrl: _checksumUrl,
      releaseUrl:
          'https://github.com/badawy-cloud/QuizSpace/releases/tag/flutter-v3.4.13',
      notes: notes,
      buildNumber: 1013,
      mandatory: mandatory,
      channel: ReleaseChannel.flutter,
      versionCode: 3001013,
    );

Map<String, dynamic> _rowJson() => <String, dynamic>{
      'run': 1013,
      'tag': 'flutter-v3.4.13',
      'seq': 1,
      'mandatory': true,
      'apk_url': _apkUrl,
      'checksum_url': _checksumUrl,
      'channel': 'flutter',
      'version_code': 3001013,
    };

Map<String, dynamic> _nativeRelease({
  bool draft = false,
  bool prerelease = false,
  String assetState = 'uploaded',
  int assetSize = 100,
}) =>
    <String, dynamic>{
      'tag_name': 'native-uat-200',
      'draft': draft,
      'prerelease': prerelease,
      'html_url':
          'https://github.com/badawy-cloud/QuizSpace/releases/tag/native-uat-200',
      'body': 'إصلاح: شيء',
      'assets': [
        {
          'name': 'quizspace-native-uat-200.apk',
          'state': assetState,
          'size': assetSize,
          'browser_download_url':
              'https://github.com/badawy-cloud/QuizSpace/releases/download/native-uat-200/quizspace-native-uat-200.apk',
        },
        {
          'name': 'quizspace-native-uat-200.apk.sha256',
          'state': 'uploaded',
          'size': 90,
          'browser_download_url':
              'https://github.com/badawy-cloud/QuizSpace/releases/download/native-uat-200/quizspace-native-uat-200.apk.sha256',
        },
      ],
    };

class _WedgedUpdater implements ShorebirdUpdater {
  Completer<UpdateStatus>? gate;
  int checks = 0;

  @override
  bool get isAvailable => true;

  @override
  Future<UpdateStatus> checkForUpdate({UpdateTrack? track}) {
    checks++;
    final pending = gate;
    if (pending != null) return pending.future;
    return Future<UpdateStatus>.value(UpdateStatus.upToDate);
  }

  @override
  Future<void> update({UpdateTrack? track}) async {}

  @override
  Future<Patch?> readCurrentPatch() async => null;

  @override
  Future<Patch?> readNextPatch() async => null;
}

class _GateService extends AppUpdateService {
  _GateService(this.info, {this.download});

  final AppUpdateInfo info;
  final CachedUpdateDownload? download;
  int restarts = 0;

  @override
  Future<UpdateCheckResult> checkForUpdateDetailed() async =>
      UpdateCheckResult.update(info);

  @override
  Future<CachedUpdateDownload?> cachedDownload(AppUpdateInfo update) async =>
      download;

  @override
  Future<CachedUpdateDownload?> refreshBackgroundDownload(
          AppUpdateInfo update) async =>
      download;

  @override
  Future<CachedUpdateDownload> restartBackgroundDownload(
      AppUpdateInfo update) async {
    restarts++;
    return CachedUpdateDownload(
      version: update.version,
      status: CachedUpdateDownloadStatus.running,
      received: 0,
      total: 100,
    );
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_updateChannel, null);
  });

  group('cached mandatory update', () {
    test('the mandatory flag survives the cache round trip and still forces',
        () {
      final row = NativeReleaseRow.fromJson(_info().toCacheJson());
      expect(row.mandatory, isTrue);
      final decision = decideFallbackUpdate(
        installedVersionCode: 3001012,
        releases: [row],
        cachedMandatory: row,
      );
      expect(decision.kind, UpdateKind.mandatory);
    });

    test('an optional update round trips as optional', () {
      final row =
          NativeReleaseRow.fromJson(_info(mandatory: false).toCacheJson());
      expect(row.mandatory, isFalse);
    });
  });

  group('release row parsing', () {
    test('wrong-typed fields are malformed, never silently optional', () {
      expect(NativeReleaseRow.fromJson(_rowJson()).mandatory, isTrue);
      expect(
        () => NativeReleaseRow.fromJson(_rowJson()..['mandatory'] = 'true'),
        throwsFormatException,
      );
      expect(
        () => NativeReleaseRow.fromJson(_rowJson()..['mandatory'] = 1),
        throwsFormatException,
      );
      expect(
        () => NativeReleaseRow.fromJson(_rowJson()..['run'] = '1013'),
        throwsFormatException,
      );
      expect(
        () => NativeReleaseRow.fromJson(_rowJson()..['notes'] = 42),
        throwsFormatException,
      );
    });

    test('fractional numbers are malformed, not truncated', () {
      expect(
        () =>
            NativeReleaseRow.fromJson(_rowJson()..['version_code'] = 3001013.9),
        throwsFormatException,
      );
      expect(
        () => NativeReleaseRow.fromJson(_rowJson()..['seq'] = -1),
        throwsFormatException,
      );
    });

    test('a tag that is not this channel\'s version name is malformed', () {
      expect(
        () => NativeReleaseRow.fromJson(_rowJson()..['tag'] = 'garbage'),
        throwsFormatException,
      );
      expect(
        () => NativeReleaseRow.fromJson(_rowJson()..remove('tag')),
        throwsFormatException,
      );
      final native = _rowJson()
        ..['channel'] = 'native'
        ..['run'] = 200
        ..['tag'] = 'native-uat-201'
        ..['version_code'] = 3000200;
      expect(() => NativeReleaseRow.fromJson(native), throwsFormatException);
    });
  });

  group('version comparison', () {
    test('a prerelease is older than its release', () {
      expect(compareVersions('3.4.12-beta', '3.4.12'), isNegative);
      expect(compareVersions('3.4.12', '3.4.12-beta'), isPositive);
      expect(compareVersions('3.4.13-beta', '3.4.12'), isPositive);
      expect(compareVersions('3.4.12-beta.2', '3.4.12-beta.10'), isNegative);
      expect(compareVersions('3.4.12-alpha', '3.4.12-beta'), isNegative);
    });

    test('build numbers and a leading v', () {
      expect(compareVersions('3.4.12+12', '3.4.12+9'), isPositive);
      expect(compareVersions('v3.4.12', '3.4.12'), 0);
      expect(compareVersions('3.4.9', '3.4.12'), isNegative);
    });
  });

  group('GitHub release metadata', () {
    test('drafts and prereleases are never offered', () {
      expect(AppUpdateInfo.fromNativeRelease(_nativeRelease()).version, '200');
      expect(
        () => AppUpdateInfo.fromNativeRelease(_nativeRelease(draft: true)),
        throwsFormatException,
      );
      expect(
        () =>
            AppUpdateInfo.fromNativeRelease(_nativeRelease(prerelease: true)),
        throwsFormatException,
      );
    });

    test('an asset still uploading, or empty, is not offered', () {
      expect(
        () => AppUpdateInfo.fromNativeRelease(
            _nativeRelease(assetState: 'starter')),
        throwsFormatException,
      );
      expect(
        () => AppUpdateInfo.fromNativeRelease(_nativeRelease(assetSize: 0)),
        throwsFormatException,
      );
    });

    test('malformed assets and tag types are FormatExceptions', () {
      expect(
        () => AppUpdateInfo.fromNativeRelease(
            _nativeRelease()..['assets'] = 'nope'),
        throwsFormatException,
      );
      expect(
        () => AppUpdateInfo.fromNativeRelease(
            _nativeRelease()..['tag_name'] = 200),
        throwsFormatException,
      );
    });

    test('the versionCode marker must be exact and unambiguous', () {
      expect(parseVersionCodeMarker('notes\nversionCode: 3001013'), 3001013);
      expect(parseVersionCodeMarker('versionCode: 30010123'), isNull);
      expect(
        parseVersionCodeMarker('versionCode: 3001013\nversionCode: 3001014'),
        isNull,
      );
      expect(parseVersionCodeMarker('no marker'), isNull);
    });

    test('an ambiguous checksum body is unusable, not first-wins', () {
      final a = 'a' * 64;
      final b = 'b' * 64;
      expect(parseExpectedChecksum('$a  quizspace-flutter.apk'), a);
      expect(parseExpectedChecksum('$a\n$a'), a);
      expect(parseExpectedChecksum('$a\n$b'), isNull);
      expect(parseExpectedChecksum('not a checksum'), isNull);
    });
  });

  group('shorebird patch check', () {
    test('a wedged check frees the shared slot at the hard cap', () async {
      final updater = _WedgedUpdater()..gate = Completer<UpdateStatus>();
      final service = ShorebirdPatchService(
        updater: updater,
        checkTimeout: const Duration(milliseconds: 10),
        hardTimeout: const Duration(milliseconds: 40),
      );
      await expectLater(
        service.checkAndDownload(),
        throwsA(isA<TimeoutException>()),
      );
      expect(updater.checks, 1);
      // Past the hard cap the next caller starts a fresh check instead of
      // joining the hung one for the life of the process.
      await Future<void>.delayed(const Duration(milliseconds: 60));
      updater.gate = null;
      expect(await service.checkAndDownload(), isFalse);
      expect(updater.checks, 2);
    });
  });

  group('background download state', () {
    test('malformed native values read as unknown, never crash', () {
      final state = CachedUpdateDownload.fromMap(<dynamic, dynamic>{
        'version': 200,
        'status': ' Complete ',
        'received': double.nan,
        'total': double.infinity,
        'filePath': ' /tmp/update.apk ',
        'reason': double.nan,
      });
      expect(state.version, '200');
      expect(state.status, CachedUpdateDownloadStatus.complete);
      expect(state.received, 0);
      expect(state.total, 0);
      expect(state.reason, 0);
    });

    test('the enqueue URL is canonicalised for the native allowlist',
        () async {
      Map<dynamic, dynamic>? captured;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(_updateChannel, (call) async {
        captured = call.arguments as Map<dynamic, dynamic>;
        return <String, Object?>{
          'version': '3.4.99',
          'status': 'pending',
          'received': 0,
          'total': 0,
        };
      });
      final update = AppUpdateInfo(
        version: '3.4.99',
        tagName: 'flutter-v3.4.99',
        apkUrl:
            'https://github.com/BADAWY-CLOUD/Quizspace/Releases/download/flutter-v3.4.99/quizspace-flutter.apk',
        checksumUrl: _checksumUrl,
        releaseUrl: '',
        notes: '',
        buildNumber: 1099,
        channel: ReleaseChannel.flutter,
        versionCode: 3001099,
      );
      await BackgroundUpdateDownloadService().enqueue(update);
      expect(
        captured?['url'],
        'https://github.com/badawy-cloud/QuizSpace/releases/download/flutter-v3.4.99/quizspace-flutter.apk',
      );
      expect(
        BackgroundUpdateDownloadService.canonicalUpdateUrl(_apkUrl),
        _apkUrl,
      );
    });
  });

  group('install verification', () {
    test('a failing clear does not hide why the file was condemned',
        () async {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(_updateChannel, (call) async {
        if (call.method == 'status') {
          return <String, Object?>{
            'version': '3.4.13',
            'status': 'complete',
            'received': 10,
            'total': 10,
            'filePath': '/tmp/quizspace-no-such-update.apk',
          };
        }
        throw PlatformException(code: 'CLEAR_FAILED');
      });
      await expectLater(
        AppUpdateService().installCachedUpdate(_info()),
        throwsA(isA<StateError>().having(
            (error) => error.message, 'message', 'UPDATE_DOWNLOAD_NOT_READY')),
      );
    });

    test('an unreadable download state says so, by name', () async {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(_updateChannel, (call) async {
        throw PlatformException(code: 'CHANNEL_DEAD');
      });
      await expectLater(
        AppUpdateService().installCachedUpdate(_info()),
        throwsA(isA<StateError>().having((error) => error.message, 'message',
            'UPDATE_STATUS_UNAVAILABLE')),
      );
      expect(updateInstallErrorAr('UPDATE_STATUS_UNAVAILABLE'),
          contains('حالة ملف التحديث'));
    });
  });

  group('update gate', () {
    testWidgets('grouped notes keep their categories; metadata stays hidden',
        (tester) async {
      final service = _GateService(_info(
        notes: 'versionCode: 3001013\n'
            'إصلاح:\n'
            '- إصلاح تسجيل الدخول\n'
            '**إضافة:** وضع ليلي\n'
            'تحديث أمني : تشفير الجلسات',
      ));
      await tester.pumpWidget(MaterialApp(
        home: UpdateGate(
            service: service, child: const Scaffold(body: Text('APP'))),
      ));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));

      expect(find.text('إصلاح'), findsOneWidget);
      expect(find.text('إصلاح تسجيل الدخول'), findsOneWidget);
      expect(find.text('إضافة'), findsOneWidget);
      expect(find.text('وضع ليلي'), findsOneWidget);
      expect(find.text('تحديث أمني'), findsOneWidget);
      expect(find.text('تشفير الجلسات'), findsOneWidget);
      expect(find.textContaining('versionCode'), findsNothing);
      expect(find.text('اللي اتغير'), findsNothing);
    });

    testWidgets('a stalled download offers a restart that starts it over',
        (tester) async {
      final service = _GateService(
        _info(),
        download: const CachedUpdateDownload(
          version: '3.4.13',
          status: CachedUpdateDownloadStatus.running,
          received: 10,
          total: 100,
        ),
      );
      await tester.pumpWidget(MaterialApp(
        home: UpdateGate(
            service: service, child: const Scaffold(body: Text('APP'))),
      ));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.textContaining('بيتنزّل في الخلفية'), findsWidgets);
      expect(find.byKey(const ValueKey('update-restart-download')),
          findsNothing);

      // Six minutes of polls with the byte count never moving.
      await tester.pump(const Duration(minutes: 6));
      await tester.pump();
      final restart = find.byKey(const ValueKey('update-restart-download'));
      expect(restart, findsOneWidget);
      expect(find.textContaining('التنزيل واقف'), findsOneWidget);

      await tester.ensureVisible(restart);
      await tester.pump();
      await tester.tap(restart);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      expect(service.restarts, 1);
      expect(find.byKey(const ValueKey('update-restart-download')),
          findsNothing);
    });
  });
}
