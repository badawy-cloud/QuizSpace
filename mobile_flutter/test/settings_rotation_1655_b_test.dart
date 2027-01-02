import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:shorebird_code_push/shorebird_code_push.dart';

import 'package:quizspace_mobile/security/update_url_policy.dart';
import 'package:quizspace_mobile/services/app_update_service.dart';
import 'package:quizspace_mobile/services/native_release_policy.dart';
import 'package:quizspace_mobile/services/shorebird_patch_service.dart';

const _apk =
    'https://github.com/badawy-cloud/QuizSpace/releases/download/flutter-v3.4.13/quizspace-flutter.apk';

void main() {
  group('update URL policy: encoded separators and dressing', () {
    test('the real release URL still passes', () {
      expect(isTrustedUpdateUrl(_apk), isTrue);
      expect(isTrustedUpdateUrl('$_apk.sha256'), isTrue);
    });

    test('an encoded slash cannot smuggle a traversal past the prefix', () {
      expect(
        isTrustedUpdateUrl(
            'https://github.com/badawy-cloud/QuizSpace/releases/download/v1/..%2f..%2f..%2fevil.apk'),
        isFalse,
      );
      expect(
        isTrustedUpdateUrl(
            'https://github.com/badawy-cloud/QuizSpace/releases/download/v1/a%5cb.apk'),
        isFalse,
      );
      expect(
        isTrustedUpdateUrl(
            'https://github.com/badawy-cloud/QuizSpace/releases/download/v1/a.apk%00.png'),
        isFalse,
      );
    });

    test('fragment, inner whitespace and trailing-dot host are refused', () {
      expect(isTrustedUpdateUrl('$_apk#@evil.example/'), isFalse);
      expect(
        isTrustedUpdateUrl(
            'https://github.com/badawy-cloud/QuizSpace/releases/download/v1/a b.apk'),
        isFalse,
      );
      expect(
        isTrustedUpdateUrl(
            'https://github.com./badawy-cloud/QuizSpace/releases/download/v1/a.apk'),
        isFalse,
      );
      expect(
        isTrustedUpdateUrl(
            'https://github.com:8443/badawy-cloud/QuizSpace/releases/download/v1/a.apk'),
        isFalse,
      );
      expect(
        isTrustedUpdateUrl(
            'https://user@github.com/badawy-cloud/QuizSpace/releases/download/v1/a.apk'),
        isFalse,
      );
    });

    test('extra hosts must be plain host names, matched exactly', () {
      expect(
        isTrustedUpdateUrl('https://quiz-space.live/releases/a.apk',
            extraHosts: {'quiz-space.live'}),
        isTrue,
      );
      // A trailing-dot host does not match the plain entry.
      expect(
        isTrustedUpdateUrl('https://quiz-space.live./releases/a.apk',
            extraHosts: {'quiz-space.live'}),
        isFalse,
      );
      // Entries carrying scheme/port/path/wildcard/trailing dot never match.
      for (final entry in [
        'https://quiz-space.live',
        'quiz-space.live:8443',
        'quiz-space.live/releases',
        '*.quiz-space.live',
        'quiz-space.live.',
      ]) {
        expect(
          isTrustedUpdateUrl('https://quiz-space.live/releases/a.apk',
              extraHosts: {entry}),
          isFalse,
          reason: entry,
        );
      }
    });
  });

  group('APK identity: empties never verify each other', () {
    bool verdict({
      String? pkg = 'com.quizspace.badawy',
      String expectedPkg = 'com.quizspace.badawy',
      List<String> archive = const ['aa11'],
      List<String> installed = const ['aa11'],
      String pinned = 'aa11',
    }) =>
        apkIdentityAcceptable(
          archivePackage: pkg,
          archiveSignerSha256: archive,
          installedSignerSha256: installed,
          expectedPackage: expectedPkg,
          pinnedSignerSha256: pinned,
          archiveVersionCode: 3001013,
          expectedVersionCode: 3001013,
          installedVersionCode: 3001012,
        );

    test('the genuine identity still passes', () {
      expect(verdict(), isTrue);
    });

    test('blank package on both sides is refused', () {
      expect(verdict(pkg: '', expectedPkg: ''), isFalse);
      expect(verdict(pkg: '  ', expectedPkg: '  '), isFalse);
    });

    test('a blank signer digest present on both sides is refused', () {
      expect(verdict(archive: const [''], installed: const [''], pinned: ''),
          isFalse);
      expect(verdict(archive: const ['aa11', '']), isFalse);
      expect(verdict(archive: const ['  ']), isFalse);
    });
  });

  group('release page URL handed to the browser', () {
    test('our own release page passes, dressed-up ones blank out', () {
      const page =
          'https://github.com/badawy-cloud/QuizSpace/releases/tag/flutter-v3.4.13';
      expect(trustedReleasePageUrl(page), page);
      expect(trustedReleasePageUrl('https://evil.example/releases'), '');
      expect(
        trustedReleasePageUrl(
            'https://user@github.com/badawy-cloud/QuizSpace/releases/tag/x'),
        '',
      );
      expect(
        trustedReleasePageUrl(
            'https://github.com:8443/badawy-cloud/QuizSpace/releases/tag/x'),
        '',
      );
      expect(
        trustedReleasePageUrl(
            'https://github.com/badawy-cloud/QuizSpace/releases%2f..%2fevil'),
        '',
      );
      expect(
        trustedReleasePageUrl(
            'https://github.com/other/repo/releases/tag/x'),
        '',
      );
    });

    test('a table row cannot smuggle a foreign release page', () {
      final info = AppUpdateInfo.fromRow(
        const NativeReleaseRow(
          run: 1013,
          tag: 'flutter-v3.4.13',
          seq: 1,
          mandatory: true,
          apkUrl: _apk,
          checksumUrl: '$_apk.sha256',
          releaseUrl: 'https://evil.example/download',
          channel: ReleaseChannel.flutter,
          versionCode: 3001013,
        ),
        mandatory: true,
      );
      expect(info.releaseUrl, '');
    });
  });

  group('version comparison past int64', () {
    test('a huge core part does not collapse to zero', () {
      expect(compareVersions('99999999999999999999.0.0', '3.4.12'),
          greaterThan(0));
      expect(compareVersions('3.4.12', '99999999999999999999.0.0'),
          lessThan(0));
      expect(
        compareVersions(
            '99999999999999999999.0.0', '99999999999999999998.0.0'),
        greaterThan(0),
      );
    });

    test('huge prerelease and build numbers compare numerically', () {
      expect(
        compareVersions('3.4.12-beta.99999999999999999999',
            '3.4.12-beta.99999999999999999998'),
        greaterThan(0),
      );
      expect(
        compareVersions(
            '3.4.12+99999999999999999999', '3.4.12+99999999999999999998'),
        greaterThan(0),
      );
    });
  });

  group('versionCode marker stands alone', () {
    test('exact marker still parses', () {
      expect(parseVersionCodeMarker('notes\nversionCode: 3001013'), 3001013);
      expect(parseVersionCodeMarker('versionCode: 3001013\n'), 3001013);
    });

    test('a prefixed field or suffixed value is not a marker', () {
      expect(parseVersionCodeMarker('xversionCode: 3001013'), isNull);
      expect(parseVersionCodeMarker('versionCode: 3001013abc'), isNull);
    });
  });

  group('check failure causes name the real cause', () {
    test('rate limiting says so, with its status', () {
      final reason = updateCheckReasonAr(statusCode: 429);
      expect(reason, contains('429'));
      expect(reason, contains('مؤقتًا'));
    });
  });

  group('https-only redirect following', () {
    test('a plain http start is refused before any request', () async {
      final client = _FakeHttpClient(const {});
      await expectLater(
        getWithHttpsRedirects(client, Uri.parse('http://example.com/a')),
        throwsA(isA<HttpException>()),
      );
      expect(client.requested, isEmpty);
    });

    test('an https redirect chain is followed to the answer', () async {
      final client = _FakeHttpClient({
        'https://github.com/a': const _FakeReply(302,
            location: 'https://objects.githubusercontent.com/b'),
        'https://objects.githubusercontent.com/b': const _FakeReply(200),
      });
      final response = await getWithHttpsRedirects(
          client, Uri.parse('https://github.com/a'));
      expect(response.statusCode, 200);
      expect(client.requested, [
        'https://github.com/a',
        'https://objects.githubusercontent.com/b',
      ]);
    });

    test('a redirect down to http is refused, not followed', () async {
      final client = _FakeHttpClient({
        'https://github.com/a':
            const _FakeReply(302, location: 'http://evil.example/b'),
      });
      await expectLater(
        getWithHttpsRedirects(client, Uri.parse('https://github.com/a')),
        throwsA(isA<HttpException>()),
      );
      expect(client.requested, ['https://github.com/a']);
    });

    test('a redirect loop stops instead of spinning', () async {
      final client = _FakeHttpClient({
        'https://github.com/a':
            const _FakeReply(302, location: 'https://github.com/a'),
      });
      await expectLater(
        getWithHttpsRedirects(client, Uri.parse('https://github.com/a')),
        throwsA(isA<HttpException>()),
      );
      expect(client.requested.length, lessThanOrEqualTo(7));
    });
  });

  group('shorebird patch honesty', () {
    test('unavailable is could-not-check, never no-patch', () async {
      final service =
          ShorebirdPatchService(updater: _FakeUpdater(available: false));
      await expectLater(
        service.checkAndDownload(),
        throwsA(predicate(
            (Object e) => e.toString().contains('PATCH_CHECK_UNAVAILABLE'))),
      );
    });

    test('a zero patch number is a broken read, not a running patch',
        () async {
      final service = ShorebirdPatchService(
        updater: _FakeUpdater(
          available: true,
          current: const Patch(number: 0),
          next: const Patch(number: -1),
        ),
      );
      final current = await service.currentPatch();
      expect(current.known, isFalse);
      expect(current.number, isNull);
      expect(await service.nextPatchNumber(), isNull);
    });

    test('real patch numbers still report as themselves', () async {
      final service = ShorebirdPatchService(
        updater: _FakeUpdater(
          available: true,
          current: const Patch(number: 25),
          next: const Patch(number: 26),
        ),
      );
      final current = await service.currentPatch();
      expect(current.known, isTrue);
      expect(current.number, 25);
      expect(await service.nextPatchNumber(), 26);
    });
  });
}

class _FakeUpdater implements ShorebirdUpdater {
  _FakeUpdater({required this.available, this.current, this.next});

  final bool available;
  final Patch? current;
  final Patch? next;

  @override
  bool get isAvailable => available;

  @override
  Future<UpdateStatus> checkForUpdate({UpdateTrack? track}) async =>
      UpdateStatus.upToDate;

  @override
  Future<void> update({UpdateTrack? track}) async {}

  @override
  Future<Patch?> readCurrentPatch() async => current;

  @override
  Future<Patch?> readNextPatch() async => next;
}

class _FakeReply {
  const _FakeReply(this.statusCode, {this.location});

  final int statusCode;
  final String? location;
}

class _FakeHttpClient implements HttpClient {
  _FakeHttpClient(this.replies);

  final Map<String, _FakeReply> replies;
  final List<String> requested = [];

  @override
  Future<HttpClientRequest> getUrl(Uri url) async {
    requested.add(url.toString());
    final reply = replies[url.toString()];
    if (reply == null) throw HttpException('no fake reply for $url');
    return _FakeRequest(reply);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError('${invocation.memberName}');
}

class _FakeHeaders implements HttpHeaders {
  final Map<String, String> values = {};

  @override
  void set(String name, Object value, {bool preserveHeaderCase = false}) {
    values[name.toLowerCase()] = value.toString();
  }

  @override
  String? value(String name) => values[name.toLowerCase()];

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError('${invocation.memberName}');
}

class _FakeRequest implements HttpClientRequest {
  _FakeRequest(this.reply);

  final _FakeReply reply;

  @override
  final HttpHeaders headers = _FakeHeaders();

  @override
  bool followRedirects = true;

  @override
  Future<HttpClientResponse> close() async => _FakeResponse(reply);

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError('${invocation.memberName}');
}

class _FakeResponse extends Stream<List<int>> implements HttpClientResponse {
  _FakeResponse(this.reply);

  final _FakeReply reply;

  @override
  int get statusCode => reply.statusCode;

  @override
  HttpHeaders get headers {
    final headers = _FakeHeaders();
    final location = reply.location;
    if (location != null) headers.set(HttpHeaders.locationHeader, location);
    return headers;
  }

  @override
  StreamSubscription<List<int>> listen(
    void Function(List<int> event)? onData, {
    Function? onError,
    void Function()? onDone,
    bool? cancelOnError,
  }) =>
      const Stream<List<int>>.empty().listen(
        onData,
        onError: onError,
        onDone: onDone,
        cancelOnError: cancelOnError,
      );

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError('${invocation.memberName}');
}
