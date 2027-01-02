import '../security/update_url_policy.dart';

/// The two release channels. They are separate apps' worth of builds: a build is
/// only ever offered updates from its own channel.
enum ReleaseChannel { native, flutter }

/// First versionCode of the flutter preview channel (3001000 + its CI run).
/// The native channel is 3000000 + its CI run, so below this is native.
const flutterChannelFirstVersionCode = 3001000;

ReleaseChannel channelOfVersionCode(int versionCode) =>
    versionCode >= flutterChannelFirstVersionCode ? ReleaseChannel.flutter : ReleaseChannel.native;

/// One release as stored in public.app_releases (either channel).
class NativeReleaseRow {
  const NativeReleaseRow({
    required this.run,
    required this.tag,
    required this.seq,
    required this.mandatory,
    required this.apkUrl,
    required this.checksumUrl,
    this.releaseUrl = '',
    this.notes = '',
    this.channel = ReleaseChannel.native,
    int? versionCode,
  }) : versionCode = versionCode ?? 3000000 + run;

  /// The channel this release belongs to. Rows from before the channel column
  /// existed are native.
  final ReleaseChannel channel;

  /// The Android versionCode of the APK. Compared against the installed build,
  /// within the same channel only.
  final int versionCode;

  final int run;
  final String tag;
  final int seq;
  final bool mandatory;
  final String apkUrl;
  final String checksumUrl;
  final String releaseUrl;
  final String notes;

  factory NativeReleaseRow.fromJson(Map<String, dynamic> json) {
    // Every field is type-checked, never cast: a wrong-typed value used to
    // escape as a TypeError (or, for `mandatory`, silently read as false —
    // a stored «true»/1 turned a forced update optional). A malformed row
    // is a FormatException, which the table read already treats as «could
    // not check» instead of clearing a cached mandatory update.
    int? integral(String key) {
      final raw = json[key];
      if (raw == null) return null;
      // Fractional numbers are malformed, not truncated: 3001013.9 is not
      // versionCode 3001013, and offering it would fail identity forever.
      if (raw is num && raw.isFinite && raw == raw.truncateToDouble()) {
        return raw.toInt();
      }
      throw const FormatException('Invalid release row number');
    }

    String? text(String key) {
      final raw = json[key];
      if (raw == null) return null;
      if (raw is String) return raw;
      throw const FormatException('Invalid release row text');
    }

    final run = integral('run');
    final apk = text('apk_url');
    final checksum = text('checksum_url');
    if (run == null || run <= 0 || apk == null || checksum == null) {
      throw const FormatException('Invalid release row');
    }
    // A channel this build does not know must not silently become native:
    // a mistyped or future channel row would otherwise be offered to (and
    // could force) native installs it was never built for. Rows from
    // before the channel column existed carry no channel and are native.
    final rawChannel = json['channel'];
    if (rawChannel != null && rawChannel != 'native' && rawChannel != 'flutter') {
      throw const FormatException('Unknown release channel');
    }
    final channel =
        rawChannel == 'flutter' ? ReleaseChannel.flutter : ReleaseChannel.native;
    final rawVersionCode = integral('version_code');
    if (rawVersionCode != null && rawVersionCode <= 0) {
      throw const FormatException('Invalid release version code');
    }
    final seq = integral('seq') ?? 0;
    if (seq < 0) throw const FormatException('Invalid release row sequence');
    final rawMandatory = json['mandatory'];
    if (rawMandatory != null && rawMandatory is! bool) {
      throw const FormatException('Invalid release mandatory flag');
    }
    // The tag is the flutter version name the install identity is checked
    // against; a tag that is not a version name would make every install
    // fail identity, delete the file, and loop. It is malformed here,
    // where the answer is «could not check», not on the member's card.
    final tag = text('tag') ?? 'native-uat-$run';
    final tagOk = channel == ReleaseChannel.flutter
        ? RegExp(r'^flutter-v\d+(\.\d+){2,3}$').hasMatch(tag)
        : tag == 'native-uat-$run';
    if (!tagOk) throw const FormatException('Invalid release tag');
    // Both URLs, same allowlist: a row pointing the APK and its checksum at
    // an attacker's server would otherwise verify against itself.
    if (!isTrustedUpdateUrl(apk) || !isTrustedUpdateUrl(checksum)) {
      throw const FormatException('Untrusted release URL');
    }
    return NativeReleaseRow(
      run: run,
      tag: tag,
      seq: seq,
      mandatory: rawMandatory == true,
      apkUrl: apk,
      checksumUrl: checksum,
      releaseUrl: text('release_url') ?? '',
      notes: text('notes') ?? '',
      channel: channel,
      versionCode: rawVersionCode,
    );
  }
}

enum UpdateKind { none, optional, mandatory }

class UpdateDecision {
  const UpdateDecision(this.kind, this.latest, this.behind);

  final UpdateKind kind;

  /// The newest release; the one the user is sent to install. Null when none.
  final NativeReleaseRow? latest;

  /// How many releases newer than the installed build exist.
  final int behind;
}

/// A build may sit this many releases behind and still be offered optional
/// updates. The third release it has not installed makes every update mandatory.
const maxOptionalReleasesBehind = 2;

/// The whole rule, in one place and free of I/O.
///
/// Only releases of the installed build's own channel count: a native build is
/// never compared with, or offered, a flutter release, and the other way round.
///
/// Forced when ANY newer release in that channel is marked mandatory (set by the
/// admin, either way, per release; a new release starts optional), or when the
/// install is three or more releases behind. Counting releases newer than the
/// installed build needs no per-user state: updating resets it, a reinstall of
/// the same build changes nothing, and skipping the forced release does not dodge it.
/// The releases newer than the install, one per versionCode, oldest first.
///
/// The same release can reach this list twice (a duplicated table row, a
/// re-synced release); counting rows instead of releases turned one
/// duplicated release into «three behind» and forced an update nobody
/// flagged. Duplicates merge: the highest-seq row wins, and mandatory on
/// any copy stays mandatory. A row whose versionCode sits in the other
/// channel's range is not this channel's release whatever its channel
/// column claims, so it is never offered here.
List<NativeReleaseRow> _newerReleases(int installedVersionCode, List<NativeReleaseRow> releases) {
  final channel = channelOfVersionCode(installedVersionCode);
  final byCode = <int, NativeReleaseRow>{};
  for (final release in releases) {
    if (release.channel != channel ||
        channelOfVersionCode(release.versionCode) != channel ||
        release.versionCode <= installedVersionCode) {
      continue;
    }
    final existing = byCode[release.versionCode];
    if (existing == null) {
      byCode[release.versionCode] = release;
    } else {
      final winner = release.seq >= existing.seq ? release : existing;
      byCode[release.versionCode] = NativeReleaseRow(
        run: winner.run,
        tag: winner.tag,
        seq: winner.seq,
        mandatory: existing.mandatory || release.mandatory,
        apkUrl: winner.apkUrl,
        checksumUrl: winner.checksumUrl,
        releaseUrl: winner.releaseUrl,
        notes: winner.notes,
        channel: winner.channel,
        versionCode: winner.versionCode,
      );
    }
  }
  return byCode.values.toList()..sort((a, b) => a.versionCode.compareTo(b.versionCode));
}

UpdateDecision decideUpdate({required int installedVersionCode, required List<NativeReleaseRow> releases}) {
  if (installedVersionCode <= 0) return const UpdateDecision(UpdateKind.none, null, 0);
  final newer = _newerReleases(installedVersionCode, releases);
  if (newer.isEmpty) return const UpdateDecision(UpdateKind.none, null, 0);
  final forced = newer.any((release) => release.mandatory) || newer.length > maxOptionalReleasesBehind;
  return UpdateDecision(forced ? UpdateKind.mandatory : UpdateKind.optional, newer.last, newer.length);
}

/// What to offer when the release table could not be read and the releases came
/// from GitHub, where their stored mandatory state is unknown.
///
/// An unknown state is not a reason to stop someone using the app. The newest
/// release is offered as a normal update, skippable, and only a mandatory update
/// this device already knows about can force it: a table that merely timed out
/// must not turn every release into a blocking card.
UpdateDecision decideFallbackUpdate({
  required int installedVersionCode,
  required List<NativeReleaseRow> releases,
  NativeReleaseRow? cachedMandatory,
}) {
  if (installedVersionCode <= 0) return const UpdateDecision(UpdateKind.none, null, 0);
  final channel = channelOfVersionCode(installedVersionCode);
  final newer = _newerReleases(installedVersionCode, releases);
  if (newer.isEmpty) return const UpdateDecision(UpdateKind.none, null, 0);
  final newest = newer.last;
  // Only a row that is actually flagged mandatory may force the fallback:
  // an optional row handed in by mistake must not become a blocking card.
  if (cachedMandatory != null &&
      cachedMandatory.mandatory &&
      cachedMandatory.channel == channel &&
      channelOfVersionCode(cachedMandatory.versionCode) == channel &&
      cachedMandatory.versionCode >= newest.versionCode) {
    return UpdateDecision(UpdateKind.mandatory, cachedMandatory, newer.length);
  }
  return UpdateDecision(UpdateKind.optional, newest, newer.length);
}
