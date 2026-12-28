// The create flow's file doors: extraction and generation are separate,
// labelled by where the answers come from, and neither falls back into the
// other. The file's name stands first, the upload is kept three hours at
// most, and «ولّد الاسم بالذكاء الاصطناعي» locks the name field until the
// AI names the quiz from its landed questions.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quizspace_mobile/design/qs_tokens.dart';
import 'package:quizspace_mobile/screens/quiz_creator_screen.dart';
import 'package:quizspace_mobile/services/extraction_errors.dart';
import 'package:quizspace_mobile/services/extraction_job_store.dart';
import 'package:quizspace_mobile/services/extraction_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('the two file doors never merge', () {
    test('literal extraction sends no count and no generation', () {
      final body = ExtractionService.jobRequestBody(
        idempotencyKey: 'ext-1',
        storagePath: 'uid/job/ورقة.pdf',
        mimeType: 'application/pdf',
        fileName: 'ورقة.pdf',
        extractionMode: 'literal',
        requestedQuestionCount: 20,
      );
      expect(body['extractionMode'], 'literal');
      expect(body.containsKey('requestedQuestionCount'), isFalse);
    });

    test('generation from a file sends its mode and count', () {
      final body = ExtractionService.jobRequestBody(
        idempotencyKey: 'ext-2',
        storagePath: 'uid/job/شرح.pdf',
        mimeType: 'application/pdf',
        fileName: 'شرح.pdf',
        extractionMode: 'generate',
        requestedQuestionCount: 20,
      );
      expect(body['extractionMode'], 'generate');
      expect(body['requestedQuestionCount'], 20);
    });

    test('a failed extraction says nothing was generated instead', () {
      final message = fileJobFailureMessage(
        mode: 'literal',
        raw: 'مفيش أسئلة صالحة اتقرأت من الملف ده.',
      );
      expect(message, contains('ما ولّدناش أسئلة جديدة بدلها'));
      expect(message, contains('توليد أسئلة جديدة'));
    });

    test('a failed generation says nothing was extracted instead', () {
      final message = fileJobFailureMessage(
        mode: 'generate',
        raw: 'مفيش أسئلة جديدة اتولّدت من شرح الملف ده.',
      );
      expect(message, contains('ما استخرجناش أسئلة موجودة في الملف بدلها'));
      expect(message, contains('استخراج الأسئلة الموجودة'));
    });

    test('a generation failure never reads as an extraction failure', () {
      // The shared job reports in extraction's words; the generation page
      // must re-say them as the generation failure they actually were.
      for (final raw in [
        'تعذر استخراج الأسئلة من الملف. جرّب ملفًا آخر.',
        'خدمة الاستخراج غير متاحة الآن. حاول مرة أخرى.',
        'سجّل الدخول أولًا لاستخراج الأسئلة من ملف.',
        'استخراج الأسئلة من الملفات متاح لأعضاء الباقات المدفوعة فقط.',
        'مفيش أسئلة اتقرأت من الملف ده.',
        'الملف فاضي. اختر ملفًا فيه أسئلة.',
      ]) {
        final message = fileJobFailureMessage(mode: 'generate', raw: raw);
        expect(message, isNot(contains('تعذر استخراج')), reason: raw);
        expect(message, isNot(contains('خدمة الاستخراج')), reason: raw);
        expect(
            message.contains('توليد') ||
                message.contains('اتولّدت') ||
                message.contains('شرح'),
            isTrue,
            reason: raw);
      }
      final login = fileJobFailureMessage(
        mode: 'generate',
        raw: 'سجّل الدخول أولًا لاستخراج الأسئلة من ملف.',
      );
      expect(login, contains('سجّل الدخول أولًا لتوليد أسئلة جديدة من ملف'));
    });

    test('the upload is kept three hours at most, and said so', () {
      expect(ExtractionService.retention, const Duration(hours: 3));
      expect(extractionRetentionNote, contains('3 ساعات بالكتير'));
      expect(extractionRetentionNote, contains('بيتحذف'));
      expect(extractionJobExpiredMessage, contains('3 ساعات'));
    });

    test('a stored job remembers which door started it', () async {
      SharedPreferences.setMockInitialValues({});
      const store = ExtractionJobStore();
      await store.save(
        memberId: 'member-a',
        jobId: 'job-g',
        fileName: 'شرح.pdf',
        extractionMode: 'generate',
      );
      final stored = await store.read('member-a');
      expect(stored!.extractionMode, 'generate');
      expect(stored.fileName, 'شرح.pdf');
    });
  });

  group('the basics step', () {
    Future<void> pumpForm(
      WidgetTester tester, {
      required void Function(String mode) onDoor,
      bool aiTitleLocked = false,
      VoidCallback? onToggleAiTitle,
    }) async {
      tester.view.physicalSize = const Size(780, 1688);
      tester.view.devicePixelRatio = 2;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final title = TextEditingController();
      final description = TextEditingController();
      final category = TextEditingController(text: 'عام');
      final timeLimit = TextEditingController(text: '0');
      final questions = [QuizQuestionDraft()];
      addTearDown(() {
        title.dispose();
        description.dispose();
        category.dispose();
        timeLimit.dispose();
        for (final question in questions) {
          question.dispose();
        }
      });
      var mode = 'literal';
      var count = 10;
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
                onToggleAiTitle: onToggleAiTitle ?? () {},
                aiTitleLocked: aiTitleLocked,
                sourceFileName: 'امتحان الأحياء.pdf',
                fileMode: mode,
                fileQuestionCount: count,
                onFileModeChanged: (next) => setState(() => mode = next),
                onOpenFileDoor: onDoor,
                onFileQuestionCountChanged: (next) =>
                    setState(() => count = next),
                questions: questions,
                saving: false,
                error: null,
                onAttach: () async {},
                onAddQuestion: () {},
                onRemoveQuestion: (_) {},
                onSave: () async {},
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    testWidgets('the file name stands first, over both labelled doors',
        (tester) async {
      await pumpForm(tester, onDoor: (_) {});

      expect(find.text('امتحان الأحياء.pdf'), findsOneWidget);
      expect(find.text('استخراج الأسئلة الموجودة'), findsOneWidget);
      expect(find.text('الأسئلة والإجابات من الملف نفسه، من غير توليد.'),
          findsOneWidget);
      expect(find.text('توليد أسئلة جديدة من ملف'), findsOneWidget);
      expect(find.text('أسئلة جديدة مكتوبة من شرح الملف، بالعدد اللي تختاره.'),
          findsOneWidget);
      expect(find.textContaining('3 ساعات بالكتير'), findsOneWidget);
      // The name field is under the file card, not over it.
      expect(
        tester.getTopLeft(find.text('امتحان الأحياء.pdf')).dy,
        lessThan(tester.getTopLeft(find.text('بيانات الاختبار')).dy),
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets('tapping a door opens its page, count not squeezed here',
        (tester) async {
      final chosen = <String>[];
      await pumpForm(tester, onDoor: chosen.add);

      // The whole process lives on the door's own page now: no count
      // chips and no attach button squeezed into the basics step.
      expect(find.text('عدد الأسئلة الجديدة'), findsNothing);
      expect(find.text('إرفاق ملف وتوليد أسئلة جديدة'), findsNothing);
      await tester.tap(find.text('توليد أسئلة جديدة من ملف'));
      await tester.pumpAndSettle();

      expect(chosen, ['generate']);
      expect(find.text('عدد الأسئلة الجديدة'), findsNothing);

      await tester.tap(find.text('استخراج الأسئلة الموجودة'));
      await tester.pumpAndSettle();
      expect(chosen, ['generate', 'literal']);
      expect(tester.takeException(), isNull);
    });

    testWidgets('a locked AI name disables the field and lets basics pass',
        (tester) async {
      await pumpForm(tester, onDoor: (_) {}, aiTitleLocked: true);

      final field = tester.widget<TextFormField>(
        find.byType(TextFormField).first,
      );
      expect(field.enabled, isFalse);
      expect(
        find.text('الاسم مقفول وهيتولّد بعد الأسئلة — اضغط للإلغاء'),
        findsOneWidget,
      );

      // No name typed, yet التالي proceeds: the name arrives with the
      // questions. The questions step is where it lands.
      await tester.tap(find.text('التالي'));
      await tester.pumpAndSettle();
      expect(find.text('إضافة الأسئلة'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });
}
