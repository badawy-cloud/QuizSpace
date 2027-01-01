// A restored draft is capped at 200 questions; the cut must be disclosed,
// not silent.
import 'package:flutter_test/flutter_test.dart';
import 'package:quizspace_mobile/services/creator_draft_store.dart';

Map<String, dynamic> _draftJson(int questions) => {
      'title': 'مسودة كبيرة',
      'description': '',
      'category': 'عام',
      'time_limit': 0,
      'essay_grading_mode': 'manual',
      'cover_url': '',
      'questions': [
        for (var i = 0; i < questions; i++)
          {'type': 'mcq', 'text': 'سؤال $i', 'options': ['أ', 'ب']},
      ],
      'saved_at': DateTime.now().toIso8601String(),
    };

void main() {
  test('a draft over the cap restores 200 and discloses the rest', () {
    final draft = CreatorDraft.fromJson(_draftJson(260))!;
    expect(draft.questions, hasLength(200));
    expect(draft.droppedQuestionCount, 60);
    expect(draft.wasTruncated, isTrue);
    expect(draft.truncationNotice, contains('260'));
    expect(draft.truncationNotice, contains('60'));
  });

  test('a draft inside the cap discloses nothing', () {
    final draft = CreatorDraft.fromJson(_draftJson(12))!;
    expect(draft.questions, hasLength(12));
    expect(draft.wasTruncated, isFalse);
    expect(draft.truncationNotice, isNull);
  });

  test('the dropped count survives a re-save', () {
    final draft = CreatorDraft.fromJson(_draftJson(205))!;
    final again = CreatorDraft.fromJson(draft.toJson())!;
    expect(again.questions, hasLength(200));
    expect(again.droppedQuestionCount, 5);
  });
}
