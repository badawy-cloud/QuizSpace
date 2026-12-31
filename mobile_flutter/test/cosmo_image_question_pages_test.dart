// Cosmo's image and question-pages actions used to parse to null on the
// phone, so a generated picture never appeared and designed questions
// arrived as words only. These tests hold the worker's shapes to the
// web's own readers (readCosmoImage / readCosmoQuestionPages in
// AIChat.tsx) and drive the square card through preparing to finished.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quizspace_mobile/design/qs_tokens.dart';
import 'package:quizspace_mobile/services/mobile_ai_service.dart';
import 'package:quizspace_mobile/widgets/cosmo_depth_widgets.dart';

Widget _app(Widget child) => MaterialApp(
  theme: QsTheme.light(),
  locale: const Locale('ar'),
  builder: (context, inner) => Directionality(
    textDirection: TextDirection.rtl,
    child: inner ?? const SizedBox.shrink(),
  ),
  home: Scaffold(
    body: SingleChildScrollView(
      padding: const EdgeInsets.all(16),
      // Phone width, the way the card sits in a bubble: at desktop width
      // the square alone would push its caption off the screen.
      child: Center(child: SizedBox(width: 360, child: child)),
    ),
  ),
);

void main() {
  group('parseCosmoAction image', () {
    test('the worker shape parses with its job and caption', () {
      final action = parseCosmoAction({
        'type': 'image',
        'jobId': 'job-1',
        'keyIndex': 2,
        'prompt': 'a cat astronaut',
        'caption': 'قطة في الفضاء',
      });
      expect(action, isA<CosmoImageAction>());
      final image = action! as CosmoImageAction;
      expect(image.jobId, 'job-1');
      expect(image.keyIndex, 2);
      expect(image.caption, 'قطة في الفضاء');
      expect(
        image.readyUrl,
        isNull,
        reason: 'a fresh job has no picture until it is polled',
      );
    });

    test('a stored card with a live link restores ready to draw', () {
      final stored = CosmoImageAction(
        jobId: 'job-2',
        keyIndex: 0,
        caption: 'منظر',
        linkUrl: 'https://example.supabase.co/object/sign/pic.png',
        linkPath: 'u1/pic.png',
        linkExpiresAt: DateTime.now().add(const Duration(days: 3)),
      ).toJson();
      expect(stored['type'], 'image');
      final restored = parseCosmoAction(stored) as CosmoImageAction;
      expect(
        restored.readyUrl,
        'https://example.supabase.co/object/sign/pic.png',
      );
      expect(restored.linkPath, 'u1/pic.png');
    });

    test('a dead link restores as a job to ask again, not a broken square', () {
      final restored = parseCosmoAction({
        'type': 'image',
        'jobId': 'job-3',
        'keyIndex': 1,
        'caption': 'منظر',
        'link': {
          'url': 'https://example.supabase.co/object/sign/old.png',
          'path': 'u1/old.png',
          'expiresAt': DateTime.now()
              .subtract(const Duration(hours: 1))
              .toIso8601String(),
        },
      }) as CosmoImageAction;
      expect(restored.readyUrl, isNull);
      expect(restored.jobId, 'job-3');
    });

    test('malformed image actions draw nothing', () {
      expect(parseCosmoAction({'type': 'image', 'keyIndex': 0}), isNull);
      expect(parseCosmoAction({'type': 'image', 'jobId': 'x'}), isNull);
      expect(
        parseCosmoAction({'type': 'image', 'jobId': 'x', 'keyIndex': 1.5}),
        isNull,
      );
      expect(
        parseCosmoAction({'type': 'image', 'jobId': '  ', 'keyIndex': 0}),
        isNull,
      );
    });
  });

  group('CosmoImageJobResult', () {
    test('succeeded carries the stored original', () {
      final result = CosmoImageJobResult.fromJson({
        'status': 'succeeded',
        'url': 'https://example.com/direct.png',
        'link': {
          'url': 'https://example.supabase.co/object/sign/pic.png',
          'path': 'u1/pic.png',
          'expiresAt': '2027-01-03T00:00:00.000Z',
        },
      });
      expect(result.status, CosmoImageJobStatus.succeeded);
      expect(
        result.imageUrl,
        'https://example.supabase.co/object/sign/pic.png',
      );
      expect(result.linkPath, 'u1/pic.png');
    });

    test('a success with no address is still processing', () {
      final result = CosmoImageJobResult.fromJson({'status': 'succeeded'});
      expect(result.status, CosmoImageJobStatus.processing);
    });

    test('failed, blocked and unknown statuses read as the web reads them', () {
      expect(
        CosmoImageJobResult.fromJson({'status': 'failed'}).status,
        CosmoImageJobStatus.failed,
      );
      expect(
        CosmoImageJobResult.fromJson({'status': 'blocked'}).status,
        CosmoImageJobStatus.blocked,
      );
      expect(
        CosmoImageJobResult.fromJson({'status': 'queued'}).status,
        CosmoImageJobStatus.processing,
      );
      expect(
        CosmoImageJobResult.fromJson(const {}).status,
        CosmoImageJobStatus.processing,
      );
    });
  });

  group('parseCosmoAction question_pages', () {
    test('the worker shape parses verbatim, answers kept apart', () {
      final action = parseCosmoAction({
        'type': 'question_pages',
        'title': 'أسئلة الجهاز الهضمي',
        'includeAnswers': true,
        'questions': [
          {
            'text': 'أين يبدأ هضم النشا؟',
            'options': ['الفم', 'المعدة', 'الأمعاء'],
            'answer': 'الفم',
          },
          {'text': 'عرّف الاجترار.'},
        ],
      });
      expect(action, isA<CosmoQuestionPagesAction>());
      final spec = action! as CosmoQuestionPagesAction;
      expect(spec.title, 'أسئلة الجهاز الهضمي');
      expect(spec.includeAnswers, isTrue);
      expect(spec.questions.length, 2);
      expect(spec.questions.first.options, ['الفم', 'المعدة', 'الأمعاء']);
      expect(spec.questions.first.answer, 'الفم');
      expect(spec.questions.last.answer, isNull);
    });

    test('toJson round-trips through the parser', () {
      const spec = CosmoQuestionPagesAction(
        title: 'مراجعة',
        includeAnswers: false,
        questions: [
          CosmoQuestionPageQuestion(
            text: 'سؤال؟',
            options: ['أ', 'ب'],
            answer: 'أ',
          ),
        ],
      );
      final restored =
          parseCosmoAction(spec.toJson()) as CosmoQuestionPagesAction;
      expect(restored.title, 'مراجعة');
      expect(restored.includeAnswers, isFalse);
      expect(restored.questions.single.text, 'سؤال؟');
      expect(restored.questions.single.options, ['أ', 'ب']);
    });

    test('the site bounds hold: a hundred questions, six options', () {
      final spec = parseCosmoAction({
        'type': 'question_pages',
        'title': 'كبير',
        'questions': [
          for (var i = 0; i < 101; i++)
            {
              'text': 'سؤال $i؟',
              'options': [for (var o = 0; o < 7; o++) 'اختيار $o'],
            },
        ],
      }) as CosmoQuestionPagesAction;
      expect(spec.questions.length, 100);
      expect(spec.questions.first.options.length, 6);
    });

    test('malformed question pages draw nothing', () {
      expect(parseCosmoAction({'type': 'question_pages'}), isNull);
      expect(
        parseCosmoAction({'type': 'question_pages', 'questions': []}),
        isNull,
      );
      expect(
        parseCosmoAction({
          'type': 'question_pages',
          'questions': [
            {
              'options': ['أ'],
            },
            {'text': '   '},
          ],
        }),
        isNull,
      );
    });

    test('the PDF markdown carries answers only when asked for', () {
      const questions = [
        CosmoQuestionPageQuestion(
          text: 'أين يبدأ هضم النشا؟',
          options: ['الفم', 'المعدة'],
          answer: 'الفم',
        ),
      ];
      const withAnswers = CosmoQuestionPagesAction(
        title: 'هضم',
        questions: questions,
        includeAnswers: true,
      );
      expect(withAnswers.toMarkdown(), contains('## الإجابات'));
      expect(withAnswers.toMarkdown(), contains('1. الفم'));
      const without = CosmoQuestionPagesAction(
        title: 'هضم',
        questions: questions,
        includeAnswers: false,
      );
      expect(without.toMarkdown(), isNot(contains('## الإجابات')));
      expect(without.toMarkdown(), contains('1. أين يبدأ هضم النشا؟'));
      expect(without.toMarkdown(), contains('- أ) الفم'));
    });
  });

  group('CosmoImageCard', () {
    testWidgets('the square prepares, then fills and offers the original', (
      tester,
    ) async {
      var polls = 0;
      String? opened;
      await tester.pumpWidget(
        _app(
          CosmoImageCard(
            image: const CosmoImageAction(
              jobId: 'job-1',
              keyIndex: 0,
              caption: 'قطة في الفضاء',
            ),
            firstPollDelay: const Duration(milliseconds: 10),
            pollInterval: const Duration(milliseconds: 10),
            poller: (image) async {
              polls += 1;
              expect(image.jobId, 'job-1');
              if (polls == 1) {
                return const CosmoImageJobResult(
                  status: CosmoImageJobStatus.processing,
                );
              }
              return const CosmoImageJobResult(
                status: CosmoImageJobStatus.succeeded,
                linkUrl: 'https://example.supabase.co/object/sign/cat.png',
              );
            },
            opener: (url) async {
              opened = url;
              return true;
            },
          ),
        ),
      );
      await tester.pump();
      expect(
        find.textContaining('بجهّز الصورة'),
        findsOneWidget,
        reason: 'the preparing state is what the member waits on',
      );
      final square = tester.widget<AspectRatio>(find.byType(AspectRatio));
      expect(square.aspectRatio, 1, reason: 'the card is a square');

      await tester.pump(const Duration(milliseconds: 15));
      await tester.pump(const Duration(milliseconds: 15));
      await tester.pump();
      expect(polls, 2);
      expect(find.byType(Image), findsOneWidget);
      expect(find.text('تنزيل الأصلية'), findsOneWidget);

      await tester.ensureVisible(find.text('تنزيل الأصلية'));
      await tester.pump();
      await tester.tap(find.text('تنزيل الأصلية'));
      await tester.pump();
      expect(
        opened,
        'https://example.supabase.co/object/sign/cat.png',
        reason: 'the download opens the untouched original',
      );
      expect(find.textContaining('اتفتحت بره التطبيق'), findsOneWidget);
    });

    testWidgets('a restored finished picture draws without polling', (
      tester,
    ) async {
      var polls = 0;
      await tester.pumpWidget(
        _app(
          CosmoImageCard(
            image: CosmoImageAction(
              jobId: 'job-2',
              keyIndex: 0,
              caption: 'منظر',
              linkUrl: 'https://example.supabase.co/object/sign/view.png',
              linkExpiresAt: DateTime.now().add(const Duration(days: 3)),
            ),
            poller: (image) async {
              polls += 1;
              return const CosmoImageJobResult(
                status: CosmoImageJobStatus.processing,
              );
            },
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 50));
      expect(polls, 0);
      expect(find.byType(Image), findsOneWidget);
      expect(find.text('تنزيل الأصلية'), findsOneWidget);
    });

    testWidgets('a blocked picture says so in Arabic and stops asking', (
      tester,
    ) async {
      var polls = 0;
      await tester.pumpWidget(
        _app(
          CosmoImageCard(
            image: const CosmoImageAction(jobId: 'job-3', keyIndex: 0),
            firstPollDelay: const Duration(milliseconds: 10),
            pollInterval: const Duration(milliseconds: 10),
            poller: (image) async {
              polls += 1;
              return const CosmoImageJobResult(
                status: CosmoImageJobStatus.blocked,
              );
            },
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 15));
      await tester.pump();
      expect(find.textContaining('اترفضت لأسباب أمان'), findsOneWidget);
      await tester.pump(const Duration(milliseconds: 50));
      expect(polls, 1, reason: 'a blocked job is not asked again');
    });
  });

  group('CosmoQuestionPagesCard', () {
    const spec = CosmoQuestionPagesAction(
      title: 'أسئلة الجهاز الهضمي',
      includeAnswers: false,
      questions: [
        CosmoQuestionPageQuestion(
          text: 'أين يبدأ هضم النشا؟',
          options: ['الفم', 'المعدة'],
          answer: 'الإجابة: الفم',
        ),
      ],
    );

    testWidgets('questions render verbatim and answers stay hidden', (
      tester,
    ) async {
      await tester.pumpWidget(_app(const CosmoQuestionPagesCard(spec: spec)));
      await tester.pump();
      expect(find.textContaining('أسئلة الجهاز الهضمي'), findsWidgets);
      expect(find.textContaining('أين يبدأ هضم النشا؟'), findsOneWidget);
      expect(find.textContaining('المعدة'), findsOneWidget);
      expect(
        find.textContaining('الإجابة: الفم'),
        findsNothing,
        reason: 'answers were not asked for',
      );
      expect(find.text('تحميل PDF'), findsOneWidget);
    });

    testWidgets('the PDF button saves the whole set through the saver', (
      tester,
    ) async {
      String? savedTitle;
      String? savedMarkdown;
      await tester.pumpWidget(
        _app(
          CosmoQuestionPagesCard(
            spec: spec,
            pdfSaver: ({required title, required markdown}) async {
              savedTitle = title;
              savedMarkdown = markdown;
              return '/tmp/questions.pdf';
            },
          ),
        ),
      );
      await tester.pump();
      await tester.tap(find.text('تحميل PDF'));
      await tester.pump();
      expect(savedTitle, 'أسئلة الجهاز الهضمي');
      expect(savedMarkdown, contains('أين يبدأ هضم النشا؟'));
      expect(savedMarkdown, isNot(contains('## الإجابات')));
      expect(find.textContaining('اتحفظ'), findsOneWidget);
    });
  });
}
