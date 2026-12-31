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

/// The challenge id an approval push carries, or null for any other push.
/// Reads the explicit data fields first, then the deep link, so a payload
/// shape change on one side does not silently drop the routing.
String? approvalChallengeIdFromPushData(Map<String, dynamic> data) {
  final type = (data['type'] ?? data['category'] ?? '').toString();
  final challengeId = (data['challenge_id'] ?? '').toString().trim();
  if (type == 'security_approval' &&
      RegExp(r'^[A-Za-z0-9_-]{1,64}$').hasMatch(challengeId)) {
    return challengeId;
  }
  final link = (data['link'] ?? data['url'] ?? '').toString();
  return securityApprovalChallengeIdFromLink(link);
}

/// True when the payload's own expiry has passed. The server is still the
/// authority (the gate re-fetches pending approvals); this only stops a
/// stale tray tap from flashing an overlay that is already dead.
bool pushDataExpired(Map<String, dynamic> data, {DateTime? now}) {
  final expiresAt = DateTime.tryParse((data['expires_at'] ?? '').toString());
  if (expiresAt == null) return false;
  return !expiresAt.isAfter(now ?? DateTime.now());
}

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

  StreamSubscription<String>? _refreshSubscription;
  StreamSubscription<RemoteMessage>? _openedSubscription;
  StreamSubscription<RemoteMessage>? _messageSubscription;
  String? _token;
  bool _started = false;
  Timer? _bindRetryTimer;
  int _bindAttempts = 0;

  bool get isSupported => !kIsWeb && (Platform.isAndroid || Platform.isIOS);

  Future<void> start() async {
    if (_started || !isSupported) return;
    _started = true;
    try {
      // Before anything can arrive: the channel the server names has to exist
      // with the app's own importance and sound, or the first push lands in a
      // silent fallback channel.
      await _ensureChannel();
      await _ensureChannel(id: securityPushChannelId, name: 'تسجيل الدخول والأمان');
      final messaging = FirebaseMessaging.instance;
      await messaging.requestPermission(alert: true, badge: true, sound: true);
      await messaging.setForegroundNotificationPresentationOptions(alert: true, badge: true, sound: true);

      // A push that arrives while the app is open: Android hands it to the app
      // and draws nothing, so the app draws it.
      _messageSubscription = FirebaseMessaging.onMessage.listen(_showWhileOpen);
      _openedSubscription = FirebaseMessaging.onMessageOpenedApp.listen(_openFrom);
      final initial = await messaging.getInitialMessage();
      if (initial != null) _openFrom(initial);

      await _register(await messaging.getToken());
      _refreshSubscription = messaging.onTokenRefresh.listen(_register);
    } catch (error, stack) {
      // Push is an addition to the app, never a reason for it to fail to start.
      if (kDebugMode) debugPrint('push start failed: $error\n$stack');
      _started = false;
    }
  }

  Future<void> stop() async {
    _bindRetryTimer?.cancel();
    _bindRetryTimer = null;
    await _refreshSubscription?.cancel();
    await _openedSubscription?.cancel();
    await _messageSubscription?.cancel();
    _refreshSubscription = null;
    _openedSubscription = null;
    _messageSubscription = null;
    final token = _token;
    _token = null;
    _started = false;
    if (token == null) return;
    try {
      await repository.unregisterDeviceToken(token);
    } catch (error) {
      if (kDebugMode) debugPrint('push unregister failed: $error');
    }
    try {
      await _securityApi.unregisterPushToken(token,
          platform: Platform.isIOS ? 'ios' : 'android');
    } catch (error) {
      // Sign-out may already have dropped the Firebase user this call
      // needs; the repository delete above removes the same row.
      if (kDebugMode) debugPrint('push security unregister failed: $error');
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
    final approvalId = approvalChallengeIdFromPushData(data);
    if (approvalId != null) {
      // The gate opens the number choices at once; the tray copy below is
      // the record if the member dismisses the overlay.
      if (!pushDataExpired(data)) noteApprovalRequest(approvalId);
    }
    if (!Platform.isAndroid) return;
    final notification = message.notification;
    final title = (notification?.title ?? data['title'] ?? 'Quiz Space').toString();
    final body = (notification?.body ?? data['body'] ?? '').toString();
    final link = approvalId != null
        ? securityApprovalLink(approvalId)
        : (data['link'] ?? data['url'] ?? '').toString();
    final expiresAt = DateTime.tryParse((data['expires_at'] ?? '').toString());
    try {
      await _notifications.invokeMethod<bool>('show', <String, Object?>{
        'title': title,
        'body': body,
        'channelId': notification?.android?.channelId ??
            (approvalId != null ? securityPushChannelId : pushChannelId),
        'link': link.isEmpty ? null : link,
        // Native builds that know these fields expire the tray copy with
        // the challenge and keep its details off the lock screen; older
        // natives ignore the extra arguments.
        if (approvalId != null) 'tag': 'security-approval-$approvalId',
        if (expiresAt != null)
          'timeoutAtMillis': expiresAt.millisecondsSinceEpoch,
        if (approvalId != null) 'category': 'call',
        if (approvalId != null) 'private': true,
      });
    } catch (error) {
      if (kDebugMode) debugPrint('push show failed: $error');
    }
  }

  Future<void> _register(String? token) async {
    if (token == null || token.isEmpty) return;
    _token = token;
    _bindAttempts = 0;
    try {
      await repository.registerDeviceToken(token, platform: Platform.isIOS ? 'ios' : 'android');
    } catch (error) {
      if (kDebugMode) debugPrint('push register failed: $error');
    }
    await _bindToSecuritySession(token);
  }

  /// Binds the token to this phone's device session so approval pushes
  /// target it only while the session is trusted. Push starts at sign-in,
  /// possibly before the security gate has registered the session (or
  /// before verification completes), so a failed bind retries with
  /// backoff instead of leaving the phone unreachable until next launch.
  Future<void> _bindToSecuritySession(String token) async {
    if (!_started || _token != token) return;
    try {
      await _securityApi.registerPushToken(token,
          platform: Platform.isIOS ? 'ios' : 'android');
      _bindAttempts = 0;
    } catch (error) {
      if (kDebugMode) debugPrint('push security bind failed: $error');
      _bindAttempts += 1;
      if (_bindAttempts > 6) return;
      _bindRetryTimer?.cancel();
      _bindRetryTimer = Timer(
        Duration(seconds: 5 * _bindAttempts * _bindAttempts),
        () => unawaited(_bindToSecuritySession(token)),
      );
    }
  }

  void _openFrom(RemoteMessage message) {
    final approvalId = approvalChallengeIdFromPushData(message.data);
    if (approvalId != null) {
      // Even an expired tap is noted: the gate answers it with an honest
      // "this request expired" instead of silently opening the home page.
      noteApprovalRequest(approvalId);
      return;
    }
    final link = message.data['link'] ?? message.data['url'];
    if (link is String && link.trim().isNotEmpty) {
      DeepLinkService.instance.deliver(link);
    }
  }
}
