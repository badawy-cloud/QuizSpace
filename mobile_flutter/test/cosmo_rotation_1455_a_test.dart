// Cosmo rotation 14:55 (a), second pass: a dead server quiz job ends
// promptly instead of polling six minutes, a post-answer action that
// throws cannot fail (and re-charge) a succeeded turn, a blank
// quiz/navigate reply keeps no empty bubble, the built-quiz card and
// the attachment name survive a reload, sheet/quiz doors open once,
// a failed history read can be retried by re-picking, interpolated
// titles cannot become markdown, a superseded read-aloud stop cannot
// wipe the newer tap, and stopping claims no step complete.
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quizspace_mobile/design/qs_tokens.dart';
import 'package:quizspace_mobile/screens/cosmo_screen.dart';
import 'package:quizspace_mobile/services/cosmo_attachments.dart';
import 'package:quizspace_mobile/services/mobile_ai_service.dart';
import 'package:quizspace_mobile/models/study_subjects_models.dart';

Future<void> _loadFonts() async {
  Future<void> load(String family, List<String> files) async {
    final loader = FontLoader(family);
    for (final file in files) {
      loader.addFont(rootBundle.load(file));
    }
    await loader.load();
  }

  await load('QsGameBody', [
    'assets/fonts/IBMPlexSansArabic-Regular.ttf',
    'assets/fonts/IBMPlexSansArabic-Medium.ttf',
    'assets/fonts/IBMPlexSansArabic-SemiBold.ttf',
    'assets/fonts/IBMPlexSansArabic-Bold.ttf',
  ]);
  await load('QsGameDisplay', ['assets/fonts/BalooBhaijaan2.ttf']);
  await load('QsAppFont', [
    'assets/fonts/QsApp-SemiBold.ttf',
    'assets/fonts/QsApp-Heavy.ttf',
  ]);
}

class _Answerer implements CosmoAnswerer {
  _Answerer(this.reply);

  final CosmoReply reply;

  @override
  Future<StudyExplainRequestResult> explainStudyMaterial(String materialId) =>
      throw UnimplementedError();

  @override
  Future<StudyExplainRequestResult> retryStudyExplanation(String materialId) =>
      throw UnimplementedError();

  @override
  Future<String> ask(
    String prompt, {
    List<Map<String, String>> history = const [],
    List<CosmoAttachment> attachments = const [],
    CosmoCancellation? cancellation,
    CosmoChatOptions options = const CosmoChatOptions(),
  }) async =>
      reply.text;

  @override
  Future<CosmoReply> askRich(
    String prompt, {
    List<Map<String, String>> history = const [],
    List<CosmoAttachment> attachments = const [],
    CosmoCancellation? cancellation,
    CosmoChatOptions options = const CosmoChatOptions(),
  }) async =>
      reply;

  @override
  Future<CosmoReply> askRichStreaming(
    String prompt, {
    List<Map<String, String>> history = const [],
    List<CosmoAttachment> attachments = const [],
    CosmoCancellation? cancellation,
    CosmoChatOptions options = const CosmoChatOptions(),
    String? conversationId,
    String? clientMessageId,
    required void Function(String fullTextSoFar) onPartial,
  }) async {
    onPartial(reply.text);
    return reply;
  }
}

Widget _app(Widget child) => MaterialApp(
      theme: QsTheme.light(),
      locale: const Locale('ar'),
      builder: (context, inner) => Directionality(
        textDirection: TextDirection.rtl,
        child: inner ?? const SizedBox.shrink(),
      ),
      home: Scaffold(body: child),
    );

Future<void> _ask(WidgetTester tester, String question) async {
  tester.view.physicalSize = const Size(390 * 3, 900 * 3);
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pump(const Duration(milliseconds: 300));
  await tester.enterText(find.byType(TextField).first, question);
  await tester.pump(const Duration(milliseconds: 200));
  await tester.tap(find.byIcon(Icons.arrow_upward_rounded).last);
  // Let the typewriter drain and the turn settle.
  for (var i = 0; i < 10; i++) {
    await tester.pump(const Duration(milliseconds: 300));
  }
}

void main() {
  setUpAll(_loadFonts);

  group('cosmoQuizJobFailed', () {
    test('the worker failure statuses end the watch', () {
      expect(cosmoQuizJobFailed('error'), isTrue);
      expect(cosmoQuizJobFailed('cancelled'), isTrue);
      expect(cosmoQuizJobFailed('failed'), isTrue);
    });

    test('running and complete jobs are not failures', () {
      expect(cosmoQuizJobFailed('pending'), isFalse);
      expect(cosmoQuizJobFailed('running'), isFalse);
      expect(cosmoQuizJobFailed('complete'), isFalse);
      expect(cosmoQuizJobFailed(''), isFalse);
    });
  });

  group('cosmoReplyKeepsBubble', () {
    test('words always keep a bubble', () {
      expect(cosmoReplyKeepsBubble('تمام', null), isTrue);
      expect(
        cosmoReplyKeepsBubble(
            'تمام', const CosmoNavigateAction(kind: 'page', value: 'home')),
        isTrue,
      );
    });

    test('a blank quiz/navigate reply keeps none', () {
      expect(cosmoReplyKeepsBubble('', null), isFalse);
      expect(cosmoReplyKeepsBubble('  ', null), isFalse);
      expect(
        cosmoReplyKeepsBubble(
            '',
            const CosmoQuizAction(
                topic: 'الهضم',
                amount: 5,
                difficulty: 'متوسط',
                mode: 'generate')),
        isFalse,
      );
      expect(
        cosmoReplyKeepsBubble(
            '', const CosmoNavigateAction(kind: 'quiz', value: 'q1')),
        isFalse,
      );
    });

    test('a blank reply with a drawable card keeps its bubble', () {
      expect(
        cosmoReplyKeepsBubble(
            '',
            const CosmoFileAction(
                format: 'txt', title: 'ملخص', content: 'النقط')),
        isTrue,
      );
      expect(
        cosmoReplyKeepsBubble(
            '', const CosmoImageAction(jobId: 'j1', keyIndex: 0)),
        isTrue,
      );
    });
  });

  group('stored quiz card and attachment name', () {
    test('round-trip through metadata', () {
      const message = CosmoMessage(
        fromUser: false,
        text: 'تم إنشاء الاختبار',
        quiz: CosmoQuizCardData(
            id: 'quiz-9', title: 'الهضم', questionCount: 12, difficulty: 'صعب'),
      );
      final restored = cosmoRestoredQuizCard(cosmoStoredMetadata(message));
      expect(restored, isNotNull);
      expect(restored!.id, 'quiz-9');
      expect(restored.title, 'الهضم');
      expect(restored.questionCount, 12);
      expect(restored.difficulty, 'صعب');

      const asked = CosmoMessage(
          fromUser: true, text: 'لخّص ده', attachmentName: 'محاضرة.pdf');
      expect(cosmoRestoredAttachmentName(cosmoStoredMetadata(asked)),
          'محاضرة.pdf');
    });

    test('a plain turn stores no metadata', () {
      expect(
          cosmoStoredMetadata(const CosmoMessage(fromUser: true, text: 'سؤال')),
          isNull);
    });

    test('malformed stored cards draw nothing and never throw', () {
      expect(cosmoRestoredQuizCard(null), isNull);
      expect(cosmoRestoredQuizCard({'cosmoQuiz': 'junk'}), isNull);
      expect(
          cosmoRestoredQuizCard({
            'cosmoQuiz': {'id': '', 'questionCount': 5}
          }),
          isNull);
      expect(
          cosmoRestoredQuizCard({
            'cosmoQuiz': {'id': 'q', 'questionCount': double.nan}
          }),
          isNull);
      expect(
          cosmoRestoredQuizCard({
            'cosmoQuiz': {'id': 'q', 'questionCount': -3}
          }),
          isNull);
      expect(
          cosmoRestoredQuizCard({
            'cosmoQuiz': {'id': 'q', 'questionCount': '12'}
          }),
          isNull);
      expect(
          cosmoRestoredQuizCard({
            'cosmoQuiz': {1: 'x'}
          }),
          isNull);
    });

    test('a card missing title/difficulty still opens with defaults', () {
      final restored = cosmoRestoredQuizCard({
        'cosmoQuiz': {'id': 'q', 'questionCount': 7.0}
      });
      expect(restored!.questionCount, 7);
      expect(restored.title, isNotEmpty);
      expect(restored.difficulty, isNotEmpty);
    });

    test('malformed attachment names draw no label', () {
      expect(cosmoRestoredAttachmentName(null), isNull);
      expect(cosmoRestoredAttachmentName({'cosmoAttachmentName': 42}), isNull);
      expect(
          cosmoRestoredAttachmentName({'cosmoAttachmentName': '  '}), isNull);
      final long =
          cosmoRestoredAttachmentName({'cosmoAttachmentName': 'a' * 1000});
      expect(long!.length, 300);
    });
  });

  group('CosmoActionGate', () {
    test('only the first claim goes through until released', () {
      final gate = CosmoActionGate();
      expect(gate.claim(), isTrue);
      expect(gate.busy, isTrue);
      expect(gate.claim(), isFalse);
      gate.release();
      expect(gate.busy, isFalse);
      expect(gate.claim(), isTrue);
    });
  });

  group('cosmoCanReselectConversation', () {
    test('another conversation always opens', () {
      expect(
          cosmoCanReselectConversation(
              pickedId: 'b', currentId: 'a', loadFailedForId: null),
          isTrue);
    });

    test('the open conversation is a no-op unless its read failed', () {
      expect(
          cosmoCanReselectConversation(
              pickedId: 'a', currentId: 'a', loadFailedForId: null),
          isFalse);
      expect(
          cosmoCanReselectConversation(
              pickedId: 'a', currentId: 'a', loadFailedForId: 'a'),
          isTrue);
      expect(
          cosmoCanReselectConversation(
              pickedId: 'a', currentId: 'a', loadFailedForId: 'b'),
          isFalse);
    });
  });

  group('cosmoEscapeMarkdown', () {
    test('a title cannot become a link, player or emphasis', () {
      expect(cosmoEscapeMarkdown('[اسمع](https://x/voice.mp3)'),
          r'\[اسمع\]\(https://x/voice.mp3\)');
      expect(cosmoEscapeMarkdown('**مهم**'), r'\*\*مهم\*\*');
      expect(cosmoEscapeMarkdown('ملف_نهائي.pdf'), r'ملف\_نهائي.pdf');
      expect(cosmoEscapeMarkdown(r'a\b'), r'a\\b');
    });

    test('plain words pass through untouched', () {
      expect(cosmoEscapeMarkdown('اختبار الهضم 12'), 'اختبار الهضم 12');
    });
  });

  group('cosmoStopMayClearSpeaking', () {
    test('the current stop clears its own index', () {
      expect(
          cosmoStopMayClearSpeaking(
              capturedGeneration: 3,
              currentGeneration: 3,
              speakingIndex: 1,
              index: 1),
          isTrue);
    });

    test('a superseded stop cannot wipe the newer tap', () {
      expect(
          cosmoStopMayClearSpeaking(
              capturedGeneration: 3,
              currentGeneration: 4,
              speakingIndex: 2,
              index: 1),
          isFalse);
      expect(
          cosmoStopMayClearSpeaking(
              capturedGeneration: 3,
              currentGeneration: 3,
              speakingIndex: 2,
              index: 1),
          isFalse);
    });
  });

  group('cosmoStepState', () {
    test('steps advance in turn order', () {
      expect(
          cosmoStepState(stage: CosmoStage.thinking, step: CosmoStage.reading),
          CosmoStepState.done);
      expect(
          cosmoStepState(stage: CosmoStage.thinking, step: CosmoStage.thinking),
          CosmoStepState.current);
      expect(
          cosmoStepState(stage: CosmoStage.thinking, step: CosmoStage.writing),
          CosmoStepState.pending);
    });

    test('stopping claims no step done or current', () {
      for (final step in [
        CosmoStage.reading,
        CosmoStage.thinking,
        CosmoStage.writing,
      ]) {
        expect(cosmoStepState(stage: CosmoStage.stopping, step: step),
            CosmoStepState.pending);
        expect(cosmoStepState(stage: CosmoStage.idle, step: step),
            CosmoStepState.pending);
      }
    });
  });

  testWidgets('a post-answer navigation that throws does not fail the turn',
      (tester) async {
    await tester.pumpWidget(_app(CosmoScreen(
      answerer: _Answerer(const CosmoReply(
        text: 'تمام، فتحت لك الصفحة',
        action: CosmoNavigateAction(kind: 'page', value: 'home'),
      )),
      onNavigate: (_) => throw StateError('shell exploded'),
    )));
    await _ask(tester, 'افتح الرئيسية');

    expect(find.textContaining('تمام، فتحت لك الصفحة'), findsWidgets);
    expect(find.textContaining('الرد وصل'), findsOneWidget);
    expect(find.text('حاول تاني'), findsNothing,
        reason: 'a succeeded turn must not offer a re-charging retry');
    expect(find.textContaining('shell exploded'), findsNothing);
  });

  testWidgets('a blank navigate reply leaves no empty bubble or error',
      (tester) async {
    String? navigated;
    await tester.pumpWidget(_app(CosmoScreen(
      answerer: _Answerer(const CosmoReply(
        text: '',
        action: CosmoNavigateAction(kind: 'page', value: 'home'),
      )),
      onNavigate: (page) {
        navigated = page;
        return true;
      },
    )));
    await _ask(tester, 'افتح الرئيسية');

    expect(navigated, 'home');
    expect(find.textContaining('افتح الرئيسية'), findsWidgets);
    expect(find.text('حاول تاني'), findsNothing);
    expect(find.textContaining('مش متاح'), findsNothing);
  });
}
