// Cosmo streaming: the SSE parser reads the worker's event stream the way
// the web client does, and the screen writes the reply word by word,
// keeps a stopped partial, and offers «حاول تاني» after a failure.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quizspace_mobile/data/quizspace_repository.dart';
import 'package:quizspace_mobile/design/qs_tokens.dart';
import 'package:quizspace_mobile/models/cosmo_history_models.dart';
import 'package:quizspace_mobile/screens/cosmo_screen.dart';
import 'package:quizspace_mobile/services/cosmo_attachments.dart';
import 'package:quizspace_mobile/models/study_subjects_models.dart';
import 'package:quizspace_mobile/services/mobile_ai_service.dart';

void main() {
  group('CosmoSseParser', () {
    test('reads deltas split across chunks, ignoring keepalives', () {
      final parser = CosmoSseParser();
      final events = <CosmoSseEvent>[];
      events.addAll(
          parser.feed(': keepalive\n\ndata: {"choices":[{"delta":{"con'));
      events.addAll(parser.feed('tent":"الطرح "}}]}\n\n'));
      events.addAll(
          parser.feed('data: {"choices":[{"delta":{"content":"بيسأل"}}]}\n\n'));
      events.addAll(parser.feed('data: [DONE]\n\n'));
      expect(events.map((event) => event.delta).join(), 'الطرح بيسأل');
    });

    test('strips the provider prefix and skips malformed lines', () {
      final parser = CosmoSseParser();
      final events = parser.feed(
        'data: [OPENAI_STREAM_CHUNK]{"choices":[{"delta":{"content":"تمام"}}]}\n'
        'data: not-json\n'
        'event: ping\n',
      );
      expect(events.single.delta, 'تمام');
    });

    test('surfaces the stream error and the action, flushes the tail', () {
      final parser = CosmoSseParser();
      final actionEvents = parser.feed(
          'data: {"cosmo_action":{"type":"file","format":"pdf","title":"ملخص","content":"نص"}}\n\n');
      expect(actionEvents.single.action, isA<CosmoFileAction>());
      final tail = parser.feed('data: {"error":"stream_failed"}');
      expect(tail, isEmpty);
      expect(parser.finish().single.error, isTrue);
    });

    test('content parts yield their text, never the raw structure', () {
      final parser = CosmoSseParser();
      final events = parser.feed(
        'data: {"choices":[{"delta":{"content":'
        '[{"type":"text","text":"أهلاً "},{"type":"image_url"},'
        '{"type":"text","text":"بيك"}]}}]}\n'
        'data: {"choices":[{"delta":{"content":42}}]}\n',
      );
      expect(events.single.delta, 'أهلاً بيك');
    });

    test('an endless line is refused instead of buffered whole', () {
      final parser = CosmoSseParser();
      final events =
          parser.feed('data: ${'x' * (CosmoSseParser.maxLineLength + 1)}');
      expect(events.single.error, isTrue);
    });
  });

  group('Cosmo screen streaming', () {
    Future<void> open(WidgetTester tester, CosmoAnswerer answerer) async {
      tester.view.physicalSize = const Size(390 * 3, 900 * 3);
      tester.view.devicePixelRatio = 3;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(MaterialApp(
        theme: QsTheme.light(),
        locale: const Locale('ar'),
        builder: (context, child) => Directionality(
          textDirection: TextDirection.rtl,
          child: child ?? const SizedBox.shrink(),
        ),
        home: Scaffold(body: CosmoScreen(answerer: answerer)),
      ));
      await tester.pump(const Duration(milliseconds: 300));
    }

    Future<void> ask(WidgetTester tester, String question) async {
      await tester.enterText(find.byType(TextField).first, question);
      await tester.pump(const Duration(milliseconds: 100));
      await tester.tap(find.byIcon(Icons.arrow_upward_rounded).last);
      await tester.pump();
    }

    testWidgets('the reply is written word by word, then kept whole',
        (tester) async {
      final answerer = _StreamingAnswerer();
      await open(tester, answerer);
      await ask(tester, 'اشرحلي الطرح');

      // First piece landed; the typewriter is walking through it and the
      // rest of the answer is not on screen yet.
      answerer.emit('الطرح بيسأل عن الفرق');
      await tester.pump(const Duration(milliseconds: 200));
      expect(find.textContaining('الطرح'), findsWidgets);
      expect(find.textContaining('والمجموع'), findsNothing);

      answerer.finish('الطرح بيسأل عن الفرق، والجمع عن المجموع.');
      await tester.pump(const Duration(seconds: 2));
      expect(find.textContaining('الطرح بيسأل عن الفرق، والجمع عن المجموع.'),
          findsOneWidget);

      // The kept message carries its actions, PDF included.
      await tester.longPress(
          find.textContaining('الطرح بيسأل عن الفرق، والجمع عن المجموع.'));
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.text('تحميل الرد كـ PDF'), findsOneWidget);
    });

    testWidgets('stopping mid-answer keeps what arrived, marked stopped',
        (tester) async {
      final answerer = _StreamingAnswerer();
      await open(tester, answerer);
      await ask(tester, 'اشرحلي الطرح');
      answerer.emit('الطرح بيسأل عن الفرق');
      await tester.pump(const Duration(milliseconds: 400));

      await tester.tap(find.byIcon(Icons.stop_rounded));
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.textContaining('تم إيقاف التوليد بواسطة المستخدم'),
          findsOneWidget);
    });

    testWidgets('a failed turn offers «حاول تاني» and resends as it was',
        (tester) async {
      final answerer = _FlakyAnswerer();
      await open(tester, answerer);
      await ask(tester, 'اشرحلي الطرح');
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.text('حاول تاني'), findsOneWidget);

      await tester.tap(find.text('حاول تاني'));
      await tester.pump(const Duration(seconds: 2));
      expect(answerer.asked, 2);
      expect(find.textContaining('تمام، وصل الرد.'), findsOneWidget);
      // The question was not duplicated by the retry.
      expect(find.text('اشرحلي الطرح'), findsOneWidget);
    });

    testWidgets('a fresh question clears an older failed turn retry',
        (tester) async {
      final answerer = _FlakyAnswerer();
      await open(tester, answerer);
      await ask(tester, 'اشرحلي الطرح');
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.text('حاول تاني'), findsOneWidget);

      // Asking something new supersedes the failed turn: after it succeeds
      // the old retry must not come back and resend the first question.
      await ask(tester, 'واشرحلي الجمع');
      await tester.pump(const Duration(seconds: 2));
      expect(find.textContaining('تمام، وصل الرد.'), findsOneWidget);
      expect(find.text('حاول تاني'), findsNothing);
    });

    testWidgets('an empty reply is a failure with a retry, not a blank bubble',
        (tester) async {
      final answerer = _EmptyThenAnswer();
      await open(tester, answerer);
      await ask(tester, 'اشرحلي الطرح');
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.text('حاول تاني'), findsOneWidget);
      expect(find.textContaining('مش متاح حاليًا'), findsOneWidget);
    });

    testWidgets('leaving mid-stream cancels the request', (tester) async {
      final answerer = _StreamingAnswerer();
      await open(tester, answerer);
      await ask(tester, 'اشرحلي الطرح');
      answerer.emit('الطرح بيسأل');
      await tester.pump(const Duration(milliseconds: 200));

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
      expect(answerer.cancelled, isTrue);
    });

    testWidgets('the reading step stands while an attachment is read',
        (tester) async {
      tester.view.physicalSize = const Size(390 * 3, 900 * 3);
      tester.view.devicePixelRatio = 3;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final controller = TextEditingController();
      addTearDown(controller.dispose);
      await tester.pumpWidget(MaterialApp(
        theme: QsTheme.light(),
        locale: const Locale('ar'),
        builder: (context, child) => Directionality(
          textDirection: TextDirection.rtl,
          child: child ?? const SizedBox.shrink(),
        ),
        home: Scaffold(
          body: CosmoView(
            messages: const [
              CosmoMessage(fromUser: true, text: 'لخص الملف'),
            ],
            sending: true,
            stage: CosmoStage.reading,
            inputController: controller,
            onSend: () async {},
          ),
        ),
      ));
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('بيقرأ المرفق'), findsOneWidget);
    });

    testWidgets(
        'a question sent before history loads still lands in that conversation',
        (tester) async {
      tester.view.physicalSize = const Size(390 * 3, 900 * 3);
      tester.view.devicePixelRatio = 3;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final repository = _DelayedHistoryRepository();
      final answerer = _StreamingAnswerer();
      await tester.pumpWidget(MaterialApp(
        theme: QsTheme.light(),
        locale: const Locale('ar'),
        builder: (context, child) => Directionality(
          textDirection: TextDirection.rtl,
          child: child ?? const SizedBox.shrink(),
        ),
        home: Scaffold(
          body: CosmoScreen(repository: repository, answerer: answerer),
        ),
      ));
      await tester.pump(const Duration(milliseconds: 300));
      await ask(tester, 'اشرحلي الطرح');

      // History lands while the reply is still in flight.
      repository.completeHistory();
      await tester.pump(const Duration(milliseconds: 300));
      answerer.finish('تمام، وصل الرد.');
      await tester.pump(const Duration(seconds: 2));
      expect(repository.appendedTo, ['conv-old']);
    });
  });
}

/// Emits pieces when the test says so, then finishes or is cancelled.
class _StreamingAnswerer implements CosmoAnswerer {
  @override
  Future<StudyExplainRequestResult> explainStudyMaterial(String materialId) =>
      throw UnimplementedError();
  @override
  Future<StudyExplainRequestResult> retryStudyExplanation(String explanationId) =>
      throw UnimplementedError();
  bool cancelled = false;
  void Function(String)? _onPartial;
  Completer<CosmoReply>? _completer;

  void emit(String text) => _onPartial?.call(text);

  void finish(String text) {
    _onPartial?.call(text);
    _completer?.complete(CosmoReply(text: text));
  }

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
  }) {
    _onPartial = onPartial;
    _completer = Completer<CosmoReply>();
    cancellation?.bind(() {
      cancelled = true;
      if (!(_completer?.isCompleted ?? true)) {
        _completer?.completeError(const CosmoCancelledException());
      }
    });
    return _completer!.future;
  }

  @override
  Future<CosmoReply> askRich(
    String prompt, {
    List<Map<String, String>> history = const [],
    List<CosmoAttachment> attachments = const [],
    CosmoCancellation? cancellation,
    CosmoChatOptions options = const CosmoChatOptions(),
  }) =>
      askRichStreaming(prompt,
          history: history,
          attachments: attachments,
          cancellation: cancellation,
          options: options,
          onPartial: (_) {});

  @override
  Future<String> ask(
    String prompt, {
    List<Map<String, String>> history = const [],
    List<CosmoAttachment> attachments = const [],
    CosmoCancellation? cancellation,
    CosmoChatOptions options = const CosmoChatOptions(),
  }) async =>
      (await askRich(prompt,
              history: history,
              attachments: attachments,
              cancellation: cancellation,
              options: options))
          .text;
}

class _FlakyAnswerer implements CosmoAnswerer {
  @override
  Future<StudyExplainRequestResult> explainStudyMaterial(String materialId) =>
      throw UnimplementedError();
  @override
  Future<StudyExplainRequestResult> retryStudyExplanation(String explanationId) =>
      throw UnimplementedError();
  int asked = 0;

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
    asked += 1;
    if (asked == 1) {
      throw Exception('تعذر تشغيل Cosmo الآن. حاول مرة أخرى.');
    }
    onPartial('تمام، وصل الرد.');
    return const CosmoReply(text: 'تمام، وصل الرد.');
  }

  @override
  Future<CosmoReply> askRich(
    String prompt, {
    List<Map<String, String>> history = const [],
    List<CosmoAttachment> attachments = const [],
    CosmoCancellation? cancellation,
    CosmoChatOptions options = const CosmoChatOptions(),
  }) =>
      askRichStreaming(prompt,
          history: history,
          attachments: attachments,
          cancellation: cancellation,
          options: options,
          onPartial: (_) {});

  @override
  Future<String> ask(
    String prompt, {
    List<Map<String, String>> history = const [],
    List<CosmoAttachment> attachments = const [],
    CosmoCancellation? cancellation,
    CosmoChatOptions options = const CosmoChatOptions(),
  }) async =>
      (await askRich(prompt,
              history: history,
              attachments: attachments,
              cancellation: cancellation,
              options: options))
          .text;
}

/// First reply empty, second real: the empty one must read as a failure.
class _EmptyThenAnswer extends _FlakyAnswerer {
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
    asked += 1;
    if (asked == 1) return const CosmoReply(text: '  ');
    onPartial('تمام، وصل الرد.');
    return const CosmoReply(text: 'تمام، وصل الرد.');
  }
}

/// History that only lands when the test says so, recording where turns
/// were appended.
class _DelayedHistoryRepository extends QuizSpaceRepository {
  _DelayedHistoryRepository()
      : super(supabaseUrl: 'https://offline.invalid', supabaseAnonKey: 'x');

  final Completer<CosmoHistory> _history = Completer<CosmoHistory>();
  final List<String?> appendedTo = [];

  void completeHistory() {
    _history.complete(const CosmoHistory(
      conversationId: 'conv-old',
      messages: [
        CosmoStoredMessage(fromUser: true, text: 'سؤال قديم'),
        CosmoStoredMessage(fromUser: false, text: 'رد قديم'),
      ],
    ));
  }

  @override
  Future<CosmoHistory> loadCosmoHistory({String? conversationId}) =>
      _history.future;

  @override
  Future<String> appendCosmoTurn({
    String? conversationId,
    required List<CosmoStoredMessage> messages,
  }) async {
    appendedTo.add(conversationId);
    return conversationId ?? 'conv-new';
  }
}
