// Classrooms (Parity Pack 3, core): the list, the workspace snapshot,
// discussion messages and announcements, as the session function returns
// them. Parsers are fail-soft in the house style — a missing field reads
// as empty, never as the word "null".
//
// Roles are the web's: the creator is the teacher («المعلم»), a student
// row may carry `co-moderator` («مشرف مساعد»), everyone else is a
// student («طالب»). There is no rename/description/code-regenerate on
// the web, so there is none here either; settings are the two student
// permission toggles plus delete (creator) / leave (member).

String _text(dynamic value) => value is String ? value.trim() : '';

int _int(dynamic value) =>
    value is num ? value.round() : int.tryParse('${value ?? ''}') ?? 0;

DateTime? _date(dynamic value) =>
    value is String ? DateTime.tryParse(value) : null;

/// Canonical classroom role, fail-closed: only the server's two
/// privileged spellings keep their powers (case/space-insensitively, so
/// a real creator is never demoted by casing); anything unknown —
/// `admin`, `teacher`, a future role this build does not know — reads
/// as a plain student, never as privileged.
String _role(dynamic value) {
  final role = _text(value).toLowerCase();
  return role == 'creator' || role == 'co-moderator' ? role : 'student';
}

/// One classroom in «فصولي», with the member's own role in it.
class ClassroomSummary {
  const ClassroomSummary({
    required this.id,
    required this.name,
    required this.code,
    required this.createdBy,
    required this.creatorName,
    required this.myRole,
    required this.memberCount,
    this.allowStudentMessages = true,
    this.allowStudentMedia = true,
    this.createdAt,
  });

  final String id;
  final String name;

  /// The 6-character join code, as shared with students.
  final String code;
  final String createdBy;
  final String creatorName;

  /// creator | co-moderator | student — resolved server-side.
  final String myRole;
  final int memberCount;
  final bool allowStudentMessages;
  final bool allowStudentMedia;
  final DateTime? createdAt;

  bool get isCreator => myRole == 'creator';
  bool get isCoModerator => myRole == 'co-moderator';

  /// Whether the discussion composer is open to this member: the
  /// creator and a co-moderator always, a student while the teacher
  /// leaves student messages on (the web's rule, enforced again
  /// server-side on send).
  bool get canSendMessages =>
      isCreator || isCoModerator || allowStudentMessages;

  String get roleLabel => switch (myRole) {
        'creator' => 'المعلم',
        'co-moderator' => 'مشرف مساعد',
        _ => 'طالب',
      };

  factory ClassroomSummary.fromMap(Map<String, dynamic> map) =>
      ClassroomSummary(
        id: _text(map['id']),
        name: _text(map['name']),
        code: _text(map['code']),
        createdBy: _text(map['created_by']),
        creatorName: _text(map['creator_name']),
        myRole: _role(map['my_role']),
        memberCount: _int(map['member_count']),
        allowStudentMessages: map['allow_student_messages'] != false,
        allowStudentMedia: map['allow_student_media'] != false,
        createdAt: _date(map['created_at']),
      );

  ClassroomSummary copyWith({
    bool? allowStudentMessages,
    bool? allowStudentMedia,
    int? memberCount,
  }) =>
      ClassroomSummary(
        id: id,
        name: name,
        code: code,
        createdBy: createdBy,
        creatorName: creatorName,
        myRole: myRole,
        memberCount: memberCount ?? this.memberCount,
        allowStudentMessages: allowStudentMessages ?? this.allowStudentMessages,
        allowStudentMedia: allowStudentMedia ?? this.allowStudentMedia,
        createdAt: createdAt,
      );
}

/// One enrolled member. The creator is not a student row on the web;
/// the workspace payload lists them first with role `creator`.
class ClassroomMember {
  const ClassroomMember({
    required this.studentId,
    required this.name,
    required this.role,
    this.photoUrl = '',
    this.joinedAt,
    this.lastActive,
    this.completedQuizzes = 0,
    this.avgScore = 0,
    this.isMe = false,
  });

  final String studentId;
  final String name;

  /// creator | co-moderator | student.
  final String role;
  final String photoUrl;
  final DateTime? joinedAt;
  final DateTime? lastActive;
  final int completedQuizzes;
  final double avgScore;
  final bool isMe;

  String get roleLabel => switch (role) {
        'creator' => 'المعلم',
        'co-moderator' => 'مشرف مساعد',
        _ => 'طالب',
      };

  /// Presence from last_active, the web's thresholds: ≤5 min online,
  /// ≤30 away, otherwise offline. Null when the server never saw them.
  String? presenceLabel(DateTime now) {
    final active = lastActive;
    if (active == null) return null;
    final minutes = now.difference(active).inMinutes;
    if (minutes <= 5) return 'متصل الآن';
    if (minutes <= 30) return 'غير نشط';
    return 'غير متصل';
  }

  factory ClassroomMember.fromMap(Map<String, dynamic> map) => ClassroomMember(
        studentId: _text(map['student_id']),
        name: _text(map['student_name']),
        role: _role(map['role']),
        photoUrl: _text(map['student_photo']),
        joinedAt: _date(map['joined_at']),
        lastActive: _date(map['last_active']),
        completedQuizzes: _int(map['completed_quizzes']),
        avgScore: map['avg_score'] is num
            ? (map['avg_score'] as num).toDouble()
            : double.tryParse('${map['avg_score'] ?? ''}') ?? 0,
        isMe: map['is_me'] == true,
      );
}

/// One discussion message. [encryptedText] is the web wire format;
/// decryption happens on the device (classroom_crypto.dart) and the
/// plaintext never leaves it.
class ClassroomMessage {
  const ClassroomMessage({
    required this.id,
    required this.senderId,
    required this.senderName,
    required this.encryptedText,
    this.createdAt,
    this.isMine = false,
  });

  final String id;
  final String senderId;
  final String senderName;
  final String encryptedText;
  final DateTime? createdAt;
  final bool isMine;

  factory ClassroomMessage.fromMap(Map<String, dynamic> map) =>
      ClassroomMessage(
        id: _text(map['id']),
        senderId: _text(map['sender_id']),
        senderName: _text(map['sender_name']),
        encryptedText: map['encrypted_text'] is String
            ? map['encrypted_text'] as String
            : '',
        createdAt: _date(map['created_at']),
        isMine: map['is_mine'] == true,
      );
}

/// One announcement on the notices board, with its reaction counts.
/// The reaction set is the web's three: 👍 ❤️ 💡.
class ClassroomAnnouncement {
  const ClassroomAnnouncement({
    required this.id,
    required this.content,
    required this.priority,
    required this.postedByName,
    this.postedAt,
    this.reactions = const {},
  });

  final String id;
  final String content;

  /// general | important | urgent.
  final String priority;
  final String postedByName;
  final DateTime? postedAt;
  final Map<String, int> reactions;

  String get priorityLabel => switch (priority) {
        'urgent' => 'عاجل',
        'important' => 'مهم',
        _ => 'عام',
      };

  factory ClassroomAnnouncement.fromMap(Map<String, dynamic> map) {
    final raw = map['reactions'];
    return ClassroomAnnouncement(
      id: _text(map['id']),
      content: _text(map['content']),
      priority:
          _text(map['priority']).isEmpty ? 'general' : _text(map['priority']),
      postedByName: _text(map['posted_by_name']),
      postedAt: _date(map['posted_at']),
      reactions: raw is Map
          ? {
              for (final entry in raw.entries)
                '${entry.key}': _int(entry.value),
            }
          : const {},
    );
  }

  ClassroomAnnouncement withReactions(Map<String, int> next) =>
      ClassroomAnnouncement(
        id: id,
        content: content,
        priority: priority,
        postedByName: postedByName,
        postedAt: postedAt,
        reactions: next,
      );
}

/// The workspace one-shot: the classroom, its members, its
/// announcements and the counts the overview prints. The remaining
/// tabs (assignments, files, …) load their own data in the next pack;
/// their counts already ride along so the overview never guesses.
class ClassroomWorkspace {
  const ClassroomWorkspace({
    required this.classroom,
    required this.members,
    required this.announcements,
    required this.quizCount,
    required this.assignmentCount,
    required this.fileCount,
    required this.lessonCount,
  });

  final ClassroomSummary classroom;
  final List<ClassroomMember> members;
  final List<ClassroomAnnouncement> announcements;
  final int quizCount;
  final int assignmentCount;
  final int fileCount;
  final int lessonCount;

  /// Mean of the members' stored avg_score, students only — the web
  /// overview's «معدل درجات الفصل». Null when nobody has a score yet,
  /// so the tile can say so instead of printing a fake zero.
  double? get classAvgScore {
    final scored = members
        .where((member) => member.role != 'creator' && member.avgScore > 0)
        .toList(growable: false);
    if (scored.isEmpty) return null;
    return scored.fold<double>(0, (sum, member) => sum + member.avgScore) /
        scored.length;
  }

  factory ClassroomWorkspace.fromPayload(Map<String, dynamic> payload) {
    List<Map<String, dynamic>> maps(dynamic value) => value is List
        ? value
            .whereType<Map>()
            .map((item) => Map<String, dynamic>.from(item))
            .toList(growable: false)
        : const [];
    final counts = payload['counts'] is Map
        ? Map<String, dynamic>.from(payload['counts'] as Map)
        : const <String, dynamic>{};
    return ClassroomWorkspace(
      classroom: ClassroomSummary.fromMap(payload['classroom'] is Map
          ? Map<String, dynamic>.from(payload['classroom'] as Map)
          : const {}),
      members: maps(payload['members'])
          .map(ClassroomMember.fromMap)
          .where((member) => member.studentId.isNotEmpty)
          .toList(growable: false),
      announcements: maps(payload['announcements'])
          .map(ClassroomAnnouncement.fromMap)
          .where((announcement) => announcement.id.isNotEmpty)
          .toList(growable: false),
      quizCount: _int(counts['quizzes']),
      assignmentCount: _int(counts['assignments']),
      fileCount: _int(counts['files']),
      lessonCount: _int(counts['lessons']),
    );
  }
}

/// A page of discussion messages, oldest first, with whether older
/// ones exist behind the cursor.
class ClassroomMessagePage {
  const ClassroomMessagePage({required this.messages, required this.hasMore});

  final List<ClassroomMessage> messages;
  final bool hasMore;
}

// ---------------------------------------------------------------------------
// Workspace tabs (quizzes, assignments, challenges + season, files,
// attendance, grades, calendar, analytics, lessons). Same fail-soft
// parsing; the server already scoped every row to the member's role.
// ---------------------------------------------------------------------------

double _double(dynamic value) =>
    value is num ? value.toDouble() : double.tryParse('${value ?? ''}') ?? 0;

double? _doubleOrNull(dynamic value) => value == null ? null : _double(value);

List<Map<String, dynamic>> _maps(dynamic value) => value is List
    ? value
        .whereType<Map>()
        .map((item) => Map<String, dynamic>.from(item))
        .toList(growable: false)
    : const [];

/// One quiz linked to the class, with my best attempt on it.
class ClassroomQuiz {
  const ClassroomQuiz({
    required this.id,
    required this.title,
    this.description = '',
    this.category = '',
    this.questionCount = 0,
    this.timeLimit = 0,
    this.avgRating = 0,
    this.totalPlays = 0,
    this.creatorName = '',
    this.createdAt,
    this.myScore,
    this.myTotal,
    this.myAttempts = 0,
  });

  final String id;
  final String title;
  final String description;
  final String category;
  final int questionCount;

  /// Minutes; 0 is the web's «بلا وقت».
  final int timeLimit;
  final double avgRating;
  final int totalPlays;
  final String creatorName;
  final DateTime? createdAt;
  final int? myScore;
  final int? myTotal;
  final int myAttempts;

  bool get solvedByMe => myScore != null;

  factory ClassroomQuiz.fromMap(Map<String, dynamic> map) => ClassroomQuiz(
        id: _text(map['id']),
        title: _text(map['title']),
        description: _text(map['description']),
        category: _text(map['category']),
        questionCount: _int(map['question_count']),
        timeLimit: _int(map['time_limit']),
        avgRating: _double(map['avg_rating']),
        totalPlays: _int(map['total_plays']),
        creatorName: _text(map['creator_name']),
        createdAt: _date(map['created_at']),
        myScore: map['my_score'] == null ? null : _int(map['my_score']),
        myTotal: map['my_total'] == null ? null : _int(map['my_total']),
        myAttempts: _int(map['my_attempts']),
      );
}

/// One student's standing on one class quiz (teacher report).
class ClassroomQuizProgressRow {
  const ClassroomQuizProgressRow({
    required this.studentId,
    required this.studentName,
    required this.completed,
    this.score,
    this.totalQuestions,
    this.attemptsCount = 0,
  });

  final String studentId;
  final String studentName;
  final bool completed;
  final int? score;
  final int? totalQuestions;
  final int attemptsCount;

  factory ClassroomQuizProgressRow.fromMap(Map<String, dynamic> map) =>
      ClassroomQuizProgressRow(
        studentId: _text(map['student_id']),
        studentName: _text(map['student_name']),
        completed: map['completed'] == true,
        score: map['score'] == null ? null : _int(map['score']),
        totalQuestions: map['total_questions'] == null
            ? null
            : _int(map['total_questions']),
        attemptsCount: _int(map['attempts_count']),
      );
}

/// The quizzes tab one-shot: class quizzes, the teacher's per-quiz
/// progress (creator only) and own quizzes still assignable.
class ClassroomQuizzesData {
  const ClassroomQuizzesData({
    required this.quizzes,
    this.progress = const {},
    this.assignable = const [],
  });

  final List<ClassroomQuiz> quizzes;

  /// quizId -> per-student rows. Empty for students.
  final Map<String, List<ClassroomQuizProgressRow>> progress;
  final List<ClassroomQuiz> assignable;

  factory ClassroomQuizzesData.fromPayload(Map<String, dynamic> payload) {
    final progress = <String, List<ClassroomQuizProgressRow>>{};
    for (final entry in _maps(payload['progress'])) {
      final quizId = _text(entry['quiz_id']);
      if (quizId.isEmpty) continue;
      progress[quizId] = _maps(entry['rows'])
          .map(ClassroomQuizProgressRow.fromMap)
          .where((row) => row.studentId.isNotEmpty)
          .toList(growable: false);
    }
    return ClassroomQuizzesData(
      quizzes: _maps(payload['quizzes'])
          .map(ClassroomQuiz.fromMap)
          .where((quiz) => quiz.id.isNotEmpty)
          .toList(growable: false),
      progress: progress,
      assignable: _maps(payload['assignable'])
          .map(ClassroomQuiz.fromMap)
          .where((quiz) => quiz.id.isNotEmpty)
          .toList(growable: false),
    );
  }
}

/// One assignment (تكليف) with its due date and ceiling.
class ClassroomAssignment {
  const ClassroomAssignment({
    required this.id,
    required this.title,
    this.description = '',
    this.dueDate,
    this.maxPoints = 100,
    this.creatorName = '',
    this.createdAt,
  });

  final String id;
  final String title;
  final String description;

  /// Date only, as the web stores it.
  final DateTime? dueDate;
  final int maxPoints;
  final String creatorName;
  final DateTime? createdAt;

  /// Due state against [now]'s calendar day: overdue / today / soon /
  /// open. The web prints the date only; the phone words the state.
  String dueLabel(DateTime now) {
    final due = dueDate;
    if (due == null) return 'من غير ميعاد تسليم';
    final today = DateTime(now.year, now.month, now.day);
    final day = DateTime(due.year, due.month, due.day);
    final diff = day.difference(today).inDays;
    if (diff < 0) return 'فات ميعاده من ${-diff} يوم';
    if (diff == 0) return 'مستحق النهاردة';
    if (diff == 1) return 'مستحق بكرة';
    return 'مستحق بعد $diff يوم';
  }

  bool isOverdue(DateTime now) {
    final due = dueDate;
    if (due == null) return false;
    return DateTime(due.year, due.month, due.day)
        .isBefore(DateTime(now.year, now.month, now.day));
  }

  factory ClassroomAssignment.fromMap(Map<String, dynamic> map) =>
      ClassroomAssignment(
        id: _text(map['id']),
        title: _text(map['title']),
        description: _text(map['description']),
        dueDate: _date(map['due_date']),
        maxPoints: _int(map['max_points']) == 0 ? 100 : _int(map['max_points']),
        creatorName: _text(map['creator_name']),
        createdAt: _date(map['created_at']),
      );
}

/// One student's handed-in answer, with its grade once marked.
class ClassroomSubmission {
  const ClassroomSubmission({
    required this.id,
    required this.assignmentId,
    required this.studentId,
    required this.studentName,
    required this.content,
    this.submittedAt,
    this.grade,
    this.feedback = '',
    this.gradedAt,
  });

  final String id;
  final String assignmentId;
  final String studentId;
  final String studentName;
  final String content;
  final DateTime? submittedAt;
  final int? grade;
  final String feedback;
  final DateTime? gradedAt;

  bool get graded => grade != null;

  factory ClassroomSubmission.fromMap(Map<String, dynamic> map) =>
      ClassroomSubmission(
        id: _text(map['id']),
        assignmentId: _text(map['assignment_id']),
        studentId: _text(map['student_id']),
        studentName: _text(map['student_name']),
        content: map['content'] is String ? map['content'] as String : '',
        submittedAt: _date(map['submitted_at']),
        grade: map['grade'] == null ? null : _int(map['grade']),
        feedback: _text(map['feedback']),
        gradedAt: _date(map['graded_at']),
      );
}

/// Assignments plus the submissions this member may see (teacher: all,
/// student: own — scoped server-side).
class ClassroomAssignmentsData {
  const ClassroomAssignmentsData({
    required this.assignments,
    required this.submissions,
  });

  final List<ClassroomAssignment> assignments;
  final List<ClassroomSubmission> submissions;

  List<ClassroomSubmission> forAssignment(String assignmentId) => submissions
      .where((submission) => submission.assignmentId == assignmentId)
      .toList(growable: false);

  factory ClassroomAssignmentsData.fromPayload(Map<String, dynamic> payload) =>
      ClassroomAssignmentsData(
        assignments: _maps(payload['assignments'])
            .map(ClassroomAssignment.fromMap)
            .where((assignment) => assignment.id.isNotEmpty)
            .toList(growable: false),
        submissions: _maps(payload['submissions'])
            .map(ClassroomSubmission.fromMap)
            .where((submission) => submission.id.isNotEmpty)
            .toList(growable: false),
      );
}

/// One shared-file registry row. The web stores metadata only (no
/// storage object); [url] is set for link shares and opens directly.
class ClassroomSharedFile {
  const ClassroomSharedFile({
    required this.id,
    required this.name,
    required this.fileType,
    this.sharedByName = '',
    this.sizeBytes,
    this.url = '',
    this.sharedAt,
    this.isMine = false,
  });

  final String id;
  final String name;

  /// pdf | image | docx | link — the web's set.
  final String fileType;
  final String sharedByName;
  final int? sizeBytes;
  final String url;
  final DateTime? sharedAt;
  final bool isMine;

  bool get hasUrl => url.isNotEmpty;

  String get typeLabel => switch (fileType) {
        'pdf' => 'PDF',
        'image' => 'صورة',
        'docx' => 'مستند Word',
        _ => 'رابط',
      };

  String get sizeLabel {
    final size = sizeBytes;
    if (size == null || size <= 0) return '';
    if (size < 1024) return '$size بايت';
    if (size < 1024 * 1024) {
      return '${(size / 1024).toStringAsFixed(0)} كيلوبايت';
    }
    return '${(size / (1024 * 1024)).toStringAsFixed(1)} ميجابايت';
  }

  factory ClassroomSharedFile.fromMap(Map<String, dynamic> map) =>
      ClassroomSharedFile(
        id: _text(map['id']),
        name: _text(map['name']),
        fileType:
            _text(map['file_type']).isEmpty ? 'link' : _text(map['file_type']),
        sharedByName: _text(map['shared_by_name']),
        sizeBytes: map['size_bytes'] == null ? null : _int(map['size_bytes']),
        url: _text(map['url']),
        sharedAt: _date(map['shared_at']),
        isMine: map['is_mine'] == true,
      );
}

/// One attendance mark. Statuses are the web's four.
class ClassroomAttendanceRecord {
  const ClassroomAttendanceRecord({
    required this.studentId,
    required this.status,
    this.date,
    this.note = '',
  });

  final String studentId;

  /// present | late | absent | excused.
  final String status;
  final DateTime? date;
  final String note;

  static const statuses = ['present', 'late', 'excused', 'absent'];

  static String labelOf(String status) => switch (status) {
        'present' => 'حاضر',
        'late' => 'متأخر',
        'excused' => 'بعذر',
        'absent' => 'غائب',
        _ => status,
      };

  String get statusLabel => labelOf(status);

  factory ClassroomAttendanceRecord.fromMap(Map<String, dynamic> map) =>
      ClassroomAttendanceRecord(
        studentId: _text(map['student_id']),
        status: _text(map['status']),
        date: _date(map['attendance_date']),
        note: _text(map['note']),
      );
}

/// A day's register plus the month summary over the same scope.
class ClassroomAttendanceData {
  const ClassroomAttendanceData({
    required this.date,
    required this.records,
    required this.monthSummary,
    required this.monthRecords,
  });

  final DateTime date;
  final List<ClassroomAttendanceRecord> records;

  /// status -> count, for the month of [date].
  final Map<String, int> monthSummary;
  final int monthRecords;

  ClassroomAttendanceRecord? forStudent(String studentId) {
    for (final record in records) {
      if (record.studentId == studentId) return record;
    }
    return null;
  }

  factory ClassroomAttendanceData.fromPayload(Map<String, dynamic> payload) {
    final summary = payload['month_summary'] is Map
        ? Map<String, dynamic>.from(payload['month_summary'] as Map)
        : const <String, dynamic>{};
    return ClassroomAttendanceData(
      date: _date(payload['date']) ?? DateTime.now(),
      records: _maps(payload['records'])
          .map(ClassroomAttendanceRecord.fromMap)
          .where((record) => record.studentId.isNotEmpty)
          .toList(growable: false),
      monthSummary: {
        for (final status in ClassroomAttendanceRecord.statuses)
          status: _int(summary[status]),
      },
      monthRecords: _int(payload['month_records']),
    );
  }
}

/// One lesson video / live session link.
class ClassroomLesson {
  const ClassroomLesson({
    required this.id,
    required this.title,
    required this.videoUrl,
    this.description = '',
    this.creatorName = '',
    this.videoType = 'youtube',
    this.isLive = false,
    this.isPinned = false,
    this.viewCount = 0,
    this.createdAt,
  });

  final String id;
  final String title;
  final String videoUrl;
  final String description;
  final String creatorName;

  /// youtube | live — the web's set.
  final String videoType;
  final bool isLive;
  final bool isPinned;
  final int viewCount;
  final DateTime? createdAt;

  /// The YouTube id when the link is one (the web's extractor), else ''.
  String get youtubeId {
    final match = RegExp(
      r'(?:youtube\.com/(?:watch\?v=|embed/|shorts/|live/)|youtu\.be/)([A-Za-z0-9_-]{11})',
    ).firstMatch(videoUrl.trim());
    if (match != null) return match.group(1) ?? '';
    return RegExp(r'^[A-Za-z0-9_-]{11}$').hasMatch(videoUrl.trim())
        ? videoUrl.trim()
        : '';
  }

  String get thumbnailUrl => youtubeId.isEmpty
      ? ''
      : 'https://img.youtube.com/vi/$youtubeId/mqdefault.jpg';

  /// Where «افتح الحصة» goes: the watch page for a bare id, else the
  /// stored link itself.
  String get openUrl => youtubeId.isNotEmpty && !videoUrl.contains('://')
      ? 'https://www.youtube.com/watch?v=$youtubeId'
      : videoUrl;

  ClassroomLesson withViewCount(int next) => ClassroomLesson(
        id: id,
        title: title,
        videoUrl: videoUrl,
        description: description,
        creatorName: creatorName,
        videoType: videoType,
        isLive: isLive,
        isPinned: isPinned,
        viewCount: next,
        createdAt: createdAt,
      );

  factory ClassroomLesson.fromMap(Map<String, dynamic> map) => ClassroomLesson(
        id: _text(map['id']),
        title: _text(map['title']),
        videoUrl: _text(map['video_url']),
        description: _text(map['description']),
        creatorName: _text(map['creator_name']),
        videoType: _text(map['video_type']).isEmpty
            ? 'youtube'
            : _text(map['video_type']),
        isLive: map['is_live'] == true,
        isPinned: map['is_pinned'] == true,
        viewCount: _int(map['view_count']),
        createdAt: _date(map['created_at']),
      );
}

/// One collaborative class challenge. Progress is the class's; only my
/// own contribution is shown, never a peer ranking (the web's rule).
class ClassroomChallenge {
  const ClassroomChallenge({
    required this.id,
    required this.title,
    this.description = '',
    this.targetCount = 0,
    this.currentCount = 0,
    this.endsAt,
    this.completedAt,
    this.rewardPoints = 0,
    this.myContributions = 0,
    this.claimed = false,
  });

  final String id;
  final String title;
  final String description;
  final int targetCount;
  final int currentCount;
  final DateTime? endsAt;
  final DateTime? completedAt;
  final int rewardPoints;
  final int myContributions;
  final bool claimed;

  bool get completed => completedAt != null;
  int get remaining => (targetCount - currentCount).clamp(0, 1 << 30);
  double get fraction =>
      targetCount <= 0 ? 0 : (currentCount / targetCount).clamp(0, 1);

  factory ClassroomChallenge.fromMap(Map<String, dynamic> map) =>
      ClassroomChallenge(
        id: _text(map['id']),
        title: _text(map['title']),
        description: _text(map['description']),
        targetCount: _int(map['target_count']),
        currentCount: _int(map['current_count']),
        endsAt: _date(map['ends_at']),
        completedAt: _date(map['completed_at']),
        rewardPoints: _int(map['reward_points']),
        myContributions: _int(map['my_contributions']),
        claimed: map['claimed'] == true,
      );
}

/// One season reward choice (points / coins / badge).
class SeasonRewardChoice {
  const SeasonRewardChoice({
    required this.key,
    required this.type,
    this.amount = 0,
    this.requiredQuizzes = 0,
  });

  final String key;

  /// points | coins | badge.
  final String type;
  final int amount;
  final int requiredQuizzes;

  String get label => switch (type) {
        'points' => '$amount نقطة',
        'coins' => '$amount عملة',
        _ => 'شارة موسمية',
      };

  factory SeasonRewardChoice.fromMap(Map<String, dynamic> map) =>
      SeasonRewardChoice(
        key: _text(map['key']),
        type: _text(map['type']),
        amount: _int(map['amount']),
        requiredQuizzes: _int(map['required_quizzes']),
      );
}

/// The active learning season and my standing in it. No leaderboard —
/// the web season is explicitly rank-free.
class ActiveSeason {
  const ActiveSeason({
    required this.id,
    required this.name,
    this.description = '',
    this.endsAt,
    this.completedQuizzes = 0,
    this.choices = const [],
    this.claimedChoice = '',
  });

  final String id;
  final String name;
  final String description;
  final DateTime? endsAt;
  final int completedQuizzes;
  final List<SeasonRewardChoice> choices;
  final String claimedChoice;

  int get requiredQuizzes => choices.fold(
      1,
      (top, choice) =>
          choice.requiredQuizzes > top ? choice.requiredQuizzes : top);

  /// Null when no season is active — a real answer, not an error.
  static ActiveSeason? fromPayload(Map<String, dynamic> payload) {
    final season = payload['season'] is Map
        ? Map<String, dynamic>.from(payload['season'] as Map)
        : null;
    if (season == null || _text(season['id']).isEmpty) return null;
    return ActiveSeason(
      id: _text(season['id']),
      name: _text(season['name_ar']).isNotEmpty
          ? _text(season['name_ar'])
          : _text(season['name']),
      description: _text(season['description_ar']).isNotEmpty
          ? _text(season['description_ar'])
          : _text(season['description']),
      endsAt: _date(season['ends_at']),
      completedQuizzes: _int(payload['completed_quizzes']),
      choices: _maps(payload['choices'])
          .map(SeasonRewardChoice.fromMap)
          .where((choice) => choice.key.isNotEmpty)
          .toList(growable: false),
      claimedChoice: _text(payload['claimed_choice']),
    );
  }
}

/// One gradebook row.
class ClassroomGradeRow {
  const ClassroomGradeRow({
    required this.studentId,
    required this.studentName,
    this.avgScore = 0,
    this.completedQuizzes = 0,
    this.assignmentPoints = 0,
    this.assignmentMax = 0,
    this.gradedCount = 0,
    this.isMe = false,
  });

  final String studentId;
  final String studentName;
  final double avgScore;
  final int completedQuizzes;
  final int assignmentPoints;
  final int assignmentMax;
  final int gradedCount;
  final bool isMe;

  factory ClassroomGradeRow.fromMap(Map<String, dynamic> map) =>
      ClassroomGradeRow(
        studentId: _text(map['student_id']),
        studentName: _text(map['student_name']),
        avgScore: _double(map['avg_score']),
        completedQuizzes: _int(map['completed_quizzes']),
        assignmentPoints: _int(map['assignment_points']),
        assignmentMax: _int(map['assignment_max']),
        gradedCount: _int(map['graded_count']),
        isMe: map['is_me'] == true,
      );
}

/// My graded detail line in the gradebook's student view.
class ClassroomMyGrade {
  const ClassroomMyGrade({
    required this.assignmentId,
    required this.title,
    this.grade,
    this.maxPoints = 100,
    this.feedback = '',
    this.submittedAt,
  });

  final String assignmentId;
  final String title;
  final int? grade;
  final int maxPoints;
  final String feedback;
  final DateTime? submittedAt;

  factory ClassroomMyGrade.fromMap(Map<String, dynamic> map) =>
      ClassroomMyGrade(
        assignmentId: _text(map['assignment_id']),
        title: _text(map['title']),
        grade: map['grade'] == null ? null : _int(map['grade']),
        maxPoints: _int(map['max_points']) == 0 ? 100 : _int(map['max_points']),
        feedback: _text(map['feedback']),
        submittedAt: _date(map['submitted_at']),
      );
}

class ClassroomGradesData {
  const ClassroomGradesData({
    required this.rows,
    this.classAvgScore,
    this.myDetail = const [],
    this.assignmentCount = 0,
  });

  /// Teacher: every student. Student: only my row (server-scoped).
  final List<ClassroomGradeRow> rows;
  final double? classAvgScore;
  final List<ClassroomMyGrade> myDetail;
  final int assignmentCount;

  factory ClassroomGradesData.fromPayload(Map<String, dynamic> payload) =>
      ClassroomGradesData(
        rows: _maps(payload['rows'])
            .map(ClassroomGradeRow.fromMap)
            .where((row) => row.studentId.isNotEmpty)
            .toList(growable: false),
        classAvgScore: _doubleOrNull(payload['class_avg_score']),
        myDetail: _maps(payload['my_detail'])
            .map(ClassroomMyGrade.fromMap)
            .where((row) => row.assignmentId.isNotEmpty)
            .toList(growable: false),
        assignmentCount: _int(payload['assignment_count']),
      );
}

/// One real deadline on the class calendar.
class ClassroomCalendarEvent {
  const ClassroomCalendarEvent({
    required this.id,
    required this.kind,
    required this.title,
    required this.date,
    this.detail = '',
  });

  final String id;

  /// assignment | lesson | challenge.
  final String kind;
  final String title;
  final DateTime date;
  final String detail;

  String get kindLabel => switch (kind) {
        'assignment' => 'تكليف',
        'lesson' => 'حصة',
        _ => 'تحدي',
      };

  static ClassroomCalendarEvent? fromMap(Map<String, dynamic> map) {
    final date = _date(map['date']);
    if (date == null || _text(map['id']).isEmpty) return null;
    return ClassroomCalendarEvent(
      id: _text(map['id']),
      kind: _text(map['kind']),
      title: _text(map['title']),
      date: date,
      detail: _text(map['detail']),
    );
  }
}

/// Per-quiz analytics line.
class ClassroomQuizAnalytics {
  const ClassroomQuizAnalytics({
    required this.quizId,
    required this.title,
    this.solved = 0,
    this.attempts = 0,
    this.avgPercent,
  });

  final String quizId;
  final String title;
  final int solved;
  final int attempts;
  final double? avgPercent;

  factory ClassroomQuizAnalytics.fromMap(Map<String, dynamic> map) =>
      ClassroomQuizAnalytics(
        quizId: _text(map['quiz_id']),
        title: _text(map['title']),
        solved: _int(map['solved']),
        attempts: _int(map['attempts']),
        avgPercent: _doubleOrNull(map['avg_percent']),
      );
}

/// The analytics read model, aggregated server-side from real rows.
class ClassroomAnalytics {
  const ClassroomAnalytics({
    this.memberCount = 0,
    this.studentCount = 0,
    this.quizCount = 0,
    this.completionCount = 0,
    this.avgPercent,
    this.myAvgPercent,
    this.myCompletionCount = 0,
    this.passPercent,
    this.scoreBuckets = const [0, 0, 0, 0],
    this.weeklyCompletions = const [],
    this.perQuiz = const [],
    this.assignmentCount = 0,
    this.submittedCount = 0,
    this.gradedCount = 0,
    this.avgGradePercent,
    this.attendance30d = const {},
    this.topStudents = const [],
  });

  final int memberCount;
  final int studentCount;
  final int quizCount;
  final int completionCount;
  final double? avgPercent;
  final double? myAvgPercent;
  final int myCompletionCount;
  final double? passPercent;

  /// Attempts in <50 / 50–69 / 70–84 / 85–100 percent bands.
  final List<int> scoreBuckets;

  /// Completions per week, last eight weeks oldest first.
  final List<int> weeklyCompletions;
  final List<ClassroomQuizAnalytics> perQuiz;
  final int assignmentCount;
  final int submittedCount;
  final int gradedCount;
  final double? avgGradePercent;

  /// status -> count, last 30 days (teacher: class, student: mine).
  final Map<String, int> attendance30d;

  /// Teacher only; empty for students.
  final List<ClassroomGradeRow> topStudents;

  factory ClassroomAnalytics.fromPayload(Map<String, dynamic> payload) {
    final submissions = payload['submissions'] is Map
        ? Map<String, dynamic>.from(payload['submissions'] as Map)
        : const <String, dynamic>{};
    final attendance = payload['attendance_30d'] is Map
        ? Map<String, dynamic>.from(payload['attendance_30d'] as Map)
        : const <String, dynamic>{};
    List<int> ints(dynamic value) =>
        value is List ? value.map(_int).toList(growable: false) : const [];
    final buckets = ints(payload['score_buckets']);
    return ClassroomAnalytics(
      memberCount: _int(payload['member_count']),
      studentCount: _int(payload['student_count']),
      quizCount: _int(payload['quiz_count']),
      completionCount: _int(payload['completion_count']),
      avgPercent: _doubleOrNull(payload['avg_percent']),
      myAvgPercent: _doubleOrNull(payload['my_avg_percent']),
      myCompletionCount: _int(payload['my_completion_count']),
      passPercent: _doubleOrNull(payload['pass_percent']),
      scoreBuckets: buckets.length == 4 ? buckets : const [0, 0, 0, 0],
      weeklyCompletions: ints(payload['weekly_completions']),
      perQuiz: _maps(payload['per_quiz'])
          .map(ClassroomQuizAnalytics.fromMap)
          .where((row) => row.quizId.isNotEmpty)
          .toList(growable: false),
      assignmentCount: _int(payload['assignment_count']),
      submittedCount: _int(submissions['submitted']),
      gradedCount: _int(submissions['graded']),
      avgGradePercent: _doubleOrNull(submissions['avg_grade_percent']),
      attendance30d: {
        for (final status in ClassroomAttendanceRecord.statuses)
          status: _int(attendance[status]),
      },
      topStudents: _maps(payload['top_students'])
          .map((map) => ClassroomGradeRow(
                studentId: _text(map['student_name']),
                studentName: _text(map['student_name']),
                avgScore: _double(map['avg_score']),
                completedQuizzes: _int(map['completed_quizzes']),
              ))
          .where((row) => row.studentName.isNotEmpty)
          .toList(growable: false),
    );
  }
}
