// Parity Depth-3B local stores: recent searches, explore filter memory
// and onboarding-tour progress. All device-local (shared_preferences),
// all fail-soft — a store that cannot be read behaves as empty, and a
// write that fails never blocks the action it was remembering.
//
// Every slot is keyed by the signed-in account. These used to be
// device-global: the next account on a shared phone inherited the
// previous one's searches and explore filters, and lost its own tour
// because the previous account had finished it. With no account
// settled (signed out, Firebase not ready) nothing is read or written
// — a courtesy memory is not worth leaking across accounts. The old
// device-global keys are deleted unread on first touch, never claimed.
import 'package:firebase_auth/firebase_auth.dart' as firebase;
import 'package:shared_preferences/shared_preferences.dart';

/// The signed-in uid, or '' when there is none to key by. [override]
/// is for tests; production reads Firebase like the profile store.
String _accountUid(String? override) {
  if (override != null) return override.trim();
  try {
    return firebase.FirebaseAuth.instance.currentUser?.uid ?? '';
  } catch (_) {
    return '';
  }
}

/// The global search sheet's recent queries, newest first, capped and
/// de-duplicated case-insensitively.
class RecentSearchesStore {
  const RecentSearchesStore({String? uid}) : _uid = uid;

  final String? _uid;

  static const _legacyKey = 'qs_recent_searches_v1';
  static const String keyPrefix = 'qs_recent_searches_v2.';
  static const int cap = 8;

  String? get _key {
    final uid = _accountUid(_uid);
    return uid.isEmpty ? null : '$keyPrefix$uid';
  }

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
    final key = _key;
    if (key == null) return const [];
    try {
      final prefs = await SharedPreferences.getInstance();
      if (prefs.containsKey(_legacyKey)) await prefs.remove(_legacyKey);
      return prefs.getStringList(key) ?? const [];
    } catch (_) {
      return const [];
    }
  }

  Future<List<String>> remember(String query) async {
    final next = merge(await load(), query);
    final key = _key;
    if (key == null) return next;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setStringList(key, next);
    } catch (_) {
      // Remembering is a courtesy; the search itself already happened.
    }
    return next;
  }

  Future<void> clear() async {
    final key = _key;
    if (key == null) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(key);
      await prefs.remove(_legacyKey);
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
  const ExploreFiltersStore({String? uid}) : _uid = uid;

  final String? _uid;

  static const _legacyKeys = [
    'qs_explore_sort_v1',
    'qs_explore_subject_v1',
    'qs_explore_tag_v1',
  ];
  static const String keyPrefix = 'qs_explore_filters_v2.';

  String? _keyFor(String part) {
    final uid = _accountUid(_uid);
    return uid.isEmpty ? null : '$keyPrefix$uid.$part';
  }

  Future<void> _dropLegacy(SharedPreferences prefs) async {
    for (final key in _legacyKeys) {
      if (prefs.containsKey(key)) await prefs.remove(key);
    }
  }

  Future<ExploreFilters> load() async {
    final sortKey = _keyFor('sort');
    if (sortKey == null) return const ExploreFilters();
    try {
      final prefs = await SharedPreferences.getInstance();
      await _dropLegacy(prefs);
      return ExploreFilters(
        sortName: prefs.getString(sortKey) ?? 'newest',
        subject: prefs.getString(_keyFor('subject')!) ?? '',
        tag: prefs.getString(_keyFor('tag')!) ?? '',
      );
    } catch (_) {
      return const ExploreFilters();
    }
  }

  Future<void> save(ExploreFilters filters) async {
    final sortKey = _keyFor('sort');
    if (sortKey == null) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      await _dropLegacy(prefs);
      await prefs.setString(sortKey, filters.sortName);
      await prefs.setString(_keyFor('subject')!, filters.subject);
      await prefs.setString(_keyFor('tag')!, filters.tag);
    } catch (_) {
      // The filters still apply to this visit.
    }
  }
}

/// Onboarding-tour progress for this account on this device. The server
/// copy (the web guide's intro tabs) is synced best-effort by the
/// shell; this store is what decides first-run on the phone, so a
/// fresh install tours once even before the server record can be
/// read — per account, so a second account still gets its own tour.
class TourProgressStore {
  const TourProgressStore({String? uid}) : _uid = uid;

  final String? _uid;

  static const _legacyKeys = ['qs_app_tour_done_v1', 'qs_app_tour_step_v1'];
  static const String keyPrefix = 'qs_app_tour_v2.';

  /// The guide tab id the server record carries for the app tour.
  static const String guideTab = 'app-tour';

  String? _keyFor(String part) {
    final uid = _accountUid(_uid);
    return uid.isEmpty ? null : '$keyPrefix$uid.$part';
  }

  Future<SharedPreferences?> _prefs() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      for (final key in _legacyKeys) {
        if (prefs.containsKey(key)) await prefs.remove(key);
      }
      return prefs;
    } catch (_) {
      return null;
    }
  }

  Future<bool> isDone() async {
    final key = _keyFor('done');
    if (key == null) return false;
    try {
      return (await _prefs())?.getBool(key) ?? false;
    } catch (_) {
      return false;
    }
  }

  Future<int> savedStep() async {
    final key = _keyFor('step');
    if (key == null) return 0;
    try {
      return (await _prefs())?.getInt(key) ?? 0;
    } catch (_) {
      return 0;
    }
  }

  Future<void> saveStep(int step) async {
    final key = _keyFor('step');
    if (key == null) return;
    try {
      await (await _prefs())?.setInt(key, step);
    } catch (_) {
      // Resume position is a courtesy.
    }
  }

  Future<void> markDone() async {
    final doneKey = _keyFor('done');
    if (doneKey == null) return;
    try {
      final prefs = await _prefs();
      await prefs?.setBool(doneKey, true);
      final stepKey = _keyFor('step');
      if (stepKey != null) await prefs?.remove(stepKey);
    } catch (_) {
      // Worst case the tour offers itself once more.
    }
  }
}
