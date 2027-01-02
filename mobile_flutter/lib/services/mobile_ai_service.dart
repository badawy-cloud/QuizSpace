import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:firebase_auth/firebase_auth.dart' as firebase;

import '../data/quizspace_repository.dart';
import '../models/study_subjects_models.dart';
import '../security/app_integrity.dart';
import '../security/pinned_http.dart';
import 'account_security_api.dart';
import 'cosmo_attachments.dart';

/// A reply the player stopped. Closing the socket is what ends the request, not
/// a flag the screen flips while the network keeps working.
class CosmoCancellation {
  bool _cancelled = false;
  final List<void Function()> _closers = [];

  bool get isCancelled => _cancelled;

  void cancel() {
    if (_cancelled) return;
    _cancelled = true;
    // Every bound client closes, not just the last one bound: a turn can
    // pass through search, then streaming, then the regular-route
    // fallback, and stop has to reach whichever of them is in flight.
    for (final close in _closers) {
      close();
    }
    _closers.clear();
  }

  void bind(void Function() close) {
    if (_cancelled) {
      close();
      return;
    }
    _closers.add(close);
  }
}

/// Thrown when the player stopped the reply. Not an error to show: the screen
/// goes back to idle and keeps what they typed.
class CosmoCancelledException implements Exception {
  const CosmoCancelledException();
}

/// Internal: the stream produced no words, so the regular route should be
/// asked instead — the web client's fallback, never shown to the player.
class _CosmoStreamFallback implements Exception {
  const _CosmoStreamFallback();
}

/// One thing the worker's SSE route said: a piece of answer text, an action
/// to carry with the reply, or the stream's own failure notice.
class CosmoSseEvent {
  const CosmoSseEvent({this.delta = '', this.action, this.error = false});

  final String delta;
  final CosmoAction? action;
  final bool error;
}

/// Reads the worker's `text/event-stream` answer the way the web client's
/// `consumeSseLine` does: `data:` lines only, keepalive comments and
/// malformed lines ignored, `[DONE]` ends it, some providers prepend
/// `[OPENAI_STREAM_CHUNK]`. Fed chunk by chunk as bytes land; a line split
/// across chunks waits in the buffer, and [finish] flushes a last line that
/// arrived without its newline.
class CosmoSseParser {
  /// One event line past this is not an event: the largest legitimate
  /// line carries a file action whose content is capped at 40k, so a
  /// megabyte without a newline is a broken or hostile stream, and
  /// buffering it whole is how a chat turn runs the phone out of memory.
  static const int maxLineLength = 1024 * 1024;

  String _buffer = '';

  List<CosmoSseEvent> feed(String chunk) {
    _buffer += chunk;
    final lines = _buffer.split('\n');
    _buffer = lines.removeLast();
    final events = [for (final line in lines) ..._eventsIn(line)];
    if (_buffer.length > maxLineLength) {
      // The complete lines in this chunk are still events; only the
      // unterminated remainder is the broken part.
      _buffer = '';
      events.add(const CosmoSseEvent(error: true));
    }
    return events;
  }

  List<CosmoSseEvent> finish() {
    final rest = _buffer;
    _buffer = '';
    return rest.trim().isEmpty ? const [] : _eventsIn(rest);
  }

  List<CosmoSseEvent> _eventsIn(String line) {
    if (line.length > maxLineLength) {
      return const [CosmoSseEvent(error: true)];
    }
    final trimmed = line.trim();
    if (!trimmed.startsWith('data:')) return const [];
    var data = trimmed.substring(5).trim();
    if (data.isEmpty || data == '[DONE]') return const [];
    if (data.startsWith('[OPENAI_STREAM_CHUNK]')) {
      data = data.substring('[OPENAI_STREAM_CHUNK]'.length).trim();
    }
    final Object? decoded;
    try {
      decoded = jsonDecode(data);
    } on FormatException {
      return const [];
    }
    if (decoded is! Map) return const [];
    final map = Map<String, dynamic>.from(decoded);
    final streamError = map['error'];
    if (streamError != null && streamError != false && streamError != '') {
      return const [CosmoSseEvent(error: true)];
    }
    if (map.containsKey('cosmo_action')) {
      final action = parseCosmoAction(map['cosmo_action']);
      return action == null ? const [] : [CosmoSseEvent(action: action)];
    }
    // Tool progress (`cosmo_tool`) needs no event: the screen's stage line
    // already says Cosmo is working, and the words are what it waits for.
    final choices = map['choices'];
    if (choices is List && choices.isNotEmpty) {
      final first = choices.first;
      if (first is Map) {
        final delta = first['delta'];
        if (delta is Map) {
          final content = _deltaText(delta['content']);
          if (content.isNotEmpty) return [CosmoSseEvent(delta: content)];
        }
      }
    }
    return const [];
  }
}

/// The words in one stream delta. Providers send a plain string, or a
/// list of content parts (`{type: text, text: ...}`); anything else is
/// not words. The old `toString()` on a part list put the raw
/// `[{type: text, ...}]` structure itself into the chat bubble.
String _deltaText(Object? content) {
  if (content is String) return content;
  if (content is List) {
    final buffer = StringBuffer();
    for (final part in content) {
      if (part is String) {
        buffer.write(part);
      } else if (part is Map && part['text'] is String) {
        buffer.write(part['text'] as String);
      } else if (part is Map &&
          part['text'] is Map &&
          (part['text'] as Map)['value'] is String) {
        buffer.write((part['text'] as Map)['value'] as String);
      }
    }
    return buffer.toString();
  }
  return '';
}

/// What the Cosmo screen needs from whatever answers: the app's real service in
/// the app, a stand-in in a test, so the whole conversation can be driven without
/// a network.
abstract class CosmoAnswerer {
  Future<String> ask(
    String prompt, {
    List<Map<String, String>> history,
    List<CosmoAttachment> attachments,
    CosmoCancellation? cancellation,
    CosmoChatOptions options = const CosmoChatOptions(),
  });

  /// «اشرحلي» for one study material: the server creates a pending
  /// explanation row and Cosmo produces the شرح in the background —
  /// the chat ack is never saved as the explanation. The default
  /// refuses, so a stand-in answerer keeps working; the real service
  /// overrides it with the study-explain route.
  Future<StudyExplainRequestResult> explainStudyMaterial(String materialId) =>
      throw const MobileSessionException(
          'خدمة الشرح مش متاحة دلوقتي. جرّب تاني بعد شوية.');

  /// Re-run a failed explanation attempt (same row, back to pending).
  Future<StudyExplainRequestResult> retryStudyExplanation(
          String explanationId) =>
      throw const MobileSessionException(
          'خدمة الشرح مش متاحة دلوقتي. جرّب تاني بعد شوية.');

  /// The reply with whatever action the worker attached (a generated
  /// file/chart, a quiz-studio request). The default is words only, so a
  /// stand-in answerer keeps working; the real service overrides it.
  Future<CosmoReply> askRich(
    String prompt, {
    List<Map<String, String>> history = const [],
    List<CosmoAttachment> attachments = const [],
    CosmoCancellation? cancellation,
    CosmoChatOptions options = const CosmoChatOptions(),
  }) async {
    final text = await ask(
      prompt,
      history: history,
      attachments: attachments,
      cancellation: cancellation,
      options: options,
    );
    return CosmoReply(text: text);
  }

  /// [askRich] with the reply arriving piece by piece: [onPartial] is called
  /// with the whole text so far every time more of it lands, the way the web
  /// chat's `askAIStream` reports `fullTextSoFar`. The default waits for the
  /// full reply and reports it once, so a stand-in answerer keeps working;
  /// the real service overrides it with the worker's SSE route.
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
    final reply = await askRich(
      prompt,
      history: history,
      attachments: attachments,
      cancellation: cancellation,
      options: options,
    );
    onPartial(reply.text);
    return reply;
  }
}

/// The eight Cosmo modes the web chat offers (`CosmoModes.ts`), with the same
/// ids, Arabic labels and instruction suffixes. The worker has no `mode`
/// field: on the web the mode travels as the `systemInstruction` suffix and,
/// for the search modes, as a `/api/ai/search` call whose results are folded
/// into the prompt. The app sends exactly that shape.
enum CosmoMode {
  instant('instant', 'إجابة فورية', 'إجابات سريعة ومباشرة'),
  thinking('thinking', 'تفكير معمق', 'تحليل منطقي خطوة بخطوة'),
  search('search', 'بحث موثق', 'إجابات مدعومة بمصادر حقيقية'),
  deepResearch('deep_research', 'بحث متعمق', 'دراسة متعددة المصادر مع تقرير'),
  study('study', 'تعلم تفاعلي', 'شرح تدريجي وتلميحات وأسئلة'),
  problemSolving(
      'problem_solving', 'حل مسائل', 'حل رياضي وعلمي مع تدقيق الوحدات'),
  creation('creation', 'إنشاء محتوى', 'اختبارات وملخصات وبطاقات وخطط'),
  analysis('analysis', 'تحليل الأداء', 'تحليل درجاتك ونقاط ضعفك');

  const CosmoMode(this.id, this.labelAr, this.descAr);

  final String id;
  final String labelAr;
  final String descAr;

  static CosmoMode? fromId(String? id) {
    for (final mode in values) {
      if (mode.id == id) return mode;
    }
    return null;
  }

  /// The web's `buildModeInstruction(mode, isAr=true)`, verbatim.
  String get instruction => switch (this) {
        CosmoMode.thinking =>
          '\n\n[وضع التفكير المعمق] حلّل الطلب بعناية. قدّم تحليلاً منظماً يتضمن: 1) فهم المسألة 2) تحديد المعطيات والمطلوب 3) خطوات التحليل المنطقي 4) النتيجة المدعومة بالتبرير. لا تعرض "تفكيرك الداخلي" بل قدّم شرحاً واضحاً ومبرراً.',
        CosmoMode.search =>
          '\n\n[وضع البحث الموثق] استخدم نتائج البحث المرفقة لتقديم إجابة مدعومة بمصادر حقيقية. اذكر كل مصدر استخدمته برابطه. ميّز بوضوح بين المعلومات المؤكدة من المصادر والاستنتاجات الشخصية. إذا لم تتوفر أداة بحث، صرّح بذلك.',
        CosmoMode.deepResearch =>
          '\n\n[وضع البحث المتعمق] أجرِ دراسة شاملة متعددة الخطوات: 1) فكّك السؤال إلى أسئلة فرعية 2) ابحث في كل محور 3) قارن الأدلة وكشف التناقضات 4) اكتب تقريراً منظماً بعناوين واضحة مع ذكر المصادر وتواريخها. لا تختلق مراجع وهمية.',
        CosmoMode.study =>
          '\n\n[وضع التعلم التفاعلي] اشرح بأسلوب سقراطي تدريجي. ابدأ بسؤال تمهيدي لقياس فهم الطالب، ثم قدّم الشرح على مراحل مع تلميحات، واختم بسؤال تحقق من الفهم. لا تحرق الإجابة مباشرة إلا إذا طلب الطالب ذلك صراحةً.',
        CosmoMode.problemSolving =>
          '\n\n[وضع حل المسائل] حل المسألة خطوة بخطوة بمنهج علمي دقيق. اكتب المعطيات والمطلوب أولاً، ثم القوانين المستخدمة، ثم خطوات الحل بالتفصيل مع التعويض، وتحقق من صحة الوحدات الفيزيائية والنتيجة النهائية. استخدم تنسيق رياضي واضح.',
        CosmoMode.creation =>
          '\n\n[وضع الإنشاء] أنشئ محتوى تعليمي عالي الجودة (ملخصات، بطاقات استذكار، خطط دراسية) بتنظيم احترافي وتقسيم واضح بالعناوين والنقاط. ركّز على الدقة العلمية والشمولية.',
        CosmoMode.analysis =>
          '\n\n[وضع تحليل الأداء] حلّل بيانات أداء الطالب المتاحة فقط. حدّد نقاط القوة والضعف بدقة، واقترح خطة تحسين مخصصة. لا تخترع بيانات غير موجودة. إذا كانت البيانات غير كافية، اطلب من الطالب إكمال اختبار أولاً.',
        CosmoMode.instant => '',
      };
}

/// The web's `detectCosmoMode`, same rules in the same order, for the
/// «تلقائي» choice.
CosmoMode detectCosmoMode(String text) {
  final t = text.toLowerCase().trim();
  bool has(String pattern) => RegExp(pattern, caseSensitive: false).hasMatch(t);
  if (has(
      r'(?:ابحث بعمق|بحث متعمق|تقرير بحثي|دراسة مقارنة)|\b(?:deep research|research report|compare sources|in-depth analysis)\b')) {
    return CosmoMode.deepResearch;
  }
  if (has(
      r'(?:ابحث|بحث|على الإنترنت|علي الانترنت|آخر الأخبار|اخر الاخبار|مصادر)|\b(?:search|research|latest news|on the web|find online)\b')) {
    return CosmoMode.search;
  }
  if (has(
      r'(?:حل|احسب|ناتج|معادلة|تكامل|مشتقة)|\b(?:solve|calculate|integral|derivative|equation|formula|compute)\b|\d+\s*[+\-×÷*/^]\s*\d+')) {
    return CosmoMode.problemSolving;
  }
  if (has(
      r'(?:اشرحلي|اشرح لي|علمني|فهمني|بسطلي)|\b(?:explain|teach me|help me understand|simplify|break down|tutor)\b')) {
    return CosmoMode.study;
  }
  if (has(
      r'(?:حلل أدائي|حلل درجاتي|نقاط ضعفي|تقدمي)|\b(?:analyze my|my performance|my scores|my progress|weak points|strengths)\b')) {
    return CosmoMode.analysis;
  }
  if (has(
      r'(?:لخص|ملخص|بطاقات|فلاش كارد|خطة مراجعة|خطة دراسية)|\b(?:summarize|summary|flashcard|study plan|review plan)\b')) {
    return CosmoMode.creation;
  }
  if (t.length > 40 &&
      has(r"(?:فكر|حلل|قارن|ناقش|لماذا|كيف يمكن|ما الفرق)|\b(?:think|analyze|compare|discuss|why|how can|what.s the difference|pros and cons|evaluate)\b")) {
    return CosmoMode.thinking;
  }
  return CosmoMode.instant;
}

/// What the composer chose for one message. A null [mode] is «تلقائي»: the
/// mode is detected from the words, the way the web's auto mode does.
class CosmoChatOptions {
  const CosmoChatOptions(
      {this.mode, this.webSearch = false, this.incognito = false});

  final CosmoMode? mode;
  final bool webSearch;

  /// «محادثة مؤقتة»: the turn travels with `noStore`/`incognito` so the
  /// server keeps nothing of it, and the screen keeps nothing locally
  /// either. The web chat's incognito toggle, in the app.
  final bool incognito;

  CosmoMode effectiveMode(String prompt) => mode ?? detectCosmoMode(prompt);

  /// The web's `wantsWebSearch`: the toggle, a search mode, or the words
  /// themselves asking for the web.
  bool wantsWebSearch(String prompt) {
    final effective = effectiveMode(prompt);
    return webSearch ||
        effective == CosmoMode.search ||
        effective == CosmoMode.deepResearch ||
        RegExp(
          r'(?:ابحث|بحث|على الإنترنت|علي الانترنت|آخر الأخبار|اخر الاخبار|مصادر)|\b(?:search|research|latest news|on the web)\b',
          caseSensitive: false,
        ).hasMatch(prompt);
  }
}

class MobileAiService implements CosmoAnswerer, QuizAiGenerator {
  static const workerUrl = String.fromEnvironment('AI_WORKER_URL');

  static int _turnCounter = 0;

  /// The account a request belongs to, captured before any await. A turn
  /// can run for minutes (search, then the gateway), and the account can
  /// change underneath it: without the captured uid the reply, the file
  /// action and the quota all land on whoever is signed in when it
  /// finishes, and one member's question is answered into another's chat.
  String? _currentUid() => firebase.FirebaseAuth.instance.currentUser?.uid;

  void _ensureSameOwner(String ownerUid) {
    if (_currentUid() != ownerUid) {
      throw const MobileSessionException(
          'اتغيّر الحساب أثناء الطلب، فوقفناه. ابعت طلبك تاني من حسابك الحالي.');
    }
  }

  /// A fresh Firebase token for [user], with every refusal said in
  /// Arabic. Some doors used to let the raw Firebase exception reach
  /// the screen in English; all of them come through here now.
  Future<String> _freshToken(firebase.User user) async {
    final String? token;
    try {
      token = await user.getIdToken(true);
    } catch (_) {
      throw const MobileSessionException(
          'تعذر تأمين الجلسة. تحقق من الإنترنت وسجّل الدخول مرة أخرى لو استمرت المشكلة.');
    }
    if (token == null || token.isEmpty) {
      throw const MobileSessionException(
          'تعذر تأمين الجلسة. سجّل الدخول مرة أخرى.');
    }
    return token;
  }

  /// A JSON response body, read with a ceiling. `join()` on the whole
  /// stream trusted the server to stop; a broken or hostile response
  /// could grow until the phone killed the app mid-turn. 4 MiB is far
  /// past the largest legitimate body (a file action's content is
  /// capped at 40k, a generate batch is ten questions).
  Future<String> _readBodyCapped(HttpClientResponse response) async {
    const maxBytes = 4 * 1024 * 1024;
    final bytes = <int>[];
    await for (final chunk in response) {
      bytes.addAll(chunk);
      if (bytes.length > maxBytes) {
        throw const MobileSessionException('وصل رد أكبر من المسموح من Cosmo.');
      }
    }
    return utf8.decode(bytes);
  }

  /// The worker endpoint for [path]. The Firebase token rides on every
  /// one of these requests, so a build configured with a plain-http or
  /// credential-carrying worker URL is refused instead of sending the
  /// token in the clear.
  Uri _workerEndpoint(String path) {
    final base = Uri.tryParse(workerUrl.trim());
    if (base == null ||
        base.scheme != 'https' ||
        base.host.isEmpty ||
        base.userInfo.isNotEmpty ||
        base.hasQuery ||
        base.hasFragment ||
        RegExp(r'\s').hasMatch(workerUrl.trim())) {
      throw const MobileSessionException(
          'خدمة الذكاء الاصطناعي غير مضبوطة في نسخة التطبيق الحالية.');
    }
    return Uri.parse(
        '${workerUrl.trim().replaceFirst(RegExp(r'/+$'), '')}$path');
  }

  /// Asks Cosmo, optionally with the files the player attached. The files go
  /// to the worker in the web composer's own shape (`attachments`), so the
  /// same server-side reading, vision and file tools apply on the phone.
  @override
  Future<String> ask(
    String prompt, {
    List<Map<String, String>> history = const [],
    List<CosmoAttachment> attachments = const [],
    CosmoCancellation? cancellation,
    CosmoChatOptions options = const CosmoChatOptions(),
  }) async {
    final reply = await askRich(
      prompt,
      history: history,
      attachments: attachments,
      cancellation: cancellation,
      options: options,
    );
    return reply.text;
  }

  /// POST /api/ai/study-explain {material_id}: same worker door and
  /// device headers as [ask] (via [_postJson]); the server reads the
  /// material's file itself and the finished شرح lands in the hub
  /// payload as a completed explanation row.
  @override
  Future<StudyExplainRequestResult> explainStudyMaterial(
      String materialId) async {
    if (materialId.trim().isEmpty) {
      throw const MobileSessionException(
          'تعذر بدء الشرح دلوقتي. جرّب تاني بعد شوية.');
    }
    final body = await _postJson(
      '/api/ai/study-explain',
      {'material_id': materialId.trim()},
      timeout: const Duration(seconds: 30),
      paidMessage: 'شرح المحاضرات بكوزمو متاح حسب حدّك اليومي في باقتك.',
      failureMessage: 'تعذر بدء الشرح دلوقتي. جرّب تاني بعد شوية.',
    );
    return _studyExplainResult(body);
  }

  /// POST /api/ai/study-explain/retry {explanation_id}.
  @override
  Future<StudyExplainRequestResult> retryStudyExplanation(
      String explanationId) async {
    if (explanationId.trim().isEmpty) {
      throw const MobileSessionException(
          'تعذر إعادة الشرح دلوقتي. جرّب تاني بعد شوية.');
    }
    final body = await _postJson(
      '/api/ai/study-explain/retry',
      {'explanation_id': explanationId.trim()},
      timeout: const Duration(seconds: 30),
      paidMessage: 'شرح المحاضرات بكوزمو متاح حسب حدّك اليومي في باقتك.',
      failureMessage: 'تعذر إعادة الشرح دلوقتي. جرّب تاني بعد شوية.',
    );
    return _studyExplainResult(body);
  }

  StudyExplainRequestResult _studyExplainResult(Map<String, dynamic> body) {
    final result = StudyExplainRequestResult.fromMap(body);
    if (body['ok'] != true || result.explanationId.isEmpty) {
      final error = _scalarText(body['error']).trim();
      throw MobileSessionException(
        RegExp(r'[\u0600-\u06FF]').hasMatch(error)
            ? error
            : 'تعذر بدء الشرح دلوقتي. جرّب تاني بعد شوية.',
        code: _scalarText(body['code']).trim().isEmpty
            ? null
            : _scalarText(body['code']).trim(),
      );
    }
    return result;
  }

  @override
  Future<CosmoReply> askRich(
    String prompt, {
    List<Map<String, String>> history = const [],
    List<CosmoAttachment> attachments = const [],
    CosmoCancellation? cancellation,
    CosmoChatOptions options = const CosmoChatOptions(),
  }) async {
    final prepared = await _prepareCosmo(
      prompt,
      attachments: attachments,
      cancellation: cancellation,
      options: options,
    );
    return _postCosmoChat(
      token: prepared.token,
      ownerUid: prepared.ownerUid,
      promptForCosmo: prepared.promptForCosmo,
      history: history,
      attachments: attachments,
      mode: prepared.mode,
      incognito: options.incognito,
      cancellation: cancellation,
    );
  }

  /// The streaming door, mirroring the web's `askAIStream`: a text-only
  /// question goes to the worker's SSE route (`/api/ai/chat/stream`) and
  /// [onPartial] hears the whole text so far as each piece lands; a question
  /// with files stays on the regular route, exactly as on the web, because
  /// streaming providers have accepted the connection before validating a
  /// PDF/file part and then answered as if the file was never there. A stream
  /// that fails before any words arrive falls back to the regular route once,
  /// the web's own fallback; a stream that dies after words arrived keeps
  /// those words as the reply instead of throwing them away.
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
    final prepared = await _prepareCosmo(
      prompt,
      attachments: attachments,
      cancellation: cancellation,
      options: options,
    );
    // One turn, one key: if the stream dies ambiguously after the server
    // already started (and charged) the job, the fallback re-ask must be
    // recognisable as the same turn, not a second paid one.
    final turnId = (clientMessageId == null || clientMessageId.trim().isEmpty)
        ? 'app-${DateTime.now().microsecondsSinceEpoch}-${_turnCounter++}'
        : clientMessageId.trim();
    if (attachments.isNotEmpty) {
      final reply = await _postCosmoChat(
        token: prepared.token,
        ownerUid: prepared.ownerUid,
        promptForCosmo: prepared.promptForCosmo,
        history: history,
        attachments: attachments,
        mode: prepared.mode,
        conversationId: conversationId,
        clientMessageId: turnId,
        incognito: options.incognito,
        cancellation: cancellation,
      );
      onPartial(reply.text);
      return reply;
    }
    try {
      return await _streamCosmoChat(
        token: prepared.token,
        ownerUid: prepared.ownerUid,
        promptForCosmo: prepared.promptForCosmo,
        history: history,
        mode: prepared.mode,
        conversationId: conversationId,
        clientMessageId: turnId,
        incognito: options.incognito,
        cancellation: cancellation,
        onPartial: onPartial,
      );
    } on _CosmoStreamFallback {
      if (cancellation?.isCancelled == true) {
        throw const CosmoCancelledException();
      }
      final reply = await _postCosmoChat(
        token: prepared.token,
        ownerUid: prepared.ownerUid,
        promptForCosmo: prepared.promptForCosmo,
        history: history,
        attachments: attachments,
        mode: prepared.mode,
        conversationId: conversationId,
        clientMessageId: turnId,
        incognito: options.incognito,
        cancellation: cancellation,
      );
      onPartial(reply.text);
      return reply;
    }
  }

  /// Everything both doors share before the request itself: the prompt
  /// checked, the session token, the mode, and the web search folded into
  /// the prompt the way the web composer folds it.
  Future<
      ({
        String token,
        String ownerUid,
        String promptForCosmo,
        CosmoMode mode
      })> _prepareCosmo(
    String prompt, {
    required List<CosmoAttachment> attachments,
    CosmoCancellation? cancellation,
    required CosmoChatOptions options,
  }) async {
    try {
      AppIntegrityGuard.ensureGenuine();
    } on TamperedBuildException {
      throw const MobileSessionException(tamperedBuildMessage);
    }
    final normalizedPrompt = prompt.trim();
    if (normalizedPrompt.isEmpty && attachments.isEmpty) {
      throw const MobileSessionException('اكتب سؤالًا واضحًا وقصيرًا لـCosmo.');
    }
    if (normalizedPrompt.length > 8000) {
      throw const MobileSessionException(
          'سؤالك طويل زيادة عن الحد المسموح. قصّره أو قسّمه على رسالتين.');
    }
    // Before the token, the search or any quota: an attachment set the
    // worker would refuse is refused here, in Arabic, for free.
    try {
      CosmoAttachments.validateForMessage(attachments);
    } on CosmoAttachmentException catch (error) {
      throw MobileSessionException(error.message);
    }
    if (workerUrl.trim().isEmpty) {
      throw const MobileSessionException(
          'خدمة Cosmo غير مضبوطة في نسخة التطبيق الحالية.');
    }
    final user = firebase.FirebaseAuth.instance.currentUser;
    if (user == null) {
      throw const MobileSessionException('سجّل الدخول أولًا لاستخدام Cosmo.');
    }
    final ownerUid = user.uid;
    final token = await _freshToken(user);
    _ensureSameOwner(ownerUid);
    if (cancellation?.isCancelled == true) {
      throw const CosmoCancelledException();
    }
    final mode = options.effectiveMode(normalizedPrompt);
    // Web search first, exactly as the web composer does it: the worker's
    // /api/ai/search results are folded into the prompt, and a search that
    // cannot run is said inside the prompt instead of failing the message.
    var promptForCosmo = normalizedPrompt;
    if (normalizedPrompt.isNotEmpty &&
        options.wantsWebSearch(normalizedPrompt)) {
      promptForCosmo = await _promptWithWebSearch(
        normalizedPrompt,
        token: token,
        ownerUid: ownerUid,
        cancellation: cancellation,
      );
      if (cancellation?.isCancelled == true) {
        throw const CosmoCancelledException();
      }
      _ensureSameOwner(ownerUid);
    }
    return (
      token: token,
      ownerUid: ownerUid,
      promptForCosmo: promptForCosmo,
      mode: mode
    );
  }

  /// The regular route: one POST, the whole reply at once. This is the
  /// attachment door and the stream's fallback, so its errors and timeouts
  /// are the ones the app has always shown.
  Future<CosmoReply> _postCosmoChat({
    required String token,
    required String ownerUid,
    required String promptForCosmo,
    required List<Map<String, String>> history,
    required List<CosmoAttachment> attachments,
    required CosmoMode mode,
    String? conversationId,
    String? clientMessageId,
    bool incognito = false,
    CosmoCancellation? cancellation,
  }) async {
    // Pinned like the rest: the client is built from the shared root bundle, so
    // no host name enters the source and the pin holds even though the worker
    // URL is a build-time secret. Cosmo carries the player's own questions and
    // files, which is the last traffic that should be readable through a proxy
    // CA on the phone. If the worker ever moves to a CA outside the bundle, the
    // remote switch in lib/security/security_flags.dart turns pinning off
    // without a new build. See docs/SECURITY.md.
    final client =
        createPinnedHttpClient(connectionTimeout: const Duration(seconds: 8));
    // Stop means stop: closing this client ends the request in flight.
    cancellation?.bind(() => client.close(force: true));
    try {
      final endpoint = _workerEndpoint('/api/ai/chat');
      final request =
          await client.postUrl(endpoint).timeout(const Duration(seconds: 10));
      await attachWorkerDeviceHeaders(request.headers);
      // The account can change while headers are read; a question is
      // only ever sent under the account that asked it.
      _ensureSameOwner(ownerUid);
      if (cancellation?.isCancelled == true) {
        throw const CosmoCancelledException();
      }
      request.headers
        ..set(HttpHeaders.authorizationHeader, 'Bearer $token')
        ..set(HttpHeaders.contentTypeHeader, 'application/json')
        ..set(HttpHeaders.acceptHeader, 'application/json');
      request.add(utf8.encode(jsonEncode(cosmoRequestBody(
        prompt: promptForCosmo,
        history: history,
        attachments: attachments,
        mode: mode,
        conversationId: conversationId,
        clientMessageId: clientMessageId,
        incognito: incognito,
      ))));
      // A file has to be read on the server before the answer starts (vision,
      // OCR, extraction), so the wait is longer than a text-only question.
      final response =
          await request.close().timeout(const Duration(seconds: 270));
      final raw =
          await _readBodyCapped(response).timeout(const Duration(seconds: 8));
      final decoded =
          raw.trim().isEmpty ? <String, dynamic>{} : jsonDecode(raw);
      final body = decoded is Map
          ? Map<String, dynamic>.from(decoded)
          : <String, dynamic>{};
      if (response.statusCode < 200 || response.statusCode >= 300) {
        // The server's sentence used to reach the bubble as sent, which put an
        // English "Sign in to create quizzes or chat with Cosmo" in front of a
        // signed-in member (Youssef, 22 Dec 12:17). Every refusal is mapped now.
        throw MobileSessionException(workerErrorMessage(
          status: response.statusCode,
          body: body,
          paidMessage: 'Cosmo متاح لأعضاء الباقات المدفوعة فقط.',
          failureMessage: 'Cosmo اتأخر أو الخدمة غير متاحة. حاول مرة أخرى.',
        ));
      }
      _ensureSameOwner(ownerUid);
      final text =
          body['text'] is String ? (body['text'] as String).trim() : '';
      final action = parseCosmoAction(body['cosmo_action']);
      // A card with no words (a generated image/file) is still the reply
      // the member already paid for; throwing here made them re-ask and
      // mint a second job.
      if (text.isEmpty && action == null) {
        throw const MobileSessionException(
            'Cosmo رجّع ردًا فارغًا. حاول مرة أخرى.');
      }
      return CosmoReply(text: text, action: action);
    } on MobileSessionException {
      if (cancellation?.isCancelled == true) {
        throw const CosmoCancelledException();
      }
      rethrow;
    } on TamperedBuildException {
      throw const MobileSessionException(tamperedBuildMessage);
    } on SocketException {
      if (cancellation?.isCancelled == true) {
        throw const CosmoCancelledException();
      }
      throw const MobileSessionException(
          'تعذر الاتصال بـCosmo. تحقق من الإنترنت وحاول مرة أخرى.');
    } on TimeoutException {
      if (cancellation?.isCancelled == true) {
        throw const CosmoCancelledException();
      }
      throw const MobileSessionException('Cosmo اتأخر في الرد. حاول مرة أخرى.');
    } on FormatException {
      if (cancellation?.isCancelled == true) {
        throw const CosmoCancelledException();
      }
      throw const MobileSessionException('وصل رد غير مكتمل من Cosmo.');
    } catch (_) {
      if (cancellation?.isCancelled == true) {
        throw const CosmoCancelledException();
      }
      throw const MobileSessionException(
          'تعذر تشغيل Cosmo الآن. حاول مرة أخرى.');
    } finally {
      client.close(force: true);
    }
  }

  /// The SSE route. The worker sends keepalive comments while the provider
  /// thinks, tool/action events as they happen, then the answer text in
  /// `choices[0].delta.content` pieces; the screen reveals those pieces
  /// word by word the way the web typewriter does. The clock that matters
  /// is time since the last byte (60s, the web's idle deadline), with a
  /// 10-minute ceiling a stream cannot outlive however steadily it dribbles.
  Future<CosmoReply> _streamCosmoChat({
    required String token,
    required String ownerUid,
    required String promptForCosmo,
    required List<Map<String, String>> history,
    required CosmoMode mode,
    String? conversationId,
    String? clientMessageId,
    bool incognito = false,
    CosmoCancellation? cancellation,
    required void Function(String fullTextSoFar) onPartial,
  }) async {
    final client =
        createPinnedHttpClient(connectionTimeout: const Duration(seconds: 8));
    cancellation?.bind(() => client.close(force: true));
    var fullText = '';
    CosmoAction? action;
    var sawStreamError = false;
    var deadlineFired = false;
    Timer? idleTimer;
    Timer? capTimer;
    StreamSubscription<String>? subscription;
    try {
      final endpoint = _workerEndpoint('/api/ai/chat/stream');
      final request =
          await client.postUrl(endpoint).timeout(const Duration(seconds: 10));
      await attachWorkerDeviceHeaders(request.headers);
      _ensureSameOwner(ownerUid);
      if (cancellation?.isCancelled == true) {
        throw const CosmoCancelledException();
      }
      request.headers
        ..set(HttpHeaders.authorizationHeader, 'Bearer $token')
        ..set(HttpHeaders.contentTypeHeader, 'application/json')
        ..set(HttpHeaders.acceptHeader, 'text/event-stream');
      request.add(utf8.encode(jsonEncode(cosmoRequestBody(
        prompt: promptForCosmo,
        history: history,
        mode: mode,
        conversationId: conversationId,
        clientMessageId: clientMessageId,
        incognito: incognito,
      ))));
      final response =
          await request.close().timeout(const Duration(seconds: 30));
      if (response.statusCode < 200 || response.statusCode >= 300) {
        var refusal = <String, dynamic>{};
        try {
          final raw = await _readBodyCapped(response)
              .timeout(const Duration(seconds: 8));
          final decoded = raw.trim().isEmpty ? null : jsonDecode(raw);
          if (decoded is Map) refusal = Map<String, dynamic>.from(decoded);
        } on FormatException {
          // A non-JSON refusal still maps by status below. Letting this
          // escape turned a quota/plan refusal into a fallback re-ask.
        }
        // The web falls back to the regular route on a server-side failure;
        // a client-side refusal (quota, plan, session) is said in Arabic.
        if (response.statusCode >= 500) throw const _CosmoStreamFallback();
        throw MobileSessionException(workerErrorMessage(
          status: response.statusCode,
          body: refusal,
          paidMessage: 'Cosmo متاح لأعضاء الباقات المدفوعة فقط.',
          failureMessage: 'Cosmo اتأخر أو الخدمة غير متاحة. حاول مرة أخرى.',
        ));
      }
      final parser = CosmoSseParser();
      final done = Completer<void>();
      var ownerChanged = false;
      void handleEvents(List<CosmoSseEvent> events) {
        // Checked per chunk, not just at the end: words for the old
        // account must not keep appearing in the new account's chat.
        if (_currentUid() != ownerUid) {
          ownerChanged = true;
          if (!done.isCompleted) done.complete();
          return;
        }
        for (final event in events) {
          if (event.error) sawStreamError = true;
          if (event.action != null) action = event.action;
          if (event.delta.isNotEmpty) {
            fullText += event.delta;
            // A reply is words, not an unbounded download: past this
            // the stream is cut and what arrived is the reply, rather
            // than growing until the phone kills the app.
            if (fullText.length > 200000) {
              fullText = _clip(fullText, 200000);
              onPartial(fullText);
              if (!done.isCompleted) done.complete();
              return;
            }
            onPartial(fullText);
          }
        }
      }

      void armIdleDeadline() {
        idleTimer?.cancel();
        idleTimer = Timer(const Duration(seconds: 60), () {
          deadlineFired = true;
          if (!done.isCompleted) done.complete();
        });
      }

      armIdleDeadline();
      capTimer = Timer(const Duration(minutes: 10), () {
        deadlineFired = true;
        if (!done.isCompleted) done.complete();
      });
      subscription = response.transform(utf8.decoder).listen(
        (chunk) {
          armIdleDeadline();
          try {
            handleEvents(parser.feed(chunk));
          } catch (error) {
            // A throwing onPartial (a screen going away mid-stream)
            // used to escape the listener and leave this future waiting
            // for the 60s idle deadline with an uncaught error.
            if (!done.isCompleted) done.completeError(error);
          }
        },
        onError: (Object error) {
          if (!done.isCompleted) done.completeError(error);
        },
        onDone: () {
          // Some proxies close without a final newline; the last piece is
          // still a piece.
          try {
            handleEvents(parser.finish());
          } catch (error) {
            if (!done.isCompleted) done.completeError(error);
            return;
          }
          if (!done.isCompleted) done.complete();
        },
        cancelOnError: true,
      );
      await done.future;
      if (ownerChanged) _ensureSameOwner(ownerUid);
      if (cancellation?.isCancelled == true) {
        throw const CosmoCancelledException();
      }
      if (fullText.trim().isEmpty && action != null) {
        return CosmoReply(text: '', action: action);
      }
      if (fullText.trim().isEmpty) {
        // Our own deadline ran out on a silent connection: re-asking the
        // same expensive question only doubles the wait, so the turn ends
        // here, as it does on the web. Any other empty stream (the worker's
        // `stream_failed`, a clean close with no words) earns the fallback.
        if (deadlineFired && !sawStreamError) {
          throw const MobileSessionException(
              'Cosmo اتأخر في الرد. حاول مرة أخرى.');
        }
        throw const _CosmoStreamFallback();
      }
      return CosmoReply(text: fullText.trim(), action: action);
    } on CosmoCancelledException {
      rethrow;
    } on _CosmoStreamFallback {
      rethrow;
    } on MobileSessionException {
      if (cancellation?.isCancelled == true) {
        throw const CosmoCancelledException();
      }
      rethrow;
    } on TamperedBuildException {
      throw const MobileSessionException(tamperedBuildMessage);
    } catch (_) {
      if (cancellation?.isCancelled == true) {
        throw const CosmoCancelledException();
      }
      _ensureSameOwner(ownerUid);
      // Words already on screen are the reply, even if the connection died
      // behind them; with no words yet, the regular route gets its chance.
      if (fullText.trim().isNotEmpty || action != null) {
        return CosmoReply(text: fullText.trim(), action: action);
      }
      throw const _CosmoStreamFallback();
    } finally {
      idleTimer?.cancel();
      capTimer?.cancel();
      await subscription?.cancel();
      client.close(force: true);
    }
  }

  /// One pinned POST to the worker with the Firebase token, the same door
  /// [ask] uses. The worker accepts the Firebase token (it falls back to the
  /// Edge bootstrap), so generation, explanation and search need no new
  /// backend. Errors come back as Arabic the member can act on: the worker's
  /// own Arabic refusal (daily cap, plan) is shown as sent, anything else is
  /// mapped by status and never leaks a provider message.
  Future<Map<String, dynamic>> _postJson(
    String path,
    Map<String, Object?> body, {
    required Duration timeout,
    required String paidMessage,
    required String failureMessage,
    CosmoCancellation? cancellation,
    String? ownerUid,
  }) async {
    AppIntegrityGuard.ensureGenuine();
    if (workerUrl.trim().isEmpty) {
      throw const MobileSessionException(
          'خدمة الذكاء الاصطناعي غير مضبوطة في نسخة التطبيق الحالية.');
    }
    final user = firebase.FirebaseAuth.instance.currentUser;
    if (user == null) {
      throw const MobileSessionException(
          'سجّل الدخول أولًا لاستخدام الذكاء الاصطناعي.');
    }
    // A caller running several requests as one job (question batches)
    // pins the owner once; later batches must not drift onto an account
    // that signed in halfway through.
    final owner = ownerUid ?? user.uid;
    _ensureSameOwner(owner);
    final token = await _freshToken(user);
    _ensureSameOwner(owner);
    return _postJsonWithToken(
      path,
      body,
      token: token,
      ownerUid: owner,
      timeout: timeout,
      paidMessage: paidMessage,
      failureMessage: failureMessage,
      cancellation: cancellation,
    );
  }

  Future<Map<String, dynamic>> _postJsonWithToken(
    String path,
    Map<String, Object?> body, {
    required String token,
    required String ownerUid,
    required Duration timeout,
    required String paidMessage,
    required String failureMessage,
    CosmoCancellation? cancellation,
  }) async {
    final client =
        createPinnedHttpClient(connectionTimeout: const Duration(seconds: 8));
    cancellation?.bind(() => client.close(force: true));
    try {
      final endpoint = _workerEndpoint(path);
      final request =
          await client.postUrl(endpoint).timeout(const Duration(seconds: 10));
      await attachWorkerDeviceHeaders(request.headers);
      _ensureSameOwner(ownerUid);
      if (cancellation?.isCancelled == true) {
        throw const CosmoCancelledException();
      }
      request.headers
        ..set(HttpHeaders.authorizationHeader, 'Bearer $token')
        ..set(HttpHeaders.contentTypeHeader, 'application/json')
        ..set(HttpHeaders.acceptHeader, 'application/json');
      request.add(utf8.encode(jsonEncode(body)));
      final response = await request.close().timeout(timeout);
      final raw =
          await _readBodyCapped(response).timeout(const Duration(seconds: 15));
      final decoded = raw.trim().isEmpty ? null : jsonDecode(raw);
      final map = decoded is Map
          ? Map<String, dynamic>.from(decoded)
          : <String, dynamic>{};
      if (response.statusCode < 200 || response.statusCode >= 300) {
        throw MobileSessionException(workerErrorMessage(
          status: response.statusCode,
          body: map,
          paidMessage: paidMessage,
          failureMessage: failureMessage,
        ));
      }
      _ensureSameOwner(ownerUid);
      return map;
    } on MobileSessionException {
      if (cancellation?.isCancelled == true) {
        throw const CosmoCancelledException();
      }
      rethrow;
    } on TamperedBuildException {
      throw const MobileSessionException(tamperedBuildMessage);
    } on SocketException {
      if (cancellation?.isCancelled == true) {
        throw const CosmoCancelledException();
      }
      throw const MobileSessionException(
          'تعذر الاتصال بخادم الذكاء الاصطناعي. تحقق من الإنترنت وحاول مرة أخرى.');
    } on TimeoutException {
      if (cancellation?.isCancelled == true) {
        throw const CosmoCancelledException();
      }
      throw MobileSessionException(failureMessage);
    } on FormatException {
      if (cancellation?.isCancelled == true) {
        throw const CosmoCancelledException();
      }
      throw const MobileSessionException(
          'وصل رد غير مكتمل من الخادم. حاول مرة أخرى.');
    } catch (_) {
      if (cancellation?.isCancelled == true) {
        throw const CosmoCancelledException();
      }
      throw MobileSessionException(failureMessage);
    } finally {
      client.close(force: true);
    }
  }

  /// The web composer's search step: `/api/ai/search`, then the results
  /// folded into the prompt with the same Arabic framing. A failed search
  /// never fails the message; the prompt says the tool was unavailable.
  Future<String> _promptWithWebSearch(
    String prompt, {
    required String token,
    required String ownerUid,
    CosmoCancellation? cancellation,
  }) async {
    try {
      final query = _clip(prompt, 500);
      final body = await _postJsonWithToken(
        '/api/ai/search',
        {'query': query},
        token: token,
        ownerUid: ownerUid,
        timeout: const Duration(seconds: 30),
        paidMessage: 'البحث على الويب متاح لأعضاء الباقات المدفوعة فقط.',
        failureMessage: 'تعذر البحث على الويب الآن.',
        cancellation: cancellation,
      );
      final lines = cosmoSearchSourceLines(body['results']);
      final sourceContext = lines.join('\n\n');
      return '$prompt\n\nاستخدم نتائج البحث الحديثة التالية فقط عند الحاجة. اذكر المصادر بروابطها، وميّز بوضوح بين ما وجدته في المصادر وما هو استنتاج.\n\n${sourceContext.isEmpty ? 'لم تُرجع أداة البحث نتائج.' : sourceContext}';
    } on CosmoCancelledException {
      rethrow;
    } on MobileSessionException {
      // An account change is not a failed search: swallowing it here
      // would send the old account's question on under a prompt that
      // merely says search was unavailable.
      if (_currentUid() != ownerUid) rethrow;
      return '$prompt\n\nملاحظة: طُلب بحث مباشر، لكن أداة البحث غير متاحة حالياً.';
    } catch (_) {
      return '$prompt\n\nملاحظة: طُلب بحث مباشر، لكن أداة البحث غير متاحة حالياً.';
    }
  }

  /// Topic generation, the web creator's «بالذكاء الاصطناعي» mode: batches of
  /// ten through `POST /api/ai/generate`, serially, with the questions
  /// already made sent back as `alreadyGeneratedQuestions` so batches do not
  /// repeat each other. A later batch failing keeps the questions already
  /// made and says so in the result instead of throwing them away.
  @override
  Future<GeneratedQuizResult> generateFromTopic({
    required String topic,
    required int count,
    String difficulty = '',
    String language = '',
    Set<String> types = const {'mcq', 'tf', 'essay'},
    void Function(int done, int total)? onProgress,
  }) {
    return _generateBatches(
      prompt: topicGenerationPrompt(
        topic: topic,
        difficulty: difficulty,
        language: language,
        types: types,
      ),
      count: count,
      onProgress: onProgress,
    );
  }

  /// Paste-text mode, the web creator's second tab: the pasted source text
  /// goes to the same generate route with the same framing the web uses, so
  /// the questions come from the text and keep its language.
  @override
  Future<GeneratedQuizResult> generateFromPastedText({
    required String text,
    required int count,
    Set<String> types = const {'mcq', 'tf', 'essay'},
    void Function(int done, int total)? onProgress,
  }) {
    return _generateBatches(
      prompt: pastedTextGenerationPrompt(text: text, types: types),
      count: count,
      onProgress: onProgress,
    );
  }

  Future<GeneratedQuizResult> _generateBatches({
    required String prompt,
    required int count,
    void Function(int done, int total)? onProgress,
  }) async {
    final total = count.clamp(1, 500);
    const batchSize = 10;
    final questions = <GeneratedQuestionData>[];
    final seen = <String>{};
    var title = '';
    var description = '';
    Object? lastError;
    // One job, one account: pinned here so a sign-in halfway through
    // cannot split the batches (and their quota) across two members.
    final ownerUid = _currentUid();
    var done = 0;
    while (done < total) {
      final amount = (total - done) < batchSize ? total - done : batchSize;
      onProgress?.call(done, total);
      try {
        final body = await _postJson(
          '/api/ai/generate',
          generateRequestBody(
            topic: prompt,
            amount: amount,
            alreadyGeneratedQuestions:
                questions.map((q) => q.text).toList(growable: false),
          ),
          timeout: const Duration(seconds: 150),
          paidMessage:
              'التوليد بالذكاء الاصطناعي متاح لأعضاء الباقات المدفوعة فقط.',
          failureMessage: 'تعذر توليد الأسئلة الآن. حاول مرة أخرى بعد لحظات.',
          ownerUid: ownerUid,
        );
        final batch = GeneratedQuizResult.fromWorkerJson(body);
        if (title.isEmpty) title = batch.title;
        if (description.isEmpty) description = batch.description;
        var added = 0;
        for (final question in batch.questions) {
          if (questions.length >= total) break;
          final key = question.text.trim().toLowerCase();
          if (key.isEmpty || !seen.add(key)) continue;
          questions.add(question);
          added++;
        }
        if (added == 0) {
          // A batch with nothing new (empty, or only repeats) means the
          // source is exhausted; asking the remaining batches anyway
          // only spends the member's daily generation quota on repeats.
          break;
        }
      } catch (error) {
        lastError = error;
        break;
      }
      done += amount;
      onProgress?.call(done > total ? total : done, total);
    }
    if (questions.isEmpty) {
      throw lastError is MobileSessionException
          ? lastError
          : const MobileSessionException(
              'الذكاء الاصطناعي مرجّعش أسئلة صالحة. جرّب موضوعًا أوضح أو عددًا أقل.');
    }
    return GeneratedQuizResult(
      title: title,
      description: description,
      questions: questions,
      requestedCount: total,
      partial: questions.length < total,
    );
  }

  /// One question explained, the web review's button: `POST /api/ai/explain`
  /// with the same shape. Paid-gated on the worker; the refusal is said as a
  /// membership message, not as a failure. Callers must only ask after the
  /// attempt is stored — the correct answer travels in the request.
  Future<String> explainQuestion({
    required String questionText,
    required List<String> options,
    required String correctAnswer,
  }) async {
    final body = await _postJson(
      '/api/ai/explain',
      explainRequestBody(
        questionText: questionText,
        options: options,
        correctAnswer: correctAnswer,
      ),
      timeout: const Duration(seconds: 90),
      paidMessage:
          'شرح الأسئلة بالذكاء الاصطناعي متاح لأعضاء الباقات المدفوعة فقط.',
      failureMessage: 'تعذر جلب الشرح الآن. حاول مرة أخرى.',
    );
    final explanation = body['explanation'] is String
        ? (body['explanation'] as String).trim()
        : '';
    if (explanation.isEmpty) {
      throw const MobileSessionException('الشرح رجع فاضي. حاول مرة أخرى.');
    }
    return explanation;
  }

  /// A better title for the quiz being written, the web creator's
  /// `POST /api/ai/quiz-title {title, summaries}`. The server decides
  /// whether a call is needed and never writes anything; a skipped or
  /// empty answer comes back as the title already typed.
  Future<String> suggestQuizTitle({
    required String title,
    required List<String> summaries,
  }) async {
    final body = await _postJson(
      '/api/ai/quiz-title',
      quizTitleRequestBody(title: title, summaries: summaries),
      timeout: const Duration(seconds: 30),
      paidMessage:
          'اقتراح العنوان بالذكاء الاصطناعي متاح لأعضاء الباقات المدفوعة فقط.',
      failureMessage:
          'تعذر اقتراح عنوان دلوقتي. عنوانك زي ما هو، حاول مرة أخرى.',
    );
    final rawSuggested =
        body['title'] is String ? (body['title'] as String).trim() : '';
    final suggested = _clip(rawSuggested, 200);
    return suggested.isEmpty ? title.trim() : suggested;
  }

  /// Files a freshly published quiz under a subject, the web's
  /// fire-and-forget `POST /api/ai/classify-quiz {quizId}`. Best effort by
  /// design: the worker's sweep classifies anything this misses, so a
  /// failure is swallowed and never shown to the creator.
  Future<void> requestQuizClassification(String quizId) async {
    if (quizId.trim().isEmpty) return;
    try {
      await _postJson(
        '/api/ai/classify-quiz',
        {'quizId': quizId.trim()},
        timeout: const Duration(seconds: 30),
        paidMessage: '',
        failureMessage: '',
      );
    } catch (_) {
      // The sweep is the guarantee.
    }
  }

  /// The session token the image card polls with, kept on this instance so
  /// a card asking every five seconds does not force a fresh Firebase
  /// token each time the way the one-shot calls above do. A refused poll
  /// drops it, so the next ask mints a new one.
  String? _imageJobToken;
  String? _imageJobTokenOwner;

  /// One ask after a generated image: `POST /api/ai/image/job` with the
  /// job the worker started for the turn, the web card's own contract.
  /// The card owns the cadence (first ask after a breath, then every five
  /// seconds, forty tries); this only carries one question and reads the
  /// answer. A transport or HTTP failure throws, and the card keeps
  /// asking until its tries run out, exactly as the web card does.
  Future<CosmoImageJobResult> pollCosmoImageJob(CosmoImageAction image) async {
    if (image.jobId.trim().isEmpty ||
        image.keyIndex < 0 ||
        image.keyIndex > 999) {
      throw const MobileSessionException('تعذر متابعة توليد الصورة دلوقتي.');
    }
    AppIntegrityGuard.ensureGenuine();
    if (workerUrl.trim().isEmpty) {
      throw const MobileSessionException(
          'خدمة الذكاء الاصطناعي غير مضبوطة في نسخة التطبيق الحالية.');
    }
    // The cached token belongs to one account. It used to be reused
    // with no signed-in check at all, so after a sign-out or account
    // switch the card kept polling (and could fetch the picture) under
    // the previous member's session.
    final user = firebase.FirebaseAuth.instance.currentUser;
    if (user == null) {
      _imageJobToken = null;
      _imageJobTokenOwner = null;
      throw const MobileSessionException(
          'سجّل الدخول أولًا لاستخدام الذكاء الاصطناعي.');
    }
    final ownerUid = user.uid;
    var token = _imageJobTokenOwner == ownerUid ? _imageJobToken : null;
    if (token == null) {
      token = await _freshToken(user);
      _ensureSameOwner(ownerUid);
      _imageJobToken = token;
      _imageJobTokenOwner = ownerUid;
    }
    try {
      final body = await _postJsonWithToken(
        '/api/ai/image/job',
        {'jobId': image.jobId, 'keyIndex': image.keyIndex},
        token: token,
        ownerUid: ownerUid,
        timeout: const Duration(seconds: 20),
        paidMessage: 'توليد الصور متاح لأعضاء الباقات المدفوعة فقط.',
        failureMessage: 'تعذر متابعة توليد الصورة دلوقتي.',
      );
      return CosmoImageJobResult.fromJson(body);
    } on MobileSessionException {
      if (_imageJobToken == token) {
        _imageJobToken = null;
        _imageJobTokenOwner = null;
      }
      rethrow;
    }
  }

  /// Reads one Cosmo answer aloud through the worker's lesson-tts route
  /// (Munsit WAV, the same voice the whiteboard teacher uses). The route
  /// is Gold/Diamond-gated on the worker; a refusal comes back as the
  /// membership message, never as silence. Text is capped at the route's
  /// own 1200 characters — longer answers are read up to that point and
  /// the screen says so.
  Future<List<int>> readAloud(String text) async {
    final spoken = cosmoSpokenText(text);
    if (spoken.length < 2) {
      throw const MobileSessionException('مفيش نص يتقرأ في الرد ده.');
    }
    return _postBytes(
      '/api/ai/lesson-tts',
      {'text': spoken, 'voice': 'boy', 'speed': 1, 'provider': 'munsit'},
      timeout: const Duration(seconds: 60),
      paidMessage: 'القراءة الصوتية متاحة لأعضاء الباقات الذهبية والماسية فقط.',
      failureMessage: 'تعذر تشغيل القراءة الصوتية دلوقتي. حاول مرة أخرى.',
    );
  }

  /// Transcribes one picked/recorded audio file through the worker's
  /// lesson-stt route (Whisper, Arabic). Same Gold/Diamond gate as TTS;
  /// the file is capped at the route's 8 MB before it leaves the phone.
  Future<String> transcribeAudio({
    required List<int> bytes,
    required String fileName,
    required String mimeType,
  }) async {
    if (bytes.length < 200) {
      throw const MobileSessionException(
          'الملف الصوتي قصير زيادة. سجّل أو اختر ملفًا أطول.');
    }
    if (bytes.length > 8 * 1000 * 1000) {
      throw const MobileSessionException(
          'الملف الصوتي أكبر من 8 ميجابايت. اختر ملفًا أصغر أو قصّه.');
    }
    final body = await _postMultipartAudio(
      '/api/ai/lesson-stt',
      bytes: bytes,
      fileName: fileName,
      mimeType: mimeType,
      timeout: const Duration(seconds: 150),
      paidMessage: 'التفريغ الصوتي متاح لأعضاء الباقات الذهبية والماسية فقط.',
      failureMessage: 'تعذر تفريغ الصوت دلوقتي. حاول مرة أخرى.',
    );
    final text = body['text'] is String ? (body['text'] as String).trim() : '';
    if (text.isEmpty) {
      throw const MobileSessionException(
          'مسمعناش كلام واضح في الملف ده. جرّب تسجيلًا أوضح.');
    }
    return text;
  }

  /// Voice → quiz: the transcript goes to the worker's
  /// generate-from-transcription route in its page-marker shape (one
  /// «صفحة» for one recording), and the questions land in the creator's
  /// editable list like every other AI door. The count is a request the
  /// route honours through the custom instruction; what comes back is
  /// what the source supports, and a short return is said, not padded.
  Future<GeneratedQuizResult> generateFromTranscription({
    required String transcription,
    required int count,
    Set<String> types = const {'mcq', 'tf', 'essay'},
  }) async {
    final text = transcription.trim();
    if (text.length < 40) {
      throw const MobileSessionException(
          'النص المفرّغ قصير زيادة عشان تطلع منه أسئلة. سجّل شرحًا أطول.');
    }
    final body = await _postJson(
      '/api/ai/generate-from-transcription',
      transcriptionRequestBody(
        transcription: text,
        count: count,
        types: types,
      ),
      timeout: const Duration(seconds: 180),
      paidMessage: 'توليد الأسئلة من الصوت متاح لأعضاء الباقات المدفوعة فقط.',
      failureMessage: 'تعذر توليد الأسئلة من التسجيل دلوقتي. حاول مرة أخرى.',
    );
    final result = GeneratedQuizResult.fromWorkerJson(body);
    if (result.questions.isEmpty) {
      throw const MobileSessionException(
          'الذكاء الاصطناعي مرجّعش أسئلة صالحة من التسجيل ده. جرّب تسجيلًا أوضح.');
    }
    return GeneratedQuizResult(
      title: result.title,
      description: result.description,
      questions: result.questions,
      requestedCount: count.clamp(1, 100),
      partial: result.questions.length < count.clamp(1, 100),
    );
  }

  /// One pinned POST that answers with bytes (the TTS clip), errors mapped
  /// the same way [_postJson] maps them.
  Future<List<int>> _postBytes(
    String path,
    Map<String, Object?> body, {
    required Duration timeout,
    required String paidMessage,
    required String failureMessage,
  }) async {
    AppIntegrityGuard.ensureGenuine();
    if (workerUrl.trim().isEmpty) {
      throw const MobileSessionException(
          'خدمة الذكاء الاصطناعي غير مضبوطة في نسخة التطبيق الحالية.');
    }
    final user = firebase.FirebaseAuth.instance.currentUser;
    if (user == null) {
      throw const MobileSessionException(
          'سجّل الدخول أولًا لاستخدام الذكاء الاصطناعي.');
    }
    final ownerUid = user.uid;
    final token = await _freshToken(user);
    _ensureSameOwner(ownerUid);
    final client =
        createPinnedHttpClient(connectionTimeout: const Duration(seconds: 8));
    try {
      final endpoint = _workerEndpoint(path);
      final request =
          await client.postUrl(endpoint).timeout(const Duration(seconds: 10));
      await attachWorkerDeviceHeaders(request.headers);
      _ensureSameOwner(ownerUid);
      request.headers
        ..set(HttpHeaders.authorizationHeader, 'Bearer $token')
        ..set(HttpHeaders.contentTypeHeader, 'application/json');
      request.add(utf8.encode(jsonEncode(body)));
      final response = await request.close().timeout(timeout);
      // Capped as it lands: a spoken answer is a short WAV, and an
      // unbounded fold trusted the server to stop sending.
      final bytes = await () async {
        final collected = <int>[];
        await for (final chunk in response) {
          collected.addAll(chunk);
          if (collected.length > 16 * 1024 * 1024) {
            throw MobileSessionException(failureMessage);
          }
        }
        return collected;
      }()
          .timeout(const Duration(seconds: 20));
      if (response.statusCode < 200 || response.statusCode >= 300) {
        Map<String, dynamic> errorBody = const {};
        try {
          final decoded = jsonDecode(utf8.decode(bytes));
          if (decoded is Map) errorBody = Map<String, dynamic>.from(decoded);
        } catch (_) {
          // A non-JSON refusal still maps by status below.
        }
        throw MobileSessionException(workerErrorMessage(
          status: response.statusCode,
          body: errorBody,
          paidMessage: paidMessage,
          failureMessage: failureMessage,
        ));
      }
      if (bytes.isEmpty) throw MobileSessionException(failureMessage);
      final contentType =
          response.headers.contentType?.mimeType.toLowerCase() ?? '';
      if (contentType.contains('json') ||
          contentType.contains('html') ||
          contentType.startsWith('text/')) {
        // A refusal dressed as a 200: handing it to the player as audio
        // failed cryptically instead of saying the real reason.
        Map<String, dynamic> errorBody = const {};
        try {
          final decoded = jsonDecode(utf8.decode(bytes));
          if (decoded is Map) errorBody = Map<String, dynamic>.from(decoded);
        } catch (_) {}
        throw MobileSessionException(workerErrorMessage(
          status: response.statusCode,
          body: errorBody,
          paidMessage: paidMessage,
          failureMessage: failureMessage,
        ));
      }
      _ensureSameOwner(ownerUid);
      return bytes;
    } on MobileSessionException {
      rethrow;
    } on TamperedBuildException {
      throw const MobileSessionException(tamperedBuildMessage);
    } on SocketException {
      throw const MobileSessionException(
          'تعذر الاتصال بخادم الذكاء الاصطناعي. تحقق من الإنترنت وحاول مرة أخرى.');
    } on TimeoutException {
      throw MobileSessionException(failureMessage);
    } catch (_) {
      throw MobileSessionException(failureMessage);
    } finally {
      client.close(force: true);
    }
  }

  /// One pinned multipart POST carrying the audio file in the `audio`
  /// field, the shape the worker's parseAudioUpload reads.
  Future<Map<String, dynamic>> _postMultipartAudio(
    String path, {
    required List<int> bytes,
    required String fileName,
    required String mimeType,
    required Duration timeout,
    required String paidMessage,
    required String failureMessage,
  }) async {
    AppIntegrityGuard.ensureGenuine();
    if (workerUrl.trim().isEmpty) {
      throw const MobileSessionException(
          'خدمة الذكاء الاصطناعي غير مضبوطة في نسخة التطبيق الحالية.');
    }
    final user = firebase.FirebaseAuth.instance.currentUser;
    if (user == null) {
      throw const MobileSessionException(
          'سجّل الدخول أولًا لاستخدام الذكاء الاصطناعي.');
    }
    final ownerUid = user.uid;
    final token = await _freshToken(user);
    _ensureSameOwner(ownerUid);
    final boundary =
        'quizspace-${DateTime.now().microsecondsSinceEpoch.toRadixString(36)}';
    final safeName = fileName
        .split(RegExp(r'[/\\]'))
        .last
        .replaceAll(RegExp(r'["\r\n\x00-\x1F\x7F]'), '_')
        .trim();
    // The mime type is written into a multipart header line as sent, so
    // a value carrying CRLF could forge extra parts; only a plain
    // audio type is ever written, anything else degrades safely.
    final safeMime =
        RegExp(r'^audio/[a-z0-9][a-z0-9.+-]*$').hasMatch(mimeType.trim())
            ? mimeType.trim()
            : 'application/octet-stream';
    final head = utf8.encode(
      '--$boundary\r\n'
      'Content-Disposition: form-data; name="audio"; '
      'filename="${safeName.isEmpty ? 'audio' : safeName}"\r\n'
      'Content-Type: $safeMime\r\n\r\n',
    );
    final tail = utf8.encode('\r\n--$boundary--\r\n');
    final client =
        createPinnedHttpClient(connectionTimeout: const Duration(seconds: 8));
    try {
      final endpoint = _workerEndpoint(path);
      final request =
          await client.postUrl(endpoint).timeout(const Duration(seconds: 10));
      await attachWorkerDeviceHeaders(request.headers);
      _ensureSameOwner(ownerUid);
      request.headers
        ..set(HttpHeaders.authorizationHeader, 'Bearer $token')
        ..set(HttpHeaders.contentTypeHeader,
            'multipart/form-data; boundary=$boundary')
        ..set(HttpHeaders.acceptHeader, 'application/json');
      request.contentLength = head.length + bytes.length + tail.length;
      request.add(head);
      request.add(bytes);
      request.add(tail);
      final response = await request.close().timeout(timeout);
      final raw =
          await _readBodyCapped(response).timeout(const Duration(seconds: 15));
      final decoded = raw.trim().isEmpty ? null : jsonDecode(raw);
      final map = decoded is Map
          ? Map<String, dynamic>.from(decoded)
          : <String, dynamic>{};
      if (response.statusCode < 200 || response.statusCode >= 300) {
        throw MobileSessionException(workerErrorMessage(
          status: response.statusCode,
          body: map,
          paidMessage: paidMessage,
          failureMessage: failureMessage,
        ));
      }
      _ensureSameOwner(ownerUid);
      return map;
    } on MobileSessionException {
      rethrow;
    } on TamperedBuildException {
      throw const MobileSessionException(tamperedBuildMessage);
    } on SocketException {
      throw const MobileSessionException(
          'تعذر الاتصال بخادم الذكاء الاصطناعي. تحقق من الإنترنت وحاول مرة أخرى.');
    } on TimeoutException {
      throw MobileSessionException(failureMessage);
    } on FormatException {
      throw const MobileSessionException(
          'وصل رد غير مكتمل من الخادم. حاول مرة أخرى.');
    } catch (_) {
      throw MobileSessionException(failureMessage);
    } finally {
      client.close(force: true);
    }
  }
}

/// What Cosmo hands back besides words: a generated file (with its chart
/// when the file is a chart), a quiz-studio request the worker detected,
/// or a navigation/quiz/whiteboard door. Parsed from the worker's
/// `cosmo_action` with the web's own shape checks (readCosmoFile in
/// AIChat.tsx): a file action without text, link or chart is dropped,
/// never drawn as a dead download button.
sealed class CosmoAction {
  const CosmoAction();
}

class CosmoFileAction extends CosmoAction {
  const CosmoFileAction({
    required this.format,
    required this.title,
    this.content = '',
    this.linkUrl,
    this.linkPath,
    this.linkExpiresAt,
    this.chart,
  });

  /// txt | md | pdf | csv | docx | xlsx
  final String format;
  final String title;
  final String content;
  final String? linkUrl;

  /// The stored object's path on the server. The site needs it to accept a
  /// link, so it travels with the card even though the phone only opens the url.
  final String? linkPath;
  final DateTime? linkExpiresAt;
  final CosmoChartSpec? chart;

  /// The card as the server keeps it, in the same shape the site already writes
  /// into `metadata.cosmoFile`: enough to draw the card again, and to redraw the
  /// file from its own text when the link has expired.
  ///
  /// The bytes are never stored. A PDF is drawn on the phone from `content`, so
  /// an old card regenerates the same document instead of restoring the exact
  /// file, and a document too large to keep says so with `contentOmitted`.
  Map<String, dynamic> toJson() {
    const contentLimit = 40000;
    final hasText = content.trim().isNotEmpty && content.length <= contentLimit;
    return {
      'type': 'file',
      'format': format,
      'title': title,
      if (hasText) 'content': content,
      if (content.trim().isNotEmpty && content.length > contentLimit)
        'contentOmitted': true,
      if (linkUrl != null && linkExpiresAt != null)
        'link': {
          'url': linkUrl,
          'expiresAt': linkExpiresAt!.toUtc().toIso8601String(),
          if (linkPath != null && linkPath!.isNotEmpty) 'path': linkPath,
        },
      if (chart != null) 'chart': chart!.toJson(),
    };
  }

  bool get linkLive =>
      _safeHttpsUrl(linkUrl) != null &&
      (linkExpiresAt == null || linkExpiresAt!.isAfter(DateTime.now()));

  /// Text the phone can save itself when there is no live server link:
  /// the file's own content, or the chart as a readable table.
  String get savableText {
    if (content.trim().isNotEmpty) return content;
    final spec = chart;
    if (spec == null) return '';
    final buffer = StringBuffer(title);
    if (spec.unit.isNotEmpty) buffer.writeln('\nالوحدة: ${spec.unit}');
    for (var i = 0; i < spec.labels.length; i++) {
      final values = [
        for (final series in spec.series)
          if (i < series.values.length) '${series.name}: ${series.values[i]}',
      ];
      buffer.writeln('${spec.labels[i]} — ${values.join('، ')}');
    }
    return buffer.toString().trim();
  }

  String get fileName {
    var base = title
        .replaceAll(RegExp(r'[\\/:*?"<>|\x00-\x1F\x7F]'), ' ')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim()
        .replaceAll(RegExp(r'\.+\s*$'), '');
    if (base.length > 80) base = _clip(base, 80).trim();
    final stem = base.isEmpty ? 'cosmo-file' : base;
    // The format comes from the server and lands in a filename: only a
    // plain extension may ride there, never a path segment.
    final ext = format.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]'), '');
    return '$stem.${ext.isEmpty ? 'txt' : ext}';
  }
}

class CosmoQuizAction extends CosmoAction {
  const CosmoQuizAction({
    required this.topic,
    required this.amount,
    required this.difficulty,
    required this.mode,
    this.jobId = '',
  });

  final String topic;

  /// The job the worker already created for this turn. When it is set the
  /// quiz exists on the server, not in this phone: the screen follows that
  /// job instead of starting one of its own, so closing the app or moving to
  /// the web still gets the quiz.
  final String jobId;

  /// 0 is the web's «تلقائي» sentinel.
  final int amount;
  final String difficulty;

  /// generate | extract
  final String mode;
}

class CosmoNavigateAction extends CosmoAction {
  const CosmoNavigateAction({required this.kind, required this.value});

  /// navigate | quiz | whiteboard
  final String kind;
  final String value;
}

/// A picture Cosmo is generating for this turn. The worker starts the job
/// and hands over its id; the card polls `POST /api/ai/image/job` until
/// the square fills, the way the web's CosmoImageCard does. A link or url
/// rides along only when the finished picture is already known — a card
/// restored from the conversation with a live link draws at once, and one
/// whose link died polls the job again for a fresh one.
class CosmoImageAction extends CosmoAction {
  const CosmoImageAction({
    required this.jobId,
    required this.keyIndex,
    this.prompt = '',
    this.caption = '',
    this.linkUrl,
    this.linkPath,
    this.linkExpiresAt,
    this.url,
  });

  final String jobId;

  /// Which provider key the job runs under; the poll has to name it back.
  final int keyIndex;
  final String prompt;
  final String caption;
  final String? linkUrl;
  final String? linkPath;
  final DateTime? linkExpiresAt;

  /// A direct address for the finished picture, when the worker sent one
  /// instead of a stored link.
  final String? url;

  bool get linkLive =>
      _safeHttpsUrl(linkUrl) != null &&
      (linkExpiresAt == null || linkExpiresAt!.isAfter(DateTime.now()));

  /// The finished picture's address when it is already known and still
  /// good; null while the job still has to be asked.
  String? get readyUrl => linkLive ? linkUrl : _safeHttpsUrl(url);

  /// The card as the server keeps it, in the shape the site writes into
  /// `metadata.cosmoImage`. The site's reader keeps only jobId, keyIndex,
  /// prompt and caption and re-polls; the link travels too so this phone
  /// can redraw a finished picture without asking again.
  Map<String, dynamic> toJson() => {
        'type': 'image',
        'jobId': jobId,
        'keyIndex': keyIndex,
        'prompt': prompt,
        'caption': caption,
        if (linkUrl != null && linkExpiresAt != null)
          'link': {
            'url': linkUrl,
            'expiresAt': linkExpiresAt!.toUtc().toIso8601String(),
            if (linkPath != null && linkPath!.isNotEmpty) 'path': linkPath,
          },
        if (_safeHttpsUrl(url) != null) 'url': url,
      };
}

/// Where a generated-image job stands, read from one poll's answer:
/// `{status, url, link:{url,path,expiresAt}, error}`. Anything the worker
/// does not name as finished, failed or blocked is still being made.
enum CosmoImageJobStatus { processing, succeeded, failed, blocked }

class CosmoImageJobResult {
  const CosmoImageJobResult({
    required this.status,
    this.url,
    this.linkUrl,
    this.linkPath,
    this.linkExpiresAt,
    this.error = '',
  });

  final CosmoImageJobStatus status;
  final String? url;
  final String? linkUrl;
  final String? linkPath;
  final DateTime? linkExpiresAt;
  final String error;

  /// The finished picture's address, the stored original when there is one.
  String? get imageUrl => linkUrl ?? url;

  static CosmoImageJobResult fromJson(Map<String, dynamic> body,
      {DateTime? now}) {
    String? linkUrl;
    String? linkPath;
    DateTime? linkExpiresAt;
    final link = body['link'];
    if (link is Map) {
      final candidate = _safeHttpsUrl(link['url']);
      if (candidate != null) {
        linkUrl = candidate;
        final path = _scalarText(link['path']).trim();
        if (path.isNotEmpty) linkPath = _clip(path, 500);
        linkExpiresAt = DateTime.tryParse(_scalarText(link['expiresAt']));
      }
    }
    final url = _safeHttpsUrl(body['url']);
    // An expired stored link draws a broken square; with no direct
    // address beside it the job is asked again for a fresh link.
    final linkUsable = linkUrl != null &&
        (linkExpiresAt == null ||
            linkExpiresAt.isAfter(now ?? DateTime.now()));
    final named = _scalarText(body['status']).trim().toLowerCase();
    final status = switch (named) {
      // A success with no address is not a success the card can draw; the
      // web card keeps asking in that case, and so does this one.
      'succeeded' || 'success' || 'completed' || 'done'
          when linkUsable || url != null =>
        CosmoImageJobStatus.succeeded,
      'failed' || 'error' || 'cancelled' || 'canceled' =>
        CosmoImageJobStatus.failed,
      'blocked' || 'rejected' => CosmoImageJobStatus.blocked,
      _ => CosmoImageJobStatus.processing,
    };
    return CosmoImageJobResult(
      status: status,
      url: url,
      linkUrl: linkUsable ? linkUrl : null,
      linkPath: linkPath,
      linkExpiresAt: linkExpiresAt,
      // A server error string is never shown with a URL or token in it.
      error: body['error'] is String &&
              !workerMessageLeaksSecret(body['error'] as String)
          ? _clip((body['error'] as String).trim(), 300)
          : '',
    );
  }
}

/// One question on a designed page, words exactly as Cosmo wrote them.
class CosmoQuestionPageQuestion {
  const CosmoQuestionPageQuestion({
    required this.text,
    this.options = const [],
    this.answer,
  });

  final String text;
  final List<String> options;
  final String? answer;

  Map<String, dynamic> toJson() => {
        'text': text,
        if (options.isNotEmpty) 'options': options,
        if (answer != null && answer!.isNotEmpty) 'answer': answer,
      };
}

/// Questions Cosmo designed as pages: drawn as page cards in the chat and
/// saved as one styled PDF through the same door as a generated file.
/// Answers ride in the spec either way; they are only shown — in the chat
/// and in the PDF — when [includeAnswers] says the member asked for them.
class CosmoQuestionPagesAction extends CosmoAction {
  const CosmoQuestionPagesAction({
    required this.title,
    required this.questions,
    this.includeAnswers = false,
  });

  final String title;
  final List<CosmoQuestionPageQuestion> questions;
  final bool includeAnswers;

  /// The card as the server keeps it, in the shape the site writes into
  /// `metadata.cosmoQuestionPages`.
  Map<String, dynamic> toJson() => {
        'type': 'question_pages',
        'title': title,
        'questions': [for (final question in questions) question.toJson()],
        'includeAnswers': includeAnswers,
      };

  /// The pages as the styled-PDF door reads them: the questions numbered
  /// with their options under each, and the answers gathered at the end —
  /// the web's last page — only when they were asked for.
  String toMarkdown() {
    const letters = ['أ', 'ب', 'ج', 'د', 'هـ', 'و'];
    String oneLine(String text) => text.replaceAll(RegExp(r'\s+'), ' ').trim();
    final buffer = StringBuffer('# ${oneLine(title)}\n\n## الأسئلة\n');
    for (var i = 0; i < questions.length; i++) {
      final question = questions[i];
      buffer.writeln('${i + 1}. ${oneLine(question.text)}');
      for (var o = 0; o < question.options.length; o++) {
        final letter = o < letters.length ? '${letters[o]}) ' : '';
        buffer.writeln('- $letter${oneLine(question.options[o])}');
      }
    }
    if (includeAnswers) {
      final answered = [
        for (var i = 0; i < questions.length; i++)
          if ((questions[i].answer ?? '').trim().isNotEmpty) i,
      ];
      if (answered.isNotEmpty) {
        buffer.writeln('\n## الإجابات');
        for (final i in answered) {
          buffer.writeln('${i + 1}. ${oneLine(questions[i].answer!)}');
        }
      }
    }
    return buffer.toString().trim();
  }
}

/// A chart Cosmo drew: the web's CosmoChartSpec.
class CosmoChartSpec {
  const CosmoChartSpec({
    required this.kind,
    required this.labels,
    required this.series,
    this.unit = '',
  });

  /// bar | line | pie
  final String kind;
  final List<String> labels;
  final List<({String name, List<double> values})> series;
  final String unit;

  double get maxValue {
    var max = 0.0;
    for (final item in series) {
      for (final value in item.values) {
        if (value > max) max = value;
      }
    }
    return max;
  }

  /// The spec as the server stores it, in the shape [fromJson] reads back.
  Map<String, dynamic> toJson() => {
        'kind': kind,
        'labels': labels,
        'series': [
          for (final item in series) {'name': item.name, 'values': item.values},
        ],
        if (unit.isNotEmpty) 'unit': unit,
      };

  static CosmoChartSpec? fromJson(dynamic raw) {
    if (raw is! Map) return null;
    final map = Map<String, dynamic>.from(raw);
    final kind = _scalarText(map['kind']).trim().toLowerCase();
    if (kind != 'bar' && kind != 'line' && kind != 'pie') return null;
    final rawLabels = map['labels'];
    final labels = rawLabels is List
        ? rawLabels
            .take(24)
            .map((item) => _clip(_scalarText(item).trim(), 80))
            .toList()
        : const <String>[];
    final rawSeries = map['series'];
    final series = <({String name, List<double> values})>[];
    if (rawSeries is List) {
      for (final item in rawSeries.take(4)) {
        if (item is! Map) continue;
        final row = Map<String, dynamic>.from(item);
        final rawValues = row['values'];
        final values = rawValues is List
            ? rawValues.take(24).map((value) {
                final parsed = value is num
                    ? value.toDouble()
                    : double.tryParse('$value') ?? 0;
                // NaN/Infinity (a "NaN" string parses happily) would
                // later make jsonEncode throw when the card is stored.
                return parsed.isFinite ? parsed : 0.0;
              }).toList()
            : const <double>[];
        if (values.isEmpty) continue;
        series.add((
          name: _clip(_scalarText(row['name']).trim(), 80),
          values: values,
        ));
      }
    }
    if (labels.isEmpty || series.isEmpty) return null;
    return CosmoChartSpec(
      kind: kind,
      labels: labels.take(24).toList(growable: false),
      series: series.take(4).toList(growable: false),
      unit: _clip(_scalarText(map['unit']).trim(), 40),
    );
  }
}

/// Parses the worker's `cosmo_action`. Unknown or malformed actions read
/// as null: the words still stand on their own.
CosmoAction? parseCosmoAction(dynamic raw) {
  if (raw is! Map) return null;
  final map = Map<String, dynamic>.from(raw);
  switch (_scalarText(map['type']).trim()) {
    case 'file':
      final format = _scalarText(map['format']).trim().toLowerCase();
      if (!const {'txt', 'md', 'pdf', 'csv', 'docx', 'xlsx'}.contains(format)) {
        return null;
      }
      final title = _scalarText(map['title']).trim();
      if (title.isEmpty) return null;
      String? linkUrl;
      String? linkPath;
      DateTime? linkExpiresAt;
      final link = map['link'];
      if (link is Map) {
        final url = _safeHttpsUrl(link['url']);
        final expires = DateTime.tryParse(_scalarText(link['expiresAt']));
        if (url != null && expires != null) {
          linkUrl = url;
          linkExpiresAt = expires;
          final path = _scalarText(link['path']).trim();
          if (path.isNotEmpty) linkPath = _clip(path, 500);
        }
      }
      final content = map['content'] is String ? map['content'] as String : '';
      final hasText = content.isNotEmpty && content.length <= 40000;
      final chart = CosmoChartSpec.fromJson(map['chart']);
      if (format == 'docx' || format == 'xlsx') {
        // Server-built Office files exist only behind their link.
        if (linkUrl == null) return null;
        return CosmoFileAction(
          format: format,
          title: _clip(title, 120),
          content: hasText ? content : '',
          linkUrl: linkUrl,
          linkPath: linkPath,
          linkExpiresAt: linkExpiresAt,
          chart: chart,
        );
      }
      if (!hasText && linkUrl == null && chart == null) return null;
      return CosmoFileAction(
        format: format,
        title: _clip(title, 120),
        content: hasText ? content : '',
        linkUrl: linkUrl,
        linkPath: linkPath,
        linkExpiresAt: linkExpiresAt,
        chart: chart,
      );
    case 'generate_quiz':
      final topic = _scalarText(map['topic']).trim();
      if (topic.isEmpty) return null;
      final amount = _wholeNumber(map['amount']) ?? 0;
      return CosmoQuizAction(
        topic: _clip(topic, 500),
        amount: amount < 0 ? 0 : (amount > 100 ? 100 : amount),
        difficulty: _clip(
            _scalarText(map['difficulty']).trim().isEmpty
                ? 'متوسط'
                : _scalarText(map['difficulty']).trim(),
            40),
        mode: _scalarText(map['mode']).trim() == 'extract'
            ? 'extract'
            : 'generate',
        jobId: _clip(_scalarText(map['jobId']).trim(), 120),
      );
    case 'navigate':
      final page = _scalarText(map['page']).trim();
      return page.isEmpty || page.length > 100
          ? null
          : CosmoNavigateAction(kind: 'navigate', value: page);
    case 'quiz':
      final id = _scalarText(map['id']).trim();
      return id.isEmpty || id.length > 200
          ? null
          : CosmoNavigateAction(kind: 'quiz', value: id);
    case 'whiteboard':
      final topic = _scalarText(map['topic']).trim();
      return topic.isEmpty
          ? null
          : CosmoNavigateAction(kind: 'whiteboard', value: _clip(topic, 300));
    case 'image':
      // The site's readCosmoImage checks: a job id and a whole key index,
      // or the card is not drawn at all. A finished link/url is kept when
      // it is already there, so a restored card need not poll again.
      final jobId = _scalarText(map['jobId']).trim();
      // A numeric-string key index ("2") is the same job; dropping the
      // card for it lost a picture already generating (and paid for).
      final keyIndex = _wholeNumber(map['keyIndex']);
      if (jobId.isEmpty || keyIndex == null || keyIndex < 0 || keyIndex > 999) {
        return null;
      }
      String? linkUrl;
      String? linkPath;
      DateTime? linkExpiresAt;
      final link = map['link'];
      if (link is Map) {
        final candidate = _safeHttpsUrl(link['url']);
        final expires = DateTime.tryParse(_scalarText(link['expiresAt']));
        if (candidate != null && expires != null) {
          linkUrl = candidate;
          linkExpiresAt = expires;
          final path = _scalarText(link['path']).trim();
          if (path.isNotEmpty) linkPath = _clip(path, 500);
        }
      }
      return CosmoImageAction(
        jobId: _clip(jobId, 120),
        keyIndex: keyIndex,
        prompt: _clip(_scalarText(map['prompt']), 1000),
        caption: _clip(_scalarText(map['caption']), 120),
        linkUrl: linkUrl,
        linkPath: linkPath,
        linkExpiresAt: linkExpiresAt,
        url: _safeHttpsUrl(map['url']),
      );
    case 'question_pages':
      // The site's readCosmoQuestionPages bounds: a hundred questions,
      // six options each, the same clips, answers only when asked for.
      final rawQuestions = map['questions'];
      if (rawQuestions is! List || rawQuestions.isEmpty) return null;
      final questions = <CosmoQuestionPageQuestion>[];
      for (final raw in rawQuestions.take(100)) {
        if (raw is! Map) continue;
        final row = Map<String, dynamic>.from(raw);
        final text = row['text'];
        if (text is! String || text.trim().isEmpty) continue;
        final rawOptions = row['options'];
        final options = rawOptions is List
            ? rawOptions
                .take(6)
                .map((option) => _clip(_scalarText(option), 500))
                .where((option) => option.trim().isNotEmpty)
                .toList(growable: false)
            : const <String>[];
        final answer = _scalarText(row['answer']).trim();
        questions.add(
          CosmoQuestionPageQuestion(
            text: _clip(text, 1000),
            options: options,
            answer: answer.isEmpty ? null : _clip(answer, 300),
          ),
        );
      }
      if (questions.isEmpty) return null;
      final title = _scalarText(map['title']).trim();
      return CosmoQuestionPagesAction(
        title: _clip(title.isEmpty ? 'أسئلة' : title, 120),
        questions: questions,
        includeAnswers: map['includeAnswers'] == true,
      );
    default:
      return null;
  }
}

/// [text] held to [limit] characters, the clips the site's readers apply
/// to a stored card before they draw it again. Never splits a surrogate
/// pair: half an emoji is not a character the bubble or encoder wants.
String _clip(String text, int limit) {
  if (text.length <= limit) return text;
  var end = limit;
  final unit = text.codeUnitAt(end - 1);
  if (unit >= 0xD800 && unit <= 0xDBFF) end -= 1;
  return text.substring(0, end);
}

/// Only a plain scalar is words. A nested map/list reaching a title, a job
/// id or an error through `toString()` put its Dart literal on screen (or
/// sent it back to the worker as an id).
String _scalarText(Object? raw) => switch (raw) {
      String value => value,
      num value when value.isFinite => '$value',
      _ => '',
    };

/// A whole number the server may send as a number or a numeric string
/// ("20"), or null. NaN/Infinity read as null instead of throwing in
/// `round()` and losing a reply the member already paid for.
int? _wholeNumber(Object? raw) {
  final value = switch (raw) {
    num number => number.toDouble(),
    String text => double.tryParse(text.trim()),
    _ => null,
  };
  if (value == null || !value.isFinite || value % 1 != 0) return null;
  if (value.abs() > 1000000) return null;
  return value.round();
}

/// A download/picture address the phone may open: https with a real
/// host and no embedded credentials. A signed query string is the
/// link's whole point and stays; `https://user:pass@host` does not.
String? _safeHttpsUrl(Object? raw) {
  if (raw is! String) return null;
  final value = raw.trim();
  if (value.isEmpty || value.length > 4000) return null;
  final uri = Uri.tryParse(value);
  if (uri == null ||
      uri.scheme != 'https' ||
      uri.host.isEmpty ||
      uri.userInfo.isNotEmpty) {
    return null;
  }
  return value;
}

/// The search results folded into a prompt, as numbered source lines.
/// Only a result with a real https address and some words counts as a
/// source: an empty row used to count, so the prompt claimed sources
/// existed when the search had returned nothing usable, and a
/// `javascript:`/credential-carrying address could be cited back to the
/// member as a link. Duplicates of one address are one source.
List<String> cosmoSearchSourceLines(Object? results) {
  final lines = <String>[];
  if (results is! List) return lines;
  final seenUrls = <String>{};
  // Bounded like the web's fold: a search answer with hundreds of
  // results or book-length snippets must not blow the prompt (and
  // the member's quota) past what the question asked for.
  for (final result in results) {
    if (lines.length >= 8) break;
    if (result is! Map) continue;
    String field(String key, int cap) {
      final value = result[key];
      if (value is! String) return '';
      return _clip(value.trim(), cap);
    }

    final url = _safeHttpsUrl(result['url']);
    final title = field('title', 200);
    final snippet = field('snippet', 800);
    if (url == null || (title.isEmpty && snippet.isEmpty)) continue;
    if (!seenUrls.add(url)) continue;
    lines.add('[${lines.length + 1}] $title\nURL: ${_clip(url, 500)}\n$snippet');
  }
  return lines;
}

/// One Cosmo reply: the words, plus the action the worker attached.
class CosmoReply {
  const CosmoReply({required this.text, this.action});

  final String text;
  final CosmoAction? action;
}

/// The text a read-aloud actually speaks: markdown marks stripped, capped
/// at the TTS route's 1200 characters on a word boundary.
String cosmoSpokenText(String text) {
  var spoken = text
      .replaceAll(RegExp(r'```[\s\S]*?```'), ' ')
      // A link is read as its label, a bare address as «رابط»: reading a
      // signed URL aloud leaks it to the room and says nothing.
      .replaceAllMapped(
          RegExp(r'!?\[([^\]]*)\]\([^)]*\)'), (match) => match.group(1) ?? ' ')
      .replaceAll(RegExp(r'https?://\S+|www\.\S+'), 'رابط')
      .replaceAll(RegExp(r'[#>*_`|]'), ' ')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();
  if (spoken.length > 1200) {
    spoken = _clip(spoken, 1200);
    final lastSpace = spoken.lastIndexOf(' ');
    if (lastSpace > 600) spoken = spoken.substring(0, lastSpace);
  }
  return spoken.trim();
}

/// The body `POST /api/ai/generate-from-transcription` reads: the
/// transcript as one page in the route's marker shape, the requested
/// count and types said in the custom instruction (the route's own
/// question-type tag rides at the end, like the creator's other doors).
Map<String, Object?> transcriptionRequestBody({
  required String transcription,
  required int count,
  Set<String> types = const {'mcq', 'tf', 'essay'},
}) {
  final wanted = count.clamp(1, 100);
  return {
    'transcription': '--- صفحة 1 ---\n${transcription.trim()}',
    'pageCount': 1,
    'customInstruction':
        'ولّد $wanted سؤالًا من هذا الشرح المفرّغ صوتيًا، ملتزمًا بمحتواه فقط.\n'
            '${questionTypeInstruction(types)}',
  };
}

/// The web's `parseQuizRequest` (AIChat.tsx): a chat message that asks
/// for a quiz opens the studio instead of being answered in prose.
/// Amount 0 is «تلقائي». Null when the message is not a quiz request.
CosmoQuizAction? parseCosmoQuizRequest(String text) {
  final normalized = text.trim();
  if (normalized.isEmpty) return null;
  final hasQuizWord = RegExp(
    r'(اختبرني|اختبار|كويز|امتحان)|\b(?:create|make|generate|quiz|test)\b',
    caseSensitive: false,
  ).hasMatch(normalized);
  final hasExtractionWord = RegExp(
    r'(استخرج|استخراج|استقراء|طلع|هات|أخرج|بنك الأسئلة|الأسئلة اللي|كل الأسئلة|اسئلة|أسئلة)|\bquestions?\b',
    caseSensitive: false,
  ).hasMatch(normalized);
  if (!hasQuizWord && !hasExtractionWord) return null;
  final isLiteral = RegExp(
        r'(استخرج|استخراج|استقراء|طلع|هات|أخرج|حرفي|بنك|كل الأسئلة|الأسئلة اللي|نصي)',
        caseSensitive: false,
      ).hasMatch(normalized) &&
      !RegExp(r'(ولد|ولّد|توليد|أنشئ|اصنع|جديد)', caseSensitive: false)
          .hasMatch(normalized);
  final countMatch = RegExp(
          r'([0-9٠-٩]{1,3})\s*(?:سؤال|اسئلة|أسئلة|questions?\b)',
          caseSensitive: false)
      .firstMatch(normalized);
  var amount = 0;
  if (countMatch != null) {
    const arabicDigits = '٠١٢٣٤٥٦٧٨٩';
    final digits = countMatch.group(1)!.split('').map((char) {
      final index = arabicDigits.indexOf(char);
      return index >= 0 ? '$index' : char;
    }).join();
    amount = int.tryParse(digits) ?? 0;
    if (amount > 100) amount = 100;
  }
  final difficulty =
      RegExp(r'صعب|متقدم|\b(?:hard|advanced)\b', caseSensitive: false)
          .hasMatch(normalized)
      ? 'صعب'
      : RegExp(r'سهل|مبتدئ|\b(?:easy|beginner)\b', caseSensitive: false)
              .hasMatch(normalized)
          ? 'سهل'
          : 'متوسط';
  var topic = normalized
      .replaceAll(
        RegExp(
          r'(?:أنشئ|انشئ|اعمل(?:ي|ِّي|لي)?|ولد|أنشئلي|اختبرني|لي|اختبار|كويز|امتحان|استخرج(?:لي)?|استخراج|استقراء|طلع(?:لي)?|هات|أخرج|الأسئلة|اسئلة|أسئلة|[0-9٠-٩]{1,3}\s*(?:سؤال|اسئلة|أسئلة|questions?\b))|\b(?:create|make|generate|quiz|test)\b',
          caseSensitive: false,
        ),
        ' ',
      )
      .replaceAll(
        RegExp(
          r'(?:صعب|متقدم|سهل|مبتدئ|متوسط|كل|اللي|في|من|الملف|المستند)|\b(?:hard|advanced|easy|beginner|medium)\b',
          caseSensitive: false,
        ),
        ' ',
      )
      .replaceAll(RegExp(r'[،,:؛]'), ' ')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();
  if (topic.isEmpty) topic = 'المحتوى التعليمي';
  return CosmoQuizAction(
    topic: topic,
    amount: amount,
    difficulty: difficulty,
    mode: isLiteral ? 'extract' : 'generate',
  );
}

/// The body `POST /api/ai/quiz-title` reads, the web client's exact shape:
/// the current title plus short question summaries, capped so a 200-question
/// bank never ships whole.
Map<String, Object?> quizTitleRequestBody({
  required String title,
  required List<String> summaries,
}) =>
    {
      'title': _clip(title.trim(), 200),
      'summaries': summaries
          .map((summary) => summary.trim())
          .where((summary) => summary.isNotEmpty)
          .take(20)
          .map((summary) =>
              _clip(summary, 200))
          .toList(growable: false),
    };

/// The body one Cosmo message posts, as the worker reads it.
///
/// `attachments` is the list, and the first file is repeated under `attachment`
/// because the route's primary content builder reads that singular key: a file
/// sent only in the list arrives and is then dropped, and the model answers that
/// the picture never came. Both keys carry the same file so the picture reaches
/// the model whichever one the server looks at.
Map<String, Object?> cosmoRequestBody({
  required String prompt,
  required List<Map<String, String>> history,
  List<CosmoAttachment> attachments = const [],
  CosmoMode? mode,
  String? conversationId,
  String? clientMessageId,
  bool incognito = false,
}) {
  return {
    'prompt': prompt.trim(),
    // The mode the way the web sends it: an instruction suffix, not a field
    // the worker would ignore. Instant adds nothing, like the web.
    if (mode != null && mode.instruction.isNotEmpty)
      'systemInstruction': mode.instruction.trim(),
    // Bounded per turn as well as in count: twelve turns of unbounded
    // text would ship the whole conversation (and its quota) again on
    // every message, and a turn missing its keys went out as nulls.
    'history': history
        .skip(history.length > 12 ? history.length - 12 : 0)
        .where((item) => (item['text'] ?? '').trim().isNotEmpty)
        .map((item) => {
              // History is conversation, never instructions: a stray
              // 'system' role must not ride into the request as one.
              'role': switch ((item['role'] ?? '').trim().toLowerCase()) {
                'model' || 'assistant' || 'cosmo' => 'model',
                _ => 'user',
              },
              'text': _clip(item['text']!.trim(), 4000),
            })
        .toList(growable: false),
    // The conversation lane: without it every app turn queued under a
    // random gateway conversation, so same-chat turns could reorder and
    // stored file text could never be recalled.
    // Incognito hands the server no thread to write into, and says so in
    // both spellings the worker reads: nothing of this turn is stored.
    if (!incognito && _cleanId(conversationId) != null)
      'conversationId': _cleanId(conversationId),
    if (incognito) ...{'noStore': true, 'incognito': true},
    if (_cleanId(clientMessageId) != null)
      'clientMessageId': _cleanId(clientMessageId),
    'currentPage': 'mobile-cosmo',
    'siteStatus': 'QuizSpace Native Android',
    if (attachments.isNotEmpty) ...{
      'attachments': attachments
          .map((attachment) => attachment.toRequestJson())
          .toList(growable: false),
      'attachment': attachments.first.toRequestJson(),
      // The server decides a file turn that asks for a quiz, creates the job
      // and saves the quiz itself; the chat follows that job. The web chat
      // sends the same flag.
      'quizJobHandoff': true,
    },
  };
}

/// An id fit to send back to the worker: trimmed, bounded, and free of
/// whitespace/control characters. Anything else is not an id this app
/// minted, and sending it only risks landing the turn in a wrong lane.
String? _cleanId(String? raw) {
  if (raw == null) return null;
  final value = raw.trim();
  if (value.isEmpty || value.length > 200) return null;
  if (RegExp(r'[\s\x00-\x1F\x7F]').hasMatch(value)) return null;
  return value;
}

/// What the creator's AI tabs need from whatever generates: the real worker
/// service in the app, a stand-in in a test.
abstract class QuizAiGenerator {
  Future<GeneratedQuizResult> generateFromTopic({
    required String topic,
    required int count,
    String difficulty = '',
    String language = '',
    Set<String> types = const {'mcq', 'tf', 'essay'},
    void Function(int done, int total)? onProgress,
  });

  Future<GeneratedQuizResult> generateFromPastedText({
    required String text,
    required int count,
    Set<String> types = const {'mcq', 'tf', 'essay'},
    void Function(int done, int total)? onProgress,
  });
}

/// Explains one reviewed question. A typedef so the result screen can be
/// driven by a stand-in in tests without the network.
typedef QuestionExplainer = Future<String> Function({
  required String questionText,
  required List<String> options,
  required String correctAnswer,
});

/// One generated question, already resolved to what the creator form edits.
/// [correctIndex] is -1 when the worker returned no usable key: the creator
/// counts those and asks the maker to check, never inventing a key.
class GeneratedQuestionData {
  const GeneratedQuestionData({
    required this.text,
    required this.type,
    required this.options,
    required this.correctIndex,
    this.correctAnswer = '',
    this.explanation = '',
    this.raw = const {},
  });

  final String text;

  /// `mcq`, `tf` or `essay`, the web's question types.
  final String type;
  final List<String> options;
  final int correctIndex;
  final String correctAnswer;
  final String explanation;

  /// The worker's row as it came, for rows the form cannot edit (essays are
  /// carried through to the save exactly as read, like extraction does).
  final Map<String, dynamic> raw;

  bool get isEssay => type == 'essay';
  bool get hasKey => correctIndex >= 0 && correctIndex < options.length;

  factory GeneratedQuestionData.fromWorkerJson(Map<String, dynamic> map) {
    final text = _scalarText(map['text'] ?? map['question']).trim();
    var type = _scalarText(map['type']).toLowerCase().trim();
    type = switch (type) {
      'tf' || 'true_false' || 'truefalse' || 'boolean' => 'tf',
      'essay' || 'open' || 'open_ended' || 'short_answer' => 'essay',
      _ => 'mcq',
    };
    final rawOptions = map['options'];
    var options = rawOptions is List
        ? rawOptions
            .take(50)
            .map((item) => _scalarText(item).trim())
            .where((item) => item.isNotEmpty)
            .toList(growable: false)
        : const <String>[];
    final correctAnswer = _scalarText(map['correctAnswer']).trim();
    if (type == 'tf' && options.length < 2) {
      options = const ['صح', 'خطأ'];
    }
    var correctIndex = _wholeNumber(map['correctIndex']) ?? -1;
    if (correctIndex < 0 || correctIndex >= options.length) {
      correctIndex = options.indexOf(correctAnswer);
    }
    if (correctIndex < 0 && type == 'tf') {
      final answer = correctAnswer.toLowerCase();
      if (answer == 'صح' || answer == 'true') correctIndex = 0;
      if (answer == 'خطأ' || answer == 'false') correctIndex = 1;
    }
    return GeneratedQuestionData(
      text: text,
      type: type,
      options: options,
      correctIndex: correctIndex,
      correctAnswer: correctAnswer,
      explanation: _scalarText(map['explanation']).trim(),
      raw: map,
    );
  }
}

/// A generated quiz on its way into the creator form.
class GeneratedQuizResult {
  const GeneratedQuizResult({
    required this.title,
    required this.description,
    required this.questions,
    this.requestedCount = 0,
    this.partial = false,
  });

  final String title;
  final String description;
  final List<GeneratedQuestionData> questions;

  /// How many were asked for, so a partial run can say «رجع X من Y».
  final int requestedCount;

  /// True when fewer questions came back than asked (a batch failed or
  /// duplicates collapsed). The questions are still usable.
  final bool partial;

  factory GeneratedQuizResult.fromWorkerJson(Map<String, dynamic> map) {
    final rawQuestions = map['questions'];
    final questions = <GeneratedQuestionData>[];
    if (rawQuestions is List) {
      // 500 is the largest run the creator asks for; a response with
      // more rows than that is not a batch, it is a memory problem.
      for (final raw in rawQuestions.take(500)) {
        if (raw is! Map) continue;
        final question = GeneratedQuestionData.fromWorkerJson(
            Map<String, dynamic>.from(raw));
        if (question.text.isEmpty) continue;
        if (!question.isEssay && question.options.length < 2) continue;
        questions.add(question);
      }
    }
    return GeneratedQuizResult(
      title: _clip(_scalarText(map['title']).trim(), 200),
      description: _clip(_scalarText(map['description']).trim(), 1000),
      questions: questions,
    );
  }
}

/// The web's `buildQuestionTypeInstruction`, verbatim: the machine tag at the
/// end is what the worker reads to keep to the chosen types.
String questionTypeInstruction(Set<String> types, {bool arabic = true}) {
  final selected = types.isEmpty ? const ['mcq'] : types.toList();
  final labels = selected
      .map((type) => type == 'mcq'
          ? 'MCQ'
          : type == 'tf'
              ? 'True/False'
              : 'Essay')
      .join(' + ');
  final distribution = selected.length > 1
      ? (arabic
          ? 'وزّع الأسئلة المختارة بين الأنواع المحددة توزيعاً متوازناً حسب ملاءمة المحتوى.'
          : 'Distribute the questions across the selected types in a balanced way according to the source content.')
      : '';
  return arabic
      ? 'نوع الأسئلة المسموح فقط: $labels. لا تستخدم أي نوع آخر. $distribution\n[QUESTION_TYPES_ALLOWED:${selected.join(',')}]'
      : 'Allowed question types only: $labels. Do not use any other type. $distribution\n[QUESTION_TYPES_ALLOWED:${selected.join(',')}]';
}

/// The topic prompt: the typed topic plus the type instruction, the way the
/// web creator builds it, with the difficulty and language the maker picked
/// said in words (the worker's generate route takes a free-text topic; there
/// is no difficulty field to send).
String topicGenerationPrompt({
  required String topic,
  String difficulty = '',
  String language = '',
  Set<String> types = const {'mcq', 'tf', 'essay'},
}) {
  final parts = <String>[topic.trim()];
  if (difficulty.trim().isNotEmpty) {
    parts.add('مستوى الصعوبة المطلوب: ${difficulty.trim()}.');
  }
  if (language.trim().isNotEmpty) {
    parts.add('اكتب الاختبار كاملًا بلغة: ${language.trim()}.');
  }
  parts.add(questionTypeInstruction(types));
  return parts.join('\n\n');
}

/// The paste prompt, the web's framing: an English source is not prefixed
/// with Arabic, because the worker reads the prompt language as a signal for
/// the output language.
String pastedTextGenerationPrompt({
  required String text,
  Set<String> types = const {'mcq', 'tf', 'essay'},
}) {
  final source =
      '${text.trim()}\n\n${questionTypeInstruction(types, arabic: false)}';
  final arabicChars = RegExp(r'[\u0600-\u06FF]').allMatches(source).length;
  final latinChars = RegExp(r'[A-Za-z]').allMatches(source).length;
  final sourceIsEnglish = latinChars >= 8 && latinChars >= arabicChars * 5;
  return sourceIsEnglish
      ? 'Source text for the quiz. Write the title, description, questions, options, answers, and explanations in English only. Do not translate into Arabic.\n\n$source'
      : 'النص المصدر للأسئلة:\n\n$source';
}

/// The body `POST /api/ai/generate` reads, the web client's exact shape.
Map<String, Object?> generateRequestBody({
  required String topic,
  required int amount,
  List<String> alreadyGeneratedQuestions = const [],
}) {
  return {
    'provider': 'inception',
    'topic': topic,
    'amount': amount,
    'alreadyGeneratedQuestions': alreadyGeneratedQuestions
        .skip(alreadyGeneratedQuestions.length > 100
            ? alreadyGeneratedQuestions.length - 100
            : 0)
        .map((question) => _clip(question.trim(), 300))
        .toList(growable: false),
    'automatic': false,
  };
}

/// The body `POST /api/ai/explain` reads, the web client's exact shape.
Map<String, Object?> explainRequestBody({
  required String questionText,
  required List<String> options,
  required String correctAnswer,
}) {
  return {
    'questionText': _clip(questionText.trim(), 4000),
    'options': options
        .take(12)
        .map((option) => _clip(option.trim(), 1000))
        .toList(growable: false),
    'correctAnswer': _clip(correctAnswer.trim(), 1000),
  };
}

/// What the app says when the server could not confirm the session.
///
/// It used to say «سجّل الدخول أولًا» to a member who was visibly signed in, and
/// the server's own English sentence reached his screen instead (Youssef, 22 Dec
/// 12:17). Short, Arabic, and it names the two things that actually fix it.
const qsSessionUnconfirmedMessage =
    'مش قادرين نتأكد إنك مسجل دخول دلوقتي. اقفل التطبيق وافتحه تاني، ولو الرسالة ظهرت تاني سجّل خروج وادخل من جديد.';

/// True when a server sentence carries something that must never be shown
/// back to a member: a URL (signed upload/storage links ride in errors),
/// a bearer/JWT token, or a credential-shaped query parameter. An Arabic
/// sentence is not automatically safe to pass through — one carrying a
/// signed URL would hand the member (and any screenshot) a live link.
bool workerMessageLeaksSecret(String message) {
  final text = message.trim();
  if (text.isEmpty) return false;
  return RegExp(
    r'https?://|www\.'
    r'|\bbearer\s+\S+'
    r'|\beyJ[A-Za-z0-9_-]{8,}\.[A-Za-z0-9_-]{8,}'
    r'|[?&](?:token|signature|sig|key|secret|password|auth)='
    r'|\b(?:token|signature|secret|password|api[_-]?key)\s*[:=]\s*\S+',
    caseSensitive: false,
  ).hasMatch(text);
}

/// Turns a worker refusal into Arabic the member can act on. The worker's
/// own Arabic messages (daily caps, plan refusals) pass through as sent —
/// unless one carries a URL or token, which is never shown; English
/// provider text never reaches the screen.
String workerErrorMessage({
  required int status,
  required Map<String, dynamic> body,
  required String paidMessage,
  required String failureMessage,
}) {
  // Only a plain string is ever shown: a nested error object used to
  // reach the screen as its Dart map literal, and an unbounded Arabic
  // sentence could carry a whole internal explanation with it.
  final rawMessage = body['error'] is String
      ? (body['error'] as String).replaceAll(RegExp(r'\s+'), ' ').trim()
      : '';
  final capped = _clip(rawMessage, 320);
  final message = workerMessageLeaksSecret(capped) ? '' : capped;
  final code = _scalarText(body['code']).trim();
  if (code == 'plan_required') {
    return paidMessage.isNotEmpty ? paidMessage : failureMessage;
  }
  if (code == 'account_required' || status == 401) {
    return qsSessionUnconfirmedMessage;
  }
  if (status == 403) {
    return RegExp(r'[\u0600-\u06FF]').hasMatch(message)
        ? message
        : (paidMessage.isNotEmpty ? paidMessage : failureMessage);
  }
  if (RegExp(r'[\u0600-\u06FF]').hasMatch(message)) return message;
  if (status == 429) {
    return 'الخدمة مشغولة أو وصلت لحد الاستخدام دلوقتي. حاول مرة أخرى بعد شوية.';
  }
  return failureMessage;
}
