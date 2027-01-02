// «مذاكرتي» subjects (v3): مادة → محاضرات/سكاشن, and every material
// carries its own saved Cosmo explanations and its own linked quizzes,
// plus a مكتمل/غير مكتمل toggle the subject progress is counted from.
//
// The parser is deliberately tolerant about where the server nests
// things: v2 answered flat top-level `materials[]`/`explanations[]`
// (subject_id/material_id on each row), v3 nests `explanations[]` and
// `quizzes[]` inside each material and adds material_type/completed.
// Both shapes — and a mix — parse to the same tree, deduped by id, so
// the app keeps working whichever side of the rollout answers.
library;

/// Plan caps + retention, as the server sends them (study_limits).
class StudyLimits {
  const StudyLimits({
    this.tier = 'free',
    this.subjectsPerMonth = 3,
    this.materialsPerSubject = 10,
    this.explanationsPerSubject = 20,
    this.retentionDays = 7,
    this.cosmoPerDay = 10,
    this.filesPerDay = 3,
    this.imagesPerDay = 5,
  });

  final String tier;
  final int subjectsPerMonth;
  final int materialsPerSubject;
  final int explanationsPerSubject;
  final int retentionDays;
  final int cosmoPerDay;
  final int filesPerDay;
  final int imagesPerDay;

  String get tierLabel => switch (tier) {
        'silver' => 'الفضية',
        'gold' => 'الذهبية',
        'diamond' => 'الماسية',
        _ => 'البداية (مجانية)',
      };

  factory StudyLimits.fromMap(Map<String, dynamic> map) => StudyLimits(
        tier: _text(map['tier'], 'free'),
        subjectsPerMonth: _int(map['subjects_per_month'], 3),
        materialsPerSubject: _int(map['materials_per_subject'], 10),
        explanationsPerSubject: _int(map['explanations_per_subject'], 20),
        retentionDays: _int(map['retention_days'], 7),
        cosmoPerDay: _int(map['cosmo_per_day'], 10),
        filesPerDay: _int(map['files_per_day'], 3),
        imagesPerDay: _int(map['images_per_day'], 5),
      );
}

/// One explanation, attached to its material (or, for v2 rows saved
/// against the whole subject, to the subject with no material).
///
/// Explanations are produced server-side now: requesting one creates a
/// `pending` row, Cosmo's real answer lands in it later (`completed`,
/// body_md set), or the attempt ends `failed` with a stable
/// [errorCode] the member can retry from. body_md is null on the wire
/// unless completed — [bodyMd] stays a plain '' here so no reader has
/// to null-check before showing text.
class StudyExplanation {
  const StudyExplanation({
    required this.id,
    required this.subjectId,
    this.materialId,
    required this.title,
    this.bodyMd = '',
    this.sourceKind = 'cosmo',
    this.status = 'completed',
    this.errorCode,
    this.attemptCount = 0,
    this.requestedAt,
    this.completedAt,
    this.failedAt,
    this.createdAt,
    this.visibleUntil,
  });

  final String id;
  final String subjectId;
  final String? materialId;
  final String title;
  final String bodyMd;
  final String sourceKind;

  /// pending | failed | completed.
  final String status;
  final String? errorCode;
  final int attemptCount;
  final DateTime? requestedAt;
  final DateTime? completedAt;
  final DateTime? failedAt;
  final DateTime? createdAt;
  final DateTime? visibleUntil;

  bool get isPending => status == 'pending';
  bool get isFailed => status == 'failed';
  bool get isCompleted => status == 'completed';

  /// Arabic reason for a failed attempt, by the server's error_code.
  String get failureMessage => studyExplanationFailureMessage(errorCode);

  factory StudyExplanation.fromMap(Map<String, dynamic> map) {
    final body = _text(map['body_md'] ?? map['body']);
    final rawStatus = _text(map['status']);
    // Pre-status payloads: a row with a body is a finished explanation;
    // a bodyless one never produced text, so it reads as failed (the
    // server marks those ack_only itself once it sends status).
    final status = switch (rawStatus) {
      'pending' || 'failed' || 'completed' => rawStatus,
      _ => body.isNotEmpty ? 'completed' : 'failed',
    };
    return StudyExplanation(
      id: _text(map['id']),
      subjectId: _text(map['subject_id']),
      materialId: _textOrNull(map['material_id']),
      title: _text(map['title']),
      bodyMd: status == 'completed' ? body : '',
      sourceKind: _text(map['source_kind'], 'cosmo'),
      status: status,
      errorCode: _textOrNull(map['error_code']),
      attemptCount: _int(map['attempt_count'], 0),
      requestedAt: _date(map['requested_at']),
      completedAt: _date(map['completed_at']),
      failedAt: _date(map['failed_at']),
      createdAt: _date(map['created_at']),
      visibleUntil: _date(map['visible_until']),
    );
  }
}

/// Arabic copy for a failed explanation attempt, by error_code — the
/// same wording the web shows.
String studyExplanationFailureMessage(String? errorCode) => switch (errorCode) {
      'ack_only' =>
        'الشرح القديم ده كان مجرد تأكيد استلام، مش شرح فعلي. دوس «حاول تاني» وكوزمو هيشرح من الأول.',
      'timeout' =>
        'كوزمو أخد وقت أطول من المسموح والشرح ما كملش. دوس «حاول تاني».',
      'gateway_failed' =>
        'حصلت مشكلة عند كوزمو وهو بيجهز الشرح، فما كملش. دوس «حاول تاني».',
      'gateway_unavailable' =>
        'خدمة كوزمو مش متاحة دلوقتي، فالشرح ما اتعملش. جرّب تاني بعد شوية.',
      'daily_limit' =>
        'وصلت لحد طلبات كوزمو اليومي في باقتك، فالشرح ما اتعملش. جرّب بكرة أو رقّي باقتك.',
      'file_unavailable' =>
        'الملف المرتبط بالعنصر ده مش متاح دلوقتي — يمكن مدة حفظه خلصت. ارفعه تاني من تعديل العنصر وبعدين حاول.',
      _ => 'الشرح ما كملش المرة دي. دوس «حاول تاني».',
    };

/// study-explain / retry's answer: the row that is now pending.
class StudyExplainRequestResult {
  const StudyExplainRequestResult({
    required this.explanationId,
    this.status = 'pending',
    this.existing = false,
  });

  final String explanationId;
  final String status;

  /// True when an already-pending row was returned instead of a new one.
  final bool existing;

  factory StudyExplainRequestResult.fromMap(Map<String, dynamic> map) =>
      StudyExplainRequestResult(
        explanationId: _text(map['explanation_id'] ?? map['id']),
        status: _text(map['status'], 'pending'),
        existing: map['existing'] == true,
      );
}

/// A quiz linked to one material.
class StudyLinkedQuiz {
  const StudyLinkedQuiz({
    required this.quizId,
    required this.title,
    this.category = '',
    this.questionsCount = 0,
  });

  final String quizId;
  final String title;
  final String category;
  final int questionsCount;

  factory StudyLinkedQuiz.fromMap(Map<String, dynamic> map) => StudyLinkedQuiz(
        quizId: _text(map['quiz_id'] ?? map['id']),
        title: _text(map['title'] ?? map['quiz_title'], 'اختبار'),
        category: _text(map['category']),
        questionsCount:
            _int(map['questions_count'] ?? map['question_count'], 0),
      );
}

/// محاضرة or سكشن — the two shelves inside a subject.
enum StudyMaterialType {
  lecture('lecture', 'محاضرة', 'محاضرات'),
  section('section', 'سكشن', 'سكاشن');

  const StudyMaterialType(this.wire, this.label, this.pluralLabel);

  final String wire;
  final String label;
  final String pluralLabel;

  static StudyMaterialType parse(Object? value) =>
      value?.toString() == 'section' ? section : lecture;
}

/// The stored file behind a kind=file material, as study_hub_get
/// reports it. Legacy rows have no [StudyMaterial.file] at all — only
/// a name in source_ref — and must never read as a saved file.
class StudyMaterialFile {
  const StudyMaterialFile({
    required this.name,
    this.mime = '',
    this.size = 0,
    this.ready = false,
  });

  final String name;
  final String mime;
  final int size;
  final bool ready;

  String get sizeLabel {
    if (size >= 1024 * 1024) {
      final mb = size / (1024 * 1024);
      return '${mb.toStringAsFixed(mb >= 10 ? 0 : 1)} م.ب';
    }
    if (size > 0) return '${(size / 1024).ceil()} ك.ب';
    return '';
  }

  StudyMaterialFile copyWith({
    String? name,
    String? mime,
    int? size,
    bool? ready,
  }) =>
      StudyMaterialFile(
        name: name ?? this.name,
        mime: mime ?? this.mime,
        size: size ?? this.size,
        ready: ready ?? this.ready,
      );

  static StudyMaterialFile? parse(Object? value) {
    if (value is! Map) return null;
    final map = Map<String, dynamic>.from(value);
    final name = _text(map['name'] ?? map['file_name']);
    if (name.isEmpty) return null;
    return StudyMaterialFile(
      name: name,
      mime: _text(map['mime'] ?? map['mime_type']),
      size: _int(map['size'] ?? map['size_bytes'], 0),
      ready: map['ready'] == true || _text(map['status']) == 'ready',
    );
  }
}

/// reserve's answer: where the bytes go, and the material they belong to.
class StudyFileReservation {
  const StudyFileReservation({
    required this.materialId,
    required this.uploadUrl,
    this.path = '',
  });

  final String materialId;
  final String uploadUrl;
  final String path;

  factory StudyFileReservation.fromMap(Map<String, dynamic> map) =>
      StudyFileReservation(
        materialId: _text(map['material_id']),
        uploadUrl: _text(map['upload_url']),
        path: _text(map['path']),
      );
}

/// download-url's answer: a short-lived signed URL plus the file facts.
class StudyFileDownloadInfo {
  const StudyFileDownloadInfo({
    required this.url,
    this.fileName = '',
    this.mimeType = '',
    this.sizeBytes = 0,
    this.visibleUntil,
  });

  final String url;
  final String fileName;
  final String mimeType;
  final int sizeBytes;
  final DateTime? visibleUntil;

  factory StudyFileDownloadInfo.fromMap(Map<String, dynamic> map) =>
      StudyFileDownloadInfo(
        url: _text(map['url']),
        fileName: _text(map['file_name'] ?? map['name']),
        mimeType: _text(map['mime_type'] ?? map['mime']),
        sizeBytes: _int(map['size_bytes'] ?? map['size'], 0),
        visibleUntil: _date(map['visible_until']),
      );
}

/// One material inside a subject: a file/note/link the member named,
/// with its own explanations, its own quizzes and its completion tick.
class StudyMaterial {
  const StudyMaterial({
    required this.id,
    required this.subjectId,
    this.type = StudyMaterialType.lecture,
    this.kind = 'note',
    required this.title,
    this.sourceRef,
    this.file,
    this.note,
    this.completed = false,
    this.completedAt,
    this.createdAt,
    this.visibleUntil,
    this.explanations = const [],
    this.quizzes = const [],
  });

  final String id;
  final String subjectId;
  final StudyMaterialType type;

  /// file | note | link (quiz only on legacy v2 rows).
  final String kind;
  final String title;
  final String? sourceRef;

  /// The saved file, when the server holds one; null on legacy
  /// name-only rows and on note/link materials.
  final StudyMaterialFile? file;
  final String? note;
  final bool completed;
  final DateTime? completedAt;
  final DateTime? createdAt;
  final DateTime? visibleUntil;
  final List<StudyExplanation> explanations;
  final List<StudyLinkedQuiz> quizzes;

  /// Finished explanations only — pending/failed rows are shown as
  /// their own cards and never inflate the «شروحات N» count.
  int get completedExplanationsCount =>
      explanations.where((e) => e.isCompleted).length;

  bool get hasPendingExplanation => explanations.any((e) => e.isPending);

  /// A file the member can actually open/download right now.
  bool get hasReadyFile => kind == 'file' && (file?.ready ?? false);

  /// kind=file but nothing saved behind the name (legacy row, or an
  /// upload that never finished / already expired server-side).
  bool get isLegacyFile => kind == 'file' && !hasReadyFile;

  bool fileExpiredAt(DateTime now) =>
      hasReadyFile && visibleUntil != null && !visibleUntil!.isAfter(now);

  String get kindLabel => switch (kind) {
        'file' => 'ملف',
        'link' => 'رابط',
        'quiz' => 'اختبار',
        _ => 'ملاحظة',
      };

  StudyMaterial copyWith({
    StudyMaterialFile? file,
    bool clearFile = false,
    bool? completed,
    DateTime? completedAt,
    bool clearCompletedAt = false,
    List<StudyExplanation>? explanations,
    List<StudyLinkedQuiz>? quizzes,
  }) =>
      StudyMaterial(
        id: id,
        subjectId: subjectId,
        type: type,
        kind: kind,
        title: title,
        sourceRef: sourceRef,
        file: clearFile ? null : (file ?? this.file),
        note: note,
        completed: completed ?? this.completed,
        completedAt:
            clearCompletedAt ? null : (completedAt ?? this.completedAt),
        createdAt: createdAt,
        visibleUntil: visibleUntil,
        explanations: explanations ?? this.explanations,
        quizzes: quizzes ?? this.quizzes,
      );

  factory StudyMaterial.fromMap(Map<String, dynamic> map) {
    final kind = _text(map['kind'], 'note');
    final sourceRef = _textOrNull(map['source_ref']);
    final quizzes = <StudyLinkedQuiz>[
      for (final raw in _rows(map['quizzes']))
        if (StudyLinkedQuiz.fromMap(raw).quizId.isNotEmpty)
          StudyLinkedQuiz.fromMap(raw),
    ];
    // A v2 quiz material IS the link (kind=quiz, source_ref=quiz id):
    // surface it as a linked quiz so it opens like a v3 one.
    if (quizzes.isEmpty &&
        kind == 'quiz' &&
        sourceRef != null &&
        sourceRef.isNotEmpty) {
      quizzes.add(StudyLinkedQuiz(
        quizId: sourceRef,
        title: _text(map['title'], 'اختبار'),
      ));
    }
    return StudyMaterial(
      id: _text(map['id']),
      subjectId: _text(map['subject_id']),
      type: StudyMaterialType.parse(map['material_type'] ?? map['type']),
      kind: kind,
      title: _text(map['title']),
      sourceRef: sourceRef,
      file: StudyMaterialFile.parse(map['file']),
      note: _textOrNull(map['note']),
      completed: map['completed'] == true,
      completedAt: _date(map['completed_at']),
      createdAt: _date(map['created_at']),
      visibleUntil: _date(map['visible_until']),
      explanations: [
        for (final raw in _rows(map['explanations']))
          if (_text(raw['id']).isNotEmpty) StudyExplanation.fromMap(raw),
      ],
      quizzes: quizzes,
    );
  }
}

/// One مادة of the month, with its materials already nested.
class StudySubject {
  const StudySubject({
    required this.id,
    required this.name,
    required this.targetMonth,
    this.examDate,
    this.colorKey = 'turquoise',
    this.iconKey = 'book',
    this.sortOrder = 0,
    this.archived = false,
    this.materials = const [],
    this.subjectExplanations = const [],
  });

  final String id;
  final String name;
  final String targetMonth;
  final String? examDate;
  final String colorKey;
  final String iconKey;
  final int sortOrder;
  final bool archived;
  final List<StudyMaterial> materials;

  /// v2 explanations saved against the whole subject (no material).
  final List<StudyExplanation> subjectExplanations;

  List<StudyMaterial> get lectures => [
        for (final m in materials)
          if (m.type == StudyMaterialType.lecture) m,
      ];

  List<StudyMaterial> get sections => [
        for (final m in materials)
          if (m.type == StudyMaterialType.section) m,
      ];

  int get completedCount => materials.where((m) => m.completed).length;

  /// Subject progress: share of its materials marked مكتمل.
  int get progressPercent =>
      materials.isEmpty ? 0 : (completedCount * 100 / materials.length).round();

  /// Completed explanations only: a pending or failed attempt is not
  /// a saved شرح yet and must not count against the cap pill.
  int get explanationsCount =>
      subjectExplanations.where((e) => e.isCompleted).length +
      materials.fold(0, (sum, m) => sum + m.completedExplanationsCount);

  bool get hasPendingExplanation =>
      subjectExplanations.any((e) => e.isPending) ||
      materials.any((m) => m.hasPendingExplanation);

  int get quizzesCount => materials.fold(0, (sum, m) => sum + m.quizzes.length);

  StudySubject copyWith({
    List<StudyMaterial>? materials,
    List<StudyExplanation>? subjectExplanations,
  }) =>
      StudySubject(
        id: id,
        name: name,
        targetMonth: targetMonth,
        examDate: examDate,
        colorKey: colorKey,
        iconKey: iconKey,
        sortOrder: sortOrder,
        archived: archived,
        materials: materials ?? this.materials,
        subjectExplanations: subjectExplanations ?? this.subjectExplanations,
      );

  factory StudySubject.fromMap(Map<String, dynamic> map) => StudySubject(
        id: _text(map['id']),
        name: _text(map['name']),
        targetMonth: _text(map['target_month']),
        examDate: _textOrNull(map['exam_date']),
        colorKey: _text(map['color_key'], 'turquoise'),
        iconKey: _text(map['icon_key'], 'book'),
        sortOrder: _int(map['sort_order'], 0),
        archived: map['archived'] == true,
      );
}

/// The whole study_hub_get payload, parsed into the subject tree.
class StudyHubData {
  const StudyHubData({
    required this.month,
    this.rank = 1,
    required this.limits,
    this.retentionDays = 7,
    this.usageSubjects = 0,
    this.usageMaterials = 0,
    this.usageExplanations = 0,
    this.monthFocus = '',
    this.goalQuizzes,
    this.subjects = const [],
  });

  final String month;
  final int rank;
  final StudyLimits limits;
  final int retentionDays;
  final int usageSubjects;
  final int usageMaterials;
  final int usageExplanations;
  final String monthFocus;
  final int? goalQuizzes;
  final List<StudySubject> subjects;

  List<StudySubject> get activeSubjects => [
        for (final s in subjects)
          if (!s.archived) s
      ];

  List<StudySubject> get archivedSubjects => [
        for (final s in subjects)
          if (s.archived) s
      ];

  /// Any explanation still being produced — the detail screen polls
  /// while this holds so the finished شرح appears on its own.
  bool get hasPendingExplanation =>
      subjects.any((s) => s.hasPendingExplanation);

  StudySubject? subjectById(String id) {
    for (final subject in subjects) {
      if (subject.id == id) return subject;
    }
    return null;
  }

  StudyMaterial? materialById(String id) {
    for (final subject in subjects) {
      for (final material in subject.materials) {
        if (material.id == id) return material;
      }
    }
    return null;
  }

  StudyHubData copyWith({List<StudySubject>? subjects}) => StudyHubData(
        month: month,
        rank: rank,
        limits: limits,
        retentionDays: retentionDays,
        usageSubjects: usageSubjects,
        usageMaterials: usageMaterials,
        usageExplanations: usageExplanations,
        monthFocus: monthFocus,
        goalQuizzes: goalQuizzes,
        subjects: subjects ?? this.subjects,
      );

  /// Returns a copy with one material replaced (optimistic toggles).
  StudyHubData withMaterial(StudyMaterial updated) => copyWith(subjects: [
        for (final subject in subjects)
          if (subject.id == updated.subjectId)
            subject.copyWith(materials: [
              for (final material in subject.materials)
                material.id == updated.id ? updated : material,
            ])
          else
            subject,
      ]);

  factory StudyHubData.fromPayload(Map<String, dynamic> payload) {
    final limitsRaw = payload['limits'];
    final limits = limitsRaw is Map
        ? StudyLimits.fromMap(Map<String, dynamic>.from(limitsRaw))
        : const StudyLimits();
    final usage = payload['usage'] is Map
        ? Map<String, dynamic>.from(payload['usage'] as Map)
        : const <String, dynamic>{};
    final focus = payload['month_focus'] is Map
        ? Map<String, dynamic>.from(payload['month_focus'] as Map)
        : const <String, dynamic>{};

    // Materials: flat top-level rows plus any nested under a subject,
    // merged by id (the nested copy wins — it is the newer shape).
    final materialsById = <String, StudyMaterial>{};
    void addMaterial(Map<String, dynamic> raw, {String? subjectId}) {
      final material = StudyMaterial.fromMap({
        ...raw,
        if (_text(raw['subject_id']).isEmpty && subjectId != null)
          'subject_id': subjectId,
      });
      if (material.id.isEmpty) return;
      final existing = materialsById[material.id];
      materialsById[material.id] = existing == null
          ? material
          : material.copyWith(
              file: material.file ?? existing.file,
              explanations: material.explanations.isNotEmpty
                  ? material.explanations
                  : existing.explanations,
              quizzes: material.quizzes.isNotEmpty
                  ? material.quizzes
                  : existing.quizzes,
            );
    }

    for (final raw in _rows(payload['materials'])) {
      addMaterial(raw);
    }

    // Explanations: flat rows attach by material_id (or to the subject
    // when they have none); nested ones already rode in on materials.
    final flatExplanations = <StudyExplanation>[
      for (final raw in _rows(payload['explanations']))
        if (_text(raw['id']).isNotEmpty) StudyExplanation.fromMap(raw),
    ];
    // Quizzes may also arrive flat with a material_id.
    final flatQuizzes = <String, List<StudyLinkedQuiz>>{};
    for (final raw in _rows(payload['quizzes'])) {
      final materialId = _text(raw['material_id']);
      final quiz = StudyLinkedQuiz.fromMap(raw);
      if (materialId.isEmpty || quiz.quizId.isEmpty) continue;
      flatQuizzes.putIfAbsent(materialId, () => []).add(quiz);
    }

    final subjects = <StudySubject>[];
    for (final raw in _rows(payload['subjects'])) {
      final subject = StudySubject.fromMap(raw);
      if (subject.id.isEmpty) continue;
      for (final nested in _rows(raw['materials'])) {
        addMaterial(nested, subjectId: subject.id);
      }
      subjects.add(subject);
    }

    final assembled = <StudySubject>[];
    for (final subject in subjects) {
      final materials = <StudyMaterial>[];
      for (final material in materialsById.values) {
        if (material.subjectId != subject.id) continue;
        var merged = material;
        final extraExplanations = [
          for (final e in flatExplanations)
            if (e.materialId == material.id &&
                !merged.explanations.any((x) => x.id == e.id))
              e,
        ];
        if (extraExplanations.isNotEmpty) {
          merged = merged.copyWith(
              explanations: [...merged.explanations, ...extraExplanations]);
        }
        final extraQuizzes = [
          for (final q in flatQuizzes[material.id] ?? const <StudyLinkedQuiz>[])
            if (!merged.quizzes.any((x) => x.quizId == q.quizId)) q,
        ];
        if (extraQuizzes.isNotEmpty) {
          merged =
              merged.copyWith(quizzes: [...merged.quizzes, ...extraQuizzes]);
        }
        materials.add(merged);
      }
      // Oldest first inside a shelf reads like the course order; the
      // server sends newest first, so sort by creation when known.
      materials.sort((a, b) {
        final at = a.createdAt, bt = b.createdAt;
        if (at == null || bt == null) return 0;
        return at.compareTo(bt);
      });
      assembled.add(subject.copyWith(
        materials: materials,
        subjectExplanations: [
          for (final e in flatExplanations)
            if (e.subjectId == subject.id &&
                (e.materialId == null || e.materialId!.isEmpty))
              e,
        ],
      ));
    }

    return StudyHubData(
      month: _text(payload['month']),
      rank: _int(payload['rank'], 1),
      limits: limits,
      retentionDays: _int(payload['retention_days'], limits.retentionDays),
      usageSubjects:
          _int(usage['subjects'], assembled.where((s) => !s.archived).length),
      usageMaterials: _int(usage['materials'], materialsById.length),
      usageExplanations: _int(usage['explanations'], flatExplanations.length),
      monthFocus: _text(focus['focus']),
      goalQuizzes: focus['goal_quizzes'] is num
          ? (focus['goal_quizzes'] as num).round()
          : null,
      subjects: assembled,
    );
  }
}

/// True for the server refusals that mean «رقّي باقتك».
bool isStudyLimitCode(String? code) =>
    code != null &&
    (code.endsWith('_limit') || code == 'study_subject_over_plan');

/// Arabic copy for a study-hub server code, with the exact cap when the
/// limits are known — the same wording the web shows.
String studyHubErrorMessage(String? code, StudyLimits? limits) {
  final tier = limits?.tierLabel ?? 'باقتك';
  return switch (code) {
    'study_subject_limit' =>
      'وصلت لحد مواد الشهر في باقة $tier: ${limits?.subjectsPerMonth ?? ''} مادة. رقّي باقتك عشان تضيف مواد أكتر، أو أرشف مادة خلصتها.',
    'study_material_limit' =>
      'وصلت لحد المحاضرات والسكاشن داخل المادة في باقة $tier: ${limits?.materialsPerSubject ?? ''} عنصر. رقّي باقتك أو امسح عنصر قديم.',
    'study_explanation_limit' =>
      'وصلت لحد الشروحات المحفوظة داخل المادة في باقة $tier: ${limits?.explanationsPerSubject ?? ''} شرح. رقّي باقتك أو امسح شرح قديم.',
    'study_subject_over_plan' =>
      'المادة دي برّه أول ${limits?.subjectsPerMonth ?? ''} مادة في باقة $tier الحالية، فهي للقراءة بس دلوقتي. رقّي باقتك عشان ترجع تضيف فيها.',
    'study_quiz_limit' =>
      'وصلت لحد الاختبارات المرتبطة في باقة $tier. رقّي باقتك أو فك ارتباط اختبار قديم.',
    'not_found' =>
      'الحاجة دي مش موجودة أو مش بتاعتك، فما اتحفظتش. حدّث القائمة وجرّب تاني.',
    'validation' =>
      'البيانات اللي اتبعتت مش صحيحة. راجع العنوان والرابط وجرّب تاني.',
    'rate_limited' => 'طلبات كتير في وقت قصير. استنى دقيقة وجرّب تاني.',
    'study_file_limit' =>
      'وصلت لحد الملفات المحفوظة في باقة $tier. رقّي باقتك أو امسح ملف قديم.',
    'study_file_expired' || 'study_file_missing' =>
      'الملف ده مش محفوظ دلوقتي — يمكن مدة حفظه خلصت. ارفعه تاني من تعديل العنصر.',
    'study_file_not_ready' =>
      'الملف لسه مش جاهز. استنى لحظة وجرّب تاني، أو ارفعه تاني من تعديل العنصر.',
    'study_file_too_large' =>
      'حجم الملف لازم يكون 10 ميجابايت أو أقل. اضغطه أو ارفع جزءًا منه.',
    'study_file_unsupported' =>
      'نوع الملف ده مش مدعوم. المدعوم: PDF وWord وExcel وPowerPoint ونص وصور.',
    _ => 'حصلت مشكلة وما اتحفظش حاجة. جرّب تاني، ولو استمرت كلّم الدعم.',
  };
}

String _text(Object? value, [String fallback = '']) {
  final text = value?.toString().trim() ?? '';
  return text.isEmpty ? fallback : text;
}

String? _textOrNull(Object? value) {
  final text = value?.toString().trim() ?? '';
  return text.isEmpty ? null : text;
}

int _int(Object? value, int fallback) => value is num
    ? value.round()
    : int.tryParse(value?.toString() ?? '') ?? fallback;

DateTime? _date(Object? value) =>
    value == null ? null : DateTime.tryParse(value.toString());

List<Map<String, dynamic>> _rows(Object? value) => value is List
    ? [
        for (final row in value)
          if (row is Map) Map<String, dynamic>.from(row),
      ]
    : const [];
