// Parity Depth-3B local stores: recent searches, explore filter memory
// and onboarding-tour progress. All device-local (shared_preferences),
// all fail-soft — a store that cannot be read behaves as empty, and a
// write that fails never blocks the action it was remembering.

import 'package:shared_preferences/shared_preferences.dart';

/// The global search sheet's recent queries, newest first, capped and
/// de-duplicated case-insensitively.
class RecentSearchesStore {
  const RecentSearchesStore();

  static const _key = 'qs_recent_searches_v1';
  static const int cap = 8;

  /// Pure merge, split out for tests: [query] moves to the front, older
  /// duplicates (any case) drop, the list caps at [cap].
  static List<String> merge(List<String> current, String query) {
    final trimmed = query.trim();
    if (trimmed.isEmpty) return current;
    final lowered = trimmed.toLowerCase();
    return [
      trimmed,
      ...current.where((item) => item.toLowerCase() != lowered),
    ].take(cap).toList(growable: false);
  }

  Future<List<String>> load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      return prefs.getStringList(_key) ?? const [];
    } catch (_) {
      return const [];
    }
  }

  Future<List<String>> remember(String query) async {
    final next = merge(await load(), query);
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setStringList(_key, next);
    } catch (_) {
      // Remembering is a courtesy; the search itself already happened.
    }
    return next;
  }

  Future<void> clear() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(_key);
    } catch (_) {
      // Nothing to clear is a fine outcome.
    }
  }
}

/// Explore's remembered sort + subject + tag. The web keeps these in the
/// URL; the phone has no URL, so they live here and the screen reopens
/// where the member left it.
class ExploreFilters {
  const ExploreFilters({
    this.sortName = 'newest',
    this.subject = '',
    this.tag = '',
  });

  final String sortName;
  final String subject;
  final String tag;

  ExploreFilters copyWith({String? sortName, String? subject, String? tag}) =>
      ExploreFilters(
        sortName: sortName ?? this.sortName,
        subject: subject ?? this.subject,
        tag: tag ?? this.tag,
      );
}

class ExploreFiltersStore {
  const ExploreFiltersStore();

  static const _sortKey = 'qs_explore_sort_v1';
  static const _subjectKey = 'qs_explore_subject_v1';
  static const _tagKey = 'qs_explore_tag_v1';

  Future<ExploreFilters> load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      return ExploreFilters(
        sortName: prefs.getString(_sortKey) ?? 'newest',
        subject: prefs.getString(_subjectKey) ?? '',
        tag: prefs.getString(_tagKey) ?? '',
      );
    } catch (_) {
      return const ExploreFilters();
    }
  }

  Future<void> save(ExploreFilters filters) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_sortKey, filters.sortName);
      await prefs.setString(_subjectKey, filters.subject);
      await prefs.setString(_tagKey, filters.tag);
    } catch (_) {
      // The filters still apply to this visit.
    }
  }
}

/// Onboarding-tour progress on this device. The server copy (the web
/// guide's intro tabs) is synced best-effort by the shell; this store is
/// what decides first-run on the phone, so a fresh install tours once
/// even before the server record can be read.
class TourProgressStore {
  const TourProgressStore();

  static const _doneKey = 'qs_app_tour_done_v1';
  static const _stepKey = 'qs_app_tour_step_v1';

  /// The guide tab id the server record carries for the app tour.
  static const String guideTab = 'app-tour';

  Future<bool> isDone() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      return prefs.getBool(_doneKey) ?? false;
    } catch (_) {
      return false;
    }
  }

  Future<int> savedStep() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      return prefs.getInt(_stepKey) ?? 0;
    } catch (_) {
      return 0;
    }
  }

  Future<void> saveStep(int step) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setInt(_stepKey, step);
    } catch (_) {
      // Resume position is a courtesy.
    }
  }

  Future<void> markDone() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(_doneKey, true);
      await prefs.remove(_stepKey);
    } catch (_) {
      // Worst case the tour offers itself once more.
    }
  }
}
