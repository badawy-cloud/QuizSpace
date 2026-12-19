import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'qs_tokens.dart';

/// The status bar belongs to the page, not to the platform.
///
/// The app draws edge to edge: the page paints under the system bars, and the
/// only thing that has to stay legible against it is the icons. That decision
/// lives here, taken from the active theme, so a screen never has to remember
/// it and no screen ends up with the platform's grey scrim across the top.
///
/// A screen that ever paints a dark band under the status bar can override this
/// with its own `AnnotatedRegion<SystemUiOverlayStyle>`. Nothing does today:
/// every header in the app is the theme's own surface.
abstract final class QsOverlay {
  /// Puts the app's own pixels under the system bars. Called once, before the
  /// first frame, so there is no frame where the platform still owns the strip.
  static Future<void> enableEdgeToEdge() =>
      SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);

  /// The overlay style for the theme in [context].
  static SystemUiOverlayStyle of(BuildContext context) {
    final tokens = context.qs;
    final dark = Theme.of(context).brightness == Brightness.dark;
    return SystemUiOverlayStyle(
      // Transparent, so the page itself is what sits behind the clock.
      statusBarColor: Colors.transparent,
      // Android reads the icon brightness; iOS reads the background brightness.
      statusBarIconBrightness: dark ? Brightness.light : Brightness.dark,
      statusBarBrightness: dark ? Brightness.dark : Brightness.light,
      // The navigation bar is the page too, not a strip of its own. In light it
      // is transparent, so the field runs to the bottom edge with dark icons on
      // it instead of a white band under a cream page: every page in the app
      // paints its own backdrop full height, so what shows through is the page.
      // Dark keeps the surface strip it ships with today.
      systemNavigationBarColor: dark ? tokens.paperRaised : Colors.transparent,
      systemNavigationBarIconBrightness:
          dark ? Brightness.light : Brightness.dark,
      systemNavigationBarDividerColor: dark ? tokens.line : Colors.transparent,
      // No platform-drawn scrim over the page, on either bar.
      systemStatusBarContrastEnforced: false,
      systemNavigationBarContrastEnforced: false,
    );
  }
}
