import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'qs_tokens.dart';

/// The user's theme choice, remembered between launches.
///
/// A new install starts on the light sheet (owner's call, 2026-12-22,
/// superseding the follow-the-system default of 2026-12-13): white first,
/// dark one tap away. An existing stored choice is kept exactly as it
/// was — `light`, `dark` and `system` all still parse, and whoever picked
/// one keeps it; only a missing or unrecognised value falls to light.
/// The choice is written on the device, not to the account, so it survives
/// a launch without a network and does not follow the person onto someone
/// else's phone.
///
/// The accent ([QsAccent]) rides beside the mode under its own key.
///
/// Settings edits both as a draft: [preview] re-inks the whole app live
/// without writing anything, [commitPreview] is the review sheet's save,
/// and [discardPreview] puts the committed sheet back. Every other door
/// (the drawer footer, the auth-screen moon) still commits at once
/// through [set]/[toggle], exactly as before — a committed change also
/// resolves any preview of that same value, so the two can never fight.
class ThemePref extends ChangeNotifier {
  ThemePref._(this._committedMode, this._committedAccent,
      {this.persists = true});

  /// A preference that is never written: the configuration-missing screen and
  /// tests use it so nothing is stored behind the user's back.
  factory ThemePref.memory([
    ThemeMode mode = ThemeMode.light,
    QsAccent accent = QsAccent.brass,
  ]) =>
      ThemePref._(mode, accent, persists: false);

  static const _key = 'theme_mode';
  static const _accentKey = 'theme_accent';

  ThemeMode _committedMode;
  QsAccent _committedAccent;

  /// Draft values from settings, null when that value is not being
  /// previewed. A preview equal to the committed value is stored as
  /// null, so [hasPreview] is exactly "something would change on save".
  ThemeMode? _previewMode;
  QsAccent? _previewAccent;

  final bool persists;

  /// A mode committed through [set] whose cover has not lifted yet.
  /// The cover delays the actual commit by its rise, so a second tap
  /// on the moon inside that window used to read the pre-flip mode
  /// and target the same sheet as the first tap: two taps, one flip.
  /// [toggle] bases itself on this queued target instead. The
  /// generation tells a queued commit that a later [commitPreview]
  /// has superseded it, so the older tap cannot land over the save.
  ThemeMode? _queuedMode;
  int _commitGeneration = 0;
  int _accentCommitGeneration = 0;

  /// The mode on screen right now: the preview while one is running.
  ThemeMode get mode => _previewMode ?? _committedMode;

  /// The accent on screen right now: the preview while one is running.
  QsAccent get accent => _previewAccent ?? _committedAccent;

  /// The saved mode, ignoring any preview. The review sheet diffs
  /// [mode] against this.
  ThemeMode get committedMode => _committedMode;

  /// The saved accent, ignoring any preview.
  QsAccent get committedAccent => _committedAccent;

  /// True while a settings draft is showing but not yet saved.
  bool get hasPreview => _previewMode != null || _previewAccent != null;

  /// True only for an explicit dark choice. Under [ThemeMode.system] the
  /// resolved brightness belongs to the platform — read it from the theme
  /// (`Theme.of(context).brightness`), not from here.
  bool get isDark => mode == ThemeMode.dark;

  /// Parses a stored value tolerantly: a stored choice is honoured
  /// exactly; anything unrecognised (including a missing key on a new
  /// install) means the light default, never a crash.
  static ThemeMode parseStored(String? value) =>
      switch (value?.trim().toLowerCase()) {
        'dark' => ThemeMode.dark,
        'system' => ThemeMode.system,
        'light' => ThemeMode.light,
        _ => ThemeMode.light,
      };

  static String storeValue(ThemeMode mode) => switch (mode) {
        ThemeMode.dark => 'dark',
        ThemeMode.light => 'light',
        ThemeMode.system => 'system',
      };

  static Future<ThemePref> load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      // Read each key type-tolerantly and independently: a wrong-typed
      // value under one key made getString throw, which discarded the
      // other (valid) choice too and left this run non-persisting, so
      // the next toggle silently failed to survive a restart.
      final storedMode = prefs.get(_key);
      final storedAccent = prefs.get(_accentKey);
      return ThemePref._(
        parseStored(storedMode is String ? storedMode : null),
        // The accent parser matches exact storage values; normalise the
        // way parseStored does for the mode, so a stored « Orange »
        // keeps the member's accent instead of falling to brass.
        QsAccentChoice.parseStored(storedAccent is String
            ? storedAccent.trim().toLowerCase()
            : null),
      );
    } catch (_) {
      // Storage unavailable: the app still opens on the light default, and
      // the toggle works for this run.
      return ThemePref._(ThemeMode.light, QsAccent.brass, persists: false);
    }
  }

  /// Shows [mode] and/or [accent] everywhere at once, writing nothing.
  /// Passing the committed value clears that half of the draft, so
  /// tapping back to the saved choice empties the review bar by itself.
  void preview({ThemeMode? mode, QsAccent? accent}) {
    var changed = false;
    if (mode != null) {
      final next = mode == _committedMode ? null : mode;
      if (next != _previewMode) {
        _previewMode = next;
        changed = true;
      }
    }
    if (accent != null) {
      final next = accent == _committedAccent ? null : accent;
      if (next != _previewAccent) {
        _previewAccent = next;
        changed = true;
      }
    }
    if (changed) notifyListeners();
  }

  /// Saves the previewed mode and accent. A no-op without a preview.
  /// Returns whether the choice was actually written to the device, so
  /// the caller can say so instead of claiming a save that will not
  /// survive a restart.
  Future<bool> commitPreview() async {
    if (!hasPreview) return true;
    // The save is the later intent: a mode commit still waiting under
    // the cover must not land over it.
    _commitGeneration++;
    _accentCommitGeneration++;
    _queuedMode = null;
    _committedMode = mode;
    _committedAccent = accent;
    _previewMode = null;
    _previewAccent = null;
    notifyListeners();
    return _persist(mode: true, accent: true);
  }

  /// Drops the preview; the committed sheet comes back on screen.
  void discardPreview() {
    if (!hasPreview) return;
    _previewMode = null;
    _previewAccent = null;
    notifyListeners();
  }

  /// Flips between light and dark, committing at once. From system, the
  /// first tap lands on the opposite of what the platform is showing when
  /// the caller passes it as [platformBrightness]; without it, system
  /// toggles to dark (the old behaviour of the auth-screen moon).
  Future<void> toggle({Brightness? platformBrightness}) {
    final currentlyDark = switch (_queuedMode ?? mode) {
      ThemeMode.dark => true,
      ThemeMode.light => false,
      ThemeMode.system => platformBrightness == Brightness.dark,
    };
    return set(currentlyDark ? ThemeMode.light : ThemeMode.dark);
  }

  /// Runs a commit under the app's cover, when one is mounted.
  ///
  /// Set by [ThemeFlipLayer] at the root: the sheet of the old paper, the
  /// commit while it is up, then the lift. Absent in tests and on the
  /// configuration screen, where a commit simply happens.
  Future<void> Function(Future<void> Function() apply)? cover;

  Future<void> _underCover(Future<void> Function() apply) async {
    final run = cover;
    if (run == null) {
      await apply();
      return;
    }
    await run(apply);
  }

  /// Commits [mode] immediately (the drawer footer and the auth moon).
  /// An accent preview, if one is running, is left alone — only the
  /// mode half of the draft is resolved by this door.
  Future<void> set(ThemeMode mode) async {
    _queuedMode = mode;
    final generation = ++_commitGeneration;
    var applied = false;
    try {
      await _underCover(() async {
        applied = true;
        await _setNow(mode, generation);
      });
    } finally {
      // A cover that failed before applying must not leave the queued
      // target behind: toggle() bases itself on it, so a stuck queue
      // made every later tap flip from a sheet that never landed.
      if (!applied && generation == _commitGeneration) {
        _queuedMode = null;
      }
    }
  }

  Future<void> _setNow(ThemeMode mode, int generation) async {
    if (generation != _commitGeneration) return;
    _queuedMode = null;
    final hadPreview = _previewMode != null;
    _previewMode = null;
    if (mode == _committedMode) {
      if (hadPreview) notifyListeners();
      // An explicit choice is saved even when it matches the default,
      // so it survives a future default change.
      await _persist(mode: true);
      return;
    }
    _committedMode = mode;
    notifyListeners();
    await _persist(mode: true);
  }

  /// Commits [accent] immediately, leaving a mode preview alone.
  Future<void> setAccent(QsAccent accent) {
    final generation = ++_accentCommitGeneration;
    return _underCover(() => _setAccentNow(accent, generation));
  }

  Future<void> _setAccentNow(QsAccent accent, int generation) async {
    if (generation != _accentCommitGeneration) return;
    final hadPreview = _previewAccent != null;
    _previewAccent = null;
    if (accent == _committedAccent) {
      if (hadPreview) notifyListeners();
      await _persist(accent: true);
      return;
    }
    _committedAccent = accent;
    notifyListeners();
    await _persist(accent: true);
  }

  /// Writes run one at a time, in the order they were asked for. Two
  /// commits in quick succession each awaited the preferences store
  /// independently, so a slow first write could land after the second
  /// and resurrect the older sheet on the next launch. A queued write
  /// reads the committed values when it runs, so it can only ever
  /// write the newest choice, never a stale one.
  Future<void> _persistQueue = Future<void>.value();

  Future<bool> _persist({bool mode = false, bool accent = false}) {
    final result =
        _persistQueue.then((_) => _persistNow(mode: mode, accent: accent));
    _persistQueue = result.then<void>((_) {}, onError: (_) {});
    return result;
  }

  /// Writes the committed choice; false when the device refused, so the
  /// failure is the caller's to surface, never silently swallowed.
  Future<bool> _persistNow({bool mode = false, bool accent = false}) async {
    // A memory-only pref (storage unavailable at load, or the
    // configuration screen) wrote nothing: say so, so commitPreview's
    // caller warns instead of claiming a save that a restart undoes.
    if (!persists) return false;
    try {
      final prefs = await SharedPreferences.getInstance();
      var ok = true;
      if (mode) ok = await prefs.setString(_key, storeValue(_committedMode)) && ok;
      if (accent) {
        ok = await prefs.setString(_accentKey, _committedAccent.storageValue) && ok;
      }
      return ok;
    } catch (_) {
      return false;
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
