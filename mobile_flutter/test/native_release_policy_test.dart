import 'package:flutter_test/flutter_test.dart';
import 'package:quizspace_mobile/services/native_release_policy.dart';

NativeReleaseRow row(int run, {bool mandatory = false}) => NativeReleaseRow(
      run: run,
      tag: 'native-uat-$run',
      seq: run,
      mandatory: mandatory,
      apkUrl: 'https://github.com/a.apk',
      checksumUrl: 'https://github.com/a.sha256',
    );

void main() {
  test('nothing newer means no update', () {
    final d = decideUpdate(
        installedVersionCode: 3000000 + 10, releases: [row(8), row(10)]);
    expect(d.kind, UpdateKind.none);
  });

  test('one or two newer optional releases stay optional', () {
    expect(
        decideUpdate(installedVersionCode: 3000000 + 10, releases: [row(11)])
            .kind,
        UpdateKind.optional);
    final two = decideUpdate(
        installedVersionCode: 3000000 + 10, releases: [row(11), row(12)]);
    expect(two.kind, UpdateKind.optional);
    expect(two.latest!.run, 12);
  });

  test('the third newer release forces the update', () {
    final d = decideUpdate(
        installedVersionCode: 3000000 + 10,
        releases: [row(11), row(12), row(13)]);
    expect(d.kind, UpdateKind.mandatory);
    expect(d.behind, 3);
  });

  test(
      'after the third, every newer release stays mandatory until the user updates',
      () {
    final rows = [row(11), row(12), row(13, mandatory: true), row(14), row(15)];
    expect(
        decideUpdate(installedVersionCode: 3000000 + 10, releases: rows).kind,
        UpdateKind.mandatory);
    // skipping the forced release does not dodge it: three or more behind is forced even if the rows are optional
    expect(
        decideUpdate(
            installedVersionCode: 3000000 + 10,
            releases: [row(11), row(12), row(13), row(14)]).kind,
        UpdateKind.mandatory);
    // after updating to the forced release the counter is back to zero and the next two are optional
    expect(
        decideUpdate(installedVersionCode: 3000000 + 13, releases: rows).kind,
        UpdateKind.optional);
    expect(
        decideUpdate(installedVersionCode: 3000000 + 14, releases: rows).kind,
        UpdateKind.optional);
    expect(
        decideUpdate(installedVersionCode: 3000000 + 15, releases: rows).kind,
        UpdateKind.none);
  });

  test('an admin-marked mandatory release forces even a single optional step',
      () {
    expect(
        decideUpdate(
            installedVersionCode: 3000000 + 10,
            releases: [row(11, mandatory: true)]).kind,
        UpdateKind.mandatory);
  });

  test('an admin can make a mandatory row optional again', () {
    expect(
        decideUpdate(
            installedVersionCode: 3000000 + 10,
            releases: [row(11), row(12, mandatory: false)]).kind,
        UpdateKind.optional);
  });

  test('a dev build without a run number is never prompted', () {
    expect(
        decideUpdate(
            installedVersionCode: 0, releases: [row(11, mandatory: true)]).kind,
        UpdateKind.none);
  });

  test('a row without its files is rejected', () {
    expect(() => NativeReleaseRow.fromJson({'run': 5}), throwsFormatException);
  });

  group('channels', () {
    NativeReleaseRow fl(int code, {bool mandatory = false}) => NativeReleaseRow(
          run: code - 3000000,
          tag: 'flutter-v3.2.${code - 3001047}',
          seq: code,
          mandatory: mandatory,
          apkUrl: 'https://github.com/a.apk',
          checksumUrl: 'https://github.com/a.sha256',
          channel: ReleaseChannel.flutter,
          versionCode: code,
        );

    test('a flutter install is told about a newer flutter release', () {
      final d = decideUpdate(
          installedVersionCode: 3001046, releases: [fl(3001046), fl(3001047)]);
      expect(d.kind, UpdateKind.optional);
      expect(d.latest!.versionCode, 3001047);
    });

    test('the newest flutter release installed means none', () {
      expect(
          decideUpdate(
              installedVersionCode: 3001047,
              releases: [fl(3001046), fl(3001047)]).kind,
          UpdateKind.none);
    });

    test(
        'a flutter install is never offered a native release, even a mandatory one',
        () {
      final rows = [
        row(207, mandatory: true),
        row(300, mandatory: true),
        fl(3001047)
      ];
      expect(decideUpdate(installedVersionCode: 3001047, releases: rows).kind,
          UpdateKind.none);
    });

    test('a native install is never offered a flutter release', () {
      final rows = [
        row(207),
        fl(3001047, mandatory: true),
        fl(3001048),
        fl(3001049),
        fl(3001050)
      ];
      expect(decideUpdate(installedVersionCode: 3000207, releases: rows).kind,
          UpdateKind.none);
    });

    test('the three-behind rule counts only the installed channel', () {
      // two flutter releases newer plus any number of native ones is still only two behind
      final rows = [
        fl(3001047),
        fl(3001048),
        row(301),
        row(302),
        row(303),
        row(304)
      ];
      expect(decideUpdate(installedVersionCode: 3001046, releases: rows).kind,
          UpdateKind.optional);
      // three flutter releases newer is forced
      final three = [fl(3001047), fl(3001048), fl(3001049)];
      expect(decideUpdate(installedVersionCode: 3001046, releases: three).kind,
          UpdateKind.mandatory);
    });

    test('forcing a release on one channel leaves the other alone', () {
      final rows = [fl(3001047, mandatory: true), row(208)];
      expect(decideUpdate(installedVersionCode: 3001046, releases: rows).kind,
          UpdateKind.mandatory);
      expect(decideUpdate(installedVersionCode: 3000207, releases: rows).kind,
          UpdateKind.optional);
    });

    test('channel is read from the versionCode', () {
      expect(channelOfVersionCode(3000207), ReleaseChannel.native);
      expect(channelOfVersionCode(3001046), ReleaseChannel.flutter);
    });

    test('a row from before the channel column is native', () {
      final r = NativeReleaseRow.fromJson(
          {'run': 5, 'apk_url': 'https://github.com/badawy-cloud/QuizSpace/releases/download/native-uat-5/a.apk', 'checksum_url': 'https://github.com/badawy-cloud/QuizSpace/releases/download/native-uat-5/a.apk.sha256'});
      expect(r.channel, ReleaseChannel.native);
      expect(r.versionCode, 3000005);
    });
  });

  group('when the table could not be read and the releases come from GitHub',
      () {
    test('an unknown state is offered as a normal, skippable update', () {
      final d = decideFallbackUpdate(
        installedVersionCode: 3000000 + 10,
        releases: [row(11), row(12), row(13)],
      );
      expect(d.kind, UpdateKind.optional);
      expect(d.latest!.run, 13);
    });

    test('a mandatory update this device already knows about still forces it',
        () {
      final d = decideFallbackUpdate(
        installedVersionCode: 3000000 + 10,
        releases: [row(11), row(12)],
        cachedMandatory: row(12, mandatory: true),
      );
      expect(d.kind, UpdateKind.mandatory);
      expect(d.latest!.run, 12);
    });

    test(
        'a cached mandatory older than the newest release does not force the newer one',
        () {
      final d = decideFallbackUpdate(
        installedVersionCode: 3000000 + 10,
        releases: [row(11), row(12)],
        cachedMandatory: row(11, mandatory: true),
      );
      expect(d.kind, UpdateKind.optional);
      expect(d.latest!.run, 12);
    });

    test('nothing newer in the channel is still nothing', () {
      final d = decideFallbackUpdate(
          installedVersionCode: 3000000 + 13, releases: [row(12)]);
      expect(d.kind, UpdateKind.none);
    });
  });
}
