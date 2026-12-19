// The nine later workspace tabs: model parsing, due/grade/challenge
// wording, and each tab rendering its real rows for teacher and
// student against a stub repository (no network, no Firebase).
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quizspace_mobile/data/quizspace_repository.dart';
import 'package:quizspace_mobile/design/qs_tokens.dart';
import 'package:quizspace_mobile/models/classroom_models.dart';
import 'package:quizspace_mobile/screens/classroom_workspace_screen.dart';

const teacherClassFixture = ClassroomSummary(
  id: 'class-bio',
  name: 'أحياء تانية ثانوي',
  code: 'BIO234',
  createdBy: 'me',
  creatorName: 'يوسف',
  myRole: 'creator',
  memberCount: 4,
);

const studentClassFixture = ClassroomSummary(
  id: 'class-bio',
  name: 'أحياء تانية ثانوي',
  code: 'BIO234',
  createdBy: 'teacher-1',
  creatorName: 'أستاذة سارة',
  myRole: 'student',
  memberCount: 4,
);

List<ClassroomMember> membersFixture({required bool teacherIsMe}) => [
      ClassroomMember(
        studentId: teacherIsMe ? 'me' : 'teacher-1',
        name: teacherIsMe ? 'يوسف' : 'أستاذة سارة',
        role: 'creator',
        isMe: teacherIsMe,
      ),
      ClassroomMember(
        studentId: teacherIsMe ? 's1' : 'me',
        name: 'عمر خالد',
        role: 'student',
        isMe: !teacherIsMe,
        completedQuizzes: 14,
        avgScore: 92,
      ),
      const ClassroomMember(
        studentId: 's2',
        name: 'ليلى حسن',
        role: 'student',
        completedQuizzes: 9,
        avgScore: 84,
      ),
      const ClassroomMember(
        studentId: 's3',
        name: 'كريم سامي',
        role: 'student',
        completedQuizzes: 3,
        avgScore: 67,
      ),
    ];

ClassroomWorkspace workspaceFixture({required bool teacher}) =>
    ClassroomWorkspace(
      classroom: teacher ? teacherClassFixture : studentClassFixture,
      members: membersFixture(teacherIsMe: teacher),
      announcements: const [],
      quizCount: 2,
      assignmentCount: 2,
      fileCount: 3,
      lessonCount: 2,
    );

class TabsStub extends QuizSpaceRepository {
  TabsStub({required this.teacher})
      : super(supabaseUrl: 'https://example.invalid', supabaseAnonKey: 'x');

  final bool teacher;
  final List<String> calls = [];

  @override
  Future<ClassroomWorkspace> loadClassroomWorkspace(String classId) async =>
      workspaceFixture(teacher: teacher);

  @override
  Future<ClassroomQuizzesData> loadClassroomQuizzes(String classId) async {
    final now = DateTime.now();
    return ClassroomQuizzesData(
      quizzes: [
        ClassroomQuiz(
          id: 'quiz-1',
          title: 'اختبار الانقسام الخلوي',
          description: 'مراجعة سريعة على الميتوزي والميوزي',
          category: 'أحياء',
          questionCount: 10,
          timeLimit: 15,
          createdAt: now.subtract(const Duration(days: 2)),
          myScore: teacher ? null : 8,
          myTotal: teacher ? null : 10,
          myAttempts: teacher ? 0 : 1,
        ),
        ClassroomQuiz(
          id: 'quiz-2',
          title: 'الوراثة المندلية',
          category: 'أحياء',
          questionCount: 12,
          createdAt: now.subtract(const Duration(days: 5)),
        ),
      ],
      progress: teacher
          ? const {
              'quiz-1': [
                ClassroomQuizProgressRow(
                    studentId: 's1',
                    studentName: 'عمر خالد',
                    completed: true,
                    score: 9,
                    totalQuestions: 10,
                    attemptsCount: 1),
                ClassroomQuizProgressRow(
                    studentId: 's2',
                    studentName: 'ليلى حسن',
                    completed: true,
                    score: 8,
                    totalQuestions: 10),
                ClassroomQuizProgressRow(
                    studentId: 's3',
                    studentName: 'كريم سامي',
                    completed: false),
              ],
              'quiz-2': [
                ClassroomQuizProgressRow(
                    studentId: 's1',
                    studentName: 'عمر خالد',
                    completed: true,
                    score: 11,
                    totalQuestions: 12),
                ClassroomQuizProgressRow(
                    studentId: 's2', studentName: 'ليلى حسن', completed: false),
                ClassroomQuizProgressRow(
                    studentId: 's3',
                    studentName: 'كريم سامي',
                    completed: false),
              ],
            }
          : const {},
      assignable: teacher
          ? const [
              ClassroomQuiz(
                  id: 'quiz-9',
                  title: 'مراجعة ليلة الامتحان',
                  category: 'أحياء',
                  questionCount: 20),
            ]
          : const [],
    );
  }

  @override
  Future<void> assignQuizToClassroom(String classId, String quizId) async {
    calls.add('assign:$quizId');
  }

  @override
  Future<ClassroomAssignmentsData> loadClassroomAssignments(
      String classId) async {
    final now = DateTime.now();
    return ClassroomAssignmentsData(
      assignments: [
        ClassroomAssignment(
          id: 'assign-1',
          title: 'واجب درس الخلية',
          description: 'ارسم الخلية النباتية وسمّي العضيات.',
          dueDate: now.add(const Duration(days: 2)),
          maxPoints: 50,
          creatorName: 'يوسف',
          createdAt: now.subtract(const Duration(days: 1)),
        ),
        ClassroomAssignment(
          id: 'assign-2',
          title: 'بحث الوراثة',
          description: 'لخّص قوانين مندل في صفحة واحدة.',
          dueDate: now.subtract(const Duration(days: 1)),
          maxPoints: 100,
          creatorName: 'يوسف',
          createdAt: now.subtract(const Duration(days: 6)),
        ),
      ],
      submissions: teacher
          ? [
              ClassroomSubmission(
                id: 'sub-1',
                assignmentId: 'assign-1',
                studentId: 's1',
                studentName: 'عمر خالد',
                content:
                    'رسمت الخلية وسميت النواة والميتوكوندريا والبلاستيدات.',
                submittedAt: now.subtract(const Duration(hours: 5)),
              ),
              ClassroomSubmission(
                id: 'sub-2',
                assignmentId: 'assign-2',
                studentId: 's2',
                studentName: 'ليلى حسن',
                content: 'قوانين مندل: الانعزال والتوزيع الحر.',
                submittedAt: now.subtract(const Duration(days: 2)),
                grade: 88,
                feedback: 'تلخيص ممتاز، راجعي مثال التهجين الثنائي.',
              ),
            ]
          : [
              ClassroomSubmission(
                id: 'sub-9',
                assignmentId: 'assign-2',
                studentId: 'me',
                studentName: 'عمر خالد',
                content: 'قوانين مندل: الانعزال والتوزيع الحر.',
                submittedAt: now.subtract(const Duration(days: 2)),
                grade: 88,
                feedback: 'تلخيص ممتاز.',
              ),
            ],
    );
  }

  @override
  Future<List<ClassroomChallenge>> loadClassroomChallenges(
      String classId) async {
    final now = DateTime.now();
    return [
      ClassroomChallenge(
        id: 'challenge-1',
        title: 'نكمل 20 اختبار أحياء',
        description: 'تحدي تعاوني للفصل كله قبل الامتحان.',
        targetCount: 20,
        currentCount: 14,
        endsAt: now.add(const Duration(days: 4)),
        rewardPoints: 35,
        myContributions: 5,
      ),
      ClassroomChallenge(
        id: 'challenge-2',
        title: 'أسبوع الوراثة',
        targetCount: 10,
        currentCount: 10,
        endsAt: now.add(const Duration(days: 1)),
        completedAt: now.subtract(const Duration(hours: 3)),
        rewardPoints: 35,
        myContributions: 4,
      ),
    ];
  }

  @override
  Future<ActiveSeason?> loadActiveSeason() async => ActiveSeason(
        id: 'season-1',
        name: 'سباق التعلّم',
        description: 'موسم تعليمي قصير وعادل.',
        endsAt: DateTime.now().add(const Duration(days: 12)),
        completedQuizzes: 3,
        choices: const [
          SeasonRewardChoice(
              key: 'focus_points',
              type: 'points',
              amount: 120,
              requiredQuizzes: 3),
          SeasonRewardChoice(
              key: 'focus_coins',
              type: 'coins',
              amount: 25,
              requiredQuizzes: 3),
          SeasonRewardChoice(
              key: 'focus_badge', type: 'badge', requiredQuizzes: 3),
        ],
      );

  @override
  Future<List<ClassroomSharedFile>> loadClassroomFiles(String classId) async {
    final now = DateTime.now();
    return [
      ClassroomSharedFile(
        id: 'file-1',
        name: 'ملخص الفصل التالت.pdf',
        fileType: 'pdf',
        sharedByName: 'يوسف',
        sizeBytes: 2 * 1024 * 1024,
        sharedAt: now.subtract(const Duration(days: 1)),
        isMine: teacher,
      ),
      ClassroomSharedFile(
        id: 'file-2',
        name: 'رسم الخلية.png',
        fileType: 'image',
        sharedByName: 'ليلى حسن',
        sizeBytes: 450 * 1024,
        sharedAt: now.subtract(const Duration(days: 2)),
      ),
      ClassroomSharedFile(
        id: 'file-3',
        name: 'محاكاة الانقسام الخلوي',
        fileType: 'link',
        sharedByName: 'يوسف',
        url: 'https://example.org/cell',
        sharedAt: now.subtract(const Duration(days: 3)),
        isMine: teacher,
      ),
    ];
  }

  @override
  Future<ClassroomAttendanceData> loadClassroomAttendance(
      String classId, DateTime date) async {
    return ClassroomAttendanceData(
      date: date,
      records: teacher
          ? const [
              ClassroomAttendanceRecord(studentId: 's1', status: 'present'),
              ClassroomAttendanceRecord(studentId: 's2', status: 'late'),
            ]
          : const [
              ClassroomAttendanceRecord(studentId: 'me', status: 'present'),
            ],
      monthSummary: const {
        'present': 18,
        'late': 3,
        'excused': 1,
        'absent': 2,
      },
      monthRecords: 24,
    );
  }

  @override
  Future<ClassroomAttendanceRecord> markClassroomAttendance(
    String classId, {
    required String studentId,
    required DateTime date,
    required String status,
  }) async {
    calls.add('mark:$studentId:$status');
    return ClassroomAttendanceRecord(studentId: studentId, status: status);
  }

  @override
  Future<ClassroomGradesData> loadClassroomGrades(String classId) async {
    return ClassroomGradesData(
      rows: teacher
          ? const [
              ClassroomGradeRow(
                  studentId: 's1',
                  studentName: 'عمر خالد',
                  avgScore: 92,
                  completedQuizzes: 14,
                  assignmentPoints: 88,
                  assignmentMax: 100,
                  gradedCount: 1),
              ClassroomGradeRow(
                  studentId: 's2',
                  studentName: 'ليلى حسن',
                  avgScore: 84,
                  completedQuizzes: 9,
                  assignmentPoints: 80,
                  assignmentMax: 100,
                  gradedCount: 1),
              ClassroomGradeRow(
                  studentId: 's3',
                  studentName: 'كريم سامي',
                  avgScore: 67,
                  completedQuizzes: 3),
            ]
          : const [
              ClassroomGradeRow(
                  studentId: 'me',
                  studentName: 'عمر خالد',
                  avgScore: 92,
                  completedQuizzes: 14,
                  assignmentPoints: 88,
                  assignmentMax: 100,
                  gradedCount: 1,
                  isMe: true),
            ],
      classAvgScore: 81,
      myDetail: teacher
          ? const []
          : const [
              ClassroomMyGrade(
                assignmentId: 'assign-2',
                title: 'بحث الوراثة',
                grade: 88,
                maxPoints: 100,
                feedback: 'تلخيص ممتاز.',
              ),
            ],
      assignmentCount: 2,
    );
  }

  @override
  Future<List<ClassroomCalendarEvent>> loadClassroomCalendar(
      String classId) async {
    final now = DateTime.now();
    DateTime day(int offset) => DateTime(now.year, now.month, now.day + offset);
    return [
      ClassroomCalendarEvent(
        id: 'assign-1',
        kind: 'assignment',
        title: 'واجب درس الخلية',
        date: day(2),
        detail: 'الدرجة العظمى 50',
      ),
      ClassroomCalendarEvent(
        id: 'lesson-1',
        kind: 'lesson',
        title: 'حصة الانقسام الخلوي',
        date: day(0),
        detail: 'حصة مسجلة',
      ),
      ClassroomCalendarEvent(
        id: 'challenge-1',
        kind: 'challenge',
        title: 'نكمل 20 اختبار أحياء',
        date: day(4),
        detail: 'نهاية التحدي',
      ),
    ];
  }

  @override
  Future<ClassroomAnalytics> loadClassroomAnalytics(String classId) async {
    return ClassroomAnalytics(
      memberCount: 4,
      studentCount: 3,
      quizCount: 2,
      completionCount: 26,
      avgPercent: 78,
      myAvgPercent: teacher ? null : 88,
      myCompletionCount: teacher ? 0 : 6,
      passPercent: 88,
      scoreBuckets: const [3, 6, 9, 8],
      weeklyCompletions: const [1, 2, 2, 4, 3, 5, 4, 5],
      perQuiz: const [
        ClassroomQuizAnalytics(
            quizId: 'quiz-1',
            title: 'اختبار الانقسام الخلوي',
            solved: 14,
            attempts: 16,
            avgPercent: 82),
        ClassroomQuizAnalytics(
            quizId: 'quiz-2',
            title: 'الوراثة المندلية',
            solved: 10,
            attempts: 10,
            avgPercent: 74),
      ],
      assignmentCount: 2,
      submittedCount: 5,
      gradedCount: 3,
      avgGradePercent: 84,
      attendance30d: const {
        'present': 40,
        'late': 6,
        'excused': 2,
        'absent': 4,
      },
      topStudents: teacher
          ? const [
              ClassroomGradeRow(
                  studentId: 'عمر خالد',
                  studentName: 'عمر خالد',
                  avgScore: 92,
                  completedQuizzes: 14),
              ClassroomGradeRow(
                  studentId: 'ليلى حسن',
                  studentName: 'ليلى حسن',
                  avgScore: 84,
                  completedQuizzes: 9),
            ]
          : const [],
    );
  }

  @override
  Future<List<ClassroomLesson>> loadClassroomLessons(String classId) async {
    final now = DateTime.now();
    return [
      ClassroomLesson(
        id: 'lesson-1',
        title: 'حصة الانقسام الخلوي',
        videoUrl: 'https://www.youtube.com/watch?v=dQw4w9WgXcQ',
        description: 'شرح الميتوزي خطوة بخطوة.',
        creatorName: 'يوسف',
        viewCount: 42,
        createdAt: now.subtract(const Duration(days: 1)),
      ),
      ClassroomLesson(
        id: 'lesson-2',
        title: 'بث مراجعة الوراثة',
        videoUrl: 'https://example.org/live',
        creatorName: 'يوسف',
        videoType: 'live',
        isLive: true,
        viewCount: 7,
        createdAt: now,
      ),
    ];
  }
}

Future<void> _pumpTab(
  WidgetTester tester, {
  required bool teacher,
  required ClassroomTab tab,
  TabsStub? stub,
}) async {
  tester.view.physicalSize = const Size(390 * 2, 844 * 2);
  tester.view.devicePixelRatio = 2;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(MaterialApp(
    debugShowCheckedModeBanner: false,
    theme: QsTheme.light(),
    locale: const Locale('ar'),
    builder: (context, child) => Directionality(
      textDirection: TextDirection.rtl,
      child: child!,
    ),
    home: ClassroomWorkspaceScreen(
      repository: stub ?? TabsStub(teacher: teacher),
      classroom: teacher ? teacherClassFixture : studentClassFixture,
      initialTab: tab,
    ),
  ));
  for (var i = 0; i < 6; i++) {
    await tester.pump(const Duration(milliseconds: 300));
  }
}

void main() {
  group('tab models', () {
    test('assignment due wording against the calendar day', () {
      final now = DateTime(2026, 12, 13, 18);
      ClassroomAssignment due(int day) => ClassroomAssignment(
            id: 'a',
            title: 'واجب',
            dueDate: DateTime(2026, 12, day),
          );
      expect(due(13).dueLabel(now), 'مستحق النهاردة');
      expect(due(14).dueLabel(now), 'مستحق بكرة');
      expect(due(20).dueLabel(now), 'مستحق بعد 7 يوم');
      expect(due(11).dueLabel(now), 'فات ميعاده من 2 يوم');
      expect(due(11).isOverdue(now), isTrue);
      expect(due(13).isOverdue(now), isFalse);
    });

    test('challenge progress and season parsing are fail-soft', () {
      const challenge = ClassroomChallenge(
        id: 'c',
        title: 'تحدي',
        targetCount: 20,
        currentCount: 14,
      );
      expect(challenge.remaining, 6);
      expect(challenge.fraction, closeTo(0.7, 0.001));
      expect(challenge.completed, isFalse);
      expect(ActiveSeason.fromPayload(const {'season': null}), isNull);
      final season = ActiveSeason.fromPayload(const {
        'season': {'id': 's1', 'name': 'Season', 'name_ar': 'الموسم'},
        'completed_quizzes': 2,
        'choices': [
          {
            'key': 'focus_points',
            'type': 'points',
            'amount': 120,
            'required_quizzes': 3,
          },
        ],
        'claimed_choice': null,
      });
      expect(season?.name, 'الموسم');
      expect(season?.requiredQuizzes, 3);
      expect(season?.choices.single.label, '120 نقطة');
    });

    test('lesson youtube id and file size wording', () {
      const lesson = ClassroomLesson(
        id: 'l',
        title: 'حصة',
        videoUrl: 'https://youtu.be/dQw4w9WgXcQ',
      );
      expect(lesson.youtubeId, 'dQw4w9WgXcQ');
      expect(lesson.thumbnailUrl, contains('dQw4w9WgXcQ'));
      const file = ClassroomSharedFile(
        id: 'f',
        name: 'ملخص.pdf',
        fileType: 'pdf',
        sizeBytes: 1536 * 1024,
      );
      expect(file.sizeLabel, '1.5 ميجابايت');
      expect(file.hasUrl, isFalse);
    });

    test('payload parsers drop id-less rows', () {
      final data = ClassroomQuizzesData.fromPayload(const {
        'quizzes': [
          {'id': 'q1', 'title': 'اختبار', 'question_count': 5},
          {'title': 'من غير رقم'},
        ],
        'progress': [
          {
            'quiz_id': 'q1',
            'rows': [
              {
                'student_id': 's1',
                'student_name': 'عمر',
                'completed': true,
                'score': 4,
                'total_questions': 5,
              },
            ],
          },
        ],
      });
      expect(data.quizzes.length, 1);
      expect(data.progress['q1']?.single.score, 4);
    });
  });

  group('tabs render for the teacher', () {
    for (final (tab, needle) in [
      (ClassroomTab.quizzes, 'اختبار للفصل'),
      (ClassroomTab.assignments, 'إضافة تكليف دراسي'),
      (ClassroomTab.challenges, 'تحديات الفصل التعاونية'),
      (ClassroomTab.files, 'حقيبة الملفات'),
      (ClassroomTab.attendance, 'سجل الحضور اليومي'),
      (ClassroomTab.grades, 'دفتر درجات الطلاب'),
      (ClassroomTab.calendar, 'التقويم الدراسي للفصل'),
      (ClassroomTab.analytics, 'تحليلات أداء الفصل'),
      (ClassroomTab.lessons, 'الحصص المباشرة والفيديوهات'),
    ]) {
      testWidgets('${tab.name} shows its rows', (tester) async {
        await _pumpTab(tester, teacher: true, tab: tab);
        expect(find.textContaining(needle), findsWidgets);
        expect(tester.takeException(), isNull);
      });
    }

    testWidgets('quizzes tab shows teacher stats and progress door',
        (tester) async {
      await _pumpTab(tester, teacher: true, tab: ClassroomTab.quizzes);
      expect(find.textContaining('نسبة الحل'), findsWidgets);
      expect(find.textContaining('تقرير الحل'), findsWidgets);
    });

    testWidgets('assignments tab shows submissions to grade', (tester) async {
      await _pumpTab(tester, teacher: true, tab: ClassroomTab.assignments);
      expect(find.textContaining('تصحيح ورصد'), findsWidgets);
      expect(find.textContaining('عمر خالد'), findsWidgets);
    });

    testWidgets('attendance marking calls the repository', (tester) async {
      final stub = TabsStub(teacher: true);
      await _pumpTab(tester,
          teacher: true, tab: ClassroomTab.attendance, stub: stub);
      // كريم has no mark yet; scroll to his row and tap «غائب».
      await tester.scrollUntilVisible(
        find.text('كريم سامي'),
        300,
        scrollable: find.byType(Scrollable).last,
      );
      await tester.pump(const Duration(milliseconds: 300));
      await tester.tap(find.text('غائب').last);
      await tester.pump(const Duration(milliseconds: 300));
      expect(stub.calls, contains('mark:s3:absent'));
    });
  });

  group('tabs render for the student', () {
    testWidgets('assignments: submit door and graded feedback', (tester) async {
      await _pumpTab(tester, teacher: false, tab: ClassroomTab.assignments);
      expect(find.textContaining('تقديم الحل الآن'), findsWidgets);
      expect(find.textContaining('تم التصحيح: 88/100'), findsWidgets);
      expect(find.textContaining('إضافة تكليف'), findsNothing);
    });

    testWidgets('grades: only my row, no peer names in the table',
        (tester) async {
      await _pumpTab(tester, teacher: false, tab: ClassroomTab.grades);
      expect(find.textContaining('عمر خالد (أنت)'), findsWidgets);
      expect(find.textContaining('ليلى حسن'), findsNothing);
      expect(find.textContaining('تفاصيل تكليفاتي'), findsWidgets);
    });

    testWidgets('quizzes: solved pill, no teacher doors', (tester) async {
      await _pumpTab(tester, teacher: false, tab: ClassroomTab.quizzes);
      expect(find.textContaining('حليته 8/10'), findsWidgets);
      expect(find.textContaining('اختبار للفصل'), findsNothing);
    });

    testWidgets('challenges: claim door on the completed challenge',
        (tester) async {
      await _pumpTab(tester, teacher: false, tab: ClassroomTab.challenges);
      expect(find.textContaining('استلم المكافأة'), findsWidgets);
      expect(find.textContaining('مساهماتك'), findsWidgets);
      // The season section sits below the fold; scroll to it.
      await tester.scrollUntilVisible(
        find.textContaining('سباق التعلّم'),
        300,
        scrollable: find.byType(Scrollable).last,
      );
      expect(find.textContaining('اختر هذه المكافأة'), findsWidgets);
    });

    testWidgets('files: registry honesty and link row', (tester) async {
      await _pumpTab(tester, teacher: false, tab: ClassroomTab.files);
      expect(find.textContaining('سجل بس'), findsWidgets);
      expect(find.textContaining('محاكاة الانقسام الخلوي'), findsWidgets);
    });

    testWidgets('a failing tab shows its own retry, not a blank screen',
        (tester) async {
      await _pumpTab(
        tester,
        teacher: false,
        tab: ClassroomTab.analytics,
        stub: _FailingStub(),
      );
      expect(find.textContaining('تعذر تحميل التبويب ده'), findsWidgets);
    });
  });
}

class _FailingStub extends TabsStub {
  _FailingStub() : super(teacher: false);

  @override
  Future<ClassroomAnalytics> loadClassroomAnalytics(String classId) async {
    throw const MobileSessionException('القسم ده لسه بيتفعّل على السيرفر.');
  }
}
