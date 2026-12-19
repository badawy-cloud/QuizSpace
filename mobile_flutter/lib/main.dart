import 'dart:async';

import 'package:firebase_auth/firebase_auth.dart' as firebase;
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'data/quizspace_repository.dart';
import 'design/qs_overlay.dart';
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
import 'security/pinned_http.dart';
import 'security/security_flags.dart';
import 'security/secure_session_storage.dart';
import 'widgets/update_gate.dart';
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
  unawaited(AppIconService().applyAutoOnLaunch());

  unawaited(loadSecurityFlags()
      .then((flags) => setPinningAllowed(flags.pinningEnabled)));

  const supabaseUrl = String.fromEnvironment('SUPABASE_URL');
  const supabaseAnonKey = String.fromEnvironment('SUPABASE_ANON_KEY');

  if (supabaseUrl.isEmpty || supabaseAnonKey.isEmpty) {
    runApp(QuizSpaceApp(configurationMissing: true, themePref: themePref));
    return;
  }

  try {
    await Firebase.initializeApp();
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
    return const _InternetRequiredGate(child: UpdateGate(child: _AuthGate()));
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
        builder: (context, _) => _app(pref),
      ),
    );
  }

  Widget _app(ThemePref pref) {
    return MaterialApp(
      title: 'QuizSpace',
      debugShowCheckedModeBanner: false,
      theme: QsTheme.light(),
      darkTheme: QsTheme.dark(),
      themeMode: pref.mode,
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
            child: child ?? const SizedBox.shrink(),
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

class _AuthGateState extends State<_AuthGate> {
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
    DeepLinkService.instance.start();
    _repository = QuizSpaceRepository(
      supabaseUrl: const String.fromEnvironment('SUPABASE_URL'),
      supabaseAnonKey: const String.fromEnvironment('SUPABASE_ANON_KEY'),
    );
    _push = PushService(repository: _repository);
    _user = _repository.currentUser;
    if (_user != null) _push.start();
    _authSubscription = _repository.authChanges.listen(_onAuthChanged);
    _initializing = false;
  }

  void _onAuthChanged(firebase.User? user) {
    if (!mounted) return;
    if (user == null) {
      _push.stop();
    } else {
      _push.start();
    }
    setState(() {
      _user = user;
      if (user == null) _showAuth = false;
    });
  }

  @override
  void dispose() {
    _authSubscription?.cancel();
    _push.stop();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_initializing) return const _AuthLoadingView(label: 'بنجهز جلستك...');
    final user = _user;
    if (user == null) {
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

    return NativeAppShell(repository: _repository);
  }
}

class _InternetRequiredGate extends StatefulWidget {
  const _InternetRequiredGate({required this.child});

  final Widget child;

  @override
  State<_InternetRequiredGate> createState() => _InternetRequiredGateState();
}

class _InternetRequiredGateState extends State<_InternetRequiredGate> {
  bool _checking = true;
  bool _online = false;

  @override
  void initState() {
    super.initState();
    _checkConnection();
  }

  Future<void> _checkConnection() async {
    if (mounted) setState(() => _checking = true);
    var online = false;
    final client =
        createPinnedHttpClient(connectionTimeout: const Duration(seconds: 5));
    try {
      final request = await client
          .getUrl(Uri.parse('https://quiz-space.live/'))
          .timeout(const Duration(seconds: 7));
      final response =
          await request.close().timeout(const Duration(seconds: 7));
      await response.drain<void>();
      online = true;
    } catch (_) {
      online = false;
    } finally {
      client.close(force: true);
    }
    if (mounted) {
      setState(() {
        _online = online;
        _checking = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_checking) {
      return const _AuthLoadingView(label: 'بنتأكد من الاتصال بالإنترنت...');
    }
    if (_online) return widget.child;
    final t = context.qs;
    return Scaffold(
      backgroundColor: t.paper,
      body: SafeArea(
        child: Center(
          child: Padding(
            padding: const EdgeInsets.all(28),
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              const QsLogo(size: 86),
              const SizedBox(height: 20),
              Text('الاتصال بالإنترنت مطلوب',
                  textAlign: TextAlign.center, style: QsType.title(t)),
              const SizedBox(height: 10),
              Text(
                  'QuizSpace بيحمّل بيانات الحساب والاختبارات مباشرة من السيرفر. اتصل بالإنترنت ثم جرّب تاني.',
                  textAlign: TextAlign.center,
                  style: QsType.small(t)),
              const SizedBox(height: 20),
              QsPrimaryButton(
                  label: 'إعادة المحاولة',
                  icon: Icons.refresh_rounded,
                  onPressed: _checkConnection),
            ]),
          ),
        ),
      ),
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
