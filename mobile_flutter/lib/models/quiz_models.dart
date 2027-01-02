class QuizQuestionModel {
  const QuizQuestionModel({
    this.id = '',
    this.type = 'mcq',
    required this.text,
    required this.options,
    required this.correctAnswer,
    this.correctIndex,
    this.explanation = '',
    this.imageUrl = '',
    this.serverIndex,
    this.originalOptionIndexes = const [],
  });

  /// The question's own id, when the quiz was stored with one. Editing a quiz
  /// keeps it so the answer key stays on the same row.
  final String id;

  /// The server's question type. An essay has no options and no key, and it is
  /// a valid question: dropping it would play a different quiz from the one the
  /// maker wrote.
  final String type;

  bool get isEssay => _isEssayType(type);

  final String text;
  final List<String> options;
  final String correctAnswer;

  /// The answer key as an option position, when the quiz carries one. The site
  /// reads the same field, so preferring it keeps the app's feedback on the
  /// same option the web marks.
  final int? correctIndex;
  final String explanation;
  final String imageUrl;

  /// This question's position in the server's stored list. Malformed
  /// questions are filtered out locally, so the on-screen page and the
  /// server position differ whenever one was dropped; checks, essay keys
  /// and the submitted answers list must speak server positions.
  final int? serverIndex;

  /// Original position of each surviving option, parallel to [options]:
  /// blank options are compacted out locally but the server counts them.
  final List<int> originalOptionIndexes;

  int serverOptionIndex(int localIndex) =>
      localIndex >= 0 && localIndex < originalOptionIndexes.length
          ? originalOptionIndexes[localIndex]
          : localIndex;

  QuizQuestionModel withServerIndex(int index) => QuizQuestionModel(
        id: id,
        type: type,
        text: text,
        options: options,
        correctAnswer: correctAnswer,
        correctIndex: correctIndex,
        explanation: explanation,
        imageUrl: imageUrl,
        serverIndex: index,
        originalOptionIndexes: originalOptionIndexes,
      );

  factory QuizQuestionModel.fromMap(Map<String, dynamic> map) {
    final rawOptions = map['options'];
    // Blank options are compacted out; remember where each survivor sat,
    // because a stored correctIndex counts original positions and reading
    // it against the compacted list marks the wrong option whenever a
    // blank sat before the answer.
    final options = <String>[];
    final originalPositions = <int>[];
    if (rawOptions is List) {
      // No eight-option cap here: that is the creator card's limit, and
      // truncating a stored quiz past it can drop the correct option
      // itself, leaving a question nobody can answer right. Non-scalar
      // rows (null, a nested map) are blank, never the text "null".
      for (var index = 0; index < rawOptions.length; index++) {
        final text = _scalarText(rawOptions[index]);
        if (text.isEmpty) continue;
        options.add(text);
        originalPositions.add(index);
      }
    }
    // First *usable* alias wins: a blank/fractional camelCase field
    // must not shadow a valid snake_case one riding in the same row
    // (merged payloads carry both), or the key silently vanishes.
    final parsedIndex =
        _firstIntegral(map, const ['correctIndex', 'correct_index']);
    final answer = _firstScalar(map, const ['correctAnswer', 'correct_answer']);
    final byPosition =
        parsedIndex == null ? -1 : originalPositions.indexOf(parsedIndex);
    final byAnswer = answer.isEmpty ? -1 : options.indexOf(answer);
    final resolvedIndex =
        byPosition >= 0 && (answer.isEmpty || options[byPosition] == answer)
            ? byPosition
            : byAnswer >= 0
                ? byAnswer
                : byPosition >= 0
                    ? byPosition
                    : null;
    return QuizQuestionModel(
      id: _firstScalar(map, const ['id', 'question_id', 'questionId']),
      // Trimmed and alias-normalized: " Essay ", "open_ended" and a
      // blank `type` beside questionType:"essay" must still read as
      // an essay, or the detail filter drops a written question for
      // having no options.
      type: _questionType(map),
      text: _firstScalar(map, const ['question', 'questionText', 'text']),
      // Unmodifiable: the parsed paper is shared (solve screen,
      // review, creator draft); a caller mutating the list it was
      // handed must not rewrite the options under the key.
      options: List<String>.unmodifiable(options),
      correctAnswer: answer,
      correctIndex: resolvedIndex,
      explanation: _scalarText(map['explanation']),
      imageUrl: _firstScalar(map, const ['imageUrl', 'image_url']),
      originalOptionIndexes: List<int>.unmodifiable(originalPositions),
    );
  }

  /// Whether [index] is the correct option. A stored answer text
  /// that names one of the options wins over a disagreeing stored
  /// position — the server grades submitted texts, and the offline
  /// pack resolves the same disagreement that way, so judging by
  /// position here contradicted both whenever the two fields
  /// drifted apart. A position still judges when the answer text
  /// names no option (stale text, or none stored).
  bool isCorrectOption(int index) {
    if (index < 0 || index >= options.length) return false;
    final answer = correctAnswer.trim();
    if (answer.isNotEmpty && options.any((option) => option.trim() == answer)) {
      return options[index].trim() == answer;
    }
    final key = correctIndex;
    if (key != null && key >= 0 && key < options.length) {
      // By the key option's text, as the offline pack judges: with
      // duplicate option texts the second copy is the same answer the
      // server grades by text, not a wrong pick.
      return options[index].trim() == options[key].trim();
    }
    if (answer.isEmpty) return false;
    return options[index].trim() == answer;
  }

  Map<String, dynamic> toMap() => {
        if (id.isNotEmpty) 'id': id,
        'type': type,
        'question': text,
        // A copy: handing out the model's own list let a caller
        // editing the map rewrite the question it came from.
        'options': List<String>.of(options),
        'correctAnswer': correctAnswer,
        // The emitted options are the compacted list, so the local key
        // position is the one that names the same option in this map.
        // Dropping it (and the type/id) made a round trip turn an essay
        // into a keyless mcq and lose which duplicate copy was keyed.
        if (correctIndex != null) 'correctIndex': correctIndex,
        if (explanation.isNotEmpty) 'explanation': explanation,
        if (imageUrl.isNotEmpty) 'imageUrl': imageUrl,
      };
}

class QuizDetailModel {
  const QuizDetailModel({
    required this.id,
    required this.title,
    required this.description,
    required this.questions,
    required this.category,
    required this.timeLimit,
    required this.creatorName,
    required this.totalPlays,
    required this.averageRating,
    this.coverUrl = '',
    this.essayGradingMode = 'manual',
  });

  final String id;
  final String title;
  final String description;
  final List<QuizQuestionModel> questions;
  final String category;
  final int timeLimit;
  final String creatorName;
  final int totalPlays;
  final double averageRating;

  /// The quiz's own cover banner, when the creator uploaded one and the
  /// server carries the column. Empty draws the paper default.
  final String coverUrl;

  /// `manual` (creator grades essays) or `ai`, the web creator's choice.
  final String essayGradingMode;

  factory QuizDetailModel.fromMap(Map<String, dynamic> map) {
    final rawQuestions = map['questions'];
    final questions = rawQuestions is List
        ? [
            for (var index = 0; index < rawQuestions.length; index++)
              if (rawQuestions[index] is Map)
                QuizQuestionModel.fromMap(
                  _stringMap(rawQuestions[index] as Map),
                ).withServerIndex(index),
          ]
            // A written question has no options by definition: it is kept, not
            // filtered out as malformed. Survivors keep their server position.
            .where((item) =>
                item.text.isNotEmpty &&
                (item.options.length >= 2 || item.isEssay))
            .toList(growable: false)
        : const <QuizQuestionModel>[];
    // First usable alias, as on the question rows: a blank/NaN
    // snake_case field must not shadow the camelCase value (or the
    // reverse), while a real 0 still wins over the other alias.
    final timeLimit = _firstInt(map, const ['time_limit', 'timeLimit']) ?? 0;
    final totalPlays = _firstInt(map, const ['total_plays', 'totalPlays']) ?? 0;
    final averageRating =
        _firstDouble(map, const ['avg_rating', 'averageRating']) ?? 0;
    final gradingMode = _essayGradingMode(map);
    final title = _scalarText(map['title']);
    final category = _scalarText(map['category']);
    return QuizDetailModel(
      id: _scalarText(map['id']),
      title: title.isEmpty ? 'اختبار بدون اسم' : title,
      description: _scalarText(map['description']),
      questions: List<QuizQuestionModel>.unmodifiable(questions),
      category: category.isEmpty ? 'عام' : category,
      // The write path clamps minutes to 0..86400; a negative or huge
      // stored value must not read back as "no limit" by accident or
      // overflow the solve screen's seconds multiplication.
      timeLimit: timeLimit.clamp(0, 86400),
      creatorName: _firstScalar(map, const ['creator_name', 'creatorName']),
      totalPlays: totalPlays.clamp(0, 1 << 62),
      // A five-star average: NaN/Infinity and out-of-scale values are
      // payload corruption, and a huge one would dominate ranking.
      averageRating: averageRating.clamp(0, 5).toDouble(),
      coverUrl: _firstScalar(map, const ['cover_url', 'coverUrl']),
      essayGradingMode: gradingMode,
    );
  }
}

/// Text from a scalar payload value; nulls and nested maps/lists are
/// blank, never their `toString()` ("null", "{...}") shown as content.
/// Booleans are content (a true/false row stored as JSON booleans),
/// and an integral double reads in its integer form: options
/// [1.0, 2.0] beside correctAnswer 1 (or "1") named no matching
/// option while the double kept its ".0", so a right pick judged
/// wrong. String values are never rewritten — a stored "1.0"
/// option is the text the server grades by.
String _scalarText(dynamic value) {
  if (value is String) return value.trim();
  if (value is bool) return '$value';
  if (value is num && value.isFinite) {
    if (value is double &&
        value == value.truncateToDouble() &&
        value.abs() < 9007199254740992) {
      return '${value.toInt()}';
    }
    return '$value';
  }
  return '';
}

/// The first alias carrying usable text. A present-but-blank (or
/// non-scalar) first alias must not shadow a valid later one.
String _firstScalar(Map<String, dynamic> map, List<String> keys) {
  for (final key in keys) {
    final text = _scalarText(map[key]);
    if (text.isNotEmpty) return text;
  }
  return '';
}

/// Canonical question type. Worker/import rows spell the written
/// and true/false types several ways (the generator normalizes the
/// same set); an unrecognized spelling is kept as-is.
String _normalizedType(String raw) => switch (raw.trim().toLowerCase()) {
      'essay' ||
      'open' ||
      'open_ended' ||
      'open-ended' ||
      'short_answer' ||
      'short-answer' =>
        'essay',
      'tf' || 'true_false' || 'truefalse' || 'true-false' || 'boolean' => 'tf',
      final other => other,
    };

bool _isEssayType(String raw) => _normalizedType(raw) == 'essay';

/// A row's type across its aliases. An essay named by either alias
/// is an essay: judging a written question objectively because the
/// other alias said "mcq" (or was blank) is the harmful direction.
String _questionType(Map<String, dynamic> map) {
  final candidates = [
    _scalarText(map['type']),
    _scalarText(map['questionType']),
  ];
  if (candidates.any(_isEssayType)) return 'essay';
  for (final candidate in candidates) {
    if (candidate.isNotEmpty) return _normalizedType(candidate);
  }
  return 'mcq';
}

/// `ai`/`manual` from whichever alias carries a recognized value;
/// a blank or garbled first alias must not bury an `ai` second one.
String _essayGradingMode(Map<String, dynamic> map) {
  for (final key in const ['essay_grading_mode', 'essayGradingMode']) {
    final mode = _scalarText(map[key]).toLowerCase();
    if (mode == 'ai' || mode == 'manual') return mode;
  }
  return 'manual';
}

/// A map with string keys whatever the payload used, instead of
/// `Map<String, dynamic>.from` throwing on a non-string key.
Map<String, dynamic> _stringMap(Map<dynamic, dynamic> map) => {
      for (final entry in map.entries) '${entry.key}': entry.value,
    };

/// A number from a numeric string, Arabic-Indic digits included:
/// generated/imported rows write "١" and "٤٫٥" where a Western
/// payload writes "1" and "4.5", and `double.tryParse` reads the
/// Arabic forms as no number at all — the key, limit or rating
/// silently vanished. The Arabic decimal separator and thousands
/// separator ride along; nothing else is rewritten.
double? _parseNumberString(String raw) {
  final buffer = StringBuffer();
  for (final unit in raw.trim().codeUnits) {
    if (unit >= 0x660 && unit <= 0x669) {
      buffer.writeCharCode(0x30 + unit - 0x660);
    } else if (unit >= 0x6F0 && unit <= 0x6F9) {
      buffer.writeCharCode(0x30 + unit - 0x6F0);
    } else if (unit == 0x66B) {
      buffer.write('.');
    } else if (unit == 0x66C) {
      continue;
    } else if (unit == 0x2212) {
      buffer.write('-');
    } else {
      buffer.writeCharCode(unit);
    }
  }
  return double.tryParse(buffer.toString());
}

double? _numericValue(dynamic value) {
  final parsed = value is num
      ? value.toDouble()
      : value is String
          ? _parseNumberString(value)
          : null;
  return parsed != null && parsed.isFinite ? parsed : null;
}

/// An exact integer from an int, an integral double (1.0), or a numeric
/// string ("1", "1.0", "١"). Fractional, non-finite and out-of-int-range
/// values are null — an index must never be rounded onto a different
/// option, and NaN/Infinity must never reach `round()`/`toInt()`.
int? _integralValue(dynamic value) {
  if (value is int) return value;
  final parsed = _numericValue(value);
  if (parsed == null) return null;
  if (parsed != parsed.truncateToDouble()) return null;
  if (parsed >= 9223372036854775808.0 || parsed < -9223372036854775808.0) {
    return null;
  }
  return parsed.toInt();
}

/// The first alias carrying an exact integer; an invalid first
/// alias (fractional, NaN, text) does not shadow a valid second.
int? _firstIntegral(Map<String, dynamic> map, List<String> keys) {
  for (final key in keys) {
    final value = _integralValue(map[key]);
    if (value != null) return value;
  }
  return null;
}

/// A count/limit, or null when the value carries no number — the
/// distinction alias fallback needs, since a real 0 is usable
/// while a NaN first alias must yield to the second. Counts and
/// limits may legitimately arrive fractional; rounding one is
/// harmless where rounding an index would not be. Huge values
/// clamp instead of throwing or wrapping.
int? _tryIntValue(dynamic value) {
  final integral = _integralValue(value);
  if (integral != null) return integral;
  final parsed = _numericValue(value);
  if (parsed == null) return null;
  if (parsed >= 9223372036854775808.0) return 9223372036854775807;
  if (parsed < -9223372036854775808.0) return -9223372036854775808;
  return parsed.round();
}

int? _firstInt(Map<String, dynamic> map, List<String> keys) {
  for (final key in keys) {
    final value = _tryIntValue(map[key]);
    if (value != null) return value;
  }
  return null;
}

double? _firstDouble(Map<String, dynamic> map, List<String> keys) {
  for (final key in keys) {
    final value = _numericValue(map[key]);
    if (value != null) return value;
  }
  return null;
}

/// A verdict flag however the payload spelled it: JSON true, the
/// string "true"/"1", or the number 1. Anything else is not a
/// claim of correctness.
bool _boolValue(dynamic value) {
  if (value is bool) return value;
  if (value is num) return value == 1;
  if (value is String) {
    final text = value.trim().toLowerCase();
    return text == 'true' || text == '1';
  }
  return false;
}

/// The server's verdict on one committed answer, with the reveal that travels
/// with it.
///
/// The site's player reads the same object from `check_quiz_answer` (Dec 22):
/// right or wrong plus the position of the right option, its text and the
/// explanation, for the question the caller has just answered. The key still
/// never arrives as a set: one answer, for someone who has answered it, and the
/// per-actor check budget still bounds how far anyone can walk.
class QuizAnswerCheck {
  const QuizAnswerCheck({
    required this.correct,
    this.correctIndex,
    this.correctAnswer = '',
    this.explanation = '',
  });

  final bool correct;

  /// The right option's position, or null when the server could not resolve
  /// one. Null is unknown, never "option 0".
  final int? correctIndex;
  final String correctAnswer;
  final String explanation;

  /// Whether there is anything to show beside the verdict itself.
  bool get hasReveal =>
      correctIndex != null ||
      correctAnswer.isNotEmpty ||
      explanation.isNotEmpty;

  factory QuizAnswerCheck.fromMap(Map<String, dynamic> map) {
    final parsed = _firstIntegral(map, const ['correct_index', 'correctIndex']);
    return QuizAnswerCheck(
      // "true"/1 spellings are a correct verdict, not a wrong one:
      // reading only JSON true flipped a right answer to wrong
      // whenever the payload stringified its booleans.
      correct: _boolValue(map['correct']),
      correctIndex: parsed != null && parsed >= 0 ? parsed : null,
      correctAnswer:
          _firstScalar(map, const ['correct_answer', 'correctAnswer']),
      explanation: _scalarText(map['explanation']),
    );
  }
}

/// One question's entry in the site's review payload.
class QuizReviewItem {
  const QuizReviewItem({
    required this.position,
    required this.type,
    required this.correctIndex,
    required this.correctAnswer,
    required this.explanation,
  });

  /// 1-based, as the server sends it.
  final int position;
  final String type;
  final int correctIndex;
  final String correctAnswer;
  final String explanation;

  bool get isEssay => _isEssayType(type);

  /// The key as an option position, or null when the server could not resolve
  /// one. Null is unknown, never "option 0".
  int? get keyIndex => correctIndex >= 0 ? correctIndex : null;

  factory QuizReviewItem.fromMap(Map<String, dynamic> map) {
    return QuizReviewItem(
      // An exact position or none: rounding 1.6 onto question 2 would
      // pin one question's key and verdict on its neighbour.
      position: _integralValue(map['position']) ?? 0,
      type: _questionType(map),
      // Missing/invalid key stays unknown (-1). Defaulting it to 0
      // revealed option 0 as the answer and marked picks of it right.
      correctIndex:
          _firstIntegral(map, const ['correct_index', 'correctIndex']) ?? -1,
      correctAnswer:
          _firstScalar(map, const ['correct_answer', 'correctAnswer']),
      explanation: _scalarText(map['explanation']),
    );
  }
}

/// The review payload: what each question's answer was, after an attempt.
class QuizReviewModel {
  const QuizReviewModel(
      {required this.quizId, required this.title, required this.items});

  final String quizId;
  final String title;
  final List<QuizReviewItem> items;

  factory QuizReviewModel.fromMap(Map<String, dynamic> map) {
    final raw = map['questions'];
    // One row per position, first wins — the solve screen maps by
    // position and keeps the first, so a duplicated row carrying a
    // different key must not linger for another reader to pick up.
    // A row with no usable position names no question and drops
    // out instead of inflating the review with an unplaceable key.
    final items = <QuizReviewItem>[];
    if (raw is List) {
      final seenPositions = <int>{};
      for (final row in raw) {
        if (row is! Map) continue;
        final item = QuizReviewItem.fromMap(_stringMap(row));
        if (item.position < 1 || !seenPositions.add(item.position)) {
          continue;
        }
        items.add(item);
      }
    }
    return QuizReviewModel(
      quizId: _firstScalar(map, const ['quiz_id', 'quizId']),
      title: _firstScalar(map, const ['quiz_title', 'title']),
      items: List<QuizReviewItem>.unmodifiable(items),
    );
  }
}
