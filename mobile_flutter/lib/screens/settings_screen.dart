// «الإعدادات» — grouped cards on the paper/ink/brass sheet: appearance,
// the app icon, the notification switches, account security, privacy,
// legal pages and the build information.
//
// Appearance and notifications edit as one draft. Picking a theme or an
// accent previews it live across the whole app (ThemePref.preview,
// nothing written), flipping a notification switch only moves the
// draft, and the floating draft bar offers the two exits: «تجاهل» puts
// everything back, «مراجعة» lists each change old → new and saves from
// there. Saving runs the exact writes the screen always ran — the theme
// keys on the device, the two local notification flags, and the account
// copy through the repository — just once, together, instead of on
// every tap. The drawer footer and the auth moon still commit the theme
// at once, as they always did.
//
// The version line says exactly what it knows: the version name and build
// number of the APK installed on this device, read from [PackageInfo]. It
// does not claim to be the latest release — the update service only ever
// reports a release when a newer one exists (and asking it has side
// effects), so there is no honest "latest" to print beside it here.
//
// The screen is a shell tab and also opens as a route from «حسابي», so the
// back affordance appears only when there is something to pop.
import 'dart:async';
import 'dart:io';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../data/quizspace_repository.dart';
import '../design/qs_motion.dart';
import '../design/qs_tokens.dart';
import '../design/qs_widgets.dart';
import '../design/theme_pref.dart';
import '../services/account_security_service.dart';
import '../services/app_update_service.dart';
import '../services/onboarding_store.dart';
import '../services/shorebird_patch_service.dart';
import '../widgets/app_icon_picker.dart';
import '../widgets/permissions_sheet.dart';
import '../widgets/security_section.dart';
import 'legal_screen.dart';
import 'referral_screen.dart';

/// The honest version line: «إصدار التطبيق X (Y)» from the installed APK.
/// Empty metadata (a dev/web build can report none) prints no line at
/// all instead of «إصدار التطبيق  ()»; a lone half prints only itself.
String settingsVersionLabel(String version, String buildNumber) {
  final name = version.trim();
  final build = buildNumber.trim();
  if (name.isEmpty && build.isEmpty) return '';
  if (build.isEmpty) return 'إصدار التطبيق $name';
  if (name.isEmpty) return 'إصدار التطبيق ($build)';
  return 'إصدار التطبيق $name ($build)';
}

/// One cached notification switch, read type-tolerantly: a value stored
/// under the wrong type (an older build, a restored backup) is unknown,
/// never a `getBool` throw that wedged the whole load before the remote
/// read — switches disabled forever, no retry banner, no cause shown.
bool? settingsCachedPreference(Object? stored) =>
    stored is bool ? stored : null;

/// The quick-update line under the version: which Shorebird patch this
/// boot is running. «None» is only claimed once Shorebird actually
/// answered; before that, and when it cannot answer, the line says so
/// instead of inventing a base release.
enum SettingsPatchState { loading, unknown, none, running }

String settingsPatchLabelFor(SettingsPatchState state, int? patchNumber) =>
    switch (state) {
      SettingsPatchState.loading => 'التحديث السريع: جاري التحقق...',
      SettingsPatchState.unknown =>
        'التحديث السريع: معرفناش نقرأ حالة الباتش على الجهاز ده',
      SettingsPatchState.none => 'التحديث السريع: لسه مفيش باتش شغال',
      // A «running» answer without a real number (null, 0, negative)
      // is not proof of a patch: say unknown, never «باتش رقم 0».
      SettingsPatchState.running => (patchNumber == null || patchNumber <= 0)
          ? 'التحديث السريع: معرفناش نقرأ حالة الباتش على الجهاز ده'
          : 'باتش رقم $patchNumber شغال',
    };

String settingsPatchLabel(int? patchNumber) => settingsPatchLabelFor(
    patchNumber == null ? SettingsPatchState.none : SettingsPatchState.running,
    patchNumber);

/// The Arabic cause of a settings save failure, classified by the
/// error's type and code — never by substring, which read a «401» or
/// the word «session» inside an unrelated server sentence as an
/// expired session, and any three-digit number as a server failure.
/// The repository already maps transport failures onto
/// [OfflineNetworkException] (ambiguous when the request may still
/// have landed, i.e. a timeout) and 5xx answers onto a transient
/// [MobileSessionException]; a non-transient one carries the server's
/// own Arabic sentence when it sent one, and that sentence is the
/// real cause, so it is surfaced as-is. Its generic catch-all line
/// («تعذر تحميل حسابك…») names neither the save nor a cause we know,
/// so it falls through to the honest generic save failure instead of
/// blaming the connection.
String settingsSaveErrorAr(Object error) {
  const draftKept = 'التعديلات لسه قدامك، جرّب تاني.';
  if (error is OfflineNetworkException) {
    return error.ambiguous
        ? 'الحفظ خد وقت طويل ووقف، ومش متأكدين وصل للسيرفر ولا لأ. $draftKept'
        : 'مفيش اتصال بالإنترنت، فالتعديلات ما اتحفظتش على الحساب. هي لسه قدامك، جرّب لما النت يرجع.';
  }
  if (error is TimeoutException) {
    return 'الحفظ خد وقت طويل ووقف. $draftKept';
  }
  if (error is SocketException) {
    return 'مفيش اتصال بالإنترنت، فالتعديلات ما اتحفظتش على الحساب. هي لسه قدامك، جرّب لما النت يرجع.';
  }
  if (error is FirebaseAuthException) {
    return switch (error.code) {
      'network-request-failed' =>
        'مفيش اتصال بالإنترنت، فالتعديلات ما اتحفظتش على الحساب. هي لسه قدامك، جرّب لما النت يرجع.',
      'user-token-expired' ||
      'invalid-user-token' ||
      'requires-recent-login' ||
      'user-disabled' ||
      'user-not-found' =>
        'جلستك محتاجة تتجدد، فالحفظ اترفض. سجّل دخولك تاني وجرّب.',
      'too-many-requests' =>
        'طلبات كتير ورا بعض، فالحفظ اترفض دلوقتي. استنى شوية وجرّب تاني، والتعديلات لسه قدامك.',
      _ => 'تعذر حفظ التعديلات على الحساب دلوقتي. $draftKept',
    };
  }
  if (error is MobileSessionException) {
    if (error.transient) {
      return 'السيرفر مش بيرد دلوقتي، فالتعديلات ما اتحفظتش. هي لسه قدامك، جرّب بعد شوية.';
    }
    final message = error.message.trim();
    if (message.isNotEmpty &&
        RegExp(r'[\u0600-\u06FF]').hasMatch(message) &&
        !message.startsWith('تعذر تحميل حسابك')) {
      return '$message $draftKept';
    }
  }
  return 'تعذر حفظ التعديلات على الحساب دلوقتي. $draftKept';
}

/// Whether an auth event means the mounted screen now belongs to a
/// different account than the one its draft and baseline were loaded
/// for. Empty and null uids are the same signed-out state.
bool settingsAccountSwitchNeeded(String? knownUid, String? eventUid) {
  String? normalize(String? uid) =>
      (uid == null || uid.isEmpty) ? null : uid;
  return normalize(knownUid) != normalize(eventUid);
}

/// Whether a save that started for [saveUid] still belongs to the
/// account on screen: its snackbars and theme commit must not land
/// on whoever signed in next.
bool settingsSaveStillForAccount(String saveUid, String? currentUid) =>
    saveUid == (currentUid ?? '');

/// Whether a finished sign-out may reset this screen. Only a screen
/// nobody is signed into now is the departed account's: a new (or
/// re-signed-in) account that arrived while sign-out ran already had
/// its own reset and load from the auth stream, and resetting again
/// here — with the known uid nulled — left its switches unknown with
/// no reload and no retry banner.
bool settingsSignOutResetApplies(String? currentUid) =>
    currentUid == null || currentUid.isEmpty;

/// The save's success line. It never claims the notification choices
/// reached the account: the repository queues them durably and
/// returns the same answer when offline or when the server stumbles,
/// so from here «saved» is all that is known — the account copy may
/// still be on its way. The device-cache and theme caveats are the
/// parts this screen actually verified.
String settingsSaveSuccessMessage({
  required bool savedNotifications,
  required bool localCacheOk,
  required bool themeOk,
}) {
  if (!themeOk) {
    return savedNotifications
        ? 'اتحفظت تفضيلات الإشعارات، بس المظهر ما اتثبتش على الجهاز وممكن يرجع بعد إعادة فتح التطبيق.'
        : 'المظهر ما اتحفظش على الجهاز، فممكن يرجع لشكله القديم بعد إعادة فتح التطبيق.';
  }
  if (!localCacheOk) {
    return 'اتحفظت تفضيلات الإشعارات، بس نسخة الجهاز ما اتحدثتش.';
  }
  return savedNotifications ? 'اتحفظت تفضيلات الإشعارات.' : 'اتحفظت التعديلات.';
}

/// The manual update-check line. An «update» answer without its
/// version is not something to print (or crash on with `info!`):
/// it reads as could-not-check, which is what we actually know.
/// The app check and the patch check answer independently, so the
/// line carries both: a downloaded patch is named even beside an
/// app update (or an app check that could not answer), and a patch
/// check that failed is never folded into «مفيش تحديثات جديدة».
String settingsManualUpdateMessage({
  required UpdateCheckKind kind,
  required bool patchReady,
  String? version,
  bool mandatory = false,
  String? reasonAr,
  bool patchCheckFailed = false,
}) {
  final base = switch (kind) {
    UpdateCheckKind.upToDate => patchReady
        ? 'نزل تحديث سريع، اقفل التطبيق وافتحه عشان يشتغل.'
        : patchCheckFailed
            ? 'إنت على أحدث نسخة من التطبيق، بس معرفناش نتحقق من التحديث السريع. جرّب تاني.'
            : 'إنت على أحدث نسخة، ومفيش تحديثات جديدة.',
    UpdateCheckKind.update => (version == null || version.trim().isEmpty)
        ? 'تعذر التحقق من التحديثات دلوقتي. جرّب تاني.'
        : mandatory
            ? 'في تحديث مهم (${version.trim()}) لازم يتثبت.'
            : 'في تحديث جديد متاح (${version.trim()}).',
    UpdateCheckKind.unknown =>
      reasonAr ?? 'تعذر التحقق من التحديثات دلوقتي. جرّب تاني.',
  };
  if (patchReady && kind != UpdateCheckKind.upToDate) {
    return '$base وكمان نزل تحديث سريع، اقفل التطبيق وافتحه عشان يشتغل.';
  }
  if (patchCheckFailed &&
      !patchReady &&
      kind == UpdateCheckKind.update &&
      version != null &&
      version.trim().isNotEmpty) {
    return '$base ومعرفناش نتحقق من التحديث السريع.';
  }
  return base;
}

/// A motion-mode write that failed only reverts the chip when the
/// member has not already tapped a newer mode over it.
bool settingsMotionShouldRevert({
  required QsMotionMode current,
  required QsMotionMode attempted,
}) =>
    current == attempted;

String _themeModeLabel(ThemeMode mode) => switch (mode) {
      ThemeMode.light => 'فاتح',
      ThemeMode.dark => 'داكن',
      ThemeMode.system => 'النظام',
    };

/// One line of the review sheet: what changed, from what, to what.
class _DraftChange {
  const _DraftChange(this.icon, this.title, this.from, this.to);

  final IconData icon;
  final String title;
  final String from;
  final String to;
}

class SettingsScreen extends StatefulWidget {
  const SettingsScreen({
    super.key,
    required this.repository,
    this.securityService = const FirebaseAccountSecurityService(),
    this.onboardingStore = const OnboardingStore(),
    this.onReplayTour,
  });

  final QuizSpaceRepository repository;

  /// Account security (verification, providers, change password);
  /// injectable so tests drive a fake instead of Firebase.
  final AccountSecurityService securityService;

  /// Post-register onboarding leftovers (a display name still waiting
  /// for a verified session to apply it).
  final OnboardingStore onboardingStore;

  /// Replays the onboarding tour; the shell owns showing it. Without it
  /// (a route pushed from elsewhere) the row is hidden rather than dead.
  final VoidCallback? onReplayTour;

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  // The draft the switches show.
  bool _notifications = true;
  bool _emailAlerts = true;
  bool _rankUpdates = true;
  bool _weeklySummary = false;

  // The last saved values the draft is diffed against. They start equal
  // to the draft defaults, so the bar never flashes before _load lands.
  bool _savedNotifications = true;
  bool _savedEmailAlerts = true;
  bool _savedRankUpdates = true;
  bool _savedWeeklySummary = false;

  bool _savingDraft = false;

  /// Bumped by every load (and by a save, so a load still in flight
  /// cannot land its older answer over the save): only the newest
  /// generation may write state or the device cache.
  int _loadGeneration = 0;

  /// The review sheet is open (or its save is running): a second tap
  /// on «مراجعة» must not stack a second sheet over the first.
  bool _reviewOpen = false;

  /// A door (permissions sheet, referral, a legal page) is open: a
  /// second tap in the same frame used to stack a second copy of
  /// the sheet/route over the first, so backing out once landed on
  /// the same page again instead of settings.
  bool _doorOpen = false;

  /// The sign-out flow owns the screen from the confirmation dialog
  /// until it settles, not just while the request runs: two taps used
  /// to stack two dialogs, and the second could sign out after the
  /// first was cancelled.
  bool _signOutFlowActive = false;

  /// Device-cache writes run one at a time, in the order they were
  /// asked for, so a slow load cache cannot finish after a save cache
  /// and put the older values back.
  Future<void> _cacheChain = Future<void>.value();

  bool _pendingNameInFlight = false;

  /// `uid|name` pairs already applied by this screen instance, so a
  /// retry load after a failed clear cannot re-apply the onboarding
  /// name over a newer name the member set in between. A set, not one
  /// slot: applying for account B used to forget account A's entry,
  /// and switching back re-applied A's stale pending name.
  final _appliedPendingNameKeys = <String>{};

  /// The account this screen's draft, baseline and known-switches
  /// belong to, and the auth stream that keeps it honest. Without
  /// the stream an account switch that kept this screen mounted
  /// (home and library already guard theirs) left the previous
  /// member's switches on screen, diffed against their baseline:
  /// a change equal to that baseline never saved, and the rest
  /// saved as phantom changes the new member never made.
  String? _knownUid;
  StreamSubscription<User?>? _authSubscription;

  /// An account switch landed while the review sheet or a save owned
  /// the screen: the reset already ran, the reload waits for them.
  bool _accountLoadPending = false;

  // Null until the package metadata resolves. When it never resolves the
  // line is dropped rather than left sitting on a "reading..." placeholder.
  String? _versionLabel;
  int? _patchNumber;
  SettingsPatchState _patchState = SettingsPatchState.loading;
  bool _checkingUpdates = false;
  bool _signingOut = false;

  /// False while the account's notification preferences are unknown (the
  /// remote read failed and no local cache exists): the switches stay
  /// disabled rather than showing invented values a save would write.
  bool _prefsKnown = false;
  bool _prefsLoadFailed = false;

  /// Switches the member already flipped; a late remote answer must not
  /// overwrite their hand.
  final _touched = <String>{};

  /// The preview to drop when this screen goes away unsaved.
  ThemePref? _lastPref;

  @override
  void initState() {
    super.initState();
    final uid = widget.repository.currentUser?.uid;
    _knownUid = (uid == null || uid.isEmpty) ? null : uid;
    // The stream is unavailable before Firebase is ready (and in
    // tests); the captured-uid checks on each load and save still
    // guard that case.
    try {
      _authSubscription = widget.repository.authChanges.listen(
        (user) => _onAccountUidChanged(user?.uid),
        onError: (_) {},
      );
    } catch (_) {
      _authSubscription = null;
    }
    _load();
  }

  @override
  void dispose() {
    _authSubscription?.cancel();
    // Leaving with an unsaved preview must not leak it into the rest of
    // the app (or the next account on this device).
    _lastPref?.discardPreview();
    super.dispose();
  }

  /// The signed-in account changed under this mounted screen: drop
  /// the previous member's draft, baseline and preview at once, then
  /// load for whoever is signed in now.
  void _onAccountUidChanged(String? uid) {
    if (!settingsAccountSwitchNeeded(_knownUid, uid)) return;
    _knownUid = (uid == null || uid.isEmpty) ? null : uid;
    if (!mounted) return;
    _resetForAccountSwitch();
    if (_reviewOpen || _savingDraft) {
      _accountLoadPending = true;
    } else {
      unawaited(_load());
    }
  }

  void _resetForAccountSwitch() {
    // In-flight loads for the old account must not land now.
    _loadGeneration++;
    _lastPref?.discardPreview();
    setState(() {
      _notifications = _savedNotifications = true;
      _emailAlerts = _savedEmailAlerts = true;
      _rankUpdates = _savedRankUpdates = true;
      _weeklySummary = _savedWeeklySummary = false;
      _touched.clear();
      _prefsKnown = false;
      _prefsLoadFailed = false;
    });
  }

  /// Runs the reload an account switch deferred while the review
  /// sheet or a save owned the screen, once neither does.
  void _runPendingAccountLoad() {
    if (!_accountLoadPending || _reviewOpen || _savingDraft || !mounted) {
      return;
    }
    _accountLoadPending = false;
    unawaited(_load());
  }

  static const _prefKeys = <String, String>{
    'notifications': 'native_notifications_enabled',
    'email': 'native_email_alerts_enabled',
    'rank': 'native_rank_updates_enabled',
    'weekly': 'native_weekly_summary_enabled',
  };

  /// The device cache is per account: unscoped keys showed the
  /// previous account's switches as known values to the next account
  /// on a shared phone, and a save in that window wrote them over.
  /// The uid is captured once by the caller, before any await, and
  /// passed in: re-reading it after an await filed one account's
  /// values under whoever happened to be signed in when the answer
  /// landed, and an empty uid fell back to the unscoped key. Callers
  /// skip the cache entirely when there is no uid to scope to.
  String _scopedPrefKey(String base, String uid) => '$base:$uid';

  Future<void> _load() async {
    // A retry tapped during a save would land its older answer over
    // the save; the save bumps the generation for the same reason.
    // A load landing while the review sheet is open would move the
    // draft and baseline under the list the member is reading, and
    // the save would then write values nobody reviewed.
    if (_savingDraft || _reviewOpen) return;
    final generation = ++_loadGeneration;
    final user = widget.repository.currentUser;
    final uid = user?.uid ?? '';
    bool superseded() => generation != _loadGeneration;
    bool accountChanged() =>
        (widget.repository.currentUser?.uid ?? '') != uid;
    unawaited(_applyPendingOnboardingName(uid: uid, email: user?.email));
    // Version and patch answer immediately, on their own: they used to
    // wait behind the remote preferences read.
    unawaited(_loadVersionAndPatch(generation));
    SharedPreferences? prefs;
    try {
      prefs = await SharedPreferences.getInstance();
    } catch (_) {}
    if (superseded() || !mounted) return;
    if (accountChanged()) {
      // The account switched while the cache was opening: start over
      // for whoever is signed in now instead of applying (or caching)
      // the previous account's values on their screen.
      unawaited(_load());
      return;
    }
    if (uid.isNotEmpty) {
      // All four switches have a local cache; show it while the
      // account copy is on its way. A switch already flipped by hand
      // keeps the member's value and its old baseline: on a retry
      // this phase used to overwrite the unsaved draft with the
      // cached copy, and the stale touched mark then turned the
      // remote answer into a phantom change nobody made.
      final cached = <String, bool?>{
        for (final entry in _prefKeys.entries)
          entry.key: settingsCachedPreference(
              prefs?.get(_scopedPrefKey(entry.value, uid))),
      };
      if (cached.values.every((value) => value != null)) {
        setState(() {
          _applyCachedPrefs({
            for (final entry in cached.entries) entry.key: entry.value!,
          });
          _prefsKnown = true;
        });
      }
    }
    NotificationPreferences? remote;
    try {
      remote = await widget.repository.loadNotificationPreferences();
    } catch (_) {
      remote = null;
    }
    if (superseded() || !mounted) return;
    if (accountChanged()) {
      unawaited(_load());
      return;
    }
    if (remote == null) {
      // Unknown stays unknown: no invented baseline for a later save to
      // write over the account. Cached values (when they exist) remain,
      // with a retry door either way.
      setState(() => _prefsLoadFailed = true);
      return;
    }
    final values = <String, bool>{
      'notifications': remote.pushEnabled,
      'email': remote.emailAlerts,
      'rank': remote.rankUpdates,
      'weekly': remote.weeklyReports,
    };
    setState(() {
      _savedNotifications = values['notifications']!;
      _savedEmailAlerts = values['email']!;
      _savedRankUpdates = values['rank']!;
      _savedWeeklySummary = values['weekly']!;
      // A switch already flipped by hand keeps the member's value; the
      // remote answer only becomes its baseline.
      if (!_touched.contains('notifications')) {
        _notifications = values['notifications']!;
      }
      if (!_touched.contains('email')) _emailAlerts = values['email']!;
      if (!_touched.contains('rank')) _rankUpdates = values['rank']!;
      if (!_touched.contains('weekly')) _weeklySummary = values['weekly']!;
      // A flip that now matches the account (flipped back, or another
      // device made the same change) is no longer a change at all.
      _syncTouched();
      _prefsKnown = true;
      _prefsLoadFailed = false;
    });
    await _cachePrefs(values, uid,
        stillCurrent: () => !superseded());
  }

  /// Cached values become draft and baseline only for switches the
  /// member has not flipped; a flipped switch keeps its draft (and
  /// its baseline, until the account copy answers).
  void _applyCachedPrefs(Map<String, bool> cached) {
    if (!_touched.contains('notifications')) {
      _notifications = _savedNotifications = cached['notifications']!;
    }
    if (!_touched.contains('email')) {
      _emailAlerts = _savedEmailAlerts = cached['email']!;
    }
    if (!_touched.contains('rank')) {
      _rankUpdates = _savedRankUpdates = cached['rank']!;
    }
    if (!_touched.contains('weekly')) {
      _weeklySummary = _savedWeeklySummary = cached['weekly']!;
    }
  }

  /// [_touched] is exactly "draft differs from baseline", recomputed
  /// wherever either side moves, so no stale mark survives a discard,
  /// a flip back, or a remote answer that caught up with the draft.
  void _syncTouched() {
    _touched
      ..clear()
      ..addAll([
        if (_notifications != _savedNotifications) 'notifications',
        if (_emailAlerts != _savedEmailAlerts) 'email',
        if (_rankUpdates != _savedRankUpdates) 'rank',
        if (_weeklySummary != _savedWeeklySummary) 'weekly',
      ]);
  }

  Future<bool> _cachePrefs(Map<String, bool> values, String uid,
      {bool Function()? stillCurrent}) {
    // No account to scope to: nothing is cached, and that is not a
    // failure to report — the account copy is the save that counts.
    if (uid.isEmpty) return Future<bool>.value(true);
    final run = _cacheChain.then((_) async {
      var ok = true;
      for (final entry in values.entries) {
        if (stillCurrent != null && !stillCurrent()) return ok;
        ok = await _setPreference(
                _scopedPrefKey(_prefKeys[entry.key]!, uid), entry.value) &&
            ok;
      }
      return ok;
    });
    _cacheChain = run.then((_) {}, onError: (_) {});
    return run;
  }

  Future<void> _loadVersionAndPatch([int? generation]) async {
    bool superseded() =>
        generation != null && generation != _loadGeneration;
    try {
      final info = await PackageInfo.fromPlatform();
      if (mounted && !superseded()) {
        setState(() =>
            _versionLabel = settingsVersionLabel(info.version, info.buildNumber));
      }
    } catch (_) {}
    ({bool known, int? number}) patch;
    try {
      patch = await ShorebirdPatchService().currentPatch();
    } catch (_) {
      // A patch read that throws is «unknown», never a stuck
      // «checking» line or an unhandled async error.
      patch = (known: false, number: null);
    }
    if (!mounted || superseded()) return;
    setState(() {
      _patchNumber = patch.number;
      _patchState = !patch.known
          ? SettingsPatchState.unknown
          : patch.number == null
              ? SettingsPatchState.none
              : SettingsPatchState.running;
    });
  }

  /// The manual door in «عن التطبيق»: checks for an app update and a
  /// quick patch, and reports the real outcome — including why a check
  /// could not answer.
  Future<void> _checkUpdatesManually() async {
    if (_checkingUpdates) return;
    setState(() => _checkingUpdates = true);
    // The two checks fail independently: one throwing used to erase
    // the other's answer — a known app update vanished behind a
    // failed patch download, and a downloaded patch behind a failed
    // app check — leaving only a generic «تعذر التحقق».
    UpdateCheckResult result;
    try {
      result = await AppUpdateService().checkForUpdateDetailed();
    } catch (_) {
      result = const UpdateCheckResult.unknown(
          'تعذر التحقق من تحديث التطبيق دلوقتي. جرّب تاني.');
    }
    var patchReady = false;
    var patchCheckFailed = false;
    try {
      patchReady = await ShorebirdPatchService().checkAndDownload();
    } catch (_) {
      patchCheckFailed = true;
    }
    final message = settingsManualUpdateMessage(
      kind: result.kind,
      patchReady: patchReady,
      version: result.info?.version,
      mandatory: result.info?.mandatory ?? false,
      reasonAr: result.reasonAr,
      patchCheckFailed: patchCheckFailed,
    );
    try {
      await _loadVersionAndPatch();
    } catch (_) {}
    // Reset before the mounted check: this refresh used to sit
    // outside any guard, and a throw there left the row stuck on
    // «جاري التحقق» with its tap disabled for the screen's life.
    _checkingUpdates = false;
    if (!mounted) return;
    setState(() {});
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
  }

  /// Sign-out asks first, cannot double-fire (the guard covers the
  /// dialog too, not just the request), and says why when it fails.
  /// The unsaved preview is dropped only once sign-out has actually
  /// happened: dropping it first meant a failed sign-out ate the
  /// member's theme draft for nothing.
  Future<void> _signOut(ThemePref? pref) async {
    if (_signOutFlowActive || _reviewOpen) return;
    if (_savingDraft) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text('استنى الحفظ يخلص الأول، وبعدين سجّل خروجك.')));
      return;
    }
    // The account the dialog is asking about. Confirming after the
    // account changed under the dialog used to sign out whoever
    // signed in next — a person who never saw the question.
    final startUid = widget.repository.currentUser?.uid ?? '';
    setState(() => _signOutFlowActive = true);
    try {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: const Text('تسجيل الخروج؟'),
          content: const Text('هتخرج من حسابك على الجهاز ده.'),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(false),
              child: const Text('إلغاء'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(dialogContext).pop(true),
              child: const Text('تسجيل الخروج'),
            ),
          ],
        ),
      );
      if (confirmed != true || !mounted) return;
      if (!settingsSaveStillForAccount(
          startUid, widget.repository.currentUser?.uid)) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
            content: Text(
                'الحساب اتغيّر، فما سجلناش خروج أي حساب. لو عايز تخرج من الحساب الحالي، جرّب تاني.')));
        return;
      }
      setState(() => _signingOut = true);
      try {
        await widget.repository.signOut();
        // Signed out for real: the preview and the notification
        // draft must not leak into the next account on this device
        // if this screen stays mounted. Marking the known uid null
        // first keeps the auth stream's signed-out event from
        // reloading (and banner-ing) a signed-out screen. But only
        // while nobody is signed in now: an account that arrived
        // during sign-out already reset and loaded through the auth
        // stream, and resetting over it stranded its switches.
        if (settingsSignOutResetApplies(
            widget.repository.currentUser?.uid)) {
          _knownUid = null;
          pref?.discardPreview();
          if (mounted) _resetForAccountSwitch();
        }
      } catch (_) {
        // The failure belongs to the account that asked; whoever is
        // on screen now did not try to sign out.
        if (mounted &&
            settingsSaveStillForAccount(
                startUid, widget.repository.currentUser?.uid)) {
          ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
              content: Text('تعذر تسجيل الخروج دلوقتي. جرّب تاني.')));
        }
      }
    } finally {
      _signingOut = false;
      _signOutFlowActive = false;
      if (mounted) setState(() {});
    }
  }

  /// If the onboarding sheet captured a display name before the email
  /// was verified, the first settings visit on a verified session
  /// applies it through the existing profile update. Best-effort and
  /// silent: the profile screen remains the place to edit the name.
  ///
  /// Bound to the account captured when the load started: the name is
  /// applied only while that same uid/email is still signed in and
  /// the same name is still the pending one for it, re-checked after
  /// every await — an account switch mid-flight used to rename
  /// whoever signed in next, and a clear that failed left the name
  /// pending to overwrite a newer name on the next visit.
  Future<void> _applyPendingOnboardingName(
      {required String uid, required String? email}) async {
    if (_pendingNameInFlight ||
        uid.isEmpty ||
        email == null ||
        email.trim().isEmpty) {
      return;
    }
    _pendingNameInFlight = true;
    bool sameAccount() {
      final user = widget.repository.currentUser;
      return user?.uid == uid &&
          user?.email?.trim().toLowerCase() == email.trim().toLowerCase();
    }

    try {
      final name = await widget.onboardingStore.pendingName(email: email);
      if (name == null || _appliedPendingNameKeys.contains('$uid|$name')) {
        return;
      }
      if (!sameAccount()) return;
      // Still pending for this account, not superseded or cleared
      // while the first read was in flight.
      if (await widget.onboardingStore.pendingName(email: email) != name) {
        return;
      }
      if (!sameAccount()) return;
      await widget.repository.updateOwnProfile(name: name);
      _appliedPendingNameKeys.add('$uid|$name');
      if (sameAccount() &&
          await widget.onboardingStore.pendingName(email: email) == name) {
        await widget.onboardingStore.clearPendingName();
      }
    } catch (_) {
    } finally {
      _pendingNameInFlight = false;
      // A load for the next account that arrived while this one was
      // in flight was turned away by the in-flight guard; run it now
      // instead of leaving that account's pending name unapplied
      // until some later visit.
      if (mounted) {
        final current = widget.repository.currentUser;
        final currentUid = current?.uid ?? '';
        if (currentUid.isNotEmpty && currentUid != uid) {
          unawaited(_applyPendingOnboardingName(
              uid: currentUid, email: current?.email));
        }
      }
    }
  }

  List<_DraftChange> _draftChanges(ThemePref? pref) {
    String onOff(bool value) => value ? 'مفعّل' : 'موقوف';
    return [
      if (pref != null && pref.mode != pref.committedMode)
        _DraftChange(
          Icons.contrast_rounded,
          'المظهر',
          _themeModeLabel(pref.committedMode),
          _themeModeLabel(pref.mode),
        ),
      if (pref != null && pref.accent != pref.committedAccent)
        _DraftChange(
          Icons.palette_outlined,
          'لون التمييز',
          pref.committedAccent.label,
          pref.accent.label,
        ),
      if (_notifications != _savedNotifications)
        _DraftChange(Icons.notifications_active_outlined, 'تنبيهات QuizSpace',
            onOff(_savedNotifications), onOff(_notifications)),
      if (_emailAlerts != _savedEmailAlerts)
        _DraftChange(Icons.mail_outline_rounded, 'تنبيهات البريد',
            onOff(_savedEmailAlerts), onOff(_emailAlerts)),
      if (_rankUpdates != _savedRankUpdates)
        _DraftChange(Icons.emoji_events_outlined, 'تحديثات الترتيب',
            onOff(_savedRankUpdates), onOff(_rankUpdates)),
      if (_weeklySummary != _savedWeeklySummary)
        _DraftChange(Icons.insights_outlined, 'ملخص أسبوعي',
            onOff(_savedWeeklySummary), onOff(_weeklySummary)),
    ];
  }

  void _discardDraft(ThemePref? pref) {
    if (_savingDraft) return;
    pref?.discardPreview();
    setState(() {
      _notifications = _savedNotifications;
      _emailAlerts = _savedEmailAlerts;
      _rankUpdates = _savedRankUpdates;
      _weeklySummary = _savedWeeklySummary;
      // The touched marks go with the draft: left behind, the next
      // load treated the restored values as hand-flipped and turned
      // the account's answer into a phantom change.
      _touched.clear();
    });
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('اتجاهلت التعديلات، وكل حاجة زي ما كانت.')),
    );
  }

  Future<void> _reviewDraft(ThemePref? pref) async {
    if (_reviewOpen || _savingDraft || _signOutFlowActive) return;
    final changes = _draftChanges(pref);
    if (changes.isEmpty) return;
    final reviewUid = widget.repository.currentUser?.uid ?? '';
    // A load still in flight must not move the draft or baseline
    // under the sheet the member is about to read.
    _loadGeneration++;
    _reviewOpen = true;
    try {
      final save = await QsSheet.show<bool>(
        context,
        // QsSheet wraps the builder in its own surface and handle.
        builder: (_) => _DraftReviewSheet(changes: changes),
      );
      if (save == true && mounted) {
        await _applyDraft(pref, expectedUid: reviewUid);
      }
    } finally {
      _reviewOpen = false;
      // The account may have switched under the sheet without the
      // auth stream reaching us; catch up before anything else.
      _onAccountUidChanged(widget.repository.currentUser?.uid);
      _runPendingAccountLoad();
    }
  }

  /// The one save behind the review sheet. Notifications go first: if
  /// the account copy cannot be written, the theme preview stays a
  /// preview and the bar stays up, so nothing half-saves. The writes
  /// themselves are the ones this screen always made.
  ///
  /// Everything is snapshotted when the save starts — the draft, its
  /// baseline, the theme preview, the account uid. Edits made while
  /// the save runs are not part of it: a switch flipped mid-save
  /// keeps its new value and stays dirty against the saved baseline
  /// (it used to be overwritten by the account's answer), and a theme
  /// change after the snapshot is re-previewed, not committed
  /// unreviewed. Leaving mid-save no longer half-saves either: the
  /// route cannot pop while saving (see the PopScope in build), and
  /// if the screen is disposed anyway — a shell tab switch — the
  /// confirmed writes still finish; only the UI updates are skipped.
  Future<void> _applyDraft(ThemePref? pref, {String? expectedUid}) async {
    if (_savingDraft || _signOutFlowActive) return;
    final uid = widget.repository.currentUser?.uid ?? '';
    if (expectedUid != null && uid != expectedUid) {
      // The account switched while the review sheet was open: the
      // reviewed changes belong to the previous member, and the
      // reset already dropped them. Nothing here may save.
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
            content: Text('الحساب اتغيّر، فالتعديلات اللي راجعتها ما اتحفظتش.')));
      }
      return;
    }
    final draft = <String, bool>{
      'notifications': _notifications,
      'email': _emailAlerts,
      'rank': _rankUpdates,
      'weekly': _weeklySummary,
    };
    final baseline = <String, bool>{
      'notifications': _savedNotifications,
      'email': _savedEmailAlerts,
      'rank': _savedRankUpdates,
      'weekly': _savedWeeklySummary,
    };
    final notificationsDirty =
        draft.entries.any((entry) => entry.value != baseline[entry.key]);
    final themeMode = pref?.mode;
    final themeAccent = pref?.accent;
    final committedMode = pref?.committedMode;
    final committedAccent = pref?.committedAccent;
    // A load still in flight must not land its older answer over
    // this save.
    _loadGeneration++;
    setState(() => _savingDraft = true);
    var savedNotifications = false;
    var localCacheOk = true;
    var themeOk = true;
    try {
      if (notificationsDirty) {
        var toSave = NotificationPreferences(
          emailAlerts: draft['email']!,
          rankUpdates: draft['rank']!,
          weeklyReports: draft['weekly']!,
          pushEnabled: draft['notifications']!,
        );
        // The repository writes all four fields at once — there is no
        // partial update to send only the changed ones — so a stale
        // draft would revert a change another device made to a field
        // this member never touched. Re-read the account copy and
        // take its current values for the untouched fields; only the
        // fields changed here override them. If the re-read fails
        // (offline above all, where the save itself queues), fall
        // back to the snapshot rather than refusing the save.
        bool accountChanged() =>
            (widget.repository.currentUser?.uid ?? '') != uid;
        try {
          final fresh = await widget.repository.loadNotificationPreferences();
          if (!accountChanged()) {
            bool pick(String key, bool freshValue) =>
                draft[key] != baseline[key] ? draft[key]! : freshValue;
            toSave = NotificationPreferences(
              emailAlerts: pick('email', fresh.emailAlerts),
              rankUpdates: pick('rank', fresh.rankUpdates),
              weeklyReports: pick('weekly', fresh.weeklyReports),
              pushEnabled: pick('notifications', fresh.pushEnabled),
            );
          }
          // A changed account's fresh copy neither merges into this
          // save nor gets written over: the check below refuses it.
        } catch (_) {
          // Fall through with the snapshot — but only for the account
          // the draft belongs to. A failed re-read used to skip the
          // account check entirely, so a switch during the re-read
          // wrote this account's draft onto whoever signed in next.
        }
        if (accountChanged()) {
          throw const MobileSessionException(
              'الحساب اتغيّر أثناء الحفظ، فالتعديلات ما اتحفظتش.');
        }
        // The account copy goes first: local flags written before a
        // failed account save used to claim a choice the account never
        // accepted. The cache is written only from the account's
        // answer, under the uid captured at the start.
        final saved =
            await widget.repository.saveNotificationPreferences(toSave);
        savedNotifications = true;
        localCacheOk = await _cachePrefs({
          'notifications': saved.pushEnabled,
          'email': saved.emailAlerts,
          'rank': saved.rankUpdates,
          'weekly': saved.weeklyReports,
        }, uid);
        // The cache above is scoped to the captured uid either way;
        // the screen's baseline only adopts the answer while it still
        // shows that account — a switch during the save must not
        // baseline the next account on this one's values.
        if (mounted && !accountChanged()) {
          setState(() {
            // The account's answer is the new baseline. A field still
            // showing its snapshot value adopts the answer; a field
            // flipped during the save keeps the member's newer value
            // and stays dirty against the new baseline.
            if (_notifications == draft['notifications']) {
              _notifications = saved.pushEnabled;
            }
            if (_emailAlerts == draft['email']) {
              _emailAlerts = saved.emailAlerts;
            }
            if (_rankUpdates == draft['rank']) {
              _rankUpdates = saved.rankUpdates;
            }
            if (_weeklySummary == draft['weekly']) {
              _weeklySummary = saved.weeklyReports;
            }
            _savedNotifications = saved.pushEnabled;
            _savedEmailAlerts = saved.emailAlerts;
            _savedRankUpdates = saved.rankUpdates;
            _savedWeeklySummary = saved.weeklyReports;
            _syncTouched();
          });
        }
      }
      if (pref != null &&
          settingsSaveStillForAccount(
              uid, widget.repository.currentUser?.uid)) {
        // Skipped when the account switched during the notification
        // save: the switch already discarded the preview, and
        // committing the snapshot now would re-preview and stamp
        // the previous member's theme onto the next account.
        themeOk = await _commitThemeSnapshot(
            pref, themeMode!, themeAccent!, committedMode!, committedAccent!);
      }
      if (!mounted ||
          !settingsSaveStillForAccount(
              uid, widget.repository.currentUser?.uid)) {
        // The «saved on your account» line belongs to the account
        // that saved, not to whoever is on screen now.
        return;
      }
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(settingsSaveSuccessMessage(
          savedNotifications: savedNotifications,
          localCacheOk: localCacheOk,
          themeOk: themeOk,
        )),
      ));
    } catch (error) {
      if (mounted &&
          settingsSaveStillForAccount(
              uid, widget.repository.currentUser?.uid)) {
        ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text(settingsSaveErrorAr(error))));
      }
    } finally {
      _savingDraft = false;
      if (mounted) setState(() {});
      _runPendingAccountLoad();
    }
  }

  /// Commits exactly the theme snapshot the review sheet showed.
  /// A preview changed after the snapshot is put back afterwards, so
  /// it stays an unsaved draft instead of being committed unreviewed;
  /// a commit from another door (the drawer) during the save is
  /// newer than the snapshot and is left alone. Returns whether the
  /// choice was actually written to the device.
  Future<bool> _commitThemeSnapshot(
    ThemePref pref,
    ThemeMode snapshotMode,
    QsAccent snapshotAccent,
    ThemeMode committedMode,
    QsAccent committedAccent,
  ) async {
    if (pref.committedMode != committedMode ||
        pref.committedAccent != committedAccent) {
      return true;
    }
    final currentMode = pref.mode;
    final currentAccent = pref.accent;
    if (currentMode != snapshotMode || currentAccent != snapshotAccent) {
      pref.preview(mode: snapshotMode, accent: snapshotAccent);
    }
    final ok = await pref.commitPreview();
    // Only while this screen is still here: re-previewing after
    // dispose resurrects a draft the member already left behind.
    if (mounted &&
        !pref.hasPreview &&
        (currentMode != snapshotMode || currentAccent != snapshotAccent)) {
      pref.preview(mode: currentMode, accent: currentAccent);
    }
    return ok;
  }

  /// One switch flip: move the draft and recompute the touched marks,
  /// so flipping back to the saved value un-marks the switch.
  void _flipDraft(String key, bool value) {
    // The rows disable themselves while the saved values are
    // unknown; keep the draft itself just as closed.
    if (!_prefsKnown) return;
    setState(() {
      switch (key) {
        case 'notifications':
          _notifications = value;
        case 'email':
          _emailAlerts = value;
        case 'rank':
          _rankUpdates = value;
        case 'weekly':
          _weeklySummary = value;
      }
      _syncTouched();
    });
  }

  Future<bool> _setPreference(String key, bool value) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      return await prefs.setBool(key, value);
    } catch (_) {
      return false;
    }
  }

  /// Opens one door at a time, releasing the guard when it closes
  /// (however it closes — back, barrier, or the account leaving
  /// under it), so the next tap opens it again.
  Future<void> _openDoor(Future<void> Function() open) async {
    if (_doorOpen) return;
    _doorOpen = true;
    try {
      await open();
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
            content: Text('معرفناش نفتح الصفحة دي دلوقتي. جرّب تاني.')));
      }
    } finally {
      _doorOpen = false;
    }
  }

  void _openPermissions() {
    // Same door as the profile: the origin-aware paper sheet.
    unawaited(_openDoor(() => QsSheet.show<void>(
          context,
          builder: (_) => const PermissionsSheet(),
        )));
  }

  @override
  Widget build(BuildContext context) {
    final pref = ThemeScope.maybeOf(context);
    if (pref == null) return _buildSheet(context, null);
    // The draft bar and the appearance card read the preview straight
    // off the pref, so a commit from the drawer resolves them here too.
    return ListenableBuilder(
      listenable: pref,
      builder: (context, _) => _buildSheet(context, pref),
    );
  }

  Widget _buildSheet(BuildContext context, ThemePref? pref) {
    _lastPref = pref;
    final t = context.qs;
    final canPop = Navigator.of(context).canPop();
    final changes = _draftChanges(pref);
    final dirty = changes.isNotEmpty;
    var index = 0;
    QsRise rise(Widget child) => QsRise(index: index++, child: child);

    // Leaving mid-save used to half-save (notifications written, the
    // theme preview dropped with the screen, the cache stale): the
    // route cannot pop until the save settles. A shell tab switch
    // cannot be blocked from here, so _applyDraft also finishes its
    // confirmed writes even if this screen is disposed.
    return PopScope(
      canPop: !_savingDraft,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) {
          ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
              content: Text('استنى الحفظ يخلص الأول.')));
        }
      },
      child: QsPaper(
        child: Stack(
        children: [
          ListView(
            padding: EdgeInsets.fromLTRB(
              QsSpace.page,
              QsSpace.lg,
              QsSpace.page,
              // Room to scroll the last card clear of the draft bar
              // while it is up.
              dirty ? 132 : QsSpace.xl,
            ),
            children: [
              if (canPop) ...[
                Align(
                  alignment: AlignmentDirectional.centerStart,
                  // maybePop, not the default pop: the PopScope above
                  // (no leaving mid-save) only gates maybePop.
                  child: QsBackButton(
                      onPressed: () => Navigator.of(context).maybePop()),
                ),
                const SizedBox(height: QsSpace.md),
              ],
              if (pref != null) ...[
                rise(const _GroupHeader(
                  icon: Icons.palette_outlined,
                  title: 'المظهر',
                  subtitle:
                      'جرّب الشكل ولون التمييز على طول، واحفظ من شريط المراجعة.',
                )),
                const SizedBox(height: QsSpace.sm),
                // Locked while a save runs: a second theme tap in
                // that window raced the commit and could invert the
                // order the member picked in.
                rise(_AppearanceCard(pref: pref, enabled: !_savingDraft)),
                const SizedBox(height: QsSpace.xl),
                rise(const _GroupHeader(
                  icon: Icons.speed_rounded,
                  title: 'تقليل الأنيميشن',
                  subtitle: 'حسب الجهاز بيخفف لوحده على الهواتف الضعيفة.',
                )),
                const SizedBox(height: QsSpace.sm),
                rise(const _MotionModeCard()),
                const SizedBox(height: QsSpace.xl),
              ],
              rise(const _GroupHeader(
                icon: Icons.apps_rounded,
                title: 'أيقونة التطبيق',
                subtitle:
                    'غيّر شكل الأيقونة على الشاشة الرئيسية، أو سيبها تتغير مع المناسبات.',
              )),
              const SizedBox(height: QsSpace.sm),
              rise(const AppIconPicker()),
              const SizedBox(height: QsSpace.xl),
              rise(const _GroupHeader(
                icon: Icons.notifications_active_outlined,
                title: 'التنبيهات',
                subtitle: 'اختار اللي يوصلك من QuizSpace، وبعدين راجع واحفظ.',
              )),
              const SizedBox(height: QsSpace.sm),
              if (_prefsLoadFailed) ...[
                rise(QsCard(
                  padding: const EdgeInsets.symmetric(
                      horizontal: QsSpace.md, vertical: QsSpace.sm),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          _prefsKnown
                              ? 'معرفناش نحدّث تفضيلات الإشعارات من حسابك، واللي ظاهر نسخة الجهاز.'
                              : 'معرفناش نقرأ تفضيلات الإشعارات من حسابك، فالمفاتيح مقفولة لحد ما نعرفها.',
                          style: QsType.small(t).copyWith(height: 1.45),
                        ),
                      ),
                      TextButton(
                        onPressed: _savingDraft ? null : _load,
                        child: const Text('حاول تاني'),
                      ),
                    ],
                  ),
                )),
                const SizedBox(height: QsSpace.sm),
              ],
              rise(
                QsCard(
                  padding: EdgeInsets.zero,
                  child: Column(
                    children: [
                      _SettingSwitch(
                        value: _notifications,
                        changed: _notifications != _savedNotifications,
                        onChanged: _prefsKnown
                            ? (value) => _flipDraft('notifications', value)
                            : null,
                        title: 'تنبيهات QuizSpace',
                        subtitle: 'تفعيل أو إيقاف التنبيهات من داخل التطبيق',
                        icon: Icons.notifications_active_outlined,
                      ),
                      Divider(height: 1, color: t.line),
                      _SettingSwitch(
                        value: _emailAlerts,
                        changed: _emailAlerts != _savedEmailAlerts,
                        onChanged: _prefsKnown
                            ? (value) => _flipDraft('email', value)
                            : null,
                        title: 'تنبيهات البريد',
                        subtitle: 'رسائل عند إنشاء أو تحديث اختبار',
                        icon: Icons.mail_outline_rounded,
                      ),
                      Divider(height: 1, color: t.line),
                      _SettingSwitch(
                        value: _rankUpdates,
                        changed: _rankUpdates != _savedRankUpdates,
                        onChanged: _prefsKnown
                            ? (value) => _flipDraft('rank', value)
                            : null,
                        title: 'تحديثات الترتيب',
                        subtitle: 'تنبيهات تغيّر ترتيبك في المتصدرين',
                        icon: Icons.emoji_events_outlined,
                      ),
                      Divider(height: 1, color: t.line),
                      _SettingSwitch(
                        value: _weeklySummary,
                        changed: _weeklySummary != _savedWeeklySummary,
                        onChanged: _prefsKnown
                            ? (value) => _flipDraft('weekly', value)
                            : null,
                        title: 'ملخص أسبوعي',
                        subtitle: 'تذكير اختياري بنشاطك التعليمي',
                        icon: Icons.insights_outlined,
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: QsSpace.xl),
              rise(QsSecuritySection(service: widget.securityService, onSignOut: () => _signOut(pref))),
              const SizedBox(height: QsSpace.xl),
              rise(const _GroupHeader(
                icon: Icons.admin_panel_settings_outlined,
                title: 'الخصوصية والصلاحيات',
              )),
              const SizedBox(height: QsSpace.sm),
              rise(
                QsCard(
                  padding: const EdgeInsets.symmetric(
                      horizontal: QsSpace.md, vertical: QsSpace.md),
                  onTap: _openPermissions,
                  semanticLabel: 'إدارة صلاحيات الهاتف',
                  child: Row(
                    children: [
                      QsIconTile(
                          icon: Icons.admin_panel_settings_outlined,
                          tone: t.accent),
                      const SizedBox(width: QsSpace.sm),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text('إدارة صلاحيات الهاتف',
                                style: QsType.cardTitle(t)
                                    .copyWith(fontSize: 15.5)),
                            const SizedBox(height: 2),
                            Text('نطلب كل صلاحية وقت الحاجة فقط.',
                                style: QsType.micro(t)),
                          ],
                        ),
                      ),
                      Icon(Icons.chevron_left_rounded, color: t.inkFaint),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: QsSpace.xl),
              // Only the tour row needs the shell's callback; the
              // referral door beside it used to vanish with it on
              // the route pushed from «حسابي», for no reason.
              rise(const _GroupHeader(
                icon: Icons.tour_outlined,
                title: 'التعرف على التطبيق',
              )),
              const SizedBox(height: QsSpace.sm),
              rise(
                QsCard(
                  padding: EdgeInsets.zero,
                  child: Column(
                    children: [
                      if (widget.onReplayTour != null) ...[
                        _DoorRow(
                          icon: Icons.tour_outlined,
                          title: 'جولة تعريفية',
                          subtitle: 'خمس خطوات سريعة على أهم أبواب التطبيق.',
                          onTap: widget.onReplayTour!,
                        ),
                        Divider(height: 1, color: t.line),
                      ],
                      _DoorRow(
                        icon: Icons.group_add_outlined,
                        title: 'ادعُ صاحبك',
                        subtitle: 'كودك ورابطك، ونقاط ليك وللي تدعيه.',
                        onTap: () => unawaited(_openDoor(() async {
                          await Navigator.of(context).push(QsRoute(
                              builder: (_) => ReferralScreen(
                                  repository: widget.repository)));
                        })),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: QsSpace.xl),
              rise(const _GroupHeader(
                icon: Icons.description_outlined,
                title: 'الشروط والسياسات',
                subtitle: 'نفس النصوص المنشورة على الموقع.',
              )),
              const SizedBox(height: QsSpace.sm),
              rise(
                QsCard(
                  padding: EdgeInsets.zero,
                  child: Column(
                    children: [
                      for (var i = 0; i < legalPages.length; i++) ...[
                        if (i > 0) Divider(height: 1, color: t.line),
                        _LegalRow(
                          page: legalPages[i],
                          onTap: () => unawaited(_openDoor(() async {
                            await Navigator.of(context).push(QsRoute(
                                builder: (_) =>
                                    LegalPageScreen(page: legalPages[i])));
                          })),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
              const SizedBox(height: QsSpace.xl),
              rise(const _GroupHeader(
                icon: Icons.info_outline_rounded,
                title: 'عن التطبيق',
              )),
              const SizedBox(height: QsSpace.sm),
              rise(
                QsCard(
                  padding: const EdgeInsets.symmetric(
                      horizontal: QsSpace.md, vertical: QsSpace.md),
                  child: Row(
                    children: [
                      Container(
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(QsRadius.tile),
                          border: Border.all(color: t.lineStrong),
                        ),
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(QsRadius.tile),
                          child: Image.asset('assets/quizspace-icon.png',
                              width: 46, height: 46),
                        ),
                      ),
                      const SizedBox(width: QsSpace.sm),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            QsBidiText('Quiz Space',
                                style: QsType.cardTitle(t)
                                    .copyWith(fontSize: 15.5)),
                            const SizedBox(height: 2),
                            if (_versionLabel != null &&
                                _versionLabel!.isNotEmpty)
                              QsBidiText(_versionLabel!,
                                  style: QsType.micro(t)
                                      .copyWith(color: t.ink, fontSize: 12.5)),
                            Text('ده رقم النسخة المثبتة على جهازك دلوقتي.',
                                style: QsType.micro(t)),
                            QsBidiText(settingsPatchLabelFor(_patchState, _patchNumber),
                                style: QsType.micro(t)
                                    .copyWith(color: t.ink, fontSize: 12.5)),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: QsSpace.sm),
              rise(
                QsCard(
                  padding: EdgeInsets.zero,
                  child: _DoorRow(
                    icon: Icons.system_update_alt_rounded,
                    title: 'التحقق من التحديثات',
                    subtitle: _checkingUpdates
                        ? 'جاري التحقق من تحديث التطبيق والتحديث السريع...'
                        : 'تحديث التطبيق والتحديث السريع، دلوقتي.',
                    onTap: _checkingUpdates ? () {} : _checkUpdatesManually,
                  ),
                ),
              ),
              const SizedBox(height: QsSpace.xl),
              rise(
                OutlinedButton.icon(
                  onPressed: _signOutFlowActive ? null : () => _signOut(pref),
                  icon: const Icon(Icons.logout_rounded, size: 19),
                  label: Text(_signingOut ? 'جاري تسجيل الخروج...' : 'تسجيل الخروج'),
                  style: OutlinedButton.styleFrom(
                    minimumSize: const Size.fromHeight(52),
                    foregroundColor: t.brick,
                    backgroundColor: t.paperRaised,
                    side: BorderSide(
                        color: t.brick.withValues(alpha: t.isDark ? .55 : .45)),
                    shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(QsRadius.tile)),
                    textStyle: QsType.button(t, color: t.brick),
                  ),
                ),
              ),
            ],
          ),
          PositionedDirectional(
            start: QsSpace.page,
            end: QsSpace.page,
            bottom: QsSpace.md + MediaQuery.paddingOf(context).bottom,
            child: _DraftBar(
              changeCount: changes.length,
              saving: _savingDraft,
              onDiscard: () => _discardDraft(pref),
              onReview: () => _reviewDraft(pref),
            ),
          ),
        ],
        ),
      ),
    );
  }
}

/// A settings group heading: the group's icon in its tile, the title in
/// the display face, one quiet line under it. The card below it is the
/// group; the heading never sits inside the card.
class _GroupHeader extends StatelessWidget {
  const _GroupHeader({required this.icon, required this.title, this.subtitle});

  final IconData icon;
  final String title;
  final String? subtitle;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        QsIconTile(icon: icon, tone: t.accent, size: 38),
        const SizedBox(width: QsSpace.sm),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(title, style: QsType.section(t)),
              if (subtitle != null) ...[
                const SizedBox(height: 2),
                Text(subtitle!, style: QsType.small(t)),
              ],
            ],
          ),
        ),
      ],
    );
  }
}

/// فاتح / داكن / النظام plus the accent swatches, both previewing live
/// through [ThemePref.preview] — the whole app, this card included,
/// re-inks as you tap, and nothing is written until the review sheet
/// saves. Under «النظام» the card names what the system is showing
/// right now, so the choice never reads as a mystery third theme.
class _AppearanceCard extends StatelessWidget {
  const _AppearanceCard({required this.pref, this.enabled = true});

  final ThemePref pref;

  /// False while a draft save runs: theme taps in that window raced
  /// the commit, so the card dims and stops taking taps until the
  /// save settles (the switches stay live — their mid-save flips are
  /// kept as a new draft).
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    final resolvedDark = Theme.of(context).brightness == Brightness.dark;
    return IgnorePointer(
      ignoring: !enabled,
      child: Opacity(
        opacity: enabled ? 1 : .55,
        child: QsCard(
      padding: const EdgeInsets.all(QsSpace.md),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _AppearancePreview(pref: pref, resolvedDark: resolvedDark),
          const SizedBox(height: QsSpace.md),
          QsSegmentedTabs(
            labels: const ['فاتح', 'داكن', 'النظام'],
            icons: const [
              Icons.light_mode_rounded,
              Icons.dark_mode_rounded,
              Icons.brightness_auto_rounded,
            ],
            selectedIndex: switch (pref.mode) {
              ThemeMode.light => 0,
              ThemeMode.dark => 1,
              ThemeMode.system => 2,
            },
            onSelect: (index) => pref.preview(
              mode: switch (index) {
                0 => ThemeMode.light,
                1 => ThemeMode.dark,
                _ => ThemeMode.system,
              },
            ),
          ),
          const SizedBox(height: QsSpace.md),
          Row(
            children: [
              Icon(Icons.palette_outlined, size: 16, color: t.accent),
              const SizedBox(width: 6),
              Text('لون التمييز',
                  style: QsType.cardTitle(t).copyWith(fontSize: 14.5)),
              const Spacer(),
              AnimatedSwitcher(
                duration: qsReduceMotion(context)
                    ? Duration.zero
                    : QsMotion.tabSwitch,
                child: Text(
                  pref.accent.label,
                  key: ValueKey<QsAccent>(pref.accent),
                  style:
                      QsType.micro(t).copyWith(fontSize: 12.5, color: t.accent),
                ),
              ),
            ],
          ),
          const SizedBox(height: QsSpace.sm),
          Row(
            children: [
              for (final accent in QsAccent.values)
                Expanded(
                  child: _AccentChoice(
                    accent: accent,
                    selected: accent == pref.accent,
                    isDark: resolvedDark,
                    onTap: () => pref.preview(accent: accent),
                  ),
                ),
            ],
          ),
          const SizedBox(height: QsSpace.sm),
          Row(
            children: [
              Icon(
                pref.mode == ThemeMode.system
                    ? Icons.brightness_auto_rounded
                    : resolvedDark
                        ? Icons.dark_mode_rounded
                        : Icons.light_mode_rounded,
                size: 16,
                color: t.accent,
              ),
              const SizedBox(width: 6),
              Expanded(
                child: AnimatedSwitcher(
                  duration: qsReduceMotion(context)
                      ? Duration.zero
                      : QsMotion.tabSwitch,
                  child: Text(
                    pref.hasPreview
                        ? 'دي معاينة مباشرة على التطبيق كله، لسه ما اتحفظتش.'
                        : switch (pref.mode) {
                            ThemeMode.light =>
                              'المظهر الفاتح ثابت، مهما كان نظام الهاتف.',
                            ThemeMode.dark =>
                              'المظهر الداكن ثابت، مهما كان نظام الهاتف.',
                            ThemeMode.system => resolvedDark
                                ? 'النظام دلوقتي داكن، والتطبيق ماشي معاه.'
                                : 'النظام دلوقتي فاتح، والتطبيق ماشي معاه.',
                          },
                    key: ValueKey<String>(
                        '${pref.mode}-${pref.hasPreview}-$resolvedDark'),
                    style: QsType.micro(t).copyWith(fontSize: 12),
                  ),
                ),
              ),
            ],
          ),
        ],
        ),
        ),
      ),
    );
  }
}

/// A pressed-in miniature of the app — sheet, lines, hero button and a
/// switch — painted from the previewed tokens, so the draft is visible
/// in one glance even before the eye takes in the whole screen.
class _AppearancePreview extends StatelessWidget {
  const _AppearancePreview({required this.pref, required this.resolvedDark});

  final ThemePref pref;
  final bool resolvedDark;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    final preview =
        (resolvedDark ? QsTokens.dark : QsTokens.light).withAccent(pref.accent);
    final duration = qsReduceMotion(context)
        ? Duration.zero
        : const Duration(milliseconds: 420);
    return AnimatedContainer(
      duration: duration,
      curve: Curves.easeInOutCubic,
      padding: const EdgeInsets.all(QsSpace.md),
      decoration: BoxDecoration(
        color: preview.paper,
        borderRadius: BorderRadius.circular(QsRadius.tile),
        border: Border.all(color: preview.lineStrong),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              AnimatedContainer(
                duration: duration,
                width: 34,
                height: 34,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: preview.paperRaised,
                  border: Border.all(color: preview.brass, width: 1.6),
                ),
                child:
                    Icon(Icons.quiz_outlined, size: 17, color: preview.accent),
              ),
              const SizedBox(width: QsSpace.sm),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    AnimatedContainer(
                      duration: duration,
                      width: 92,
                      height: 9,
                      decoration: BoxDecoration(
                        color: preview.ink,
                        borderRadius: BorderRadius.circular(99),
                      ),
                    ),
                    const SizedBox(height: 6),
                    AnimatedContainer(
                      duration: duration,
                      width: 58,
                      height: 7,
                      decoration: BoxDecoration(
                        color: preview.inkFaint,
                        borderRadius: BorderRadius.circular(99),
                      ),
                    ),
                  ],
                ),
              ),
              // Miniature switch, on, in the previewed accent.
              AnimatedContainer(
                duration: duration,
                width: 40,
                height: 23,
                padding: const EdgeInsets.all(2.5),
                decoration: BoxDecoration(
                  color: preview.brass,
                  borderRadius: BorderRadius.circular(99),
                ),
                child: Align(
                  alignment: AlignmentDirectional.centerEnd,
                  child: AnimatedContainer(
                    duration: duration,
                    width: 18,
                    height: 18,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: preview.onBrass,
                    ),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: QsSpace.md),
          Row(
            children: [
              Expanded(
                child: AnimatedContainer(
                  duration: duration,
                  height: 36,
                  decoration: BoxDecoration(
                    color: preview.primaryFill,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: preview.brass),
                  ),
                  child: Center(
                    child: Text(
                      'ابدأ اختبار',
                      style: QsType.micro(preview).copyWith(
                        color: preview.onPrimary,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: QsSpace.sm),
              AnimatedContainer(
                duration: duration,
                height: 36,
                padding: const EdgeInsets.symmetric(horizontal: 12),
                decoration: BoxDecoration(
                  color: preview.paperRaised,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: preview.lineStrong),
                ),
                child: Center(
                  child: Text(
                    'ألعاب',
                    style:
                        QsType.micro(preview).copyWith(color: preview.accent),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: QsSpace.sm),
          Row(
            children: [
              Icon(Icons.visibility_outlined, size: 14, color: t.inkFaint),
              const SizedBox(width: 5),
              Expanded(
                child: Text('معاينة مباشرة',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: QsType.micro(t)),
              ),
              const SizedBox(width: QsSpace.sm),
              Flexible(
                child: AnimatedSwitcher(
                  duration: qsReduceMotion(context)
                      ? Duration.zero
                      : QsMotion.tabSwitch,
                  child: Text(
                    '${_themeModeLabel(pref.mode)} · ${pref.accent.label}',
                    key: ValueKey<String>('${pref.mode}-${pref.accent}'),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: QsType.micro(t).copyWith(color: t.accent),
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// One accent swatch: a stamped disc that rings and checks itself when
/// picked, its name under it. The whole column is the 44dp+ target.
class _AccentChoice extends StatelessWidget {
  const _AccentChoice({
    required this.accent,
    required this.selected,
    required this.isDark,
    required this.onTap,
  });

  final QsAccent accent;
  final bool selected;
  final bool isDark;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    final reduced = qsReduceMotion(context);
    final duration = reduced ? Duration.zero : QsMotion.tabSwitch;
    return QsPressable(
      borderRadius: QsRadius.tile,
      semanticLabel: 'لون التمييز ${accent.label}',
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Column(
          children: [
            AnimatedContainer(
              duration: duration,
              curve: QsMotion.easeTravel,
              width: 46,
              height: 46,
              padding: const EdgeInsets.all(3),
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                border: Border.all(
                  color: selected ? t.ink : t.lineStrong,
                  width: selected ? 2.2 : 1,
                ),
              ),
              child: AnimatedContainer(
                duration: duration,
                curve: QsMotion.easeTravel,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: accent.swatch(isDark: isDark),
                ),
                child: AnimatedScale(
                  duration: duration,
                  curve: QsMotion.easeEnter,
                  scale: selected ? 1 : 0,
                  child: Icon(
                    Icons.check_rounded,
                    size: 19,
                    color: isDark ? QsTokens.dark.paper : QsTokens.light.ink,
                  ),
                ),
              ),
            ),
            const SizedBox(height: 5),
            AnimatedDefaultTextStyle(
              duration: duration,
              style: QsType.micro(t).copyWith(
                fontSize: 12,
                color: selected ? t.ink : t.inkSoft,
                fontWeight: selected ? FontWeight.w800 : FontWeight.w600,
              ),
              child: Text(accent.label,
                  maxLines: 1, overflow: TextOverflow.ellipsis),
            ),
          ],
        ),
      ),
    );
  }
}

/// The floating draft bar: rises in while there is something unsaved,
/// names how much, and carries the two exits. It never blocks the
/// sheet under it once it has settled away.
class _DraftBar extends StatelessWidget {
  const _DraftBar({
    required this.changeCount,
    required this.saving,
    required this.onDiscard,
    required this.onReview,
  });

  final int changeCount;
  final bool saving;
  final VoidCallback onDiscard;
  final VoidCallback onReview;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    final visible = changeCount > 0;
    final reduced = qsReduceMotion(context);
    return IgnorePointer(
      ignoring: !visible,
      child: ExcludeSemantics(
        excluding: !visible,
        child: AnimatedSlide(
          duration: reduced ? Duration.zero : QsMotion.sheet,
          curve: visible ? QsMotion.easeEnter : QsMotion.easeExit,
          offset: visible ? Offset.zero : const Offset(0, 1.6),
          child: AnimatedOpacity(
            duration: reduced ? Duration.zero : QsMotion.fadeIn,
            opacity: visible ? 1 : 0,
            child: Container(
              padding: const EdgeInsetsDirectional.fromSTEB(
                  QsSpace.md, QsSpace.sm, QsSpace.sm, QsSpace.sm),
              decoration: BoxDecoration(
                color: t.ink,
                borderRadius: BorderRadius.circular(QsRadius.card),
                border: Border.all(color: t.brass),
                boxShadow: t.hardShadow(dx: 3, dy: 4),
              ),
              child: Row(
                children: [
                  Icon(Icons.edit_note_rounded, size: 20, color: t.brassBright),
                  const SizedBox(width: QsSpace.sm),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          'تعديلات غير محفوظة',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: QsType.body(t).copyWith(
                            color: t.paper,
                            fontSize: 13.5,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                        Text(
                          changeCount == 0
                              ? 'اتحفظت التعديلات'
                              : changeCount == 1
                                  ? 'تغيير واحد مستني المراجعة'
                                  : '$changeCount تغييرات مستنية المراجعة',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: QsType.micro(t)
                              .copyWith(color: t.paper.withValues(alpha: .75)),
                        ),
                      ],
                    ),
                  ),
                  TextButton(
                    onPressed: saving ? null : onDiscard,
                    style: TextButton.styleFrom(
                      foregroundColor: t.paper,
                      minimumSize: const Size(0, 44),
                      padding: const EdgeInsets.symmetric(horizontal: 10),
                      textStyle: QsType.button(t, color: t.paper)
                          .copyWith(fontSize: 13.5),
                    ),
                    child: const Text('تجاهل'),
                  ),
                  const SizedBox(width: 4),
                  FilledButton(
                    onPressed: saving ? null : onReview,
                    style: FilledButton.styleFrom(
                      backgroundColor: t.brass,
                      foregroundColor: t.onBrass,
                      minimumSize: const Size(0, 44),
                      padding: const EdgeInsets.symmetric(horizontal: 16),
                      shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(QsRadius.tile)),
                      textStyle: QsType.button(t, color: t.onBrass)
                          .copyWith(fontSize: 13.5),
                    ),
                    child: saving
                        ? SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(
                                strokeWidth: 2, color: t.onBrass),
                          )
                        : const Text('مراجعة'),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// The review sheet: every draft change, old → new, then the save.
/// «رجوع» closes without touching the draft.
class _DraftReviewSheet extends StatelessWidget {
  const _DraftReviewSheet({required this.changes});

  final List<_DraftChange> changes;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    // The sheet route sits above the screen's own Directionality in
    // some embeddings; the review always reads right to left.
    return Directionality(
      textDirection: TextDirection.rtl,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(
            QsSpace.page, QsSpace.sm, QsSpace.page, QsSpace.lg),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text('مراجعة التعديلات', style: QsType.title(t)),
            const SizedBox(height: 4),
            Text(
              'دي التعديلات اللي هتتحفظ. المظهر بيتثبت على الجهاز، والتنبيهات على حسابك.',
              style: QsType.small(t).copyWith(height: 1.55),
            ),
            const SizedBox(height: QsSpace.md),
            for (var i = 0; i < changes.length; i++) ...[
              if (i > 0) Divider(height: 1, color: t.line),
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 10),
                child: Row(
                  children: [
                    QsIconTile(icon: changes[i].icon, tone: t.accent, size: 38),
                    const SizedBox(width: QsSpace.sm),
                    Expanded(
                      child: Text(changes[i].title,
                          style: QsType.cardTitle(t).copyWith(fontSize: 15)),
                    ),
                    Text(changes[i].from,
                        style: QsType.micro(t).copyWith(fontSize: 12.5)),
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 6),
                      // Forward in RTL points left, toward the new value.
                      child: Icon(Icons.arrow_forward_rounded,
                          size: 15, color: t.accent),
                    ),
                    Text(
                      changes[i].to,
                      style: QsType.micro(t).copyWith(
                        fontSize: 12.5,
                        color: t.accent,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ],
                ),
              ),
            ],
            const SizedBox(height: QsSpace.md),
            QsPrimaryButton(
              label: 'حفظ التعديلات',
              icon: Icons.check_rounded,
              onPressed: () => Navigator.of(context).pop(true),
            ),
            const SizedBox(height: QsSpace.sm),
            QsGhostButton(
              label: 'رجوع من غير حفظ',
              onPressed: () => Navigator.of(context).pop(false),
            ),
          ],
        ),
      ),
    );
  }
}

/// One notification row: the whole row is the switch, the thumb travels
/// in the accent, and a changed-but-unsaved row carries its «اتغيّر»
/// stamp until the review saves or discards it.
class _SettingSwitch extends StatelessWidget {
  const _SettingSwitch({
    required this.value,
    required this.changed,
    required this.onChanged,
    required this.title,
    required this.subtitle,
    required this.icon,
  });

  final bool value;
  final bool changed;

  /// Null while the saved value is unknown: the row shows but cannot be
  /// flipped into a guess.
  final ValueChanged<bool>? onChanged;
  final String title;
  final String subtitle;
  final IconData icon;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    return QsPressable(
      borderRadius: QsRadius.tile,
      squashX: 1.005,
      squashY: 0.985,
      onTap: onChanged == null ? null : () => onChanged!(!value),
      child: Container(
        constraints: const BoxConstraints(minHeight: 64),
        padding: const EdgeInsets.symmetric(
            horizontal: QsSpace.md, vertical: QsSpace.sm),
        child: Row(
          children: [
            QsIconTile(
              icon: icon,
              tone: value ? t.accent : t.inkFaint,
              size: 38,
            ),
            const SizedBox(width: QsSpace.sm),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Flexible(
                        child: Text(title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: QsType.cardTitle(t).copyWith(fontSize: 15)),
                      ),
                      AnimatedSwitcher(
                        duration: qsReduceMotion(context)
                            ? Duration.zero
                            : QsMotion.tabSwitch,
                        child: changed
                            ? Padding(
                                key: const ValueKey<bool>(true),
                                padding:
                                    const EdgeInsetsDirectional.only(start: 7),
                                child: QsPill(
                                  label: 'اتغيّر',
                                  tone: QsPillTone.brass,
                                ),
                              )
                            : const SizedBox.shrink(key: ValueKey<bool>(false)),
                      ),
                    ],
                  ),
                  const SizedBox(height: 2),
                  Text(subtitle, style: QsType.micro(t)),
                ],
              ),
            ),
            const SizedBox(width: QsSpace.sm),
            QsAnimatedSwitch(
              value: value,
              semanticLabel: title,
              onChanged: onChanged,
            ),
          ],
        ),
      ),
    );
  }
}

/// One legal page door in settings: icon, the page's own title, chevron.
class _LegalRow extends StatelessWidget {
  const _LegalRow({required this.page, required this.onTap});

  final LegalPageContent page;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    return QsPressable(
      borderRadius: QsRadius.tile,
      squashX: 1.01,
      squashY: 0.97,
      semanticLabel: page.title,
      onTap: onTap,
      child: Container(
        constraints: const BoxConstraints(minHeight: 52),
        padding:
            const EdgeInsets.symmetric(horizontal: QsSpace.md, vertical: 8),
        child: Row(
          children: [
            QsIconTile(icon: page.icon, tone: t.accent, size: 38),
            const SizedBox(width: QsSpace.sm),
            Expanded(
              child: Text(page.title,
                  style: QsType.cardTitle(t).copyWith(fontSize: 15)),
            ),
            Icon(Icons.chevron_left_rounded, color: t.inkFaint),
          ],
        ),
      ),
    );
  }
}

/// One settings door row: icon tile, title, subtitle, chevron.
class _DoorRow extends StatelessWidget {
  const _DoorRow({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.onTap,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    return QsPressable(
      borderRadius: QsRadius.tile,
      squashX: 1.01,
      squashY: 0.97,
      semanticLabel: title,
      onTap: onTap,
      child: Container(
        constraints: const BoxConstraints(minHeight: 56),
        padding:
            const EdgeInsets.symmetric(horizontal: QsSpace.md, vertical: 8),
        child: Row(
          children: [
            QsIconTile(icon: icon, tone: t.accent, size: 38),
            const SizedBox(width: QsSpace.sm),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title,
                      style: QsType.cardTitle(t).copyWith(fontSize: 15)),
                  const SizedBox(height: 2),
                  Text(subtitle, style: QsType.micro(t)),
                ],
              ),
            ),
            Icon(Icons.chevron_left_rounded, color: t.inkFaint),
          ],
        ),
      ),
    );
  }
}

class _MotionModeCard extends StatelessWidget {
  const _MotionModeCard();
  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    return ListenableBuilder(
      listenable: QsMotionPref.instance,
      builder: (context, _) => QsCard(
        padding: const EdgeInsets.all(QsSpace.md),
        child: Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final (mode, label) in const [
              (QsMotionMode.auto, 'حسب الجهاز'),
              (QsMotionMode.full, 'كامل'),
              (QsMotionMode.reduced, 'مخفف'),
              (QsMotionMode.off, 'إيقاف'),
            ])
              ChoiceChip(
                label: Text(label),
                selected: QsMotionPref.instance.mode == mode,
                selectedColor: const Color(0xFFC8F169),
                labelStyle: TextStyle(
                  fontWeight: FontWeight.w800,
                  color: QsMotionPref.instance.mode == mode
                      ? const Color(0xFF101014)
                      : t.ink,
                ),
                onSelected: (selected) async {
                  // Tapping the already-selected chip reports a
                  // deselection; re-writing the same mode is not a
                  // choice, and there is no «no mode» to fall to.
                  if (!selected) return;
                  final previous = QsMotionPref.instance.mode;
                  if (previous == mode) return;
                  final saved =
                      await QsMotionPref.instance.setMode(mode);
                  if (saved) return;
                  // The chip moved but the device write did not:
                  // put the choice back (unless a newer tap already
                  // replaced it) instead of showing a mode the next
                  // launch would silently revert. A newer tap owns
                  // the outcome now — its own save reports for
                  // itself, so this stale failure stays silent
                  // instead of alarming over a choice that saved.
                  if (!settingsMotionShouldRevert(
                      current: QsMotionPref.instance.mode,
                      attempted: mode)) {
                    return;
                  }
                  await QsMotionPref.instance.setMode(previous);
                  if (context.mounted &&
                      QsMotionPref.instance.mode == previous) {
                    ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(
                            content: Text(
                                'معرفناش نحفظ اختيار تقليل الأنيميشن على الجهاز.')));
                  }
                },
              ),
          ],
        ),
      ),
    );
  }
}
