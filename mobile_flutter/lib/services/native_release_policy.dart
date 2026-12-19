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
    final run = (json['run'] as num?)?.toInt();
    final apk = json['apk_url'] as String?;
    final checksum = json['checksum_url'] as String?;
    if (run == null || apk == null || checksum == null) {
      throw const FormatException('Invalid release row');
    }
    // Both URLs, same allowlist: a row pointing the APK and its checksum at
    // an attacker's server would otherwise verify against itself.
    if (!isTrustedUpdateUrl(apk) || !isTrustedUpdateUrl(checksum)) {
      throw const FormatException('Untrusted release URL');
    }
    return NativeReleaseRow(
      run: run,
      tag: json['tag'] as String? ?? 'native-uat-$run',
      seq: (json['seq'] as num?)?.toInt() ?? 0,
      mandatory: json['mandatory'] == true,
      apkUrl: apk,
      checksumUrl: checksum,
      releaseUrl: json['release_url'] as String? ?? '',
      notes: json['notes'] as String? ?? '',
      channel: json['channel'] == 'flutter' ? ReleaseChannel.flutter : ReleaseChannel.native,
      versionCode: (json['version_code'] as num?)?.toInt(),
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
UpdateDecision decideUpdate({required int installedVersionCode, required List<NativeReleaseRow> releases}) {
  if (installedVersionCode <= 0) return const UpdateDecision(UpdateKind.none, null, 0);
  final channel = channelOfVersionCode(installedVersionCode);
  final newer = releases
      .where((release) => release.channel == channel && release.versionCode > installedVersionCode)
      .toList()
    ..sort((a, b) => a.versionCode.compareTo(b.versionCode));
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
  final newer = releases
      .where((release) => release.channel == channel && release.versionCode > installedVersionCode)
      .toList()
    ..sort((a, b) => a.versionCode.compareTo(b.versionCode));
  if (newer.isEmpty) return const UpdateDecision(UpdateKind.none, null, 0);
  final newest = newer.last;
  if (cachedMandatory != null &&
      cachedMandatory.channel == channel &&
      cachedMandatory.versionCode >= newest.versionCode) {
    return UpdateDecision(UpdateKind.mandatory, cachedMandatory, newer.length);
  }
  return UpdateDecision(UpdateKind.optional, newest, newer.length);
}
