// Create rotation 14:25, agent B: a type round trip must not clear
// an untrusted key, the local autosave must carry the set-aside MCQ
// options through a صح/خطأ or مقالي detour (without leaking them into
// the publish shape), the dispose flush stays with the draft's owner,
// a generated True/False lands as صح/خطأ with its key following its
// text, the review names the default category honestly, and deleting
// a filled question asks first.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quizspace_mobile/data/quizspace_repository.dart';
import 'package:quizspace_mobile/design/qs_tokens.dart';
import 'package:quizspace_mobile/screens/quiz_creator_screen.dart';
import 'package:quizspace_mobile/services/extraction_service.dart';
import 'package:quizspace_mobile/services/mobile_ai_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

QuizQuestionDraft _mcq({bool keyNeedsReview = false}) {
  final draft = QuizQuestionDraft();
  draft.question.text = 'سؤال؟';
  draft.options[0].text = 'أ';
  draft.options[1].text = 'ب';
  draft.options[2].text = 'ج';
  draft.options[3].text = 'د';
  draft.correctIndex = 2;
  draft.keyNeedsReview = keyNeedsReview;
  return draft;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('type switch key review', () {
    test('an untrusted key stays untrusted through TF and back', () {
      final draft = _mcq(keyNeedsReview: true);
      draft.setType('tf');
      expect(draft.keyNeedsReview, isTrue);
      expect(draft.isComplete, isFalse);
      draft.setType('mcq');
      expect(draft.correctIndex, 2);
      expect(draft.keyNeedsReview, isTrue);
      expect(draft.isComplete, isFalse);
      draft.dispose();
    });

    test('a trusted key round trip still restores clean', () {
      final draft = _mcq();
      draft.setType('tf');
      expect(draft.keyNeedsReview, isTrue); // ج cannot carry into صح/خطأ
      draft.setType('mcq');
      expect(draft.correctIndex, 2);
      expect(draft.keyNeedsReview, isFalse);
      expect(draft.isComplete, isTrue);
      draft.dispose();
    });

    test('switching to TF with a blank mark flags review', () {
      final draft = QuizQuestionDraft();
      draft.question.text = 'سؤال؟';
      draft.options[1].text = 'ب';
      draft.correctIndex = 0; // marked slot is blank
      draft.setType('tf');
      expect(draft.options[0].text, 'صح');
      expect(draft.keyNeedsReview, isTrue);
      expect(draft.isComplete, isFalse);
      draft.dispose();
    });

    test('a marked صح carries into TF without a review flag', () {
      final draft = QuizQuestionDraft();
      draft.question.text = 'سؤال؟';
      draft.options[0].text = 'صح';
      draft.options[1].text = 'خطأ';
      draft.correctIndex = 1;
      draft.setType('tf');
      expect(draft.correctIndex, 1);
      expect(draft.keyNeedsReview, isFalse);
      expect(draft.isComplete, isTrue);
      draft.dispose();
    });
  });

  group('draft-only editing state', () {
    test('TF autosave keeps the stashed MCQ; publish shape does not', () {
      final draft = _mcq();
      draft.setType('tf');
      draft.correctIndex = 1;
      draft.keyNeedsReview = false;

      final publish = draft.toMap();
      expect(publish['options'], ['صح', 'خطأ']);
      expect(publish.containsKey('draftStashedOptions'), isFalse);

      final restored = QuizQuestionDraft.fromMap(draft.toMap(forDraft: true));
      expect(restored.type, 'tf');
      expect(restored.correctIndex, 1);
      restored.setType('mcq');
      expect(
        restored.options.map((option) => option.text),
        ['أ', 'ب', 'ج', 'د'],
      );
      expect(restored.correctIndex, 2);
      expect(restored.isComplete, isTrue);
      draft.dispose();
      restored.dispose();
    });

    test('essay autosave keeps its MCQ options and key', () {
      final draft = _mcq();
      draft.setType('essay');
      draft.modelAnswer.text = 'إجابة نموذجية';

      final publish = draft.toMap();
      expect(publish['options'], isEmpty);
      expect(publish.containsKey('draftOptions'), isFalse);

      final restored = QuizQuestionDraft.fromMap(draft.toMap(forDraft: true));
      expect(restored.type, 'essay');
      expect(restored.modelAnswer.text, 'إجابة نموذجية');
      restored.setType('mcq');
      expect(
        restored.options.map((option) => option.text),
        ['أ', 'ب', 'ج', 'د'],
      );
      expect(restored.correctIndex, 2);
      expect(restored.isComplete, isTrue);
      draft.dispose();
      restored.dispose();
    });

    test('the stashed review flag survives the autosave', () {
      final draft = _mcq(keyNeedsReview: true);
      draft.setType('tf');
      final restored = QuizQuestionDraft.fromMap(draft.toMap(forDraft: true));
      restored.setType('mcq');
      expect(restored.keyNeedsReview, isTrue);
      expect(restored.isComplete, isFalse);
      draft.dispose();
      restored.dispose();
    });
  });

  group('helpers', () {
    test('creatorTfKeyForOption names only صح/خطأ and true/false', () {
      expect(creatorTfKeyForOption('صح'), 0);
      expect(creatorTfKeyForOption(' خطأ '), 1);
      expect(creatorTfKeyForOption('True'), 0);
      expect(creatorTfKeyForOption('FALSE'), 1);
      expect(creatorTfKeyForOption('يمكن'), isNull);
      expect(creatorTfKeyForOption(''), isNull);
    });

    test('the review category names the published default', () {
      expect(creatorReviewCategoryLabel(''), 'عام (الافتراضي)');
      expect(creatorReviewCategoryLabel('  '), 'عام (الافتراضي)');
      expect(creatorReviewCategoryLabel(' أحياء '), 'أحياء');
    });

    test('the dispose flush stays with the draft owner', () {
      expect(
        creatorDraftFlushOwner(ownerId: 'member-a', currentId: 'member-b'),
        'member-a',
      );
      expect(
        creatorDraftFlushOwner(ownerId: '', currentId: 'member-b'),
        'member-b',
      );
    });
  });

  group('generated landing and delete', () {
    Future<void> open(
      WidgetTester tester,
      GeneratedQuizResult generated,
    ) async {
      tester.view.physicalSize = const Size(390 * 3, 900 * 3);
      tester.view.devicePixelRatio = 3;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final repository = QuizSpaceRepository(
        supabaseUrl: 'https://offline.invalid',
        supabaseAnonKey: 'offline',
      );
      await tester.pumpWidget(
        MaterialApp(
          theme: QsTheme.light(),
          locale: const Locale('ar'),
          builder: (context, child) => Directionality(
            textDirection: TextDirection.rtl,
            child: child ?? const SizedBox.shrink(),
          ),
          home: Scaffold(
            body: QuizCreatorScreen(
              repository: repository,
              extractionService: _FakeExtraction(repository),
              initialGenerated: generated,
            ),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 600));
    }

    testWidgets('a generated True/False lands as صح/خطأ, key on خطأ',
        (tester) async {
      SharedPreferences.setMockInitialValues({});
      await open(
        tester,
        const GeneratedQuizResult(
          title: 'اختبار',
          description: '',
          questions: [
            GeneratedQuestionData(
              text: 'الأرض كروية؟',
              type: 'tf',
              options: ['False', 'True'],
              correctIndex: 1,
            ),
          ],
        ),
      );
      final form =
          tester.widget<QuizCreatorForm>(find.byType(QuizCreatorForm));
      final question = form.questions.single;
      expect(question.type, 'tf');
      expect(
        question.options.map((option) => option.text),
        ['صح', 'خطأ'],
      );
      expect(question.correctIndex, 0); // True followed its text to صح
      expect(question.keyNeedsReview, isFalse);
      expect(question.isComplete, isTrue);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(milliseconds: 300));
    });

    testWidgets('deleting a filled question asks first', (tester) async {
      SharedPreferences.setMockInitialValues({});
      await open(
        tester,
        const GeneratedQuizResult(
          title: 'اختبار',
          description: '',
          questions: [
            GeneratedQuestionData(
              text: 'سؤال أول؟',
              type: 'mcq',
              options: ['أ', 'ب'],
              correctIndex: 0,
            ),
            GeneratedQuestionData(
              text: 'سؤال تاني؟',
              type: 'mcq',
              options: ['ج', 'د'],
              correctIndex: 1,
            ),
          ],
        ),
      );
      QuizCreatorForm form() =>
          tester.widget<QuizCreatorForm>(find.byType(QuizCreatorForm));
      expect(form().questions, hasLength(2));
      // The landing may leave the wizard on the basics step.
      if (find.text('أساسيات الاختبار').evaluate().isNotEmpty) {
        await tester.tap(find.text('التالي'));
        await tester.pump(const Duration(milliseconds: 500));
      }

      form().onRemoveQuestion(0);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.text('تحذف السؤال 1؟'), findsOneWidget);
      expect(form().questions, hasLength(2));

      await tester.tap(find.text('لا، سيبه'));
      await tester.pump(const Duration(milliseconds: 400));
      expect(form().questions, hasLength(2));

      form().onRemoveQuestion(0);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      await tester.tap(find.text('احذف السؤال'));
      await tester.pump(const Duration(milliseconds: 400));
      expect(form().questions, hasLength(1));
      expect(form().questions.single.question.text, 'سؤال تاني؟');

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(milliseconds: 300));
    });
  });
}

class _FakeExtraction extends ExtractionService {
  _FakeExtraction(QuizSpaceRepository repository)
      : super(repository: repository);

  @override
  String get memberId => 'member-1425-b';
}
