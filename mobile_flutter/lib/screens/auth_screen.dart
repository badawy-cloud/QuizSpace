// «تسجيل الدخول» — the first sheet of the app, on the same paper/ink/brass
// material as everything behind it (Phase 3, Slice I). The old page had
// its own 32-colour palette and a galaxy field; now the mark, the hero
// and the form are stamped on the shared sheet, and every colour comes
// from the tokens.
//
// Presentation only: sign-in, sign-up, Google, password reset and the
// website-account link route behave exactly as before.
//
// The sheet carries two wave families, orange and turquoise: sign-in
// rests orange-dominant, sign-up turquoise-dominant, and swapping modes
// morphs the waves (colour, phase and depth) over one travel instead
// of cutting. The verify/recovery steps rest at the even blend. The
// waves settle when the travel ends — no ambient loop repainting the
// first screen forever — and reduced motion rests them at once.
//
// Soft-login pass (reel inspo): the card, fields and buttons carry the
// diffused softShadow instead of the letterpress offset, fields lift
// on focus, and the light/dark toggle morphs on the app-wide 420ms
// theme travel. Paper/ink/brass identity and every auth route stay.
import 'dart:math' as math;

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:google_sign_in/google_sign_in.dart';

import '../data/quizspace_repository.dart';
import '../design/qs_motion.dart';
import '../design/qs_splash.dart';
import '../design/qs_tokens.dart';
import '../design/qs_widgets.dart';
import '../design/theme_pref.dart';
import '../services/account_security_service.dart';
import '../services/onboarding_store.dart';
import '../widgets/account_widgets.dart';

/// Which step of the auth sheet is showing. Sign-up lands on
/// [verifyEmail] (the account stays signed out until the mail link is
/// tapped — the server refuses unverified sessions), and «نسيت كلمة
/// المرور؟» opens [recovery], the reset-link states.
enum _AuthStage { form, verifyEmail, recovery }

class AuthScreen extends StatefulWidget {
  const AuthScreen({
    super.key,
    required this.repository,
    this.securityService = const FirebaseAccountSecurityService(),
    this.onboardingStore = const OnboardingStore(),
    this.resendCooldown = qsResendCooldown,
  });

  final QuizSpaceRepository repository;

  /// Verification resends; injectable so tests drive a fake.
  final AccountSecurityService securityService;

  /// The once-after-sign-up onboarding sheet's local store.
  final OnboardingStore onboardingStore;

  /// Resend cooldown for the verify/recovery steps.
  final Duration resendCooldown;

  @override
  State<AuthScreen> createState() => _AuthScreenState();
}

class _AuthScreenState extends State<AuthScreen> {
  final _formKey = GlobalKey<FormState>();
  final _emailController = TextEditingController();
  final _passwordController = TextEditingController();
  bool _isRegister = false;
  bool _loading = false;
  bool _googleLoading = false;
  bool _showPassword = false;
  String? _error;

  /// True when the sign-in failed in the way Firebase reports a password
  /// that does not exist on this side. The account may simply belong to
  /// the website, where sign-up goes through Supabase, so the screen
  /// offers the one route that works: sign up here with the same email,
  /// and the server links the two.
  bool _offerWebsiteLink = false;

  /// The address the website-link offer was earned by. Editing the
  /// email away from it retires the offer: it was a verdict on that
  /// address, not on whatever gets typed next.
  String? _offerForEmail;
  String? _success;
  _AuthStage _stage = _AuthStage.form;

  /// Recovery sub-state: the reset link has been sent at least once.
  bool _recoverySent = false;

  @override
  void initState() {
    super.initState();
    _emailController.addListener(_retireStaleWebsiteOffer);
    final notice = widget.repository.takePendingAuthNotice();
    if (notice != null) {
      _emailController.text = notice.email;
      // Both notices land on sign-in: the success one says «ارجع وسجّل
      // الدخول» (the account exists now — the register form would only
      // answer «البريد مسجّل بالفعل»), and the error one is an
      // unverified sign-in retrying the same door.
      _isRegister = false;
      if (notice.kind == MobileAuthNoticeKind.success) {
        _success = notice.message;
      } else {
        _error = notice.message;
      }
    }
  }

  void _retireStaleWebsiteOffer() {
    if (!_offerWebsiteLink) return;
    if (_emailController.text.trim().toLowerCase() == _offerForEmail) return;
    setState(() {
      _offerWebsiteLink = false;
      _offerForEmail = null;
    });
  }

  @override
  void dispose() {
    _emailController.removeListener(_retireStaleWebsiteOffer);
    _emailController.dispose();
    _passwordController.dispose();
    super.dispose();
  }

  Future<void> _signInWithGoogle() async {
    if (_loading || _googleLoading) return;
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() {
      _googleLoading = true;
      _error = null;
      _success = null;
    });
    String? nextError;
    try {
      await widget.repository.signInWithGoogle();
      // A typed password from the other door must not linger on the
      // sheet once Google has signed someone in. Guarded: the shell
      // may already have swapped this screen out (disposing the
      // controller) while the sign-in was landing.
      if (mounted) _passwordController.clear();
    } on GoogleSignInException catch (error) {
      nextError = googleSignInErrorMessage(error);
    } on FirebaseAuthException catch (error) {
      nextError = qsAuthErrorMessage(error.code, google: true);
    } catch (error) {
      nextError = qsAuthUnexpectedErrorMessage(error,
          fallback:
              'تعذر إكمال تسجيل الدخول بحساب Google. حاول مرة أخرى، ولو اتكررت حدّث التطبيق وGoogle Play services.');
    } finally {
      if (mounted) {
        setState(() {
          _googleLoading = false;
          _error = nextError;
        });
      }
    }
  }

  void _openRecovery() {
    if (_loading || _googleLoading) return;
    setState(() {
      _showPassword = false;
      _stage = _AuthStage.recovery;
      _recoverySent = false;
      _error = null;
      _success = null;
    });
  }

  void _backToForm({bool register = false}) {
    if (_loading || _googleLoading) return;
    setState(() {
      _showPassword = false;
      _stage = _AuthStage.form;
      _isRegister = register;
      _recoverySent = false;
      _error = null;
      _success = null;
      _offerWebsiteLink = false;
    });
  }

  /// Sends (or resends) the Firebase reset link. There is no code to
  /// type back — the link in the mail is the recovery.
  Future<void> _sendRecoveryLink() async {
    if (_loading || _googleLoading) return;
    final email = _emailController.text.trim();
    final emailError = qsAuthEmailError(email);
    if (emailError != null) {
      setState(() => _error = emailError);
      return;
    }
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() {
      _loading = true;
      _error = null;
      _success = null;
    });
    try {
      await widget.repository.sendPasswordReset(email: email);
      if (mounted) setState(() => _recoverySent = true);
    } on FirebaseAuthException catch (error) {
      if (!mounted) return;
      if (qsRecoveryKeepsSentFace(error.code)) {
        // Same face as a sent link: whether this email has an account
        // (or what state it is in) is not information the recovery
        // door hands out.
        setState(() => _recoverySent = true);
      } else {
        setState(() => _error = qsAuthErrorMessage(error.code));
      }
    } catch (error) {
      if (mounted) {
        setState(() => _error = qsAuthUnexpectedErrorMessage(error,
            fallback: 'تعذر إرسال رابط الاستعادة. حاول مرة أخرى بعد شوية.'));
      }
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  /// «أكّدت بريدي» — retrying the sign-in is the verification check
  /// that counts, because the server re-reads the verified flag and
  /// refuses the session until the mail link has been tapped.
  Future<void> _checkVerified() async {
    if (_loading || _googleLoading) return;
    final email = _emailController.text.trim();
    final password = _passwordController.text;
    setState(() {
      _loading = true;
      _error = null;
      _success = null;
    });
    try {
      await widget.repository.signIn(
        email: email,
        password: password,
      );
      await _applyPendingOnboardingName(email: email);
      if (mounted) _passwordController.clear();
    } on FirebaseAuthException catch (error) {
      if (mounted) {
        // This panel is already showing the verdict; drain the
        // repository's copy so a later fresh auth screen (after a
        // sign-out) does not replay it as if it just happened.
        if (error.code == 'email-not-verified') {
          widget.repository.takePendingAuthNotice();
        }
        setState(() => _error = error.code == 'email-not-verified'
            ? 'لسه البريد مش مؤكّد. اضغط رابط التفعيل في الرسالة الأول، وبعدين ارجع واضغط الزر ده تاني.'
            : qsAuthErrorMessage(error.code));
      }
    } catch (error) {
      if (mounted) {
        setState(() => _error = qsAuthUnexpectedErrorMessage(error,
            fallback: 'تعذر التحقق من البريد الآن. حاول مرة أخرى بعد شوية.'));
      }
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _resendVerification() async {
    // Busy-guarded like every other auth action: the resend signs in
    // transiently and back out, so a second resend — or «أكّدت بريدي»
    // landing mid-flight — raced that sign-out, which could end the
    // real session the check had just opened (or the other resend's).
    // Holding _loading serialises the whole sheet behind it and
    // disables the panel's buttons through `busy`.
    if (_loading || _googleLoading) return;
    final email = _emailController.text.trim();
    final password = _passwordController.text;
    setState(() {
      _loading = true;
      _error = null;
      _success = null;
    });
    try {
      await widget.securityService.resendVerificationForCredentials(
        email: email,
        password: password,
      );
      if (mounted) {
        setState(() => _success =
            'اتبعتت رسالة تأكيد جديدة. افتحها واضغط رابط التفعيل، ودوّر في Spam لو مش ظاهرة.');
      }
    } on AccountSecurityException catch (error) {
      if (mounted) setState(() => _error = error.message);
    } catch (error) {
      if (mounted) {
        setState(() => _error = qsAuthUnexpectedErrorMessage(error,
            fallback: 'تعذر إرسال رسالة التأكيد. حاول مرة أخرى بعد شوية.'));
      }
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  /// The onboarding sheet's display name reaches the account on the
  /// first verified session, through the existing profile update.
  /// Best-effort: a failure leaves the name pending for settings to
  /// apply, and never blocks the sign-in that just succeeded.
  Future<void> _applyPendingOnboardingName({required String email}) async {
    try {
      final name = await widget.onboardingStore.pendingName(email: email);
      if (name == null) return;
      // The name was captured for [email]'s sign-up; write it only if
      // that is still the signed-in account. If the session changed
      // under the awaits above, leave the name pending for its owner
      // instead of renaming whoever holds the phone now.
      final currentEmail =
          widget.repository.currentUser?.email?.trim().toLowerCase();
      // Exact match required: a missing session/email is not proof
      // this is still the name's owner — the session may have ended
      // (or changed to an account with no email) under the await,
      // and writing then renames whoever holds the phone now.
      if (currentEmail == null ||
          currentEmail.isEmpty ||
          currentEmail != email.trim().toLowerCase()) {
        return;
      }
      await widget.repository.updateOwnProfile(name: name);
      // Clear only the name just applied: if the pending slot was
      // re-captured for another sign-up while the update was in
      // flight, it is that account's name now, not this one's.
      if (await widget.onboardingStore.pendingName(email: email) == name) {
        await widget.onboardingStore.clearPendingName();
      }
    } catch (_) {}
  }

  /// Once after a fresh sign-up: the web modal's fields, skippable,
  /// stored locally (see [OnboardingStore]).
  Future<void> _maybeShowOnboarding({required String email}) async {
    // Best-effort, like the pending-name apply: the account already
    // exists by the time this runs, so a sheet/store failure must not
    // surface as a failed sign-up and send the member back to retry
    // into «البريد مسجّل بالفعل».
    try {
      if (await widget.onboardingStore.isDone()) return;
      if (!mounted) return;
      await showQsOnboardingSheet(context,
          store: widget.onboardingStore, email: email);
    } catch (_) {}
  }

  Future<void> _submit() async {
    if (_loading || _googleLoading) return;
    // A stale submit callback (keyboard «done» queued across a stage
    // switch) can land after the form left the tree; that is a no-op,
    // not a crash on a null form state.
    final form = _formKey.currentState;
    if (form == null || !form.validate()) return;
    final email = _emailController.text.trim();
    final password = _passwordController.text;
    final register = _isRegister;
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() {
      _loading = true;
      _error = null;
      _success = null;
    });

    String? nextError;
    String? nextSuccess;
    try {
      if (register) {
        await widget.repository.signUp(
          email: email,
          password: password,
        );
        // The new account is signed out until its email is verified;
        // the verify step owns the wait, and the onboarding sheet
        // shows once over it.
        if (mounted) {
          // The verify step is the notice, shown live: drain the
          // repository's pending copy, or the next fresh auth screen
          // (e.g. after a later sign-out) replays «تم إرسال رسالة
          // تأكيدية» with this email prefilled. If this screen died
          // mid-sign-up the notice stays for its replacement.
          widget.repository.takePendingAuthNotice();
          setState(() {
            _stage = _AuthStage.verifyEmail;
            _offerWebsiteLink = false;
            _offerForEmail = null;
            _showPassword = false;
          });
          await _maybeShowOnboarding(email: email);
        }
      } else {
        await widget.repository.signIn(
          email: email,
          password: password,
        );
        await _applyPendingOnboardingName(email: email);
        if (mounted) _passwordController.clear();
        if (mounted) {
          setState(() {
            _offerWebsiteLink = false;
            _offerForEmail = null;
          });
        }
      }
    } on FirebaseAuthException catch (error) {
      nextError = qsAuthErrorMessage(error.code, register: register);
      // Only a sign-in can mean "this account lives on the website". A
      // failed sign-up has its own reasons and must not point at this
      // route.
      final unknownHere = error.code == 'invalid-credential' ||
          error.code == 'wrong-password' ||
          error.code == 'user-not-found';
      if (mounted) {
        setState(() {
          _offerWebsiteLink = !register && unknownHere;
          _offerForEmail =
              _offerWebsiteLink ? email.toLowerCase() : null;
          // An unverified account gets the verify step, where the
          // resend and the re-check live, not a dead-end error line.
          if (!register && error.code == 'email-not-verified') {
            _stage = _AuthStage.verifyEmail;
            nextError = null;
            // Shown live by the verify step; drain the pending copy
            // so it cannot replay on a later fresh auth screen.
            widget.repository.takePendingAuthNotice();
          }
        });
      }
    } catch (error) {
      nextError = qsAuthUnexpectedErrorMessage(error,
          fallback: register
              ? 'تعذر إنشاء الحساب الآن. حاول مرة أخرى بعد شوية.'
              : 'تعذر تسجيل الدخول الآن. حاول مرة أخرى بعد شوية.');
    } finally {
      if (mounted) {
        setState(() {
          _loading = false;
          _error = nextError;
          _success = nextSuccess;
        });
      }
    }
  }

  void _toggleMode() {
    if (_loading || _googleLoading) return;
    setState(() {
      _isRegister = !_isRegister;
      _showPassword = false;
      _error = null;
      _success = null;
      _offerWebsiteLink = false;
      _offerForEmail = null;
    });
  }

  /// Taking the website-link offer is a mode switch like any other:
  /// it must not land while a Google sign-in is in flight (its result
  /// would then write its error/state onto the register form), and a
  /// revealed password hides again on the way over.
  void _takeWebsiteLink() {
    if (_loading || _googleLoading) return;
    setState(() {
      _isRegister = true;
      _showPassword = false;
      _error = null;
      _success = null;
      _offerWebsiteLink = false;
      _offerForEmail = null;
    });
  }

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    final busy = _loading || _googleLoading;
    // With the keys up there is no room for the mark and the greeting:
    // the header keeps only the mark and the form takes the space left.
    final compact = MediaQuery.viewInsetsOf(context).bottom > 0;

    return Scaffold(
      backgroundColor: t.paper,
      body: Stack(
        children: [
          const Positioned.fill(
            child: QsPaper(child: SizedBox.expand()),
          ),
          Positioned.fill(
            child: QsAuthWaves(
              key: const Key('qs-auth-waves'),
              targetBlend:
                  _stage == _AuthStage.form ? (_isRegister ? 1 : 0) : 0.5,
              compact: compact,
            ),
          ),
          Directionality(
            textDirection: TextDirection.rtl,
            child: SafeArea(
              child: Stack(
                children: [
                  SingleChildScrollView(
                    padding: EdgeInsets.fromLTRB(
                        22, compact ? 12 : 24, 22, QsSpace.lg),
                    child: Center(
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 430),
                        child: Column(
                          children: [
                            _Header(compact: compact, isRegister: _isRegister),
                            SizedBox(height: compact ? QsSpace.md : QsSpace.lg),
                            QsRise(
                              index: 1,
                              child: QsCard(
                                softShadow: true,
                                radius: QsRadius.cardLarge,
                                padding:
                                    const EdgeInsets.fromLTRB(18, 16, 18, 14),
                                // The card grows into sign-up (the password
                                // checklist) and settles back for sign-in on
                                // the same travel as the waves, instead of
                                // jumping a checklist-height in one frame.
                                child: AnimatedSize(
                                  // Not Duration.zero under reduced
                                  // motion: a zero-duration controller
                                  // completes inside performLayout and
                                  // its listener re-dirties the render
                                  // object mid-layout (framework
                                  // assertion whenever the card's size
                                  // changes, e.g. mode switch on a
                                  // weak/reduced-motion device). 1ms
                                  // rests it just as still.
                                  duration: qsReduceMotion(context)
                                      ? const Duration(milliseconds: 1)
                                      : const Duration(milliseconds: 360),
                                  curve: QsMotion.easeTravel,
                                  alignment: Alignment.topCenter,
                                  child: Column(
                                    children: [
                                      if (_stage == _AuthStage.verifyEmail)
                                        QsVerifyEmailPanel(
                                          email: _emailController.text.trim(),
                                          busy: _loading,
                                          error: _error,
                                          notice: _success,
                                          resendCooldown: widget.resendCooldown,
                                          onCheckVerified: _checkVerified,
                                          onResend: _resendVerification,
                                          onBack: () => _backToForm(),
                                        )
                                      else if (_stage == _AuthStage.recovery)
                                        QsRecoveryPanel(
                                          emailController: _emailController,
                                          sent: _recoverySent,
                                          busy: _loading,
                                          error: _error,
                                          resendCooldown: widget.resendCooldown,
                                          onSend: _sendRecoveryLink,
                                          onBack: () => _backToForm(),
                                        )
                                      else ...[
                                        QsSegmentedTabs(
                                          labels: const [
                                            'تسجيل الدخول',
                                            'حساب جديد'
                                          ],
                                          selectedIndex: _isRegister ? 1 : 0,
                                          onSelect: (index) {
                                            // Tapping the segment already lit is
                                            // not a mode change.
                                            if (!busy &&
                                                (index == 1) != _isRegister) {
                                              _toggleMode();
                                            }
                                          },
                                        ),
                                        const SizedBox(height: 18),
                                        _AuthForm(
                                          formKey: _formKey,
                                          emailController: _emailController,
                                          passwordController:
                                              _passwordController,
                                          isRegister: _isRegister,
                                          busy: busy,
                                          showPassword: _showPassword,
                                          onToggleShowPassword: () => setState(
                                              () => _showPassword =
                                                  !_showPassword),
                                          onResetPassword: _openRecovery,
                                          onSubmit: _submit,
                                          error: _error,
                                          success: _success,
                                          offerWebsiteLink:
                                              _offerWebsiteLink && !_isRegister,
                                          onTakeWebsiteLink:
                                              busy ? null : _takeWebsiteLink,
                                        ),
                                        const SizedBox(height: QsSpace.md),
                                        QsPrimaryButton(
                                          softShadow: true,
                                          label: _isRegister
                                              ? 'إنشاء حساب'
                                              : 'تسجيل الدخول',
                                          // The icon mirrors with direction: in
                                          // RTL, forward points left.
                                          icon: Icons.arrow_forward_rounded,
                                          height: 56,
                                          busy: _loading,
                                          onPressed: busy ? null : _submit,
                                        ),
                                        _SwitchLine(
                                          isRegister: _isRegister,
                                          enabled: !busy,
                                          onTap: _toggleMode,
                                        ),
                                      ],
                                    ],
                                  ),
                                ),
                              ),
                            ),
                            if (_stage == _AuthStage.form) ...[
                              const SizedBox(height: QsSpace.lg),
                              const _OrDivider(),
                              const SizedBox(height: QsSpace.md),
                              _GoogleButton(
                                busy: busy,
                                loading: _googleLoading,
                                onPressed: busy ? null : _signInWithGoogle,
                              ),
                            ],
                            const SizedBox(height: QsSpace.md),
                            Row(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                Icon(Icons.shield_outlined,
                                    size: 16, color: t.inkFaint),
                                const SizedBox(width: 7),
                                Flexible(
                                  child: Text(
                                    'تسجيل آمن بدون مفاتيح إدارية داخل التطبيق',
                                    textAlign: TextAlign.center,
                                    style: QsType.micro(t),
                                  ),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                  PositionedDirectional(
                    top: 10,
                    end: 16,
                    child: const _ThemeToggle(),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// The mark on the sheet, the brand, and the one promise line. The hero
/// rises word by word through a mask — whole Arabic words, so the joins
/// inside each word never break.
class _Header extends StatelessWidget {
  const _Header({required this.compact, required this.isRegister});

  final bool compact;
  final bool isRegister;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    return Column(
      children: [
        QsMark(
          size: compact ? 44 : 76,
          ring: t.brass,
          accent: t.brick,
          tail: t.ink,
        ),
        if (!compact) ...[
          const SizedBox(height: QsSpace.sm),
          QsBidiText(
            'Quiz Space',
            style: QsType.body(t).copyWith(
                fontSize: 14.5, fontWeight: FontWeight.w800, color: t.inkSoft),
          ),
          const SizedBox(height: QsSpace.sm),
          // The greeting swaps with the mode on the waves' travel: the
          // old line fades down, the new one rises through its mask.
          AnimatedSwitcher(
            duration: qsReduceMotion(context)
                ? Duration.zero
                : const Duration(milliseconds: 420),
            switchInCurve: QsMotion.easeEnter,
            switchOutCurve: QsMotion.easeExit,
            transitionBuilder: (child, animation) => FadeTransition(
              opacity: animation,
              child: SlideTransition(
                position: Tween<Offset>(
                  begin: const Offset(0, 0.18),
                  end: Offset.zero,
                ).animate(animation),
                child: child,
              ),
            ),
            child: Column(
              key: ValueKey<bool>(isRegister),
              children: [
                _MaskRiseWords(
                    isRegister ? 'ابدأ رحلة تعلّم جديدة' : 'أهلاً بعودتك'),
                const SizedBox(height: QsSpace.xs),
                Text(
                  isRegister
                      ? 'اختبارات وألعاب تعليمية بالعربية، تصمّمها وتشاركها في دقائق.'
                      : 'كمّل من حيث وقفت: اختباراتك ونقاطك مستنياك.',
                  textAlign: TextAlign.center,
                  style: QsType.small(t).copyWith(fontSize: 13.5, height: 1.55),
                ),
              ],
            ),
          ),
        ],
      ],
    );
  }
}

/// Mask-rise for a hero line: each whole word starts below its own clip
/// and rises into place, staggered, on the enter curve. Reduced motion
/// shows the line settled. Screen readers hear the full line once.
class _MaskRiseWords extends StatefulWidget {
  const _MaskRiseWords(this.text);

  final String text;

  @override
  State<_MaskRiseWords> createState() => _MaskRiseWordsState();
}

class _MaskRiseWordsState extends State<_MaskRiseWords>
    with SingleTickerProviderStateMixin {
  // Created in initState, not lazily: under reduced motion build
  // never touches the controller, so a lazy field was first read in
  // dispose — creating a ticker on a deactivated element, which
  // throws. Eager creation makes dispose always safe.
  late final AnimationController _controller;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 780),
    )..forward();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    final style = QsType.hero(t).copyWith(fontSize: 26);
    if (qsReduceMotion(context)) {
      return Text(widget.text, textAlign: TextAlign.center, style: style);
    }
    final words = widget.text.split(' ');
    return Semantics(
      label: widget.text,
      child: ExcludeSemantics(
        child: Wrap(
          alignment: WrapAlignment.center,
          spacing: 7,
          children: [
            for (var i = 0; i < words.length; i++)
              ClipRect(
                child: AnimatedBuilder(
                  animation: _controller,
                  builder: (context, child) {
                    final start = i * 0.11;
                    final v =
                        Interval(start, start + 0.6, curve: QsMotion.easeEnter)
                            .transform(_controller.value);
                    return Opacity(
                      opacity: v,
                      child: Transform.translate(
                        offset: Offset(0, 30 * (1 - v)),
                        child: child,
                      ),
                    );
                  },
                  child: Text(words[i], style: style),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// One tap swaps the theme for the whole app, and the choice is
/// remembered on the device. The icon reflects the resolved brightness —
/// under «النظام» it shows what the system is showing, and the first tap
/// lands on the opposite.
class _ThemeToggle extends StatelessWidget {
  const _ThemeToggle();

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    final pref = ThemeScope.maybeOf(context);
    final dark = Theme.of(context).brightness == Brightness.dark;
    return QsPressable(
      borderRadius: QsRadius.chip,
      minHitSize: 44,
      semanticLabel:
          dark ? 'التبديل إلى الوضع الفاتح' : 'التبديل إلى الوضع الداكن',
      onTap: pref == null
          ? null
          : () => pref.toggle(platformBrightness: Theme.of(context).brightness),
      child: AnimatedContainer(
        duration:
            qsReduceMotion(context) ? Duration.zero : QsMotion.sheet,
        curve: QsMotion.easeTravel,
        width: 44,
        height: 44,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: t.paperRaised,
          border: Border.all(color: t.lineStrong),
          boxShadow: t.softShadow(lift: 0.3),
        ),
        child: Center(
          child: AnimatedSwitcher(
            duration:
                qsReduceMotion(context) ? Duration.zero : QsMotion.sheet,
            switchInCurve: QsMotion.easeEnter,
            switchOutCurve: QsMotion.easeExit,
            transitionBuilder: (child, animation) => FadeTransition(
              opacity: animation,
              child: RotationTransition(
                turns: Tween<double>(begin: -0.35, end: 0).animate(animation),
                child: ScaleTransition(scale: animation, child: child),
              ),
            ),
            child: Icon(
              dark ? Icons.light_mode_rounded : Icons.dark_mode_rounded,
              key: ValueKey<bool>(dark),
              size: 20,
              color: t.accent,
            ),
          ),
        ),
      ),
    );
  }
}

class _AuthForm extends StatelessWidget {
  const _AuthForm({
    required this.formKey,
    required this.emailController,
    required this.passwordController,
    required this.isRegister,
    required this.busy,
    required this.showPassword,
    required this.onToggleShowPassword,
    required this.onResetPassword,
    required this.onSubmit,
    required this.error,
    required this.success,
    required this.offerWebsiteLink,
    required this.onTakeWebsiteLink,
  });

  final GlobalKey<FormState> formKey;
  final TextEditingController emailController;
  final TextEditingController passwordController;
  final bool isRegister;
  final bool busy;
  final bool showPassword;
  final VoidCallback onToggleShowPassword;
  final VoidCallback onResetPassword;
  final VoidCallback onSubmit;
  final String? error;
  final String? success;
  final bool offerWebsiteLink;
  final VoidCallback? onTakeWebsiteLink;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    final theme = Theme.of(context);
    // The fields sit in the raised panel, so they take the page sheet as
    // their fill — pressed into the card, not floating on it.
    return Theme(
      data: theme.copyWith(
        inputDecorationTheme: theme.inputDecorationTheme.copyWith(
          fillColor: t.paper,
          hintStyle: QsType.small(t).copyWith(color: t.inkFaint),
          errorStyle: QsType.micro(t).copyWith(color: t.brick, fontSize: 12),
          enabledBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(QsRadius.field),
            borderSide: BorderSide(color: t.lineStrong, width: 1.2),
          ),
          border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(QsRadius.field),
            borderSide: BorderSide(color: t.lineStrong, width: 1.2),
          ),
          focusedBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(QsRadius.field),
            borderSide: BorderSide(color: t.accent, width: 1.6),
          ),
          errorBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(QsRadius.field),
            borderSide: BorderSide(color: t.brick, width: 1.2),
          ),
          focusedErrorBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(QsRadius.field),
            borderSide: BorderSide(color: t.brick, width: 1.6),
          ),
        ),
      ),
      child: Form(
        key: formKey,
        child: AutofillGroup(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const _FieldLabel(
                  text: 'البريد الإلكتروني',
                  icon: Icons.alternate_email_rounded),
              const SizedBox(height: 8),
              _SoftFieldShell(
                child: TextFormField(
                controller: emailController,
                keyboardType: TextInputType.emailAddress,
                textDirection: TextDirection.ltr,
                textInputAction: TextInputAction.next,
                autocorrect: false,
                enableSuggestions: false,
                smartDashesType: SmartDashesType.disabled,
                smartQuotesType: SmartQuotesType.disabled,
                autofillHints: const [AutofillHints.email],
                enabled: !busy,
                style: QsType.body(t).copyWith(fontSize: 15),
                decoration: const InputDecoration(hintText: 'name@example.com'),
                validator: (value) => qsAuthEmailError(value),
                ),
              ),
              const SizedBox(height: 16),
              const _FieldLabel(
                  text: 'كلمة المرور', icon: Icons.lock_outline_rounded),
              const SizedBox(height: 8),
              _SoftFieldShell(
                child: TextFormField(
                controller: passwordController,
                obscureText: !showPassword,
                // Latin/digit passwords read in their own order even
                // on the RTL sheet, and no keyboard "help" rewrites
                // the secret (autocorrect, smart punctuation).
                textDirection: TextDirection.ltr,
                textInputAction: TextInputAction.done,
                autocorrect: false,
                enableSuggestions: false,
                smartDashesType: SmartDashesType.disabled,
                smartQuotesType: SmartQuotesType.disabled,
                autofillHints: [
                  isRegister
                      ? AutofillHints.newPassword
                      : AutofillHints.password,
                ],
                enabled: !busy,
                style: QsType.body(t).copyWith(fontSize: 15),
                decoration: InputDecoration(
                  hintText: isRegister
                      ? qsPasswordRequirementMessage
                      : 'اكتب كلمة المرور',
                  suffixIcon: IconButton(
                    tooltip: showPassword
                        ? 'إخفاء كلمة المرور'
                        : 'إظهار كلمة المرور',
                    onPressed: busy ? null : onToggleShowPassword,
                    constraints:
                        const BoxConstraints(minWidth: 44, minHeight: 44),
                    icon: Icon(
                      showPassword
                          ? Icons.visibility_off_outlined
                          : Icons.visibility_outlined,
                      color: t.inkSoft,
                    ),
                  ),
                ),
                validator: (value) {
                  final password = value ?? '';
                  if (!isRegister) {
                    return password.isEmpty ? 'اكتب كلمة المرور.' : null;
                  }
                  return qsIsStrongPassword(password)
                      ? null
                      : qsPasswordRequirementMessage;
                },
                onFieldSubmitted: (_) => onSubmit(),
                ),
              ),
              if (isRegister) ...[
                const SizedBox(height: QsSpace.xs),
                ValueListenableBuilder<TextEditingValue>(
                  valueListenable: passwordController,
                  builder: (context, value, _) =>
                      QsPasswordChecklist(password: value.text),
                ),
              ],
              if (!isRegister)
                Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: TextButton(
                    onPressed: busy ? null : onResetPassword,
                    style: TextButton.styleFrom(
                      foregroundColor: t.accent,
                      minimumSize: const Size(0, 44),
                      padding: const EdgeInsets.symmetric(horizontal: 4),
                      textStyle: QsType.body(t).copyWith(
                          fontSize: 13,
                          fontWeight: FontWeight.w800,
                          color: t.accent),
                    ),
                    child: const Text('نسيت كلمة المرور؟'),
                  ),
                ),
              if (error != null && error!.isNotEmpty) ...[
                const SizedBox(height: QsSpace.sm),
                _MessageBanner(
                    text: error!,
                    color: t.brick,
                    icon: Icons.error_outline_rounded),
              ],
              if (success != null && success!.isNotEmpty) ...[
                const SizedBox(height: QsSpace.sm),
                _MessageBanner(
                    text: success!,
                    color: t.success,
                    icon: Icons.mark_email_read_outlined),
              ],
              if (offerWebsiteLink) ...[
                const SizedBox(height: QsSpace.sm),
                Text(
                  'لو حسابك اتعمل على الموقع، كلمة السر بتاعته مش بتشتغل هنا. سجّل هنا بنفس البريد، وأول ما تأكّد بريدك الحسابين بيتربطوا ويبقى نفس الحساب بنفس الاختبارات والنقاط.',
                  style: QsType.small(t).copyWith(height: 1.6),
                ),
                Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: TextButton(
                    style: TextButton.styleFrom(
                      foregroundColor: t.accent,
                      minimumSize: const Size(0, 44),
                      padding: const EdgeInsets.symmetric(horizontal: 4),
                      textStyle: QsType.body(t).copyWith(
                          fontSize: 13.5,
                          fontWeight: FontWeight.w800,
                          color: t.accent),
                    ),
                    onPressed: onTakeWebsiteLink,
                    child: const Text('اربط حساب الموقع: سجّل بنفس البريد'),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// Soft-login field shell: the field rests on a diffused shadow and
/// lifts a hair while focused, settling back on blur. Focus is read
/// from the field inside through [Focus] notifications — no controller
/// or node ownership moves, and reduced motion rests it flat.
class _SoftFieldShell extends StatefulWidget {
  const _SoftFieldShell({required this.child});

  final Widget child;

  @override
  State<_SoftFieldShell> createState() => _SoftFieldShellState();
}

class _SoftFieldShellState extends State<_SoftFieldShell> {
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    final reduced = qsReduceMotion(context);
    return Focus(
      canRequestFocus: false,
      skipTraversal: true,
      onFocusChange: (focused) {
        if (mounted && focused != _focused) {
          setState(() => _focused = focused);
        }
      },
      child: AnimatedContainer(
        duration: reduced ? Duration.zero : QsMotion.tabSwitch,
        curve: QsMotion.easeTravel,
        transform: Matrix4.translationValues(
            0, _focused && !reduced ? -1.5 : 0, 0),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(QsRadius.field),
          boxShadow: t.softShadow(lift: _focused ? 1 : 0),
        ),
        child: widget.child,
      ),
    );
  }
}

/// The line under the button that swaps the tab, so the switch is where
/// the thumb already is and not only at the top of the panel.
class _SwitchLine extends StatelessWidget {
  const _SwitchLine(
      {required this.isRegister, required this.enabled, required this.onTap});

  final bool isRegister;
  final bool enabled;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    return TextButton(
      onPressed: enabled ? onTap : null,
      style: TextButton.styleFrom(
        foregroundColor: t.accent,
        minimumSize: const Size(0, 44),
        padding: const EdgeInsets.symmetric(horizontal: 6),
      ),
      child: AnimatedSwitcher(
        duration: qsReduceMotion(context) ? Duration.zero : QsMotion.tabSwitch,
        child: Text.rich(
          TextSpan(
            children: [
              TextSpan(
                  text: isRegister ? 'لدي حساب بالفعل؟ ' : 'ليس لديك حساب؟ ',
                  style: QsType.small(t).copyWith(fontSize: 13)),
              TextSpan(
                  text: isRegister ? 'سجّل الدخول' : 'أنشئ حساباً',
                  style: QsType.small(t).copyWith(
                      fontSize: 13,
                      fontWeight: FontWeight.w800,
                      color: t.accent)),
            ],
          ),
          key: ValueKey<bool>(isRegister),
          textAlign: TextAlign.center,
        ),
      ),
    );
  }
}

class _FieldLabel extends StatelessWidget {
  const _FieldLabel({required this.text, required this.icon});

  final String text;
  final IconData icon;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    return Row(
      children: [
        Icon(icon, size: 17, color: t.accent),
        const SizedBox(width: 7),
        Text(text,
            style: QsType.body(t)
                .copyWith(fontSize: 13, fontWeight: FontWeight.w800)),
      ],
    );
  }
}

class _OrDivider extends StatelessWidget {
  const _OrDivider();

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    return Row(
      children: [
        Expanded(child: Divider(color: t.lineStrong)),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12),
          child: Text('أو',
              style: QsType.small(t).copyWith(fontWeight: FontWeight.w800)),
        ),
        Expanded(child: Divider(color: t.lineStrong)),
      ],
    );
  }
}

/// The quiet second door: raised paper, ink label, the G in accent brass
/// (no literal brand hex past the tokens).
class _GoogleButton extends StatelessWidget {
  const _GoogleButton(
      {required this.busy, required this.loading, required this.onPressed});

  final bool busy;
  final bool loading;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    return QsPressable(
      borderRadius: QsRadius.tile,
      semanticLabel: 'المتابعة باستخدام Google',
      onTap: onPressed,
      child: AnimatedContainer(
        duration:
            qsReduceMotion(context) ? Duration.zero : QsMotion.tabSwitch,
        curve: QsMotion.easeTravel,
        height: 54,
        decoration: BoxDecoration(
          color: t.paperRaised,
          borderRadius: BorderRadius.circular(QsRadius.tile),
          border: Border.all(color: t.lineStrong),
          boxShadow: busy ? null : t.softShadow(lift: 0.2),
        ),
        child: Center(
          child: loading
              ? SizedBox(
                  width: 20,
                  height: 20,
                  child: CircularProgressIndicator(
                      strokeWidth: 2.2, color: t.accent),
                )
              : Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Text('G',
                        style: TextStyle(
                            fontFamily: QsType.family,
                            color: t.accent,
                            fontSize: 22,
                            fontWeight: FontWeight.w900)),
                    const SizedBox(width: 10),
                    Flexible(
                      child: Text(
                        'المتابعة باستخدام Google',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: QsType.button(t),
                      ),
                    ),
                  ],
                ),
        ),
      ),
    );
  }
}

class _MessageBanner extends StatelessWidget {
  const _MessageBanner(
      {required this.text, required this.color, required this.icon});

  final String text;
  final Color color;
  final IconData icon;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 12),
      decoration: BoxDecoration(
        color: color.withValues(alpha: t.isDark ? 0.16 : 0.10),
        borderRadius: BorderRadius.circular(QsRadius.tile),
        border: Border.all(color: color.withValues(alpha: 0.45)),
        boxShadow: t.softShadow(),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, color: color, size: 19),
          const SizedBox(width: 9),
          Expanded(
            child: Text(text,
                style: QsType.small(t).copyWith(color: color, height: 1.5)),
          ),
        ],
      ),
    );
  }
}

/// The orange/turquoise wave families behind the auth sheet.
///
/// [targetBlend] 0 rests orange-dominant (sign-in), 1 turquoise-dominant
/// (sign-up), 0.5 even (verify/recovery). A change travels the blend —
/// colour, phase and depth together — over 900ms on the travel curve,
/// then the painter rests: there is no ambient loop. The first frame
/// sweeps in from just off-blend so the sheet arrives already moving.
/// Reduced motion rests at the target at once. Decorative only: no
/// semantics, no hit testing.
class QsAuthWaves extends StatefulWidget {
  const QsAuthWaves({
    super.key,
    required this.targetBlend,
    this.compact = false,
  });

  final double targetBlend;

  /// Keyboard up: the top family shallows so the form owns the sheet.
  final bool compact;

  @override
  State<QsAuthWaves> createState() => _QsAuthWavesState();
}

class _QsAuthWavesState extends State<QsAuthWaves>
    with SingleTickerProviderStateMixin {
  late final AnimationController _travel = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 900),
  );

  late double _from = widget.targetBlend - 0.45;
  late double _to = widget.targetBlend;

  double get _blend {
    final v = QsMotion.easeTravel.transform(_travel.value);
    return _from + (_to - _from) * v;
  }

  @override
  void initState() {
    super.initState();
    _travel.forward();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (qsReduceMotion(context)) {
      _travel.stop();
      _from = _to = widget.targetBlend;
      _travel.value = 1;
    }
  }

  @override
  void didUpdateWidget(covariant QsAuthWaves oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.targetBlend == oldWidget.targetBlend) return;
    if (qsReduceMotion(context)) {
      _from = _to = widget.targetBlend;
      _travel.value = 1;
      return;
    }
    // Retarget from wherever the blend is mid-travel, so a fast
    // double-tap on the segments never jumps.
    _from = _blend;
    _to = widget.targetBlend;
    _travel.forward(from: 0);
  }

  @override
  void dispose() {
    _travel.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    final reduced = qsReduceMotion(context);
    return IgnorePointer(
      child: ExcludeSemantics(
        child: RepaintBoundary(
          child: TweenAnimationBuilder<double>(
            tween: Tween<double>(end: widget.compact ? 0.42 : 1),
            duration: reduced ? Duration.zero : QsMotion.tabSwitch,
            curve: QsMotion.easeTravel,
            builder: (context, depth, _) => AnimatedBuilder(
              animation: _travel,
              builder: (context, _) => CustomPaint(
                size: Size.infinite,
                painter: _AuthWavePainter(
                  blend: _blend.clamp(0.0, 1.0),
                  phase: _blend * 3.2,
                  depth: depth,
                  isDark: t.isDark,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Three translucent layers per edge. The top family leads with the
/// dominant colour, the bottom family with the other, so the two modes
/// read as the same sheet turned over. Solid fills only — no gradient.
class _AuthWavePainter extends CustomPainter {
  const _AuthWavePainter({
    required this.blend,
    required this.phase,
    required this.depth,
    required this.isDark,
  });

  /// 0 orange-dominant, 1 turquoise-dominant.
  final double blend;

  /// Horizontal travel of the crests, tied to the blend so the waves
  /// move exactly while the mode is changing.
  final double phase;

  /// Top-family depth factor (keyboard shallowing), 0.42–1.
  final double depth;

  final bool isDark;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final orange = QsAccent.orange.swatch(isDark: isDark);
    final turquoise = QsAccent.turquoise.swatch(isDark: isDark);
    final dominant = Color.lerp(orange, turquoise, blend)!;
    final secondary = Color.lerp(turquoise, orange, blend)!;
    final alphaScale = isDark ? 1.3 : 1.0;
    const alphas = [0.22, 0.15, 0.09];

    void family(
        {required bool top, required Color lead, required Color other}) {
      // Back layer first, front layer last.
      for (var i = 2; i >= 0; i--) {
        final base = top
            ? size.height * 0.085 * depth + i * 26 * depth
            : size.height - (size.height * 0.07 + i * 24);
        final amplitude = (15 + i * 7) * (top ? depth : 1);
        final wavelength = size.width / (1.25 + i * 0.22);
        final layerPhase = phase * (top ? 1 : -0.8) + i * 1.35;
        double yAt(double x) =>
            base +
            math.sin(x / wavelength * math.pi * 2 + layerPhase) * amplitude +
            math.sin(x / (wavelength * 0.53) * math.pi * 2 - layerPhase) *
                amplitude *
                0.35;
        final path = Path();
        if (top) {
          path.moveTo(0, 0);
          path.lineTo(0, yAt(0));
        } else {
          path.moveTo(0, size.height);
          path.lineTo(0, yAt(0));
        }
        for (var x = 0.0; x <= size.width; x += 7) {
          path.lineTo(x, yAt(x));
        }
        path.lineTo(size.width, top ? 0 : size.height);
        path.close();
        canvas.drawPath(
          path,
          Paint()
            ..color = (i.isEven ? lead : other)
                .withValues(alpha: alphas[i] * alphaScale),
        );
        if (i == 0) {
          // The front crest carries a hairline of its own colour, so
          // the family reads as drawn waves, not a colour wash.
          final crest = Path()..moveTo(0, yAt(0));
          for (var x = 0.0; x <= size.width; x += 7) {
            crest.lineTo(x, yAt(x));
          }
          canvas.drawPath(
            crest,
            Paint()
              ..color = lead.withValues(alpha: 0.38 * alphaScale)
              ..style = PaintingStyle.stroke
              ..strokeWidth = 1.6,
          );
        }
      }
    }

    family(top: true, lead: dominant, other: secondary);
    family(top: false, lead: secondary, other: dominant);
  }

  @override
  bool shouldRepaint(_AuthWavePainter oldDelegate) =>
      oldDelegate.blend != blend ||
      oldDelegate.phase != phase ||
      oldDelegate.depth != depth ||
      oldDelegate.isDark != isDark;
}

String googleSignInErrorMessage(GoogleSignInException error) {
  switch (error.code) {
    case GoogleSignInExceptionCode.canceled:
      return 'اتلغى اختيار حساب Google. لو ما لغيتش بنفسك، حدّث Google Play services وجرّب مرة أخرى.';
    case GoogleSignInExceptionCode.clientConfigurationError:
      return 'إعداد Google للتطبيق غير مكتمل. نزّل النسخة الأخيرة بعد ضبط شهادة Android وجرّب مرة أخرى.';
    case GoogleSignInExceptionCode.providerConfigurationError:
      return 'خدمة Google غير متاحة على الجهاز حاليًا. تأكد من تحديث Google Play services ثم حاول مرة أخرى.';
    case GoogleSignInExceptionCode.uiUnavailable:
      return 'تعذر فتح اختيار حساب Google الآن. اقفل أي نافذة تسجيل مفتوحة وحاول مرة أخرى.';
    case GoogleSignInExceptionCode.interrupted:
      return 'انقطع تسجيل الدخول بحساب Google. جرّب مرة أخرى.';
    case GoogleSignInExceptionCode.userMismatch:
      return 'اختار حساب Google آخر أو سجّل خروجًا من الحساب الحالي ثم حاول مرة أخرى.';
    case GoogleSignInExceptionCode.unknownError:
      // Unknown means unknown: do not blame the connection (or the
      // account) for a failure the SDK did not name.
      return 'تعذر تسجيل الدخول بحساب Google. حاول مرة أخرى، ولو اتكررت حدّث التطبيق وGoogle Play services.';
  }
}

/// Structural email check shared by the form and the recovery step.
/// The old «contains @ and a dot» test waved through `@.`, `a b@c.d`
/// and `a@@b.c`, which then failed at Firebase with a vaguer line —
/// or, in recovery, looked like a sent link. Permissive where real
/// addresses vary (plus-tags, subdomains, unicode local parts), strict
/// about the shape every address has. Returns the Arabic line to
/// show, or null when the address is usable.
String? qsAuthEmailError(String? value) {
  const message = 'اكتب بريدًا إلكترونيًا صحيحًا، زي name@example.com';
  final email = (value ?? '').trim();
  if (email.isEmpty || email.length > 254) return message;
  // No whitespace anywhere inside: a space is a typo (or a paste of
  // two addresses), never part of one address here.
  if (email.contains(RegExp(r'\s'))) return message;
  final parts = email.split('@');
  if (parts.length != 2) return message;
  final local = parts[0];
  final domain = parts[1];
  if (local.isEmpty ||
      local.length > 64 ||
      local.startsWith('.') ||
      local.endsWith('.') ||
      local.contains('..')) {
    return message;
  }
  // Characters no unquoted local part carries, plus invisible paste
  // debris (zero-width/BOM/control) that Firebase would refuse with a
  // vaguer line — in recovery it could even look like a sent link.
  if (local.contains(RegExp(r'["(),:;<>@\[\\\]\u0000-\u001F\u007F'
      r'\u200B-\u200F\u202A-\u202E\uFEFF]'))) {
    return message;
  }
  final labels = domain.split('.');
  if (labels.length < 2) return message;
  for (final label in labels) {
    if (label.isEmpty ||
        label.length > 63 ||
        label.startsWith('-') ||
        label.endsWith('-') ||
        // Domain labels are letters/digits/hyphens (unicode letters
        // included); anything else — `_`, `$`, `!`, invisibles — is a
        // typo Firebase rejects downstream.
        label.contains(RegExp(r'[^A-Za-z0-9\-\u00C0-\uFFFF]')) ||
        label.contains(RegExp(r'[\u200B-\u200F\u202A-\u202E\uFEFF]'))) {
      return message;
    }
  }
  // A one-letter final label is a truncated domain, not a TLD, and an
  // all-numeric one is an IP fragment, not an address Firebase takes.
  if (labels.last.length < 2 ||
      !labels.last.contains(RegExp(r'[A-Za-z\u00C0-\uFFFF]'))) {
    return message;
  }
  return null;
}

/// Recovery answers that keep the «link sent» face: naming them would
/// tell a stranger whether the address has an account, and in what
/// state. Everything else (rate limit, network, bad format) is about
/// the request, not the account, and is named honestly.
bool qsRecoveryKeepsSentFace(String code) =>
    code == 'user-not-found' || code == 'user-disabled';

/// The Arabic line for a non-Firebase failure. The repository's and
/// the security service's own exceptions already carry a member-ready
/// Arabic message — show that instead of inventing a cause. Anything
/// else is honestly unknown: the old copy blamed the connection for
/// every surprise, including ones no network retry could fix.
String qsAuthUnexpectedErrorMessage(Object error,
    {required String fallback}) {
  if (error is MobileSessionException && error.message.trim().isNotEmpty) {
    return error.message;
  }
  if (error is AccountSecurityException &&
      error.message.trim().isNotEmpty) {
    return error.message;
  }
  return fallback;
}

/// Firebase code → Arabic line, in the context of the door that was
/// used. A credential refusal on the Google door is not a wrong
/// password (none was typed), and a server/config refusal is not
/// «راجع البيانات» — the member cannot fix what the copy blames
/// them for.
String qsAuthErrorMessage(String code,
    {bool register = false, bool google = false}) {
  if (code == 'email-not-verified') {
    return 'الحساب غير مؤكّد. افتح رسالة التأكيد في بريدك ثم جرّب تسجيل الدخول.';
  }
  if (code == 'user-disabled') {
    return 'الحساب متوقف حاليًا. تواصل مع الدعم من صفحة الدعم الفني.';
  }
  if (code == 'email-already-in-use') {
    return register
        ? 'البريد مسجّل بالفعل. بدّل إلى تسجيل الدخول.'
        : 'البريد ده مسجّل بطريقة دخول أخرى. سجّل بالبريد وكلمة المرور بنفس البريد.';
  }
  if (code == 'invalid-credential' ||
      code == 'wrong-password' ||
      code == 'user-not-found') {
    if (google) {
      return 'Google رفض بيانات الدخول دي. اختار حساب Google تاني أو سجّل بالبريد وكلمة المرور.';
    }
    if (register) {
      return 'تعذر إنشاء الحساب الآن. حاول مرة أخرى بعد شوية.';
    }
    return 'البريد الإلكتروني أو كلمة المرور غير صحيحة.';
  }
  if (code == 'credential-already-in-use') {
    return 'حساب Google ده مرتبط بحساب تاني. سجّل بيه مباشرة أو اختار حساب Google مختلف.';
  }
  if (code == 'weak-password') return qsPasswordRequirementMessage;
  if (code == 'invalid-email' || code == 'missing-email') {
    return 'اكتب بريدًا إلكترونيًا صحيحًا، زي name@example.com';
  }
  if (code == 'missing-password') return 'اكتب كلمة المرور.';
  if (code == 'too-many-requests') {
    return 'محاولات كتير ورا بعض. استنى شوية وحاول مرة أخرى.';
  }
  if (code == 'operation-not-allowed') {
    return 'طريقة الدخول دي مش مفعّلة حاليًا. جرّب طريقة تانية أو تواصل مع الدعم.';
  }
  if (code == 'captcha-check-failed') {
    return 'فشل التحقق الأمني. راجع اتصالك وحاول مرة أخرى.';
  }
  if (code == 'network-request-failed') {
    return 'مفيش اتصال بالإنترنت. راجع الشبكة وحاول مرة أخرى.';
  }
  if (code == 'missing-google-id-token') {
    return 'Google ما رجّعش رمز التحقق. حدّث التطبيق وحاول مرة أخرى.';
  }
  if (code == 'account-exists-with-different-credential') {
    return 'البريد ده مرتبط بطريقة دخول أخرى. سجّل بالبريد وكلمة المرور، وبعدها تقدر تستخدم Google بنفس البريد.';
  }
  if (code == 'requires-recent-login' ||
      code == 'user-token-expired' ||
      code == 'invalid-user-token') {
    return 'جلستك انتهت. سجّل دخولك مرة أخرى ثم حاول.';
  }
  if (code == 'quota-exceeded' || code == 'internal-error') {
    return 'الخدمة مشغولة أو فيها عطل مؤقت. استنى شوية وحاول مرة أخرى.';
  }
  if (code == 'invalid-api-key' || code == 'app-not-authorized') {
    return 'نسخة التطبيق دي مش قادرة توصل لخدمة الدخول. حدّث التطبيق وحاول مرة أخرى.';
  }
  if (google) {
    return 'تعذر تسجيل الدخول بحساب Google الآن. حاول مرة أخرى بعد شوية.';
  }
  return register
      ? 'تعذر إنشاء الحساب الآن. حاول مرة أخرى بعد شوية.'
      : 'تعذر تسجيل الدخول الآن. حاول مرة أخرى بعد شوية.';
}
