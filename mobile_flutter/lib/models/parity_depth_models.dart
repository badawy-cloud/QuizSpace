// Parity Depth-2 payloads: error bank, smart review, verification badges.
// Parsed defensively like the rest of the models — an older server that
// omits a field reads as empty, never as the word "null".

int _int(dynamic value) {
  if (value is int) return value;
  if (value is num) return value.round();
  return int.tryParse(value?.toString() ?? '') ?? 0;
}

double _double(dynamic value) {
  if (value is num) return value.toDouble();
  return double.tryParse(value?.toString() ?? '') ?? 0;
}

String _text(dynamic value) => value is String ? value.trim() : '';

/// One wrong question kept in the member's error bank (the web's
/// `quiz_error_bank` row). The question JSON carries text + options; the
/// correct answer is its own column, exactly as the web stores it.
class ErrorBankItem {
  const ErrorBankItem({
    required this.id,
    required this.quizId,
    required this.quizTitle,
    required this.questionId,
    required this.questionText,
    required this.options,
    required this.userAnswer,
    required this.correctAnswer,
    required this.mistakeCount,
    this.lastAttemptedAt,
    this.resolvedAt,
  });

  final String id;
  final String quizId;
  final String quizTitle;
  final String questionId;
  final String questionText;
  final List<String> options;
  final String userAnswer;
  final String correctAnswer;
  final int mistakeCount;
  final DateTime? lastAttemptedAt;
  final DateTime? resolvedAt;

  bool get resolved => resolvedAt != null;

  factory ErrorBankItem.fromMap(Map<String, dynamic> map) {
    final question = map['question'];
    final questionMap =
        question is Map ? Map<String, dynamic>.from(question) : const {};
    final rawOptions = questionMap['options'];
    return ErrorBankItem(
      id: _text(map['id']),
      quizId: _text(map['quiz_id']),
      quizTitle: _text(map['quiz_title']),
      questionId: _text(map['question_id']),
      questionText:
          _text(questionMap['text'] ?? questionMap['question']),
      options: rawOptions is List
          ? rawOptions
              .map((item) => item.toString().trim())
              .where((item) => item.isNotEmpty)
              .toList(growable: false)
          : const [],
      userAnswer: _text(map['user_answer']),
      correctAnswer: _text(map['correct_answer']),
      mistakeCount: _int(map['mistake_count']),
      lastAttemptedAt:
          DateTime.tryParse(_text(map['last_attempted_at'])),
      resolvedAt: DateTime.tryParse(_text(map['resolved_at'])),
    );
  }
}

/// One weakest-topic card from the smart review (60-day window).
class SmartReviewCard {
  const SmartReviewCard({
    required this.topic,
    required this.attempts,
    required this.accuracy,
    required this.quizIds,
    this.lastAttemptAt,
  });

  final String topic;
  final int attempts;

  /// Percent, 0–100, as the server rounds it.
  final double accuracy;
  final List<String> quizIds;
  final DateTime? lastAttemptAt;

  factory SmartReviewCard.fromMap(Map<String, dynamic> map) {
    final rawIds = map['quiz_ids'];
    return SmartReviewCard(
      topic: _text(map['topic']).isEmpty ? 'عام' : _text(map['topic']),
      attempts: _int(map['attempts']),
      accuracy: _double(map['accuracy']).clamp(0, 100),
      quizIds: rawIds is List
          ? rawIds.map((item) => item.toString()).toList(growable: false)
          : const [],
      lastAttemptAt: DateTime.tryParse(_text(map['last_attempt_at'])),
    );
  }
}

/// The smart-review payload: weakest topics plus the 28-day improvement.
class SmartReviewData {
  const SmartReviewData({
    required this.cards,
    required this.windowDays,
    required this.currentCompleted,
    required this.currentAccuracy,
    required this.previousCompleted,
    required this.previousAccuracy,
    required this.accuracyChange,
    required this.completionChange,
  });

  final List<SmartReviewCard> cards;
  final int windowDays;
  final int currentCompleted;
  final double currentAccuracy;
  final int previousCompleted;
  final double previousAccuracy;
  final double accuracyChange;
  final int completionChange;

  bool get hasData =>
      cards.isNotEmpty || currentCompleted > 0 || previousCompleted > 0;

  factory SmartReviewData.fromPayload(Map<String, dynamic> payload) {
    final smart = payload['smart_review'];
    final smartMap =
        smart is Map ? Map<String, dynamic>.from(smart) : const {};
    final improvement = payload['improvement'];
    final improvementMap = improvement is Map
        ? Map<String, dynamic>.from(improvement)
        : const {};
    Map<String, dynamic> period(String key) {
      final raw = improvementMap[key];
      return raw is Map ? Map<String, dynamic>.from(raw) : const {};
    }

    final rawCards = smartMap['cards'];
    final current = period('current_period');
    final previous = period('previous_period');
    return SmartReviewData(
      cards: rawCards is List
          ? rawCards
              .whereType<Map>()
              .map((item) =>
                  SmartReviewCard.fromMap(Map<String, dynamic>.from(item)))
              .toList(growable: false)
          : const [],
      windowDays: _int(smartMap['window_days']) == 0
          ? 60
          : _int(smartMap['window_days']),
      currentCompleted: _int(current['completed']),
      currentAccuracy: _double(current['accuracy']).clamp(0, 100),
      previousCompleted: _int(previous['completed']),
      previousAccuracy: _double(previous['accuracy']).clamp(0, 100),
      accuracyChange: _double(improvementMap['accuracy_change']),
      completionChange: _int(improvementMap['completion_change']),
    );
  }
}

/// One selectable verification badge from the catalog.
class VerificationBadgeOption {
  const VerificationBadgeOption({
    required this.id,
    required this.name,
    required this.nameAr,
    required this.imageUrl,
    required this.descriptionAr,
  });

  final String id;
  final String name;
  final String nameAr;
  final String imageUrl;
  final String descriptionAr;

  String get label => nameAr.isNotEmpty ? nameAr : name;

  factory VerificationBadgeOption.fromMap(Map<String, dynamic> map) =>
      VerificationBadgeOption(
        id: _text(map['id']),
        name: _text(map['name']),
        nameAr: _text(map['name_ar']),
        imageUrl: _text(map['image_url']),
        descriptionAr: _text(map['description_ar']),
      );
}

/// The badge picker payload: eligibility is the server's call (paid plan),
/// the catalog only arrives for an eligible account.
class VerificationBadgesResult {
  const VerificationBadgesResult({
    required this.eligible,
    required this.activeBadgeId,
    required this.badges,
  });

  final bool eligible;
  final String activeBadgeId;
  final List<VerificationBadgeOption> badges;

  factory VerificationBadgesResult.fromPayload(
      Map<String, dynamic> payload) {
    final raw = payload['badges'];
    return VerificationBadgesResult(
      eligible: payload['eligible'] == true,
      activeBadgeId: _text(payload['active_badge_id']),
      badges: raw is List
          ? raw
              .whereType<Map>()
              .map((item) => VerificationBadgeOption.fromMap(
                  Map<String, dynamic>.from(item)))
              .where((badge) => badge.id.isNotEmpty)
              .toList(growable: false)
          : const [],
    );
  }
}
