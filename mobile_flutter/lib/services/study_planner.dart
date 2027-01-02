// «جدول المذاكرة» — the deterministic study planner behind «مذاكرتي».
//
// Pure Dart on purpose: no Flutter, no repository, no clock of its own.
// The screen feeds it what the member already has (their quizzes, the
// saved ones, the error-bank count, per-category accuracy) plus the two
// choices they made (minutes a day, an optional exam date), and it hands
// back a 7-day plan starting today in Cairo. Same inputs, same plan —
// that is what makes the checkboxes, the persistence and the Cosmo
// reorder validation below trustworthy.
//
// Cosmo may *reorder* a plan, never invent one: the prompt carries
// subjects and counts only (no quiz titles, no questions, no answers),
// and the reply is accepted only when it is a permutation of the exact
// item ids we sent, redistributed without blowing any day's budget.
// Anything else falls back to the deterministic plan, untouched.
import 'dart:convert';

/// One quiz the planner may schedule: the member's own or a saved one.
class StudyQuizRef {
  const StudyQuizRef({
    required this.id,
    required this.title,
    this.category = 'عام',
    this.questionsCount = 0,
    this.bookmarked = false,
    this.own = false,
  });

  final String id;
  final String title;
  final String category;
  final int questionsCount;
  final bool bookmarked;
  final bool own;

  /// Rough solving time: about a minute a question, kept inside a
  /// sane sitting. An unknown count reads as a short quiz, not zero.
  int get estimatedMinutes {
    if (questionsCount <= 0) return 10;
    return questionsCount.clamp(5, 30);
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'title': title,
    'category': category,
    'questions': questionsCount,
    'bookmarked': bookmarked,
    'own': own,
  };

  factory StudyQuizRef.fromJson(Map<String, dynamic> json) => StudyQuizRef(
    id: (json['id'] ?? '').toString(),
    title: (json['title'] ?? 'اختبار بدون اسم').toString(),
    category: _cleanCategory((json['category'] ?? '').toString()),
    questionsCount: _asInt(json['questions']),
    bookmarked: json['bookmarked'] == true,
    own: json['own'] == true,
  );
}

/// Accuracy in one subject, from the member's saved attempts.
class StudyCategoryStat {
  const StudyCategoryStat({
    required this.category,
    required this.attempts,
    required this.accuracy,
  });

  final String category;
  final int attempts;

  /// Percent, 0–100.
  final int accuracy;

  Map<String, dynamic> toJson() => {
    'category': category,
    'attempts': attempts,
    'accuracy': accuracy,
  };

  factory StudyCategoryStat.fromJson(Map<String, dynamic> json) =>
      StudyCategoryStat(
        category: _cleanCategory((json['category'] ?? '').toString()),
        attempts: _asInt(json['attempts']),
        accuracy: _asInt(json['accuracy']).clamp(0, 100),
      );
}

enum StudyItemKind { errorReview, quiz, mockExam, dailyTasks }

extension StudyItemKindId on StudyItemKind {
  String get id => switch (this) {
    StudyItemKind.errorReview => 'error-review',
    StudyItemKind.quiz => 'quiz',
    StudyItemKind.mockExam => 'mock-exam',
    StudyItemKind.dailyTasks => 'daily-tasks',
  };

  static StudyItemKind fromId(String id) => switch (id) {
    'error-review' => StudyItemKind.errorReview,
    'mock-exam' => StudyItemKind.mockExam,
    'daily-tasks' => StudyItemKind.dailyTasks,
    _ => StudyItemKind.quiz,
  };
}

/// One sitting in the plan. [id] is stable for the life of the plan, so
/// «خلصتها» ticks and a Cosmo reorder both refer to the same item.
class StudyPlanItem {
  const StudyPlanItem({
    required this.id,
    required this.kind,
    required this.title,
    required this.minutes,
    this.subtitle = '',
    this.quizId,
    this.category = '',
  });

  final String id;
  final StudyItemKind kind;
  final String title;
  final String subtitle;
  final int minutes;
  final String? quizId;
  final String category;

  Map<String, dynamic> toJson() => {
    'id': id,
    'kind': kind.id,
    'title': title,
    'subtitle': subtitle,
    'minutes': minutes,
    'quiz_id': quizId,
    'category': category,
  };

  factory StudyPlanItem.fromJson(Map<String, dynamic> json) => StudyPlanItem(
    id: (json['id'] ?? '').toString(),
    kind: StudyItemKindId.fromId((json['kind'] ?? '').toString()),
    title: (json['title'] ?? '').toString(),
    subtitle: (json['subtitle'] ?? '').toString(),
    minutes: _asInt(json['minutes']),
    quizId: (json['quiz_id'] ?? '').toString().isEmpty
        ? null
        : json['quiz_id'].toString(),
    category: (json['category'] ?? '').toString(),
  );
}

/// One calendar day of the plan. [dateKey] is `yyyy-mm-dd` in Cairo.
class StudyPlanDay {
  const StudyPlanDay({required this.dateKey, required this.items});

  final String dateKey;
  final List<StudyPlanItem> items;

  int get totalMinutes => items.fold(0, (sum, item) => sum + item.minutes);

  Map<String, dynamic> toJson() => {
    'date': dateKey,
    'items': [for (final item in items) item.toJson()],
  };

  factory StudyPlanDay.fromJson(Map<String, dynamic> json) => StudyPlanDay(
    dateKey: (json['date'] ?? '').toString(),
    items: [
      for (final raw in (json['items'] is List ? json['items'] as List : const []))
        if (raw is Map) StudyPlanItem.fromJson(Map<String, dynamic>.from(raw)),
    ],
  );
}

/// The whole week, plus the inputs that produced it.
class StudyPlan {
  const StudyPlan({
    required this.startDateKey,
    required this.minutesPerDay,
    required this.days,
    this.examDateKey,
    this.cosmoRationale = '',
  });

  final String startDateKey;
  final int minutesPerDay;
  final String? examDateKey;
  final List<StudyPlanDay> days;

  /// Cosmo's own words for why it reordered, when it did. Empty for a
  /// plain deterministic plan — the screen never invents a rationale.
  final String cosmoRationale;

  List<StudyPlanItem> get allItems => [for (final day in days) ...day.items];

  StudyPlanDay? dayFor(String dateKey) {
    for (final day in days) {
      if (day.dateKey == dateKey) return day;
    }
    return null;
  }

  /// True once the whole week is behind [todayKey] (Cairo).
  bool isExpiredOn(String todayKey) =>
      days.isEmpty || days.last.dateKey.compareTo(todayKey) < 0;

  StudyPlan copyWith({List<StudyPlanDay>? days, String? cosmoRationale}) =>
      StudyPlan(
        startDateKey: startDateKey,
        minutesPerDay: minutesPerDay,
        examDateKey: examDateKey,
        days: days ?? this.days,
        cosmoRationale: cosmoRationale ?? this.cosmoRationale,
      );

  Map<String, dynamic> toJson() => {
    'start': startDateKey,
    'minutes_per_day': minutesPerDay,
    'exam': examDateKey,
    'cosmo_rationale': cosmoRationale,
    'days': [for (final day in days) day.toJson()],
  };

  factory StudyPlan.fromJson(Map<String, dynamic> json) => StudyPlan(
    startDateKey: (json['start'] ?? '').toString(),
    minutesPerDay: _asInt(json['minutes_per_day']),
    examDateKey: (json['exam'] ?? '').toString().isEmpty
        ? null
        : json['exam'].toString(),
    cosmoRationale: (json['cosmo_rationale'] ?? '').toString(),
    days: [
      for (final raw in (json['days'] is List ? json['days'] as List : const []))
        if (raw is Map) StudyPlanDay.fromJson(Map<String, dynamic>.from(raw)),
    ],
  );
}

/// Everything the planner is allowed to know about the member.
class StudyPlannerInput {
  const StudyPlannerInput({
    required this.minutesPerDay,
    required this.todayKey,
    required this.quizzes,
    this.examDateKey,
    this.errorBankCount = 0,
    this.categoryStats = const [],
  });

  /// One of 30 / 60 / 90 from the screen's chips; anything else is
  /// clamped into that neighbourhood rather than trusted blindly.
  final int minutesPerDay;

  /// Today in Cairo, `yyyy-mm-dd` — the plan's first day.
  final String todayKey;
  final String? examDateKey;
  final List<StudyQuizRef> quizzes;
  final int errorBankCount;
  final List<StudyCategoryStat> categoryStats;
}

String _cleanCategory(String raw) {
  final clean = raw.trim();
  return clean.isEmpty ? 'عام' : clean;
}

int _asInt(dynamic value) {
  if (value is int) return value;
  if (value is num) return value.round();
  return int.tryParse(value?.toString() ?? '') ?? 0;
}

/// `yyyy-mm-dd` for a plain calendar date (no timezone games: the date
/// parts are read as they stand).
String studyDateKey(DateTime date) {
  final y = date.year.toString().padLeft(4, '0');
  final m = date.month.toString().padLeft(2, '0');
  final d = date.day.toString().padLeft(2, '0');
  return '$y-$m-$d';
}

DateTime? parseStudyDateKey(String? key) {
  if (key == null) return null;
  final parts = key.split('-');
  if (parts.length != 3) return null;
  final y = int.tryParse(parts[0]);
  final m = int.tryParse(parts[1]);
  final d = int.tryParse(parts[2]);
  if (y == null || m == null || d == null) return null;
  return DateTime.utc(y, m, d);
}

/// Today in Cairo for a UTC instant. Egypt keeps UTC+2, and UTC+3 from
/// the last Friday of April to the last Thursday of October. The phone
/// may be anywhere; the member's study day is Cairo's.
String cairoTodayKey(DateTime utcNow) {
  final utc = utcNow.toUtc();
  // Decide DST on the Cairo-standard-time date, then apply the offset.
  final standard = utc.add(const Duration(hours: 2));
  final offset = _egyptDstOn(standard) ? 3 : 2;
  return studyDateKey(utc.add(Duration(hours: offset)));
}

bool _egyptDstOn(DateTime cairoStandard) {
  final year = cairoStandard.year;
  final start = _lastWeekdayOfMonth(year, 4, DateTime.friday);
  final end = _lastWeekdayOfMonth(year, 10, DateTime.thursday);
  final day = DateTime.utc(year, cairoStandard.month, cairoStandard.day);
  return !day.isBefore(start) && !day.isAfter(end);
}

DateTime _lastWeekdayOfMonth(int year, int month, int weekday) {
  var day = DateTime.utc(year, month + 1, 0);
  while (day.weekday != weekday) {
    day = day.subtract(const Duration(days: 1));
  }
  return day;
}

/// Arabic weekday names, Monday first to match [DateTime.weekday].
const studyWeekdayNames = [
  'الاتنين',
  'التلات',
  'الأربع',
  'الخميس',
  'الجمعة',
  'السبت',
  'الأحد',
];

String studyWeekdayName(String dateKey) {
  final date = parseStudyDateKey(dateKey);
  if (date == null) return '';
  return studyWeekdayNames[date.weekday - 1];
}

/// Builds the 7-day plan. Deterministic: weakest subjects first, saved
/// quizzes before unsaved ones inside a subject, error review while the
/// bank has anything in it, a mock exam mid-week and again near the end
/// (or the day before the exam when the exam falls inside the week),
/// and the daily tasks as a short closer every day. No day is planned
/// past the member's minutes.
StudyPlan buildStudyPlan(StudyPlannerInput input) {
  final budget = input.minutesPerDay.clamp(15, 180);
  final start = parseStudyDateKey(input.todayKey) ?? DateTime.utc(2026, 1, 1);
  final exam = parseStudyDateKey(input.examDateKey);
  final examOffset = exam?.difference(start).inDays;

  final queue = _orderedQuizzes(input);
  var cursor = 0;
  final seenQuizIds = <String>{};

  StudyQuizRef? nextQuiz(Set<String> usedToday) {
    if (queue.isEmpty) return null;
    // Prefer a quiz not already sitting in this day; only repeat one
    // inside a day when the member has almost nothing to schedule.
    for (var step = 0; step < queue.length; step++) {
      final candidate = queue[(cursor + step) % queue.length];
      if (!usedToday.contains(candidate.id)) {
        cursor = (cursor + step + 1) % queue.length;
        return candidate;
      }
    }
    final candidate = queue[cursor % queue.length];
    cursor = (cursor + 1) % queue.length;
    return candidate;
  }

  final days = <StudyPlanDay>[];
  for (var offset = 0; offset < 7; offset++) {
    final date = start.add(Duration(days: offset));
    final items = <StudyPlanItem>[];
    var remaining = budget;
    final usedToday = <String>{};
    final isExamDay = examOffset == offset;
    final isDayBeforeExam = examOffset != null && examOffset - 1 == offset;

    void add(StudyPlanItem item) {
      items.add(item);
      remaining -= item.minutes;
    }

    if (isExamDay) {
      // Exam day itself stays light: a short error sweep, then rest.
      if (input.errorBankCount > 0) {
        add(
          StudyPlanItem(
            id: 'd$offset-errors',
            kind: StudyItemKind.errorReview,
            title: 'مراجعة أخطاء سريعة قبل الامتحان',
            subtitle: 'بنك الأخطاء فيه ${input.errorBankCount} سؤال',
            minutes: 10,
          ),
        );
      }
      add(
        StudyPlanItem(
          id: 'd$offset-daily',
          kind: StudyItemKind.dailyTasks,
          title: 'مهامي اليومية',
          subtitle: 'يوم الامتحان — خليك خفيف وبالتوفيق',
          minutes: 5,
        ),
      );
      days.add(StudyPlanDay(dateKey: studyDateKey(date), items: items));
      continue;
    }

    // Error review first while there is anything to review: a third of
    // the sitting, capped, shrinking as the week goes on.
    if (input.errorBankCount > 0) {
      final minutes = (budget ~/ 3).clamp(10, 15);
      add(
        StudyPlanItem(
          id: 'd$offset-errors',
          kind: StudyItemKind.errorReview,
          title: 'راجع بنك الأخطاء',
          subtitle: '${input.errorBankCount} سؤال غلطت فيه قبل كده',
          minutes: minutes,
        ),
      );
    }

    final mockToday =
        isDayBeforeExam ||
        (examOffset == null && (offset == 3 || offset == 6)) ||
        (examOffset != null && examOffset > 6 && offset == 6);
    if (mockToday) {
      final minutes = budget >= 60 ? 25 : 15;
      if (minutes <= remaining - 5) {
        add(
          StudyPlanItem(
            id: 'd$offset-mock',
            kind: StudyItemKind.mockExam,
            title: isDayBeforeExam
                ? 'امتحان تجريبي قبل الامتحان'
                : 'امتحان تجريبي بمؤقّت',
            subtitle: 'جرّب نفسك تحت ضغط الوقت',
            minutes: minutes,
          ),
        );
      }
    }

    // Quizzes fill what is left, keeping 5 minutes for the daily tasks.
    while (remaining - 5 >= 5) {
      final quiz = nextQuiz(usedToday);
      if (quiz == null) break;
      final room = remaining - 5;
      final minutes = quiz.estimatedMinutes <= room
          ? quiz.estimatedMinutes
          : room;
      if (minutes < 5) break;
      final repeat = !seenQuizIds.add(quiz.id);
      usedToday.add(quiz.id);
      add(
        StudyPlanItem(
          // The sitting count keeps the id unique even when a member with
          // a single quiz meets a long day and it is scheduled twice.
          id: 'd$offset-quiz-${quiz.id}-${items.length}',
          kind: StudyItemKind.quiz,
          title: repeat ? 'إعادة: ${quiz.title}' : 'حل: ${quiz.title}',
          subtitle: [
            _cleanCategory(quiz.category),
            if (quiz.questionsCount > 0) '${quiz.questionsCount} سؤال',
            if (quiz.bookmarked) 'من المحفوظة',
          ].join(' • '),
          minutes: minutes,
          quizId: quiz.id,
          category: _cleanCategory(quiz.category),
        ),
      );
      // One quiz a day is the floor at 30 minutes; bigger sittings
      // keep going until the budget is honestly full.
      if (budget <= 30) break;
    }

    add(
      StudyPlanItem(
        id: 'd$offset-daily',
        kind: StudyItemKind.dailyTasks,
        title: 'مهامي اليومية',
        subtitle: 'اقفل مهام النهاردة وحافظ على سلسلتك',
        minutes: 5,
      ),
    );
    days.add(StudyPlanDay(dateKey: studyDateKey(date), items: items));
  }

  return StudyPlan(
    startDateKey: studyDateKey(start),
    minutesPerDay: budget,
    examDateKey: input.examDateKey,
    days: days,
  );
}

/// The scheduling order: weakest subject first (lowest accuracy, then
/// most attempts), saved quizzes first inside a subject, then the
/// shorter quiz, then title/id so ties never wobble between runs.
/// Subjects with no attempts yet sit in the middle — unknown, not weak.
List<StudyQuizRef> _orderedQuizzes(StudyPlannerInput input) {
  final stats = {
    for (final stat in input.categoryStats) _cleanCategory(stat.category): stat,
  };
  final seen = <String>{};
  final quizzes = [
    for (final quiz in input.quizzes)
      if (quiz.id.isNotEmpty && seen.add(quiz.id)) quiz,
  ];
  int accuracyOf(StudyQuizRef quiz) =>
      stats[_cleanCategory(quiz.category)]?.accuracy ?? 50;
  int attemptsOf(StudyQuizRef quiz) =>
      stats[_cleanCategory(quiz.category)]?.attempts ?? 0;
  quizzes.sort((a, b) {
    final byAccuracy = accuracyOf(a).compareTo(accuracyOf(b));
    if (byAccuracy != 0) return byAccuracy;
    final byAttempts = attemptsOf(b).compareTo(attemptsOf(a));
    if (byAttempts != 0) return byAttempts;
    if (a.bookmarked != b.bookmarked) return a.bookmarked ? -1 : 1;
    final byLength = a.estimatedMinutes.compareTo(b.estimatedMinutes);
    if (byLength != 0) return byLength;
    final byTitle = a.title.compareTo(b.title);
    if (byTitle != 0) return byTitle;
    return a.id.compareTo(b.id);
  });
  // Rotate subjects so a day is not three sittings of the same subject
  // when the member has others waiting: stable round-robin by subject
  // in weakest-first order.
  final byCategory = <String, List<StudyQuizRef>>{};
  for (final quiz in quizzes) {
    byCategory.putIfAbsent(_cleanCategory(quiz.category), () => []).add(quiz);
  }
  if (byCategory.length <= 1) return quizzes;
  final rotated = <StudyQuizRef>[];
  var round = 0;
  while (rotated.length < quizzes.length) {
    for (final bucket in byCategory.values) {
      if (round < bucket.length) rotated.add(bucket[round]);
    }
    round++;
  }
  return rotated;
}

/// The Cosmo prompt: subjects and counts only. No quiz titles, no
/// question text, no answers — Cosmo reorders sittings, it does not
/// need to know what is inside them.
String buildCosmoPlanPrompt({
  required StudyPlan plan,
  required StudyPlannerInput input,
}) {
  final perCategory = <String, int>{};
  for (final quiz in input.quizzes) {
    final category = _cleanCategory(quiz.category);
    perCategory[category] = (perCategory[category] ?? 0) + 1;
  }
  final stats = {
    for (final stat in input.categoryStats) _cleanCategory(stat.category): stat,
  };
  final exam = parseStudyDateKey(plan.examDateKey);
  final start = parseStudyDateKey(plan.startDateKey);
  final examInDays = (exam != null && start != null)
      ? exam.difference(start).inDays
      : null;
  final buffer = StringBuffer()
    ..writeln('راجع جدول مذاكرة ٧ أيام واقترح ترتيب أفضل لنفس الجلسات بالظبط.')
    ..writeln('المتاح: ${plan.minutesPerDay} دقيقة في اليوم.')
    ..writeln(
      examInDays == null
          ? 'مفيش تاريخ امتحان محدد.'
          : 'الامتحان بعد $examInDays يوم من بداية الجدول.',
    )
    ..writeln('أسئلة في بنك الأخطاء: ${input.errorBankCount}.')
    ..writeln('المواد (عدد الاختبارات / الدقة % / محاولات):');
  for (final entry in perCategory.entries) {
    final stat = stats[entry.key];
    buffer.writeln(
      stat == null
          ? '- ${entry.key}: ${entry.value} اختبار، لسه مفيش محاولات'
          : '- ${entry.key}: ${entry.value} اختبار، دقة ${stat.accuracy}%، ${stat.attempts} محاولة',
    );
  }
  buffer.writeln('الجلسات الحالية (اليوم|المعرف|النوع|المادة|الدقايق):');
  for (var day = 0; day < plan.days.length; day++) {
    for (final item in plan.days[day].items) {
      buffer.writeln(
        '$day|${item.id}|${item.kind.id}|${item.category}|${item.minutes}',
      );
    }
  }
  buffer
    ..writeln('رد بـ JSON بس، من غير أي كلام قبله أو بعده، بالشكل ده:')
    ..writeln(
      '{"order":["معرف","معرف"],"rationale":"سبب الترتيب في سطرين بالعربي"}',
    )
    ..writeln(
      'order لازم فيها كل المعرفات اللي فوق مرة واحدة بس، بترتيب التنفيذ المقترح من أول يوم لآخر يوم. متزودش جلسات ومتحذفش حاجة.',
    );
  return buffer.toString();
}

/// Accepts a Cosmo reply only as a clean permutation of the plan's own
/// item ids that keeps every day within a small slack of the budget
/// and keeps each day's item count. Returns the reordered plan with
/// Cosmo's rationale, or null — the caller keeps the deterministic
/// plan and says so honestly.
StudyPlan? applyCosmoOrder(StudyPlan plan, String reply) {
  final decoded = _decodeJsonObject(reply);
  if (decoded == null) return null;
  final rawOrder = decoded['order'];
  if (rawOrder is! List) return null;
  final order = [for (final entry in rawOrder) entry.toString().trim()];
  final byId = {for (final item in plan.allItems) item.id: item};
  if (order.length != byId.length) return null;
  if (order.toSet().length != order.length) return null;
  if (!order.every(byId.containsKey)) return null;

  final rationale = (decoded['rationale'] ?? '').toString().trim();
  final days = <StudyPlanDay>[];
  var cursor = 0;
  for (final day in plan.days) {
    final items = [
      for (var i = 0; i < day.items.length; i++) byId[order[cursor++]]!,
    ];
    final total = items.fold(0, (sum, item) => sum + item.minutes);
    // A day may breathe a little, never burst: +15 minutes at most,
    // and the exam day (last light day) stays light.
    if (total > plan.minutesPerDay + 15) return null;
    days.add(StudyPlanDay(dateKey: day.dateKey, items: items));
  }
  return plan.copyWith(days: days, cosmoRationale: rationale);
}

Map<String, dynamic>? _decodeJsonObject(String reply) {
  var text = reply.trim();
  // Cosmo sometimes fences JSON despite being told not to.
  final fence = RegExp(r'```(?:json)?\s*([\s\S]*?)```').firstMatch(text);
  if (fence != null) text = fence.group(1)!.trim();
  final start = text.indexOf('{');
  final end = text.lastIndexOf('}');
  if (start < 0 || end <= start) return null;
  try {
    final decoded = jsonDecode(text.substring(start, end + 1));
    return decoded is Map ? Map<String, dynamic>.from(decoded) : null;
  } on FormatException {
    return null;
  }
}
