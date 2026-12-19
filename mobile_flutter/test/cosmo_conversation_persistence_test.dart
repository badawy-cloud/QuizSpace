// Cosmo's conversation used to live in the widget: leaving the screen threw it
// away, while the site kept it per member. These tests drive the screen the way
// a member does — type, send, get an answer, leave, come back — and check the
// conversation is drawn from the server's copy, not from the widget's memory.
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quizspace_mobile/data/quizspace_repository.dart';
import 'package:quizspace_mobile/design/qs_tokens.dart';
import 'package:quizspace_mobile/models/cosmo_history_models.dart';
import 'package:quizspace_mobile/screens/cosmo_screen.dart';
import 'package:quizspace_mobile/services/cosmo_attachments.dart';
import 'package:quizspace_mobile/services/mobile_ai_service.dart';

/// The account's rows, as the server would hold them. Shared by every repository
/// instance in a test, which is what makes "leave and come back" and "start the
/// app again" the same thing from the screen's point of view.
class _Server {
  final List<CosmoStoredMessage> messages = [];
  String conversationId = '';
  int saves = 0;
  bool failLoad = false;
  bool failSave = false;
}

class _StoredRepository extends QuizSpaceRepository {
  _StoredRepository(this.server)
      : super(supabaseUrl: 'https://offline.invalid', supabaseAnonKey: 'offline');

  final _Server server;

  @override
  Future<CosmoHistory> loadCosmoHistory({String? conversationId}) async {
    if (server.failLoad) throw const MobileSessionException('offline');
    return CosmoHistory(
      conversationId: server.conversationId,
      messages: List<CosmoStoredMessage>.of(server.messages),
    );
  }

  @override
  Future<String> appendCosmoTurn({
    String? conversationId,
    required List<CosmoStoredMessage> messages,
  }) async {
    if (server.failSave) throw const MobileSessionException('offline');
    server.saves += 1;
    if (server.conversationId.isEmpty) server.conversationId = 'conv-test';
    server.messages.addAll(messages);
    return server.conversationId;
  }
}

class _Answerer implements CosmoAnswerer {
  @override
  Future<CosmoReply> askRich(
    String prompt, {
    List<Map<String, String>> history = const [],
    List<CosmoAttachment> attachments = const [],
    CosmoCancellation? cancellation,
    CosmoChatOptions options = const CosmoChatOptions(),
  }) async =>
      CosmoReply(
          text: await ask(prompt,
              history: history,
              attachments: attachments,
              cancellation: cancellation,
              options: options));

  @override
  Future<CosmoReply> askRichStreaming(
    String prompt, {
    List<Map<String, String>> history = const [],
    List<CosmoAttachment> attachments = const [],
    CosmoCancellation? cancellation,
    CosmoChatOptions options = const CosmoChatOptions(),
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

  _Answerer(this.answer);

  final String answer;
  int asked = 0;

  @override
  Future<String> ask(
    String prompt, {
    List<Map<String, String>> history = const [],
    List<CosmoAttachment> attachments = const [],
    CosmoCancellation? cancellation,
    CosmoChatOptions options = const CosmoChatOptions(),
  }) async {
    asked += 1;
    return answer;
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
}

Future<void> _ask(WidgetTester tester, String question) async {
  await tester.enterText(find.byType(TextField).first, question);
  await tester.pump(const Duration(milliseconds: 200));
  await tester.tap(find.byIcon(Icons.arrow_upward_rounded).last);
  await tester.pump(const Duration(milliseconds: 600));
}

void main() {
  setUpAll(_loadFonts);

  testWidgets('what was said is there after leaving the screen and coming back',
      (tester) async {
    final server = _Server();
    final answerer = _Answerer('الطرح بيسأل عن الفرق بين العددين.');

    await _open(tester,
        repository: _StoredRepository(server), answerer: answerer);
    await _ask(tester, 'إيه الفرق بين الطرح والجمع؟');

    expect(find.text('إيه الفرق بين الطرح والجمع؟'), findsOneWidget);
    expect(find.text('الطرح بيسأل عن الفرق بين العددين.'), findsOneWidget);
    expect(server.messages.length, 2, reason: 'the exchange was never written');
    expect(server.messages.first.fromUser, isTrue);
    expect(server.messages.last.fromUser, isFalse);

    // Leaving the screen: the widget and its state are gone.
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(milliseconds: 200));

    // Coming back, with a fresh repository and a fresh screen over the same
    // account: this is the same code path a cold start takes.
    final answerer2 = _Answerer('إجابة تانية.');
    await _open(tester,
        repository: _StoredRepository(server), answerer: answerer2);
    await tester.pump(const Duration(milliseconds: 400));

    expect(find.text('إيه الفرق بين الطرح والجمع؟'), findsOneWidget,
        reason: 'the question did not come back');
    expect(find.text('الطرح بيسأل عن الفرق بين العددين.'), findsOneWidget,
        reason: 'the answer did not come back');
    expect(find.textContaining('أهلًا بيك'), findsNothing,
        reason: 'a returning member was shown the first-run welcome');
    expect(answerer2.asked, 0, reason: 'coming back must not ask Cosmo again');
  });

  testWidgets('the second exchange lands in the same conversation', (tester) async {
    final server = _Server();
    final answerer = _Answerer('تمام.');
    await _open(tester, repository: _StoredRepository(server), answerer: answerer);
    await _ask(tester, 'سؤال أول');
    await _ask(tester, 'سؤال تاني');
    expect(server.saves, 2);
    expect(server.conversationId, 'conv-test');
    expect(server.messages.length, 4);
  });

  testWidgets('a member with nothing saved still opens on the welcome', (tester) async {
    await _open(tester,
        repository: _StoredRepository(_Server()), answerer: _Answerer('تمام.'));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.textContaining('أهلًا بيك'), findsOneWidget);
  });

  testWidgets('a read that fails says so instead of showing an empty chat',
      (tester) async {
    final server = _Server()
      ..failLoad = true
      ..messages.add(const CosmoStoredMessage(fromUser: true, text: 'سؤال قديم'));
    await _open(tester, repository: _StoredRepository(server), answerer: _Answerer('تمام.'));
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.textContaining('مش قادرين نجيب المحادثة القديمة'), findsOneWidget);
  });

  testWidgets('a save that fails keeps the words and says they are not kept',
      (tester) async {
    final server = _Server()..failSave = true;
    await _open(tester, repository: _StoredRepository(server), answerer: _Answerer('الرد هنا.'));
    await _ask(tester, 'سؤالي');
    expect(find.text('سؤالي'), findsOneWidget);
    expect(find.text('الرد هنا.'), findsOneWidget);
    expect(find.textContaining('المحادثة مش محفوظة في حسابك'), findsOneWidget);
  });
}
