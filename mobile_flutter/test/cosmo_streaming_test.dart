// Cosmo streaming: the SSE parser reads the worker's event stream the way
// the web client does, and the screen writes the reply word by word,
// keeps a stopped partial, and offers «حاول تاني» after a failure.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quizspace_mobile/design/qs_tokens.dart';
import 'package:quizspace_mobile/screens/cosmo_screen.dart';
import 'package:quizspace_mobile/services/cosmo_attachments.dart';
import 'package:quizspace_mobile/services/mobile_ai_service.dart';

void main() {
  group('CosmoSseParser', () {
    test('reads deltas split across chunks, ignoring keepalives', () {
      final parser = CosmoSseParser();
      final events = <CosmoSseEvent>[];
      events.addAll(parser.feed(': keepalive\n\ndata: {"choices":[{"delta":{"con'));
      events.addAll(parser.feed('tent":"الطرح "}}]}\n\n'));
      events.addAll(parser
          .feed('data: {"choices":[{"delta":{"content":"بيسأل"}}]}\n\n'));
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
      expect(
          find.textContaining('الطرح بيسأل عن الفرق، والجمع عن المجموع.'),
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
  });
}

/// Emits pieces when the test says so, then finishes or is cancelled.
class _StreamingAnswerer implements CosmoAnswerer {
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
