// Performance rotation 12:55 slice C — «مذاكرتي» hub/detail/section:
// memoised quiz refs, one-pass subject counts, capped explanation
// preview and percent-throttled upload progress. Each helper must
// return exactly what the old per-rebuild computation returned.
import 'package:flutter_test/flutter_test.dart';
import 'package:quizspace_mobile/models/inbox_models.dart';
import 'package:quizspace_mobile/models/profile_models.dart';
import 'package:quizspace_mobile/models/study_subjects_models.dart';
import 'package:quizspace_mobile/screens/study_hub_screen.dart';
import 'package:quizspace_mobile/screens/study_subject_detail_screen.dart';
import 'package:quizspace_mobile/screens/study_subjects_section.dart';
import 'package:quizspace_mobile/services/study_planner.dart';

StudyExplanation _explanation(String id, {String status = 'completed'}) =>
    StudyExplanation(
      id: id,
      subjectId: 'subject-1',
      title: 'شرح $id',
      bodyMd: 'نص',
      status: status,
    );

StudyMaterial _material(
  String id, {
  StudyMaterialType type = StudyMaterialType.lecture,
  bool completed = false,
  List<StudyExplanation> explanations = const [],
  int quizzes = 0,
}) =>
    StudyMaterial(
      id: id,
      subjectId: 'subject-1',
      type: type,
      title: 'عنصر $id',
      completed: completed,
      explanations: explanations,
      quizzes: [
        for (var i = 0; i < quizzes; i++)
          StudyLinkedQuiz(quizId: '$id-quiz-$i', title: 'اختبار'),
      ],
    );

StudySubject _subject() => StudySubject(
      id: 'subject-1',
      name: 'تشريح',
      targetMonth: '2027-01',
      materials: [
        _material('lec-1',
            completed: true,
            explanations: [
              _explanation('e1'),
              _explanation('e2', status: 'pending'),
            ],
            quizzes: 2),
        _material('lec-2'),
        _material('sec-1',
            type: StudyMaterialType.section,
            completed: true,
            explanations: [_explanation('e3')],
            quizzes: 1),
      ],
      subjectExplanations: [
        _explanation('general-1'),
        _explanation('general-2', status: 'failed'),
      ],
    );

void main() {
  group('StudyQuizRefsCache', () {
    final own = [
      const QuizModel(id: 'q1', title: 'أول', category: 'تشريح'),
      const QuizModel(id: 'q2', title: 'تاني'),
    ];
    final bookmarks = [
      const BookmarkedQuiz(
        quizId: 'q1',
        quiz: QuizModel(id: 'q1', title: 'أول'),
      ),
      const BookmarkedQuiz(
        quizId: 'q3',
        quiz: QuizModel(id: 'q3', title: 'محفوظ'),
      ),
      const BookmarkedQuiz(quizId: 'gone'),
    ];
    const snapshot = [StudyQuizRef(id: 'snap', title: 'محفوظة')];

    test('merges own + bookmarked exactly like the old build', () {
      final refs = StudyQuizRefsCache()
          .resolve(own: own, bookmarks: bookmarks, snapshot: snapshot);
      expect(refs.map((r) => r.id), ['q1', 'q2', 'q3']);
      expect(refs[0].own, isTrue);
      expect(refs[0].bookmarked, isTrue);
      expect(refs[1].bookmarked, isFalse);
      expect(refs[2].own, isFalse);
      expect(refs[2].bookmarked, isTrue);
    });

    test('same input instances return the identical list (no rebuild)', () {
      final cache = StudyQuizRefsCache();
      final first =
          cache.resolve(own: own, bookmarks: bookmarks, snapshot: snapshot);
      final second =
          cache.resolve(own: own, bookmarks: bookmarks, snapshot: snapshot);
      expect(identical(first, second), isTrue);
    });

    test('a replaced input list recomputes', () {
      final cache = StudyQuizRefsCache();
      final first =
          cache.resolve(own: own, bookmarks: bookmarks, snapshot: snapshot);
      final second = cache.resolve(
        own: [...own, const QuizModel(id: 'q4', title: 'جديد')],
        bookmarks: bookmarks,
        snapshot: snapshot,
      );
      expect(identical(first, second), isFalse);
      expect(second.map((r) => r.id), contains('q4'));
    });

    test('snapshot only when neither source answered', () {
      final cache = StudyQuizRefsCache();
      expect(
        cache.resolve(own: null, bookmarks: null, snapshot: snapshot),
        same(snapshot),
      );
      // Profile answered with zero quizzes: no snapshot fallback.
      expect(
        cache.resolve(own: const [], bookmarks: null, snapshot: snapshot),
        isEmpty,
      );
    });
  });

  group('studySubjectCardStats / studySubjectGroups', () {
    test('card stats match the model getters in one pass', () {
      final subject = _subject();
      final stats = studySubjectCardStats(subject);
      expect(stats.lectures, subject.lectures.length);
      expect(stats.sections, subject.sections.length);
      expect(stats.explanations, subject.explanationsCount);
      expect(stats.quizzes, subject.quizzesCount);
      expect(stats.completed, subject.completedCount);
      expect(stats.progressPercent, subject.progressPercent);
      // Pending/failed explanations never count.
      expect(stats.explanations, 3);
    });

    test('groups split and count done per type', () {
      final subject = _subject();
      final groups = studySubjectGroups(subject);
      expect(groups.lectures.map((m) => m.id), ['lec-1', 'lec-2']);
      expect(groups.sections.map((m) => m.id), ['sec-1']);
      expect(groups.lecturesDone, 1);
      expect(groups.sectionsDone, 1);
      expect(groups.completed, subject.completedCount);
      expect(groups.explanations, subject.explanationsCount);
    });

    test('empty subject reads as zeroes, not a crash', () {
      const empty =
          StudySubject(id: 's', name: 'فاضية', targetMonth: '2027-01');
      final stats = studySubjectCardStats(empty);
      expect(stats.progressPercent, 0);
      expect(stats.completed, 0);
      final groups = studySubjectGroups(empty);
      expect(groups.lectures, isEmpty);
      expect(groups.sections, isEmpty);
    });
  });

  group('studyExplanationPreview', () {
    test('short body is flattened exactly as before', () {
      expect(studyExplanationPreview('سطر\nسطر تاني'), 'سطر سطر تاني');
      expect(studyExplanationPreview(''), '');
    });

    test('long body is capped before flattening', () {
      final body = '${'أ' * 500}\n${'ب' * 5000}';
      final preview = studyExplanationPreview(body);
      expect(preview.length, 400);
      expect(preview, 'أ' * 400);
      // The visible head is unchanged from the old full flatten.
      expect(body.replaceAll('\n', ' ').startsWith(preview), isTrue);
    });
  });

  group('studyUploadProgressWorthRebuild', () {
    test('ticks inside the same rounded percent are skipped', () {
      expect(studyUploadProgressWorthRebuild(0.401, 0.404), isFalse);
      expect(studyUploadProgressWorthRebuild(0.401, 0.406), isTrue);
      expect(studyUploadProgressWorthRebuild(null, 0.1), isTrue);
      expect(studyUploadProgressWorthRebuild(0.99, 1.0), isTrue);
    });
  });
}
