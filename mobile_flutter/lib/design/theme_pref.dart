import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// The user's theme choice, remembered between launches.
///
/// A new install follows the system (owner's decision, 2026-12-13): the app
/// opens the way the phone is already set until someone picks light or dark
/// themselves. An existing stored choice is kept exactly as it was — the
/// old two values (`light`/`dark`) still parse, and `system` joins them.
/// The choice is written on the device, not to the account, so it survives
/// a launch without a network and does not follow the person onto someone
/// else's phone.
class ThemePref extends ChangeNotifier {
  ThemePref._(this._mode, {this.persists = true});

  /// A preference that is never written: the configuration-missing screen and
  /// tests use it so nothing is stored behind the user's back.
  factory ThemePref.memory([ThemeMode mode = ThemeMode.system]) =>
      ThemePref._(mode, persists: false);

  static const _key = 'theme_mode';

  ThemeMode _mode;
  final bool persists;

  ThemeMode get mode => _mode;

  /// True only for an explicit dark choice. Under [ThemeMode.system] the
  /// resolved brightness belongs to the platform — read it from the theme
  /// (`Theme.of(context).brightness`), not from here.
  bool get isDark => _mode == ThemeMode.dark;

  /// Parses a stored value tolerantly: anything unrecognised (including a
  /// missing key on a new install) means "follow the system", never a
  /// crash and never a forced light.
  static ThemeMode parseStored(String? value) => switch (value) {
        'dark' => ThemeMode.dark,
        'light' => ThemeMode.light,
        _ => ThemeMode.system,
      };

  static String storeValue(ThemeMode mode) => switch (mode) {
        ThemeMode.dark => 'dark',
        ThemeMode.light => 'light',
        ThemeMode.system => 'system',
      };

  static Future<ThemePref> load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      return ThemePref._(parseStored(prefs.getString(_key)));
    } catch (_) {
      // Storage unavailable: the app still opens, following the system, and
      // the toggle works for this run.
      return ThemePref._(ThemeMode.system, persists: false);
    }
  }

  /// Flips between light and dark. From system, the first tap lands on the
  /// opposite of what the platform is showing when the caller passes it as
  /// [platformBrightness]; without it, system toggles to dark (the old
  /// behaviour of the auth-screen moon).
  Future<void> toggle({Brightness? platformBrightness}) {
    final currentlyDark = switch (_mode) {
      ThemeMode.dark => true,
      ThemeMode.light => false,
      ThemeMode.system => platformBrightness == Brightness.dark,
    };
    return set(currentlyDark ? ThemeMode.light : ThemeMode.dark);
  }

  Future<void> set(ThemeMode mode) async {
    if (mode == _mode) return;
    _mode = mode;
    notifyListeners();
    if (!persists) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_key, storeValue(mode));
    } catch (_) {
      // The switch still applied on screen; only remembering it failed.
    }
  }
}

/// Hands the theme choice to any screen that wants to show or change it.
class ThemeScope extends InheritedNotifier<ThemePref> {
  const ThemeScope(
      {super.key, required ThemePref super.notifier, required super.child});

  static ThemePref? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<ThemeScope>()?.notifier;

  static ThemePref of(BuildContext context) =>
      maybeOf(context) ??
      (throw FlutterError('ThemeScope is missing above this screen'));
}
