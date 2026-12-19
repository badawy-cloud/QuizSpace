import 'dart:async';
import 'dart:io';

import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';

import '../data/quizspace_repository.dart';
import 'deep_link_service.dart';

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
  String? _token;
  bool _started = false;

  bool get isSupported => !kIsWeb && (Platform.isAndroid || Platform.isIOS);

  Future<void> start() async {
    if (_started || !isSupported) return;
    _started = true;
    try {
      final messaging = FirebaseMessaging.instance;
      await messaging.requestPermission(alert: true, badge: true, sound: true);
      await messaging.setForegroundNotificationPresentationOptions(alert: true, badge: true, sound: true);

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
    _refreshSubscription = null;
    _openedSubscription = null;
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
