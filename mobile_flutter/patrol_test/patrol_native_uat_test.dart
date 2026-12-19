// Device test for the parts of the app that only exist below Flutter: the
// Android notification-permission dialog and the notification shade.
//
// `integration_test` cannot reach either of them; Patrol drives the real device
// through the native automation server, so this is the only test that proves the
// app behaves when the OS interrupts it. It runs on the emulator workflow.
//
// Run locally: patrol test --target patrol_test/patrol_native_uat_test.dart

import 'package:flutter_test/flutter_test.dart';
import 'package:patrol/patrol.dart';
import 'package:quizspace_mobile/main.dart' as app;

void main() {
  patrolTest(
    'first screen renders, the notification permission dialog is answered, '
    'and the notification shade opens and closes',
    ($) async {
      await app.main();

      // The splash and the aurora behind it never stop animating, so waiting for
      // the tree to settle would time out. Pump a bounded number of frames and
      // stop as soon as the first screen is there.
      for (var frame = 0; frame < 60; frame++) {
        await $.pump(const Duration(milliseconds: 250));
        if (find.text('Quiz Space').evaluate().isNotEmpty) break;
      }

      expect(
        find.text('Quiz Space'),
        findsWidgets,
        reason: 'The app never reached its first screen on the device.',
      );

      // Push asks for POST_NOTIFICATIONS when the session starts. On a fresh
      // install the dialog is in the way; answer it the way a user would. If it
      // is not there (permission already granted, or no session yet) carry on.
      final dialogShown = await $.platform.mobile.isPermissionDialogVisible(
        timeout: const Duration(seconds: 15),
      );
      if (dialogShown) {
        await $.platform.mobile.grantPermissionOnlyThisTime();
      }

      // The shade is the one surface Flutter cannot draw or assert on. Opening
      // and closing it proves native automation is live on this emulator, so a
      // failure above is about the app and not about the harness.
      await $.platform.mobile.openNotifications();
      await $.platform.mobile.closeNotifications();

      expect(find.text('Quiz Space'), findsWidgets);
    },
  );
}
