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

  bool get isEssay => type.toLowerCase() == 'essay';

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
      for (var index = 0; index < rawOptions.length && options.length < 8; index++) {
        final text = rawOptions[index].toString().trim();
        if (text.isEmpty) continue;
        options.add(text);
        originalPositions.add(index);
      }
    }
    final rawIndex = map['correctIndex'] ?? map['correct_index'];
    final parsedIndex = rawIndex is num
        ? rawIndex.round()
        : int.tryParse('${rawIndex ?? ''}');
    final answer =
        (map['correctAnswer'] ?? map['correct_answer'] ?? '').toString().trim();
    final byPosition =
        parsedIndex == null ? -1 : originalPositions.indexOf(parsedIndex);
    final byAnswer = answer.isEmpty ? -1 : options.indexOf(answer);
    final resolvedIndex = byPosition >= 0 &&
            (answer.isEmpty || options[byPosition] == answer)
        ? byPosition
        : byAnswer >= 0
            ? byAnswer
            : byPosition >= 0
                ? byPosition
                : null;
    return QuizQuestionModel(
      id: (map['id'] ?? '').toString().trim(),
      type: (map['type'] ?? map['questionType'] ?? 'mcq').toString().toLowerCase(),
      text: (map['question'] ?? map['questionText'] ?? map['text'] ?? '').toString().trim(),
      options: options,
      correctAnswer: answer,
      correctIndex: resolvedIndex,
      explanation: (map['explanation'] ?? '').toString().trim(),
      imageUrl: (map['imageUrl'] ?? map['image_url'] ?? '').toString().trim(),
      originalOptionIndexes: originalPositions,
    );
  }

  /// Whether [index] is the correct option. The index wins when the quiz has
  /// one; otherwise the stored answer text is compared, which is what the app
  /// created before this field existed.
  bool isCorrectOption(int index) {
    final key = correctIndex;
    if (key != null && key >= 0 && key < options.length) return index == key;
    if (correctAnswer.isEmpty) return false;
    return options[index] == correctAnswer;
  }

  Map<String, dynamic> toMap() => {
        'question': text,
        'options': options,
        'correctAnswer': correctAnswer,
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
                  Map<String, dynamic>.from(rawQuestions[index] as Map),
                ).withServerIndex(index),
          ]
            // A written question has no options by definition: it is kept, not
            // filtered out as malformed. Survivors keep their server position.
            .where((item) => item.text.isNotEmpty && (item.options.length >= 2 || item.isEssay))
            .toList(growable: false)
        : const <QuizQuestionModel>[];
    return QuizDetailModel(
      id: (map['id'] ?? '').toString(),
      title: (map['title'] ?? 'اختبار بدون اسم').toString(),
      description: (map['description'] ?? '').toString(),
      questions: questions,
      category: (map['category'] ?? 'عام').toString(),
      timeLimit: _intValue(map['time_limit'] ?? map['timeLimit']),
      creatorName: (map['creator_name'] ?? map['creatorName'] ?? '').toString(),
      totalPlays: _intValue(map['total_plays'] ?? map['totalPlays']),
      averageRating: _doubleValue(map['avg_rating'] ?? map['averageRating']),
      coverUrl: (map['cover_url'] ?? map['coverUrl'] ?? '').toString().trim(),
      essayGradingMode:
          (map['essay_grading_mode'] ?? map['essayGradingMode'] ?? 'manual')
                      .toString()
                      .toLowerCase() ==
                  'ai'
              ? 'ai'
              : 'manual',
    );
  }
}

int _intValue(dynamic value) {
  if (value is int) return value;
  if (value is num) return value.round();
  return int.tryParse(value?.toString() ?? '') ?? 0;
}

double _doubleValue(dynamic value) {
  if (value is num) return value.toDouble();
  return double.tryParse(value?.toString() ?? '') ?? 0;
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
      correctIndex != null || correctAnswer.isNotEmpty || explanation.isNotEmpty;

  factory QuizAnswerCheck.fromMap(Map<String, dynamic> map) {
    final rawIndex = map['correct_index'] ?? map['correctIndex'];
    final parsed =
        rawIndex is int ? rawIndex : int.tryParse('${rawIndex ?? ''}');
    return QuizAnswerCheck(
      correct: map['correct'] == true,
      correctIndex: parsed != null && parsed >= 0 ? parsed : null,
      correctAnswer:
          (map['correct_answer'] ?? map['correctAnswer'] ?? '').toString().trim(),
      explanation: (map['explanation'] ?? '').toString().trim(),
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

  bool get isEssay => type.toLowerCase() == 'essay';

  /// The key as an option position, or null when the server could not resolve
  /// one. Null is unknown, never "option 0".
  int? get keyIndex => correctIndex >= 0 ? correctIndex : null;

  factory QuizReviewItem.fromMap(Map<String, dynamic> map) => QuizReviewItem(
        position: _intValue(map['position']),
        type: (map['type'] ?? 'mcq').toString(),
        correctIndex: _intValue(map['correct_index']),
        correctAnswer: (map['correct_answer'] ?? '').toString().trim(),
        explanation: (map['explanation'] ?? '').toString().trim(),
      );
}

/// The review payload: what each question's answer was, after an attempt.
class QuizReviewModel {
  const QuizReviewModel({required this.quizId, required this.title, required this.items});

  final String quizId;
  final String title;
  final List<QuizReviewItem> items;

  factory QuizReviewModel.fromMap(Map<String, dynamic> map) {
    final raw = map['questions'];
    return QuizReviewModel(
      quizId: (map['quiz_id'] ?? '').toString(),
      title: (map['quiz_title'] ?? '').toString(),
      items: raw is List
          ? raw
              .whereType<Map>()
              .map((item) => QuizReviewItem.fromMap(Map<String, dynamic>.from(item)))
              .toList(growable: false)
          : const <QuizReviewItem>[],
    );
  }
}
