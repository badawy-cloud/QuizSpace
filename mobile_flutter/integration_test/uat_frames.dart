// Shared frame capture for the emulator drives.
//
// Two facts drove this file.
//
// A screenshot can hang on the emulator: converting the Flutter surface to an
// image view is a platform call with no deadline of its own, and when it stalls
// the test stalls with it. The driver then waits on a VM service that has
// nothing more to say until the job's ceiling kills the run, which is how two
// earlier runs ended with no report at all.
//
// The host photographs the display itself when the app announces that it is
// holding a screen (see tool/device_frames.sh), so a screen still reaches the
// artifact when the in-app capture is the thing that broke.
//
// Every capture here has a deadline, and a failure is printed and skipped
// rather than waited on.

import 'package:flutter/foundation.dart';
import 'package:integration_test/integration_test.dart';

/// Converts the Flutter surface to an image view, which Android needs before it
/// will hand a screenshot over. Returns whether it worked.
Future<bool> uatConvertSurface(
  IntegrationTestWidgetsFlutterBinding binding, {
  Duration timeout = const Duration(seconds: 25),
}) async {
  try {
    await binding.convertFlutterSurfaceToImage().timeout(timeout);
    debugPrint('UAT: the surface is ready for capture');
    return true;
  } catch (error) {
    debugPrint('UAT: the surface conversion failed or timed out ($error); the host sampler still photographs this screen');
    return false;
  }
}

/// takeScreenshot with a deadline. Never throws, so one stuck capture cannot
/// end a drive that has more screens to visit.
Future<void> uatShot(
  IntegrationTestWidgetsFlutterBinding binding,
  String name, {
  Duration timeout = const Duration(seconds: 20),
}) async {
  try {
    await binding.takeScreenshot(name).timeout(timeout);
    debugPrint('UAT: captured $name');
  } catch (error) {
    debugPrint('UAT: the $name screenshot was skipped ($error)');
  }
}

/// Holds the current screen long enough for the host to photograph it, and says
/// which screen it is. The workflow's frame sampler watches the device log for
/// this exact line and names the frame after the label.
Future<void> uatHoldFrame(String label, {Duration hold = const Duration(seconds: 6)}) async {
  debugPrint('UAT: holding the $label frame for the device capture');
  await Future<void>.delayed(hold);
}
