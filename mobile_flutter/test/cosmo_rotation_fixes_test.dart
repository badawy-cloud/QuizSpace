// Cosmo rotation fixes: conversation switching must not carry a reply,
// a failed turn or a stale history read into another conversation; errors
// reach the bubble in Arabic and never return as history; media links
// render once with their signed address hidden; and a card reused by
// position cannot be filled by the previous card's poll.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quizspace_mobile/data/quizspace_repository.dart';
import 'package:quizspace_mobile/design/qs_tokens.dart';
import 'package:quizspace_mobile/models/cosmo_history_models.dart';
import 'package:quizspace_mobile/models/parity_depth3_models.dart';
import 'package:quizspace_mobile/screens/cosmo_screen.dart';
import 'package:quizspace_mobile/services/cosmo_attachments.dart';
import 'package:quizspace_mobile/models/study_subjects_models.dart';
import 'package:quizspace_mobile/services/mobile_ai_service.dart';
import 'package:quizspace_mobile/widgets/cosmo_depth_widgets.dart';
import 'package:quizspace_mobile/widgets/cosmo_media_widgets.dart';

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

class _Repo extends QuizSpaceRepository {
  _Repo() : super(supabaseUrl: 'https://offline.invalid', supabaseAnonKey: 'x');

  Completer<CosmoHistory>? historyGate;
  CosmoHistory history = const CosmoHistory(conversationId: '', messages: []);
  List<CosmoConversation> conversations = const [];
  final Map<String, Completer<List<CosmoSearchHit>>> searches = {};
  final List<String> deleted = [];
  int creates = 0;

  @override
  Future<CosmoHistory> loadCosmoHistory({String? conversationId}) =>
      historyGate?.future ?? Future.value(history);

  @override
  Future<String> appendCosmoTurn({
    String? conversationId,
    required List<CosmoStoredMessage> messages,
  }) async =>
      (conversationId == null || conversationId.isEmpty)
          ? 'conv-1'
          : conversationId;

  @override
  Future<CosmoConversation> createCosmoConversation({String title = ''}) async {
    creates += 1;
    return CosmoConversation(id: 'created-$creates', title: title);
  }

  @override
  Future<List<CosmoConversation>> loadCosmoConversations() async =>
      conversations;

  @override
  Future<List<CosmoSearchHit>> searchCosmoContent(String query) =>
      searches[query]!.future;

  @override
  Future<void> deleteCosmoConversation(String id) async {
    deleted.add(id);
  }
}

class _Answerer implements CosmoAnswerer {
  @override
  Future<StudyExplainRequestResult> explainStudyMaterial(String materialId) =>
      throw UnimplementedError();
  @override
  Future<StudyExplainRequestResult> retryStudyExplanation(String explanationId) =>
      throw UnimplementedError();
  _Answerer(this.handler);

  final Future<CosmoReply> Function(
      String prompt, List<Map<String, String>> history) handler;
  final List<List<Map<String, String>>> histories = [];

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

  @override
  Future<CosmoReply> askRich(
    String prompt, {
    List<Map<String, String>> history = const [],
    List<CosmoAttachment> attachments = const [],
    CosmoCancellation? cancellation,
    CosmoChatOptions options = const CosmoChatOptions(),
  }) {
    histories.add(history);
    return handler(prompt, history);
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
  }) async {
    final reply = await askRich(prompt,
        history: history,
        attachments: attachments,
        cancellation: cancellation,
        options: options);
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

void _phone(WidgetTester tester) {
  tester.view.physicalSize = const Size(390 * 3, 900 * 3);
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
}

Future<void> _openScreen(
  WidgetTester tester, {
  required _Repo repository,
  required _Answerer answerer,
}) async {
  tester.view.physicalSize = const Size(390 * 3, 900 * 3);
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(
      _app(CosmoScreen(repository: repository, answerer: answerer)));
  await tester.pump(const Duration(milliseconds: 300));
}

Future<void> _ask(WidgetTester tester, String question) async {
  await tester.enterText(find.byType(TextField).first, question);
  await tester.pump(const Duration(milliseconds: 200));
  await tester.tap(find.byIcon(Icons.arrow_upward_rounded).last);
  await tester.pump(const Duration(milliseconds: 300));
}

void main() {
  setUpAll(_loadFonts);

  test('a repeated media link draws one card, not one per repeat', () {
    final media = cosmoMediaIn(const [
      'https://example.com/voice.mp3?token=a',
      'https://example.com/voice.mp3?token=a',
      'https://example.com/page',
      'https://example.com/doc.pdf?token=b',
    ]);
    expect(media, hasLength(2));
    expect(media.first.kind, CosmoMediaKind.audio);
    expect(media.last.kind, CosmoMediaKind.pdf);
  });

  testWidgets(
      'a raw failure reaches the bubble in Arabic, and the retry '
      'does not send the error back as history', (tester) async {
    var calls = 0;
    final answerer = _Answerer((prompt, history) async {
      calls += 1;
      if (calls == 1) {
        throw StateError('provider exploded in English');
      }
      return const CosmoReply(text: 'الإجابة وصلت');
    });
    await _openScreen(tester, repository: _Repo(), answerer: answerer);

    await _ask(tester, 'اشرحلي الهضم');
    await tester.pump(const Duration(milliseconds: 600));
    expect(find.textContaining('Cosmo مش متاح حاليًا'), findsOneWidget);
    expect(find.textContaining('provider exploded'), findsNothing);

    await tester.tap(find.text('حاول تاني'));
    await tester.pump(const Duration(milliseconds: 900));
    expect(find.textContaining('الإجابة وصلت'), findsWidgets);
    final retryHistory = answerer.histories.last;
    expect(
      retryHistory.any((turn) => (turn['text'] ?? '').contains('مش متاح')),
      isFalse,
      reason: 'the error bubble is not something Cosmo said',
    );
  });

  testWidgets('a new chat cannot start while a reply is on its way',
      (tester) async {
    final gate = Completer<CosmoReply>();
    final answerer = _Answerer((prompt, history) => gate.future);
    await _openScreen(tester, repository: _Repo(), answerer: answerer);

    await _ask(tester, 'سؤال بيستنى');
    await tester.tap(find.byIcon(Icons.edit_outlined).first);
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.textContaining('استنى الرد يخلص'), findsOneWidget);
    expect(find.textContaining('سؤال بيستنى'), findsWidgets,
        reason: 'the question stays in its own conversation');

    gate.complete(const CosmoReply(text: 'تمام'));
    await tester.pump(const Duration(milliseconds: 900));
  });

  testWidgets('a stale first history read does not overwrite a fresh chat',
      (tester) async {
    final repository = _Repo()..historyGate = Completer<CosmoHistory>();
    final answerer =
        _Answerer((prompt, history) async => const CosmoReply(text: 'تمام'));
    await _openScreen(tester, repository: repository, answerer: answerer);

    await tester.tap(find.byIcon(Icons.edit_outlined).first);
    await tester.pump(const Duration(milliseconds: 300));
    repository.historyGate!.complete(const CosmoHistory(
      conversationId: 'conv-old',
      messages: [
        CosmoStoredMessage(fromUser: true, text: 'سؤال قديم'),
        CosmoStoredMessage(fromUser: false, text: 'رد قديم'),
      ],
    ));
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.textContaining('سؤال قديم'), findsNothing);
    expect(find.textContaining('أهلًا بيك'), findsWidgets);
  });

  testWidgets(
      'a slower earlier conversation search cannot overwrite a '
      'newer one', (tester) async {
    final repository = _Repo()
      ..conversations = const [
        CosmoConversation(id: 'conv-1', title: 'محادثتي'),
      ]
      ..searches['أول'] = Completer<List<CosmoSearchHit>>()
      ..searches['تاني'] = Completer<List<CosmoSearchHit>>();
    _phone(tester);
    await tester.pumpWidget(_app(Builder(
      builder: (context) => TextButton(
        onPressed: () => showCosmoConversations(
          context,
          repository: repository,
          currentId: 'conv-1',
          onNew: () {},
        ),
        child: const Text('افتح'),
      ),
    )));
    await tester.tap(find.text('افتح'));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump(const Duration(milliseconds: 900));

    await tester.enterText(find.byType(TextField).last, 'أول');
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pump(const Duration(milliseconds: 200));
    await tester.enterText(find.byType(TextField).last, 'تاني');
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pump(const Duration(milliseconds: 200));

    repository.searches['تاني']!.complete(const [
      CosmoSearchHit(
          conversationId: 'conv-2', title: 'نتيجة تانية', snippet: 'كلام'),
    ]);
    await tester.pump(const Duration(milliseconds: 300));
    repository.searches['أول']!.complete(const [
      CosmoSearchHit(
          conversationId: 'conv-3', title: 'نتيجة أولى', snippet: 'كلام'),
    ]);
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('نتيجة تانية'), findsOneWidget);
    expect(find.text('نتيجة أولى'), findsNothing);
  });

  testWidgets('deleting the conversation on screen tells the screen',
      (tester) async {
    final repository = _Repo()
      ..conversations = const [
        CosmoConversation(id: 'conv-1', title: 'محادثتي'),
      ];
    var currentDeleted = false;
    _phone(tester);
    await tester.pumpWidget(_app(Builder(
      builder: (context) => TextButton(
        onPressed: () => showCosmoConversations(
          context,
          repository: repository,
          currentId: 'conv-1',
          onNew: () {},
          onCurrentDeleted: () => currentDeleted = true,
        ),
        child: const Text('افتح'),
      ),
    )));
    await tester.tap(find.text('افتح'));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump(const Duration(milliseconds: 900));
    await tester.tap(find.byIcon(Icons.more_vert_rounded));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump(const Duration(milliseconds: 700));
    await tester.tap(find.text('حذف'));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump(const Duration(milliseconds: 700));
    await tester.tap(find.text('احذف المحادثة'));
    await tester.pump(const Duration(milliseconds: 700));
    expect(repository.deleted, ['conv-1']);
    expect(currentDeleted, isTrue);
  });

  testWidgets('a poll for the previous picture cannot fill the next card',
      (tester) async {
    final gateA = Completer<CosmoImageJobResult>();
    String? opened;
    Widget card(String jobId, String caption,
            Future<CosmoImageJobResult> Function(CosmoImageAction) poller) =>
        _app(SingleChildScrollView(
          child: Center(
            child: SizedBox(
              width: 360,
              child: CosmoImageCard(
                image: CosmoImageAction(
                    jobId: jobId, keyIndex: 0, caption: caption),
                firstPollDelay: const Duration(milliseconds: 10),
                pollInterval: const Duration(milliseconds: 10),
                poller: poller,
                opener: (url) async {
                  opened = url;
                  return true;
                },
              ),
            ),
          ),
        ));

    await tester.pumpWidget(card('job-a', 'صورة أ', (_) => gateA.future));
    await tester.pump(const Duration(milliseconds: 30));
    await tester.pumpWidget(card(
      'job-b',
      'صورة ب',
      (_) async => const CosmoImageJobResult(
        status: CosmoImageJobStatus.succeeded,
        linkUrl: 'https://example.com/b.png',
      ),
    ));
    await tester.pump(const Duration(milliseconds: 60));
    expect(find.textContaining('صورة ب', findRichText: true), findsWidgets);
    expect(find.text('تنزيل الأصلية'), findsOneWidget);

    gateA.complete(const CosmoImageJobResult(
      status: CosmoImageJobStatus.succeeded,
      linkUrl: 'https://example.com/a.png',
    ));
    await tester.pump(const Duration(milliseconds: 60));
    await tester.ensureVisible(find.text('تنزيل الأصلية'));
    await tester.pump();
    await tester.tap(find.text('تنزيل الأصلية'));
    await tester.pump(const Duration(milliseconds: 200));
    expect(opened, 'https://example.com/b.png');
  });

  testWidgets('a malformed image attachment chip falls back to its icon',
      (tester) async {
    final controller = TextEditingController();
    addTearDown(controller.dispose);
    await tester.pumpWidget(_app(CosmoView(
      messages: const [CosmoMessage(fromUser: false, text: 'أهلًا')],
      sending: false,
      inputController: controller,
      onSend: () async {},
      attachments: const [
        CosmoAttachment(
          name: 'broken.png',
          mimeType: 'image/png',
          sizeBytes: 3,
          data: '!!!not-base64!!!',
        ),
      ],
    )));
    await tester.pump(const Duration(milliseconds: 300));
    expect(tester.takeException(), isNull);
    expect(find.textContaining('broken.png'), findsWidgets);
  });

  testWidgets(
      'a media link inside a list renders as its card only, and '
      'the signed address stays out of the copy sheet', (tester) async {
    final controller = TextEditingController();
    addTearDown(controller.dispose);
    await tester.pumpWidget(_app(CosmoView(
      messages: const [
        CosmoMessage(
          fromUser: false,
          text: '- [افتح الملف](https://example.com/a.pdf?token=secret)\n'
              '- نقطة تانية',
        ),
      ],
      sending: false,
      inputController: controller,
      onSend: () async {},
    )));
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('ملف PDF'), findsOneWidget);
    expect(find.textContaining('افتح الملف', findRichText: true), findsNothing);

    await tester
        .longPress(find.textContaining('نقطة تانية', findRichText: true));
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.text('انسخ الرسالة'), findsOneWidget);
    expect(find.textContaining('token=secret'), findsNothing);
  });
}
