// Parity Depth-3A payloads: Cosmo conversations/memory/search, mock exam,
// knowledge duel, analytics depth and the teacher view. Parsed defensively
// like the rest of the models — an older server that omits a field reads as
// empty, never as the word "null".

int _int(dynamic value) {
  if (value is int) return value;
  if (value is num) return value.round();
  return int.tryParse(value?.toString() ?? '') ?? 0;
}

double? _doubleOrNull(dynamic value) {
  if (value is num) return value.toDouble();
  return double.tryParse(value?.toString() ?? '');
}

String _text(dynamic value) => value is String ? value.trim() : '';

DateTime? _date(dynamic value) => DateTime.tryParse(_text(value));

List<Map<String, dynamic>> _maps(dynamic value) => value is List
    ? value
        .whereType<Map>()
        .map((item) => Map<String, dynamic>.from(item))
        .toList(growable: false)
    : const [];

/// One Cosmo conversation in the member's list (the web sidebar's row).
class CosmoConversation {
  const CosmoConversation({
    required this.id,
    required this.title,
    this.archivedAt,
    this.lastMessageAt,
    this.updatedAt,
  });

  final String id;
  final String title;
  final DateTime? archivedAt;
  final DateTime? lastMessageAt;
  final DateTime? updatedAt;

  bool get archived => archivedAt != null;

  CosmoConversation copyWith({String? title, bool? archived}) =>
      CosmoConversation(
        id: id,
        title: title ?? this.title,
        archivedAt:
            archived == null ? archivedAt : (archived ? DateTime.now() : null),
        lastMessageAt: lastMessageAt,
        updatedAt: updatedAt,
      );

  factory CosmoConversation.fromMap(Map<String, dynamic> map) =>
      CosmoConversation(
        id: _text(map['id']),
        title:
            _text(map['title']).isEmpty ? 'محادثة جديدة' : _text(map['title']),
        archivedAt: _date(map['archived_at']),
        lastMessageAt: _date(map['last_message_at']),
        updatedAt: _date(map['updated_at']),
      );
}

/// One hit from searching inside the member's Cosmo messages.
class CosmoSearchHit {
  const CosmoSearchHit({
    required this.conversationId,
    required this.title,
    required this.snippet,
    this.createdAt,
  });

  final String conversationId;
  final String title;
  final String snippet;
  final DateTime? createdAt;

  factory CosmoSearchHit.fromMap(Map<String, dynamic> map) => CosmoSearchHit(
        conversationId: _text(map['conversation_id']),
        title: _text(map['title']).isEmpty ? 'محادثة' : _text(map['title']),
        snippet: _text(map['snippet']),
        createdAt: _date(map['created_at']),
      );
}

/// Cosmo memory switches, the web's `cosmo_memory_settings` row. Defaults
/// match the web: off until the member turns it on.
class CosmoMemorySettings {
  const CosmoMemorySettings({
    this.enabled = false,
    this.autoCaptureEnabled = false,
    this.sensitiveCaptureDisabled = true,
    this.retentionDays,
  });

  final bool enabled;
  final bool autoCaptureEnabled;
  final bool sensitiveCaptureDisabled;
  final int? retentionDays;

  CosmoMemorySettings copyWith({
    bool? enabled,
    bool? autoCaptureEnabled,
    bool? sensitiveCaptureDisabled,
    int? retentionDays,
    bool clearRetention = false,
  }) =>
      CosmoMemorySettings(
        enabled: enabled ?? this.enabled,
        autoCaptureEnabled: autoCaptureEnabled ?? this.autoCaptureEnabled,
        sensitiveCaptureDisabled:
            sensitiveCaptureDisabled ?? this.sensitiveCaptureDisabled,
        retentionDays:
            clearRetention ? null : (retentionDays ?? this.retentionDays),
      );

  Map<String, dynamic> toPayload() => {
        'enabled': enabled,
        'auto_capture_enabled': autoCaptureEnabled,
        'sensitive_capture_disabled': sensitiveCaptureDisabled,
        'retention_days': retentionDays,
      };

  factory CosmoMemorySettings.fromMap(Map<String, dynamic> map) =>
      CosmoMemorySettings(
        enabled: map['enabled'] == true,
        autoCaptureEnabled: map['auto_capture_enabled'] == true,
        sensitiveCaptureDisabled: map['sensitive_capture_disabled'] != false,
        retentionDays:
            map['retention_days'] == null ? null : _int(map['retention_days']),
      );
}

/// One remembered fact Cosmo keeps about the member.
class CosmoMemoryItem {
  const CosmoMemoryItem({
    required this.id,
    required this.category,
    required this.content,
    this.updatedAt,
  });

  final String id;
  final String category;
  final String content;
  final DateTime? updatedAt;

  String get categoryLabel => switch (category) {
        'preference' => 'تفضيل',
        'goal' => 'هدف',
        'learning' => 'تعلم',
        'profile' => 'ملف شخصي',
        _ => 'عام',
      };

  factory CosmoMemoryItem.fromMap(Map<String, dynamic> map) => CosmoMemoryItem(
        id: _text(map['id']),
        category:
            _text(map['category']).isEmpty ? 'custom' : _text(map['category']),
        content: _text(map['content']),
        updatedAt: _date(map['updated_at']),
      );
}

/// One subject the mock exam can draw from (the web's SubjectOption).
class MockExamSubject {
  const MockExamSubject({
    required this.subject,
    required this.quizCount,
    required this.questionCount,
  });

  /// A quiz category, or the web's `__none__` for uncategorized.
  final String subject;
  final int quizCount;
  final int questionCount;

  String get label => subject == '__none__' ? 'عام' : subject;

  factory MockExamSubject.fromMap(Map<String, dynamic> map) => MockExamSubject(
        subject: _text(map['subject']),
        quizCount: _int(map['quiz_count']),
        questionCount: _int(map['question_count']),
      );
}

/// One dealt mock-exam question. No key rides with it; the correct index
/// arrives only in the scored review.
class MockExamQuestion {
  const MockExamQuestion({
    required this.key,
    required this.quizTitle,
    required this.text,
    required this.options,
  });

  final String key;
  final String quizTitle;
  final String text;
  final List<String> options;

  factory MockExamQuestion.fromMap(Map<String, dynamic> map) {
    final rawOptions = map['options'];
    return MockExamQuestion(
      key: _text(map['key']),
      quizTitle: _text(map['quiz_title']),
      text: _text(map['text']),
      options: rawOptions is List
          ? rawOptions
              .map((item) => item.toString().trim())
              .where((item) => item.isNotEmpty)
              .toList(growable: false)
          : const [],
    );
  }
}

/// A dealt exam: the server session plus its questions.
class MockExamSession {
  const MockExamSession({
    required this.sessionId,
    required this.subject,
    required this.questions,
  });

  final String sessionId;
  final String subject;
  final List<MockExamQuestion> questions;

  factory MockExamSession.fromPayload(Map<String, dynamic> payload) =>
      MockExamSession(
        sessionId: _text(payload['session_id']),
        subject: _text(payload['subject']),
        questions: _maps(payload['questions'])
            .map(MockExamQuestion.fromMap)
            .where((question) =>
                question.text.isNotEmpty && question.options.length >= 2)
            .toList(growable: false),
      );
}

/// One reviewed mock question after scoring.
class MockExamReviewItem {
  const MockExamReviewItem({
    required this.correct,
    required this.pickedIndex,
    required this.correctIndex,
    required this.explanation,
  });

  final bool correct;

  /// -1 when the question was left unanswered.
  final int pickedIndex;
  final int? correctIndex;
  final String explanation;

  factory MockExamReviewItem.fromMap(Map<String, dynamic> map) =>
      MockExamReviewItem(
        correct: map['correct'] == true,
        pickedIndex: _int(map['picked_index']),
        correctIndex:
            map['correct_index'] == null ? null : _int(map['correct_index']),
        explanation: _text(map['explanation']),
      );
}

/// The scored mock exam, the web's MockExamResult plus its review rows.
class MockExamResult {
  const MockExamResult({
    required this.total,
    required this.correct,
    required this.wrong,
    required this.unanswered,
    required this.percent,
    required this.review,
  });

  final int total;
  final int correct;
  final int wrong;
  final int unanswered;
  final int percent;
  final List<MockExamReviewItem> review;

  factory MockExamResult.fromMap(Map<String, dynamic> map) => MockExamResult(
        total: _int(map['total']),
        correct: _int(map['correct']),
        wrong: _int(map['wrong']),
        unanswered: _int(map['unanswered']),
        percent: _int(map['percent']).clamp(0, 100),
        review: _maps(map['review'])
            .map(MockExamReviewItem.fromMap)
            .toList(growable: false),
      );
}

/// The web mock exam's clock and sizing rules, kept identical:
/// one minute per question by default, count clamped to the pool and 100.
int mockExamDefaultMinutes(int count) => count < 1 ? 1 : count;

int mockExamClampCount(int requested, int available) {
  if (available <= 0) return 0;
  final capped = requested > 100 ? 100 : requested;
  return capped < 0 ? 0 : (capped > available ? available : capped);
}

String mockExamClock(int totalSeconds) {
  final seconds = totalSeconds < 0 ? 0 : totalSeconds;
  final minutes = seconds ~/ 60;
  final rest = seconds % 60;
  return '${minutes.toString().padLeft(2, '0')}:${rest.toString().padLeft(2, '0')}';
}

/// One round of a knowledge duel as the server deals it.
class DuelRound {
  const DuelRound({
    required this.sequence,
    required this.promptAr,
    required this.options,
  });

  final int sequence;
  final String promptAr;
  final List<String> options;

  factory DuelRound.fromMap(Map<String, dynamic> map) {
    final rawOptions = map['options'];
    return DuelRound(
      sequence: _int(map['sequence']),
      promptAr: _text(map['prompt_ar']).isNotEmpty
          ? _text(map['prompt_ar'])
          : _text(map['prompt_en']),
      options: rawOptions is List
          ? rawOptions
              .map((item) => item.toString().trim())
              .where((item) => item.isNotEmpty)
              .toList(growable: false)
          : const [],
    );
  }
}

/// The duel's state, polled while it runs. The opponent's score exists
/// only inside [result], which the server fills once both have finished.
class DuelState {
  const DuelState({
    required this.duelId,
    required this.status,
    required this.questionCount,
    required this.answeredCount,
    this.inviteCode,
    this.expiresAt,
    this.round,
    this.opponentJoined = false,
    this.opponentFinished = false,
    this.myScore,
    this.opponentScore,
    this.outcome,
  });

  final String duelId;

  /// waiting | active | completed | expired | cancelled
  final String status;
  final int questionCount;
  final int answeredCount;
  final String? inviteCode;
  final DateTime? expiresAt;
  final DuelRound? round;
  final bool opponentJoined;
  final bool opponentFinished;
  final int? myScore;
  final int? opponentScore;

  /// win | tie | loss, once completed.
  final String? outcome;

  bool get isWaiting => status == 'waiting';
  bool get isActive => status == 'active';
  bool get isCompleted => status == 'completed';
  bool get isExpired => status == 'expired' || status == 'cancelled';
  bool get iFinished => answeredCount >= questionCount && questionCount > 0;

  factory DuelState.fromPayload(Map<String, dynamic> payload) {
    final rawRound = payload['round'];
    final rawResult = payload['result'];
    final result =
        rawResult is Map ? Map<String, dynamic>.from(rawResult) : null;
    return DuelState(
      duelId: _text(payload['duel_id']),
      status: _text(payload['status']).isEmpty
          ? 'waiting'
          : _text(payload['status']),
      questionCount: _int(payload['question_count']) == 0
          ? 5
          : _int(payload['question_count']),
      answeredCount: _int(payload['answered_count']),
      inviteCode: _text(payload['invite_code']).isEmpty
          ? null
          : _text(payload['invite_code']),
      expiresAt: _date(payload['expires_at']),
      round: rawRound is Map
          ? DuelRound.fromMap(Map<String, dynamic>.from(rawRound))
          : null,
      opponentJoined: payload['opponent_joined'] == true,
      opponentFinished: payload['opponent_finished'] == true,
      myScore: result == null ? null : _int(result['my_score']),
      opponentScore: result == null ? null : _int(result['opponent_score']),
      outcome: result == null ? null : _text(result['outcome']),
    );
  }
}

/// Accuracy in one category over the member's saved attempts.
class AnalyticsCategory {
  const AnalyticsCategory({
    required this.category,
    required this.attempts,
    required this.accuracy,
    required this.questions,
  });

  final String category;
  final int attempts;
  final int accuracy;
  final int questions;

  factory AnalyticsCategory.fromMap(Map<String, dynamic> map) =>
      AnalyticsCategory(
        category:
            _text(map['category']).isEmpty ? 'عام' : _text(map['category']),
        attempts: _int(map['attempts']),
        accuracy: _int(map['accuracy']).clamp(0, 100),
        questions: _int(map['questions']),
      );
}

/// One row of the attempts table.
class AnalyticsAttempt {
  const AnalyticsAttempt({
    required this.quizId,
    required this.quizTitle,
    required this.category,
    required this.score,
    required this.totalQuestions,
    required this.percent,
    this.createdAt,
  });

  final String quizId;
  final String quizTitle;
  final String category;
  final int score;
  final int totalQuestions;
  final int percent;
  final DateTime? createdAt;

  factory AnalyticsAttempt.fromMap(Map<String, dynamic> map) =>
      AnalyticsAttempt(
        quizId: _text(map['quiz_id']),
        quizTitle: _text(map['quiz_title']).isEmpty
            ? 'اختبار'
            : _text(map['quiz_title']),
        category:
            _text(map['category']).isEmpty ? 'عام' : _text(map['category']),
        score: _int(map['score']),
        totalQuestions: _int(map['total_questions']),
        percent: _int(map['percent']).clamp(0, 100),
        createdAt: _date(map['created_at']),
      );
}

/// Category breakdown + attempts table in one payload.
class AnalyticsDepth {
  const AnalyticsDepth({required this.categories, required this.attempts});

  final List<AnalyticsCategory> categories;
  final List<AnalyticsAttempt> attempts;

  bool get hasData => attempts.isNotEmpty;

  factory AnalyticsDepth.fromPayload(Map<String, dynamic> payload) =>
      AnalyticsDepth(
        categories: _maps(payload['categories'])
            .map(AnalyticsCategory.fromMap)
            .toList(growable: false),
        attempts: _maps(payload['attempts'])
            .map(AnalyticsAttempt.fromMap)
            .toList(growable: false),
      );
}

/// One of the teacher's own quizzes in the picker.
class TeacherQuiz {
  const TeacherQuiz({
    required this.id,
    required this.title,
    required this.category,
    required this.classroomId,
    required this.totalPlays,
  });

  final String id;
  final String title;
  final String category;
  final String? classroomId;
  final int totalPlays;

  bool get inClassroom => classroomId != null && classroomId!.isNotEmpty;

  factory TeacherQuiz.fromMap(Map<String, dynamic> map) => TeacherQuiz(
        id: _text(map['id']),
        title: _text(map['title']).isEmpty ? 'اختبار' : _text(map['title']),
        category: _text(map['category']),
        classroomId: _text(map['classroom_id']).isEmpty
            ? null
            : _text(map['classroom_id']),
        totalPlays: _int(map['total_plays']),
      );
}

/// One student's progress on the teacher's quiz.
class TeacherStudentProgress {
  const TeacherStudentProgress({
    required this.studentId,
    required this.studentName,
    required this.completed,
    required this.attemptsCount,
    this.score,
    this.totalQuestions,
    this.percent,
    this.completedAt,
  });

  final String studentId;
  final String studentName;
  final bool completed;
  final int attemptsCount;
  final int? score;
  final int? totalQuestions;
  final int? percent;
  final DateTime? completedAt;

  factory TeacherStudentProgress.fromMap(Map<String, dynamic> map) =>
      TeacherStudentProgress(
        studentId: _text(map['student_id']),
        studentName: _text(map['student_name']).isEmpty
            ? 'طالب'
            : _text(map['student_name']),
        completed: map['completed'] == true,
        attemptsCount: _int(map['attempts_count']),
        score: map['score'] == null ? null : _int(map['score']),
        totalQuestions: map['total_questions'] == null
            ? null
            : _int(map['total_questions']),
        percent:
            map['percent'] == null ? null : _int(map['percent']).clamp(0, 100),
        completedAt: _date(map['completed_at']),
      );
}

/// The teacher view for one quiz: roster/takers plus the summary line.
class TeacherQuizProgress {
  const TeacherQuizProgress({
    required this.quizId,
    required this.quizTitle,
    required this.inClassroom,
    required this.students,
    required this.completedCount,
    required this.attemptsCount,
    this.averagePercent,
  });

  final String quizId;
  final String quizTitle;
  final bool inClassroom;
  final List<TeacherStudentProgress> students;
  final int completedCount;
  final int attemptsCount;
  final int? averagePercent;

  factory TeacherQuizProgress.fromPayload(Map<String, dynamic> payload) {
    final rawSummary = payload['summary'];
    final summary =
        rawSummary is Map ? Map<String, dynamic>.from(rawSummary) : const {};
    return TeacherQuizProgress(
      quizId: _text(payload['quiz_id']),
      quizTitle: _text(payload['quiz_title']),
      inClassroom: _text(payload['classroom_id']).isNotEmpty,
      students: _maps(payload['students'])
          .map(TeacherStudentProgress.fromMap)
          .toList(growable: false),
      completedCount: _int(summary['completed']),
      attemptsCount: _int(summary['attempts']),
      averagePercent: summary['average_percent'] == null
          ? null
          : _int(summary['average_percent']).clamp(0, 100),
    );
  }
}

/// Confidence as a percent label, when the server recorded one.
String? cosmoMemoryConfidenceLabel(double? confidence) {
  if (confidence == null) return null;
  final percent = (confidence.clamp(0, 1) * 100).round();
  return 'ثقة $percent%';
}

/// Parses a confidence value that may arrive as a string (numeric column).
double? cosmoMemoryConfidence(dynamic value) => _doubleOrNull(value);
