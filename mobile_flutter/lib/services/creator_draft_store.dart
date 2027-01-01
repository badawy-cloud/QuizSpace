import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

/// The creator's local autosave, mirroring the web's `quizCreatorDraft.ts`
/// semantics: the form being written survives the app closing, and opening
/// the creator again offers to restore it instead of silently replacing
/// the blank form. Local only — a draft is never published by existing.
class CreatorDraft {
  const CreatorDraft({
    required this.title,
    required this.description,
    required this.category,
    required this.timeLimit,
    required this.essayGradingMode,
    required this.coverUrl,
    required this.questions,
    required this.savedAt,
  });

  final String title;
  final String description;
  final String category;
  final int timeLimit;
  final String essayGradingMode;
  final String coverUrl;

  /// Question maps in the creator's wire shape (type/text/options/…),
  /// essays included with their model answers.
  final List<Map<String, dynamic>> questions;
  final DateTime savedAt;

  /// Worth offering back: something was actually written.
  bool get hasContent =>
      title.trim().isNotEmpty ||
      description.trim().isNotEmpty ||
      questions.any((question) =>
          (question['text'] ?? question['question'] ?? '')
              .toString()
              .trim()
              .isNotEmpty);

  Map<String, dynamic> toJson() => {
        'title': title,
        'description': description,
        'category': category,
        'time_limit': timeLimit,
        'essay_grading_mode': essayGradingMode,
        'cover_url': coverUrl,
        'questions': questions,
        'saved_at': savedAt.toIso8601String(),
      };

  static CreatorDraft? fromJson(Map<String, dynamic> map) {
    final rawQuestions = map['questions'];
    final savedAt = DateTime.tryParse((map['saved_at'] ?? '').toString());
    if (rawQuestions is! List || savedAt == null) return null;
    return CreatorDraft(
      title: (map['title'] ?? '').toString(),
      description: (map['description'] ?? '').toString(),
      category: (map['category'] ?? 'عام').toString(),
      timeLimit: map['time_limit'] is num
          ? (map['time_limit'] as num).round().clamp(0, 86400)
          : 0,
      essayGradingMode:
          (map['essay_grading_mode'] ?? 'manual').toString() == 'ai'
              ? 'ai'
              : 'manual',
      coverUrl: (map['cover_url'] ?? '').toString(),
      questions: rawQuestions
          .whereType<Map>()
          .map((item) => Map<String, dynamic>.from(item))
          .take(200)
          .toList(growable: false),
      savedAt: savedAt,
    );
  }
}

class CreatorDraftStore {
  const CreatorDraftStore();

  /// The pre-owner-scoping key: one slot for whoever held the phone, so a
  /// draft written by one account could be offered to the next account
  /// that opened the creator without a clean sign-out in between (a
  /// revoked session, an account switch). Kept only so [load] can claim
  /// a still-standing draft for the signed-in member once, then it is
  /// gone for good.
  static const legacyKey = 'qs_creator_draft_v1';

  /// Drafts live per member, like the stored extraction job: one member
  /// never resumes — or publishes — another member's unfinished quiz,
  /// and signing out and back in does not destroy your own draft.
  static const String keyPrefix = 'qs_creator_draft_v2.';

  String keyFor(String memberId) =>
      '$keyPrefix${memberId.trim().isEmpty ? 'local' : memberId.trim()}';

  Future<SharedPreferences?> _prefs() async {
    try {
      return await SharedPreferences.getInstance();
    } catch (_) {
      return null;
    }
  }

  Future<void> save(CreatorDraft draft, {String memberId = ''}) async {
    // No member, no slot: a draft written under a shared 'local' key
    // (uid momentarily null at creator open) would be invisible to
    // its owner later and visible to the next null-uid session.
    if (memberId.trim().isEmpty) return;
    final prefs = await _prefs();
    if (prefs == null) return;
    if (!draft.hasContent) {
      await prefs.remove(keyFor(memberId));
      // A cleared form must not resurrect the legacy draft on the
      // next load.
      await prefs.remove(legacyKey);
      return;
    }
    await prefs.setString(keyFor(memberId), jsonEncode(draft.toJson()));
  }

  CreatorDraft? _decode(String? raw) {
    if (raw == null || raw.isEmpty) return null;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return null;
      final draft = CreatorDraft.fromJson(Map<String, dynamic>.from(decoded));
      return draft != null && draft.hasContent ? draft : null;
    } catch (_) {
      // A corrupt draft is a blank form, not a crash.
      return null;
    }
  }

  Future<CreatorDraft?> load({String memberId = ''}) async {
    if (memberId.trim().isEmpty) return null;
    final prefs = await _prefs();
    if (prefs == null) return null;
    final own = _decode(prefs.getString(keyFor(memberId)));
    if (own != null) return own;
    // One-time claim of a draft saved before owner-scoping. Sign-out used
    // to clear that slot, so a draft still standing there belongs to the
    // account that never signed out — the one signed in now. Move it
    // under this member's key and delete the shared slot either way, so
    // it can never be offered to a second account.
    final legacyRaw = prefs.getString(legacyKey);
    if (legacyRaw == null) return null;
    await prefs.remove(legacyKey);
    final legacy = _decode(legacyRaw);
    if (legacy == null) return null;
    await prefs.setString(keyFor(memberId), legacyRaw);
    return legacy;
  }

  Future<void> clear({String memberId = ''}) async {
    final prefs = await _prefs();
    await prefs?.remove(keyFor(memberId));
    await prefs?.remove(legacyKey);
  }
}
