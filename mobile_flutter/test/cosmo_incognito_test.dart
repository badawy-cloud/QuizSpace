// «محادثة مؤقتة» (incognito) in the app, and the disclosure under the
// composer. Incognito means: the turn travels with noStore/incognito and no
// conversation id, nothing is written to the account, and turning it off
// drops the ephemeral words instead of letting them land in the saved chat.
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quizspace_mobile/data/quizspace_repository.dart';
import 'package:quizspace_mobile/design/qs_tokens.dart';
import 'package:quizspace_mobile/models/cosmo_history_models.dart';
import 'package:quizspace_mobile/screens/cosmo_screen.dart';
import 'package:quizspace_mobile/services/cosmo_attachments.dart';
import 'package:quizspace_mobile/models/study_subjects_models.dart';
import 'package:quizspace_mobile/services/mobile_ai_service.dart';

const _disclosure =
    'توليد الصور (SenseNova) والبحث في الويب أدوات خارجية بيستدعيها كوزمو عند الحاجة، وردود كوزمو نفسها بتيجي عبر بوابته الشخصية';

class _Server {
  final List<CosmoStoredMessage> messages = [];
  String conversationId = '';
  int saves = 0;
}

class _StoredRepository extends QuizSpaceRepository {
  _StoredRepository(this.server)
    : super(supabaseUrl: 'https://offline.invalid', supabaseAnonKey: 'offline');

  final _Server server;

  @override
  Future<CosmoHistory> loadCosmoHistory({String? conversationId}) async =>
      CosmoHistory(
        conversationId: server.conversationId,
        messages: List<CosmoStoredMessage>.of(server.messages),
      );

  @override
  Future<String> appendCosmoTurn({
    String? conversationId,
    required List<CosmoStoredMessage> messages,
  }) async {
    server.saves += 1;
    if (server.conversationId.isEmpty) server.conversationId = 'conv-test';
    server.messages.addAll(messages);
    return server.conversationId;
  }
}

class _Answerer implements CosmoAnswerer {
  @override
  Future<StudyExplainRequestResult> explainStudyMaterial(String materialId) =>
      throw UnimplementedError();
  @override
  Future<StudyExplainRequestResult> retryStudyExplanation(String explanationId) =>
      throw UnimplementedError();
  _Answerer(this.answer);

  final String answer;
  CosmoChatOptions? lastOptions;
  String? lastConversationId;
  bool sawConversationId = false;

  @override
  Future<String> ask(
    String prompt, {
    List<Map<String, String>> history = const [],
    List<CosmoAttachment> attachments = const [],
    CosmoCancellation? cancellation,
    CosmoChatOptions options = const CosmoChatOptions(),
  }) async => answer;

  @override
  Future<CosmoReply> askRich(
    String prompt, {
    List<Map<String, String>> history = const [],
    List<CosmoAttachment> attachments = const [],
    CosmoCancellation? cancellation,
    CosmoChatOptions options = const CosmoChatOptions(),
  }) async => CosmoReply(text: answer);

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
    lastOptions = options;
    lastConversationId = conversationId;
    sawConversationId = true;
    onPartial('رد: $prompt');
    return CosmoReply(text: 'رد: $prompt');
  }
}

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

Future<void> _open(
  WidgetTester tester, {
  required QuizSpaceRepository repository,
  required CosmoAnswerer answerer,
}) async {
  tester.view.physicalSize = const Size(390 * 3, 900 * 3);
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(
    MaterialApp(
      theme: QsTheme.light(),
      locale: const Locale('ar'),
      builder: (context, child) => Directionality(
        textDirection: TextDirection.rtl,
        child: child ?? const SizedBox.shrink(),
      ),
      home: Scaffold(
        body: CosmoScreen(repository: repository, answerer: answerer),
      ),
    ),
  );
  await tester.pump(const Duration(milliseconds: 300));
}

Future<void> _ask(WidgetTester tester, String question) async {
  await tester.enterText(find.byType(TextField).first, question);
  await tester.pump(const Duration(milliseconds: 200));
  await tester.tap(find.byIcon(Icons.arrow_upward_rounded).last);
  await tester.pump(const Duration(milliseconds: 600));
}

void main() {
  setUpAll(_loadFonts);

  test('incognito request body says no-store and hands over no thread', () {
    final body = cosmoRequestBody(
      prompt: 'سؤال سري',
      history: const [],
      conversationId: 'conv-1',
      clientMessageId: 'app-1',
      incognito: true,
    );
    expect(body['noStore'], isTrue);
    expect(body['incognito'], isTrue);
    expect(body.containsKey('conversationId'), isFalse);

    final normal = cosmoRequestBody(
      prompt: 'سؤال عادي',
      history: const [],
      conversationId: 'conv-1',
    );
    expect(normal.containsKey('noStore'), isFalse);
    expect(normal.containsKey('incognito'), isFalse);
    expect(normal['conversationId'], 'conv-1');
  });

  testWidgets('disclosure stands under the composer', (tester) async {
    await _open(
      tester,
      repository: _StoredRepository(_Server()),
      answerer: _Answerer('تمام.'),
    );
    expect(find.text(_disclosure), findsOneWidget);
    expect(find.text('محادثة مؤقتة'), findsOneWidget);
  });

  testWidgets('incognito turn is not saved, and leaving it drops the words', (
    tester,
  ) async {
    final server = _Server();
    final answerer = _Answerer('رد مؤقت.');
    await _open(
      tester,
      repository: _StoredRepository(server),
      answerer: answerer,
    );

    // A normal turn first, so there is a saved conversation to protect.
    await _ask(tester, 'سؤال محفوظ');
    expect(server.saves, 1);
    expect(answerer.lastOptions!.incognito, isFalse);

    await tester.tap(find.text('محادثة مؤقتة'));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.textContaining('المحادثة المؤقتة شغالة'), findsWidgets);
    // The saved words do not ride into the ephemeral chat.
    expect(find.text('سؤال محفوظ'), findsNothing);

    await _ask(tester, 'سؤال مؤقت');
    expect(find.text('سؤال مؤقت'), findsOneWidget);
    expect(find.text('رد: سؤال مؤقت'), findsOneWidget);
    expect(answerer.lastOptions!.incognito, isTrue);
    expect(answerer.sawConversationId, isTrue);
    expect(answerer.lastConversationId, isNull);
    expect(server.saves, 1, reason: 'incognito wrote to the account');
    expect(server.messages.length, 2);

    // Turning it off drops the ephemeral words and brings the saved chat back.
    await tester.tap(find.textContaining('محادثة مؤقتة شغالة — مش بتتحفظ'));
    await tester.pump(const Duration(milliseconds: 600));
    expect(find.text('سؤال مؤقت'), findsNothing);
    expect(find.text('رد: سؤال مؤقت'), findsNothing);
    expect(find.text('سؤال محفوظ'), findsOneWidget);
    expect(server.saves, 1);
  });
}
