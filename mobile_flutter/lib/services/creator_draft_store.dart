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
      // A chosen cover is work the maker did: a cover-only draft
      // used to read as empty, so autosave deleted its slot and
      // closing the creator lost the cover.
      coverUrl.trim().isNotEmpty ||
      questions.any((question) {
        // A container where the text belongs is not content: its
        // "{...}" string form used to make an empty draft worth
        // offering back.
        final text = question['text'] ?? question['question'];
        return text is String && text.trim().isNotEmpty ||
            text is num && text.isFinite;
      });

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
    // A container where a scalar belongs reads as absent, never as its
    // `"{...}"` string form restored into the form.
    String scalarText(Object? value) => value is String
        ? value
        : value is num && value.isFinite
            ? value.toString()
            : '';
    // String numbers count; NaN/Infinity read as absent instead of
    // throwing in `.round()` while a draft is being restored.
    int scalarInt(Object? value) {
      final parsed = value is num
          ? value.toDouble()
          : double.tryParse(scalarText(value).trim());
      // Clamp before rounding: a huge-but-finite stored number
      // must not throw (or saturate) on its way to an int.
      return parsed == null || !parsed.isFinite
          ? 0
          : parsed.clamp(-1000000000, 1000000000).round();
    }

    final rawQuestions = map['questions'];
    var savedAt = DateTime.tryParse(scalarText(map['saved_at']).trim());
    if (savedAt == null) {
      // An epoch-milliseconds stamp (the other shape a stored copy
      // may carry) is still a stamp: reading it as no stamp deleted
      // the whole draft on load.
      final rawStamp = map['saved_at'];
      final epoch = rawStamp is num
          ? rawStamp.toDouble()
          : double.tryParse(scalarText(rawStamp).trim());
      if (epoch != null &&
          epoch.isFinite &&
          epoch > 946684800000 &&
          epoch < 4102444800000) {
        savedAt =
            DateTime.fromMillisecondsSinceEpoch(epoch.round(), isUtc: true);
      }
    }
    if (rawQuestions is! List || savedAt == null) return null;
    // A stamp far in the future (clock wound back) would label
    // the restore card with tomorrow; keep the draft, clamp the
    // label to now instead of dropping the member's writing.
    final now = DateTime.now();
    if (savedAt.isAfter(now.add(const Duration(days: 1)))) savedAt = now;
    final validQuestions = rawQuestions
        .whereType<Map>()
        .map((item) => <String, dynamic>{
              for (final entry in item.entries)
                if (entry.key is String) entry.key as String: entry.value,
            })
        .toList(growable: false);
    final previouslyDropped = scalarInt(map['dropped_question_count']);
    final category = scalarText(map['category']).trim();
    return CreatorDraft(
      title: scalarText(map['title']),
      description: scalarText(map['description']),
      category: category.isEmpty ? 'عام' : category,
      timeLimit: scalarInt(map['time_limit']).clamp(0, 86400),
      essayGradingMode:
          scalarText(map['essay_grading_mode']).trim().toLowerCase() == 'ai'
              ? 'ai'
              : 'manual',
      coverUrl: scalarText(map['cover_url']),
      questions: validQuestions.take(maxQuestions).toList(growable: false),
      savedAt: savedAt,
      // Capped: a corrupt count near a billion made the restore
      // notice claim questions that never existed.
      droppedQuestionCount: (previouslyDropped < 0
              ? 0
              : previouslyDropped > 100000
                  ? 100000
                  : previouslyDropped) +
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

  /// Every operation runs one at a time, in the order it was asked for,
  /// like ExtractionJobStore. Unserialized, an autosave still encoding
  /// while publish clears the slot could land its write after the clear
  /// and resurrect the just-published quiz as a draft.
  static Future<void> _chain = Future<void>.value();

  static Future<T> _serialized<T>(Future<T> Function() operation) {
    final run = _chain.then((_) => operation());
    _chain = run.then((_) {}, onError: (_) {});
    return run;
  }

  /// A question map made JSON-safe: non-finite doubles (a NaN score from
  /// a malformed extraction) become null and non-string keys are dropped,
  /// instead of `jsonEncode` throwing and the whole autosave being lost.
  static Object? _jsonSafe(Object? value, [int depth = 0]) {
    if (value is double && !value.isFinite) return null;
    // Depth-capped: a cyclic or absurdly nested question map (a
    // malformed worker payload) recursed until the autosave died
    // with a stack overflow and the whole draft was lost silently.
    if (depth > 24) return null;
    if (value is Map) {
      return <String, dynamic>{
        for (final entry in value.entries)
          if (entry.key is String)
            entry.key as String: _jsonSafe(entry.value, depth + 1),
      };
    }
    if (value is List) {
      return value
          .map((item) => _jsonSafe(item, depth + 1))
          .toList(growable: false);
    }
    if (value is Set) {
      return value
          .map((item) => _jsonSafe(item, depth + 1))
          .toList(growable: false);
    }
    // Anything else (a DateTime, a model object slipped into a
    // question map) would make jsonEncode throw and lose the whole
    // autosave; its text form at least keeps the draft restorable.
    if (value == null || value is String || value is bool || value is num) {
      return value;
    }
    return value.toString();
  }

  Future<void> save(CreatorDraft draft, {String memberId = ''}) =>
      _serialized(() => _save(draft, memberId: memberId));

  Future<void> _save(CreatorDraft draft, {String memberId = ''}) async {
    // No member, no slot: a draft written under a shared 'local' key
    // (uid momentarily null at creator open) would be invisible to
    // its owner later and visible to the next null-uid session.
    if (memberId.trim().isEmpty) return;
    // Autosave is best-effort: a storage or encoding failure must never
    // throw into the form the member is typing in.
    try {
      final prefs = await _prefs();
      if (prefs == null) return;
      if (!draft.hasContent) {
        await prefs.remove(keyFor(memberId));
        // A cleared form must not resurrect the legacy draft on the
        // next load.
        await prefs.remove(legacyKey);
        return;
      }
      var dropped = draft.droppedQuestionCount < 0
          ? 0
          : draft.droppedQuestionCount > 100000
              ? 100000
              : draft.droppedQuestionCount;
      // Cap at the creator's own limit on the way in, counted for
      // the restore notice, instead of storing (and re-encoding on
      // every autosave) questions restore would cut anyway.
      if (draft.questions.length > CreatorDraft.maxQuestions) {
        dropped += draft.questions.length - CreatorDraft.maxQuestions;
      }
      var questions = draft.questions
          .take(CreatorDraft.maxQuestions)
          .map((question) => _jsonSafe(question) as Map<String, dynamic>)
          .toList(growable: false);
      String encode() => jsonEncode(CreatorDraft(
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
      var encoded = encode();
      // Shed questions from the end (counted, so the restore notice
      // discloses them) until the draft fits; a draft whose text alone
      // busts the cap is not stored at all. Each pass prices the tail
      // questions once instead of re-encoding the whole draft per
      // dropped question (200 questions meant 200 megabyte encodes on
      // the typing thread).
      while (utf8.encode(encoded).length > maxStoredBytes &&
          questions.isNotEmpty) {
        var excess = utf8.encode(encoded).length - maxStoredBytes;
        var keep = questions.length;
        while (keep > 0 && excess > 0) {
          final tailBytes = utf8.encode(jsonEncode(questions[keep - 1])).length;
          // Removing the last question saves its bytes; each further
          // one also saves its separating comma.
          excess -= tailBytes + (keep == questions.length ? 0 : 1);
          keep--;
        }
        dropped += questions.length - keep;
        questions = questions.sublist(0, keep);
        encoded = encode();
      }
      if (utf8.encode(encoded).length > maxStoredBytes) {
        // The text alone busts the cap, so this form cannot be
        // autosaved. Remove the older draft it superseded: leaving
        // it would offer a stale version back as if it were the
        // current autosave.
        await prefs.remove(keyFor(memberId));
        return;
      }
      await prefs.setString(keyFor(memberId), encoded);
    } catch (_) {}
  }

  CreatorDraft? _decode(String? raw) {
    if (raw == null || raw.isEmpty) return null;
    // save() caps at maxStoredBytes; anything far beyond it is
    // corrupt/legacy and decoding it only janks the creator open.
    // _load deletes the slot when this returns null.
    if (raw.length > maxStoredBytes * 2) return null;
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

  Future<CreatorDraft?> load({String memberId = ''}) =>
      _serialized(() => _load(memberId: memberId));

  Future<CreatorDraft?> _load({String memberId = ''}) async {
    if (memberId.trim().isEmpty) return null;
    try {
      final prefs = await _prefs();
      if (prefs == null) return null;
      // The legacy slot is unowned: delete it unread, never claim it
      // for whoever happens to sign in next.
      if (prefs.containsKey(legacyKey)) await prefs.remove(legacyKey);
      final raw = prefs.getString(keyFor(memberId));
      final draft = _decode(raw);
      if (draft == null && raw != null && raw.isNotEmpty) {
        // Corrupt or content-less: delete it instead of re-decoding
        // (and re-failing) on every creator opening.
        await prefs.remove(keyFor(memberId));
      }
      return draft;
    } catch (_) {
      return null;
    }
  }

  Future<void> clear({String memberId = ''}) =>
      _serialized(() => _clear(memberId: memberId));

  Future<void> _clear({String memberId = ''}) async {
    try {
      final prefs = await _prefs();
      await prefs?.remove(keyFor(memberId));
      await prefs?.remove(legacyKey);
    } catch (_) {}
  }
}
