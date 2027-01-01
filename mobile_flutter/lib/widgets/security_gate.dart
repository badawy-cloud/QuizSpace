// The unified second-factor gate in the app, mirroring the website:
// a new phone shows a number a trusted device must pick, or takes an
// authenticator / recovery code, or an email code when the trusted
// device is offline. Trusted phones poll for approval requests and
// show the number choices. A scheduled account deletion rides along
// as a banner with its cancel door.
import 'dart:async';

import 'package:flutter/material.dart';

import '../design/qs_tokens.dart';
import '../design/qs_widgets.dart';
import '../services/account_security_api.dart';
import '../services/deep_link_service.dart';
import '../services/push_service.dart';
import 'code_boxes.dart';
import 'account_widgets.dart';

class QsSecurityGate extends StatefulWidget {
  const QsSecurityGate({
    super.key,
    required this.child,
    required this.onSignOut,
    this.api,
  });

  final Widget child;
  final Future<void> Function() onSignOut;
  final AccountSecurityApi? api;

  @override
  State<QsSecurityGate> createState() => _QsSecurityGateState();
}

class _QsSecurityGateState extends State<QsSecurityGate>
    with WidgetsBindingObserver {
  late final AccountSecurityApi _api = widget.api ?? AccountSecurityApi.instance;
  SecurityGateState? _state;
  PendingApprovalInfo? _approval;
  Timer? _pollTimer;
  Timer? _approvalTimer;
  Timer? _approvalExpiryTimer;
  StreamSubscription<String>? _approvalPushSubscription;
  StreamSubscription<String>? _deepLinkSubscription;

  /// Set when a tapped approval push named a challenge the server no
  /// longer lists (expired, denied or already resolved elsewhere).
  bool _approvalExpiredNotice = false;
  final Set<String> _dismissed = {};
  bool _busy = false;
  String? _error;
  String? _notice;
  String? _emailChallengeId;
  bool _denied = false;
  // One channel at a time: 'approval' or 'email', never both together.
  String _channel = 'approval';
  int? _matchNumber;
  bool _autoEmailSent = false;
  String _code = '';
  bool _recovery = false;
  final GlobalKey<QsCodeBoxesState> _codeBoxesKey =
      GlobalKey<QsCodeBoxesState>();
  final TextEditingController _recoveryController = TextEditingController();
  DateTime? _resendAt;
  Timer? _resendTicker;

  int _approvalTicks = 0;
  DateTime? _lastRegisterAt;

  /// Monotonic guards: register and approval polls overlap (init,
  /// resume, heartbeat, push), and a slow older answer must not
  /// overwrite a newer state — a stale needs-verification answer
  /// landing after verification re-locked the gate, and a stale
  /// approval list resurrected a dismissed request.
  int _registerGeneration = 0;
  int _pollGeneration = 0;
  bool _registering = false;

  /// In-flight register/poll, so overlapping triggers (init, resume,
  /// heartbeat, push) share one request instead of racing duplicates.
  Future<void>? _registerInFlight;
  Future<void>? _registerQueued;
  Future<void>? _pollInFlight;
  Future<void>? _pollQueued;

  /// Approval polling only earns its keep in the foreground; a push
  /// tap or the resume handler checks at once when it matters.
  bool _foregrounded = true;

  /// Approval challenges are minted server-side only for an account
  /// with two-factor on (register_session: needs_verification is
  /// twoFactor && !trusted, and no challenge is created otherwise),
  /// so a known 2FA-off state has nothing to poll for. Unknown states
  /// (not registered yet, not-ready, unverified) keep polling — the
  /// poll itself already stands down for those — and a push tap
  /// always checks directly, whatever this says. The 2-minute
  /// re-register below still runs, so 2FA switched on elsewhere is
  /// picked up and polling resumes.
  bool get _approvalPollingWanted {
    final state = _state;
    if (state == null || state.notReady || state.unverified) return true;
    return state.twoFactorEnabled;
  }

  /// An approval request tapped before this phone could answer it
  /// (still registering, or itself unverified). Kept here, not only in
  /// PushService, so a deep-link tap is not lost when the first poll
  /// has to return early.
  String? _pendingApprovalId;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    unawaited(_register());
    _approvalTimer = Timer.periodic(const Duration(seconds: 15), (_) {
      if (!_foregrounded) return;
      if (_approvalPollingWanted) unawaited(_pollApprovals());
      // Revocation, a scheduled deletion and newly-enabled 2FA used to be
      // invisible until relaunch: "ending a session signs that device out
      // at once" was false for an open app. Re-register every ~2 minutes
      // while trusted (the challenge poll owns the unverified state).
      _approvalTicks += 1;
      if (_approvalTicks % 8 == 0 &&
          _state != null &&
          !_state!.needsVerification) {
        unawaited(_register());
      }
      // Waiting on approval but the server handed out no challenge
      // (rate-limited mint, trusted device appeared since): ask again
      // once a minute instead of stranding the member on a numberless
      // screen. The email channel is left alone — re-registering
      // would flip the UI back to approval mid-code.
      if (_approvalTicks % 4 == 0 &&
          _state?.needsVerification == true &&
          _channel == 'approval' &&
          _matchNumber == null &&
          !_denied &&
          !_busy) {
        unawaited(_register());
      }
    });
    // A push tap (app closed, backgrounded or open) names the challenge;
    // poll at once instead of waiting for the 15s heartbeat, and claim a
    // cold-start tap that landed before this gate existed.
    _approvalPushSubscription =
        PushService.approvalRequests.listen(_onApprovalPush);
    _deepLinkSubscription = DeepLinkService.instance.links.listen((link) {
      final challengeId = securityApprovalChallengeIdFromLink(link);
      if (challengeId != null) _onApprovalPush(challengeId);
    });
    final pending = PushService.pendingApprovalChallengeId ??
        DeepLinkService.instance.takePendingApprovalChallengeId();
    if (pending != null) {
      // After the first register decides whether this phone is trusted.
      WidgetsBinding.instance
          .addPostFrameCallback((_) => _onApprovalPush(pending));
    }
  }

  void _onApprovalPush(String challengeId) {
    _dismissed.remove(challengeId);
    _pendingApprovalId = challengeId;
    unawaited(_pollApprovals(preferredId: challengeId));
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _foregrounded = state == AppLifecycleState.resumed;
    if (!_foregrounded) return;
    // Back in front: a session revoked while away signs out now, not at
    // the next cold start. Throttled so quick app-switching stays cheap.
    final last = _lastRegisterAt;
    if (last == null ||
        DateTime.now().difference(last) > const Duration(seconds: 30)) {
      unawaited(_register());
    }
    if (_approvalPollingWanted || _pendingApprovalId != null) {
      unawaited(_pollApprovals(preferredId: _pendingApprovalId));
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _pollTimer?.cancel();
    _approvalTimer?.cancel();
    _approvalExpiryTimer?.cancel();
    _approvalPushSubscription?.cancel();
    _deepLinkSubscription?.cancel();
    _resendTicker?.cancel();
    _recoveryController.dispose();
    super.dispose();
  }

  /// Concurrent registers share one request. [fresh] is for the
  /// moments the server state just changed under us (code verified,
  /// challenge approved/expired, deletion cancelled): joining a
  /// register that started before the change could read the old
  /// state back, so those queue one follow-up instead — still
  /// coalesced among themselves.
  Future<void> _register({bool fresh = false}) {
    final inFlight = _registerInFlight;
    if (inFlight == null) {
      final future = _registerOnce();
      _registerInFlight = future;
      return future.whenComplete(() {
        if (identical(_registerInFlight, future)) _registerInFlight = null;
      });
    }
    if (!fresh) return inFlight;
    return _registerQueued ??= inFlight.then((_) {
      _registerQueued = null;
      return _register();
    });
  }

  Future<void> _registerOnce() async {
    _lastRegisterAt = DateTime.now();
    final generation = ++_registerGeneration;
    if (mounted) setState(() => _registering = true);
    try {
      final state = await _api.register();
      if (!mounted || generation != _registerGeneration) return;
      if (state.revoked) {
        await widget.onSignOut();
        return;
      }
      setState(() {
        _state = state;
        // A re-register while the member is mid-email-code must not
        // flip the channel back to approval under their fingers.
        if (_emailChallengeId == null) {
          _channel = state.verificationChannel;
          _matchNumber = state.matchNumber;
        }
        if (!state.needsVerification) _denied = false;
      });
      if (state.needsVerification &&
          _channel == 'approval' &&
          state.challengeId != null) {
        _startChallengePoll(state.challengeId!);
      }
      // No trusted device anywhere (app reinstalled, nothing signed in
      // elsewhere): the email code is the channel, sent once automatically.
      // The server rate limits it, so a remount cannot spam the inbox.
      if (state.needsVerification &&
          !state.trustedDeviceAvailable &&
          state.emailAvailable &&
          !_autoEmailSent) {
        _autoEmailSent = true;
        unawaited(_sendEmailCode());
      }
      final pendingId =
          _pendingApprovalId ?? PushService.pendingApprovalChallengeId;
      if (_approvalPollingWanted || pendingId != null) {
        unawaited(_pollApprovals(preferredId: pendingId));
      }
    } on AccountSecurityApiException catch (error) {
      if (!mounted || generation != _registerGeneration) return;
      if (error.code == 'account_deleted') {
        await widget.onSignOut();
        return;
      }
      // register() itself converts transient failures; anything still
      // throwing here is unexpected, so fail closed with a retry door
      // rather than opening the app on an unknown security state.
      setState(() => _state = SecurityGateState(
            twoFactorEnabled: false,
            trusted: false,
            needsVerification: false,
            unverified: true,
            unverifiedMessage: error.message,
          ));
    } finally {
      if (mounted && generation == _registerGeneration) {
        setState(() => _registering = false);
      }
    }
  }

  void _startChallengePoll(String challengeId) {
    _pollTimer?.cancel();
    _pollTimer = Timer.periodic(const Duration(seconds: 3), (_) async {
      try {
        final status = await _api.pollChallenge(challengeId);
        if (!mounted) return;
        if (status == 'approved') {
          _pollTimer?.cancel();
          // Keep registering until the gate actually clears: one register
          // right after approval could still read the pre-approval state
          // and leave the confirmation screen standing.
          for (var attempt = 0; attempt < 5; attempt++) {
            await _register(fresh: true);
            if (!mounted || _state?.needsVerification != true) break;
            await Future<void>.delayed(const Duration(seconds: 2));
          }
          // Still locked after five reads: resume polling the same
          // challenge instead of stranding the member on the number
          // screen with no live door but a code.
          if (mounted && _state?.needsVerification == true) {
            _startChallengePoll(challengeId);
          }
        } else if (status == 'denied') {
          _pollTimer?.cancel();
          setState(() => _denied = true);
        } else if (status == 'expired' || status == 'consumed') {
          _pollTimer?.cancel();
          await _register(fresh: true);
        }
      } catch (_) {
        // Transient: keep waiting for the trusted device.
      }
    });
  }

  /// Overlapping polls share one request; a tapped challenge
  /// ([preferredId]) that lands mid-poll queues one follow-up so it
  /// is checked against a fresh list, never dropped.
  Future<void> _pollApprovals({String? preferredId}) {
    final inFlight = _pollInFlight;
    if (inFlight == null) {
      final future = _pollApprovalsOnce(preferredId: preferredId);
      _pollInFlight = future;
      return future.whenComplete(() {
        if (identical(_pollInFlight, future)) _pollInFlight = null;
      });
    }
    if (preferredId == null) return inFlight;
    return _pollQueued ??= inFlight.then((_) {
      _pollQueued = null;
      return _pollApprovals(
          preferredId: _pendingApprovalId ?? preferredId);
    });
  }

  Future<void> _pollApprovalsOnce({String? preferredId}) async {
    final state = _state;
    if (state == null ||
        state.needsVerification ||
        state.notReady ||
        state.unverified) {
      // This phone cannot approve (it may be the one asking). Keep the
      // pending id: after verification the next poll can still answer it.
      if (preferredId != null) _pendingApprovalId = preferredId;
      return;
    }
    final generation = ++_pollGeneration;
    try {
      final approvals = await _api.pendingApprovals();
      if (!mounted || generation != _pollGeneration) return;
      final live = approvals
          .where((item) =>
              item.expiresAt == null || item.expiresAt!.isAfter(DateTime.now()))
          .toList();
      PendingApprovalInfo? next;
      if (preferredId != null) {
        next = live.where((item) => item.id == preferredId).firstOrNull;
        PushService.clearPendingApproval(preferredId);
        if (_pendingApprovalId == preferredId) _pendingApprovalId = null;
        if (next == null) {
          // The tapped request is gone: say so instead of opening home
          // as if nothing happened.
          setState(() => _approvalExpiredNotice = true);
          return;
        }
      } else {
        next = live
            .where((item) => !_dismissed.contains(item.id))
            .firstOrNull;
      }
      if (next?.id != _approval?.id) {
        setState(() {
          _approval = next;
          if (next != null) _approvalExpiredNotice = false;
        });
        _armApprovalExpiry(next);
      }
    } catch (_) {
      // Nothing to approve from this device right now.
    }
  }

  /// Clears the overlay the moment the challenge expires server-side.
  void _armApprovalExpiry(PendingApprovalInfo? approval) {
    _approvalExpiryTimer?.cancel();
    final expiresAt = approval?.expiresAt;
    if (approval == null || expiresAt == null) return;
    final wait = expiresAt.difference(DateTime.now());
    _approvalExpiryTimer = Timer(wait.isNegative ? Duration.zero : wait, () {
      if (!mounted || _approval?.id != approval.id) return;
      setState(() {
        _approval = null;
        _approvalExpiredNotice = true;
      });
    });
  }

  /// Swaps the six boxes for a plain field: a recovery code is longer than
  /// six digits, and without this the boxed screen would have no way to take
  /// one, which is a lockout when the authenticator is gone.
  void _toggleRecovery() {
    setState(() {
      _recovery = !_recovery;
      _code = '';
      _error = null;
      _recoveryController.clear();
    });
    _codeBoxesKey.currentState?.clear();
  }

  Future<void> _submitCode() async {
    if (_busy) return;
    final code = _code.trim().toUpperCase();
    if (code.length < 6) {
      setState(() => _error = 'اكتب الكود كامل الأول (6 خانات على الأقل).');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      if (_emailChallengeId != null && RegExp(r'^\d{6}$').hasMatch(code)) {
        await _api.verifyCode('email', code, challengeId: _emailChallengeId);
      } else {
        await _api.verifyCode('totp', code);
      }
      _pollTimer?.cancel();
      await _register(fresh: true);
    } on AccountSecurityApiException catch (error) {
      if (mounted) setState(() => _error = error.message);
    } catch (_) {
      if (mounted) {
        setState(() => _error = 'حصلت مشكلة غير متوقعة. حاول مرة أخرى.');
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _sendEmailCode() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final challengeId = await _api.requestEmailCode();
      if (!mounted) return;
      _pollTimer?.cancel();
      setState(() {
        _channel = 'email';
        _matchNumber = null;
        _emailChallengeId = challengeId;
        _resendAt = DateTime.now().add(const Duration(seconds: 60));
        _resendTicker?.cancel();
        _resendTicker = Timer.periodic(const Duration(seconds: 1), (timer) {
          if (!mounted) {
            timer.cancel();
            return;
          }
          if (!DateTime.now().isBefore(_resendAt!)) timer.cancel();
          setState(() {});
        });
        _notice = 'اتبعت كود من 6 أرقام لبريدك. اكتبه هنا خلال 10 دقائق.';
      });
    } on AccountSecurityApiException catch (error) {
      if (mounted) setState(() => _error = error.message);
    } catch (_) {
      if (mounted) {
        setState(() => _error = 'حصلت مشكلة غير متوقعة. حاول مرة أخرى.');
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _switchToApproval() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final next = await _api.requestApproval();
      if (!mounted) return;
      setState(() {
        _channel = 'approval';
        _emailChallengeId = null;
        _matchNumber = next.matchNumber;
        _notice = null;
        _denied = false;
      });
      if (next.challengeId.isNotEmpty) _startChallengePoll(next.challengeId);
    } on AccountSecurityApiException catch (error) {
      if (mounted) setState(() => _error = error.message);
    } catch (_) {
      if (mounted) {
        setState(() => _error = 'حصلت مشكلة غير متوقعة. حاول مرة أخرى.');
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _resolveApproval({int? selected, bool deny = false}) async {
    final approval = _approval;
    if (approval == null || _busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await _api.resolveApproval(approval.id,
          selectedNumber: selected, deny: deny);
      _dismissed.add(approval.id);
      PushService.clearPendingApproval(approval.id);
      _approvalExpiryTimer?.cancel();
      if (mounted) setState(() => _approval = null);
    } on AccountSecurityApiException catch (error) {
      if (mounted) setState(() => _error = error.message);
      unawaited(_pollApprovals());
    } catch (_) {
      if (mounted) {
        setState(() => _error = 'حصلت مشكلة غير متوقعة. حاول مرة أخرى.');
      }
      unawaited(_pollApprovals());
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _cancelDeletion() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await _api.deletionCancel();
      await _register(fresh: true);
    } on AccountSecurityApiException catch (error) {
      if (mounted) setState(() => _error = error.message);
    } catch (_) {
      if (mounted) {
        setState(() => _error = 'حصلت مشكلة غير متوقعة. حاول مرة أخرى.');
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = _state;
    if (state != null && state.unverified) {
      return _UnverifiedScreen(
        message: state.unverifiedMessage,
        busy: _registering,
        onRetry: () => unawaited(_register()),
        onSignOut: widget.onSignOut,
      );
    }
    if (state != null && state.needsVerification) {
      return _ChallengeScreen(
        state: state,
        denied: _denied,
        busy: _busy,
        error: _error,
        notice: _notice,
        code: _code,
        onCodeChanged: (value) => setState(() => _code = value),
        onCodeCompleted: (value) {
          setState(() => _code = value);
          unawaited(_submitCode());
        },
        recovery: _recovery,
        recoveryController: _recoveryController,
        codeBoxesKey: _codeBoxesKey,
        onToggleRecovery: _toggleRecovery,
        resendIn: _resendAt?.difference(DateTime.now()),
        onSubmit: _submitCode,
        onEmailCode: state.emailAvailable ? _sendEmailCode : null,
        channel: _channel,
        matchNumber: _matchNumber,
        trustedDeviceAvailable: state.trustedDeviceAvailable,
        onApprovalChannel:
            state.trustedDeviceAvailable ? _switchToApproval : null,
        onSignOut: widget.onSignOut,
      );
    }
    return Stack(
      children: [
        widget.child,
        if (state?.deletionDeleteAfter != null)
          PositionedDirectional(
            start: QsSpace.md,
            end: QsSpace.md,
            // Above the floating bottom bar, not covering it for the
            // whole 7-day grace period.
            bottom: 96,
            child: _DeletionBanner(
              deleteAfter: state!.deletionDeleteAfter!,
              busy: _busy,
              onCancel: _cancelDeletion,
            ),
          ),
        if (_approvalExpiredNotice && _approval == null)
          PositionedDirectional(
            start: QsSpace.md,
            end: QsSpace.md,
            bottom: state?.deletionDeleteAfter != null ? 210 : 96,
            child: _ApprovalExpiredBanner(
              onDismiss: () =>
                  setState(() => _approvalExpiredNotice = false),
            ),
          ),
        if (_approval != null)
          Positioned.fill(
            child: _ApprovalOverlay(
              approval: _approval!,
              busy: _busy,
              error: _error,
              onPick: (number) => _resolveApproval(selected: number),
              onDeny: () => _resolveApproval(deny: true),
              onDismiss: () => setState(() {
                _dismissed.add(_approval!.id);
                PushService.clearPendingApproval(_approval!.id);
                _approvalExpiryTimer?.cancel();
                _approval = null;
              }),
            ),
          ),
      ],
    );
  }
}

/// Fail-closed door: the security check could not run and this
/// installation has not proved itself before, so the app waits here
/// with the real cause and a retry instead of opening unverified.
class _UnverifiedScreen extends StatelessWidget {
  const _UnverifiedScreen({
    required this.message,
    required this.busy,
    required this.onRetry,
    required this.onSignOut,
  });

  final String? message;
  final bool busy;
  final VoidCallback onRetry;
  final Future<void> Function() onSignOut;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    return Scaffold(
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(QsSpace.md),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const SizedBox(height: QsSpace.lg),
              QsIconTile(
                  icon: Icons.phonelink_lock_outlined, tone: t.accent, size: 52),
              const SizedBox(height: QsSpace.md),
              Text('تعذر التأكد من أمان الجهاز', style: QsType.title(t)),
              const SizedBox(height: QsSpace.xs),
              Text(
                'قبل ما نفتح حسابك لازم نتأكد إن الجهاز ده موثوق، '
                'والتأكد ده ما كملش دلوقتي.',
                style: QsType.small(t).copyWith(height: 1.6),
              ),
              if (message != null && message!.isNotEmpty) ...[
                const SizedBox(height: QsSpace.sm),
                QsAccountBanner(
                    text: message!,
                    color: t.brick,
                    icon: Icons.error_outline_rounded),
              ],
              const SizedBox(height: QsSpace.md),
              QsPrimaryButton(
                label: 'حاول مرة أخرى',
                icon: Icons.refresh_rounded,
                busy: busy,
                onPressed: busy ? null : onRetry,
              ),
              const SizedBox(height: QsSpace.sm),
              TextButton(
                onPressed: () => unawaited(onSignOut()),
                child: const Text('تسجيل الخروج'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ChallengeScreen extends StatelessWidget {
  const _ChallengeScreen({
    required this.state,
    required this.denied,
    required this.busy,
    required this.error,
    required this.notice,
    required this.code,
    required this.onCodeChanged,
    required this.onCodeCompleted,
    required this.recovery,
    required this.recoveryController,
    required this.codeBoxesKey,
    required this.onToggleRecovery,
    this.resendIn,
    required this.onSubmit,
    required this.onEmailCode,
    required this.onSignOut,
    required this.channel,
    required this.matchNumber,
    required this.trustedDeviceAvailable,
    required this.onApprovalChannel,
  });

  final SecurityGateState state;
  final bool denied;
  final bool busy;
  final String? error;
  final String? notice;
  final String code;
  final ValueChanged<String> onCodeChanged;
  final ValueChanged<String> onCodeCompleted;

  /// True when the screen is taking a recovery code in a plain field instead
  /// of six digits in six boxes.
  final bool recovery;
  final TextEditingController recoveryController;
  final GlobalKey<QsCodeBoxesState> codeBoxesKey;
  final VoidCallback onToggleRecovery;

  /// Time left before the email code can be asked for again, when one was
  /// just sent. Null hides the countdown.
  final Duration? resendIn;
  final VoidCallback onSubmit;
  final VoidCallback? onEmailCode;
  final Future<void> Function() onSignOut;

  /// The one live channel: 'approval' or 'email'.
  final String channel;
  final int? matchNumber;
  final bool trustedDeviceAvailable;
  final VoidCallback? onApprovalChannel;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    return Scaffold(
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(QsSpace.md),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const SizedBox(height: QsSpace.lg),
              QsIconTile(
                  icon: Icons.phonelink_lock_outlined, tone: t.accent, size: 52),
              const SizedBox(height: QsSpace.md),
              Text('تأكيد إضافي للحساب', style: QsType.title(t)),
              const SizedBox(height: QsSpace.xs),
              Text(
                'حسابك محمي بالتحقق بخطوتين، والجهاز ده لسه مش موثوق. '
                'وافق من جهازك الموثوق أو اكتب كود.',
                style: QsType.small(t).copyWith(height: 1.6),
              ),
              const SizedBox(height: QsSpace.md),
              if (channel == 'approval' && matchNumber != null && !denied)
                QsCard(
                  padding: const EdgeInsets.all(QsSpace.md),
                  child: Column(
                    children: [
                      Text(
                        'افتح Quiz Space على جهازك الموثوق (الموقع أو تطبيق تاني) واختار الرقم ده:',
                        textAlign: TextAlign.center,
                        style: QsType.small(t).copyWith(height: 1.6),
                      ),
                      const SizedBox(height: QsSpace.sm),
                      Directionality(
                        textDirection: TextDirection.ltr,
                        child: Text(
                          '$matchNumber',
                          style: QsType.hero(t).copyWith(
                            fontSize: 56,
                            color: t.accent,
                            letterSpacing: 6,
                          ),
                        ),
                      ),
                      const SizedBox(height: QsSpace.sm),
                      Text(
                        state.trustedRecent
                            ? 'جهازك الموثوق كان نشط من شوية، الطلب هيوصله دلوقتي.'
                            : 'لو جهازك الموثوق مش متصل بالإنترنت، استخدم كود البريد أو تطبيق المصادقة تحت.',
                        textAlign: TextAlign.center,
                        style: QsType.micro(t).copyWith(height: 1.6),
                      ),
                    ],
                  ),
                ),
              if (denied)
                QsAccountBanner(
                  text:
                      'اترفض طلب الدخول من جهازك الموثوق. لو ده أنت، جرّب الكود تحت.',
                  color: t.brick,
                  icon: Icons.block_outlined,
                ),
              const SizedBox(height: QsSpace.md),
              // Six boxes, one digit each: the caret moves on by itself, a
              // pasted code lands whole, and the last digit submits.
              if (recovery)
                TextField(
                  controller: recoveryController,
                  enabled: !busy,
                  autofocus: true,
                  textCapitalization: TextCapitalization.characters,
                  textAlign: TextAlign.center,
                  textDirection: TextDirection.ltr,
                  textInputAction: TextInputAction.done,
                  maxLength: 14,
                  onChanged: onCodeChanged,
                  onSubmitted: (_) => onSubmit(),
                  style: QsType.cardTitle(t)
                      .copyWith(fontSize: 20, letterSpacing: 2),
                  decoration: InputDecoration(
                    counterText: '',
                    hintText: 'XXXX-XXXX',
                    contentPadding: const EdgeInsets.symmetric(
                        horizontal: QsSpace.sm, vertical: QsSpace.md),
                    filled: true,
                    fillColor: t.paperDeep,
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(QsRadius.tile),
                      borderSide: BorderSide(color: t.lineStrong),
                    ),
                    enabledBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(QsRadius.tile),
                      borderSide: BorderSide(color: t.lineStrong),
                    ),
                  ),
                )
              else
                QsCodeBoxes(
                  key: codeBoxesKey,
                  enabled: !busy,
                  onChanged: onCodeChanged,
                  onCompleted: onCodeCompleted,
                ),
              const SizedBox(height: QsSpace.xs),
              Text(
                recovery
                    ? 'كود الاسترداد اللي حفظته وقت التفعيل'
                    : channel == 'email'
                        // While an email challenge is live, a 6-digit code
                        // is submitted as the email code; promising the
                        // authenticator here burned email attempts.
                        ? 'اكتب كود البريد اللي وصلك (6 أرقام)'
                        : 'كود تطبيق المصادقة، أو كود استرداد',
                textAlign: TextAlign.center,
                style: QsType.micro(t).copyWith(height: 1.5),
              ),
              TextButton(
                onPressed: busy ? null : onToggleRecovery,
                child: Text(
                  recovery ? 'رجوع لخانات الكود' : 'عندك كود استرداد أطول؟',
                  style: QsType.micro(t).copyWith(
                      fontWeight: FontWeight.w800, height: 1.4),
                ),
              ),
              if (notice != null) ...[
                const SizedBox(height: QsSpace.sm),
                QsAccountBanner(
                    text: notice!,
                    color: t.success,
                    icon: Icons.mark_email_read_outlined),
              ],
              if (error != null) ...[
                const SizedBox(height: QsSpace.sm),
                QsAccountBanner(
                    text: error!,
                    color: t.brick,
                    icon: Icons.error_outline_rounded),
              ],
              const SizedBox(height: QsSpace.md),
              QsPrimaryButton(
                label: 'تأكيد والدخول',
                icon: Icons.lock_outline_rounded,
                busy: busy,
                onPressed: busy ? null : onSubmit,
              ),
              if (!trustedDeviceAvailable) ...[
                const SizedBox(height: QsSpace.sm),
                QsAccountBanner(
                  text:
                      'مفيش جهاز موثوق مسجل في حتة تانية، فالتحقق هيبقى بكود يوصلك على البريد.',
                  color: t.accent,
                  icon: Icons.alternate_email_rounded,
                ),
              ],
              if (channel == 'email' && onApprovalChannel != null) ...[
                const SizedBox(height: QsSpace.sm),
                QsGhostButton(
                  label: 'بدل كده: الموافقة من جهازي الموثوق',
                  icon: Icons.phonelink_lock_outlined,
                  onPressed: busy ? null : onApprovalChannel,
                ),
              ],
              if (onEmailCode != null) ...[
                const SizedBox(height: QsSpace.sm),
                QsGhostButton(
                  label: resendIn == null || resendIn! <= Duration.zero
                      ? (channel == 'email'
                          ? 'ابعت كود جديد على البريد'
                          : 'ابعتلي كود على البريد بدل الموافقة')
                      : 'إعادة الإرسال بعد ${_mmss(resendIn!)}',
                  icon: Icons.alternate_email_rounded,
                  onPressed: busy || (resendIn != null && resendIn! > Duration.zero)
                      ? null
                      : onEmailCode,
                ),
              ],
              const SizedBox(height: QsSpace.sm),
              TextButton(
                onPressed: () => unawaited(onSignOut()),
                child: const Text('تسجيل الخروج'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// m:ss for the resend countdown.
String _mmss(Duration d) {
  final seconds = d.inSeconds < 0 ? 0 : d.inSeconds;
  return '${seconds ~/ 60}:${(seconds % 60).toString().padLeft(2, '0')}';
}

class _ApprovalOverlay extends StatelessWidget {
  const _ApprovalOverlay({
    required this.approval,
    required this.busy,
    required this.error,
    required this.onPick,
    required this.onDeny,
    required this.onDismiss,
  });

  final PendingApprovalInfo approval;
  final bool busy;
  final String? error;
  final ValueChanged<int> onPick;
  final VoidCallback onDeny;
  final VoidCallback onDismiss;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    return Material(
      color: t.ink.withValues(alpha: 0.55),
      child: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(QsSpace.md),
            child: QsCard(
              padding: const EdgeInsets.all(QsSpace.md),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Row(
                    children: [
                      QsIconTile(
                          icon: Icons.phonelink_lock_outlined,
                          tone: t.accent,
                          size: 40),
                      const SizedBox(width: QsSpace.sm),
                      Expanded(
                        child: Text('محاولة تسجيل دخول جديدة',
                            style: QsType.cardTitle(t)),
                      ),
                      IconButton(
                        tooltip: 'إغلاق',
                        onPressed: onDismiss,
                        icon: const Icon(Icons.close_rounded),
                      ),
                    ],
                  ),
                  const SizedBox(height: QsSpace.sm),
                  Text(
                    'جهاز «${approval.deviceName}» بيحاول يدخل حسابك'
                    '${approval.ipAddress != null && approval.ipAddress!.isNotEmpty ? ' من ${approval.ipAddress}' : ''}. '
                    'اختار الرقم اللي ظاهر على شاشته عشان توافق.',
                    style: QsType.small(t).copyWith(height: 1.6),
                  ),
                  const SizedBox(height: QsSpace.md),
                  Directionality(
                    textDirection: TextDirection.ltr,
                    child: Row(
                      children: [
                        for (final option in approval.options) ...[
                          Expanded(
                            child: QsGhostButton(
                              label: '$option',
                              onPressed: busy ? null : () => onPick(option),
                            ),
                          ),
                          if (option != approval.options.last)
                            const SizedBox(width: QsSpace.sm),
                        ],
                      ],
                    ),
                  ),
                  if (error != null) ...[
                    const SizedBox(height: QsSpace.sm),
                    QsAccountBanner(
                        text: error!,
                        color: t.brick,
                        icon: Icons.error_outline_rounded),
                  ],
                  const SizedBox(height: QsSpace.md),
                  QsGhostButton(
                    label: 'مش أنا — ارفض الدخول',
                    icon: Icons.block_outlined,
                    onPressed: busy ? null : onDeny,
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

class _DeletionBanner extends StatelessWidget {
  const _DeletionBanner({
    required this.deleteAfter,
    required this.busy,
    required this.onCancel,
  });

  final DateTime deleteAfter;
  final bool busy;
  final VoidCallback onCancel;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    final date =
        '${deleteAfter.day}/${deleteAfter.month}/${deleteAfter.year}';
    return QsCard(
      padding: const EdgeInsets.all(QsSpace.md),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text('حسابك مجدول للحذف يوم $date',
              style: QsType.cardTitle(t).copyWith(fontSize: 15.5)),
          const SizedBox(height: 4),
          Text(
            'لو غيّرت رأيك، ألغي الحذف دلوقتي وحسابك يفضل زي ما هو.',
            style: QsType.small(t).copyWith(height: 1.6),
          ),
          const SizedBox(height: QsSpace.sm),
          QsPrimaryButton(
            label: 'إلغاء حذف الحساب',
            busy: busy,
            onPressed: busy ? null : onCancel,
          ),
        ],
      ),
    );
  }
}


class _ApprovalExpiredBanner extends StatelessWidget {
  const _ApprovalExpiredBanner({required this.onDismiss});

  final VoidCallback onDismiss;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    return QsCard(
      padding: const EdgeInsets.all(QsSpace.md),
      child: Row(
        children: [
          QsIconTile(
              icon: Icons.timer_off_outlined, tone: t.brick, size: 40),
          const SizedBox(width: QsSpace.sm),
          Expanded(
            child: Text(
              'طلب تسجيل الدخول ده انتهى أو اتحسم من جهاز تاني. '
              'لو لسه عايز تدخل، ابدأ تسجيل الدخول من الجهاز التاني من جديد.',
              style: QsType.small(t).copyWith(height: 1.6),
            ),
          ),
          IconButton(
            tooltip: 'إغلاق',
            onPressed: onDismiss,
            icon: const Icon(Icons.close_rounded),
          ),
        ],
      ),
    );
  }
}
