// Classrooms core: model parsing, role rules, the 14-tab shell spec
// and the join deep link.
import 'package:flutter_test/flutter_test.dart';
import 'package:quizspace_mobile/models/classroom_models.dart';
import 'package:quizspace_mobile/screens/classroom_workspace_screen.dart';
import 'package:quizspace_mobile/services/deep_link_service.dart';

void main() {
  group('ClassroomSummary', () {
    test('parses the server shape and role labels', () {
      final classroom = ClassroomSummary.fromMap(const {
        'id': 'c1',
        'name': 'أحياء تانية ثانوي',
        'code': 'ABC123',
        'created_by': 'teacher-1',
        'creator_name': 'أستاذة سارة',
        'my_role': 'co-moderator',
        'member_count': 31,
        'allow_student_messages': false,
        'allow_student_media': true,
        'created_at': '2026-12-01T10:00:00Z',
      });
      expect(classroom.roleLabel, 'مشرف مساعد');
      expect(classroom.isCreator, isFalse);
      expect(classroom.memberCount, 31);
      // A co-moderator posts even when student messages are closed —
      // the web's rule, mirrored server-side.
      expect(classroom.canSendMessages, isTrue);
    });

    test('a student is bound by the teacher toggle; missing fields fail soft',
        () {
      final student = ClassroomSummary.fromMap(const {
        'id': 'c2',
        'name': 'فيزياء',
        'code': 'XYZ789',
        'my_role': 'student',
        'allow_student_messages': false,
      });
      expect(student.canSendMessages, isFalse);
      expect(student.roleLabel, 'طالب');
      expect(student.creatorName, '');
      final empty = ClassroomSummary.fromMap(const {});
      expect(empty.myRole, 'student');
      expect(empty.allowStudentMessages, isTrue);
    });
  });

  group('ClassroomWorkspace', () {
    test('parses members, announcements and counts; avg skips the teacher', () {
      final workspace = ClassroomWorkspace.fromPayload(const {
        'classroom': {
          'id': 'c1',
          'name': 'أحياء',
          'code': 'ABC123',
          'created_by': 't1',
          'creator_name': 'سارة',
          'my_role': 'creator',
          'member_count': 3,
        },
        'members': [
          {
            'student_id': 't1',
            'student_name': 'سارة',
            'role': 'creator',
            'is_me': true,
          },
          {
            'student_id': 's1',
            'student_name': 'عمر',
            'role': 'student',
            'avg_score': 80,
            'completed_quizzes': 4,
          },
          {
            'student_id': 's2',
            'student_name': 'ليلى',
            'role': 'co-moderator',
            'avg_score': 100,
          },
          {'student_id': '', 'student_name': 'شبح'},
        ],
        'announcements': [
          {
            'id': 'a1',
            'content': 'الامتحان يوم الخميس',
            'priority': 'urgent',
            'posted_by_name': 'سارة',
            'reactions': {'👍': 3, '❤️': 1},
          },
        ],
        'counts': {'quizzes': 5, 'assignments': 2, 'files': 1, 'lessons': 0},
      });
      expect(workspace.members.length, 3);
      expect(workspace.classAvgScore, 90);
      expect(workspace.quizCount, 5);
      expect(workspace.announcements.single.priorityLabel, 'عاجل');
      expect(workspace.announcements.single.reactions['👍'], 3);
    });

    test('no scored students means no invented average', () {
      final workspace = ClassroomWorkspace.fromPayload(const {
        'classroom': {'id': 'c1'},
        'members': [
          {'student_id': 's1', 'student_name': 'عمر', 'role': 'student'},
        ],
      });
      expect(workspace.classAvgScore, isNull);
    });
  });

  group('member presence', () {
    test('web thresholds: 5 online, 30 away, then offline', () {
      final now = DateTime(2026, 12, 13, 12);
      ClassroomMember at(Duration ago) => ClassroomMember(
            studentId: 's',
            name: 'عمر',
            role: 'student',
            lastActive: now.subtract(ago),
          );
      expect(at(const Duration(minutes: 3)).presenceLabel(now), 'متصل الآن');
      expect(at(const Duration(minutes: 20)).presenceLabel(now), 'غير نشط');
      expect(at(const Duration(hours: 2)).presenceLabel(now), 'غير متصل');
      expect(
        const ClassroomMember(studentId: 's', name: 'عمر', role: 'student')
            .presenceLabel(now),
        isNull,
      );
    });
  });

  group('workspace tabs', () {
    test('the web 14, in order, all implemented', () {
      expect(ClassroomTab.values.length, 14);
      expect(
        ClassroomTab.values.map((tab) => tab.name).toList(),
        [
          'overview',
          'discussion',
          'quizzes',
          'assignments',
          'challenges',
          'files',
          'members',
          'attendance',
          'announcements',
          'grades',
          'calendar',
          'analytics',
          'settings',
          'lessons',
        ],
      );
      expect(
        ClassroomTab.values.where((tab) => tab.implemented).length,
        14,
      );
    });
  });

  group('deep links', () {
    test('join link carries the code; classrooms tab is a shell tab now', () {
      expect(
        parseDeepLink('https://www.quiz-space.live/#/join/ABC123'),
        const DeepLinkTarget(DeepLinkKind.classroomJoin, 'ABC123'),
      );
      expect(
        parseDeepLink('#/dashboard/classrooms'),
        const DeepLinkTarget(DeepLinkKind.tab, 'classrooms'),
      );
    });
  });
}
