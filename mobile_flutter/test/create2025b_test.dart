// Create rotation, 3rd pass slice B: the explanation a question
// publishes is editable on its card, MCQ options can grow/shrink
// within the server's 2–8 with the key following its own option, a
// صح/خطأ pair cannot be edited into another pair, an empty time
// limit is an open quiz, unsafe image links never publish, fields
// that arrived past their caps refuse in words, and a question can
// be copied (without its stored id) and moved.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quizspace_mobile/design/qs_tokens.dart';
import 'package:quizspace_mobile/screens/quiz_creator_screen.dart';

QuizQuestionDraft _mcq({int options = 4, int key = 2}) {
  final draft = QuizQuestionDraft(optionCount: options);
  draft.question.text = 'سؤال؟';
  const texts = ['أ', 'ب', 'ج', 'د', 'هـ', 'و', 'ز', 'ح'];
  for (var i = 0; i < options; i++) {
    draft.options[i].text = texts[i];
  }
  draft.correctIndex = key;
  return draft;
}

void main() {
  group('time limit', () {
    test('empty is open, bounds and Arabic digits parse', () {
      expect(creatorParseTimeLimit(''), 0);
      expect(creatorParseTimeLimit('  '), 0);
      expect(creatorParseTimeLimit('0'), 0);
      expect(creatorParseTimeLimit('٤٥'), 45);
      expect(creatorParseTimeLimit('1440'), 1440);
      expect(creatorParseTimeLimit('1441'), isNull);
      expect(creatorParseTimeLimit('99999999999999999999'), isNull);
      expect(creatorParseTimeLimit('-5'), isNull);
    });
  });

  group('image links', () {
    test('only http/https with a host survive', () {
      expect(creatorSafeImageUrl(' https://example.com/a.png '),
          'https://example.com/a.png');
      expect(creatorSafeImageUrl('http://example.com/a.png'),
          'http://example.com/a.png');
      expect(creatorSafeImageUrl('javascript:alert(1)'), '');
      expect(creatorSafeImageUrl('data:image/png;base64,AAAA'), '');
      expect(creatorSafeImageUrl('/relative/a.png'), '');
      expect(creatorSafeImageUrl('example.com/a.png'), '');
      expect(creatorSafeImageUrl(''), '');
    });

    test('a landed unsafe figure is dropped and flagged, not published', () {
      final draft = QuizQuestionDraft.fromMap({
        'type': 'mcq',
        'text': 'سؤال بصورة؟',
        'options': ['أ', 'ب'],
        'correctIndex': 0,
        'imageUrl': 'data:image/png;base64,AAAA',
      });
      expect(draft.imageUrl, '');
      expect(draft.imageUrlDropped, isTrue);
      expect(draft.toMap().containsKey('imageUrl'), isFalse);
      draft.dispose();
    });

    test('a safe figure still publishes', () {
      final draft = _mcq(options: 2, key: 0)
        ..imageUrl = 'https://example.com/fig.png';
      expect(draft.toMap()['imageUrl'], 'https://example.com/fig.png');
      draft.dispose();
    });
  });

  group('publish field caps', () {
    test('over-cap fields and question count refuse in words', () {
      expect(
        creatorPublishFieldError(
          title: 'اختبار',
          description: '',
          category: 'عام',
          questionCount: 3,
        ),
        isNull,
      );
      expect(
        creatorPublishFieldError(
          title: 'ا' * 161,
          description: '',
          category: 'عام',
          questionCount: 3,
        ),
        contains('160'),
      );
      expect(
        creatorPublishFieldError(
          title: 'اختبار',
          description: 'ا' * 4001,
          category: 'عام',
          questionCount: 3,
        ),
        contains('4000'),
      );
      expect(
        creatorPublishFieldError(
          title: 'اختبار',
          description: '',
          category: 'ا' * 81,
          questionCount: 3,
        ),
        contains('80'),
      );
      expect(
        creatorPublishFieldError(
          title: 'اختبار',
          description: '',
          category: 'عام',
          questionCount: 201,
        ),
        contains('200'),
      );
    });
  });

  group('option slots', () {
    test('a two-option question can grow to eight, no further', () {
      final draft = _mcq(options: 2, key: 1);
      for (var i = 0; i < 6; i++) {
        expect(draft.addOption(), isTrue);
      }
      expect(draft.options.length, 8);
      expect(draft.addOption(), isFalse);
      expect(draft.correctIndex, 1);
      draft.dispose();
    });

    test('removing an earlier option moves the key with its option', () {
      final draft = _mcq(key: 2); // ج
      expect(draft.removeOptionAt(0), isTrue);
      expect(draft.options.map((o) => o.text), ['ب', 'ج', 'د']);
      expect(draft.correctIndex, 1);
      expect(draft.options[draft.correctIndex].text, 'ج');
      expect(draft.keyNeedsReview, isFalse);
      expect(draft.isComplete, isTrue);
      draft.dispose();
    });

    test('removing the marked option flags review, never re-keys', () {
      final draft = _mcq(key: 2);
      expect(draft.removeOptionAt(2), isTrue);
      expect(draft.keyNeedsReview, isTrue);
      expect(draft.isComplete, isFalse);
      draft.dispose();
    });

    test('options never shrink below two; TF and essay refuse', () {
      final two = _mcq(options: 2, key: 0);
      expect(two.removeOptionAt(0), isFalse);
      expect(two.options.length, 2);
      two.dispose();

      final tf = QuizQuestionDraft.fromMap({
        'type': 'tf',
        'text': 'سؤال؟',
        'options': ['صح', 'خطأ'],
        'correctIndex': 0,
      });
      expect(tf.addOption(), isFalse);
      expect(tf.removeOptionAt(0), isFalse);
      tf.dispose();

      final essay = QuizQuestionDraft(type: 'essay');
      expect(essay.addOption(), isFalse);
      expect(essay.removeOptionAt(0), isFalse);
      essay.dispose();
    });
  });

  group('true/false pair', () {
    test('an edited pair is not complete', () {
      final draft = QuizQuestionDraft.fromMap({
        'type': 'tf',
        'text': 'سؤال؟',
        'options': ['صح', 'خطأ'],
        'correctIndex': 1,
      });
      expect(draft.isComplete, isTrue);
      draft.options[0].text = 'نعم';
      draft.options[1].text = 'لا';
      expect(draft.isComplete, isFalse);
      draft.options[0].text = 'خطأ';
      draft.options[1].text = 'صح';
      expect(draft.isComplete, isFalse);
      draft.dispose();
    });
  });

  group('duplicate', () {
    test('copy carries content and key state, never the stored id', () {
      final draft = _mcq(key: 3)
        ..questionId = 'stored-row-1'
        ..explanation.text = 'لأن كده'
        ..imageUrl = 'https://example.com/fig.png'
        ..keyNeedsReview = true;
      final copy = draft.duplicate();
      expect(copy.questionId, isNull);
      expect(copy.toMap().containsKey('id'), isFalse);
      expect(copy.question.text, draft.question.text);
      expect(copy.options.map((o) => o.text), ['أ', 'ب', 'ج', 'د']);
      expect(copy.correctIndex, 3);
      expect(copy.keyNeedsReview, isTrue);
      expect(copy.explanation.text, 'لأن كده');
      expect(copy.imageUrl, 'https://example.com/fig.png');
      // Editing the copy does not touch the original.
      copy.options[0].text = 'اتغيرت';
      expect(draft.options[0].text, 'أ');
      copy.dispose();
      draft.dispose();
    });

    test('a copy through an essay detour keeps its set-aside options', () {
      final draft = _mcq(key: 1);
      draft.setType('essay');
      final copy = draft.duplicate();
      copy.setType('mcq');
      expect(copy.options.map((o) => o.text), ['أ', 'ب', 'ج', 'د']);
      expect(copy.correctIndex, 1);
      copy.dispose();
      draft.dispose();
    });
  });

  group('question card', () {
    testWidgets('explanation is editable, options grow, copy and move work',
        (tester) async {
      tester.view.physicalSize = const Size(780, 3200);
      tester.view.devicePixelRatio = 2;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final title = TextEditingController(text: 'اختبار تجريبي');
      final description = TextEditingController();
      final category = TextEditingController(text: 'عام');
      final timeLimit = TextEditingController(text: '');
      final first = _mcq(options: 2, key: 0)
        ..explanation.text = 'شرح جاهز من الاستخراج';
      final second = _mcq(options: 2, key: 1)..question.text = 'سؤال تاني؟';
      final questions = <QuizQuestionDraft>[first, second];
      addTearDown(() {
        title.dispose();
        description.dispose();
        category.dispose();
        timeLimit.dispose();
        for (final q in questions) {
          q.dispose();
        }
      });

      await tester.pumpWidget(
        MaterialApp(
          theme: QsTheme.light(),
          locale: const Locale('ar'),
          builder: (context, child) => Directionality(
            textDirection: TextDirection.rtl,
            child: child ?? const SizedBox.shrink(),
          ),
          home: Scaffold(
            body: StatefulBuilder(
              builder: (context, setState) => QuizCreatorForm(
                formKey: GlobalKey<FormState>(),
                titleController: title,
                descriptionController: description,
                categoryController: category,
                timeLimitController: timeLimit,
                questions: questions,
                saving: false,
                error: null,
                onAddQuestion: () =>
                    setState(() => questions.add(QuizQuestionDraft())),
                onRemoveQuestion: (index) =>
                    setState(() => questions.removeAt(index).dispose()),
                onDuplicateQuestion: (index) => setState(
                  () =>
                      questions.insert(index + 1, questions[index].duplicate()),
                ),
                onMoveQuestion: (index, delta) => setState(() {
                  final item = questions.removeAt(index);
                  questions.insert(index + delta, item);
                }),
                onSave: () async {},
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('التالي'));
      await tester.pumpAndSettle();

      // The landed explanation stands on the card, editable.
      expect(find.text('شرح الإجابة (اختياري)'), findsWidgets);
      expect(find.text('شرح جاهز من الاستخراج'), findsOneWidget);

      // Grow the first question from two options to three.
      await tester.tap(find.text('إضافة اختيار').first);
      await tester.pumpAndSettle();
      expect(first.options.length, 3);

      // Move the first question down, then copy what is now first.
      await tester.tap(find.text('نقل لتحت').first);
      await tester.pumpAndSettle();
      expect(identical(questions[0], second), isTrue);
      expect(identical(questions[1], first), isTrue);

      await tester.tap(find.text('نسخ السؤال').first);
      await tester.pumpAndSettle();
      expect(questions.length, 3);
      expect(questions[1].question.text, second.question.text);
      expect(identical(questions[1], second), isFalse);
    });

    testWidgets('true/false options are read-only on the card', (tester) async {
      tester.view.physicalSize = const Size(780, 3200);
      tester.view.devicePixelRatio = 2;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final title = TextEditingController(text: 'اختبار تجريبي');
      final description = TextEditingController();
      final category = TextEditingController(text: 'عام');
      final draft = QuizQuestionDraft.fromMap({
        'type': 'tf',
        'text': 'الأرض كروية؟',
        'options': ['صح', 'خطأ'],
        'correctIndex': 0,
      });
      final questions = <QuizQuestionDraft>[draft];
      addTearDown(() {
        title.dispose();
        description.dispose();
        category.dispose();
        draft.dispose();
      });

      await tester.pumpWidget(
        MaterialApp(
          theme: QsTheme.light(),
          locale: const Locale('ar'),
          builder: (context, child) => Directionality(
            textDirection: TextDirection.rtl,
            child: child ?? const SizedBox.shrink(),
          ),
          home: Scaffold(
            body: QuizCreatorForm(
              formKey: GlobalKey<FormState>(),
              titleController: title,
              descriptionController: description,
              categoryController: category,
              questions: questions,
              saving: false,
              error: null,
              onAddQuestion: () {},
              onRemoveQuestion: (_) {},
              onSave: () async {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('التالي'));
      await tester.pumpAndSettle();

      final fields = tester.widgetList<TextField>(find.byType(TextField));
      final optionFields = fields
          .where((field) => draft.options.contains(field.controller))
          .toList();
      expect(optionFields.length, 2);
      expect(optionFields.every((field) => field.readOnly), isTrue);
    });
  });
}
