import 'dart:async';
import 'dart:io';

import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../data/quizspace_repository.dart';
import 'account_security_api.dart';
import 'background_sync.dart';
import 'deep_link_service.dart';

/// The channel the server already names: dispatch-notification-push sends
/// `android.notification.channel_id = "quizspace_default"`. The app creates that
/// same channel itself (MainActivity does it on request), because a channel id
/// the phone does not have falls back to the SDK's own low-importance channel,
/// which arrives silently.
const String pushChannelId = 'quizspace_default';

/// The channel login-approval pushes name, so a member who muted general
/// notices can still hear a sign-in request (and vice versa). Created by
/// the app on sign-in through the same native door as [pushChannelId];
/// until it exists, FCM falls back to the manifest's default channel.
const String securityPushChannelId = 'quizspace_security';

/// The first of [keys] whose value is present and non-blank, trimmed.
/// A plain `??` chain stops at an empty string: a payload carrying
/// `uid: ''` beside `user_id: <other>` was judged ownerless and drawn
/// under the wrong account, and `link: ''` hid a usable `url`.
String pushDataFirstNonEmpty(Map<String, dynamic> data, List<String> keys) {
  for (final key in keys) {
    // Scalars only: a map/list/bool value stringified into a bogus
    // uid ("true", "{...}") that judged the push another account's,
    // or a bogus link the router then chased.
    final raw = data[key];
    final value = switch (raw) {
      final String s => s.trim(),
      final num n when n.isFinite => n.toString(),
      _ => '',
    };
    if (value.isNotEmpty) return value;
  }
  return '';
}

/// The link a push payload points at, whichever key carries it.
String pushLinkFromData(Map<String, dynamic> data) =>
    pushDataFirstNonEmpty(data, const ['link', 'url']);

/// The challenge id an approval push carries, or null for any other push.
/// Reads the explicit data fields first, then the deep link, so a payload
/// shape change on one side does not silently drop the routing.
String? approvalChallengeIdFromPushData(Map<String, dynamic> data) {
  final type = pushDataFirstNonEmpty(data, const ['type', 'category']);
  final challengeId = pushDataFirstNonEmpty(data, const ['challenge_id']);
  if (type == 'security_approval' &&
      RegExp(r'^[A-Za-z0-9_-]{1,64}$').hasMatch(challengeId)) {
    return challengeId;
  }
  return securityApprovalChallengeIdFromLink(pushLinkFromData(data));
}

/// When the payload says it expires, or null when it does not say.
/// Accepts an ISO timestamp and a bare epoch (seconds or milliseconds):
/// FCM data values are strings either way, and an epoch expiry used to
/// parse as "no expiry", so a dead approval push drew as if live.
DateTime? pushExpiryFromData(Map<String, dynamic> data) {
  final raw = pushDataFirstNonEmpty(data, const ['expires_at']);
  if (raw.isEmpty) return null;
  if (RegExp(r'^\d{9,}$').hasMatch(raw)) {
    // Seconds (<=11 digits), milliseconds (12-13), then
    // microseconds/nanoseconds truncated to milliseconds. A
    // 16-digit microsecond expiry used to read as milliseconds in
    // the year 55000, so a dead approval push never expired
    // locally; a >19-digit value overflowed int parsing into
    // "no expiry" the same way.
    final millis = raw.length <= 11
        ? int.parse(raw) * 1000
        : int.parse(raw.length <= 13 ? raw : raw.substring(0, 13));
    return DateTime.fromMillisecondsSinceEpoch(millis, isUtc: true);
  }
  if (RegExp(r'^\d{9,11}\.\d+$').hasMatch(raw)) {
    final seconds = double.tryParse(raw);
    if (seconds == null || !seconds.isFinite) return null;
    return DateTime.fromMillisecondsSinceEpoch((seconds * 1000).round(),
        isUtc: true);
  }
  return DateTime.tryParse(raw);
}

/// True when the payload's own expiry has passed. The server is still the
/// authority (the gate re-fetches pending approvals); this only stops a
/// stale tray tap from flashing an overlay that is already dead.
bool pushDataExpired(Map<String, dynamic> data, {DateTime? now}) {
  final expiresAt = pushExpiryFromData(data);
  if (expiresAt == null) return false;
  return !expiresAt.isAfter(now ?? DateTime.now());
}

/// Whether a foreground push earns a tray copy. A data-only sync push
/// (no notification block, no title/body of its own) and an expired push
/// used to draw an empty «Quiz Space» shell whose tap led nowhere; only
/// a real notice — or an approval request, whose tray copy is the record
/// if the overlay is dismissed — is drawn.
bool shouldDrawForegroundPush({
  required bool expired,
  required bool hasNotificationBlock,
  required String title,
  required String body,
  required bool isApproval,
}) {
  if (expired) return false;
  if (isApproval || hasNotificationBlock) return true;
  return title.trim().isNotEmpty || body.trim().isNotEmpty;
}

/// The stable tray tag a foreground-drawn push carries, so reading or
/// dismissing the matching inbox row can cancel its tray copy by the
/// same name. Approval pushes keep their existing tag; a general push
/// uses the notification id the payload names (the inbox row's id),
/// falling back to the FCM message id.
String? pushTrayTag(
  Map<String, dynamic> data, {
  String? messageId,
  String? approvalId,
}) {
  if (approvalId != null) return 'security-approval-$approvalId';
  final id = pushDataFirstNonEmpty(data, const ['notification_id', 'id']);
  if (id.isNotEmpty) return 'quizspace-notification-$id';
  final message = (messageId ?? '').trim();
  if (message.isNotEmpty) return 'quizspace-push-$message';
  return null;
}

/// The channel a foreground-drawn push lands on. An approval push
/// always uses the security channel: trusting the payload's channel
/// let a server payload naming the general channel bury a sign-in
/// request under the member's muted general notices.
String pushForegroundChannelId({
  required String? approvalId,
  required String? payloadChannelId,
}) {
  if (approvalId != null) return securityPushChannelId;
  final channel = (payloadChannelId ?? '').trim();
  return channel.isNotEmpty ? channel : pushChannelId;
}

/// True when the payload names an account that is not the signed-in one.
/// A push for the previous account can still land after a direct switch
/// (it was already in flight); drawing or routing it would leak that
/// account's notice into the new account's session. Payloads that name
/// no account are not judged here.
bool pushPayloadForOtherAccount(Map<String, dynamic> data, String? currentUid) {
  final owner =
      pushDataFirstNonEmpty(data, const ['uid', 'user_id', 'owner_uid']);
  if (owner.isEmpty) return false;
  return owner != (currentUid ?? '').trim();
}

/// A register retry for a token FCM has since replaced must not run:
/// it would re-bind the stale token on the server over the refreshed
/// one that already registered.
bool isSupersededRegisterRetry({
  required String? retryToken,
  required String? currentToken,
}) =>
    retryToken != null && currentToken != null && retryToken != currentToken;

/// The native side of the notification surface: creating the channel and drawing
/// a notification for a push that arrived while the app was open.
const MethodChannel _notifications = MethodChannel('io.quizspace.mobile/notifications');

/// Data-only pushes, in the isolate the platform starts for them.
///
/// A push that carries a `notification` block is drawn by the system itself
/// when the app is not in front, which is the shape this app's server sends
/// (title, body and the channel id above), so nothing has to run for it. This
/// handler exists for the other shape: a push with only `data` has no
/// notification block, and the system draws nothing for it at all.
///
/// It cannot draw one either: it runs in its own isolate with no activity
/// behind it, so the activity's notification channel is not reachable from
/// here, and the app carries no local-notification plugin. Login-approval
/// pushes therefore always carry a notification block (title, body, the
/// security channel, high priority, TTL bounded by the challenge), which
/// the system draws itself with the app backgrounded or killed; the tap
/// returns through onMessageOpenedApp / getInitialMessage with the
/// challenge id in data. This handler only records data-only arrivals.
@pragma('vm:entry-point')
Future<void> quizSpaceBackgroundPush(RemoteMessage message) async {
  if (kDebugMode) {
    debugPrint('push (background isolate): ${message.messageId} '
        'approval=${approvalChallengeIdFromPushData(message.data)}');
  }
  // Push-triggered sync: a notification means server state changed, so
  // flush the outbox and refresh read caches now instead of waiting for
  // the next periodic pass or app open. Best-effort; the durable queue
  // and periodic work remain the guarantee.
  try {
    await runBackgroundSyncPass();
  } catch (_) {}
}

/// Real device push. The token is registered with the account while someone is
/// signed in and removed when they sign out, so a signed-out phone stops
/// receiving that account's notifications.
///
/// A tap opens whatever screen the payload points at: if it carries a link the
/// app already understands, the link goes through the deep-link router, which
/// lands on the same screen a shared link would.
class PushService {
  PushService({required this.repository, AccountSecurityApi? securityApi})
      : _securityApi = securityApi ?? AccountSecurityApi.instance;

  final QuizSpaceRepository repository;
  final AccountSecurityApi _securityApi;

  /// Approval challenge ids as they arrive (foreground push, tray tap, or
  /// the initial message of a cold start). Static because the security
  /// gate that consumes them is built separately from this service; the
  /// last id is also kept in [pendingApprovalChallengeId] for a gate that
  /// subscribes after the tap already landed.
  static final StreamController<String> _approvalRequests =
      StreamController<String>.broadcast();
  static Stream<String> get approvalRequests => _approvalRequests.stream;
  static String? pendingApprovalChallengeId;

  static void noteApprovalRequest(String challengeId) {
    pendingApprovalChallengeId = challengeId;
    _approvalRequests.add(challengeId);
  }

  static void clearPendingApproval(String challengeId) {
    if (pendingApprovalChallengeId == challengeId) {
      pendingApprovalChallengeId = null;
    }
  }

  /// Fires when a push arrives while the app is open, so the shell can
  /// refresh its unread badge instead of waiting for the next resume.
  static final StreamController<void> _foregroundArrivals =
      StreamController<void>.broadcast();
  static Stream<void> get foregroundArrivals => _foregroundArrivals.stream;

  StreamSubscription<String>? _refreshSubscription;
  StreamSubscription<RemoteMessage>? _openedSubscription;
  StreamSubscription<RemoteMessage>? _messageSubscription;
  String? _token;
  bool _started = false;
  int _generation = 0;
  Timer? _bindRetryTimer;
  int _bindAttempts = 0;
  Timer? _registerRetryTimer;
  int _registerAttempts = 0;
  bool _registered = false;

  /// Whether the token is bound to the security device session.
  /// Tracked apart from [_registered]: once the bind retries ran
  /// out, ensureRegistered saw "registered" and never re-bound, so
  /// approval pushes stayed unreachable until relaunch even though
  /// general pushes worked.
  bool _securityBound = false;

  /// True when the last permission answer was an explicit denial, so a
  /// foreground push is not drawn into a tray the system will suppress.
  /// Re-checked on resume: the member may have allowed it in settings.
  bool _permissionDenied = false;

  /// Serialises start/ensureRegistered. A second start() during an
  /// in-flight first start (direct account switch) used to take the
  /// "already running" rebind path and bump the generation, which
  /// aborted the first start before it installed its listeners — the
  /// new account was left with no push listeners at all. Queued starts
  /// run one at a time; the second then rebinds a fully started
  /// service. stop() is deliberately not queued (sign-out must
  /// invalidate at once); it invalidates synchronously and captures
  /// the subscriptions it owns, and a queued start that runs after it
  /// re-checks who is signed in before starting anything.
  Future<void> _lifecycleQueue = Future<void>.value();

  Future<void> _enqueueLifecycle(Future<void> Function() task) {
    final run = _lifecycleQueue.then((_) => task());
    _lifecycleQueue = run.then((_) {}, onError: (_) {});
    return run;
  }

  /// The account the token is currently bound to. A direct account
  /// switch (no signed-out frame) used to leave the token bound to the
  /// previous account: their pushes kept arriving, the new account got
  /// none, until sign-out or relaunch.
  String? _boundUid;

  String? get _currentUid {
    try {
      return repository.currentUser?.uid;
    } catch (_) {
      return null;
    }
  }

  bool get isSupported => !kIsWeb && (Platform.isAndroid || Platform.isIOS);

  Future<void> start() => _enqueueLifecycle(_start);

  Future<void> _start() async {
    if (!isSupported) return;
    if (_started) {
      // Already running: only an account switch needs work — rebind
      // the same token to the new account and drop the previous
      // account's pending approval request.
      final uid = _currentUid;
      if (uid != null && uid != _boundUid) await _rebindTo(uid);
      return;
    }
    // A start queued before sign-out runs after stop(): with nobody
    // signed in there is no account to bind, so it must not resurrect
    // listeners or a token registration for the signed-out account.
    if (_currentUid == null) return;
    _started = true;
    _boundUid = _currentUid;
    final generation = ++_generation;
    bool stale() => !_started || generation != _generation;
    try {
      // Before anything can arrive: the channel the server names has to exist
      // with the app's own importance and sound, or the first push lands in a
      // silent fallback channel.
      await _ensureChannel();
      await _ensureChannel(id: securityPushChannelId, name: 'تسجيل الدخول والأمان');
      if (stale()) return;
      final messaging = FirebaseMessaging.instance;
      final settings = await messaging.requestPermission(
          alert: true, badge: true, sound: true);
      // The answer used to be discarded: a denial still drew foreground
      // tray copies the system suppresses. Listeners and the token
      // registration continue either way — if the member allows
      // notifications later in settings, this same token starts
      // delivering without a relaunch — but drawing stops while denied.
      _permissionDenied =
          settings.authorizationStatus == AuthorizationStatus.denied;
      if (_permissionDenied && kDebugMode) {
        debugPrint('push permission denied; tray drawing paused');
      }
      await messaging.setForegroundNotificationPresentationOptions(alert: true, badge: true, sound: true);
      if (stale()) return;

      // A push that arrives while the app is open: Android hands it to the app
      // and draws nothing, so the app draws it.
      _messageSubscription = FirebaseMessaging.onMessage.listen(_showWhileOpen);
      _openedSubscription = FirebaseMessaging.onMessageOpenedApp.listen(_openFrom);
      final initial = await messaging.getInitialMessage();
      if (stale()) return;
      if (initial != null) _openFrom(initial);

      // A getToken failure must not tear down the listeners just
      // installed: it schedules a retry and the service stays up.
      await _fetchAndRegister();
      if (stale()) return;
      _refreshSubscription = messaging.onTokenRefresh.listen(_register);
    } catch (error, stack) {
      // Push is an addition to the app, never a reason for it to fail to start.
      // A half-finished start must not leak its listeners: the next start
      // would add a second onMessage listener and draw every push twice.
      if (kDebugMode) debugPrint('push start failed: $error\n$stack');
      // Only this start's listeners: a newer start may already own the
      // fields, and cancelling them would silence the new account.
      if (generation == _generation) {
        await _messageSubscription?.cancel();
        await _openedSubscription?.cancel();
        await _refreshSubscription?.cancel();
        _messageSubscription = null;
        _openedSubscription = null;
        _refreshSubscription = null;
        _bindRetryTimer?.cancel();
        _registerRetryTimer?.cancel();
        _started = false;
        _boundUid = null;
      }
    }
  }

  /// Re-attempts registration when the app comes back to the front signed
  /// in but the token never reached the server (offline sign-in, server
  /// hiccup). Without this the phone stays unreachable until next launch.
  Future<void> ensureRegistered() => _enqueueLifecycle(_ensureRegistered);

  /// Moves a running service to a different signed-in account: the
  /// previous account's pending approval and tray copies leave, its
  /// retry timers die, and the same token re-registers for the new
  /// account. A getToken failure schedules its own retry instead of
  /// leaving the new account unreachable.
  Future<void> _rebindTo(String uid) async {
    _boundUid = uid;
    _registered = false;
    _securityBound = false;
    _generation += 1;
    pendingApprovalChallengeId = null;
    _bindRetryTimer?.cancel();
    _registerRetryTimer?.cancel();
    _bindAttempts = 0;
    _registerAttempts = 0;
    await _clearTrayNotifications();
    await _fetchAndRegister();
  }

  Future<void> _ensureRegistered() async {
    if (!_started || !isSupported) return;
    // Nobody signed in: there is no account to register for, and
    // fetching a token anyway bound it to whoever the server session
    // still named. stop() owns sign-out; this just refuses to undo it.
    if (_currentUid == null) return;
    // Back in front is when a settings change shows: re-read the
    // answer either way, so tray drawing resumes once notifications
    // are allowed and stops once they are revoked in settings.
    try {
      final settings =
          await FirebaseMessaging.instance.getNotificationSettings();
      _permissionDenied =
          settings.authorizationStatus == AuthorizationStatus.denied;
    } catch (_) {}
    // Re-read after the await: an account switch during the settings
    // read used to rebind to the account captured before it.
    final uid = _currentUid;
    if (uid == null) return;
    // A switch the auth stream did not deliver as a start() must not
    // leave the token bound to the previous account just because it
    // registered successfully for them.
    if (uid != _boundUid) {
      await _rebindTo(uid);
      return;
    }
    if (_registered) {
      // General registration landed but the security bind gave up:
      // resume is the retry door for approval pushes.
      final token = _token;
      if (!_securityBound && token != null && token.isNotEmpty) {
        _bindAttempts = 0;
        await _bindToSecuritySession(token);
      }
      return;
    }
    // A manual attempt restarts the backoff budget: the capped retries
    // may have run out while the phone was offline for a long stretch.
    _registerAttempts = 0;
    await _fetchAndRegister();
  }

  /// Fetches the FCM token and registers it, retrying on failure. A
  /// getToken throw (Play services hiccup, no network) used to end the
  /// attempt silently — in start() it even tore the listeners down.
  Future<void> _fetchAndRegister() async {
    if (!_started) return;
    try {
      await _register(await FirebaseMessaging.instance.getToken());
    } catch (error) {
      if (!_started) return;
      if (kDebugMode) debugPrint('push getToken failed: $error');
      _registered = false;
      _scheduleRegisterRetry(null);
    }
  }

  /// Listener teardown only. Removing the token from the server happens in
  /// [QuizSpaceRepository.signOut] *before* the Firebase user is dropped —
  /// by the time this runs the user is already null and both unregister
  /// calls would throw, leaving the signed-out account's pushes arriving.
  Future<void> stop() async {
    _generation += 1;
    _started = false;
    _registered = false;
    _securityBound = false;
    _token = null;
    _boundUid = null;
    // The previous account's approval request must not greet the next
    // account's gate as an expired notice.
    pendingApprovalChallengeId = null;
    _bindRetryTimer?.cancel();
    _bindRetryTimer = null;
    _registerRetryTimer?.cancel();
    _registerRetryTimer = null;
    // Capture before awaiting: a start() interleaved with this stop
    // assigns fresh subscriptions to the same fields, and cancelling
    // through the fields would kill the new account's listeners.
    final refresh = _refreshSubscription;
    final opened = _openedSubscription;
    final message = _messageSubscription;
    _refreshSubscription = null;
    _openedSubscription = null;
    _messageSubscription = null;
    // Initiated now, awaited after the cancels: a start queued behind
    // an aborted start must not draw a tray copy that this clear then
    // lands on top of.
    final trayClear = _clearTrayNotifications();
    await refresh?.cancel();
    await opened?.cancel();
    await message?.cancel();
    await trayClear;
  }

  /// Clears every tray notification this app drew. Runs on Android and
  /// iOS alike: where the native side has no such handler (iOS builds
  /// without one) the channel answers MissingPluginException, which is
  /// a quiet no-op rather than a reason to keep the previous account's
  /// notices on the lock screen where a handler does exist.
  Future<void> _clearTrayNotifications() async {
    if (!Platform.isAndroid && !Platform.isIOS) return;
    try {
      await _notifications.invokeMethod<bool>('cancelAll');
    } on MissingPluginException {
      // No native handler on this platform/build: nothing to clear
      // through Dart alone.
    } catch (error) {
      if (kDebugMode) debugPrint('push cancelAll failed: $error');
    }
  }

  /// Cancels the tray copy of one inbox notification, by the stable
  /// tag [pushTrayTag] gave it when it was drawn in the foreground.
  /// Best-effort: a native side without a 'cancel' handler answers
  /// MissingPluginException and the copy simply stays until tapped.
  static Future<void> cancelTrayNotification(String notificationId) async {
    final id = notificationId.trim();
    if (id.isEmpty) return;
    if (!Platform.isAndroid && !Platform.isIOS) return;
    try {
      await _notifications.invokeMethod<bool>(
          'cancel', <String, Object?>{'tag': 'quizspace-notification-$id'});
    } on MissingPluginException {
      // No native cancel handler in this build.
    } catch (error) {
      if (kDebugMode) debugPrint('push cancel failed: $error');
    }
  }

  Future<void> _ensureChannel({String id = pushChannelId, String? name}) async {
    if (!Platform.isAndroid) return;
    try {
      await _notifications.invokeMethod<bool>('ensureChannel', <String, Object?>{
        'id': id,
        if (name != null) 'name': name,
      });
    } catch (error) {
      if (kDebugMode) debugPrint('push channel failed: $error');
    }
  }

  /// Draws a push the app was open for, on the channel the message names, with
  /// the app's own small icon and the channel's sound. The tap carries the link
  /// the payload named, and comes back through the activity's deep-link road, so
  /// it lands where a tap from the tray would.
  Future<void> _showWhileOpen(RemoteMessage message) async {
    final data = message.data;
    // Already in flight for the previous account when the switch
    // happened: neither drawn nor routed under the new account.
    if (pushPayloadForOtherAccount(data, _currentUid)) return;
    _foregroundArrivals.add(null);
    final approvalId = approvalChallengeIdFromPushData(data);
    final expired = pushDataExpired(data);
    if (expired) {
      // Dead on arrival, approval or not: no overlay and no tray copy
      // either — its tap could only produce the expired notice.
      return;
    }
    if (approvalId != null) {
      // The gate opens the number choices at once; the tray copy below is
      // the record if the member dismisses the overlay.
      noteApprovalRequest(approvalId);
    }
    if (!Platform.isAndroid) return;
    final notification = message.notification;
    // An empty notification-block title/body must not hide the data
    // copy beside it (the `??` chain stopped at '').
    final blockTitle = (notification?.title ?? '').trim();
    final rawTitle = blockTitle.isNotEmpty
        ? blockTitle
        : pushDataFirstNonEmpty(data, const ['title']);
    final blockBody = (notification?.body ?? '').trim();
    final body = blockBody.isNotEmpty
        ? blockBody
        : pushDataFirstNonEmpty(data, const ['body']);
    if (!shouldDrawForegroundPush(
      expired: expired,
      hasNotificationBlock: notification != null,
      title: rawTitle,
      body: body,
      isApproval: approvalId != null,
    )) {
      // Data-only sync push: the badge refresh above is its whole job.
      return;
    }
    if (_permissionDenied) return;
    final title = rawTitle.trim().isEmpty ? 'Quiz Space' : rawTitle;
    final link = approvalId != null
        ? securityApprovalLink(approvalId)
        : pushLinkFromData(data);
    final expiresAt = pushExpiryFromData(data);
    try {
      await _notifications.invokeMethod<bool>('show', <String, Object?>{
        'title': title,
        'body': body,
        'channelId': pushForegroundChannelId(
          approvalId: approvalId,
          payloadChannelId: notification?.android?.channelId,
        ),
        'link': link.isEmpty ? null : link,
        // Native builds that know these fields expire the tray copy with
        // the challenge and keep its details off the lock screen; older
        // natives ignore the extra arguments. Every drawn copy carries
        // its stable tag so reading/dismissing the inbox row can
        // cancel exactly this tray copy.
        if (pushTrayTag(data,
                messageId: message.messageId, approvalId: approvalId) !=
            null)
          'tag': pushTrayTag(data,
              messageId: message.messageId, approvalId: approvalId),
        if (expiresAt != null)
          'timeoutAtMillis': expiresAt.millisecondsSinceEpoch,
        if (approvalId != null) 'category': 'call',
        if (approvalId != null) 'private': true,
      });
    } catch (error) {
      if (kDebugMode) debugPrint('push show failed: $error');
    }
  }

  /// Registrations run one at a time, in arrival order. Without this a
  /// slow retry for an old token could reach the server after the
  /// refreshed token's registration and re-bind the stale token over
  /// the live one; queued, the refreshed token always lands last.
  Future<void> _registerQueue = Future<void>.value();

  Future<void> _enqueueRegister(Future<void> Function() task) {
    final run = _registerQueue.then((_) => task());
    _registerQueue = run.then((_) {}, onError: (_) {});
    return run;
  }

  Future<void> _register(String? token) =>
      _enqueueRegister(() => _registerNow(token));

  Future<void> _registerNow(String? rawToken) async {
    if (!_started) return;
    final token = rawToken?.trim();
    if (token == null || token.isEmpty) {
      // No token yet (Play services hiccup): retry instead of staying
      // silently unreachable for the whole session.
      _scheduleRegisterRetry(null);
      return;
    }
    if (_token != token) _securityBound = false;
    _token = token;
    _bindAttempts = 0;
    final generation = _generation;
    final uid = _currentUid;
    if (uid == null) {
      // Signed out (or the session read failed) between start and the
      // token arriving: registering now binds the token to whoever
      // the server session still names, not to an account this
      // service can vouch for. Retry; a real sign-in rebinds anyway.
      _registered = false;
      _scheduleRegisterRetry(token);
      return;
    }
    bool stale() =>
        !_started || generation != _generation || _currentUid != uid;
    try {
      await repository.registerDeviceToken(token, platform: Platform.isIOS ? 'ios' : 'android');
      if (stale()) return;
      _registered = true;
      _boundUid = uid;
      _registerAttempts = 0;
      // Success cancels any pending retry: a timer left armed here
      // fired later with its captured (by then possibly stale) token.
      _registerRetryTimer?.cancel();
      _registerRetryTimer = null;
    } catch (error) {
      if (stale()) return;
      // A failed registration used to end here, debug-print only: sign in
      // offline and no push (approval included) arrives until next launch.
      // On a shared phone the token also stayed bound to the previous
      // account. Retry with backoff, same as the security bind below.
      if (kDebugMode) debugPrint('push register failed: $error');
      _registered = false;
      _scheduleRegisterRetry(token);
    }
    if (stale()) return;
    await _bindToSecuritySession(token);
  }

  void _scheduleRegisterRetry(String? token) {
    if (!_started) return;
    _registerAttempts += 1;
    if (_registerAttempts > 6) return;
    _registerRetryTimer?.cancel();
    _registerRetryTimer = Timer(
      Duration(seconds: 5 * _registerAttempts * _registerAttempts),
      () {
        if (!_started) return;
        if (token == null) {
          // A getToken throw inside the retry reschedules through
          // _fetchAndRegister instead of ending the chain silently.
          unawaited(_fetchAndRegister());
        } else if (!isSupersededRegisterRetry(
            retryToken: token, currentToken: _token)) {
          unawaited(_register(token));
        }
      },
    );
  }

  /// Binds the token to this phone's device session so approval pushes
  /// target it only while the session is trusted. Push starts at sign-in,
  /// possibly before the security gate has registered the session (or
  /// before verification completes), so a failed bind retries with
  /// backoff instead of leaving the phone unreachable until next launch.
  Future<void> _bindToSecuritySession(String token) async {
    if (!_started || _token != token || _currentUid == null) return;
    final generation = _generation;
    final uid = _currentUid;
    try {
      await _securityApi.registerPushToken(token,
          platform: Platform.isIOS ? 'ios' : 'android');
      if (!_started || generation != _generation || _currentUid != uid) {
        return;
      }
      _securityBound = true;
      _bindAttempts = 0;
      _bindRetryTimer?.cancel();
      _bindRetryTimer = null;
    } catch (error) {
      if (!_started || generation != _generation || _currentUid != uid) {
        return;
      }
      _securityBound = false;
      if (kDebugMode) debugPrint('push security bind failed: $error');
      _bindAttempts += 1;
      if (_bindAttempts > 6) return;
      _bindRetryTimer?.cancel();
      _bindRetryTimer = Timer(
        Duration(seconds: 5 * _bindAttempts * _bindAttempts),
        // Through the register queue: a bind retry firing during an
        // account rebind used to race the new account's registration
        // and could land last, binding the token to the previous
        // account's device session.
        () => unawaited(
            _enqueueRegister(() => _bindToSecuritySession(token))),
      );
    }
  }

  void _openFrom(RemoteMessage message) {
    // A tray tap for the previous account's push, after a switch:
    // routing it would open that account's target in this session.
    if (pushPayloadForOtherAccount(message.data, _currentUid)) return;
    final approvalId = approvalChallengeIdFromPushData(message.data);
    if (approvalId != null) {
      // Even an expired tap is noted: the gate answers it with an honest
      // "this request expired" instead of silently opening the home page.
      noteApprovalRequest(approvalId);
      return;
    }
    final link = pushLinkFromData(message.data);
    if (link.isNotEmpty) {
      DeepLinkService.instance.deliver(link);
    }
  }
}
