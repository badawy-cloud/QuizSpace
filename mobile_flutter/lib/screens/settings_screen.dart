// «الإعدادات» — appearance, the notification switches, the permissions entry
// point and the build information, on the paper/ink/brass sheet (Phase 3,
// Slice I).
//
// The theme selector reads and writes the same [ThemePref] the drawer
// footer does, through [ThemeScope], so the two selectors can never
// disagree: pick «داكن» here and the drawer's pill is already there.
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
import '../services/onboarding_store.dart';
import '../widgets/app_icon_picker.dart';
import '../widgets/permissions_sheet.dart';
import '../widgets/security_section.dart';
import 'legal_screen.dart';
import 'referral_screen.dart';

/// The honest version line: «إصدار التطبيق X (Y)» from the installed APK.
String settingsVersionLabel(String version, String buildNumber) =>
    'إصدار التطبيق $version ($buildNumber)';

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
  bool _notifications = true;
  bool _emailAlerts = true;
  bool _rankUpdates = true;
  bool _weeklySummary = false;
  // Null until the package metadata resolves. When it never resolves the
  // line is dropped rather than left sitting on a "reading..." placeholder.
  String? _versionLabel;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    _applyPendingOnboardingName();
    // Neither the local store nor the package metadata is allowed to break
    // the page: a switch that cannot read its cached value falls back to
    // the account's value, and the version line stays as it was.
    SharedPreferences? prefs;
    try {
      prefs = await SharedPreferences.getInstance();
    } catch (_) {}
    String? versionLabel = _versionLabel;
    try {
      final info = await PackageInfo.fromPlatform();
      versionLabel = settingsVersionLabel(info.version, info.buildNumber);
    } catch (_) {}
    NotificationPreferences? remote;
    try {
      remote = await widget.repository.loadNotificationPreferences();
    } catch (_) {
      // Keep locally cached values when the account bridge is temporarily
      // unavailable.
    }
    if (!mounted) return;
    setState(() {
      _notifications = remote?.pushEnabled ??
          prefs?.getBool('native_notifications_enabled') ??
          true;
      _emailAlerts = remote?.emailAlerts ?? true;
      _rankUpdates = remote?.rankUpdates ?? true;
      _weeklySummary = remote?.weeklyReports ??
          prefs?.getBool('native_weekly_summary_enabled') ??
          false;
      _versionLabel = versionLabel;
    });
  }

  /// If the onboarding sheet captured a display name before the email
  /// was verified, the first settings visit on a verified session
  /// applies it through the existing profile update. Best-effort and
  /// silent: the profile screen remains the place to edit the name.
  Future<void> _applyPendingOnboardingName() async {
    try {
      final name = await widget.onboardingStore.pendingName();
      if (name == null) return;
      await widget.repository.updateOwnProfile(name: name);
      await widget.onboardingStore.clearPendingName();
    } catch (_) {}
  }

  Future<void> _setPreference(String key, bool value) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(key, value);
    } catch (_) {
      // The account copy is still saved by _saveRemotePreferences().
    }
  }

  Future<void> _saveRemotePreferences() async {
    try {
      final saved = await widget.repository
          .saveNotificationPreferences(NotificationPreferences(
        emailAlerts: _emailAlerts,
        rankUpdates: _rankUpdates,
        weeklyReports: _weeklySummary,
        pushEnabled: _notifications,
      ));
      if (!mounted) return;
      setState(() {
        _notifications = saved.pushEnabled;
        _weeklySummary = saved.weeklyReports;
      });
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
            content: Text('اتحفظت تفضيلات الإشعارات على حسابك.')));
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
            content: Text('اتحفظت محليًا، لكن تعذر مزامنتها مع الحساب الآن.')));
      }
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
    final t = context.qs;
    final canPop = Navigator.of(context).canPop();
    final pref = ThemeScope.maybeOf(context);
    var index = 0;
    QsRise rise(Widget child) => QsRise(index: index++, child: child);

    return QsPaper(
      child: ListView(
        padding: const EdgeInsets.fromLTRB(
            QsSpace.page, QsSpace.lg, QsSpace.page, QsSpace.xl),
        children: [
          if (canPop) ...[
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: const QsBackButton(),
            ),
            const SizedBox(height: QsSpace.md),
          ],
          if (pref != null) ...[
            rise(const QsSectionHeader(
              title: 'المظهر',
              subtitle: 'اختار شكل التطبيق، أو سيبه يمشي مع نظام الهاتف.',
            )),
            const SizedBox(height: QsSpace.sm),
            rise(_ThemeSelectorCard(pref: pref)),
            const SizedBox(height: QsSpace.xl),
          ],
          rise(const QsSectionHeader(
            title: 'أيقونة التطبيق',
            subtitle:
                'غيّر شكل الأيقونة على الشاشة الرئيسية، أو سيبها تتغير مع المناسبات.',
          )),
          const SizedBox(height: QsSpace.sm),
          rise(const AppIconPicker()),
          const SizedBox(height: QsSpace.xl),
          rise(const QsSectionHeader(
              title: 'التنبيهات', subtitle: 'اختار اللي يوصلك من QuizSpace.')),
          const SizedBox(height: QsSpace.sm),
          rise(
            QsCard(
              padding: EdgeInsets.zero,
              child: Column(
                children: [
                  _SettingSwitch(
                    value: _notifications,
                    onChanged: (value) {
                      setState(() => _notifications = value);
                      _setPreference('native_notifications_enabled', value);
                      _saveRemotePreferences();
                    },
                    title: 'تنبيهات QuizSpace',
                    subtitle: 'تفعيل أو إيقاف التنبيهات من داخل التطبيق',
                    icon: Icons.notifications_active_outlined,
                  ),
                  Divider(height: 1, color: t.line),
                  _SettingSwitch(
                    value: _emailAlerts,
                    onChanged: (value) {
                      setState(() => _emailAlerts = value);
                      _saveRemotePreferences();
                    },
                    title: 'تنبيهات البريد',
                    subtitle: 'رسائل عند إنشاء أو تحديث اختبار',
                    icon: Icons.mail_outline_rounded,
                  ),
                  Divider(height: 1, color: t.line),
                  _SettingSwitch(
                    value: _rankUpdates,
                    onChanged: (value) {
                      setState(() => _rankUpdates = value);
                      _saveRemotePreferences();
                    },
                    title: 'تحديثات الترتيب',
                    subtitle: 'تنبيهات تغيّر ترتيبك في المتصدرين',
                    icon: Icons.emoji_events_outlined,
                  ),
                  Divider(height: 1, color: t.line),
                  _SettingSwitch(
                    value: _weeklySummary,
                    onChanged: (value) {
                      setState(() => _weeklySummary = value);
                      _setPreference('native_weekly_summary_enabled', value);
                      _saveRemotePreferences();
                    },
                    title: 'ملخص أسبوعي',
                    subtitle: 'تذكير اختياري بنشاطك التعليمي',
                    icon: Icons.insights_outlined,
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: QsSpace.xl),
          rise(QsSecuritySection(service: widget.securityService)),
          const SizedBox(height: QsSpace.xl),
          rise(const QsSectionHeader(title: 'الخصوصية والصلاحيات')),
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
                            style:
                                QsType.cardTitle(t).copyWith(fontSize: 15.5)),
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
            rise(const QsSectionHeader(title: 'التعرف على التطبيق')),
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
                          builder: (_) =>
                              ReferralScreen(repository: widget.repository))),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: QsSpace.xl),
          ],
          rise(const QsSectionHeader(
              title: 'الشروط والسياسات',
              subtitle: 'نفس النصوص المنشورة على الموقع.')),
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
          rise(const QsSectionHeader(title: 'عن التطبيق')),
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
                            style:
                                QsType.cardTitle(t).copyWith(fontSize: 15.5)),
                        const SizedBox(height: 2),
                        if (_versionLabel != null)
                          QsBidiText(_versionLabel!,
                              style: QsType.micro(t)
                                  .copyWith(color: t.ink, fontSize: 12.5)),
                        Text('ده رقم النسخة المثبتة على جهازك دلوقتي.',
                            style: QsType.micro(t)),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: QsSpace.xl),
          rise(
            OutlinedButton.icon(
              onPressed: widget.repository.signOut,
              icon: const Icon(Icons.logout_rounded, size: 19),
              label: const Text('تسجيل الخروج'),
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
    );
  }
}

/// فاتح / داكن / النظام — the same segmented control, labels and icons as
/// the drawer footer, bound to the same [ThemePref]. Under «النظام» the
/// card names what the system is showing right now, so the choice never
/// reads as a mystery third theme.
class _ThemeSelectorCard extends StatelessWidget {
  const _ThemeSelectorCard({required this.pref});

  final ThemePref pref;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    return QsCard(
      padding: const EdgeInsets.all(QsSpace.md),
      child: ListenableBuilder(
        listenable: pref,
        builder: (context, _) {
          final resolvedDark = Theme.of(context).brightness == Brightness.dark;
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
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
                onSelect: (index) => pref.set(switch (index) {
                  0 => ThemeMode.light,
                  1 => ThemeMode.dark,
                  _ => ThemeMode.system,
                }),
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
                    child: Text(
                      switch (pref.mode) {
                        ThemeMode.light =>
                          'المظهر الفاتح ثابت، مهما كان نظام الهاتف.',
                        ThemeMode.dark =>
                          'المظهر الداكن ثابت، مهما كان نظام الهاتف.',
                        ThemeMode.system => resolvedDark
                            ? 'النظام دلوقتي داكن، والتطبيق ماشي معاه.'
                            : 'النظام دلوقتي فاتح، والتطبيق ماشي معاه.',
                      },
                      style: QsType.micro(t).copyWith(fontSize: 12),
                    ),
                  ),
                ],
              ),
            ],
          );
        },
      ),
    );
  }
}

class _SettingSwitch extends StatelessWidget {
  const _SettingSwitch({
    required this.value,
    required this.onChanged,
    required this.title,
    required this.subtitle,
    required this.icon,
  });

  final bool value;
  final ValueChanged<bool> onChanged;
  final String title;
  final String subtitle;
  final IconData icon;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    return SwitchListTile.adaptive(
      value: value,
      onChanged: onChanged,
      contentPadding:
          const EdgeInsets.symmetric(horizontal: QsSpace.md, vertical: 4),
      secondary: QsIconTile(icon: icon, tone: t.accent, size: 38),
      title: Text(title, style: QsType.cardTitle(t).copyWith(fontSize: 15)),
      subtitle: Text(subtitle, style: QsType.micro(t)),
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
