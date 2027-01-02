import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// The launcher-icon variants. [id] is the wire name shared with the
/// Android activity-aliases (`ic_launcher_<id>` resources, `.icon.<Name>`
/// components) and with the persisted preference — renaming one means
/// renaming it in the manifest, MainActivity and the icon generator too.
enum AppIconVariant {
  defaultIcon('default', 'الافتراضية'),
  winter('winter', 'الشتاء'),
  spring('spring', 'الربيع'),
  summer('summer', 'الصيف'),
  autumn('autumn', 'الخريف'),
  ramadan('ramadan', 'رمضان'),
  eidFitr('eid_fitr', 'عيد الفطر'),
  eidAdha('eid_adha', 'عيد الأضحى'),
  newYear('new_year', 'رأس السنة');

  const AppIconVariant(this.id, this.label);

  final String id;
  final String label;

  String get previewAsset => 'assets/app_icons/icon_$id.png';

  /// Tolerant like the other stored choices: case and padding from
  /// another writer must not read as the default icon.
  static AppIconVariant fromId(String? id) {
    final normalized = id?.trim().toLowerCase();
    return values.firstWhere(
      (variant) => variant.id == normalized,
      orElse: () => AppIconVariant.defaultIcon,
    );
  }
}

/// Which icon a date calls for, when the automatic mode is on.
///
/// Priority: New Year, then the two Eids, then Ramadan, then the season
/// (northern hemisphere — Egypt). The Hijri dates are the Umm al-Qura
/// expected dates; moon sighting can move an occasion by a day, which is
/// why each window opens a day early and the manual picker always wins.
/// The table covers 2026–2028; after that the seasons and New Year keep
/// working and the Hijri occasions simply stop matching until the table
/// is extended (one row per year, below).
abstract final class AppIconSchedule {
  /// (Ramadan begins, Eid al-Fitr, Eid al-Adha) per Gregorian year,
  /// Umm al-Qura expected dates.
  static final _hijri = <int, (DateTime, DateTime, DateTime)>{
    2026: (DateTime(2026, 2, 18), DateTime(2026, 3, 20), DateTime(2026, 5, 27)),
    2027: (DateTime(2027, 2, 8), DateTime(2027, 3, 9), DateTime(2027, 5, 16)),
    2028: (DateTime(2028, 1, 28), DateTime(2028, 2, 26), DateTime(2028, 5, 5)),
  };

  static AppIconVariant variantForDate(DateTime date) {
    final day = DateTime(date.year, date.month, date.day);
    bool within(DateTime start, int days) =>
        !day.isBefore(start) && day.isBefore(start.add(Duration(days: days)));

    // New Year: 30 Dec – 2 Jan, across the year boundary.
    if ((day.month == 12 && day.day >= 30) ||
        (day.month == 1 && day.day <= 2)) {
      return AppIconVariant.newYear;
    }
    final hijri = _hijri[day.year];
    if (hijri != null) {
      final (ramadan, eidFitr, eidAdha) = hijri;
      // Eid al-Fitr: the day itself plus two days of Eid, opening a day
      // early for sighting differences. Checked before Ramadan so the
      // Ramadan window (which runs up to it) hands over cleanly.
      if (within(eidFitr.subtract(const Duration(days: 1)), 4)) {
        return AppIconVariant.eidFitr;
      }
      // Eid al-Adha: from the Day of Arafah through the third day of
      // Tashreeq.
      if (within(eidAdha.subtract(const Duration(days: 1)), 5)) {
        return AppIconVariant.eidAdha;
      }
      // Ramadan: a day early through the eve of Eid al-Fitr.
      if (within(ramadan.subtract(const Duration(days: 1)),
          eidFitr.difference(ramadan).inDays)) {
        return AppIconVariant.ramadan;
      }
    }
    return switch (day.month) {
      12 || 1 || 2 => AppIconVariant.winter,
      3 || 4 || 5 => AppIconVariant.spring,
      6 || 7 || 8 => AppIconVariant.summer,
      _ => AppIconVariant.autumn,
    };
  }
}

/// Reads and switches the launcher icon through the native alias channel,
/// and remembers the choice on the device.
///
/// The persisted state is two keys: whether automatic mode is on, and the
/// last variant applied. Automatic mode is ON by default (Youssef,
/// 2026-12-20: «فعّل تلقائي إن الأيقونة تتغير») — only an explicit
/// stored false turns it off. Picking a variant by hand stores that
/// false, so a manual choice is never overridden on the next launch.
class AppIconService {
  AppIconService({MethodChannel? channel})
      : _channel = channel ?? const MethodChannel(channelName);

  static const channelName = 'io.quizspace.mobile/app-icon';
  static const _autoKey = 'app_icon_auto';
  static const _variantKey = 'app_icon_variant';

  /// The variant a deferred automatic switch may still be holding on
  /// the native side. The native pending switch is applied when the app
  /// leaves the screen and an immediate [selectManually] does not clear
  /// it, so without this record a manual pick made in the same session
  /// as a queued automatic switch was silently overridden on exit.
  /// While this key exists, every immediate switch re-points the
  /// pending one at itself (see [_repointPending]).
  static const _pendingKey = 'app_icon_pending';

  final MethodChannel _channel;

  /// Every icon mutation runs one at a time, across instances. Without
  /// this, the launch-time automatic switch and a manual pick in settings
  /// could interleave: the automatic one read «auto on», the member picked
  /// an icon by hand, and the deferred automatic switch then landed on
  /// top of the manual choice. Two quick manual picks could likewise
  /// persist in the opposite order to the one they were tapped in.
  static Future<void> _mutationQueue = Future<void>.value();

  Future<T> _serialized<T>(Future<T> Function() operation) {
    final result = _mutationQueue.then((_) => operation());
    _mutationQueue = result.then<void>((_) {}, onError: (_) {});
    return result;
  }

  Future<bool> autoEnabled() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      // Type-tolerant: a wrong-typed stored value made getBool throw,
      // and the catch below then read as «automatic on» — overriding a
      // manual choice whose off-switch was stored as e.g. the string
      // 'false' by another writer.
      return switch (prefs.get(_autoKey)) {
        final bool value => value,
        final String value => switch (value.trim().toLowerCase()) {
            'false' || '0' => false,
            'true' || '1' => true,
            _ => true,
          },
        final int value => value != 0,
        _ => true,
      };
    } catch (_) {
      return true;
    }
  }

  /// Re-points a possibly-queued deferred automatic switch at
  /// [variant], so it can no longer land on top of an immediate switch
  /// (a manual pick, or turning automatic mode off) when the app next
  /// leaves the screen. The native side clears the pending switch when
  /// [variant] is the alias this activity was started through and
  /// otherwise holds [variant] itself, which re-applies the icon
  /// already showing. Best-effort: the immediate switch has already
  /// landed, and refusing to record the member's choice over a failed
  /// re-point would lose more than it saves.
  Future<void> _repointPending(AppIconVariant variant) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (prefs.get(_pendingKey) == null) return;
      // Native first, record second, and only on acceptance: recording
      // first left the key claiming the pending switch already held
      // [variant] when the channel refused or threw, so nothing ever
      // re-pointed the still-queued automatic switch and it landed
      // over the manual choice on exit. A stale key after a successful
      // re-point only costs one harmless re-point later.
      final accepted = await _channel
          .invokeMethod<bool>('setAutoIcon', {'variant': variant.id});
      if (accepted == true) {
        await prefs.setString(_pendingKey, variant.id);
      }
    } catch (_) {}
  }

  /// The variant the launcher is showing now, asked from Android itself;
  /// falls back to the remembered choice when the channel cannot answer
  /// (tests, non-Android).
  Future<AppIconVariant> currentVariant() async {
    try {
      final id = await _channel.invokeMethod<String>('getCurrentIcon');
      // An id this build does not know is not the default icon; claiming
      // it was made the automatic switch «correct» a variant it could
      // not even name. Fall back to the remembered choice instead.
      final normalized = id?.trim().toLowerCase();
      if (normalized != null &&
          AppIconVariant.values.any((variant) => variant.id == normalized)) {
        return AppIconVariant.fromId(normalized);
      }
    } catch (_) {
      // Fall through to the remembered choice.
    }
    try {
      final prefs = await SharedPreferences.getInstance();
      final stored = prefs.get(_variantKey);
      return AppIconVariant.fromId(stored is String ? stored : null);
    } catch (_) {
      return AppIconVariant.defaultIcon;
    }
  }

  /// Switches the launcher icon. Returns false when Android refused or
  /// the channel is absent, so the UI can say so instead of pretending.
  Future<bool> _apply(AppIconVariant variant) async {
    try {
      final ok =
          await _channel.invokeMethod<bool>('setIcon', {'variant': variant.id});
      if (ok != true) return false;
    } catch (_) {
      return false;
    }
    // The icon has switched, so any deferred automatic switch still
    // queued from launch must not land over it on exit.
    await _repointPending(variant);
    // The variant is remembered only after Android accepted the switch,
    // and a failed write is reported, not dressed up as success.
    try {
      final prefs = await SharedPreferences.getInstance();
      return await prefs.setString(_variantKey, variant.id);
    } catch (_) {
      return false;
    }
  }

  /// A manual pick: applies [variant] and turns automatic mode off.
  /// Both halves must land; an icon that switched while automatic mode
  /// stayed on would be overridden on the next launch.
  Future<bool> selectManually(AppIconVariant variant) =>
      _serialized(() async {
        if (!await _apply(variant)) return false;
        return _setAuto(false);
      });

  /// Turns automatic mode on or off. Turning it on applies today's icon
  /// first and only then persists the mode, so a refused switch never
  /// leaves automatic mode claiming to be on; turning it off leaves the
  /// current icon where it is.
  Future<bool> setAuto(bool enabled, {DateTime? today}) =>
      _serialized(() async {
        if (!enabled) {
          final ok = await _setAuto(false);
          // Turning automatic mode off leaves the icon where it is —
          // including against a deferred switch queued at launch,
          // which would otherwise still land when the app exits.
          await _repointPending(await currentVariant());
          return ok;
        }
        if (!await _apply(
            AppIconSchedule.variantForDate(today ?? DateTime.now()))) {
          return false;
        }
        return _setAuto(true);
      });

  Future<bool> _setAuto(bool enabled) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      return await prefs.setBool(_autoKey, enabled);
    } catch (_) {
      return false;
    }
  }

  /// On launch: if automatic mode is on and the season or occasion has
  /// moved since the icon was last applied, ask for the switch. Silent and
  /// best-effort — the launcher icon must never delay or break a launch.
  ///
  /// It asks the native side for the *deferred* switch (`setAutoIcon`), not the
  /// immediate one. Switching the launcher icon disables the activity-alias the
  /// running activity was started through, and that finishes the activity: the
  /// app used to close itself about a second after its first frame on a fresh
  /// install, which is the first thing a new member saw. The native side applies
  /// the switch when the app next leaves the screen; a manual pick in settings
  /// still goes through [_apply] and changes at once.
  Future<void> applyAutoOnLaunch({DateTime? today}) =>
      _serialized(() async {
        try {
          if (!await autoEnabled()) {
            // Heal a re-point that failed last session: the deferred
            // automatic switch may still be queued natively over the
            // manual choice, and with automatic mode off nothing else
            // would ever re-point it before it lands on exit.
            try {
              final prefs = await SharedPreferences.getInstance();
              final pending = prefs.get(_pendingKey);
              if (pending != null) {
                final current = await currentVariant();
                if (pending != current.id) {
                  await _repointPending(current);
                }
              }
            } catch (_) {}
            return;
          }
          final wanted =
              AppIconSchedule.variantForDate(today ?? DateTime.now());
          if (wanted == await currentVariant()) {
            // Android is already showing it, so remembering it is true
            // now — this also heals a remembered choice left stale by a
            // deferred switch that landed after the last launch.
            try {
              final prefs = await SharedPreferences.getInstance();
              await prefs.setString(_variantKey, wanted.id);
              // A deferred switch queued for some other variant (its
              // session died before it landed) must not override the
              // icon that is already right when this session exits.
              if (prefs.get(_pendingKey) != null &&
                  prefs.get(_pendingKey) != wanted.id) {
                await _repointPending(wanted);
              }
            } catch (_) {}
            return;
          }
          // Deliberately NOT remembered here. The native side only
          // applies this switch when the app next leaves the screen; if
          // the process dies before that, the old icon is still showing
          // and the next launch must ask again. Recording it as applied
          // (as this used to) left the remembered choice claiming the
          // new icon while the launcher showed the old one, and any
          // launch where the native read failed then skipped the switch
          // for good. Once it has landed, the branch above records it.
          // Recorded before asking, so a manual pick later this
          // session knows a deferred switch may be queued even if
          // this call's answer is lost; a stale record only costs one
          // harmless re-point.
          try {
            final prefs = await SharedPreferences.getInstance();
            await prefs.setString(_pendingKey, wanted.id);
          } catch (_) {}
          await _channel
              .invokeMethod<bool>('setAutoIcon', {'variant': wanted.id});
        } catch (_) {}
      });
}
