import 'dart:async';
import 'dart:io';

import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../data/quizspace_repository.dart';
import 'deep_link_service.dart';

/// The channel the server already names: dispatch-notification-push sends
/// `android.notification.channel_id = "quizspace_default"`. The app creates that
/// same channel itself (MainActivity does it on request), because a channel id
/// the phone does not have falls back to the SDK's own low-importance channel,
/// which arrives silently.
const String pushChannelId = 'quizspace_default';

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
/// here, and the app carries no local-notification plugin. What it does is
/// record the message, which is what the emulator run reads to prove the
/// isolate ran. If the server ever starts sending data-only pushes, the drawer
/// has to be a native one (a FirebaseMessagingService in MainActivity.kt), not
/// this function.
@pragma('vm:entry-point')
Future<void> quizSpaceBackgroundPush(RemoteMessage message) async {
  debugPrint('push (background isolate): ${message.messageId} ${message.data}');
}

/// Real device push. The token is registered with the account while someone is
/// signed in and removed when they sign out, so a signed-out phone stops
/// receiving that account's notifications.
///
/// A tap opens whatever screen the payload points at: if it carries a link the
/// app already understands, the link goes through the deep-link router, which
/// lands on the same screen a shared link would.
class PushService {
  PushService({required this.repository});

  final QuizSpaceRepository repository;

  StreamSubscription<String>? _refreshSubscription;
  StreamSubscription<RemoteMessage>? _openedSubscription;
  StreamSubscription<RemoteMessage>? _messageSubscription;
  String? _token;
  bool _started = false;

  bool get isSupported => !kIsWeb && (Platform.isAndroid || Platform.isIOS);

  Future<void> start() async {
    if (_started || !isSupported) return;
    _started = true;
    try {
      // Before anything can arrive: the channel the server names has to exist
      // with the app's own importance and sound, or the first push lands in a
      // silent fallback channel.
      await _ensureChannel();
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
  }

  Future<void> _ensureChannel() async {
    if (!Platform.isAndroid) return;
    try {
      await _notifications.invokeMethod<bool>('ensureChannel', <String, Object?>{'id': pushChannelId});
    } catch (error) {
      if (kDebugMode) debugPrint('push channel failed: $error');
    }
  }

  /// Draws a push the app was open for, on the channel the message names, with
  /// the app's own small icon and the channel's sound. The tap carries the link
  /// the payload named, and comes back through the activity's deep-link road, so
  /// it lands where a tap from the tray would.
  Future<void> _showWhileOpen(RemoteMessage message) async {
    if (!Platform.isAndroid) return;
    final notification = message.notification;
    final data = message.data;
    final title = (notification?.title ?? data['title'] ?? 'Quiz Space').toString();
    final body = (notification?.body ?? data['body'] ?? '').toString();
    final link = (data['link'] ?? data['url'] ?? '').toString();
    try {
      await _notifications.invokeMethod<bool>('show', <String, Object?>{
        'title': title,
        'body': body,
        'channelId': notification?.android?.channelId ?? pushChannelId,
        'link': link.isEmpty ? null : link,
      });
    } catch (error) {
      if (kDebugMode) debugPrint('push show failed: $error');
    }
  }

  Future<void> _register(String? token) async {
    if (token == null || token.isEmpty) return;
    _token = token;
    try {
      await repository.registerDeviceToken(token, platform: Platform.isIOS ? 'ios' : 'android');
    } catch (error) {
      if (kDebugMode) debugPrint('push register failed: $error');
    }
  }

  void _openFrom(RemoteMessage message) {
    final link = message.data['link'] ?? message.data['url'];
    if (link is String && link.trim().isNotEmpty) {
      DeepLinkService.instance.deliver(link);
    }
  }
}
