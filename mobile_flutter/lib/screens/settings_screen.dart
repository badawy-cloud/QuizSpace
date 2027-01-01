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
String settingsVersionLabel(String version, String buildNumber) =>
    'إصدار التطبيق $version ($buildNumber)';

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
      SettingsPatchState.running => 'باتش رقم $patchNumber شغال',
    };

String settingsPatchLabel(int? patchNumber) => settingsPatchLabelFor(
    patchNumber == null ? SettingsPatchState.none : SettingsPatchState.running,
    patchNumber);

/// The Arabic cause of a settings save failure, from what actually
/// failed — offline, a timeout, an expired session, a refused request —
/// instead of one generic line for everything.
String settingsSaveErrorAr(Object error) {
  final text = error.toString();
  if (text.contains('TimeoutException') || text.contains('timed out')) {
    return 'الحفظ خد وقت طويل ووقف. التعديلات لسه قدامك، جرّب تاني.';
  }
  if (text.contains('SocketException') ||
      text.contains('Failed host lookup') ||
      text.contains('offline') ||
      text.contains('network')) {
    return 'مفيش اتصال بالإنترنت، فالتعديلات ما اتحفظتش على الحساب. هي لسه قدامك، جرّب لما النت يرجع.';
  }
  if (text.contains('401') ||
      text.contains('403') ||
      text.contains('session') ||
      text.contains('unauthorized')) {
    return 'جلستك محتاجة تتجدد، فالحفظ اترفض. سجّل دخولك تاني وجرّب.';
  }
  if (RegExp(r'\b5\d\d\b').hasMatch(text)) {
    return 'السيرفر مش بيرد دلوقتي، فالتعديلات ما اتحفظتش. هي لسه قدامك، جرّب بعد شوية.';
  }
  return 'تعذر حفظ التعديلات على الحساب دلوقتي. التعديلات لسه قدامك، جرّب تاني.';
}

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
    _load();
  }

  @override
  void dispose() {
    // Leaving with an unsaved preview must not leak it into the rest of
    // the app (or the next account on this device).
    _lastPref?.discardPreview();
    super.dispose();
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
  String _scopedPrefKey(String base) {
    final uid = widget.repository.currentUser?.uid ?? '';
    return uid.isEmpty ? base : '$base:$uid';
  }

  Future<void> _load() async {
    _applyPendingOnboardingName();
    // Version and patch answer immediately, on their own: they used to
    // wait behind the remote preferences read.
    _loadVersionAndPatch();
    SharedPreferences? prefs;
    try {
      prefs = await SharedPreferences.getInstance();
    } catch (_) {}
    // All four switches have a local cache; show it while the account
    // copy is on its way.
    final cached = <String, bool?>{
      for (final entry in _prefKeys.entries)
        entry.key: prefs?.getBool(_scopedPrefKey(entry.value)),
    };
    if (mounted && cached.values.every((value) => value != null)) {
      setState(() {
        _applyPrefs(cached['notifications']!, cached['email']!,
            cached['rank']!, cached['weekly']!);
        _prefsKnown = true;
      });
    }
    NotificationPreferences? remote;
    try {
      remote = await widget.repository.loadNotificationPreferences();
    } catch (_) {
      remote = null;
    }
    if (!mounted) return;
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
      _prefsKnown = true;
      _prefsLoadFailed = false;
    });
    await _cachePrefs(values);
  }

  void _applyPrefs(bool notifications, bool email, bool rank, bool weekly) {
    _notifications = notifications;
    _emailAlerts = email;
    _rankUpdates = rank;
    _weeklySummary = weekly;
    _savedNotifications = notifications;
    _savedEmailAlerts = email;
    _savedRankUpdates = rank;
    _savedWeeklySummary = weekly;
  }

  Future<bool> _cachePrefs(Map<String, bool> values) async {
    var ok = true;
    for (final entry in values.entries) {
      ok = await _setPreference(
              _scopedPrefKey(_prefKeys[entry.key]!), entry.value) &&
          ok;
    }
    return ok;
  }

  Future<void> _loadVersionAndPatch() async {
    try {
      final info = await PackageInfo.fromPlatform();
      if (mounted) {
        setState(() =>
            _versionLabel = settingsVersionLabel(info.version, info.buildNumber));
      }
    } catch (_) {}
    final patch = await ShorebirdPatchService().currentPatch();
    if (!mounted) return;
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
    String message;
    try {
      final patchService = ShorebirdPatchService();
      final result = await AppUpdateService().checkForUpdateDetailed();
      final patchReady = await patchService.checkAndDownload();
      message = switch (result.kind) {
        UpdateCheckKind.upToDate => patchReady
            ? 'نزل تحديث سريع، اقفل التطبيق وافتحه عشان يشتغل.'
            : 'إنت على أحدث نسخة، ومفيش تحديثات جديدة.',
        UpdateCheckKind.update => result.info!.mandatory
            ? 'في تحديث مهم (${result.info!.version}) لازم يتثبت.'
            : 'في تحديث جديد متاح (${result.info!.version}).',
        UpdateCheckKind.unknown => result.reasonAr ??
            'تعذر التحقق من التحديثات دلوقتي. جرّب تاني.',
      };
    } catch (_) {
      message = 'تعذر التحقق من التحديثات دلوقتي. جرّب تاني.';
    }
    await _loadVersionAndPatch();
    if (!mounted) return;
    setState(() => _checkingUpdates = false);
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
  }

  /// Sign-out asks first, cannot double-fire, drops any unsaved preview,
  /// and says why when it fails.
  Future<void> _signOut(ThemePref? pref) async {
    if (_signingOut) return;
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
    pref?.discardPreview();
    setState(() => _signingOut = true);
    try {
      await widget.repository.signOut();
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
            content: Text('تعذر تسجيل الخروج دلوقتي. جرّب تاني.')));
      }
    } finally {
      if (mounted) setState(() => _signingOut = false);
    }
  }

  /// If the onboarding sheet captured a display name before the email
  /// was verified, the first settings visit on a verified session
  /// applies it through the existing profile update. Best-effort and
  /// silent: the profile screen remains the place to edit the name.
  Future<void> _applyPendingOnboardingName() async {
    try {
      final name = await widget.onboardingStore
          .pendingName(email: widget.repository.currentUser?.email);
      if (name == null) return;
      await widget.repository.updateOwnProfile(name: name);
      await widget.onboardingStore.clearPendingName();
    } catch (_) {}
  }

  bool get _notificationsDirty =>
      _notifications != _savedNotifications ||
      _emailAlerts != _savedEmailAlerts ||
      _rankUpdates != _savedRankUpdates ||
      _weeklySummary != _savedWeeklySummary;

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
    });
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('اتجاهلت التعديلات، وكل حاجة زي ما كانت.')),
    );
  }

  Future<void> _reviewDraft(ThemePref? pref) async {
    final changes = _draftChanges(pref);
    if (changes.isEmpty || _savingDraft) return;
    final save = await QsSheet.show<bool>(
      context,
      // QsSheet wraps the builder in its own surface and handle.
      builder: (_) => _DraftReviewSheet(changes: changes),
    );
    if (save == true && mounted) await _applyDraft(pref);
  }

  /// The one save behind the review sheet. Notifications go first: if
  /// the account copy cannot be written, the theme preview stays a
  /// preview and the bar stays up, so nothing half-saves. The writes
  /// themselves are the ones this screen always made.
  Future<void> _applyDraft(ThemePref? pref) async {
    if (_savingDraft) return;
    setState(() => _savingDraft = true);
    var savedNotifications = false;
    var localCacheOk = true;
    try {
      if (_notificationsDirty) {
        // The account copy goes first: local flags written before a
        // failed account save used to claim a choice the account never
        // accepted.
        final saved = await widget.repository
            .saveNotificationPreferences(NotificationPreferences(
          emailAlerts: _emailAlerts,
          rankUpdates: _rankUpdates,
          weeklyReports: _weeklySummary,
          pushEnabled: _notifications,
        ));
        if (!mounted) return;
        setState(() {
          // The account's answer is the new baseline, exactly as the
          // per-tap save used to adopt it.
          _notifications = saved.pushEnabled;
          _emailAlerts = saved.emailAlerts;
          _rankUpdates = saved.rankUpdates;
          _weeklySummary = saved.weeklyReports;
          _savedNotifications = saved.pushEnabled;
          _savedEmailAlerts = saved.emailAlerts;
          _savedRankUpdates = saved.rankUpdates;
          _savedWeeklySummary = saved.weeklyReports;
          _touched.clear();
        });
        savedNotifications = true;
        localCacheOk = await _cachePrefs({
          'notifications': saved.pushEnabled,
          'email': saved.emailAlerts,
          'rank': saved.rankUpdates,
          'weekly': saved.weeklyReports,
        });
      }
      final themeOk = await pref?.commitPreview() ?? true;
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(!themeOk
            ? 'اتحفظت التعديلات، بس المظهر ما اتثبتش على الجهاز وممكن يرجع بعد إعادة الفتح.'
            : !localCacheOk
                ? 'اتحفظت تفضيلات الإشعارات على حسابك، بس نسخة الجهاز ما اتحدثتش.'
                : savedNotifications
                    ? 'اتحفظت تفضيلات الإشعارات على حسابك.'
                    : 'اتحفظت التعديلات.'),
      ));
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text(settingsSaveErrorAr(error))));
      }
    } finally {
      if (mounted) setState(() => _savingDraft = false);
    }
  }

  Future<bool> _setPreference(String key, bool value) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      return await prefs.setBool(key, value);
    } catch (_) {
      return false;
    }
  }

  void _openPermissions() {
    // Same door as the profile: the origin-aware paper sheet.
    QsSheet.show<void>(
      context,
      builder: (_) => const PermissionsSheet(),
    );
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

    return QsPaper(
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
                  child: const QsBackButton(),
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
                rise(_AppearanceCard(pref: pref)),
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
                        onPressed: _load,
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
                            ? (value) => setState(() {
                                  _notifications = value;
                                  _touched.add('notifications');
                                })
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
                            ? (value) => setState(() {
                                  _emailAlerts = value;
                                  _touched.add('email');
                                })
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
                            ? (value) => setState(() {
                                  _rankUpdates = value;
                                  _touched.add('rank');
                                })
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
                            ? (value) => setState(() {
                                  _weeklySummary = value;
                                  _touched.add('weekly');
                                })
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
              if (widget.onReplayTour != null) ...[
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
                        _DoorRow(
                          icon: Icons.tour_outlined,
                          title: 'جولة تعريفية',
                          subtitle: 'خمس خطوات سريعة على أهم أبواب التطبيق.',
                          onTap: widget.onReplayTour!,
                        ),
                        Divider(height: 1, color: t.line),
                        _DoorRow(
                          icon: Icons.group_add_outlined,
                          title: 'ادعُ صاحبك',
                          subtitle: 'كودك ورابطك، ونقاط ليك وللي تدعيه.',
                          onTap: () => Navigator.of(context).push(QsRoute(
                              builder: (_) => ReferralScreen(
                                  repository: widget.repository))),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: QsSpace.xl),
              ],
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
                          onTap: () => Navigator.of(context).push(QsRoute(
                              builder: (_) =>
                                  LegalPageScreen(page: legalPages[i]))),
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
                            if (_versionLabel != null)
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
                  onPressed: _signingOut ? null : () => _signOut(pref),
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
  const _AppearanceCard({required this.pref});

  final ThemePref pref;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    final resolvedDark = Theme.of(context).brightness == Brightness.dark;
    return QsCard(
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
