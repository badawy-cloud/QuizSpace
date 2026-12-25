// The notification chain, on the device, without an account.
//
// A push that arrives while the app is open is drawn by the app itself: Android
// only draws a notification for a push the app is not showing. That path is
// native (MainActivity's notification helper behind the MethodChannel
// io.quizspace.mobile/notifications), and until this drive existed nothing on a
// device ever exercised it: the push drives need a signed-in member, and the
// member credential is not always available.
//
// This asks the same channel the app asks, then the host reads the answer back
// out of the system: tool/notifications_proof.sh greps `dumpsys notification`
// for the channel's importance and for the posted notification's title, body
// and tap link, and photographs the shade with the banner in it. A channel that
// was never created, or a notification the system dropped for a missing small
// icon, shows up there as absent rather than as a passing test.

import 'dart:io' show Platform;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

import 'uat_frames.dart';

const MethodChannel _notifications = MethodChannel('io.quizspace.mobile/notifications');
const String _channelId = 'quizspace_default';
const String _title = 'إشعار تجريبي من Quiz Space';
const String _body = 'UAT notification proof: the channel, the banner and the tap link';
const String _link = '/#/rewards';

void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  uatIgnoreKnownFrameworkAssertions();
  binding.framePolicy = LiveTestWidgetsFlutterBindingFramePolicy.fullyLive;

  testWidgets('the notification channel and a banner are real on the device', (tester) async {
    uatIgnoreKnownFrameworkAssertions();
    expect(Platform.isAndroid, isTrue, reason: 'this proof is Android-only');

    final created = await _notifications.invokeMethod<bool>('ensureChannel', <String, Object?>{'id': _channelId});
    expect(created, isTrue, reason: 'the native side refused to create the channel the server names');
    debugPrint('UAT: the $_channelId channel exists');

    // Android refuses the banner until POST_NOTIFICATIONS is granted, and the
    // app only asks for it once someone signs in, which this drive does not do.
    // The host grants it while this runs, and the app is installed a few seconds
    // into the drive, so the ask is retried until it lands or the wait is over.
    var shown = false;
    for (var attempt = 1; attempt <= 90 && !shown; attempt++) {
      shown = await _notifications.invokeMethod<bool>('show', <String, Object?>{
            'title': _title,
            'body': _body,
            'channelId': _channelId,
            'link': _link,
          }) ??
          false;
      if (!shown) {
        debugPrint('UAT: the banner was refused (attempt $attempt); waiting for the permission');
        await Future<void>.delayed(const Duration(seconds: 2));
      }
    }
    expect(shown, isTrue, reason: 'the native side refused to draw the notification for three minutes');
    debugPrint('UAT: the banner was posted on $_channelId');

    // The shade is what a person sees, so the frame is the shade.
    await tester.pump(const Duration(milliseconds: 500));
    await uatHoldFrame('notification-shade', hold: const Duration(seconds: 10));
  });
}
