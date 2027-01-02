// Persistence for «مذاكرتي»: the plan, the inputs that made it, the
// «خلصتها» ticks and a small snapshot of what it was built from, kept
// per account in SharedPreferences under `qs_study_plan_<uid>`.
//
// The snapshot is what lets the hub work offline: with no connection
// the saved plan still opens, ticks still save, and the plan can be
// regenerated from the last quizzes the server actually sent — the
// screen labels that state instead of pretending it is live.
import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import 'study_planner.dart';

/// What «مذاكرتي» remembers between launches for one account.
class StudyHubState {
  const StudyHubState({
    this.minutesPerDay = 60,
    this.examDateKey,
    this.plan,
    this.doneItemIds = const {},
    this.snapshotQuizzes = const [],
    this.snapshotErrorBankCount = 0,
    this.snapshotCategoryStats = const [],
    this.snapshotAt,
  });

  final int minutesPerDay;
  final String? examDateKey;
  final StudyPlan? plan;
  final Set<String> doneItemIds;

  /// The quizzes/counts the last successful load returned, so the plan
  /// can be rebuilt offline. Titles and subjects only — nothing here
  /// carries questions or answers.
  final List<StudyQuizRef> snapshotQuizzes;
  final int snapshotErrorBankCount;
  final List<StudyCategoryStat> snapshotCategoryStats;
  final DateTime? snapshotAt;

  bool get hasSnapshot => snapshotAt != null;

  StudyHubState copyWith({
    int? minutesPerDay,
    String? examDateKey,
    bool clearExamDate = false,
    StudyPlan? plan,
    Set<String>? doneItemIds,
    List<StudyQuizRef>? snapshotQuizzes,
    int? snapshotErrorBankCount,
    List<StudyCategoryStat>? snapshotCategoryStats,
    DateTime? snapshotAt,
  }) => StudyHubState(
    minutesPerDay: minutesPerDay ?? this.minutesPerDay,
    examDateKey: clearExamDate ? null : (examDateKey ?? this.examDateKey),
    plan: plan ?? this.plan,
    doneItemIds: doneItemIds ?? this.doneItemIds,
    snapshotQuizzes: snapshotQuizzes ?? this.snapshotQuizzes,
    snapshotErrorBankCount:
        snapshotErrorBankCount ?? this.snapshotErrorBankCount,
    snapshotCategoryStats: snapshotCategoryStats ?? this.snapshotCategoryStats,
    snapshotAt: snapshotAt ?? this.snapshotAt,
  );

  Map<String, dynamic> toJson() => {
    'minutes_per_day': minutesPerDay,
    'exam': examDateKey,
    'plan': plan?.toJson(),
    'done': doneItemIds.toList()..sort(),
    'snapshot_quizzes': [for (final quiz in snapshotQuizzes) quiz.toJson()],
    'snapshot_errors': snapshotErrorBankCount,
    'snapshot_stats': [for (final stat in snapshotCategoryStats) stat.toJson()],
    'snapshot_at': snapshotAt?.toIso8601String(),
  };

  factory StudyHubState.fromJson(Map<String, dynamic> json) {
    // Per-field salvage: one malformed field (a string where a list
    // belongs, a plan of the wrong shape) used to throw out of here
    // and wipe the whole saved hub — plan, ticks and snapshot alike.
    // Each field now stands or falls on its own.
    StudyPlan? plan;
    final rawPlan = json['plan'];
    if (rawPlan is Map) {
      try {
        final parsed = StudyPlan.fromJson(Map<String, dynamic>.from(rawPlan));
        // A week plan is at most a month of days; a stored plan far
        // beyond that is corrupt and would be drawn (and ticked
        // against) as if the planner made it.
        final itemCount =
            parsed.days.fold<int>(0, (sum, day) => sum + day.items.length);
        if (parsed.days.length <= 31 && itemCount <= 1000) plan = parsed;
      } catch (_) {
        plan = null;
      }
    }
    List<dynamic> listOf(String key) =>
        json[key] is List ? json[key] as List : const [];
    // String numbers count; NaN/Infinity/huge values clamp instead
    // of throwing in `.round()` and wiping the whole hub.
    int scalarInt(Object? value, int fallback, int min, int max) {
      final parsed = value is num
          ? value.toDouble()
          : double.tryParse(value?.toString().trim() ?? '');
      if (parsed == null || !parsed.isFinite) return fallback;
      return parsed.clamp(min, max).round();
    }

    final exam = json['exam'];
    final examKey = exam is String ? exam.trim() : '';
    final snapshotRaw = json['snapshot_at'];
    var snapshotAt = switch (snapshotRaw) {
      final num ms when ms.isFinite =>
        DateTime.fromMillisecondsSinceEpoch(ms.round()),
      final String text => DateTime.tryParse(text) ??
          switch (int.tryParse(text.trim())) {
            final int ms => DateTime.fromMillisecondsSinceEpoch(ms),
            null => null,
          },
      _ => null,
    };
    // A snapshot stamped far in the future cannot prove it is the
    // last copy; the quizzes may stay, but nothing may label them
    // as a snapshot from tomorrow.
    if (snapshotAt != null &&
        snapshotAt.isAfter(DateTime.now().add(const Duration(days: 1)))) {
      snapshotAt = null;
    }
    return StudyHubState(
      minutesPerDay: scalarInt(json['minutes_per_day'], 60, 5, 600),
      examDateKey:
          RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(examKey) ? examKey : null,
      plan: plan,
      doneItemIds: {
        for (final entry in listOf('done').take(2000))
          if ((entry is String || entry is num) &&
              entry.toString().trim().isNotEmpty)
            entry.toString(),
      },
      snapshotQuizzes: [
        for (final raw in listOf('snapshot_quizzes').take(500))
          if (raw is Map) StudyQuizRef.fromJson(Map<String, dynamic>.from(raw)),
      ],
      snapshotErrorBankCount:
          scalarInt(json['snapshot_errors'], 0, 0, 1000000),
      snapshotCategoryStats: [
        for (final raw in listOf('snapshot_stats').take(200))
          if (raw is Map)
            StudyCategoryStat.fromJson(Map<String, dynamic>.from(raw)),
      ],
      snapshotAt: snapshotAt,
    );
  }
}

/// Reads/writes [StudyHubState] for one account. An empty uid reads as
/// "no account yet": nothing is loaded and nothing is saved, so one
/// member's plan can never surface under another's sign-in.
class StudyPlanStore {
  StudyPlanStore({SharedPreferences? prefs}) : _injectedPrefs = prefs;

  final SharedPreferences? _injectedPrefs;

  static String keyFor(String uid) => 'qs_study_plan_${uid.trim()}';

  /// Ceiling on the stored hub. The snapshot is rebuildable from the
  /// next live load, so past this the snapshot lists are shed
  /// before the plan/ticks are ever put at risk.
  static const int maxStoredBytes = 1024 * 1024;

  Future<SharedPreferences> _prefs() async =>
      _injectedPrefs ?? await SharedPreferences.getInstance();

  /// Every operation runs one at a time, in the order it was asked
  /// for, like the draft/extraction stores. The hub persists with
  /// unawaited saves on every tick/regenerate; unserialized, an
  /// older state could land after a newer one and un-tick «خلصتها».
  static Future<void> _chain = Future<void>.value();

  static Future<T> _serialized<T>(Future<T> Function() operation) {
    final run = _chain.then((_) => operation());
    _chain = run.then((_) {}, onError: (_) {});
    return run;
  }

  Future<StudyHubState> load(String uid) => _serialized(() => _load(uid));

  Future<StudyHubState> _load(String uid) async {
    if (uid.trim().isEmpty) return const StudyHubState();
    try {
      final prefs = await _prefs();
      final raw = prefs.getString(keyFor(uid));
      if (raw == null || raw.isEmpty) return const StudyHubState();
      final decoded = jsonDecode(raw);
      if (decoded is! Map) {
        // Corrupt beyond salvage: delete it instead of re-decoding
        // (and re-failing) on every hub opening.
        await prefs.remove(keyFor(uid));
        return const StudyHubState();
      }
      return StudyHubState.fromJson(Map<String, dynamic>.from(decoded));
    } catch (_) {
      // A corrupt copy reads as a fresh hub, never as a crash; the
      // next save overwrites it.
      return const StudyHubState();
    }
  }

  Future<void> save(String uid, StudyHubState state) {
    if (uid.trim().isEmpty) return Future<void>.value();
    // Encode synchronously from the state as handed over; the
    // caller keeps mutating its copy while this save waits.
    final String encoded;
    try {
      var text = jsonEncode(state.toJson());
      if (utf8.encode(text).length > maxStoredBytes) {
        // Shed the rebuildable snapshot, keep plan/ticks/inputs.
        // snapshotAt goes too: nothing may label shed lists as a
        // snapshot the member can rebuild from.
        text = jsonEncode(StudyHubState(
          minutesPerDay: state.minutesPerDay,
          examDateKey: state.examDateKey,
          plan: state.plan,
          doneItemIds: state.doneItemIds,
        ).toJson());
      }
      encoded = text;
    } catch (_) {
      return Future<void>.value();
    }
    return _serialized(() async {
      try {
        final prefs = await _prefs();
        await prefs.setString(keyFor(uid), encoded);
      } catch (_) {
        // Best-effort: the plan still lives in memory for this session.
      }
    });
  }
}
