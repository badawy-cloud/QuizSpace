import 'dart:async';

import 'package:flutter/material.dart';
import 'package:package_info_plus/package_info_plus.dart';

import '../data/quizspace_repository.dart';
import '../design/qs_frames.dart';
import '../design/qs_motion.dart';
import '../design/qs_tokens.dart';
import '../design/qs_widgets.dart';
import '../models/parity_depth3b_models.dart';
import '../services/deep_link_service.dart';
import '../services/push_service.dart';
import '../services/parity_depth3b_stores.dart';
import '../widgets/global_search_sheet.dart';
import '../widgets/nav_drawer.dart';
import '../widgets/notifications_sheet.dart';
import '../widgets/onboarding_tour.dart';
import 'achievements_screen.dart';
import 'billing_screen.dart';
import 'admin_overview_screen.dart';
import 'analytics_screen.dart';
import 'bookmarks_screen.dart';
import 'categories_screen.dart';
import 'classrooms_screen.dart';
import 'community_screen.dart';
import 'messages_screen.dart';
import 'cosmo_screen.dart';
import 'discover_screen.dart';
import 'error_bank_screen.dart';
import 'home_screen.dart';
import 'daily_tasks_screen.dart';
import 'leaderboard_screen.dart';
import 'knowledge_duel_screen.dart';
import 'legal_screen.dart';
import 'mock_exam_screen.dart';
import 'notifications_screen.dart';
import 'offers_screen.dart';
import 'platform_gate_screen.dart';
import 'referral_screen.dart';
import 'public_profile_screen.dart';
import 'profile_customization_screen.dart';
import 'profile_screen.dart';
import 'quiz_creator_screen.dart';
import 'quiz_library_screen.dart';
import 'quiz_solve_screen.dart';
import 'settings_screen.dart';
import 'store_screen.dart';
import 'study_hub_screen.dart';
import 'arcade_screen.dart';
import 'support_screen.dart';
import 'whiteboard_screen.dart';

/// App shell (Phase 3, Slice B): hybrid navigation designed for the
/// phone, not mirrored from the web — a floating bottom bar for the four
/// thumb destinations (الرئيسية، استكشاف، المكافآت والألعاب، حسابي), a
/// grouped drawer carrying every destination, and a contextual
/// top bar. The drawer, the bar and the header all read the one selected
/// state here, so they can never disagree about where the person is.
///
/// The notification bell stands in the top bar now that a real inbox
/// («الإشعارات») and its unread count stand behind it; the drawer row
/// carries the same badge, fed by the same state.
class NativeAppShell extends StatefulWidget {
  const NativeAppShell({super.key, required this.repository, this.initialTab});

  final QuizSpaceRepository repository;

  /// The tab the shell opens on, by its id. The account's own screen is what a
  /// deep link and a test both want to land on; without it the shell starts at
  /// the top of the list.
  final String? initialTab;

  @override
  State<NativeAppShell> createState() => _NativeAppShellState();
}

class _ShellTab {
  const _ShellTab({
    required this.id,
    required this.label,
    required this.title,
    required this.icon,
    required this.selectedIcon,
    required this.page,
  });

  final String id;

  /// The destination's name in the drawer (and the bottom bar, except
  /// «حسابي», whose bar label is its title).
  final String label;

  /// Title the header shows while the tab is open.
  final String title;
  final IconData icon;
  final IconData selectedIcon;
  final Widget page;
}

/// Drawer groups, in order. Every tab appears exactly once across these
/// groups plus the admin row; the bottom bar duplicates its four by
/// design. Labels are the tabs' own — grouping is the only new wording.
const _drawerGroups = <(String, List<String>)>[
  (
    'تعلّم',
    [
      'landing',
      'explore',
      'categories',
      'create',
      'my-quizzes',
      'study-hub',
      'bookmarks',
      'classrooms'
    ]
  ),
  ('تواصل', ['community', 'messages', 'knowledge-duel']),
  (
    'تقدّمي',
    [
      'analytics',
      'mock-exam',
      'error-bank',
      'leaderboard',
      'achievements',
      'rewards',
      'daily-tasks',
      'store',
      'offers',
      'billing'
    ]
  ),
  ('أدوات', ['aichat', 'whiteboard']),
  (
    'حساب',
    ['notifications', 'profile', 'customization', 'settings', 'support']
  ),
];

/// The bottom bar's four thumb destinations, in bar order (start to end,
/// so الرئيسية sits at the right in RTL).
const _bottomTabIds = ['landing', 'explore', 'rewards', 'profile'];

/// The only tabs the bottom bar stands on: its four destinations plus
/// «create», the centre «+»'s own page. Every other tab (Cosmo
/// included) gets the full height with no bar and no reserved strip,
/// and the bar also leaves while the drawer is open.
const _bottomBarTabIds = {'landing', 'explore', 'rewards', 'profile', 'create'};

/// What the system back button does on the shell itself. The thumb
/// destinations (and «create») return home instead of leaving the app;
/// every other tab keeps today's behaviour (back leaves), so a tab
/// with its own back guard — settings mid-save — is never overridden
/// by the shell jumping home underneath it.
enum ShellBackAction { exit, closeDrawer, goHome }

ShellBackAction shellBackActionFor(String selectedTabId,
    {required bool drawerOpen}) {
  if (!_bottomBarTabIds.contains(selectedTabId)) return ShellBackAction.exit;
  if (drawerOpen) return ShellBackAction.closeDrawer;
  return selectedTabId == 'landing'
      ? ShellBackAction.exit
      : ShellBackAction.goHome;
}

/// Where an initial-tab request lands. «admin» waits for the role
/// answer, «notifications» is a sheet over home (it has no page of its
/// own any more), and an unknown id falls back home rather than
/// selecting nothing.
({String tabId, bool pendingAdmin, bool openNotifications})
    shellInitialDestination(String? start, Set<String> knownTabIds) {
  if (start == 'admin') {
    return (tabId: 'landing', pendingAdmin: true, openNotifications: false);
  }
  if (start == 'notifications') {
    return (tabId: 'landing', pendingAdmin: false, openNotifications: true);
  }
  if (start != null && knownTabIds.contains(start)) {
    return (tabId: start, pendingAdmin: false, openNotifications: false);
  }
  return (tabId: 'landing', pendingAdmin: false, openNotifications: false);
}

/// A badge load's answer applies only while it is still the freshest
/// ask and still describes the account signed in now.
bool shellBadgeLoadApplies({
  required int generation,
  required int currentGeneration,
  required String loadUid,
  required String currentUid,
}) =>
    generation == currentGeneration && loadUid == currentUid;

/// Badge counts never render negative, whatever a server row says.
int shellClampBadgeCount(int count) => count < 0 ? 0 : count;

/// While the platform gate blocks the shell, a deep link must not push
/// its page over the gate screen or switch tabs behind it. Legal pages
/// stay reachable (the gate screen itself offers support/legal); every
/// other target queues and replays once the gate lifts.
bool shellTargetQueuesBehindGate(DeepLinkKind kind) =>
    kind != DeepLinkKind.legal;

/// Extra words the global search filter matches per destination, so
/// «نقاط» finds المكافآت and «فلوس» finds الاشتراكات.
const _searchKeywords = <String, String>{
  'landing': 'بيت رئيسي home',
  'explore': 'اكتشف بحث اختبارات discover',
  'categories': 'مواد موضوعات',
  'create': 'صناعة جديد اسئلة',
  'my-quizzes': 'مكتبتي اختباراتي',
  'study-hub': 'مذاكرة جدول ملفاتي خطة اسبوع',
  'bookmarks': 'محفوظة مفضلة',
  'classrooms': 'فصل معلم طلاب',
  'community': 'منشورات ناس',
  'messages': 'شات محادثات inbox',
  'analytics': 'احصائيات تقارير',
  'mock-exam': 'امتحان مؤقت تدريب',
  'knowledge-duel': 'مبارزة تحدي مباشر',
  'error-bank': 'اخطاء مراجعة ذكية',
  'leaderboard': 'ترتيب متصدرين موسم',
  'achievements': 'انجازات شارات مستويات',
  'rewards': 'نقاط العاب مكافات',
  'daily-tasks': 'مهام يومية سلسلة حافز',
  'store': 'متجر شراء نقاط',
  'offers': 'عروض كوبون خصم',
  'billing': 'اشتراك باقة فلوس دفع',
  'aichat': 'كوزمو مساعد ذكاء',
  'whiteboard': 'سبورة رسم',
  'notifications': 'تنبيهات اشعارات',
  'settings': 'اعدادات مظهر جولة',
  'support': 'دعم مساعدة',
  'customization': 'تخصيص صورة غلاف معرف',
  'profile': 'حسابي ملفي',
  'admin': 'ادارة مشرف',
};

class _NativeAppShellState extends State<NativeAppShell>
    with WidgetsBindingObserver {
  final _scaffoldKey = GlobalKey<ScaffoldState>();
  int _selectedIndex = 0;
  StreamSubscription<String>? _deepLinkSubscription;
  StreamSubscription<void>? _pushArrivalSubscription;
  String? _lastHandledLink;
  DateTime? _lastHandledAt;

  /// Tabs are built the first time they are opened and then kept alive. All
  /// destinations used to be built at launch, so opening the app fired every
  /// screen's first load at once, and every image on every tab was fetched
  /// whether or not the tab was ever seen.
  /// Seeded in [initState] with the opening tab only: starting on a
  /// deep-linked tab must not also build (and load) home underneath.
  final Set<int> _visited = {};

  /// Visit counters for the two lists other screens mutate (saved quizzes
  /// toggled on cards, inbox rows read elsewhere): re-entering rebuilds
  /// them so they never show a stale list as current.
  final Map<String, int> _visitCounts = {};

  /// Tab-switch cross-fade: the page being left stays painted for one
  /// [QsMotion.tabSwitch] while the new one travels in, then is hidden
  /// (state kept). [_switchCount] rekeys the entering page's travel so it
  /// replays on every switch; [_enterDx] is its starting offset, signed
  /// by the direction of travel through the tab order.
  int? _fadingIndex;
  int _switchCount = 0;
  double _enterDx = 0;
  Timer? _fadeTimer;

  /// The account as the header and drawer show it: cover, photo, equipped
  /// frame, name, handle and plan. An empty cover draws the lattice
  /// default, which is the designed fail-soft, not a blank band.
  String? _coverUrl;
  String? _photoUrl;
  String? _frameAsset;
  String _name = '';
  String _handle = '';
  String _planLabel = '';

  /// The same label as a listenable for the kept-alive Cosmo page: the
  /// tab list is built once, before the first profile read lands, so a
  /// plain captured string left Cosmo's plan pill empty for the whole
  /// session (and stale after a plan change).
  final ValueNotifier<String> _planLabelNotifier = ValueNotifier('');

  /// The admin row is a drawer destination only for an admin. The tab is
  /// in the list always so every other index stays put.
  bool _isAdmin = false;

  /// False until the first profile read answers (or fails). Before that
  /// [_isAdmin] is "not known yet", not "member": an admin deep link that
  /// lands on a cold start must wait for the answer instead of being
  /// refused as a member's and consumed.
  bool _roleKnown = false;

  /// An admin destination asked for before the role was known (cold-start
  /// deep link / initial tab). Settled by the first profile read.
  bool _pendingAdminOpen = false;

  /// Bumped by every header-profile read: overlapping reads (resume,
  /// leaving «حسابي», a deep link asking again) used to land in
  /// network order, and a stale read noted its role under whoever
  /// holds the phone now.
  int _headerLoadGeneration = 0;

  /// The account's own id, so a profile deep link can tell «حسابي» from
  /// another member's public profile.
  String _ownId = '';

  /// Unread inbox count for the bell and the drawer row. One state, two
  /// badges; the notifications screen reports changes back here.
  int _unreadNotifications = 0;

  /// Unread direct messages for the drawer row, fed by the messages
  /// screen and refreshed on resume like the bell count.
  int _unreadMessages = 0;

  /// Installed version for the drawer footer, read once. Empty until it
  /// lands (or if the platform cannot say), and the line is hidden then.
  String _versionLabel = '';

  /// Scroll-linked chrome: the bottom bar hides on scroll-down and returns
  /// on scroll-up. Under reduced motion it never hides. The header is glass
  /// and does not change shape with the scroll (Youssef, 2026-12-26).
  bool _barVisible = true;
  double _lastScrollOffset = 0;

  /// The page has moved under the top row, so the row is glass.
  bool _chromeScrolled = false;
  double _scrollAccum = 0;

  /// Bumped on every drawer open so the rows' stagger entrance replays
  /// instead of only ever playing on the first open.
  int _drawerOpenCount = 0;

  /// While the drawer is open the bottom bar leaves the tree entirely,
  /// so nothing of it peeks past the scrim or stays reachable.
  bool _drawerOpen = false;

  /// The platform gate bootstrap reported (maintenance / suspension).
  /// Null until the first profile read lands; null reads as open, the
  /// web's own treatment of an unread flag.
  PlatformGate? _gate;
  bool _gateRetrying = false;
  String? _gateNote;

  /// Bootstrap failed for a reason other than losing the connection
  /// and no gate answer has ever landed for this account: the shell
  /// fails closed on the gate screen instead of treating "unknown" as
  /// "platform open" for a possibly suspended/maintenance-blocked
  /// account. A plain offline failure does not set this — offline mode
  /// is a feature, and every server action still refuses on its own.
  bool _gateUnknown = false;

  /// The first-run tour is offered once per shell, after the profile
  /// lands and only past the post-register onboarding, so it never
  /// stacks on the onboarding sheet or a gate screen.
  bool _tourOffered = false;

  /// Double-tap guards: a second tap on the bell/search/centre doors
  /// (or a card, or a drawer row) used to stack a second sheet, tour
  /// or pushed page over the first. Each door family guards itself —
  /// a quiz opened from a pushed classroom page, or a page opened
  /// from the inbox sheet, must not be blocked by the guard of the
  /// surface it was opened from.
  bool _notificationsSheetOpen = false;
  bool _searchSheetOpen = false;
  bool _tourOpen = false;
  bool _quizPushInFlight = false;
  bool _routePushInFlight = false;

  /// A deep-link target that arrived while the platform gate blocked
  /// the shell, replayed when the gate lifts instead of pushing its
  /// page over the gate screen.
  DeepLinkTarget? _pendingGateTarget;

  late final List<_ShellTab> _tabs = [
    _ShellTab(
      id: 'landing',
      label: 'الرئيسية',
      title: 'الرئيسية',
      icon: Icons.home_outlined,
      selectedIcon: Icons.home_rounded,
      page: HomeScreen(
        repository: widget.repository,
        onOpenQuiz: _openQuiz,
        onCreateQuiz: () => _select('create'),
      ),
    ),
    _ShellTab(
      id: 'explore',
      label: 'استكشاف',
      title: 'استكشاف',
      icon: Icons.public_outlined,
      selectedIcon: Icons.public_rounded,
      page: DiscoverScreen(repository: widget.repository),
    ),
    _ShellTab(
      id: 'categories',
      label: 'التصنيفات',
      title: 'التصنيفات',
      icon: Icons.layers_outlined,
      selectedIcon: Icons.layers_rounded,
      page: CategoriesScreen(
          repository: widget.repository, onOpenQuiz: _openQuiz),
    ),
    _ShellTab(
      id: 'create',
      label: 'إنشاء اختبار',
      title: 'إنشاء اختبار',
      icon: Icons.auto_awesome_outlined,
      selectedIcon: Icons.auto_awesome_rounded,
      page: QuizCreatorScreen(repository: widget.repository),
    ),
    _ShellTab(
      id: 'my-quizzes',
      label: 'اختباراتي',
      title: 'اختباراتي',
      icon: Icons.menu_book_outlined,
      selectedIcon: Icons.menu_book_rounded,
      page: QuizLibraryScreen(
          repository: widget.repository, onOpenQuiz: _openQuiz),
    ),
    _ShellTab(
      id: 'study-hub',
      label: 'مذاكرتي',
      title: 'مذاكرتي',
      // Both glyphs already ship in the release (menu_book on
      // «اختباراتي», school in the classrooms): a Shorebird patch must
      // not introduce a new icon glyph.
      icon: Icons.menu_book_outlined,
      selectedIcon: Icons.school_rounded,
      page: StudyHubScreen(
        repository: widget.repository,
        onOpenQuiz: _openQuiz,
        onNavigateTab: _select,
      ),
    ),
    _ShellTab(
      id: 'bookmarks',
      label: 'المحفوظة',
      title: 'المحفوظة',
      icon: Icons.bookmark_border_rounded,
      selectedIcon: Icons.bookmark_rounded,
      page:
          BookmarksScreen(repository: widget.repository, onOpenQuiz: _openQuiz),
    ),
    _ShellTab(
      id: 'classrooms',
      label: 'الفصول',
      title: 'الفصول',
      icon: Icons.groups_outlined,
      selectedIcon: Icons.groups_rounded,
      page: ClassroomsScreen(
          repository: widget.repository, onOpenQuiz: _openQuiz),
    ),
    _ShellTab(
      id: 'community',
      label: 'المجتمع',
      title: 'المجتمع',
      icon: Icons.forum_outlined,
      selectedIcon: Icons.forum_rounded,
      page: CommunityScreen(repository: widget.repository),
    ),
    _ShellTab(
      id: 'messages',
      label: 'الرسائل',
      title: 'الرسائل',
      icon: Icons.mail_outline_rounded,
      selectedIcon: Icons.mail_rounded,
      page: MessagesScreen(
        repository: widget.repository,
        onUnreadChanged: (count) {
          // The inbox's own count wins over any badge load in flight.
          _unreadMessagesLoadGeneration += 1;
          final clamped = shellClampBadgeCount(count);
          if (mounted && clamped != _unreadMessages) {
            setState(() => _unreadMessages = clamped);
          }
        },
      ),
    ),
    _ShellTab(
      id: 'analytics',
      label: 'لوحة التحليلات',
      title: 'لوحة التحليلات',
      icon: Icons.insights_outlined,
      selectedIcon: Icons.insights_rounded,
      page: AnalyticsScreen(repository: widget.repository),
    ),
    _ShellTab(
      id: 'mock-exam',
      label: 'امتحان تجريبي',
      title: 'امتحان تجريبي',
      icon: Icons.timer_outlined,
      selectedIcon: Icons.timer_rounded,
      page: MockExamScreen(repository: widget.repository),
    ),
    _ShellTab(
      id: 'knowledge-duel',
      label: 'تحدي المعرفة',
      title: 'تحدي المعرفة',
      icon: Icons.sports_kabaddi_outlined,
      selectedIcon: Icons.sports_kabaddi_rounded,
      page: KnowledgeDuelScreen(repository: widget.repository),
    ),
    _ShellTab(
      id: 'error-bank',
      label: 'بنك الأخطاء',
      // The header bar is Youssef's and does not scale its title, so the
      // long name truncated to «بنك الأخطاء والمراج..». The destination
      // takes the short name the drawer already uses.
      title: 'بنك الأخطاء',
      icon: Icons.fact_check_outlined,
      selectedIcon: Icons.fact_check_rounded,
      page: ErrorBankScreen(repository: widget.repository),
    ),
    _ShellTab(
      id: 'admin',
      label: 'لوحة الإدارة',
      title: 'لوحة الإدارة',
      icon: Icons.admin_panel_settings_outlined,
      selectedIcon: Icons.admin_panel_settings_rounded,
      page: AdminOverviewScreen(repository: widget.repository),
    ),
    _ShellTab(
      id: 'leaderboard',
      label: 'لوحة المتصدرين',
      title: 'لوحة المتصدرين',
      icon: Icons.emoji_events_outlined,
      selectedIcon: Icons.emoji_events_rounded,
      page: LeaderboardScreen(repository: widget.repository),
    ),
    _ShellTab(
      id: 'achievements',
      label: 'سجل الإنجازات',
      title: 'سجل الإنجازات',
      icon: Icons.workspace_premium_outlined,
      selectedIcon: Icons.workspace_premium_rounded,
      page: AchievementsScreen(repository: widget.repository),
    ),
    _ShellTab(
      id: 'rewards',
      label: 'المكافآت والألعاب',
      title: 'المكافآت',
      icon: Icons.sports_esports_outlined,
      selectedIcon: Icons.sports_esports_rounded,
      page: ArcadeScreen(repository: widget.repository),
    ),
    _ShellTab(
      id: 'daily-tasks',
      label: 'مهامي اليومية',
      title: 'مهامي اليومية',
      icon: Icons.task_alt_outlined,
      selectedIcon: Icons.task_alt_rounded,
      page: DailyTasksScreen(repository: widget.repository),
    ),
    _ShellTab(
      id: 'store',
      label: 'المتجر',
      title: 'المتجر',
      icon: Icons.storefront_outlined,
      selectedIcon: Icons.storefront_rounded,
      page: StoreScreen(repository: widget.repository),
    ),
    _ShellTab(
      id: 'offers',
      label: 'العروض',
      title: 'العروض',
      icon: Icons.local_offer_outlined,
      selectedIcon: Icons.local_offer_rounded,
      page: OffersScreen(repository: widget.repository),
    ),
    _ShellTab(
      id: 'billing',
      label: 'الاشتراكات',
      title: 'الاشتراكات',
      icon: Icons.workspace_premium_outlined,
      selectedIcon: Icons.workspace_premium_rounded,
      page: BillingScreen(repository: widget.repository),
    ),
    _ShellTab(
      id: 'aichat',
      label: 'المساعد كوزمو',
      title: 'Cosmo',
      icon: Icons.auto_fix_high_outlined,
      selectedIcon: Icons.auto_fix_high_rounded,
      // The plan pill reads the label through a listenable: this tab
      // list is built once, before the profile lands, so capturing
      // _planLabel here froze it empty for the session.
      page: ValueListenableBuilder<String>(
        valueListenable: _planLabelNotifier,
        builder: (context, planLabel, _) => CosmoScreen(
          repository: widget.repository,
          onNavigate: _openFromCosmo,
          // The Cosmo screen has its own top row of circles (Youssef,
          // 2026-12-27: the style has no title bar), so it borrows the shell's
          // two doors and its own plan pill's two words.
          onMenu: () => _scaffoldKey.currentState?.openDrawer(),
          onSearch: _openGlobalSearch,
          planLabel: planLabel.isEmpty ? null : 'حساب $planLabel',
          onUpgrade: () => _select('billing'),
        ),
      ),
    ),
    _ShellTab(
      id: 'whiteboard',
      label: 'السبورة الذكية',
      title: 'السبورة',
      icon: Icons.draw_outlined,
      selectedIcon: Icons.draw_rounded,
      // Gold and Diamond only, the same rule the web enforces from the
      // account row; the screen asks the server and shows the board behind
      // glass when the answer is no. The plans door is the shell's own.
      page: Builder(
        builder: (context) => WhiteboardScreen(
          repository: widget.repository,
          onSubscribe: () => _select('billing'),
        ),
      ),
    ),
    _ShellTab(
      id: 'notifications',
      label: 'الإشعارات',
      title: 'الإشعارات',
      icon: Icons.notifications_none_rounded,
      selectedIcon: Icons.notifications_rounded,
      page: NotificationsScreen(
        repository: widget.repository,
        onOpenTarget: _openTarget,
        onUnreadChanged: (count) {
          // The inbox's own count wins over any badge load in flight.
          _unreadLoadGeneration += 1;
          final clamped = shellClampBadgeCount(count);
          if (mounted && clamped != _unreadNotifications) {
            setState(() => _unreadNotifications = clamped);
          }
        },
      ),
    ),
    _ShellTab(
      id: 'settings',
      label: 'الإعدادات',
      title: 'الإعدادات',
      icon: Icons.settings_outlined,
      selectedIcon: Icons.settings_rounded,
      page: SettingsScreen(
        repository: widget.repository,
        onReplayTour: _replayTour,
      ),
    ),
    _ShellTab(
      id: 'support',
      label: 'الدعم الفني',
      title: 'الدعم الفني',
      icon: Icons.headset_mic_outlined,
      selectedIcon: Icons.headset_mic_rounded,
      page: const SupportScreen(),
    ),
    _ShellTab(
      id: 'customization',
      label: 'تخصيص الملف',
      title: 'تخصيص الملف',
      icon: Icons.tune_outlined,
      selectedIcon: Icons.tune_rounded,
      page: ProfileCustomizationScreen(repository: widget.repository),
    ),
    _ShellTab(
      id: 'profile',
      label: 'الملف',
      title: 'حسابي',
      icon: Icons.person_outline_rounded,
      selectedIcon: Icons.person_rounded,
      page: ProfileScreen(repository: widget.repository),
    ),
  ];

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    // Role is not known on the first frame, so an admin start waits
    // for the first profile read (see _loadHeaderProfile) instead of
    // mounting the admin page for whoever happens to be signed in;
    // a notifications start opens its sheet over home.
    final start = shellInitialDestination(
        widget.initialTab, {for (final tab in _tabs) tab.id});
    _pendingAdminOpen = start.pendingAdmin;
    _selectedIndex = _tabs.indexWhere((tab) => tab.id == start.tabId);
    if (_selectedIndex < 0) _selectedIndex = 0;
    _visited.add(_selectedIndex);
    widget.repository.adminAccess.addListener(_onAdminAccessChanged);
    _loadHeaderProfile();
    _loadUnreadNotifications();
    _loadUnreadMessages();
    _loadVersion();
    _deepLinkSubscription =
        DeepLinkService.instance.links.listen(_handleDeepLink);
    // A push arriving while the app is open refreshes the unread badge
    // now, not at the next resume.
    _pushArrivalSubscription =
        PushService.foregroundArrivals.listen((_) => _loadUnreadNotifications());
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (start.openNotifications) _openNotifications();
      final pending = DeepLinkService.instance.takePendingLink();
      if (pending != null) _handleDeepLink(pending);
    });
  }

  @override
  void dispose() {
    widget.repository.adminAccess.removeListener(_onAdminAccessChanged);
    WidgetsBinding.instance.removeObserver(this);
    _deepLinkSubscription?.cancel();
    _pushArrivalSubscription?.cancel();
    _fadeTimer?.cancel();
    _planLabelNotifier.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // Back from the background the account may have changed elsewhere
    // (web cover, frame, name); the chrome catches up on resume.
    if (state == AppLifecycleState.resumed) {
      _loadHeaderProfile();
      _loadUnreadNotifications();
      _loadUnreadMessages();
    }
  }

  Future<void> _handleDeepLink(String rawLink) async {
    final target = parseDeepLink(rawLink);
    // Unknown or foreign links are a quiet no-op. The same link delivered
    // twice in one tap (pending + stream) opens once — but dedupe is a
    // short window, not forever: a second notification with the same link
    // tapped later must open again.
    final now = DateTime.now();
    final duplicate = rawLink == _lastHandledLink &&
        _lastHandledAt != null &&
        now.difference(_lastHandledAt!) < const Duration(seconds: 3);
    // Consume the pending copy even on the duplicate/unknown path:
    // leaving it set replayed the link under the next account.
    DeepLinkService.instance.consumePendingIfMatches(rawLink);
    if (target == null || duplicate || !mounted) return;
    _lastHandledLink = rawLink;
    _lastHandledAt = now;
    _openTarget(target);
  }

  void _notice(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
  }

  /// One router for shared links, push taps and inbox rows. Destinations
  /// the app has open for real; sections that are still web-only say so
  /// plainly instead of dead-ending or pretending.
  bool get _gateBlocks =>
      _gateUnknown ||
      (_gate != null &&
          (_gate!.maintenanceBlocks || _gate!.suspensionBlocks));

  /// Pushes one shell-owned page at a time: a double tap (or a deep
  /// link landing on an already-open page) must not stack duplicates.
  void _pushOnce(WidgetBuilder builder) {
    if (!mounted || _routePushInFlight) return;
    _routePushInFlight = true;
    Navigator.of(context)
        .push(QsRoute(builder: builder))
        .whenComplete(() => _routePushInFlight = false);
  }

  /// Replays a deep link that arrived behind the gate, once the gate
  /// no longer blocks. Called wherever the gate state settles open.
  void _replayPendingGateTarget() {
    final pending = _pendingGateTarget;
    if (pending == null || _gateBlocks || !mounted) return;
    _pendingGateTarget = null;
    _openTarget(pending);
  }

  void _openTarget(DeepLinkTarget target) {
    if (_gateBlocks && shellTargetQueuesBehindGate(target.kind)) {
      // Behind maintenance/suspension the link waits for the gate to
      // lift instead of pushing its page over the gate screen.
      _pendingGateTarget = target;
      return;
    }
    // A link tapped with the drawer open lands on its page, not
    // behind the still-open drawer.
    if (_drawerOpen) _scaffoldKey.currentState?.closeDrawer();
    switch (target.kind) {
      case DeepLinkKind.quiz:
        _openQuiz(target.value, challenge: target.challenge);
      case DeepLinkKind.referral:
        _pushOnce((_) => ReferralScreen(
              repository: widget.repository,
              initialCode: target.value,
            ));
      case DeepLinkKind.profile:
        if (target.value.isEmpty || target.value == _ownId) {
          _select('profile');
        } else {
          _pushOnce((_) => PublicProfileScreen(
              repository: widget.repository, userId: target.value));
        }
      case DeepLinkKind.offer:
        if (target.value.isEmpty) {
          _select('offers');
        } else {
          _pushOnce((_) => OfferDetailScreen(
              repository: widget.repository, slug: target.value));
        }
      case DeepLinkKind.classroomJoin:
        _pushOnce((_) => ClassroomsScreen(
              repository: widget.repository,
              initialJoinCode: target.value,
              onOpenQuiz: _openQuiz,
            ));
      case DeepLinkKind.legal:
        final page = legalPageByKey(target.value);
        _pushOnce((_) =>
            page == null ? const LegalScreen() : LegalPageScreen(page: page));
      case DeepLinkKind.tab:
        if (target.value == 'admin' && !_isAdmin && !_roleKnown) {
          _pendingAdminOpen = true;
          // The first read may already have failed; ask again so the
          // pending door is settled by an answer, not left hanging.
          _loadHeaderProfile();
        } else if (target.value == 'admin' && !_isAdmin) {
          _notice('القسم ده للإدارة بس.');
        } else {
          _select(target.value);
        }
    }
  }

  int _unreadLoadGeneration = 0;
  int _unreadMessagesLoadGeneration = 0;

  Future<void> _loadUnreadNotifications() async {
    final generation = ++_unreadLoadGeneration;
    final uid = widget.repository.currentUser?.uid ?? '';
    try {
      final count = await widget.repository.loadUnreadNotificationCount();
      // Out-of-order answers must not resurrect a badge the inbox
      // already cleared, and an answer for the previous account must
      // not badge whoever holds the phone now.
      if (mounted &&
          shellBadgeLoadApplies(
            generation: generation,
            currentGeneration: _unreadLoadGeneration,
            loadUid: uid,
            currentUid: widget.repository.currentUser?.uid ?? '',
          )) {
        setState(() => _unreadNotifications = shellClampBadgeCount(count));
      }
    } catch (_) {
      // No badge rather than a wrong one; the inbox itself reports the
      // failure with a retry when opened.
    }
  }

  Future<void> _loadUnreadMessages() async {
    // Same guard as the bell count: overlapping resume/inbox answers
    // used to land in network order and resurrect a cleared badge.
    final generation = ++_unreadMessagesLoadGeneration;
    final uid = widget.repository.currentUser?.uid ?? '';
    try {
      final count = await widget.repository.loadDmUnreadCount();
      if (mounted &&
          shellBadgeLoadApplies(
            generation: generation,
            currentGeneration: _unreadMessagesLoadGeneration,
            loadUid: uid,
            currentUid: widget.repository.currentUser?.uid ?? '',
          )) {
        setState(() => _unreadMessages = shellClampBadgeCount(count));
      }
    } catch (_) {
      // No badge rather than a wrong one; the inbox itself reports the
      // failure with a retry when opened.
    }
  }

  Future<void> _openQuiz(String quizId, {bool challenge = false}) async {
    // A double-tapped card pushed two solve screens; the second solve
    // then graded over the first one's return.
    if (!mounted || _quizPushInFlight) return;
    _quizPushInFlight = true;
    try {
      await Navigator.of(context).push(
        QsRoute(
            builder: (_) => QuizSolveScreen(
                repository: widget.repository,
                quizId: quizId,
                challenge: challenge)),
      );
    } finally {
      _quizPushInFlight = false;
    }
    // A solve may have just landed: XP, accuracy and the plays count
    // changed under the kept-alive home page. Rebuild it on return so
    // it re-reads the profile instead of keeping the pre-solve numbers.
    if (!mounted) return;
    setState(() {
      _visitCounts['landing'] = (_visitCounts['landing'] ?? 0) + 1;
    });
  }

  /// The inbox, over the screen the member is on. Same list, same read
  /// state and same tap-through as the old page; only the shape changed.
  void _openNotifications() {
    if (!mounted || _notificationsSheetOpen) return;
    _notificationsSheetOpen = true;
    showNotificationsSheet(
      context,
      repository: widget.repository,
      onOpenTarget: _openTarget,
      onUnreadChanged: (count) {
        _unreadLoadGeneration += 1;
        final clamped = shellClampBadgeCount(count);
        if (mounted && clamped != _unreadNotifications) {
          setState(() => _unreadNotifications = clamped);
        }
      },
    ).whenComplete(() => _notificationsSheetOpen = false);
  }

  /// The global search door: quizzes, members and destinations, routed
  /// back through the shell so navigation stays one system.
  void _openGlobalSearch() {
    if (!mounted || _searchSheetOpen) return;
    _searchSheetOpen = true;
    showGlobalSearchSheet(
      context,
      repository: widget.repository,
      destinations: [
        for (final tab in _tabs)
          if (tab.id != 'admin' || _isAdmin)
            GlobalSearchDestination(
              tabId: tab.id,
              label: tab.id == 'profile' ? tab.title : tab.label,
              icon: tab.selectedIcon,
              keywords: _searchKeywords[tab.id] ?? '',
            ),
      ],
      onJumpToTab: _select,
      onOpenQuiz: (quiz) => _openQuiz(quiz.id),
      onOpenMember: (member) {
        if (member.isSelf || member.uid == _ownId) {
          _select('profile');
        } else {
          _pushOnce((_) => PublicProfileScreen(
              repository: widget.repository, userId: member.uid));
        }
      },
    ).whenComplete(() => _searchSheetOpen = false);
  }

  /// Tour replay from settings/drawer: always from the first step, and
  /// finishing re-syncs the server guide record best-effort.
  Future<void> _replayTour() async {
    if (!mounted || _tourOpen) return;
    _tourOpen = true;
    try {
      await showOnboardingTour(
        context,
        onFinished: _syncTourDone,
      );
    } finally {
      _tourOpen = false;
    }
  }

  void _syncTourDone() {
    // Best-effort: the local record already counts as seen; the server
    // copy only keeps the web guide in step.
    widget.repository
        .markGuideShown(TourProgressStore.guideTab)
        .catchError((Object _) {});
  }

  /// First run: local progress decides, the server guide record can
  /// only excuse the tour (already seen on another surface), never
  /// force it. A member who has not finished post-register onboarding
  /// meets the tour after it, on a later shell load.
  Future<void> _maybeOfferTour(bool onboarded) async {
    if (_tourOffered || !onboarded) return;
    if (_gate?.maintenanceBlocks == true || _gate?.suspensionBlocks == true) {
      return;
    }
    _tourOffered = true;
    const store = TourProgressStore();
    if (await store.isDone()) return;
    try {
      final tabs = await widget.repository.loadGuideIntroTabs();
      if (tabs.contains(TourProgressStore.guideTab)) {
        await store.markDone();
        return;
      }
    } catch (_) {
      // No server record yet (or offline): the local record decides.
    }
    if (!mounted) return;
    final step = await store.savedStep();
    if (!mounted) return;
    // The gate may have closed, or a deep link may have pushed its
    // page, while the records above were read: the tour must not
    // stack over either. Un-offer it so a later profile read (resume)
    // can offer it on a clear shell.
    if (_gateBlocks ||
        _tourOpen ||
        ModalRoute.of(context)?.isCurrent == false) {
      _tourOffered = false;
      return;
    }
    _tourOpen = true;
    try {
      await showOnboardingTour(
        context,
        startStep: step,
        onFinished: _syncTourDone,
      );
    } finally {
      _tourOpen = false;
    }
  }

  /// The gate screens' retry: re-read the platform state; reopening
  /// swaps the shell back in, still-closed says so on the screen.
  Future<void> _retryGate() async {
    if (_gateRetrying) return;
    setState(() {
      _gateRetrying = true;
      _gateNote = null;
    });
    try {
      final gate = await widget.repository.loadPlatformGate();
      if (!mounted) return;
      setState(() {
        _gate = gate;
        _gateUnknown = false;
        _gateRetrying = false;
        _gateNote = gate.maintenanceBlocks
            ? 'لسه الصيانة شغالة. جرّب تاني بعد شوية.'
            : gate.suspensionBlocks
                ? 'الحساب لسه موقوف. لو ده بالغلط، الدعم يقدر يراجع الحالة.'
                : null;
      });
      if (!gate.maintenanceBlocks && !gate.suspensionBlocks) {
        _loadHeaderProfile();
        _replayPendingGateTarget();
      }
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _gateRetrying = false;
        _gateNote = 'تعذر التأكد من حالة المنصة دلوقتي. جرّب تاني.';
      });
    }
  }

  /// Opens the page Cosmo named and answers whether this shell has one. The
  /// chat's claim that a page opened is only true when this returns true.
  bool _openFromCosmo(String id) {
    if (_tabs.indexWhere((tab) => tab.id == id) < 0) return false;
    // Cosmo's navigate action carries an arbitrary page id from the
    // gateway; 'admin' is not a member destination whatever it asks.
    // Returning false keeps Cosmo's claim honest («مش موجودة»).
    if (id == 'admin' && !_isAdmin) return false;
    _select(id);
    return true;
  }

  void _select(String id) {
    // One guard for every door (drawer, search, deep link, Cosmo, any
    // future caller): the admin page is never selected for a member.
    // The server re-checks every admin action regardless; this keeps a
    // member out of a screen that can only refuse them.
    if (id == 'admin' && !_isAdmin) return;
    // The inbox has no page of its own any more: the bell, the drawer row
    // and any link that names it open the panel over what the member is
    // already doing (Youssef, 2026-12-26).
    if (id == 'notifications') {
      _openNotifications();
      return;
    }
    final index = _tabs.indexWhere((tab) => tab.id == id);
    if (index < 0 || index == _selectedIndex || !mounted) return;
    final previous = _selectedIndex;
    // «landing» refreshes on every return too: its numbers (XP,
    // accuracy, published/questions/plays/rating) are the account's
    // live totals, and the kept-alive page otherwise showed whatever
    // the first load of the session returned — zeros included — after
    // solving or publishing elsewhere.
    if (id == 'landing' ||
        id == 'study-hub' ||
        id == 'bookmarks' ||
        id == 'daily-tasks' ||
        id == 'offers' ||
        id == 'billing' ||
        id == 'community' ||
        id == 'messages' ||
        id == 'notifications' ||
        id == 'profile' ||
        id == 'classrooms') {
      _visitCounts[id] = (_visitCounts[id] ?? 0) + 1;
    }
    setState(() {
      _fadingIndex = previous;
      _switchCount++;
      // Higher index sits further toward the end side; in RTL the new
      // page enters from the start side it was tapped toward.
      _enterDx = index > previous ? 12 : -12;
      _selectedIndex = index;
      _visited.add(index);
      _barVisible = true;
      _lastScrollOffset = 0;
      _chromeScrolled = false;
      _scrollAccum = 0;
    });
    _fadeTimer?.cancel();
    _fadeTimer =
        Timer(QsMotion.tabSwitch + const Duration(milliseconds: 60), () {
      if (mounted) setState(() => _fadingIndex = null);
    });
    // Leaving «حسابي» is when profile edits land; the header and drawer
    // pick the new name/photo/frame up without waiting for a relaunch.
    if (_tabs[previous].id == 'profile') _loadHeaderProfile();
  }

  /// A role confirmed anywhere (an admin action refused as
  /// admin_required, a profile read on another surface) settles the
  /// shell too: the drawer door and the kept-alive admin tab follow
  /// at once, not at the next resume. An unconfirmed revocation
  /// (sign-out/switch) is not a role answer, but it still closes the
  /// door until the new account's own answer lands.
  void _onAdminAccessChanged() {
    if (!mounted) return;
    final confirmed = widget.repository.confirmedAdminAccess;
    if (confirmed == null) {
      // No confirmed role for the account signed in now: a sign-out,
      // a direct switch, or an answer naming the previous account.
      // The door closes at once instead of standing open on the next
      // account until its first profile read lands, and a pending
      // admin destination asked for by the previous holder is dropped
      // rather than honoured for whoever signs in next.
      _pendingAdminOpen = false;
      // The gate copy folds too: a revocation must end the admin
      // maintenance/suspension bypass it still carried, not only the
      // drawer door.
      if (!_isAdmin && !_roleKnown && _gate?.isAdmin != true) return;
      final wasAdmin = _isAdmin;
      setState(() {
        _isAdmin = false;
        _roleKnown = false;
        _gate = _gate?.copyWith(isAdmin: false);
      });
      if (wasAdmin) _evictAdminTab();
      return;
    }
    if (confirmed == _isAdmin &&
        _roleKnown &&
        (_gate == null || _gate!.isAdmin == confirmed)) {
      return;
    }
    final wasAdmin = _isAdmin;
    setState(() {
      _isAdmin = confirmed;
      _roleKnown = true;
      // A promotion confirmed elsewhere lifts a maintenance block the
      // stale gate copy still imposed; a demotion ends the bypass.
      _gate = _gate?.copyWith(isAdmin: confirmed);
    });
    if (wasAdmin && !confirmed) _evictAdminTab();
    _replayPendingGateTarget();
  }

  /// Leaves the admin tab and drops its kept-alive state, so loaded
  /// admin rows are not left on screen or one tap away after demotion.
  void _evictAdminTab() {
    final adminIndex = _tabs.indexWhere((tab) => tab.id == 'admin');
    if (_tabs[_selectedIndex].id == 'admin') _select('landing');
    if (mounted && adminIndex >= 0) {
      setState(() {
        _visited.remove(adminIndex);
        if (_fadingIndex == adminIndex) _fadingIndex = null;
      });
    }
  }

  Future<void> _loadHeaderProfile() async {
    final generation = ++_headerLoadGeneration;
    final uid = widget.repository.currentUser?.uid ?? '';
    bool current() =>
        mounted &&
        generation == _headerLoadGeneration &&
        (widget.repository.currentUser?.uid ?? '') == uid;
    try {
      final profile = await widget.repository.loadOwnProfile();
      // A superseded read, or one for the previous account, writes
      // nothing: noting its role under the current uid handed the
      // previous admin's door to whoever signed in next.
      if (!current()) return;
      // The freshest role answer, shared with every admin door/guard.
      widget.repository.noteAdminAccess(uid, profile.isAdmin);
      final wasAdmin = _isAdmin;
      setState(() {
        _coverUrl = profile.coverUrl.isEmpty ? null : profile.coverUrl;
        _photoUrl = profile.photoUrl;
        _frameAsset = QsFrames.assetFor(profile.activeFrameId);
        _name = profile.name;
        _handle = profile.customId;
        _planLabel = profile.isFounder
            ? 'مؤسس'
            : profile.isPremium
                ? 'ماسي'
                : 'مجاني';
        _planLabelNotifier.value = _planLabel;
        _isAdmin = profile.isAdmin;
        _roleKnown = true;
        _gateUnknown = false;
        _ownId = profile.id;
        // The profile just read is the freshest role answer: fold it
        // into the gate so a demotion also ends the maintenance /
        // suspension bypass a stale gate copy still carried.
        final gate = widget.repository.lastPlatformGate ?? _gate;
        _gate = gate?.copyWith(
            isAdmin: profile.isAdmin, isSuspended: profile.isSuspended);
      });
      if (wasAdmin && !profile.isAdmin) _evictAdminTab();
      if (_pendingAdminOpen) {
        _pendingAdminOpen = false;
        if (profile.isAdmin) {
          _select('admin');
        } else {
          _notice('القسم ده للإدارة بس.');
        }
      }
      _replayPendingGateTarget();
      _maybeOfferTour(profile.onboarded);
    } catch (error) {
      if (!current()) return;
      // Bootstrap failure with no gate answer ever landed: fail closed
      // unless the connection itself is down (offline mode stays
      // usable; the server still refuses every action on its own).
      if (mounted && _gate == null && error is! OfflineNetworkException) {
        setState(() => _gateUnknown = true);
      }
      // The chrome keeps the plain silhouette; the account screen reports
      // the error if the session itself is broken. A pending admin door
      // is settled honestly: the role could not be confirmed, which is
      // not the same as "this account is not an admin".
      if (mounted && _pendingAdminOpen && !_roleKnown) {
        _pendingAdminOpen = false;
        _notice('تعذر التأكد من صلاحية الحساب دلوقتي. جرّب تاني.');
      }
    }
  }

  Future<void> _loadVersion() async {
    try {
      final info = await PackageInfo.fromPlatform();
      if (!mounted) return;
      setState(() => _versionLabel =
          'إصدار التطبيق ${info.version} (${info.buildNumber})');
    } catch (_) {
      // No version line rather than a wrong one.
    }
  }

  Future<void> _signOut({bool fromDrawer = true}) async {
    if (fromDrawer) Navigator.of(context).pop();
    try {
      await widget.repository.signOut();
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
            content: Text('تعذر تسجيل الخروج دلوقتي. جرّب تاني.')));
      }
    }
  }

  bool _onScroll(ScrollNotification notification) {
    if (!mounted) return false;
    // Only the page's own vertical scroll drives the chrome; nested
    // rails and inner lists keep their own offsets and must not make
    // the bar flicker.
    if (notification.depth != 0 || notification.metrics.axis != Axis.vertical) {
      return false;
    }
    final offset = notification.metrics.pixels;
    // The top row is glass exactly while the page is under it: the offset
    // decides, not a timer (Youssef, 2026-12-27). One pixel of travel is
    // enough for the content to be behind the icons.
    final chromeScrolled = offset > 0.5;
    if (chromeScrolled != _chromeScrolled) {
      setState(() => _chromeScrolled = chromeScrolled);
    }
    final delta = offset - _lastScrollOffset;
    _lastScrollOffset = offset;
    if ((delta > 0) != (_scrollAccum > 0)) _scrollAccum = 0;
    _scrollAccum += delta;

    var barVisible = _barVisible;
    // Scroll hide/show belongs to the bar's own tabs only; on any other
    // tab there is no bar to move, and its state must not change under
    // a screen that never showed it.
    if (!_bottomBarTabIds.contains(_tabs[_selectedIndex].id) || _drawerOpen) {
      // Leave barVisible as it stands.
    } else if (_tabs[_selectedIndex].id == 'create') {
      // The creator pins its own السابق/التالي bar above the floating
      // bottom bar; the bar stays put there so the two never trade
      // places mid-form (Youssef, 2026-12-19).
      barVisible = true;
    } else if (qsReduceMotion(context)) {
      barVisible = true;
    } else if (offset < 40) {
      barVisible = true;
    } else if (_scrollAccum > 24 && offset > 140) {
      barVisible = false;
    } else if (_scrollAccum < -24) {
      barVisible = true;
    }
    if (barVisible != _barVisible) {
      setState(() => _barVisible = barVisible);
    }
    return false;
  }

  _ShellTab _tabById(String id) => _tabs.firstWhere((tab) => tab.id == id);

  QsNavDestination _destination(_ShellTab tab, {bool stamped = false}) {
    return QsNavDestination(
      id: tab.id,
      // «حسابي» is the account destination's name in the drawer too; the
      // tab's stored label («الملف») is the web sidebar's wording.
      label: tab.id == 'profile' ? tab.title : tab.label,
      icon: tab.icon,
      selectedIcon: tab.selectedIcon,
      stamped: stamped,
      badgeCount: tab.id == 'notifications'
          ? _unreadNotifications
          : tab.id == 'messages'
              ? _unreadMessages
              : 0,
    );
  }

  @override
  Widget build(BuildContext context) {
    final gate = _gate;
    if (_gateUnknown ||
        (gate != null && (gate.maintenanceBlocks || gate.suspensionBlocks))) {
      return Directionality(
        textDirection: TextDirection.rtl,
        child: PlatformGateView(
          kind: _gateUnknown
              ? PlatformGateKind.unknown
              : gate!.suspensionBlocks
                  ? PlatformGateKind.suspension
                  : PlatformGateKind.maintenance,
          retrying: _gateRetrying,
          retryNote: _gateNote,
          onRetry: _retryGate,
          onSupport: () => _pushOnce((_) => const SupportScreen()),
          // Same caught path as the drawer's: a failed sign-out here
          // used to surface as an unhandled async error, silently.
          onSignOut: () => _signOut(fromDrawer: false),
        ),
      );
    }
    final t = context.qs;
    final selected = _tabs[_selectedIndex];
    final bottomSelected = _bottomTabIds.indexOf(selected.id);
    final showBottomBar =
        _bottomBarTabIds.contains(selected.id) && !_drawerOpen;
    final backAction =
        shellBackActionFor(selected.id, drawerOpen: _drawerOpen);
    return Directionality(
      textDirection: TextDirection.rtl,
      child: PopScope(
        // Back from a thumb destination returns home (the kept-alive
        // page, form included, is still there on return); back from
        // home, and from every non-bar tab, leaves as before.
        canPop: backAction == ShellBackAction.exit,
        onPopInvokedWithResult: (didPop, _) {
          if (didPop) return;
          switch (backAction) {
            case ShellBackAction.closeDrawer:
              _scaffoldKey.currentState?.closeDrawer();
            case ShellBackAction.goHome:
              _select('landing');
            case ShellBackAction.exit:
              break;
          }
        },
        child: Scaffold(
        key: _scaffoldKey,
        backgroundColor: t.paper,
        drawerScrimColor: (t.isDark ? t.paperDeep : t.ink)
            .withValues(alpha: t.isDark ? .65 : .32),
        drawerEdgeDragWidth: 28,
        onDrawerChanged: (isOpened) {
          setState(() {
            _drawerOpen = isOpened;
            if (isOpened) _drawerOpenCount++;
          });
        },
        drawer: Drawer(
          width: 300,
          backgroundColor: const Color(0xFF101014),
          shape: const RoundedRectangleBorder(
            borderRadius: BorderRadiusDirectional.only(
              topEnd: Radius.circular(QsRadius.cardLarge),
              bottomEnd: Radius.circular(QsRadius.cardLarge),
            ),
          ),
          child: Theme(
            data: Theme.of(context).copyWith(
              brightness: Brightness.dark,
              extensions: const [QsTokens.dark],
            ),
            child: QsNavDrawer(
            key: ValueKey(_drawerOpenCount),
            groups: [
              for (final (label, ids) in _drawerGroups)
                QsNavGroup(
                  label: label,
                  destinations: [
                    for (final id in ids) _destination(_tabById(id)),
                  ],
                ),
              if (_isAdmin)
                QsNavGroup(
                  label: 'الإدارة',
                  destinations: [
                    _destination(_tabById('admin'), stamped: true),
                  ],
                ),
            ],
            selectedId: selected.id,
            onSelectId: (id) {
              Navigator.of(context).pop();
              // The inbox is a panel over the current page, so the drawer
              // closes and the panel opens instead of switching tabs.
              if (id == 'notifications') {
                _openNotifications();
              } else {
                _select(id);
              }
            },
            profile: QsDrawerProfile(
              name: _name,
              handle: _handle,
              planLabel: _planLabel,
              photoUrl: _photoUrl,
              frameAsset: _frameAsset,
              coverUrl: _coverUrl,
            ),
            onProfile: () {
              Navigator.of(context).pop();
              _select('profile');
            },
            onSignOut: _signOut,
            onLegal: () {
              Navigator.of(context).pop();
              _pushOnce((_) => const LegalScreen());
            },
            onReplayTour: () {
              Navigator.of(context).pop();
              _replayTour();
            },
            onReferral: () {
              Navigator.of(context).pop();
              _pushOnce(
                  (_) => ReferralScreen(repository: widget.repository));
            },
            versionLabel: _versionLabel,
            ),
          ),
        ),
        // Only the bar's own tabs have a bar to cover the system gesture
        // strip; everywhere else (المتجر, العروض, الاشتراكات ...) dropping the
        // bottom inset ran the last row under it and cut it.
        body: SafeArea(
          bottom: !showBottomBar,
          child: Stack(
            children: [
              // The page gets the bar's row reserved above it, and the glass
              // pane is drawn over both: the row never hides content, and the
              // pane's extra band is what the page is seen sliding under.
              Column(
                children: [
                  // The Cosmo page brings its own top row: the header's row
                  // is not reserved for it, and its glass is not drawn.
                  if (selected.id != 'aichat')
                    const SizedBox(height: QsHeaderBar.reserve),
                  Expanded(
                    child: NotificationListener<ScrollNotification>(
                      onNotification: _onScroll,
                      child: Stack(
                        fit: StackFit.expand,
                        children: [
                          for (var index = 0; index < _tabs.length; index++)
                            if (_visited.contains(index))
                              Positioned.fill(
                                child: _TabPage(
                                  key: ValueKey(
                                      '${_tabs[index].id}-${_visitCounts[_tabs[index].id] ?? 0}'),
                                  selected: index == _selectedIndex,
                                  fading: index == _fadingIndex,
                                  enterDx: _enterDx,
                                  switchCount: _switchCount,
                                  // The floating bar stands over the page, not in
                                  // a reserved strip: each screen that carries the
                                  // bar reserves the clearance inside its own
                                  // scrollable, so its last card can be scrolled
                                  // clear of the pill while the page itself still
                                  // reaches the bottom edge (Youssef, 2026-12-20:
                                  // he does not want a band of paper under the
                                  // bar). The creator's own السابق/التالي bar
                                  // pins to its page bottom, so its page stops
                                  // one step higher.
                                  child: _tabs[index].id == 'create'
                                      ? Padding(
                                          padding: EdgeInsets.only(
                                            // The creator pins its own head
                                            // (title, step ribbon) at the top of
                                            // its page, so that page - and only
                                            // that page - is pushed clear of the
                                            // glass band instead of sliding
                                            // under it: the band was cutting the
                                            // wizard's title (Youssef,
                                            // 2026-12-26). Scrolling screens keep
                                            // passing under the glass.
                                            top: QsHeaderBar.glassOverlap,
                                            bottom: showBottomBar
                                                ? QsSpace.bottomBarClearanceFor(
                                                        context) -
                                                    QsSpace.xl
                                                : 0,
                                          ),
                                          child: _tabs[index].page,
                                        )
                                      : _tabs[index].page,
                                ),
                              ),
                          // The bar floats over the page on its main
                          // destinations (plus the centre «+»'s create page)
                          // and only while the drawer is closed. It reserves
                          // no strip: the old reserved space stayed behind
                          // as an empty beige band whenever the bar hid on
                          // scroll — first under the creator (2026-12-19),
                          // then on the profile (2026-12-20). Now hiding
                          // the bar simply reveals the page underneath, and
                          // the main screens carry bottom scroll clearance
                          // so their last card can clear the floating bar.
                          if (showBottomBar)
                            PositionedDirectional(
                              start: 0,
                              end: 0,
                              bottom: 0,
                              child: ClipRect(
                                child: QsBottomBar(
                                  items: [
                                    for (final id in _bottomTabIds)
                                      QsNavItem(
                                        icon: _tabById(id).icon,
                                        selectedIcon: _tabById(id).selectedIcon,
                                        label: id == 'profile'
                                            ? _tabById(id).title
                                            : _tabById(id).label,
                                        // One word inside the open pill: a line
                                        // icon alone can carry two ideas
                                        // («المكافآت والألعاب»), so the open
                                        // destination names itself.
                                        shortLabel: switch (id) {
                                          'landing' => 'الرئيسية',
                                          'explore' => 'استكشاف',
                                          'rewards' => 'الألعاب',
                                          'profile' => 'حسابي',
                                          _ => _tabById(id).label,
                                        },
                                      ),
                                  ],
                                  selectedIndex: bottomSelected,
                                  visible: _barVisible,
                                  onSelect: (index) =>
                                      _select(_bottomTabIds[index]),
                                  // Youssef (2026-12-14): a «+» in the middle
                                  // of the bar, straight into creating a quiz.
                                  onCentreTap: () => _select('create'),
                                  centreActive: selected.id == 'create',
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
              // The glass. Its row sits where the reserved slot is and its
              // extra band reaches over the top of the page, so the page's
              // content is seen moving under the frost as it scrolls.
              if (selected.id != 'aichat')
                PositionedDirectional(
                  top: 0,
                  start: 0,
                  end: 0,
                  child: QsHeaderBar(
                    title: selected.title,
                    photoUrl: _photoUrl,
                    frameAsset: _frameAsset,
                    name: _name.isEmpty ? null : _name,
                    scrolled: _chromeScrolled,
                    bottomGlass: QsHeaderBar.glassOverlap,
                    // Search is the global door (quizzes, members,
                    // destinations); the bell and «اختباراتي»'s create door
                    // stand beside it.
                    actions: [
                      QsHeaderAction(
                        icon: Icons.search_rounded,
                        label: 'بحث',
                        onTap: _openGlobalSearch,
                      ),
                      QsHeaderAction(
                        icon: _unreadNotifications > 0
                            ? Icons.notifications_active_rounded
                            : Icons.notifications_none_rounded,
                        label: 'الإشعارات',
                        badgeCount: _unreadNotifications,
                        onTap: _openNotifications,
                      ),
                      if (selected.id == 'my-quizzes')
                        QsHeaderAction(
                          icon: Icons.add_rounded,
                          label: 'إنشاء اختبار',
                          onTap: () => _select('create'),
                        ),
                    ],
                    onMenu: () => _scaffoldKey.currentState?.openDrawer(),
                    onProfile: () => _select('profile'),
                  ),
                ),
            ],
          ),
        ),
        ),
      ),
    );
  }
}

/// One kept-alive tab page during the shell's cross-fade. The selected
/// page travels 12px in from the direction of the switch while fading
/// in; the page being left fades out under it for one tabSwitch, then
/// [Visibility] hides it with its state and animation kept. Hidden pages
/// take no touches, no semantics and no ticker time.
class _TabPage extends StatelessWidget {
  const _TabPage({
    super.key,
    required this.selected,
    required this.fading,
    required this.enterDx,
    required this.switchCount,
    required this.child,
  });

  final bool selected;
  final bool fading;
  final double enterDx;
  final int switchCount;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final reduced = qsReduceMotion(context);
    Widget page = AnimatedOpacity(
      opacity: selected ? 1 : 0,
      duration: reduced ? QsMotion.reducedFade : QsMotion.tabSwitch,
      curve: QsMotion.easeTravel,
      // Both pages in a cross-fade composite from cached rasters;
      // without the boundary each frame repainted two whole screens.
      child: RepaintBoundary(child: child),
    );
    if (selected && !reduced) {
      page = TweenAnimationBuilder<double>(
        key: ValueKey(switchCount),
        tween: Tween(begin: enterDx, end: 0),
        duration: QsMotion.tabSwitch,
        curve: QsMotion.easeTravel,
        builder: (context, dx, child) =>
            Transform.translate(offset: Offset(dx, 0), child: child),
        child: page,
      );
    }
    return Visibility(
      visible: selected || fading,
      maintainState: true,
      maintainAnimation: true,
      child: IgnorePointer(
        ignoring: !selected,
        child: ExcludeSemantics(
          excluding: !selected,
          child: TickerMode(enabled: selected || fading, child: page),
        ),
      ),
    );
  }
}
