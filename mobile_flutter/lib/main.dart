import 'dart:async';
import 'dart:io' show Platform;

import 'package:firebase_auth/firebase_auth.dart' as firebase;
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'data/quizspace_repository.dart';
import 'design/qs_overlay.dart';
import 'design/theme_flip.dart';
import 'design/theme_pref.dart';
import 'design/qs_splash.dart';
import 'design/qs_tokens.dart';
import 'design/qs_motion.dart';
import 'design/qs_widgets.dart';
import 'screens/auth_screen.dart';
import 'screens/guest_landing_screen.dart';
import 'screens/support_screen.dart';
import 'screens/native_app_shell.dart';
import 'security/app_integrity.dart';
import 'security/pinned_http.dart'
    show createPinnedHttpPackageClient, setPinningAllowed;
import 'security/security_flags.dart';
import 'security/secure_session_storage.dart';
import 'widgets/offline_banner.dart';
import 'widgets/security_gate.dart';
import 'widgets/update_gate.dart';
import 'services/background_sync.dart';
import 'services/background_sync_scheduler.dart';
import 'services/connectivity_service.dart';
import 'services/offline_queue.dart';
import 'services/app_icon_service.dart';
import 'services/deep_link_service.dart';
import 'services/push_service.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  // The page draws under the system bars from the first frame, so the status
  // bar is the page's colour and not a platform-drawn strip across the top.
  // Which icons sit on it is decided per theme by QsOverlay, below.
  await QsOverlay.enableEdgeToEdge();

  // The theme the person chose last time. Read before the first frame so the
  // app never opens light and then flips to dark under them.
  final themePref = await ThemePref.load();

  // Before anything talks to the backend: is this the APK we signed? A definite
  // mismatch ends the process here, before the first frame is drawn, so there is
  // no screen a repackager could patch out and nothing left running.
  final integrity = await inspectAppIntegrity();
  AppIntegrityGuard.record(integrity);
  if (integrity.blocksApp) {
    await terminateModifiedBuild();
    return;
  }

  // The remote switch is read in the background, never before the first frame:
  // a slow github raw fetch must not slow a cold start. Until it lands the app
  // is pinned, and it applies to every request made after it arrives. If it
  // cannot be read, it turns pinning off for the rest of the run.
  // The launcher icon follows the season and the occasions when the
  // person turned that on in settings. Best-effort, never before the
  // first frame waits on it.
  // Off in a UAT build, and only there. Switching the launcher alias that is
  // hosting the running activity finishes that activity: on a fresh install the
  // app closes itself about a second after its first frame, which is its own
  // defect (reported separately) and is fatal to a drive, because the driver
  // then waits on a VM service that no longer exists. A release build never
  // carries this define.
  if (!const bool.fromEnvironment('UAT_DISABLE_AUTO_ICON')) {
    unawaited(AppIconService().applyAutoOnLaunch());
  }

  unawaited(loadSecurityFlags()
      .then((flags) => setPinningAllowed(flags.pinningEnabled)));

  // The connection watch starts with the app: the offline banner and
  // the outbox flush both ride on it. The app itself no longer waits
  // for a connection to open — offline it browses, plays and solves,
  // and everything syncs when the connection returns.
  ConnectivityService.instance.start();

  // Background sync registration: periodic (~15m platform floor) plus
  // expedited passes when something queues, so results land and read
  // caches refresh while the app is closed, whenever there is a
  // network. Registration itself never blocks the first frame.
  unawaited(BackgroundSyncScheduler.initialize(
      quizSpaceBackgroundSyncDispatcher));

  const supabaseUrl = String.fromEnvironment('SUPABASE_URL');
  const supabaseAnonKey = String.fromEnvironment('SUPABASE_ANON_KEY');

  if (supabaseUrl.isEmpty || supabaseAnonKey.isEmpty) {
    runApp(QuizSpaceApp(configurationMissing: true, themePref: themePref));
    return;
  }

  try {
    await Firebase.initializeApp();
    // A push that arrives while the app is not in front is handled in an
    // isolate of its own; this is the hook it calls. Registered here, once,
    // right after Firebase is up, because the platform can start that isolate
    // before any screen exists.
    if (!kIsWeb && (Platform.isAndroid || Platform.isIOS)) {
      FirebaseMessaging.onBackgroundMessage(quizSpaceBackgroundPush);
    }
    await Supabase.initialize(
      url: supabaseUrl,
      publishableKey: supabaseAnonKey,
      accessToken: () async =>
          firebase.FirebaseAuth.instance.currentUser?.getIdToken(),
      // Only the pinned authorities, and never the SDK's own debug logging.
      httpClient: createPinnedHttpPackageClient(),
      debug: false,
      authOptions: FlutterAuthClientOptions(
        localStorage: SecureSessionStorage(
            persistSessionKey:
                'sb-${Uri.parse(supabaseUrl).host.split('.').first}-auth-token'),
      ),
    );
    await QsMotionPref.instance.load();
    runApp(QuizSpaceApp(themePref: themePref));
  } catch (_) {
    runApp(QuizSpaceApp(configurationMissing: true, themePref: themePref));
  }
}

class QuizSpaceApp extends StatelessWidget {
  const QuizSpaceApp(
      {super.key, this.configurationMissing = false, this.themePref});

  final bool configurationMissing;

  /// The remembered theme. Absent in tests and on the configuration screen,
  /// which then runs light and keeps the toggle for this run only.
  final ThemePref? themePref;

  Widget _home() {
    if (configurationMissing) return const _ConfigurationScreen();
    return const UpdateGate(child: _AuthGate());
  }

  @override
  Widget build(BuildContext context) {
    final pref = themePref ?? ThemePref.memory();
    // One place decides the theme for every route: the toggle on the auth page
    // changes the app, not one screen.
    return ThemeScope(
      notifier: pref,
      child: ListenableBuilder(
        listenable: pref,
        // The motion mode is read through a plain singleton in
        // qsReduceMotion, which registers no dependency: without this
        // listener, changing «تقليل الأنيميشن» in settings rebuilt
        // only the settings card and every other already-built screen
        // kept the old mode until it happened to rebuild.
        builder: (context, _) => ListenableBuilder(
          listenable: QsMotionPref.instance,
          builder: (context, _) => _app(pref),
        ),
      ),
    );
  }

  Widget _app(ThemePref pref) {
    return MaterialApp(
      title: 'QuizSpace',
      debugShowCheckedModeBanner: false,
      theme: QsTheme.light(accent: pref.accent),
      darkTheme: QsTheme.dark(accent: pref.accent),
      themeMode: pref.mode,
      // A theme or accent change (including a settings live preview)
      // cross-fades the whole sheet instead of snapping: the token
      // extension lerps colour by colour over this window.
      themeAnimationDuration: const Duration(milliseconds: 420),
      themeAnimationCurve: Curves.easeInOutCubic,
      // Every route inherits the status bar icons of the active theme, so a
      // screen cannot forget them and none of them gets the platform scrim.
      // The product is Arabic, so the direction is the app's, not the phone's:
      // on a device set to English every screen would otherwise lay out left to
      // right and the Arabic read backwards. The shell already states this for
      // its own subtree; a route pushed above it (the games, the quiz screens)
      // inherits from here instead.
      builder: (context, child) => Directionality(
        textDirection: TextDirection.rtl,
        child: AnnotatedRegion<SystemUiOverlayStyle>(
          value: QsOverlay.of(context),
          // A Material under the whole Navigator: every route — pushed
          // page, sheet, dialog, and any future raw route — inherits the
          // paper background and the theme's default text style, instead
          // of Flutter's missing-Material fallback (yellow double
          // underlines, transparent-over-black, grey error boxes where a
          // Material-only widget refused to build). QsRoute adds its own
          // per-page Material + top safe area on top of this floor.
          child: Material(
            color: context.qs.paper,
            // The theme change happens under a sheet of the old paper: the
            // web sweeps a shader, this covers, commits, and lifts. Mounted
            // here, once, above every route, so the drawer's switch, the
            // settings save and the auth moon all get the same flip.
            child: ThemeFlipLayer(
              pref: pref,
              child: OfflineBanner(child: child ?? const SizedBox.shrink()),
            ),
          ),
        ),
      ),
      home: _home(),
    );
  }
}

class _AuthGate extends StatefulWidget {
  const _AuthGate();

  @override
  State<_AuthGate> createState() => _AuthGateState();
}

class _AuthGateState extends State<_AuthGate> with WidgetsBindingObserver {
  late final QuizSpaceRepository _repository;
  late final PushService _push;
  StreamSubscription<firebase.User?>? _authSubscription;
  firebase.User? _user;
  bool _initializing = true;

  /// Signed out, the guest showcase stands first and its CTA swaps in
  /// the sign-in form; the back door returns to the showcase. There is
  /// no guest sandbox in the app (web-only, by the abuse decision the
  /// showcase itself states).
  bool _showAuth = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    DeepLinkService.instance.start();
    _repository = QuizSpaceRepository(
      supabaseUrl: const String.fromEnvironment('SUPABASE_URL'),
      supabaseAnonKey: const String.fromEnvironment('SUPABASE_ANON_KEY'),
    );
    _push = PushService(repository: _repository);
    _user = _repository.currentUser;
    OfflineQueue.instance.setActiveOwner(_admitted(_user) ? _user!.uid : null);
    if (_admitted(_user)) {
      _push.start();
      // Results played offline in a previous run sync now if the
      // connection is already back.
      unawaited(OfflineQueue.instance.flush(_user!.uid, force: true));
    }
    if (_user != null && !_admitted(_user)) _showAuth = true;
    _authSubscription = _repository.authChanges.listen(_onAuthChanged);
    _initializing = false;
  }

  /// A Firebase user is not automatically a member session: sign-up,
  /// unverified sign-in and verification resends all create a transient
  /// unverified user that is signed straight back out. Admitting it swapped
  /// the whole app to the shell mid-flow, destroying the verify-email step,
  /// and a persisted unverified session (app killed mid-sign-up) opened the
  /// shell with every data call failing server-side. Google accounts count
  /// as verified by their provider.
  static bool _admitted(firebase.User? user) {
    if (user == null) return false;
    if (user.emailVerified) return true;
    return user.providerData.any((info) => info.providerId == 'google.com');
  }

  void _onAuthChanged(firebase.User? user) {
    if (!mounted) return;
    final wasAdmitted = _admitted(_user);
    // Pushed admin routes live on the root navigator, above the shell
    // swap below: a sign-out or a direct switch to another account
    // must close them (rows and sheets included) before the new
    // account's shell reads its own role.
    if (_user?.uid != user?.uid) {
      _repository.revokeAdminAccess(user?.uid ?? '');
    }
    // The pending badge counts only the signed-in account's events.
    OfflineQueue.instance.setActiveOwner(_admitted(user) ? user!.uid : null);
    if (!_admitted(user)) {
      _push.stop();
    } else {
      _push.start();
      unawaited(OfflineQueue.instance.flush(user!.uid, force: true));
    }
    setState(() {
      _user = user;
      // A transient unverified session signing itself out must land back on
      // the auth screen's verify step, not the guest showcase. Only a real
      // member sign-out returns to the showcase.
      if (user == null && wasAdmitted) _showAuth = false;
      if (user != null && !_admitted(user)) _showAuth = true;
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // Back in front: probe now and flush whatever queued while away,
    // so the member finds state synced rather than watching it sync.
    if (state == AppLifecycleState.resumed) {
      unawaited(ConnectivityService.instance.checkNow());
      final user = _user;
      if (_admitted(user)) {
        unawaited(OfflineQueue.instance.flush(user!.uid, force: true));
        unawaited(_push.ensureRegistered());
      }
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _authSubscription?.cancel();
    _push.stop();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_initializing) return const _AuthLoadingView(label: 'بنجهز جلستك...');
    final user = _user;
    if (!_admitted(user)) {
      if (!_showAuth) {
        return GuestLandingScreen(
          onSignIn: () => setState(() => _showAuth = true),
          onSupport: () => Navigator.of(context).push(
            QsRoute<void>(builder: (_) => const SupportScreen()),
          ),
        );
      }
      return Stack(
        children: [
          AuthScreen(repository: _repository),
          SafeArea(
            child: Align(
              alignment: AlignmentDirectional.topStart,
              child: IconButton(
                tooltip: 'رجوع للتعريف بالمنصة',
                icon: const Icon(Icons.arrow_forward_rounded),
                onPressed: () => setState(() => _showAuth = false),
              ),
            ),
          ),
        ],
      );
    }

    // Keyed by account: a direct account switch (no signed-out frame in
    // between) must not keep the previous account's shell — its admin
    // flag, gate, drawer identity and kept-alive pages — alive under the
    // new sign-in. A fresh gate + shell re-reads role from the server.
    return QsSecurityGate(
      key: ValueKey(user!.uid),
      onSignOut: _repository.signOut,
      child: NativeAppShell(repository: _repository),
    );
  }
}

class _AuthLoadingView extends StatelessWidget {
  const _AuthLoadingView({required this.label});

  final String label;

  @override
  Widget build(BuildContext context) {
    // The mark does the waiting: a drawn Q sweeping its own arc, no bar.
    return QsSplashView(label: label);
  }
}

class _ConfigurationScreen extends StatelessWidget {
  const _ConfigurationScreen();

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Center(
        child: Padding(
          padding: const EdgeInsets.all(28),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const QsLogo(size: 86),
              const SizedBox(height: 18),
              Text('التطبيق جاهز، وينقصه إعداد الاتصال الآمن.',
                  textAlign: TextAlign.center, style: QsType.title(context.qs)),
              const SizedBox(height: 10),
              Text(
                  'شغّل نسخة البناء مع SUPABASE_URL وSUPABASE_ANON_KEY عبر dart-define. لا تضع مفاتيح سرية داخل التطبيق.',
                  textAlign: TextAlign.center,
                  style: QsType.small(context.qs)),
            ],
          ),
        ),
      ),
    );
  }
}
