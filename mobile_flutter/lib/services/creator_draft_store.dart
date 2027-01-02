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
    this.droppedQuestionCount = 0,
  });

  /// The most questions a restored draft carries — the creator's own cap.
  static const int maxQuestions = 200;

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

  /// Questions the stored draft held beyond [maxQuestions], cut on restore.
  /// The cut used to be silent: a 260-question draft came back as 200 with
  /// nothing said. Whoever offers the restore must disclose
  /// [truncationNotice] so the maker knows 60 questions did not come back.
  final int droppedQuestionCount;

  bool get wasTruncated => droppedQuestionCount > 0;

  /// The disclosure for a truncated restore, or null when nothing was cut.
  String? get truncationNotice => wasTruncated
      ? 'المسودة المحفوظة كان فيها ${questions.length + droppedQuestionCount} '
          'سؤال، واترجع أول ${questions.length} بس (الحد الأقصى '
          '$maxQuestions سؤال). باقي $droppedQuestionCount سؤال ما اترجعش.'
      : null;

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
        if (droppedQuestionCount > 0)
          'dropped_question_count': droppedQuestionCount,
        'saved_at': savedAt.toIso8601String(),
      };

  static CreatorDraft? fromJson(Map<String, dynamic> map) {
    final rawQuestions = map['questions'];
    final savedAt = DateTime.tryParse((map['saved_at'] ?? '').toString());
    if (rawQuestions is! List || savedAt == null) return null;
    final validQuestions = rawQuestions
        .whereType<Map>()
        .map((item) => Map<String, dynamic>.from(item))
        .toList(growable: false);
    final previouslyDropped = map['dropped_question_count'] is num
        ? (map['dropped_question_count'] as num).round()
        : 0;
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
      questions: validQuestions.take(maxQuestions).toList(growable: false),
      savedAt: savedAt,
      droppedQuestionCount: (previouslyDropped < 0 ? 0 : previouslyDropped) +
          (validQuestions.length > maxQuestions
              ? validQuestions.length - maxQuestions
              : 0),
    );
  }
}

class CreatorDraftStore {
  const CreatorDraftStore();

  /// The pre-owner-scoping key: one slot for whoever held the phone.
  /// It carries no owner, so whoever signs in next cannot be proven
  /// to be its writer — claiming it for them offered one account's
  /// unfinished quiz to the next. [load] deletes it unread instead.
  static const legacyKey = 'qs_creator_draft_v1';

  /// Ceiling on the stored draft. Question maps can carry pasted
  /// image data; an unbounded autosave bloats (and can wedge) the
  /// preferences file every other store shares.
  static const int maxStoredBytes = 1024 * 1024;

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
    var questions = draft.questions;
    var dropped = draft.droppedQuestionCount;
    var encoded = jsonEncode(draft.toJson());
    // Shed questions from the end (counted, so the restore notice
    // discloses them) until the draft fits; a draft whose text alone
    // busts the cap is not stored at all.
    while (
        utf8.encode(encoded).length > maxStoredBytes && questions.isNotEmpty) {
      questions = questions.sublist(0, questions.length - 1);
      dropped++;
      encoded = jsonEncode(CreatorDraft(
        title: draft.title,
        description: draft.description,
        category: draft.category,
        timeLimit: draft.timeLimit,
        essayGradingMode: draft.essayGradingMode,
        coverUrl: draft.coverUrl,
        questions: questions,
        savedAt: draft.savedAt,
        droppedQuestionCount: dropped,
      ).toJson());
    }
    if (utf8.encode(encoded).length > maxStoredBytes) return;
    await prefs.setString(keyFor(memberId), encoded);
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
    // The legacy slot is unowned: delete it unread, never claim it
    // for whoever happens to sign in next.
    if (prefs.containsKey(legacyKey)) await prefs.remove(legacyKey);
    return _decode(prefs.getString(keyFor(memberId)));
  }

  Future<void> clear({String memberId = ''}) async {
    final prefs = await _prefs();
    await prefs?.remove(keyFor(memberId));
    await prefs?.remove(legacyKey);
  }
}
