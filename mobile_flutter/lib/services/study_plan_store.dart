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
        plan = StudyPlan.fromJson(Map<String, dynamic>.from(rawPlan));
      } catch (_) {
        plan = null;
      }
    }
    List<dynamic> listOf(String key) =>
        json[key] is List ? json[key] as List : const [];
    final exam = json['exam'];
    final snapshotAt = json['snapshot_at'];
    return StudyHubState(
      minutesPerDay: json['minutes_per_day'] is num
          ? (json['minutes_per_day'] as num).round()
          : 60,
      examDateKey: exam is String && exam.isNotEmpty ? exam : null,
      plan: plan,
      doneItemIds: {
        for (final entry in listOf('done'))
          if (entry is String || entry is num) entry.toString(),
      },
      snapshotQuizzes: [
        for (final raw in listOf('snapshot_quizzes'))
          if (raw is Map) StudyQuizRef.fromJson(Map<String, dynamic>.from(raw)),
      ],
      snapshotErrorBankCount: json['snapshot_errors'] is num
          ? (json['snapshot_errors'] as num).round()
          : 0,
      snapshotCategoryStats: [
        for (final raw in listOf('snapshot_stats'))
          if (raw is Map)
            StudyCategoryStat.fromJson(Map<String, dynamic>.from(raw)),
      ],
      snapshotAt:
          snapshotAt is String ? DateTime.tryParse(snapshotAt) : null,
    );
  }
}

/// Reads/writes [StudyHubState] for one account. An empty uid reads as
/// "no account yet": nothing is loaded and nothing is saved, so one
/// member's plan can never surface under another's sign-in.
class StudyPlanStore {
  StudyPlanStore({SharedPreferences? prefs}) : _injectedPrefs = prefs;

  final SharedPreferences? _injectedPrefs;

  static String keyFor(String uid) => 'qs_study_plan_$uid';

  Future<SharedPreferences> _prefs() async =>
      _injectedPrefs ?? await SharedPreferences.getInstance();

  Future<StudyHubState> load(String uid) async {
    if (uid.trim().isEmpty) return const StudyHubState();
    try {
      final prefs = await _prefs();
      final raw = prefs.getString(keyFor(uid.trim()));
      if (raw == null || raw.isEmpty) return const StudyHubState();
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return const StudyHubState();
      return StudyHubState.fromJson(Map<String, dynamic>.from(decoded));
    } catch (_) {
      // A corrupt copy reads as a fresh hub, never as a crash; the
      // next save overwrites it.
      return const StudyHubState();
    }
  }

  Future<void> save(String uid, StudyHubState state) async {
    if (uid.trim().isEmpty) return;
    try {
      final prefs = await _prefs();
      await prefs.setString(keyFor(uid.trim()), jsonEncode(state.toJson()));
    } catch (_) {
      // Best-effort: the plan still lives in memory for this session.
    }
  }
}
