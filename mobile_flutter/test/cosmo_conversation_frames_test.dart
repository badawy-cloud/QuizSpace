// The conversation a member comes back to, 390, light and dark.
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quizspace_mobile/data/quizspace_repository.dart';
import 'package:quizspace_mobile/design/qs_tokens.dart';
import 'package:quizspace_mobile/models/cosmo_history_models.dart';
import 'package:quizspace_mobile/screens/cosmo_screen.dart';
import 'package:quizspace_mobile/services/cosmo_attachments.dart';
import 'package:quizspace_mobile/models/study_subjects_models.dart';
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
      : super(
            supabaseUrl: 'https://offline.invalid', supabaseAnonKey: 'offline');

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
  Future<StudyExplainRequestResult> explainStudyMaterial(String materialId) =>
      throw UnimplementedError();
  @override
  Future<StudyExplainRequestResult> retryStudyExplanation(String explanationId) =>
      throw UnimplementedError();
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

const _shot = Key('shot');

Future<void> _capture(WidgetTester tester, String name) async {
  await tester.runAsync(() async {
    final boundary =
        tester.renderObject<RenderRepaintBoundary>(find.byKey(_shot));
    final image = await boundary.toImage(pixelRatio: 1.6);
    final data = await image.toByteData(format: ui.ImageByteFormat.png);
    File('${Directory.systemTemp.path}/$name')
        .writeAsBytesSync(data!.buffer.asUint8List());
    image.dispose();
    debugPrint('capture: ${Directory.systemTemp.path}/$name');
  });
}

Future<void> _render(WidgetTester tester, ThemeData theme, String name) async {
  // What the account already holds when the screen opens: the member's question
  // and Cosmo's answer, written on the previous visit.
  final server = _Server()
    ..conversationId = 'conv-frames'
    ..messages.addAll(const [
      CosmoStoredMessage(fromUser: true, text: 'إيه الفرق بين الطرح والجمع؟'),
      CosmoStoredMessage(
          fromUser: false,
          text: 'الطرح بيسأل عن الفرق بين العددين، والجمع عن مجموعهما. '
              'مثال: ٥ - ٢ = ٣ فرق، و٢ + ٣ = ٥ مجموع.'),
    ]);
  tester.view.physicalSize = const Size(390 * 3, 900 * 3);
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);

  await tester.pumpWidget(RepaintBoundary(
    key: _shot,
    child: MaterialApp(
      theme: theme,
      locale: const Locale('ar'),
      builder: (context, child) => Directionality(
        textDirection: TextDirection.rtl,
        child: child ?? const SizedBox.shrink(),
      ),
      home: Scaffold(
        body: CosmoScreen(
            repository: _StoredRepository(server),
            answerer: _Answerer('تمام.')),
      ),
    ),
  ));
  await tester.pump(const Duration(milliseconds: 300));
  await tester.pump(const Duration(milliseconds: 600));
  debugPrint(
      'messages on screen: ${find.textContaining('الطرح بيسأل').evaluate().length}');
  await _capture(tester, name);
}

void main() {
  setUpAll(_loadFonts);
  testWidgets('conversation kept light', (tester) async {
    await _render(tester, QsTheme.light(), 'cosmo-kept-light.png');
  });
  testWidgets('conversation kept dark', (tester) async {
    await _render(tester, QsTheme.dark(), 'cosmo-kept-dark.png');
  });
}
