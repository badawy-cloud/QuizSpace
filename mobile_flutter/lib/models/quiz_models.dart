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

  bool get isEssay => type.trim().toLowerCase() == 'essay';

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
    final parsedIndex =
        _integralValue(map['correctIndex'] ?? map['correct_index']);
    final answer = _scalarText(map['correctAnswer'] ?? map['correct_answer']);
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
    final rawType =
        _scalarText(map['type'] ?? map['questionType']).toLowerCase();
    return QuizQuestionModel(
      id: _scalarText(map['id']),
      // Trimmed: " Essay " must still read as an essay, or the detail
      // filter drops a written question for having no options.
      type: rawType.isEmpty ? 'mcq' : rawType,
      text: _scalarText(map['question'] ?? map['questionText'] ?? map['text']),
      options: options,
      correctAnswer: answer,
      correctIndex: resolvedIndex,
      explanation: _scalarText(map['explanation']),
      imageUrl: _scalarText(map['imageUrl'] ?? map['image_url']),
      originalOptionIndexes: originalPositions,
    );
  }

  /// Whether [index] is the correct option. The index wins when the quiz has
  /// one; otherwise the stored answer text is compared, which is what the app
  /// created before this field existed.
  bool isCorrectOption(int index) {
    if (index < 0 || index >= options.length) return false;
    final key = correctIndex;
    if (key != null && key >= 0 && key < options.length) {
      // By the key option's text, as the offline pack judges: with
      // duplicate option texts the second copy is the same answer the
      // server grades by text, not a wrong pick.
      return options[index].trim() == options[key].trim();
    }
    if (correctAnswer.isEmpty) return false;
    return options[index].trim() == correctAnswer.trim();
  }

  Map<String, dynamic> toMap() => {
        if (id.isNotEmpty) 'id': id,
        'type': type,
        'question': text,
        'options': options,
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
    final title = _scalarText(map['title']);
    final category = _scalarText(map['category']);
    return QuizDetailModel(
      id: _scalarText(map['id']),
      title: title.isEmpty ? 'اختبار بدون اسم' : title,
      description: _scalarText(map['description']),
      questions: questions,
      category: category.isEmpty ? 'عام' : category,
      // The write path clamps minutes to 0..86400; a negative or huge
      // stored value must not read back as "no limit" by accident or
      // overflow the solve screen's seconds multiplication.
      timeLimit:
          _intValue(map['time_limit'] ?? map['timeLimit']).clamp(0, 86400),
      creatorName: _scalarText(map['creator_name'] ?? map['creatorName']),
      totalPlays:
          _intValue(map['total_plays'] ?? map['totalPlays']).clamp(0, 1 << 62),
      // A five-star average: NaN/Infinity and out-of-scale values are
      // payload corruption, and a huge one would dominate ranking.
      averageRating: _doubleValue(map['avg_rating'] ?? map['averageRating'])
          .clamp(0, 5)
          .toDouble(),
      coverUrl: _scalarText(map['cover_url'] ?? map['coverUrl']),
      essayGradingMode:
          _scalarText(map['essay_grading_mode'] ?? map['essayGradingMode'])
                      .toLowerCase() ==
                  'ai'
              ? 'ai'
              : 'manual',
    );
  }
}

/// Text from a scalar payload value; nulls and nested maps/lists are
/// blank, never their `toString()` ("null", "{...}") shown as content.
String _scalarText(dynamic value) {
  if (value is String) return value.trim();
  if (value is num && value.isFinite) return '$value';
  return '';
}

/// A map with string keys whatever the payload used, instead of
/// `Map<String, dynamic>.from` throwing on a non-string key.
Map<String, dynamic> _stringMap(Map<dynamic, dynamic> map) => {
      for (final entry in map.entries) '${entry.key}': entry.value,
    };

/// An exact integer from an int, an integral double (1.0), or a numeric
/// string ("1", "1.0"). Fractional, non-finite and out-of-int-range
/// values are null — an index must never be rounded onto a different
/// option, and NaN/Infinity must never reach `round()`/`toInt()`.
int? _integralValue(dynamic value) {
  if (value is int) return value;
  final parsed = value is num
      ? value.toDouble()
      : value is String
          ? double.tryParse(value.trim())
          : null;
  if (parsed == null || !parsed.isFinite) return null;
  if (parsed != parsed.truncateToDouble()) return null;
  if (parsed >= 9223372036854775808.0 || parsed < -9223372036854775808.0) {
    return null;
  }
  return parsed.toInt();
}

int _intValue(dynamic value) {
  final integral = _integralValue(value);
  if (integral != null) return integral;
  // Counts and limits may legitimately arrive fractional; rounding one
  // is harmless where rounding an index would not be. Non-finite and
  // huge values clamp instead of throwing or wrapping.
  final parsed = value is num
      ? value.toDouble()
      : value is String
          ? double.tryParse(value.trim())
          : null;
  if (parsed == null || !parsed.isFinite) return 0;
  if (parsed >= 9223372036854775808.0) return 9223372036854775807;
  if (parsed < -9223372036854775808.0) return -9223372036854775808;
  return parsed.round();
}

double _doubleValue(dynamic value) {
  final parsed = value is num
      ? value.toDouble()
      : value is String
          ? double.tryParse(value.trim())
          : null;
  return parsed != null && parsed.isFinite ? parsed : 0;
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
    final parsed = _integralValue(map['correct_index'] ?? map['correctIndex']);
    return QuizAnswerCheck(
      correct: map['correct'] == true,
      correctIndex: parsed != null && parsed >= 0 ? parsed : null,
      correctAnswer: _scalarText(map['correct_answer'] ?? map['correctAnswer']),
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

  bool get isEssay => type.trim().toLowerCase() == 'essay';

  /// The key as an option position, or null when the server could not resolve
  /// one. Null is unknown, never "option 0".
  int? get keyIndex => correctIndex >= 0 ? correctIndex : null;

  factory QuizReviewItem.fromMap(Map<String, dynamic> map) {
    final type = _scalarText(map['type']).toLowerCase();
    return QuizReviewItem(
      // An exact position or none: rounding 1.6 onto question 2 would
      // pin one question's key and verdict on its neighbour.
      position: _integralValue(map['position']) ?? 0,
      type: type.isEmpty ? 'mcq' : type,
      // Missing/invalid key stays unknown (-1). Defaulting it to 0
      // revealed option 0 as the answer and marked picks of it right.
      correctIndex:
          _integralValue(map['correct_index'] ?? map['correctIndex']) ?? -1,
      correctAnswer: _scalarText(map['correct_answer'] ?? map['correctAnswer']),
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
    return QuizReviewModel(
      quizId: _scalarText(map['quiz_id'] ?? map['quizId']),
      title: _scalarText(map['quiz_title'] ?? map['title']),
      items: raw is List
          ? raw
              .whereType<Map>()
              .map((item) => QuizReviewItem.fromMap(_stringMap(item)))
              .toList(growable: false)
          : const <QuizReviewItem>[],
    );
  }
}
