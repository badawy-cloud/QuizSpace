import 'dart:async';
import 'dart:math' as math;
import 'dart:convert';

import 'package:audioplayers/audioplayers.dart';
import 'package:flutter/foundation.dart' show ValueListenable, ValueNotifier;
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:speech_to_text/speech_to_text.dart';
import 'package:url_launcher/url_launcher.dart';

import '../design/qs_fonts.dart';
import '../design/qs_motion.dart';
import '../design/qs_markdown.dart';
import '../design/qs_tokens.dart';
import '../design/qs_widgets.dart';
import '../data/quizspace_repository.dart';
import '../models/cosmo_history_models.dart';
import '../services/cosmo_attachments.dart';
import '../services/cosmo_pdf.dart';
import '../services/extraction_service.dart';
import '../services/mobile_ai_service.dart';
import '../widgets/ai_depth_widgets.dart';
import '../widgets/cosmo_depth_widgets.dart';
import '../widgets/cosmo_media_widgets.dart';
import '../widgets/mascot/cosmo_mascot.dart';
import 'quiz_creator_screen.dart';
import 'quiz_solve_screen.dart';

/// A quiz the server built for a turn, drawn under the words as its own
/// card so the member can open it without going looking for it.
class CosmoQuizCardData {
  const CosmoQuizCardData({
    required this.id,
    required this.title,
    required this.questionCount,
    required this.difficulty,
  });

  final String id;
  final String title;
  final int questionCount;
  final String difficulty;
}

class CosmoMessage {
  const CosmoMessage(
      {required this.text,
      required this.fromUser,
      this.attachmentName,
      this.file,
      this.image,
      this.questionPages,
      this.quiz,
      this.isError = false});

  final String text;
  final bool fromUser;

  /// A failure notice this screen drew, not something Cosmo said: it is
  /// never kept in the account and never sent back as conversation history,
  /// so a retry does not ask Cosmo to answer its own error bubble.
  final bool isError;

  /// The quiz that came out of this turn, when the server built it.
  final CosmoQuizCardData? quiz;

  /// A file/chart Cosmo generated with this answer, drawn as its card
  /// under the words.
  final CosmoFileAction? file;

  /// A picture Cosmo generated with this answer, drawn as its square card
  /// under the words.
  final CosmoImageAction? image;

  /// Questions Cosmo designed as pages with this answer, drawn as page
  /// cards under the words.
  final CosmoQuestionPagesAction? questionPages;

  /// The file that went with this message, shown above the words the way the
  /// web chat shows it.
  final String? attachmentName;
}

/// The longest question the Cosmo service accepts, mirrored here so an
/// over-long paste is refused in the composer — draft and attachments
/// still in hand — instead of after the composer has been cleared and a
/// doomed turn (and its retry) has been added to the chat.
const int cosmoMaxPromptLength = 8000;

bool cosmoPromptTooLong(String prompt) =>
    prompt.trim().length > cosmoMaxPromptLength;

/// One id per user turn, reused verbatim by «حاول تاني»: minting a fresh
/// id on retry defeats the server's de-duplication, so a turn that did
/// reach the server before its reply was lost would be charged twice.
/// The sequence keeps two turns started in the same millisecond apart.
String cosmoClientMessageId({required int millis, required int sequence}) =>
    'app-$millis-$sequence';

/// A stored card's spec as a string-keyed map, or null when the stored
/// shape is not one. `Map<String, dynamic>.from` on a map with non-string
/// keys throws, and that throw used to land mid-`addAll` while history was
/// being drawn, leaving a half-replaced conversation on screen.
Map<String, dynamic>? cosmoStringKeyedMap(Object? raw) {
  if (raw is! Map) return null;
  final result = <String, dynamic>{};
  for (final entry in raw.entries) {
    final key = entry.key;
    if (key is! String) return null;
    result[key] = entry.value;
  }
  return result;
}

/// The card stored with a turn under [key], if it still parses as one.
/// Missing or malformed metadata draws nothing, exactly as a lost card
/// did before — it must never take the whole history read down with it.
T? cosmoRestoredAction<T extends CosmoAction>(
    Map<String, dynamic>? metadata, String key) {
  try {
    final raw = cosmoStringKeyedMap(metadata?[key]);
    if (raw == null) return null;
    final action = parseCosmoAction(raw);
    return action is T ? action : null;
  } catch (_) {
    return null;
  }
}

/// A link the phone may hand to another app, or null. The markdown parser
/// already limits destinations, but the opener is the last door: only
/// http/https with a real host and no embedded credentials (a
/// `https://trusted@evil` label must not open the evil host), plus
/// mailto/tel with a plain address. Anything else stays unopened.
String? cosmoSafeExternalLink(String raw) {
  // A control character anywhere — even trailing, where trim would hide
  // it — means the address was smuggled, not typed.
  if (RegExp(r'[\x00-\x1F\x7F]').hasMatch(raw)) return null;
  final value = raw.trim();
  if (value.isEmpty || value.length > 4000) return null;
  if (RegExp(r'[\s\x00-\x1F\x7F]').hasMatch(value)) return null;
  final uri = Uri.tryParse(value);
  if (uri == null) return null;
  switch (uri.scheme) {
    case 'http':
    case 'https':
      if (uri.host.isEmpty || uri.userInfo.isNotEmpty) return null;
      return value;
    case 'mailto':
    case 'tel':
      return uri.path.isEmpty ? null : value;
    default:
      return null;
  }
}

/// History rows with nothing to draw — blank words and no card — are
/// dropped instead of standing as empty bubbles. A blank row carrying a
/// generated file/image/pages card or an attachment name still stands.
List<CosmoMessage> cosmoDropBlankMessages(List<CosmoMessage> messages) => [
      for (final message in messages)
        if (message.text.trim().isNotEmpty ||
            message.file != null ||
            message.image != null ||
            message.questionPages != null ||
            message.quiz != null ||
            (message.attachmentName?.trim().isNotEmpty ?? false))
          message,
    ];

/// Whether a server quiz job ended without a quiz. The worker reports
/// `error`/`cancelled` (see `ExtractionJob.isFailed`); checking only for a
/// `failed` status this screen invented left a dead job polling for the
/// full six minutes, then told the member it was merely late and saved
/// in their quizzes. `failed` stays accepted in case a worker build
/// reports it.
bool cosmoQuizJobFailed(String status) =>
    status == 'error' || status == 'cancelled' || status == 'failed';

/// A one-at-a-time latch for a door a double tap must not open twice —
/// two quiz screens stacked, a sheet popped twice (the second pop
/// landing on the route under it), two conversation sheets. [claim]
/// answers whether this tap is the one that goes through; the holder
/// [release]s when the door closes, however it closes.
class CosmoActionGate {
  bool _busy = false;

  bool get busy => _busy;

  bool claim() {
    if (_busy) return false;
    _busy = true;
    return true;
  }

  void release() => _busy = false;
}

/// Whether picking the conversation already on screen should read it
/// again: normally a no-op, but after its history read failed the screen
/// is empty through no fault of the conversation, and refusing the
/// re-pick left no way to retry short of closing the screen.
bool cosmoCanReselectConversation({
  required String pickedId,
  required String currentId,
  required String? loadFailedForId,
}) =>
    pickedId != currentId || loadFailedForId == pickedId;

/// Whether a reply earns a kept bubble. Words always do, and so does a
/// drawable card (file, picture, question pages) even with no words.
/// A blank reply carrying only a quiz/navigate action does not: it drew
/// an empty bubble, saved an empty turn to the account, and the action
/// itself is followed either way.
bool cosmoReplyKeepsBubble(String text, CosmoAction? action) =>
    text.trim().isNotEmpty ||
    action is CosmoFileAction ||
    action is CosmoImageAction ||
    action is CosmoQuestionPagesAction;

/// Plain words interpolated into a markdown bubble — a quiz title, a file
/// name — escaped so they read as themselves. Unescaped, a title like
/// `[اسمع](https://…/voice.mp3)` rendered as a media player instead of
/// the quiz's name, and `**` in a file name styled the rest of the line.
String cosmoEscapeMarkdown(String text) => text.replaceAllMapped(
      RegExp(r'[\\`*_\[\]()#>|]'),
      (match) => '\\${match[0]}',
    );

/// What travels with a kept turn so the next reader draws what was here:
/// a generated card's own spec, the built quiz's card, and the name of
/// the file that went with the question. The quiz card and the
/// attachment name used to be dropped here, so a reloaded conversation
/// said «تقدر تبدأه من الكارت» with no card under it, and a question
/// about a file no longer showed which file.
Map<String, dynamic>? cosmoStoredMetadata(CosmoMessage message) {
  final metadata = <String, dynamic>{
    if (message.file != null) 'cosmoFile': message.file!.toJson(),
    if (message.image != null) 'cosmoImage': message.image!.toJson(),
    if (message.questionPages != null)
      'cosmoQuestionPages': message.questionPages!.toJson(),
    if (message.quiz != null)
      'cosmoQuiz': {
        'id': message.quiz!.id,
        'title': message.quiz!.title,
        'questionCount': message.quiz!.questionCount,
        'difficulty': message.quiz!.difficulty,
      },
    if (message.attachmentName != null &&
        message.attachmentName!.trim().isNotEmpty)
      'cosmoAttachmentName': message.attachmentName,
  };
  return metadata.isEmpty ? null : metadata;
}

/// The built-quiz card stored with a turn, if it still parses as one.
/// Malformed metadata draws no card rather than a card promising a
/// NaN-sized or negative quiz that opens nothing.
CosmoQuizCardData? cosmoRestoredQuizCard(Map<String, dynamic>? metadata) {
  final raw = cosmoStringKeyedMap(metadata?['cosmoQuiz']);
  if (raw == null) return null;
  final id = raw['id'];
  final count = raw['questionCount'];
  if (id is! String || id.trim().isEmpty || id.length > 200) return null;
  if (count is! num || !count.isFinite || count < 1 || count > 10000) {
    return null;
  }
  final title = raw['title'];
  final difficulty = raw['difficulty'];
  return CosmoQuizCardData(
    id: id,
    title: title is String && title.trim().isNotEmpty ? title : 'اختبار',
    questionCount: count.round(),
    difficulty:
        difficulty is String && difficulty.trim().isNotEmpty
            ? difficulty
            : 'متوسط',
  );
}

/// The attachment name stored with a turn, if it is still a plain name.
/// Anything else (a container, a blank, an unbounded string) draws no
/// label rather than taking the history read down or flooding the bubble.
String? cosmoRestoredAttachmentName(Map<String, dynamic>? metadata) {
  final raw = metadata?['cosmoAttachmentName'];
  if (raw is! String) return null;
  final name = raw.trim();
  if (name.isEmpty) return null;
  return name.length > 300 ? name.substring(0, 300) : name;
}

/// Whether a read-aloud stop that was awaited may still clear the
/// speaking index. A newer tap (another answer, a restart) supersedes
/// it: clearing unconditionally used to wipe the newer choice's index
/// while its clip was still being synthesised, and that clip then
/// discarded itself for not matching — the tap silently did nothing.
bool cosmoStopMayClearSpeaking({
  required int capturedGeneration,
  required int currentGeneration,
  required int speakingIndex,
  required int index,
}) =>
    capturedGeneration == currentGeneration && speakingIndex == index;

/// Cosmo chat on the paper sheet: stamped medallion, assistant bubbles on
/// raised paper, the player's own messages ink-filled (brass in dark),
/// primary-fill send button. Chrome only — the message engine, markdown
/// parsing and AI behaviour are untouched by the restyle.
class CosmoScreen extends StatefulWidget {
  const CosmoScreen(
      {super.key,
      this.initialAttachment,
      this.repository,
      this.answerer,
      this.onNavigate,
      this.onMenu,
      this.onSearch,
      this.planLabel,
      this.onUpgrade});

  /// A file the screen opens with already attached. The system picker cannot be
  /// driven from a test, so the device run hands the picture in here and then
  /// uses the real composer, the real service and the real bubble. Null in the
  /// app, where the player picks the file.
  final CosmoAttachment? initialAttachment;

  /// Where the conversation is kept. The shell hands in the real repository, so
  /// what the member says is written to their own account the way the site keeps
  /// it; a test hands in its own. Null means nothing is kept, which is only what
  /// a harness wants.
  final QuizSpaceRepository? repository;

  /// Who answers. Null in the app, where the screen asks the real Cosmo service.
  final CosmoAnswerer? answerer;

  /// Opens a page by the worker's page id and answers whether the app has one.
  /// Cosmo says «فتحت صفحة كذا» in words; this is what makes the words true.
  /// Null in a harness, where there is no shell to move.
  final bool Function(String page)? onNavigate;

  /// The shell's drawer, and its global search. The screen's own top row
  /// stands in for the app's header here (the style has no title bar), so the
  /// two doors it carries are these.
  final VoidCallback? onMenu;
  final VoidCallback? onSearch;

  /// The account's plan, for the pill under the greeting («مؤسس · ترقية»),
  /// and where its upgrade word goes.
  final String? planLabel;
  final VoidCallback? onUpgrade;

  @override
  State<CosmoScreen> createState() => _CosmoScreenState();
}

class _CosmoScreenState extends State<CosmoScreen> {
  final _inputController = TextEditingController();
  final _scrollController = ScrollController();
  final CosmoAnswerer _fallbackAi = MobileAiService();
  CosmoAnswerer get _ai => widget.answerer ?? _fallbackAi;

  /// The server's id for the conversation on screen, empty until one is known.
  String _conversationId = '';
  final _speech = SpeechToText();
  final List<CosmoMessage> _messages = const [
    CosmoMessage(
        fromUser: false,
        text:
            'أهلًا بيك! أنا Cosmo. اسألني في سؤال دراسي أو اطلب شرحًا خطوة بخطوة.'),
  ].toList(growable: true);
  final List<CosmoAttachment> _attachments = [];
  bool _sending = false;

  /// A turn is being started (the microphone is stopping first), so a second
  /// tap on send cannot start the same turn twice before [_sending] lands.
  bool _turnStarting = false;

  /// Which conversation the screen is on, counted up at every switch or new
  /// chat. A history read that started under an older count is stale when it
  /// lands and must not draw the previous conversation over the current one.
  int _conversationEpoch = 0;

  /// The reply in flight, so stop can end it rather than hide it.
  CosmoCancellation? _cancellation;

  /// The reply as it lands, whole-so-far, and how much of it the typewriter
  /// has shown. The worker sends the answer in pieces over SSE; the reveal
  /// walks through them at the web typewriter's pace so the words arrive
  /// word by word instead of landing as one block.
  String _streamingText = '';

  /// The revealed prefix of [_streamingText], as a notifier so a typewriter
  /// tick rebuilds only the streaming bubble. It used to be a plain length
  /// behind setState, which rebuilt the whole screen — every visible
  /// bubble re-parsing its markdown — seventy times a second.
  final ValueNotifier<String> _revealedText = ValueNotifier<String>('');

  int get _revealedLength => _revealedText.value.length;

  /// Fractional characters owed by the reveal pace, carried between ticks
  /// so the coarser tick keeps the old speed exactly on average.
  double _revealCredit = 0;
  Timer? _revealTimer;

  /// A streaming scroll-follow is already queued for the next frame.
  bool _streamScrollScheduled = false;

  /// Completed when the reveal catches up with a finished reply (or stop
  /// skips it), so the bubble can become a kept message with its actions.
  Completer<void>? _drainCompleter;
  bool _replyArrived = false;

  /// The turn that failed, kept so «حاول تاني» resends it as it was —
  /// attachments and all — without making the member type it again.
  ({
    String prompt,
    List<CosmoAttachment> attachments,
    CosmoMessage userMessage,
    String clientMessageId
  })? _failedTurn;

  /// Counted up per fresh turn so [cosmoClientMessageId] never repeats,
  /// even for two turns started inside the same millisecond.
  int _turnSequence = 0;

  /// Appends to the account run one at a time, in the order they were
  /// asked for: two turns landing together (a quiz job finishing while
  /// the member sends the next question) used to both append with no
  /// conversation id and split one chat across two server rows.
  Future<void> _persistQueue = Future<void>.value();

  /// The conversation row an append claimed, and the epoch it claimed it
  /// for, so a queued append for that same conversation can still find
  /// its row after the member has opened another conversation.
  int _persistedEpoch = -1;
  String _persistedConversationId = '';

  /// Quiz jobs already being followed, so the same job cannot land two
  /// cards (and two saved turns) if its action is somehow delivered twice.
  final Set<String> _followingQuizJobs = {};

  /// Which step the screen is on while it waits. The app knows these three and
  /// nothing more: it sent the question, it is waiting, it is drawing the answer.
  CosmoStage _stage = CosmoStage.idle;
  bool _picking = false;

  /// The composer's mode and web-search choice, the web chat's two controls.
  /// Null mode is «تلقائي». Kept on the device so the choice survives the
  /// screen, the way the web keeps it in local storage.
  CosmoMode? _mode;
  bool _webSearch = false;

  /// The member already touched each choice before the stored one finished
  /// loading: the late read must not overwrite the tap they just made.
  bool _modeTouched = false;
  bool _webSearchTouched = false;

  /// «محادثة مؤقتة» (incognito): nothing of this chat is written to the
  /// account, nothing is kept on the device, and every turn travels with
  /// `noStore`/`incognito` so the server stores nothing either. Never
  /// remembered across screens — a fresh screen starts saved, like the web.
  bool _incognito = false;
  bool _listening = false;

  /// Dictation is starting (initialize/locale round-trips): a second mic
  /// tap inside it must not start a second recognizer session.
  bool _dictationStarting = false;

  /// Counted up whenever dictation is stopped for the member (a switch,
  /// incognito, a send): a recognizer callback already in flight must not
  /// append its words to whichever conversation is on screen by then.
  int _dictationGeneration = 0;
  String _interim = '';

  /// Read-aloud playback for one answer at a time.
  AudioPlayer? _player;
  StreamSubscription<void>? _playerCompleteSub;
  int _speakingIndex = -1;

  /// Counted up at every read-aloud tap or stop, so a clip whose synthesis
  /// was still in flight when the member stopped or switched answers cannot
  /// start playing over the newer choice.
  int _readAloudGeneration = 0;
  bool _studioBusy = false;

  /// A fresh conversation row is being created, or the studio sheet is
  /// opening: double taps must not create two rows or stack two sheets.
  bool _newChatStarting = false;
  bool _studioOpening = false;

  /// Doors a double tap must not open twice: the conversation list, the
  /// memory sheet, and a built quiz's screen.
  final _conversationsGate = CosmoActionGate();
  final _memoryGate = CosmoActionGate();
  final _quizOpenGate = CosmoActionGate();

  /// The conversation whose history read last failed, so picking it
  /// again retries the read instead of being refused as «already open»
  /// over an empty screen.
  String? _historyLoadFailedForId;

  /// Mode/search saves run one at a time in tap order: two saves racing
  /// could land the older choice last and resurrect it on next open.
  Future<void> _modeSaveQueue = Future<void>.value();
  String? _note;
  bool _noteIsError = false;

  @override
  void initState() {
    super.initState();
    final seeded = widget.initialAttachment;
    if (seeded != null) _attachments.add(seeded);
    _loadModeChoice();
    _loadHistory();
  }

  Future<void> _loadModeChoice() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (!mounted) return;
      setState(() {
        if (!_modeTouched) {
          _mode = CosmoMode.fromId(prefs.getString('cosmo_mode'));
        }
        if (!_webSearchTouched) {
          _webSearch = prefs.getBool('cosmo_web_search') ?? false;
        }
      });
    } catch (_) {
      // No stored choice: «تلقائي» with search off is the web's own default.
    }
  }

  void _setMode(CosmoMode? mode) {
    _modeTouched = true;
    setState(() => _mode = mode);
    _saveModeChoice();
  }

  void _setWebSearch(bool value) {
    _webSearchTouched = true;
    setState(() => _webSearch = value);
    _saveModeChoice();
  }

  /// Turning incognito on starts a blank ephemeral chat — the saved
  /// conversation's words must not ride along as history into a no-store
  /// turn. Turning it off drops the ephemeral words for the same reason in
  /// reverse (they must never land in the account) and brings the saved
  /// conversation back.
  void _setIncognito(bool value) {
    if (_sending || _turnStarting || value == _incognito) return;
    _stopReadAloud();
    _stopDictation();
    final epoch = ++_conversationEpoch;
    _historyLoadFailedForId = null;
    setState(() {
      _incognito = value;
      _conversationId = '';
      // A file picked for the other chat must not ride into this one,
      // and neither must a draft: words typed under the incognito
      // promise must not be one send away from the account after the
      // toggle goes off, nor saved-chat words into the ephemeral one.
      _attachments.clear();
      _inputController.clear();
      _messages
        ..clear()
        ..add(const CosmoMessage(
            fromUser: false,
            text:
                'أهلًا بيك! أنا Cosmo. اسألني في سؤال دراسي أو اطلب شرحًا خطوة بخطوة.'));
      _failedTurn = null;
      _note = value
          ? 'المحادثة المؤقتة شغالة: اللي هتكتبه هنا مش هيتحفظ في حسابك ولا على الجهاز.'
          : null;
      _noteIsError = false;
    });
    if (!value) _loadHistory(epoch: epoch);
  }

  void _saveModeChoice() {
    // Snapshot first: reading the fields after the await let a rapid
    // second tap rewrite what the first save was about to store. The
    // queue then keeps the saves themselves in tap order, so an older
    // save cannot land after a newer one and resurrect the old choice.
    final mode = _mode;
    final webSearch = _webSearch;
    _modeSaveQueue = _modeSaveQueue.then((_) async {
      try {
        final prefs = await SharedPreferences.getInstance();
        if (mode == null) {
          await prefs.remove('cosmo_mode');
        } else {
          await prefs.setString('cosmo_mode', mode.id);
        }
        await prefs.setBool('cosmo_web_search', webSearch);
      } catch (_) {
        // The choice still applies to this conversation; it just will not
        // be remembered, and that is not worth an error over the composer.
      }
    });
  }

  /// What was said before, so the screen opens on the conversation the member
  /// left rather than on a fresh welcome bubble.
  /// Answers whether the read landed, so a caller does not draw a
  /// «محادثة فاضية» bubble over a read that actually failed.
  Future<bool> _loadHistory({String? conversationId, int? epoch}) async {
    if (_incognito) return false;
    final repository = widget.repository;
    if (repository == null) return false;
    final readEpoch = epoch ?? _conversationEpoch;
    try {
      final history =
          await repository.loadCosmoHistory(conversationId: conversationId);
      // The member moved to another conversation (or a fresh one) while
      // this read was in flight: what it found belongs to the old screen.
      if (!mounted || readEpoch != _conversationEpoch) return false;
      _historyLoadFailedForId = null;
      // A member who started talking while the read was in flight keeps
      // what they wrote — but the turn still belongs to this conversation.
      // Adopting its id (while no append has claimed another one) keeps the
      // reply from splitting the chat into a second conversation row.
      if (_sending || _messages.length > 1) {
        if (_conversationId.isEmpty && history.conversationId.isNotEmpty) {
          _conversationId = history.conversationId;
        }
        return true;
      }
      if (history.messages.isEmpty) {
        // An existing empty conversation is still the one to append to,
        // rather than orphaning it and creating another row.
        if (_conversationId.isEmpty && history.conversationId.isNotEmpty) {
          _conversationId = history.conversationId;
        }
        return true;
      }
      // The speaking index is a position in the list being replaced.
      _stopReadAloud();
      setState(() {
        _conversationId = history.conversationId;
        _messages
          ..clear()
          ..addAll(cosmoDropBlankMessages([
            for (final message in history.messages)
              CosmoMessage(
                fromUser: message.fromUser,
                text: message.text,
                attachmentName:
                    cosmoRestoredAttachmentName(message.metadata),
                quiz: cosmoRestoredQuizCard(message.metadata),
                file: cosmoRestoredAction<CosmoFileAction>(
                    message.metadata, 'cosmoFile'),
                image: cosmoRestoredAction<CosmoImageAction>(
                    message.metadata, 'cosmoImage'),
                questionPages:
                    cosmoRestoredAction<CosmoQuestionPagesAction>(
                        message.metadata, 'cosmoQuestionPages'),
              ),
          ]));
      });
      _scrollToEnd();
      return true;
    } catch (_) {
      if (!mounted || readEpoch != _conversationEpoch) return false;
      // Remember which conversation failed, so picking it again from
      // the list retries this read instead of being turned away.
      if (conversationId != null && conversationId.isNotEmpty) {
        _historyLoadFailedForId = conversationId;
      }
      // An empty screen would look like a conversation that was lost. Say that
      // the read failed instead.
      _say('مش قادرين نجيب المحادثة القديمة دلوقتي. جرّب تفتحها تاني من المحادثات.');
      return false;
    }
  }

  /// Writes what was just said where the site keeps it. A failure is said out
  /// loud: the words stay on this screen, and the member is told they did not
  /// reach their account, so nothing looks kept that is not.
  /// [conversationId]/[incognito] override the screen's current ones for a
  /// delayed result (a server quiz job) that belongs to the conversation it
  /// started in, even if the member has since opened another one. Such a
  /// write never adopts the returned id onto the conversation now on screen.
  Future<void> _persist(List<CosmoMessage> turn,
      {String? conversationId, bool? incognito}) {
    // Incognito keeps nothing: not in the account, not on the device.
    if (incognito ?? _incognito) return Future<void>.value();
    final repository = widget.repository;
    if (repository == null || turn.isEmpty) return Future<void>.value();
    // Where this turn belongs, captured now. A delayed append that lands
    // after the member opened another conversation must not adopt its
    // row onto the conversation now on screen, nor report its failure
    // over it — the next question would be written into the wrong chat.
    final epoch = _conversationEpoch;
    final queued = _persistQueue.then((_) async {
      // An explicit id is the turn's own row. A null one means «the
      // conversation this turn started in»: while still there, that is
      // the screen's current id (an earlier queued append may just have
      // claimed it); after a switch, it is the row an earlier append for
      // this same epoch claimed, or a fresh row — never the new chat's.
      final targetId = conversationId ??
          (epoch == _conversationEpoch
              ? _conversationId
              : (_persistedEpoch == epoch ? _persistedConversationId : ''));
      try {
        final saved = await repository.appendCosmoTurn(
          conversationId: targetId,
          messages: turn
              .map((message) => CosmoStoredMessage(
                  fromUser: message.fromUser,
                  text: message.text,
                  metadata: cosmoStoredMetadata(message)))
              .toList(growable: false),
        );
        if (saved.isNotEmpty) {
          _persistedEpoch = epoch;
          _persistedConversationId = saved;
          if (mounted &&
              conversationId == null &&
              epoch == _conversationEpoch) {
            _conversationId = saved;
          }
        }
      } catch (_) {
        if (mounted && conversationId == null && epoch == _conversationEpoch) {
          _say(
              'المحادثة مش محفوظة في حسابك دلوقتي. اللي على الشاشة هيفضل زي ما هو.');
        }
      }
    });
    // The queue itself never fails: one append's failure is reported
    // above and must not strand every later turn behind it.
    _persistQueue = queued.catchError((_) {});
    return queued;
  }

  @override
  void dispose() {
    if (_listening) _speech.cancel();
    // Leaving (or an account switch swapping the shell) ends the turn:
    // without this the request kept streaming into a dead screen, burning
    // quota, and a typewriter drain in flight never completed.
    _cancellation?.cancel();
    _readAloudGeneration += 1;
    _revealTimer?.cancel();
    final drain = _drainCompleter;
    _drainCompleter = null;
    if (drain != null && !drain.isCompleted) drain.complete();
    _revealedText.dispose();
    _playerCompleteSub?.cancel();
    _player?.dispose();
    _inputController.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  void _say(String message, {bool error = true}) {
    if (!mounted) return;
    setState(() {
      _note = message;
      _noteIsError = error;
    });
  }

  void _clearNote() {
    if (_note == null) return;
    setState(() => _note = null);
  }

  Future<void> _attach({bool imagesOnly = false}) async {
    if (_sending || _turnStarting || _picking) return;
    if (_attachments.length >= CosmoAttachments.maxCount) {
      _say('ملفان في الرسالة الواحدة كفاية. شيل واحد قبل ما تضيف التاني.');
      return;
    }
    setState(() => _picking = true);
    final epoch = _conversationEpoch;
    try {
      final picked = await CosmoAttachments.pick(imagesOnly: imagesOnly);
      if (picked == null || !mounted) return;
      // The member started another chat (or incognito) while the picker
      // was up: a file picked for the old conversation must not land in
      // the new one's composer.
      if (epoch != _conversationEpoch) return;
      final total =
          _attachments.fold<int>(0, (sum, item) => sum + item.sizeBytes) +
              picked.sizeBytes;
      if (total > CosmoAttachments.maxBytes) {
        _say(_attachments.isEmpty
            ? 'الملف أكبر من 10 ميجابايت. ارفع ملفًا أصغر.'
            : 'الملفان مع بعض أكبر من 10 ميجابايت. ارفع ملفًا أصغر.');
        return;
      }
      setState(() {
        _attachments.add(picked);
        _note = null;
      });
    } on CosmoAttachmentException catch (error) {
      if (mounted) _say(error.message);
    } finally {
      if (mounted) setState(() => _picking = false);
    }
  }

  void _removeAttachment(int index) {
    if (index < 0 || index >= _attachments.length) return;
    setState(() => _attachments.removeAt(index));
  }

  /// Ends dictation because the screen is moving on (switch, incognito,
  /// new chat), and invalidates any recognizer callback still in flight
  /// so its words cannot append to the next conversation's composer.
  void _stopDictation() {
    _dictationGeneration += 1;
    if (_listening) unawaited(_speech.stop());
    _listening = false;
    _interim = '';
  }

  Future<void> _toggleDictation() async {
    // Stopping a live session is always allowed; starting one is claimed
    // before the first platform round-trip so a double tap (or a tap while
    // send is stopping the mic) cannot start a second session.
    if (!_listening && (_dictationStarting || _turnStarting)) return;
    _dictationStarting = true;
    try {
      await _toggleDictationInner();
    } catch (_) {
      if (mounted) {
        setState(() {
          _listening = false;
          _interim = '';
        });
        _say('معلش، التفريغ الصوتي وقف. جرّب تاني.');
      }
    } finally {
      _dictationStarting = false;
    }
  }

  Future<void> _toggleDictationInner() async {
    if (_listening) {
      await _speech.stop();
      if (mounted) {
        setState(() {
          _listening = false;
          _interim = '';
        });
      }
      return;
    }
    if (_sending) return;
    final generation = ++_dictationGeneration;
    final available = await _speech.initialize(
      onStatus: (status) {
        if (!mounted || generation != _dictationGeneration) return;
        if (status == 'done' || status == 'notListening') {
          setState(() {
            _listening = false;
            _interim = '';
          });
        }
      },
      onError: (error) {
        if (!mounted || generation != _dictationGeneration) return;
        setState(() {
          _listening = false;
          _interim = '';
        });
        _say(_dictationMessage(error.errorMsg));
      },
    );
    if (!mounted || generation != _dictationGeneration) return;
    // A send started while the recognizer was warming up: starting to
    // listen now would run the microphone through the reply.
    if (_sending || _turnStarting) return;
    if (!available) {
      _say(
          'الإدخال الصوتي مش متاح على الجهاز ده. اتأكد إن إذن المايك مفتوح وجرّب تاني.');
      return;
    }
    final locale = await _dictationLocale();
    if (!mounted ||
        generation != _dictationGeneration ||
        _sending ||
        _turnStarting) {
      return;
    }
    setState(() {
      _listening = true;
      _interim = '';
      _note = null;
    });
    await _speech.listen(
      listenOptions: SpeechListenOptions(
        localeId: locale,
        listenFor: const Duration(seconds: 60),
        pauseFor: const Duration(seconds: 4),
        partialResults: true,
        cancelOnError: true,
      ),
      onResult: (result) {
        if (!mounted || generation != _dictationGeneration) return;
        final words = result.recognizedWords.trim();
        if (result.finalResult) {
          setState(() {
            _listening = false;
            _interim = '';
          });
          if (words.isNotEmpty) _appendDictation(words);
        } else if (words.isNotEmpty) {
          setState(() => _interim = words);
        }
      },
    );
  }

  /// Arabic first, because the app is Arabic first; the device's own locale is
  /// the fallback when no Arabic recognizer is installed.
  Future<String?> _dictationLocale() async {
    try {
      final locales = await _speech.locales();
      for (final wanted in ['ar-eg', 'ar_eg', 'ar-sa', 'ar']) {
        for (final locale in locales) {
          if (locale.localeId.toLowerCase() == wanted) return locale.localeId;
        }
      }
      for (final locale in locales) {
        if (locale.localeId.toLowerCase().startsWith('ar')) {
          return locale.localeId;
        }
      }
    } catch (_) {
      // No locale list: let the device decide.
    }
    return null;
  }

  String _dictationMessage(String code) {
    switch (code) {
      case 'error_no_match':
      case 'error_speech_timeout':
        return 'معلش، مسمعتش حاجة. دوس المايك واتكلم تاني.';
      case 'error_permission':
      case 'error_permission_or_restriction':
        return 'الإدخال الصوتي محتاج إذن المايك. افتحه من إعدادات التطبيق.';
      case 'error_network':
      case 'error_network_timeout':
        return 'التفريغ الصوتي محتاج إنترنت. جرّب تاني لما الاتصال يرجع.';
      default:
        return 'معلش، التفريغ الصوتي وقف. جرّب تاني.';
    }
  }

  void _appendDictation(String words) {
    final current = _inputController.text.trim();
    final next = current.isEmpty ? words : '$current $words';
    _inputController.value = TextEditingValue(
      text: next,
      selection: TextSelection.collapsed(offset: next.length),
    );
  }

  Future<void> _send() async {
    final prompt = _inputController.text.trim();
    if ((prompt.isEmpty && _attachments.isEmpty) ||
        _sending ||
        _turnStarting ||
        _picking) {
      return;
    }
    if (cosmoPromptTooLong(prompt)) {
      // Refused here, with the draft and files still in the composer:
      // the service's own refusal landed only after both were cleared,
      // and its «حاول تاني» could only resend the same over-long turn.
      _say('سؤالك طويل زيادة عن الحد المسموح. قصّره أو قسّمه على رسالتين.');
      return;
    }
    // Claimed before the first await: stopping the microphone takes a
    // platform round-trip, and a second tap inside it used to send the
    // same question twice, with stop able to cancel only the second copy.
    _turnStarting = true;
    try {
      if (_listening) {
        // A recognizer that will not stop cleanly must not swallow the
        // send: the words are already in the composer.
        _dictationGeneration += 1;
        try {
          await _speech.stop();
        } catch (_) {}
      }
      if (!mounted) return;
      // The composer stayed editable while the microphone stopped, so
      // what sends is what it holds now: words typed (or deleted) in
      // that window used to be silently wiped by the clear below while
      // the older snapshot went out.
      final latestPrompt = _inputController.text.trim();
      if (latestPrompt.isEmpty && _attachments.isEmpty) return;
      if (cosmoPromptTooLong(latestPrompt)) {
        _say('سؤالك طويل زيادة عن الحد المسموح. قصّره أو قسّمه على رسالتين.');
        return;
      }
      final sending = List<CosmoAttachment>.of(_attachments);
      final attachmentName = sending.isEmpty
          ? null
          : sending.map((attachment) => attachment.name).join(' + ');
      _inputController.clear();
      final userMessage = CosmoMessage(
        fromUser: true,
        text: latestPrompt.isEmpty
            ? 'مرفق: ${cosmoEscapeMarkdown(sending.first.name)}'
            : latestPrompt,
        attachmentName: attachmentName,
      );
      setState(() {
        _messages.add(userMessage);
        _attachments.clear();
      });
      await _sendTurn(
          prompt: latestPrompt, sending: sending, userMessage: userMessage);
    } finally {
      _turnStarting = false;
    }
  }

  /// «حاول تاني» on a failed turn: the same question and files go again;
  /// the question bubble is already on screen, so it is not added twice.
  Future<void> _retryFailed() async {
    final failed = _failedTurn;
    if (failed == null || _sending || _turnStarting) return;
    if (cosmoPromptTooLong(failed.prompt)) {
      _say('سؤالك طويل زيادة عن الحد المسموح. قصّره أو قسّمه على رسالتين.');
      return;
    }
    _turnStarting = true;
    try {
      setState(() => _failedTurn = null);
      await _sendTurn(
        prompt: failed.prompt,
        sending: failed.attachments,
        userMessage: failed.userMessage,
        // The failed turn already wrote the question to the account; the
        // retry must not write it a second time.
        userAlreadyPersisted: true,
        // And it travels under the same client id, so a turn that did
        // reach the server is de-duplicated there, not charged twice.
        clientMessageId: failed.clientMessageId,
      );
    } finally {
      _turnStarting = false;
    }
  }

  Future<void> _sendTurn({
    required String prompt,
    required List<CosmoAttachment> sending,
    required CosmoMessage userMessage,
    bool userAlreadyPersisted = false,
    String? clientMessageId,
  }) async {
    final turnClientMessageId = clientMessageId ??
        cosmoClientMessageId(
            millis: DateTime.now().millisecondsSinceEpoch,
            sequence: ++_turnSequence);
    setState(() {
      _sending = true;
      _listening = false;
      _interim = '';
      _note = null;
      // A fresh question supersedes an older failed turn: its «حاول تاني»
      // must not reappear after this turn and resend the old question out
      // of order. (Retry clears it itself before calling here.)
      _failedTurn = null;
      _streamingText = '';
      _revealedText.value = '';
      _replyArrived = false;
      _stage = sending.isEmpty ? CosmoStage.thinking : CosmoStage.reading;
    });
    _scrollToEnd();
    final cancellation = CosmoCancellation();
    _cancellation = cancellation;
    try {
      // The newest twelve turns before this question. take(20) sent the
      // OLDEST messages forever in a long chat, current question included,
      // so Cosmo answered from the start of the conversation, not its end.
      final prior = _messages
          .where((m) => !identical(m, userMessage) && !m.isError)
          .toList();
      final history = prior
          .skip(prior.length > 12 ? prior.length - 12 : 0)
          .map((message) => {
                'role': message.fromUser ? 'user' : 'model',
                'text': message.text
              })
          .toList(growable: false);
      final reply = await _ai.askRichStreaming(prompt,
          history: history,
          conversationId:
              _incognito || _conversationId.isEmpty ? null : _conversationId,
          clientMessageId: turnClientMessageId,
          attachments: sending,
          cancellation: cancellation,
          options: CosmoChatOptions(
              mode: _mode, webSearch: _webSearch, incognito: _incognito),
          onPartial: _onStreamPartial);
      if (!mounted) return;
      // Stop was tapped and the reply raced in anyway: honour the stop
      // instead of keeping an answer the member just refused.
      if (cancellation.isCancelled) {
        throw const CosmoCancelledException();
      }
      // An empty reply with nothing attached is a failure, not an answer:
      // keeping it drew a blank bubble and saved an empty turn. The catch
      // below offers «حاول تاني» for it like any other failed turn.
      if (reply.text.trim().isEmpty && reply.action == null) {
        throw const MobileSessionException(
            'Cosmo مش متاح حاليًا. حاول تاني بعد شوية.');
      }
      // The kept text is the reply exactly; the reveal finishes walking
      // through it before the bubble gains its actions (copy, PDF, read
      // aloud), so nothing offers to save half an answer.
      setState(() {
        _replyArrived = true;
        _streamingText = reply.text;
        _stage = CosmoStage.writing;
      });
      _startReveal();
      await _waitForDrain();
      if (!mounted) return;
      final answerMessage = CosmoMessage(
        fromUser: false,
        text: reply.text,
        file: reply.action is CosmoFileAction
            ? reply.action as CosmoFileAction
            : null,
        image: reply.action is CosmoImageAction
            ? reply.action as CosmoImageAction
            : null,
        questionPages: reply.action is CosmoQuestionPagesAction
            ? reply.action as CosmoQuestionPagesAction
            : null,
      );
      // A blank reply carrying only a quiz/navigate action keeps no
      // bubble and saves no empty turn; the action below still runs.
      final keepsBubble = cosmoReplyKeepsBubble(reply.text, reply.action);
      setState(() {
        if (keepsBubble) _messages.add(answerMessage);
        _streamingText = '';
        _revealedText.value = '';
      });
      await _persist([
        if (!userAlreadyPersisted) userMessage,
        if (keepsBubble) answerMessage,
      ]);
      // What the reply asks the screen to do next runs in its own
      // guard: the answer above already landed and was kept, so a
      // studio sheet or a navigation that throws here must not fall
      // into the turn's failure path — that added an error bubble
      // after a good answer and offered «حاول تاني», which would
      // resend (and re-charge) a question already answered.
      try {
        // The worker detected a quiz request: the studio opens with its
        // settings, the web chat's generate_quiz door.
        if (reply.action is CosmoQuizAction && mounted) {
          final quizAction = reply.action as CosmoQuizAction;
          if (quizAction.jobId.isNotEmpty) {
            // The server already made this job: follow it, do not start
            // another. Not awaited: polling can run for minutes, and the
            // member must be able to keep talking (or switch chats) while
            // it does — the job lands back in this conversation by epoch.
            unawaited(_followServerQuizJob(quizAction));
          } else {
            await _openQuizStudio(quizAction,
                attachment: sending.isEmpty ? null : sending.first);
          }
        }
        // The worker attaches the quiz or page it opened. Only the words
        // used to be kept, so «تم فتح اختبار ...» arrived with nothing
        // opening on screen: the claim stood and the work behind it
        // never reached the member.
        final target = reply.action;
        if (target is CosmoNavigateAction && mounted) {
          await _followCosmoTarget(target);
        }
      } catch (_) {
        if (mounted) {
          _say('الرد وصل، بس تعذر فتح اللي طلبه Cosmo دلوقتي.');
        }
      }
    } on CosmoCancelledException {
      if (!mounted) return;
      final partial = _streamingText.trim();
      if (partial.isNotEmpty) {
        // Stopped mid-answer: what already arrived stays, marked as stopped
        // the way the web chat marks it, and is kept with the question.
        final stoppedMessage = CosmoMessage(
          fromUser: false,
          text: '$partial\n\n*(تم إيقاف التوليد بواسطة المستخدم)*',
        );
        setState(() {
          _messages.add(stoppedMessage);
          _streamingText = '';
          _revealedText.value = '';
        });
        await _persist(userAlreadyPersisted
            ? [stoppedMessage]
            : [userMessage, stoppedMessage]);
      } else {
        // Stopped before any words: no error bubble, the question stays.
        setState(() {
          _note = 'وقفت الرد.';
          _noteIsError = false;
        });
      }
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _streamingText = '';
        _revealedText.value = '';
        _failedTurn = (
          prompt: prompt,
          attachments: sending,
          userMessage: userMessage,
          clientMessageId: turnClientMessageId
        );
        _messages.add(CosmoMessage(
          fromUser: false,
          isError: true,
          // Only the service's own Arabic refusals reach the bubble. A raw
          // platform or provider exception used to land here verbatim, in
          // English, in front of a member who cannot act on it.
          text: error is MobileSessionException
              ? error.message.replaceFirst(
              'تعذر تشغيل Cosmo الآن. حاول مرة أخرى.',
                  'Cosmo مش متاح حاليًا.')
              : 'Cosmo مش متاح حاليًا. حاول تاني بعد شوية.',
        ));
      });
      // The question is worth keeping even when the answer never came; the
      // failure bubble above is this screen's, not the conversation's.
      if (!userAlreadyPersisted) await _persist([userMessage]);
    } finally {
      _revealTimer?.cancel();
      _revealTimer = null;
      _cancellation = null;
      if (mounted) {
        setState(() {
          _sending = false;
          _stage = CosmoStage.idle;
        });
        _scrollToEnd();
      }
    }
  }

  /// More of the reply landed. The stage becomes writing on the first
  /// words, the reveal starts walking, and the list follows only while the
  /// member is already near the end — scrolling up to read is not fought.
  void _onStreamPartial(String fullTextSoFar) {
    if (!mounted || _replyArrived) return;
    final nearEnd = !_scrollController.hasClients ||
        _scrollController.position.maxScrollExtent -
                _scrollController.position.pixels <
            240;
    // No setState per delta: the words themselves reach the screen through
    // the reveal notifier, so only the first partial — the stage actually
    // changing — rebuilds anything beyond the streaming bubble.
    _streamingText = fullTextSoFar;
    // Words still landing after stop was tapped are kept for the stopped
    // partial, but they must not flip the stage back to «بيكتب الرد».
    if (_stage != CosmoStage.writing && _stage != CosmoStage.stopping) {
      setState(() => _stage = CosmoStage.writing);
    }
    _startReveal();
    if (nearEnd) _followStreamingEnd();
  }

  /// The web typewriter's pace: a character every 14ms, catching up faster
  /// the further behind it falls, so a long reply still finishes. The tick
  /// itself is coarser (50ms) and reveals
  /// proportionally more per tick, with the fraction carried over, so the
  /// walk and the drain take the same time as before. Reduced motion shows
  /// the words as they land, with no walk at all.
  void _startReveal() {
    if (_revealTimer != null) return;
    if (MediaQuery.disableAnimationsOf(context)) {
      _revealedText.value = _streamingText;
      _completeDrainIfCaughtUp();
      return;
    }
    _revealCredit = 0;
    _revealTimer = Timer.periodic(const Duration(milliseconds: 50), (_) {
      if (!mounted) return;
      final target = _streamingText.length;
      if (_revealedLength >= target) {
        _revealCredit = 0;
        _completeDrainIfCaughtUp();
        return;
      }
      final lag = target - _revealedLength;
      final per14ms = lag > 600
          ? 5
          : lag > 300
              ? 3
              : lag > 120
                  ? 2
                  : 1;
      _revealCredit += per14ms * 50 / 14;
      final advance = _revealCredit.floor();
      _revealCredit -= advance;
      var next = _revealedLength + advance;
      if (next >= target) {
        next = target;
        _revealCredit = 0;
      }
      // Never split a surrogate pair: half an emoji is a broken glyph.
      if (next < target) {
        final unit = _streamingText.codeUnitAt(next);
        if (unit >= 0xDC00 && unit <= 0xDFFF) next += 1;
      }
      _revealedText.value = _streamingText.substring(0, next);
      _completeDrainIfCaughtUp();
    });
  }

  void _completeDrainIfCaughtUp() {
    if (!_replyArrived || _revealedLength < _streamingText.length) return;
    _revealTimer?.cancel();
    _revealTimer = null;
    final completer = _drainCompleter;
    _drainCompleter = null;
    completer?.complete();
  }

  Future<void> _waitForDrain() {
    if (_revealedLength >= _streamingText.length) return Future.value();
    _drainCompleter = Completer<void>();
    return _drainCompleter!.future;
  }

  void _stop() {
    if (_replyArrived) {
      // The answer is already here; stop only skips the typewriter walk.
      _revealedText.value = _streamingText;
      _completeDrainIfCaughtUp();
      return;
    }
    final cancellation = _cancellation;
    if (cancellation == null) return;
    cancellation.cancel();
    if (mounted) setState(() => _stage = CosmoStage.stopping);
  }

  void _scrollToEnd() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scrollController.hasClients) {
        _scrollController.animateTo(
          _scrollController.position.maxScrollExtent,
          duration: QsMotion.route,
          curve: QsMotion.easeEnter,
        );
      }
    });
  }

  /// Following a streaming reply: one jump after the frame, at most once
  /// per frame however many deltas landed in it. Restarting a 280ms
  /// animateTo on every delta kept the list perpetually easing toward a
  /// target that had already moved; a jump to the end reads the same
  /// while words are arriving this fast.
  void _followStreamingEnd() {
    if (_streamScrollScheduled) return;
    _streamScrollScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _streamScrollScheduled = false;
      if (!mounted || !_scrollController.hasClients) return;
      final position = _scrollController.position;
      if (position.pixels < position.maxScrollExtent) {
        _scrollController.jumpTo(position.maxScrollExtent);
      }
    });
  }

  /// Stops any read-aloud and forgets which bubble it belonged to: the
  /// speaking index is a position in this conversation's list, and it must
  /// not point at a different answer after a switch.
  void _stopReadAloud() {
    _readAloudGeneration += 1;
    _speakingIndex = -1;
    final player = _player;
    if (player != null) unawaited(player.stop());
  }

  /// The conversation list: open another, start fresh, rename/archive/
  /// delete/search — all against the same server rows the site keeps.
  Future<void> _openConversations() async {
    if (_incognito) {
      _say('اقفل المحادثة المؤقتة الأول عشان تفتح محادثاتك المحفوظة.');
      return;
    }
    if (_sending || _turnStarting) {
      // Switching mid-reply used to land the answer — and its saved turn —
      // in whichever conversation was opened next.
      _say('استنى الرد يخلص أو وقّفه قبل ما تبدّل المحادثة.');
      return;
    }
    final repository = widget.repository;
    if (repository == null) {
      _say('المحادثات المحفوظة محتاجة تسجيل الدخول الأول.');
      return;
    }
    // One list at a time, held through the picked conversation's read:
    // a double tap stacked two sheets, and a second switch mid-read
    // raced the first one's epoch.
    if (!_conversationsGate.claim()) return;
    try {
      await _openConversationsInner(repository);
    } finally {
      _conversationsGate.release();
    }
  }

  Future<void> _openConversationsInner(
      QuizSpaceRepository repository) async {
    final picked = await () async {
      try {
        return await showCosmoConversations(
          context,
          repository: repository,
          currentId: _conversationId,
          onNew: _newConversation,
          onCurrentDeleted: _resetAfterCurrentDeleted,
        );
      } catch (_) {
        if (mounted) _say('تعذر فتح المحادثات المحفوظة دلوقتي. حاول تاني.');
        return null;
      }
    }();
    if (picked == null ||
        !mounted ||
        !cosmoCanReselectConversation(
          pickedId: picked.id,
          currentId: _conversationId,
          loadFailedForId: _historyLoadFailedForId,
        )) {
      return;
    }
    _stopReadAloud();
    _stopDictation();
    final epoch = ++_conversationEpoch;
    setState(() {
      _conversationId = picked.id;
      _attachments.clear();
      _messages.clear();
      // A failed turn belongs to the conversation it failed in; its retry
      // must not resend the question into the one just opened.
      _failedTurn = null;
      _note = null;
    });
    final loaded =
        await _loadHistory(conversationId: picked.id, epoch: epoch);
    if (!mounted || epoch != _conversationEpoch) return;
    // Only a read that landed may call this conversation empty; a failed
    // read already said so, and an «empty» bubble over it would claim
    // the member's words are gone.
    if (loaded && _messages.isEmpty) {
      setState(() {
        _messages.add(const CosmoMessage(
            fromUser: false,
            text: 'دي محادثة فاضية لسه. اسألني أي حاجة وهنبدأ من هنا.'));
      });
    }
  }

  /// The conversation on screen was deleted from the list sheet: the screen
  /// must not keep writing into a row that no longer exists, so it falls
  /// back to a fresh welcome and the next turn starts a new row on append.
  void _resetAfterCurrentDeleted() {
    if (!mounted) return;
    _stopReadAloud();
    _stopDictation();
    _conversationEpoch += 1;
    _historyLoadFailedForId = null;
    setState(() {
      _conversationId = '';
      _attachments.clear();
      _messages
        ..clear()
        ..add(const CosmoMessage(
            fromUser: false,
            text:
                'أهلًا بيك! أنا Cosmo. اسألني في سؤال دراسي أو اطلب شرحًا خطوة بخطوة.'));
      _failedTurn = null;
      _note = null;
    });
  }

  Future<void> _newConversation() async {
    if (_sending || _turnStarting) {
      _say('استنى الرد يخلص أو وقّفه قبل ما تبدأ محادثة جديدة.');
      return;
    }
    if (_newChatStarting) return;
    _newChatStarting = true;
    try {
      await _newConversationInner();
    } finally {
      _newChatStarting = false;
    }
  }

  Future<void> _newConversationInner() async {
    final repository = widget.repository;
    _stopReadAloud();
    _stopDictation();
    final epoch = ++_conversationEpoch;
    _historyLoadFailedForId = null;
    setState(() {
      _conversationId = '';
      _attachments.clear();
      _messages
        ..clear()
        ..add(const CosmoMessage(
            fromUser: false,
            text:
                'أهلًا بيك! أنا Cosmo. اسألني في سؤال دراسي أو اطلب شرحًا خطوة بخطوة.'));
      _failedTurn = null;
      _note = null;
    });
    // A fresh incognito chat is just a blank screen: creating a server
    // conversation row for it would keep exactly what incognito promises
    // not to keep.
    if (repository == null || _incognito) return;
    try {
      final created = await repository.createCosmoConversation();
      if (!mounted || epoch != _conversationEpoch) return;
      // Adopt the created row only while the fresh chat is still untouched.
      // If the member already sent the first question, that turn's append
      // owns the conversation id; overwriting it here with the still-empty
      // created row would split one chat across two conversations.
      if (_conversationId.isEmpty &&
          !_sending &&
          !_turnStarting &&
          _messages.length <= 1) {
      _conversationId = created.id;
      }
    } catch (_) {
      // The chat still works; the first turn creates the row on append,
      // the way it always did. Say nothing over a fresh welcome.
    }
  }

  Future<void> _openMemory() async {
    final repository = widget.repository;
    if (repository == null) {
      _say('ذاكرة Cosmo محتاجة تسجيل الدخول الأول.');
      return;
    }
    if (!_memoryGate.claim()) return;
    try {
      await showCosmoMemory(context, repository: repository);
    } catch (_) {
      if (mounted) _say('تعذر فتح ذاكرة Cosmo دلوقتي. حاول تاني.');
    } finally {
      _memoryGate.release();
    }
  }

  /// Quiz studio from chat: settings sheet, then generation through the
  /// creator's own worker door (or extraction when a document is attached
  /// and the request is literal), landing in the editable creator.
  /// Follows a quiz job the server created for this turn and puts the
  /// finished quiz in the chat by itself. The job lives on the worker, so
  /// closing the app or switching to the web still gets the quiz; if it runs
  /// long or fails, the member is told and the retry follows the same job.
  Future<void> _followServerQuizJob(CosmoQuizAction request) async {
    final jobId = request.jobId;
    final repository = widget.repository;
    if (jobId.isEmpty || repository == null) return;
    if (!_followingQuizJobs.add(jobId)) return;
    try {
      await _followServerQuizJobInner(request, repository);
    } finally {
      _followingQuizJobs.remove(jobId);
    }
  }

  Future<void> _followServerQuizJobInner(
      CosmoQuizAction request, QuizSpaceRepository repository) async {
    final jobId = request.jobId;
    // Where this job belongs, captured now: it may finish minutes later,
    // after the member opened another conversation. Its card and its saved
    // turn go to this conversation, never to whichever is on screen then.
    // Concurrent jobs are followed independently — a second quiz request
    // used to be dropped silently while the first was still polling.
    final epoch = _conversationEpoch;
    final conversationId = _conversationId;
    final incognito = _incognito;
    bool sameConversation() => mounted && epoch == _conversationEpoch;
    setState(() {
      _note = 'السيرفر بيولّد الاختبار...';
      _noteIsError = false;
    });
    final service = ExtractionService(repository: repository);
    final deadline = DateTime.now().add(const Duration(minutes: 6));
    ExtractionJob? finished;
    var failed = false;
    while (DateTime.now().isBefore(deadline)) {
      await Future<void>.delayed(const Duration(seconds: 3));
      if (!mounted) return;
      try {
        final job = await service.fetchJob(jobId);
        final message = (job.message ?? '').trim();
        if (message.isNotEmpty && sameConversation()) {
          setState(() {
            _note = message;
            _noteIsError = false;
          });
        }
        if (job.status == 'complete') {
          // «Complete» with no questions is not a quiz to open: it takes
          // the failure path instead of a card promising 0 questions.
          if (job.questions.isEmpty) {
            failed = true;
          } else {
            finished = job;
          }
          break;
        }
        if (cosmoQuizJobFailed(job.status)) {
          failed = true;
          break;
        }
      } catch (_) {
        // A dropped poll is not a failed job: the worker keeps going.
      }
    }
    if (!mounted) return;
    if (finished != null) {
      final title = (finished.title ?? '').trim();
      final card = CosmoQuizCardData(
        id: 'quiz-$jobId',
        title: title.isEmpty ? request.topic : title,
        questionCount: finished.questions.length,
        difficulty: request.difficulty,
      );
      final message = CosmoMessage(
        fromUser: false,
        text:
            'تم إنشاء الاختبار **${cosmoEscapeMarkdown(card.title)}** (${card.questionCount} سؤال). تقدر تبدأه من الكارت.',
        quiz: card,
      );
      if (sameConversation()) {
        setState(() {
          _messages.add(message);
          _note = null;
          _noteIsError = false;
        });
      }
      await _persist([message],
          // An empty captured id means the turn's own append had not
          // claimed a row yet; while still in that conversation, the
          // screen's current id is the right one.
          conversationId:
              conversationId.isEmpty && sameConversation() ? null : conversationId,
          incognito: incognito);
    } else {
      final message = CosmoMessage(
        fromUser: false,
        text: failed
            ? 'الاختبار مش اتولّد هذه المرة. محاولاتك ما اتخصمش تاني، جرّب تطلب الاختبار مرة أخرى.'
            : 'الاختبار اتأخر في الوصول. الاختبار محفوظ في اختباراتك، وهتلاقيه هناك لو ما ظهرش هنا.',
      );
      if (sameConversation()) {
        setState(() {
          _messages.add(message);
          _note = null;
          _noteIsError = failed;
        });
      }
      await _persist([message],
          // An empty captured id means the turn's own append had not
          // claimed a row yet; while still in that conversation, the
          // screen's current id is the right one.
          conversationId:
              conversationId.isEmpty && sameConversation() ? null : conversationId,
          incognito: incognito);
    }
  }

  Future<void> _openQuizById(String quizId) async {
    final repository = widget.repository;
    if (repository == null) return;
    // Held while the quiz is open: a double tap on «ابدأ الاختبار»
    // stacked two solve screens for the same quiz.
    if (!_quizOpenGate.claim()) return;
    try {
      await Navigator.of(context).push(MaterialPageRoute<void>(
        builder: (_) =>
            QuizSolveScreen(repository: repository, quizId: quizId),
      ));
    } catch (_) {
      if (mounted) _say('تعذر فتح الاختبار دلوقتي. حاول تاني.');
    } finally {
      _quizOpenGate.release();
    }
  }

  Future<void> _openQuizStudio(CosmoQuizAction request,
      {CosmoAttachment? attachment}) async {
    if (_studioBusy || _studioOpening) return;
    _studioOpening = true;
    CosmoQuizStudioSettings? settings;
    try {
      settings = await showCosmoQuizStudio(
        context,
        request: request,
        attachmentName: attachment?.name,
      );
    } catch (_) {
      if (mounted) _say('تعذر فتح استوديو الاختبار دلوقتي. حاول تاني.');
      return;
    } finally {
      // A sheet that threw used to leave this latched, and the studio
      // never opened again for the life of the screen.
      _studioOpening = false;
    }
    if (settings == null || !mounted) return;
    final repository = widget.repository;
    if (repository == null) {
      _say('إنشاء الاختبار محتاج تسجيل الدخول الأول.');
      return;
    }
    // Literal extraction from an attached document goes through the
    // creator's own extraction, byte for byte.
    if (settings.mode == 'extract' &&
        attachment != null &&
        !attachment.isImage) {
      Uint8List bytes;
      try {
        bytes = base64Decode(attachment.data);
      } catch (_) {
        _say('تعذر قراءة الملف المرفق. ارفعه تاني من صفحة إنشاء الاختبار.');
        return;
      }
      await Navigator.of(context).push(QsRoute(
        builder: (_) => QuizCreatorScreen(
          repository: repository,
          initialDocument: (name: attachment.name, bytes: bytes),
        ),
      ));
      return;
    }
    setState(() {
      _studioBusy = true;
      _note = 'بنولّد الاختبار دلوقتي…';
      _noteIsError = false;
    });
    try {
      final ai = _ai;
      final generator = ai is MobileAiService ? ai : MobileAiService();
      final count = settings.amount == 0 ? 10 : settings.amount;
      final result = await generator.generateFromTopic(
        topic: '${settings.topic}\n${settings.focusInstruction}',
        count: count,
        difficulty: settings.difficulty,
        types: settings.types,
      );
      if (!mounted) return;
      setState(() {
        _studioBusy = false;
        _note = null;
      });
      await Navigator.of(context).push(QsRoute(
        builder: (_) => QuizCreatorScreen(
          repository: repository,
          initialGenerated: result,
          initialGeneratedLabel: 'استوديو Cosmo',
        ),
      ));
    } catch (error) {
      if (!mounted) return;
      setState(() => _studioBusy = false);
      _say(error is MobileSessionException
          ? error.message
          : 'تعذر توليد الاختبار دلوقتي. حاول مرة أخرى.');
    }
  }

  /// Runs the navigation the worker attached to a reply. An opened quiz is
  /// really opened; a page Cosmo named is the page that appears. When the app
  /// cannot take the member there, it says so instead of leaving the claim.
  Future<void> _followCosmoTarget(CosmoNavigateAction target) async {
    if (target.kind == 'quiz') {
      final repository = widget.repository;
      if (repository == null) {
        _say('فتح الاختبار محتاج تسجيل الدخول الأول.');
        return;
      }
      await Navigator.of(context).push(QsRoute(
        builder: (_) =>
            QuizSolveScreen(repository: repository, quizId: target.value),
      ));
      return;
    }
    if (target.kind == 'whiteboard') {
      final opened = widget.onNavigate?.call('whiteboard') ?? false;
      if (!opened) _say('السبورة مش متاحة من هنا دلوقتي.');
      return;
    }
    final opened = widget.onNavigate?.call(target.value) ?? false;
    if (!opened) _say('الصفحة دي مش موجودة في التطبيق دلوقتي.');
  }

  void _openStudioFromToolbar() {
    if (_sending || _turnStarting) {
      // A studio opened by hand mid-reply held the latch the reply's
      // own quiz request then hit, silently dropping that request.
      _say('استنى الرد يخلص أو وقّفه قبل ما تفتح استوديو الاختبار.');
      return;
    }
    final typed = _inputController.text.trim();
    final parsed = typed.isEmpty ? null : parseCosmoQuizRequest(typed);
    _openQuizStudio(
      parsed ??
          CosmoQuizAction(
            topic: typed.isEmpty ? 'المحتوى التعليمي' : typed,
            amount: 0,
            difficulty: 'متوسط',
            mode: 'generate',
          ),
      attachment: _attachments.isEmpty ? null : _attachments.first,
    );
  }

  /// Read one answer aloud through the worker TTS route; tapping again
  /// stops. A plan refusal is said, never silent.
  Future<void> _toggleReadAloud(int index, String text) async {
    if (_speakingIndex == index) {
      // Invalidate any synthesis still in flight for this answer, so
      // stopping and immediately restarting cannot play the older clip.
      final generation = ++_readAloudGeneration;
      await _player?.stop();
      // A newer tap during the stop supersedes this one; clearing its
      // index here made its clip discard itself (see
      // [cosmoStopMayClearSpeaking]).
      if (mounted &&
          cosmoStopMayClearSpeaking(
            capturedGeneration: generation,
            currentGeneration: _readAloudGeneration,
            speakingIndex: _speakingIndex,
            index: index,
          )) {
        setState(() => _speakingIndex = -1);
      }
      return;
    }
    final ai = _ai;
    final service = ai is MobileAiService ? ai : null;
    if (service == null) {
      _say('القراءة الصوتية مش متاحة في النسخة دي.');
      return;
    }
    final generation = ++_readAloudGeneration;
    setState(() => _speakingIndex = index);
    try {
      final bytes = await service.readAloud(text);
      if (bytes.isEmpty) {
        throw const MobileSessionException(
            'تعذر تشغيل القراءة الصوتية دلوقتي.');
      }
      if (!mounted ||
          generation != _readAloudGeneration ||
          _speakingIndex != index) {
        return;
      }
      _player ??= AudioPlayer();
      await _player!.stop();
      if (!mounted || generation != _readAloudGeneration) return;
      // One completion listener at a time, attached before play starts: a
      // short clip could finish before a listener added afterwards, and
      // the button would stay on «إيقاف القراءة» for a clip already over.
      await _playerCompleteSub?.cancel();
      // Stopped or switched while the old listener was being cancelled:
      // this clip must not start over the newer choice.
      if (!mounted || generation != _readAloudGeneration) return;
      _playerCompleteSub = _player!.onPlayerComplete.listen((_) {
        if (mounted &&
            generation == _readAloudGeneration &&
            _speakingIndex == index) {
          setState(() => _speakingIndex = -1);
        }
      });
      await _player!.play(BytesSource(Uint8List.fromList(bytes)));
      // Stop landed while playback was starting: honour it, so no clip
      // plays with its button already back on «اقرأ الرد بصوت».
      if (generation != _readAloudGeneration) {
        await _player?.stop();
        return;
      }
      if (text.length > 1200 && mounted && generation == _readAloudGeneration) {
        _say('بنقرأ أول جزء من الرد، لأنه طويل.', error: false);
      }
    } catch (error) {
      if (!mounted || generation != _readAloudGeneration) return;
      // Playback may have started before it threw; a clip playing with
      // its button already reset cannot be stopped from the bubble.
      unawaited(_player?.stop() ?? Future<void>.value());
      setState(() => _speakingIndex = -1);
      _say(error is MobileSessionException
          ? error.message
          : 'تعذر تشغيل القراءة الصوتية دلوقتي.');
    }
  }

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: CosmoView(
        messages: _messages,
        onOpenQuiz: _openQuizById,
        sending: _sending,
        stage: _stage,
        streamingTextListenable: _revealedText,
        onRetry: _failedTurn == null || _sending ? null : _retryFailed,
        onStop: _sending ? _stop : null,
        inputController: _inputController,
        scrollController: _scrollController,
        onSend: _send,
        attachments: _attachments,
        pickingAttachment: _picking,
        listening: _listening,
        interim: _interim,
        note: _note,
        noteIsError: _noteIsError,
        onAttach: _attach,
        onPickImages: () => _attach(imagesOnly: true),
        onRemoveAttachment: _removeAttachment,
        onMic: _toggleDictation,
        onDismissNote: _clearNote,
        mode: _mode,
        webSearch: _webSearch,
        onModeChanged: _setMode,
        onWebSearchChanged: _setWebSearch,
        incognito: _incognito,
        onIncognitoChanged: _sending || _turnStarting ? null : _setIncognito,
        onConversations: _openConversations,
        onNewChat: _newConversation,
        onMemory: _openMemory,
        onQuizStudio: _studioBusy ? null : _openStudioFromToolbar,
        speakingIndex: _speakingIndex,
        onReadAloud: _toggleReadAloud,
        onMenu: widget.onMenu,
        onSearch: widget.onSearch,
        planLabel: widget.planLabel,
        onUpgrade: widget.onUpgrade,
        loadMemoryEnabled: widget.repository == null
            ? null
            : () async => (await widget.repository!
                    .loadCosmoMemorySettings())
                .enabled,
        saveMemoryEnabled: widget.repository == null
            ? null
            : (value) async => (await widget.repository!
                    .saveCosmoMemorySettings(
                        (await widget.repository!.loadCosmoMemorySettings())
                            .copyWith(enabled: value)))
                .enabled,
      ),
    );
  }
}

/// Pure chat view, renderable without the AI service for capture tests.
/// What the screen is doing while a reply is on its way. Only what the app
/// actually knows: the file is being read, the question is with Cosmo, the
/// answer is being drawn. Nothing here claims a server stage it cannot see.
enum CosmoStage { idle, reading, thinking, writing, stopping }

/// One working-step chip's state. Stopping claims nothing done or in
/// hand: the stage it interrupted is no longer known here, and ranking
/// `stopping` after `writing` checked every chip — «بيكتب الرد» marked
/// complete on a reply stopped before a word arrived.
enum CosmoStepState { pending, current, done }

CosmoStepState cosmoStepState({
  required CosmoStage stage,
  required CosmoStage step,
}) {
  const order = [CosmoStage.reading, CosmoStage.thinking, CosmoStage.writing];
  final now = order.indexOf(stage);
  final target = order.indexOf(step);
  if (now < 0 || target < 0) return CosmoStepState.pending;
  if (now > target) return CosmoStepState.done;
  if (now == target) return CosmoStepState.current;
  return CosmoStepState.pending;
}

class CosmoView extends StatefulWidget {
  const CosmoView({
    super.key,
    required this.messages,
    required this.sending,
    this.onOpenQuiz,
    this.stage = CosmoStage.idle,
    this.streamingText = '',
    this.streamingTextListenable,
    this.onRetry,
    this.onStop,
    required this.inputController,
    required this.onSend,
    this.scrollController,
    this.attachments = const [],
    this.pickingAttachment = false,
    this.listening = false,
    this.interim = '',
    this.note,
    this.noteIsError = false,
    this.onAttach,
    this.onPickImages,
    this.onRemoveAttachment,
    this.onMic,
    this.onDismissNote,
    this.mode,
    this.webSearch = false,
    this.onModeChanged,
    this.onWebSearchChanged,
    this.incognito = false,
    this.onIncognitoChanged,
    this.onConversations,
    this.onNewChat,
    this.onMemory,
    this.onQuizStudio,
    this.speakingIndex = -1,
    this.onReadAloud,
    this.onMenu,
    this.onSearch,
    this.planLabel,
    this.onUpgrade,
    this.loadMemoryEnabled,
    this.saveMemoryEnabled,
  });

  final List<CosmoMessage> messages;
  final bool sending;
  final CosmoStage stage;

  /// The part of the reply the typewriter has shown so far. Non-empty
  /// replaces the working bubble with the answer being written.
  final String streamingText;

  /// The same revealed text as a listenable, for the live screen: only the
  /// streaming bubble rebuilds as it grows, not the whole conversation.
  /// Takes precedence over [streamingText] when given.
  final ValueListenable<String>? streamingTextListenable;

  /// Resends the failed turn. Stands only while a failure is waiting.
  final Future<void> Function()? onRetry;
  final VoidCallback? onStop;

  /// Opens a quiz the server built for a turn.
  final void Function(String quizId)? onOpenQuiz;
  final TextEditingController inputController;
  final Future<void> Function() onSend;
  final ScrollController? scrollController;
  final List<CosmoAttachment> attachments;
  final bool pickingAttachment;
  final bool listening;

  /// What the recognizer is hearing right now, shown before it is committed
  /// to the composer.
  final String interim;
  final String? note;
  final bool noteIsError;
  final Future<void> Function()? onAttach;

  /// The same picker, filtered to pictures — the «الصور» row in the plus
  /// menu. There is no camera path in the app to point a camera row at.
  final Future<void> Function()? onPickImages;
  final ValueChanged<int>? onRemoveAttachment;
  final Future<void> Function()? onMic;
  final VoidCallback? onDismissNote;

  /// The mode row over the composer. The bar only stands when the screen
  /// wires the callbacks, so a capture of the plain chat stays plain.
  final CosmoMode? mode;
  final bool webSearch;
  final ValueChanged<CosmoMode?>? onModeChanged;
  final ValueChanged<bool>? onWebSearchChanged;

  /// «محادثة مؤقتة»: the toggle under the composer. It only stands when
  /// wired, like the mode bar.
  final bool incognito;
  final ValueChanged<bool>? onIncognitoChanged;

  /// The depth toolbar over the messages: conversation list, new chat,
  /// memory, quiz studio. It only stands when wired, so a capture of the
  /// plain chat stays plain.
  final VoidCallback? onConversations;
  final VoidCallback? onNewChat;
  final VoidCallback? onMemory;
  final VoidCallback? onQuizStudio;

  /// Which answer is being read aloud, -1 for none.
  final int speakingIndex;
  final void Function(int index, String text)? onReadAloud;

  /// The shell's drawer and search, and the plan pill's two words.
  final VoidCallback? onMenu;
  final VoidCallback? onSearch;
  final String? planLabel;
  final VoidCallback? onUpgrade;

  /// Cosmo's memory switch for the More sheet: read and written through the
  /// account's own settings. Null where there is no repository.
  final Future<bool> Function()? loadMemoryEnabled;
  final Future<bool> Function(bool value)? saveMemoryEnabled;

  @override
  State<CosmoView> createState() => _CosmoViewState();
}

class _CosmoViewState extends State<CosmoView> {
  final FocusNode _composerFocus = FocusNode();

  /// The «+» menu, anchored above the composer (Youssef, 2026-12-27).
  final GlobalKey _plusKey = GlobalKey();

  /// Opens the composer's «+» menu above the button itself. The rows are the
  /// doors the app really has: pictures and files through the one picker it
  /// ships, then More for the sheet.
  Future<void> _openPlusMenu(BuildContext context) async {
    final t = context.qs;
    final button = _plusKey.currentContext?.findRenderObject() as RenderBox?;
    final overlay =
        Overlay.of(context).context.findRenderObject() as RenderBox?;
    if (button == null || overlay == null) return;
    final topLeft = button.localToGlobal(Offset.zero, ancestor: overlay);
    final chosen = await showMenu<String>(
      context: context,
      // Anchored above the «+»: the box the menu may use ends at the
      // composer's top edge, so it opens upwards over the conversation the
      // way the style has it, and its right edge lines up with the button's.
      position: RelativeRect.fromLTRB(
        topLeft.dx,
        math.max(0, topLeft.dy - 218),
        overlay.size.width - (topLeft.dx + button.size.width),
        overlay.size.height - topLeft.dy + 8,
      ),
      color: t.isDark ? Color.lerp(t.paper, Colors.black, .34) : t.paperRaised,
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(24),
        side: BorderSide(
            color: t.line.withValues(alpha: t.isDark ? .6 : 1)),
      ),
      items: [
        _plusRow(context, id: 'photos', icon: Icons.image_outlined, label: 'الصور'),
        _plusRow(context, id: 'files', icon: Icons.attach_file_rounded, label: 'ملفات'),
        const PopupMenuDivider(),
        _plusRow(context, id: 'more', icon: Icons.more_horiz_rounded, label: 'المزيد'),
      ],
    );
    if (!context.mounted || chosen == null) return;
    switch (chosen) {
      case 'photos':
        await widget.onPickImages?.call();
      case 'files':
        await widget.onAttach?.call();
      case 'more':
        _openMore(context);
    }
  }

  PopupMenuItem<String> _plusRow(
    BuildContext context, {
    required String id,
    required IconData icon,
    required String label,
  }) {
    final t = context.qs;
    return PopupMenuItem<String>(
      value: id,
      height: 52,
      child: Row(
        children: [
          Container(
            width: 34,
            height: 34,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: t.paperRaised.withValues(alpha: t.isDark ? .10 : .8),
              border: Border.all(
                  color: t.line.withValues(alpha: t.isDark ? .55 : 1)),
            ),
            child: Icon(icon, size: 18, color: t.ink),
          ),
          const SizedBox(width: 12),
          Text(label, style: QsType.cardTitle(t).copyWith(fontSize: 15)),
        ],
      ),
    );
  }

  /// The three doors the top row does not carry (the style keeps the row to
  /// circles), in one small sheet instead of a labelled toolbar strip.
  void _openMore(BuildContext context) {
    // One row tap only: a double tap popped the sheet twice, and the
    // second pop landed on the route under it.
    final gate = CosmoActionGate();
    VoidCallback? door(VoidCallback? action, BuildContext sheetContext) =>
        action == null
            ? null
            : () {
                if (!gate.claim()) return;
                Navigator.of(sheetContext).pop();
                action();
              };
    QsSheet.show<void>(
      context,
      builder: (sheetContext) => _CosmoMoreSheet(
        onConversations: door(widget.onConversations, sheetContext),
        onMemory: door(widget.onMemory, sheetContext),
        onQuizStudio: door(widget.onQuizStudio, sheetContext),
        loadMemoryEnabled: widget.loadMemoryEnabled,
        saveMemoryEnabled: widget.saveMemoryEnabled,
      ),
    );
  }
  bool _composerFocused = false;

  @override
  void initState() {
    super.initState();
    _composerFocus.addListener(() {
      if (mounted) setState(() => _composerFocused = _composerFocus.hasFocus);
    });
  }

  @override
  void dispose() {
    _composerFocus.dispose();
    super.dispose();
  }

  static const _suggestions = [
    (
      Icons.description_outlined,
      'لخّص لي ملف',
      'هات الملف وأنا أطلع لك أهم النقط.'
    ),
    (Icons.quiz_outlined, 'اختبرني', 'أسئلة قصيرة على آخر حاجة ذاكرتها.'),
    (
      Icons.lightbulb_outline_rounded,
      'اشرحلي فكرة صعبة',
      'أبسّطها لك بمثال من حياتك.'
    ),
  ];

  void _useSuggestion(String text) {
    // A draft already typed is the member's words; a suggestion tap must
    // not silently replace it.
    if (widget.inputController.text.trim().isNotEmpty) return;
    widget.inputController.text = text;
    widget.inputController.selection =
        TextSelection.collapsed(offset: text.length);
    widget.onDismissNote?.call();
  }

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    // The style he pointed at (Youssef, 2026-12-27), in our palette: a
    // near-black canvas, one soft-bordered well for the conversation, a
    // minimal row of circular line-icon buttons above it, and a composer
    // that floats. The black is the sheet's own dark paper pulled towards
    // black rather than a foreign colour, and the accent is still ours.
    final canvas =
        t.isDark ? Color.lerp(t.paper, Colors.black, .64)! : t.paper;
    final well =
        t.isDark ? Color.lerp(t.paper, Colors.black, .40)! : t.paperRaised;
    final hairline = t.isDark ? t.line.withValues(alpha: .6) : t.lineStrong;
    return ColoredBox(
      color: canvas,
      child: Column(
        children: [
          _CosmoTopRow(
            onMenu: widget.onMenu,
            onSearch: widget.onSearch,
            onNewChat: widget.onNewChat,
            onMore: (widget.onConversations == null &&
                    widget.onMemory == null &&
                    widget.onQuizStudio == null)
                ? null
                : () => _openMore(context),
          ),
          Expanded(
            child: Padding(
              padding: const EdgeInsetsDirectional.fromSTEB(
                  QsSpace.md, 0, QsSpace.md, QsSpace.sm),
              child: Container(
                clipBehavior: Clip.antiAlias,
                // No outline at all (Youssef, 2026-12-27: «حواف ذهبية …
                // لا انا مش عايزها»). The well is a tone on the canvas, and
                // nothing draws a frame around the conversation.
                decoration: BoxDecoration(
                  color: well,
                  borderRadius: BorderRadius.circular(28),
                ),
                child: widget.messages.isEmpty
                ? LayoutBuilder(
                    builder: (context, constraints) => SingleChildScrollView(
                      controller: widget.scrollController,
                      child: ConstrainedBox(
                        constraints:
                            BoxConstraints(minHeight: constraints.maxHeight),
                        child: Padding(
                          padding: const EdgeInsets.fromLTRB(QsSpace.page,
                              QsSpace.lg, QsSpace.page, QsSpace.lg),
                          child: Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              QsRise(
                                child: Center(
                                  child: Icon(Icons.auto_awesome_rounded,
                                      size: 26, color: t.accent),
                                ),
                              ),
                              const SizedBox(height: QsSpace.md),
                              QsRise(
                                index: 1,
                                child: Center(
                                  child: Text('أهلاً بيك',
                                      style: TextStyle(
                                          fontFamily: QsFont.displayFamily,
                                          fontSize: 30,
                                          fontWeight: QsFont.display,
                                          color: t.ink,
                                          height: 1.35)),
                                ),
                              ),
                              const SizedBox(height: 6),
                              Text(
                                'إيه اللي نذاكره النهاردة؟',
                                style: QsType.small(t),
                                textAlign: TextAlign.center,
                              ),
                              if (widget.planLabel != null) ...[
                                const SizedBox(height: 14),
                                Center(
                                  child: QsPressable(
                                    borderRadius: 999,
                                    semanticLabel: 'الخطة والترقية',
                                    onTap: widget.onUpgrade,
                                    child: Container(
                                      padding: const EdgeInsets.symmetric(
                                          horizontal: 16, vertical: 9),
                                      decoration: BoxDecoration(
                                        color: t.paperDeep.withValues(
                                            alpha: t.isDark ? .5 : .85),
                                        borderRadius:
                                            BorderRadius.circular(999),
                                        border: Border.all(color: hairline),
                                      ),
                                      child: Row(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          Flexible(
                                            child: Text(widget.planLabel!,
                                                maxLines: 1,
                                                overflow:
                                                    TextOverflow.ellipsis,
                                                style: QsType.micro(t)
                                                    .copyWith(
                                                        fontSize: 13,
                                                        color: t.inkSoft)),
                                          ),
                                          Text(' · ',
                                              style: QsType.micro(t)
                                                  .copyWith(color: t.inkFaint)),
                                          Text('ترقية',
                                              style: QsType.micro(t).copyWith(
                                                  fontSize: 13,
                                                  color: t.accent,
                                                  fontWeight:
                                                      FontWeight.w900)),
                                        ],
                                      ),
                                    ),
                                  ),
                                ),
                              ],
                              const SizedBox(height: QsSpace.lg),
                              for (var i = 0; i < _suggestions.length; i++)
                                QsRise(
                                  index: 2 + i,
                                  child: Padding(
                                    padding: const EdgeInsets.only(
                                        bottom: QsSpace.sm),
                                    child: QsCard(
                                      onTap: () =>
                                          _useSuggestion(_suggestions[i].$3),
                                      showShadow: false,
                                      radius: 20,
                                      padding: const EdgeInsets.all(QsSpace.md),
                                      child: Row(
                                        children: [
                                          QsIconTile(icon: _suggestions[i].$1),
                                          const SizedBox(width: QsSpace.sm),
                                          Expanded(
                                            child: Column(
                                              crossAxisAlignment:
                                                  CrossAxisAlignment.start,
                                              children: [
                                                Text(_suggestions[i].$2,
                                                    style: QsType.cardTitle(t)
                                                        .copyWith(
                                                            fontSize: 15)),
                                                const SizedBox(height: 2),
                                                Text(_suggestions[i].$3,
                                                    style: QsType.small(t)),
                                              ],
                                            ),
                                          ),
                                          Icon(Icons.arrow_forward_rounded,
                                              size: 18, color: t.inkFaint),
                                        ],
                                      ),
                                    ),
                                  ),
                                ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  )
                : ListView.builder(
                    controller: widget.scrollController,
                    padding: const EdgeInsets.fromLTRB(
                        QsSpace.page, QsSpace.md, QsSpace.page, QsSpace.md),
                    itemCount: widget.messages.length +
                        (widget.sending ? 1 : 0) +
                        (widget.onRetry != null ? 1 : 0),
                    itemBuilder: (context, index) {
                      if (widget.sending && index == widget.messages.length) {
                        // Words on their way replace the stage chips: the
                        // answer itself is the progress now. The listenable
                        // confines each typewriter tick's rebuild to this
                        // one bubble.
                        final reveal = widget.streamingTextListenable;
                        if (reveal != null) {
                          return ValueListenableBuilder<String>(
                            valueListenable: reveal,
                            builder: (context, revealed, _) =>
                                revealed.isEmpty
                                    ? _WorkingBubble(
                                        stage: widget.stage,
                                        hasAttachment:
                                            widget.attachments.isNotEmpty ||
                                                widget.stage ==
                                                    CosmoStage.reading)
                                    : _MessageBubble(
                                        message: CosmoMessage(
                                            fromUser: false, text: revealed),
                                        streaming: true,
                                      ),
                          );
                        }
                        if (widget.streamingText.isNotEmpty) {
                          return _MessageBubble(
                            message: CosmoMessage(
                                fromUser: false, text: widget.streamingText),
                            streaming: true,
                          );
                        }
                        return _WorkingBubble(
                            stage: widget.stage,
                            // Attachments clear the moment a turn starts,
                            // so the reading stage itself is the proof a
                            // file went with it.
                            hasAttachment: widget.attachments.isNotEmpty ||
                                widget.stage == CosmoStage.reading);
                      }
                      if (widget.onRetry != null &&
                          index ==
                              widget.messages.length +
                                  (widget.sending ? 1 : 0)) {
                        return Align(
                          alignment: AlignmentDirectional.centerEnd,
                          child: Padding(
                            padding:
                                const EdgeInsets.only(bottom: QsSpace.sm),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                const CosmoMascot(
                                    state: MascotState.error, size: 44),
                                const SizedBox(width: QsSpace.sm),
                                QsPressable(
                              borderRadius: QsRadius.chip,
                              semanticLabel: 'حاول تاني',
                              onTap: () => widget.onRetry!(),
                              child: Container(
                                constraints:
                                    const BoxConstraints(minHeight: 44),
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 14),
                                decoration: BoxDecoration(
                                  color: t.paperRaised,
                                  borderRadius:
                                      BorderRadius.circular(QsRadius.chip),
                                  border: Border.all(color: t.brass),
                                  boxShadow: t.hardShadow(dx: 2, dy: 2),
                                ),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Icon(Icons.refresh_rounded,
                                        size: 17, color: t.accent),
                                    const SizedBox(width: 6),
                                    Text('حاول تاني',
                                        style: QsType.micro(t).copyWith(
                                            fontWeight: FontWeight.w800,
                                            color: t.ink)),
                                  ],
                                ),
                              ),
                                ),
                              ],
                            ),
                          ),
                        );
                      }
                      return QsRise(
                          child: KeyedSubtree(
                              key: ValueKey('cosmo-message-$index'),
                              child: _MessageBubble(
                                message: widget.messages[index],
                                onOpenQuiz: widget.onOpenQuiz,
                                speaking: widget.speakingIndex == index,
                                onReadAloud: widget.onReadAloud == null ||
                                        widget.messages[index].fromUser ||
                                        widget.messages[index].text
                                            .trim()
                                            .isEmpty
                                    ? null
                                    : () => widget.onReadAloud!(
                                        index, widget.messages[index].text),
                              )));
                    },
                  ),
              ),
            ),
          ),
          Container(
            padding: EdgeInsets.fromLTRB(QsSpace.md, QsSpace.xs, QsSpace.md,
                QsSpace.sm + MediaQuery.paddingOf(context).bottom),
            decoration: const BoxDecoration(),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (widget.onModeChanged != null &&
                    widget.onWebSearchChanged != null) ...[
                  CosmoModeBar(
                    mode: widget.mode,
                    webSearch: widget.webSearch,
                    onModeChanged: widget.onModeChanged!,
                    onWebSearchChanged: widget.onWebSearchChanged!,
                  ),
                  const SizedBox(height: QsSpace.sm),
                ],
                AnimatedContainer(
                  duration: qsReduceMotion(context)
                      ? Duration.zero
                      : QsMotion.press,
                  curve: QsMotion.easeEnter,
                  padding: const EdgeInsets.fromLTRB(
                      QsSpace.md, QsSpace.sm, QsSpace.sm, QsSpace.sm),
                  decoration: BoxDecoration(
                    color: t.isDark
                        ? Color.lerp(t.paper, Colors.black, .28)
                        : t.paperRaised,
                    borderRadius: BorderRadius.circular(26),
                    border: Border.all(
                        color: _composerFocused ? t.accent : t.lineStrong,
                        width: _composerFocused ? 1.6 : 1),
                  ),
                  child: Column(
                    children: [
                      if (widget.attachments.isNotEmpty)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 6),
                          child: Align(
                            alignment: AlignmentDirectional.centerStart,
                            child: Wrap(
                              spacing: QsSpace.xs,
                              runSpacing: QsSpace.xs,
                              children: [
                                for (var index = 0;
                                    index < widget.attachments.length;
                                    index++)
                                  _AttachmentChip(
                                    attachment: widget.attachments[index],
                                    onRemove: widget.onRemoveAttachment == null
                                        ? null
                                        : () =>
                                            widget.onRemoveAttachment!(index),
                                  ),
                              ],
                            ),
                          ),
                        ),
                      TextField(
                        controller: widget.inputController,
                        focusNode: _composerFocus,
                        minLines: 1,
                        maxLines: 4,
                        keyboardType: TextInputType.multiline,
                        textInputAction: TextInputAction.newline,
                        textCapitalization: TextCapitalization.sentences,
                        autocorrect: true,
                        enableSuggestions: true,
                        decoration: InputDecoration(
                          hintText: 'اكتب سؤالك، أو الصق ملاحظاتك هنا...',
                          hintStyle: QsType.small(t)
                              .copyWith(fontSize: 12.5, height: 1.4),
                          filled: false,
                          border: InputBorder.none,
                          enabledBorder: InputBorder.none,
                          focusedBorder: InputBorder.none,
                          contentPadding: const EdgeInsets.symmetric(
                              horizontal: 4, vertical: 6),
                        ),
                      ),
                      Row(
                        children: [
                          _ComposerButton(
                            key: _plusKey,
                            icon: Icons.add_rounded,
                            tooltip: 'إضافة',
                            busy: widget.pickingAttachment,
                            onTap: widget.sending
                                ? null
                                : () => _openPlusMenu(context),
                          ),
                          const SizedBox(width: 2),
                          _ComposerButton(
                            icon: widget.listening
                                ? Icons.mic_rounded
                                : Icons.mic_none_rounded,
                            tooltip: widget.listening
                                ? 'إيقاف الإدخال الصوتي'
                                : 'إدخال صوتي',
                            active: widget.listening,
                            onTap: widget.onMic == null || widget.sending
                                ? null
                                : () => widget.onMic!(),
                          ),
                          const Spacer(),
                          ValueListenableBuilder<TextEditingValue>(
                            valueListenable: widget.inputController,
                            builder: (context, value, child) => _SendButton(
                              sending: widget.sending,
                              canSend: value.text.trim().isNotEmpty ||
                                  widget.attachments.isNotEmpty,
                              onTap: () => widget.onSend(),
                              // While a reply is on its way the same control
                              // stops it. Stop ends the request; it does not
                              // just hide the spinner.
                              onStop: widget.onStop,
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
                if (widget.onIncognitoChanged != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: Align(
                      alignment: AlignmentDirectional.centerStart,
                      child: Semantics(
                        toggled: widget.incognito,
                        label: 'محادثة مؤقتة',
                        child: QsPressable(
                          borderRadius: 999,
                          semanticLabel: widget.incognito
                              ? 'إيقاف المحادثة المؤقتة'
                              : 'بدء محادثة مؤقتة لا تُحفظ',
                          onTap: () =>
                              widget.onIncognitoChanged!(!widget.incognito),
                          child: Container(
                            constraints:
                                const BoxConstraints(minHeight: 36),
                            padding: const EdgeInsets.symmetric(
                                horizontal: 12, vertical: 7),
                            decoration: BoxDecoration(
                              color: widget.incognito
                                  ? t.accent.withValues(alpha: .14)
                                  : Colors.transparent,
                              borderRadius: BorderRadius.circular(999),
                              border: Border.all(
                                  color: widget.incognito
                                      ? t.accent
                                      : t.lineStrong),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(
                                    widget.incognito
                                        ? Icons.visibility_off_rounded
                                        : Icons.visibility_off_outlined,
                                    size: 16,
                                    color: widget.incognito
                                        ? t.accent
                                        : t.inkSoft),
                                const SizedBox(width: 6),
                                Flexible(
                                  child: Text(
                                      widget.incognito
                                          ? 'محادثة مؤقتة شغالة — مش بتتحفظ'
                                          : 'محادثة مؤقتة',
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: QsType.micro(t).copyWith(
                                          color: widget.incognito
                                              ? t.accent
                                              : t.inkSoft,
                                          fontWeight: FontWeight.w800)),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: Text(
                    'توليد الصور (SenseNova) والبحث في الويب أدوات خارجية بيستدعيها كوزمو عند الحاجة، وردود كوزمو نفسها بتيجي عبر بوابته الشخصية',
                    style: QsType.micro(t)
                        .copyWith(color: t.inkFaint, height: 1.5),
                    textAlign: TextAlign.center,
                  ),
                ),
                if (widget.listening || widget.interim.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: _ListeningLine(interim: widget.interim),
                  ),
                if (widget.note != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 6),
                    child: Semantics(
                      liveRegion: true,
                      child: Text(
                        widget.note!,
                        style: QsType.micro(t).copyWith(
                            color: widget.noteIsError ? t.brick : t.inkSoft),
                        textAlign: TextAlign.center,
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}


/// The screen's own top row, in the style he pointed at (Youssef,
/// 2026-12-27): small circles with line icons only, no title, nothing that
/// grows or shrinks with the scroll. Menu and search are the shell's own
/// doors; the third opens a new conversation, the fourth the three doors the
/// row has no room for.
class _CosmoTopRow extends StatelessWidget {
  const _CosmoTopRow({
    this.onMenu,
    this.onSearch,
    this.onNewChat,
    this.onMore,
  });

  final VoidCallback? onMenu;
  final VoidCallback? onSearch;
  final VoidCallback? onNewChat;
  final VoidCallback? onMore;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsetsDirectional.fromSTEB(
          QsSpace.md, QsSpace.sm, QsSpace.md, QsSpace.sm),
      child: Row(
        children: [
          if (onMenu != null)
            _CosmoCircleButton(
                icon: Icons.menu_rounded, label: 'القائمة', onTap: onMenu!),
          const Spacer(),
          if (onSearch != null) ...[
            _CosmoCircleButton(
                icon: Icons.search_rounded, label: 'بحث', onTap: onSearch!),
            const SizedBox(width: 8),
          ],
          if (onNewChat != null) ...[
            _CosmoCircleButton(
                icon: Icons.edit_outlined,
                label: 'محادثة جديدة',
                onTap: onNewChat!),
            const SizedBox(width: 8),
          ],
          if (onMore != null)
            _CosmoCircleButton(
                icon: Icons.more_horiz_rounded, label: 'المزيد', onTap: onMore!),
        ],
      ),
    );
  }
}

/// One circle in the top row: a line icon, one accent on press, no fill and
/// no shadow — the shape language the buttons follow from here.
class _CosmoCircleButton extends StatelessWidget {
  const _CosmoCircleButton({
    required this.icon,
    required this.label,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    return QsPressable(
      borderRadius: 999,
      onTap: onTap,
      semanticLabel: label,
      minHitSize: 44,
      child: Container(
        width: 34,
        height: 34,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: t.paperRaised.withValues(alpha: t.isDark ? .08 : .75),
          border: Border.all(
              color: t.line.withValues(alpha: t.isDark ? .6 : 1)),
        ),
        child: Icon(icon, size: 18, color: t.ink),
      ),
    );
  }
}

/// The sheet behind «المزيد»: grabber, a title, a close X, and rows that are
/// doors or switches. Memory is the one real switch Cosmo has; the rest are
/// doors into what the app already opens, so nothing here is invented.
class _CosmoMoreSheet extends StatefulWidget {
  const _CosmoMoreSheet({
    this.onConversations,
    this.onMemory,
    this.onQuizStudio,
    this.loadMemoryEnabled,
    this.saveMemoryEnabled,
  });

  final VoidCallback? onConversations;
  final VoidCallback? onMemory;
  final VoidCallback? onQuizStudio;

  /// Cosmo's memory switch, read and written through the account's own
  /// settings. Null in a harness with no repository: the row is then absent
  /// rather than a switch that saves nothing.
  final Future<bool> Function()? loadMemoryEnabled;
  final Future<bool> Function(bool value)? saveMemoryEnabled;

  @override
  State<_CosmoMoreSheet> createState() => _CosmoMoreSheetState();
}

class _CosmoMoreSheetState extends State<_CosmoMoreSheet> {
  bool? _memoryEnabled;
  bool _savingMemory = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final load = widget.loadMemoryEnabled;
    if (load == null) return;
    try {
      final value = await load();
      if (mounted) setState(() => _memoryEnabled = value);
    } catch (_) {
      // No switch rather than a switch showing a guess.
    }
  }

  Future<void> _toggleMemory(bool value) async {
    final save = widget.saveMemoryEnabled;
    if (save == null || _savingMemory) return;
    setState(() {
      _memoryEnabled = value;
      _savingMemory = true;
    });
    try {
      final saved = await save(value);
      if (mounted) setState(() => _memoryEnabled = saved);
    } catch (_) {
      if (mounted) setState(() => _memoryEnabled = !value);
    } finally {
      if (mounted) setState(() => _savingMemory = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    final rows = <(IconData, String, VoidCallback?)>[
      (Icons.forum_outlined, 'المحادثات', widget.onConversations),
      // The switch above is the setting; this row is the list of what is
      // actually remembered, which is a different thing and says so.
      (Icons.psychology_outlined, 'عناصر الذاكرة', widget.onMemory),
      (Icons.bolt_rounded, 'استوديو الاختبار', widget.onQuizStudio),
    ];
    return Padding(
      padding: const EdgeInsets.fromLTRB(
          QsSpace.page, QsSpace.xs, QsSpace.page, QsSpace.lg),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text('المزيد',
                    textAlign: TextAlign.center,
                    style: QsType.cardTitle(t).copyWith(fontSize: 16)),
              ),
              QsPressable(
                borderRadius: 999,
                onTap: () => Navigator.of(context).maybePop(),
                semanticLabel: 'إغلاق',
                minHitSize: 40,
                child: Container(
                  width: 34,
                  height: 34,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: t.paperDeep,
                    border: Border.all(color: t.line),
                  ),
                  child: Icon(Icons.close_rounded, size: 18, color: t.ink),
                ),
              ),
            ],
          ),
          const SizedBox(height: QsSpace.sm),
          if (_memoryEnabled != null)
            Container(
              margin: const EdgeInsets.only(bottom: 8),
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(18),
                border: Border.all(color: t.line),
              ),
              child: Row(
                children: [
                  Icon(Icons.psychology_alt_outlined,
                      size: 20, color: t.accent),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('الذاكرة', style: QsType.cardTitle(t)),
                        Text('كوزمو يفتكر اللي بتقوله بين المحادثات.',
                            style: QsType.micro(t).copyWith(height: 1.4)),
                      ],
                    ),
                  ),
                  Switch(
                    value: _memoryEnabled!,
                    onChanged: _savingMemory ? null : _toggleMemory,
                    activeThumbColor: t.onPrimary,
                    activeTrackColor: t.primaryFill,
                  ),
                ],
              ),
            ),
          for (final row in rows)
            if (row.$3 != null)
              QsPressable(
                borderRadius: 18,
                onTap: row.$3,
                semanticLabel: row.$2,
                child: Container(
                  margin: const EdgeInsets.only(bottom: 8),
                  padding: const EdgeInsets.symmetric(
                      horizontal: 14, vertical: 14),
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(18),
                    border: Border.all(color: t.line),
                  ),
                  child: Row(
                    children: [
                      Icon(row.$1, size: 20, color: t.accent),
                      const SizedBox(width: 10),
                      Expanded(
                          child: Text(row.$2, style: QsType.cardTitle(t))),
                      Icon(Icons.chevron_left_rounded,
                          size: 18, color: t.inkFaint),
                    ],
                  ),
                ),
              ),
        ],
      ),
    );
  }
}

class _ComposerButton extends StatelessWidget {
  const _ComposerButton(
      {super.key,
      required this.icon,
      required this.tooltip,
      required this.onTap,
      this.active = false,
      this.busy = false});

  final IconData icon;
  final String tooltip;
  final VoidCallback? onTap;

  /// The microphone while it is listening: the one button that changes state
  /// instead of just reacting to a press.
  final bool active;
  final bool busy;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    return Tooltip(
      message: tooltip,
      child: QsPressable(
        borderRadius: 999,
        onTap: onTap,
        child: AnimatedContainer(
          duration: qsReduceMotion(context) ? Duration.zero : QsMotion.press,
          width: 36,
          height: 36,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: active
                ? t.brick.withValues(alpha: .14)
                : t.paperRaised.withValues(alpha: t.isDark ? .10 : .8),
            border: Border.all(
                color: active
                    ? t.brick.withValues(alpha: .5)
                    : t.line.withValues(alpha: t.isDark ? .55 : 1)),
          ),
          child: busy
              ? Center(
                  child: SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(
                        strokeWidth: 2, color: t.accent),
                  ),
                )
              : Icon(icon,
                  size: 18,
                  color: active
                      ? t.brick
                      : (onTap == null
                          ? t.inkFaint.withValues(alpha: .55)
                          : t.inkSoft)),
        ),
      ),
    );
  }
}

/// What the recognizer is hearing, before it is committed to the composer.
class _ListeningLine extends StatelessWidget {
  const _ListeningLine({required this.interim});

  final String interim;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    return Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        Container(
          width: 7,
          height: 7,
          decoration: BoxDecoration(color: t.brick, shape: BoxShape.circle),
        ),
        const SizedBox(width: 7),
        Flexible(
          child: Text(
            interim.isEmpty ? 'بتسمع… اتكلم وهتلاقي كلامك في الخانة' : interim,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: QsType.micro(t).copyWith(color: t.brick),
          ),
        ),
      ],
    );
  }
}

/// One attached file above the composer: its kind, its name, its size, and the
/// way to take it off again.
class _AttachmentChip extends StatefulWidget {
  const _AttachmentChip({required this.attachment, this.onRemove});

  final CosmoAttachment attachment;
  final VoidCallback? onRemove;

  @override
  State<_AttachmentChip> createState() => _AttachmentChipState();
}

class _AttachmentChipState extends State<_AttachmentChip> {
  /// The picture's bytes, decoded once. Decoding in build re-ran base64 on
  /// a multi-megabyte payload at every rebuild, and a malformed payload
  /// threw inside build instead of falling back to the kind icon.
  Uint8List? _imageBytes;

  @override
  void initState() {
    super.initState();
    _decode();
  }

  @override
  void didUpdateWidget(_AttachmentChip oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.attachment, widget.attachment)) _decode();
  }

  void _decode() {
    _imageBytes = null;
    if (!widget.attachment.isImage) return;
    try {
      _imageBytes = base64Decode(widget.attachment.data);
    } on FormatException {
      _imageBytes = null;
    }
  }

  CosmoAttachment get attachment => widget.attachment;
  VoidCallback? get onRemove => widget.onRemove;

  static IconData _iconFor(CosmoAttachment attachment) {
    if (attachment.isImage) return Icons.image_outlined;
    switch (CosmoAttachments.extensionOf(attachment.name)) {
      case 'pdf':
        return Icons.picture_as_pdf_outlined;
      case 'doc':
      case 'docx':
        return Icons.description_outlined;
      case 'xls':
      case 'xlsx':
        return Icons.table_chart_outlined;
      case 'ppt':
      case 'pptx':
        return Icons.slideshow_outlined;
      default:
        return Icons.notes_rounded;
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    return Container(
      constraints: const BoxConstraints(maxWidth: 250),
      padding: const EdgeInsetsDirectional.fromSTEB(9, 4, 4, 4),
      decoration: BoxDecoration(
        color: t.paperRaised,
        borderRadius: BorderRadius.circular(QsRadius.chip),
        border: Border.all(color: t.lineStrong),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          // An image attachment shows itself, 48x48 like the web composer,
          // from the bytes already in hand — not a generic image icon.
          if (_imageBytes != null)
            ClipRRect(
              borderRadius: BorderRadius.circular(10),
              child: Image.memory(
                _imageBytes!,
                width: 48,
                height: 48,
                cacheWidth: 96,
                fit: BoxFit.cover,
                errorBuilder: (context, error, stack) =>
                    Icon(_iconFor(attachment), size: 15, color: t.accent),
              ),
            )
          else
            Icon(_iconFor(attachment), size: 15, color: t.accent),
          const SizedBox(width: 6),
          Flexible(
            child: QsBidiText(
              attachment.name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: QsType.micro(t).copyWith(color: t.ink),
            ),
          ),
          const SizedBox(width: 6),
          Text(attachment.sizeLabel, style: QsType.micro(t)),
          if (onRemove != null) ...[
            const SizedBox(width: 2),
            QsPressable(
              borderRadius: 999,
              minHitSize: 44,
              semanticLabel: 'شيل المرفق',
              onTap: onRemove,
              child: Padding(
                padding: const EdgeInsets.all(4),
                child: Icon(Icons.close_rounded, size: 14, color: t.inkSoft),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// The one action that has to feel alive: ink/brass-filled when it can
/// send, brick while it is the stop control, quiet paper when there is
/// nothing to send yet.
class _SendButton extends StatelessWidget {
  const _SendButton(
      {required this.sending,
      required this.canSend,
      required this.onTap,
      this.onStop});

  final bool sending;
  final bool canSend;
  final VoidCallback onTap;
  final VoidCallback? onStop;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    final enabled = !sending && canSend;
    // Sending turns the same circle into stop. A spinner with no way out is the
    // thing he complained about.
    final stopping = sending && onStop != null;
    final fill = stopping
        ? t.brick
        : enabled
            ? t.primaryFill
            : t.paperDeep;
    final fg = stopping || enabled ? t.onPrimary : t.inkFaint;
    return QsPressable(
      borderRadius: 999,
      semanticLabel: stopping ? 'إيقاف الرد' : 'إرسال',
      onTap: enabled ? onTap : (stopping ? onStop : null),
      child: AnimatedContainer(
        duration: qsReduceMotion(context) ? Duration.zero : QsMotion.press,
        width: 40,
        height: 40,
        decoration: BoxDecoration(
          color: fill,
          shape: BoxShape.circle,
          border:
              Border.all(color: enabled || stopping ? t.brass : t.lineStrong),
        ),
        child: Icon(
          sending
              ? (stopping ? Icons.stop_rounded : Icons.hourglass_top_rounded)
              : Icons.arrow_upward_rounded,
          color: fg,
          size: 19,
        ),
      ),
    );
  }
}

class _MessageBubble extends StatelessWidget {
  const _MessageBubble({
    required this.message,
    this.speaking = false,
    this.onReadAloud,
    this.streaming = false,
    this.onOpenQuiz,
  });

  final CosmoMessage message;
  final bool speaking;
  final VoidCallback? onReadAloud;

  /// Still being written: no long-press actions on half an answer, and the
  /// cursor stands where the next words will land.
  final bool streaming;

  /// Opens the quiz the server built for this turn. Null when there is no
  /// repository to open it with, and then the card shows no button.
  final void Function(String quizId)? onOpenQuiz;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    final fromUser = message.fromUser;
    // Parsed once for both the words and the media under them. A finished
    // message reuses its cached parse across rebuilds; the streaming
    // bubble's text changes every tick, so it neither reads nor fills the
    // cache.
    final blocks = parseCosmoBlocks(message.text, cache: !streaming);
    final media = fromUser
        ? const <({CosmoMediaKind kind, String url})>[]
        : cosmoMediaIn(cosmoLinksInBlocks(blocks));
    // A media link's label («اسمع الشرح») is drawn as its player/card
    // below, not repeated as a link — in every block kind, not only prose:
    // a voice link inside a list or heading used to stand twice, once as
    // the signed address's label and once as the player.
    List<CosmoSpan> visibleSpans(List<CosmoSpan> spans) => fromUser
        ? spans
        : [
            for (final span in spans)
              if (span.link == null || cosmoMediaKindOf(span.link!) == null)
                span,
          ];
    return Align(
      alignment: fromUser
          ? AlignmentDirectional.centerStart
          : AlignmentDirectional.centerEnd,
      child: GestureDetector(
        // A long press is the phone's own gesture for "do something with this
        // text": it opens the actions for this bubble and nothing else.
        onLongPress: streaming ? null : () => _showActions(context),
        child: Container(
          constraints:
              BoxConstraints(maxWidth: MediaQuery.sizeOf(context).width * 0.86),
          margin: const EdgeInsets.only(bottom: QsSpace.sm),
          padding: EdgeInsets.symmetric(
              horizontal: fromUser ? 15 : 4, vertical: fromUser ? 12 : 4),
          // The style's bubbles: the member's words sit in one tinted pill,
          // and Cosmo's answer is plain text on the well - no card around
          // every reply, no letterpress shadow (Youssef, 2026-12-27).
          // The member's words sit in one tinted block; Cosmo's answer is
          // plain text on the well, with no container of its own - the style
          // he pointed at (Youssef, 2026-12-27).
          decoration: fromUser
              ? BoxDecoration(
                  color: t.primaryFill,
                  borderRadius: const BorderRadiusDirectional.only(
                    topStart: Radius.circular(22),
                    topEnd: Radius.circular(22),
                    bottomStart: Radius.circular(8),
                    bottomEnd: Radius.circular(22),
                  ),
                  border: Border.all(color: t.brass),
                )
              : null,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              if (message.attachmentName != null) ...[
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.attach_file_rounded,
                        size: 13,
                        color: fromUser
                            ? t.onPrimary.withValues(alpha: .85)
                            : t.accent),
                    const SizedBox(width: 4),
                    Flexible(
                      child: Text(
                        message.attachmentName!,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: QsType.micro(t).copyWith(
                            color: fromUser
                                ? t.onPrimary.withValues(alpha: .85)
                                : t.inkSoft),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 4),
              ],
              for (final block in blocks)
                Padding(
                  padding: const EdgeInsets.only(bottom: 6),
                  child: switch (block) {
                    CosmoTextBlock(:final spans) => _CosmoRichText(
                        spans: visibleSpans(spans),
                        style: QsType.body(t).copyWith(
                            color: fromUser ? t.onPrimary : t.ink, height: 1.6),
                        onSurface: fromUser,
                      ),
                    CosmoHeadingBlock(:final level, :final spans) => Padding(
                        padding: const EdgeInsets.only(top: 4),
                        child: _CosmoRichText(
                          spans: visibleSpans(spans),
                          // #/##/###/#### each get their own size (4+
                          // also takes the accent), so a long structured
                          // answer reads as a hierarchy, not one weight.
                          style: (switch (level) {
                            1 => QsType.section(t).copyWith(fontSize: 22),
                            2 => QsType.cardTitle(t).copyWith(fontSize: 19),
                            3 => QsType.cardTitle(t).copyWith(fontSize: 16.5),
                            _ => QsType.body(t).copyWith(
                                fontSize: 15, fontWeight: FontWeight.w800),
                          }).copyWith(
                              color: fromUser
                                  ? t.onPrimary
                                  : level >= 4
                                      ? t.accent
                                      : t.ink,
                              height: 1.45),
                          onSurface: fromUser,
                        ),
                      ),
                    CosmoListItemBlock(
                      :final spans,
                      :final marker,
                      :final depth
                    ) =>
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          SizedBox(width: depth * 16.0),
                          ConstrainedBox(
                            constraints: const BoxConstraints(minWidth: 20),
                            child: Text(
                              marker,
                              style: QsType.body(t).copyWith(
                                color: fromUser ? t.onPrimary : t.accent,
                                fontWeight: FontWeight.w800,
                                height: 1.6,
                              ),
                            ),
                          ),
                          const SizedBox(width: 4),
                          Expanded(
                            child: _CosmoRichText(
                              spans: visibleSpans(spans),
                              style: QsType.body(t).copyWith(
                                  color: fromUser ? t.onPrimary : t.ink,
                                  height: 1.6),
                              onSurface: fromUser,
                            ),
                          ),
                        ],
                      ),
                    CosmoQuoteBlock(:final spans) => Container(
                        decoration: BoxDecoration(
                          color: fromUser
                              ? t.onPrimary.withValues(alpha: .12)
                              : t.paperDeep.withValues(alpha: .55),
                          borderRadius: BorderRadius.circular(8),
                          border: BorderDirectional(
                            start: BorderSide(
                                color: fromUser ? t.onPrimary : t.accent,
                                width: 3),
                          ),
                        ),
                        padding:
                            const EdgeInsetsDirectional.fromSTEB(10, 8, 10, 8),
                        child: _CosmoRichText(
                          spans: visibleSpans(spans),
                          style: QsType.body(t).copyWith(
                              color: fromUser ? t.onPrimary : t.inkSoft,
                              height: 1.6),
                          onSurface: fromUser,
                        ),
                      ),
                    CosmoCodeBlock(:final code, :final language) => _CosmoCode(
                        code: code, language: language, onSurface: fromUser),
                    CosmoDividerBlock() => Divider(
                        height: 12,
                        thickness: 1,
                        color: fromUser
                            ? t.onPrimary.withValues(alpha: .35)
                            : t.lineStrong,
                      ),
                    CosmoTableBlock(
                      :final header,
                      :final rows,
                      :final references
                    ) =>
                      _CosmoTable(
                        header: header,
                        rows: rows,
                        references: references,
                        onSurface: fromUser,
                      ),
                  },
                ),
              if (streaming) const _StreamingCursor(),
              if (message.file != null) CosmoFileCard(file: message.file!),
              if (message.image != null) CosmoImageCard(image: message.image!),
              if (message.questionPages != null)
                CosmoQuestionPagesCard(spec: message.questionPages!),
              // Voice/PDF/image links in the words render in place —
              // player, PDF card, square — the way the web chat draws
              // them, not as underlined external links.
              if (!fromUser)
                for (final item in media)
                  Padding(
                    padding: const EdgeInsets.only(top: 6),
                    child: CosmoMediaCard(kind: item.kind, url: item.url),
                  ),
              if (message.quiz != null)
                _CosmoQuizCard(
                  quiz: message.quiz!,
                  onOpen: onOpenQuiz == null
                      ? null
                      : () => onOpenQuiz!(message.quiz!.id),
                ),
              if (onReadAloud != null) ...[
                const SizedBox(height: 4),
                Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: QsPressable(
                    borderRadius: QsRadius.chip,
                    semanticLabel:
                        speaking ? 'إيقاف القراءة الصوتية' : 'اقرأ الرد بصوت',
                    onTap: onReadAloud,
                    child: Container(
                      constraints: const BoxConstraints(minHeight: 44),
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                      decoration: BoxDecoration(
                        color: speaking ? t.primaryFill : t.paperDeep,
                        borderRadius: BorderRadius.circular(QsRadius.chip),
                        border: Border.all(
                            color: speaking ? t.brass : t.lineStrong),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            speaking
                                ? Icons.stop_circle_outlined
                                : Icons.volume_up_outlined,
                            size: 17,
                            color: speaking ? t.onPrimary : t.inkSoft,
                          ),
                          const SizedBox(width: 5),
                          Text(
                            speaking ? 'إيقاف القراءة' : 'اقرأ الرد بصوت',
                            style: QsType.micro(t).copyWith(
                              fontWeight: FontWeight.w800,
                              color: speaking ? t.onPrimary : t.inkSoft,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  void _showActions(BuildContext context) {
    // Source links are copyable; media links are not listed, because the
    // player/PDF/image card below is their door and the signed address
    // itself must not be drawn on screen in this sheet's labels.
    final links = cosmoLinksIn(message.text)
        .where((link) => cosmoMediaKindOf(link) == null)
        .toList(growable: false);
    // One action only: a double tap copied twice and popped twice,
    // the second pop landing on the route under the sheet, and a
    // double read-aloud tap toggled the clip straight back off.
    final gate = CosmoActionGate();
    QsSheet.show<void>(
      context,
      builder: (sheetContext) => Padding(
        padding: const EdgeInsets.fromLTRB(
            QsSpace.page, QsSpace.sm, QsSpace.page, QsSpace.lg),
        // A web-search answer can carry a page of sources; the sheet
        // scrolls rather than pushing its own actions off the screen.
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (onReadAloud != null)
                _BubbleAction(
                  icon: Icons.volume_up_outlined,
                  label: 'اقرأ الرسالة بصوت',
                  onTap: () {
                    if (!gate.claim()) return;
                    Navigator.of(sheetContext).pop();
                    onReadAloud!();
                  },
                ),
              _BubbleAction(
                icon: Icons.copy_rounded,
                label: 'انسخ الرسالة',
                onTap: () async {
                  if (!gate.claim()) return;
                  // The exact text the bubble holds, markdown and all: a copy
                  // that strips or rewrites is not the message.
                  await Clipboard.setData(ClipboardData(text: message.text));
                  if (sheetContext.mounted) Navigator.of(sheetContext).pop();
                  if (context.mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(content: Text('اتنسخت الرسالة')));
                  }
                },
              ),
              // Each source on its own, so copying a link never means
              // copying the whole answer and digging the URL out of it.
              for (final link in links)
                _BubbleAction(
                  icon: Icons.link_rounded,
                  label: links.length == 1
                      ? 'انسخ الرابط'
                      : 'انسخ الرابط: \u2066$link\u2069',
                  semanticLabel: 'انسخ الرابط $link',
                  onTap: () async {
                    if (!gate.claim()) return;
                    await Clipboard.setData(ClipboardData(text: link));
                    if (sheetContext.mounted) Navigator.of(sheetContext).pop();
                    if (context.mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(content: Text('اتنسخ الرابط')));
                    }
                  },
                ),
              if (!message.fromUser)
                _BubbleAction(
                  icon: Icons.picture_as_pdf_outlined,
                  label: 'تحميل الرد كـ PDF',
                  onTap: () {
                    if (!gate.claim()) return;
                    Navigator.of(sheetContext).pop();
                    _exportPdf(context);
                  },
                ),
            ],
          ),
        ),
      ),
    );
  }

  /// The answer as the styled PDF document (cover, contents, coloured
  /// sections), saved where the member chooses in the system dialog. Fail-soft
  /// in Arabic.
  Future<void> _exportPdf(BuildContext context) async {
    final messenger = ScaffoldMessenger.of(context);
    try {
      final saved = await saveCosmoStyledPdf(
        title: cosmoPdfTitle(message.text),
        markdown: message.text,
      );
      if (!context.mounted) return;
      messenger.showSnackBar(SnackBar(
          content: Text(saved == null
              ? 'مفيش ملف اتحفظ. اضغط تاني واختار مكان الحفظ.'
              : 'اتحفظ «${saved.split('/').last}» في المكان اللي اخترته')));
    } catch (_) {
      if (!context.mounted) return;
      messenger.showSnackBar(const SnackBar(
          content: Text('تعذر عمل ملف PDF دلوقتي. انسخ الرد بدل كده.')));
    }
  }
}

/// One row of a bubble's long-press sheet.
class _BubbleAction extends StatelessWidget {
  const _BubbleAction({
    required this.icon,
    required this.label,
    required this.onTap,
    this.semanticLabel,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final String? semanticLabel;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    return QsPressable(
      borderRadius: QsRadius.tile,
      semanticLabel: semanticLabel ?? label,
      onTap: onTap,
      child: Container(
        constraints: const BoxConstraints(minHeight: 56),
        padding: const EdgeInsets.symmetric(
            horizontal: QsSpace.sm, vertical: QsSpace.sm),
        child: Row(
          children: [
            QsIconTile(icon: icon),
            const SizedBox(width: QsSpace.sm),
            Expanded(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: QsType.body(t),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// A run of parsed markdown drawn as one paragraph, links and all.
///
/// Stateful only because a link needs a [TapGestureRecognizer], and a
/// recognizer is a resource: one is made per link span, the old set is
/// disposed whenever the spans change (a streaming answer changes them
/// constantly), and the last set is disposed with the widget. Copying is
/// the bubble's long-press sheet — selectable text here would fight that
/// long press for the same gesture.
class _CosmoRichText extends StatefulWidget {
  const _CosmoRichText({
    required this.spans,
    required this.style,
    required this.onSurface,
  });

  final List<CosmoSpan> spans;
  final TextStyle style;

  /// Inside the player's own bubble, on the primary fill: the accent would
  /// vanish into it, so links and key terms read in [QsTokens.onPrimary]
  /// there and keep their underline.
  final bool onSurface;

  @override
  State<_CosmoRichText> createState() => _CosmoRichTextState();
}

class _CosmoRichTextState extends State<_CosmoRichText> {
  List<TapGestureRecognizer?> _recognizers = const [];

  @override
  void initState() {
    super.initState();
    _rebuildRecognizers();
  }

  @override
  void didUpdateWidget(_CosmoRichText oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!_sameSpans(oldWidget.spans, widget.spans)) _rebuildRecognizers();
  }

  @override
  void dispose() {
    _disposeRecognizers();
    super.dispose();
  }

  bool _sameSpans(List<CosmoSpan> a, List<CosmoSpan> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }

  void _disposeRecognizers() {
    for (final recognizer in _recognizers) {
      recognizer?.dispose();
    }
    _recognizers = const [];
  }

  void _rebuildRecognizers() {
    _disposeRecognizers();
    _recognizers = [
      for (final span in widget.spans)
        if (span.link != null)
          TapGestureRecognizer()..onTap = () => _openLink(span.link!)
        else
          null,
    ];
  }

  Future<void> _openLink(String url) async {
    var opened = false;
    final safe = cosmoSafeExternalLink(url);
    try {
      opened = safe != null &&
          await launchUrl(Uri.parse(safe),
              mode: LaunchMode.externalApplication);
    } catch (_) {
      opened = false;
    }
    if (!opened && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text('تعذر فتح الرابط دلوقتي. انسخه من الضغط المطول.')));
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    return Text.rich(
      TextSpan(
        children: [
          for (var i = 0; i < widget.spans.length; i++)
            _textSpan(t, widget.spans[i], _recognizers[i]),
        ],
      ),
      style: widget.style,
    );
  }

  TextSpan _textSpan(
      QsTokens t, CosmoSpan span, TapGestureRecognizer? recognizer) {
    final linkColor = widget.onSurface ? t.onPrimary : t.accent;
    final decorations = <TextDecoration>[
      if (span.isLink) TextDecoration.underline,
      if (span.strikethrough) TextDecoration.lineThrough,
    ];
    return TextSpan(
      text: _displayText(span),
      recognizer: recognizer,
      mouseCursor: span.isLink ? SystemMouseCursors.click : null,
      semanticsLabel: span.isLink ? 'رابط: ${span.text}' : null,
      style: TextStyle(
        fontWeight: span.bold || span.isLink ? FontWeight.w800 : null,
        fontStyle: span.italic ? FontStyle.italic : null,
        fontFamily: span.code ? 'monospace' : null,
        fontSize: span.code ? (widget.style.fontSize ?? 14) * .92 : null,
        color: span.isLink
            ? linkColor
            : span.accent && !widget.onSurface
                ? t.accent
                : null,
        backgroundColor: span.code
            ? widget.onSurface
                ? t.onPrimary.withValues(alpha: .18)
                : t.paperDeep
            : null,
        decoration:
            decorations.isEmpty ? null : TextDecoration.combine(decorations),
        decorationColor: span.isLink ? linkColor : null,
        decorationThickness: span.isLink ? 1.4 : null,
      ),
    );
  }

  /// A Latin link or code run inside an Arabic line is bidi-isolated, so
  /// the punctuation around it stays on the side it was written.
  String _displayText(CosmoSpan span) {
    if (!span.isLink && !span.code) return span.text;
    final hasLatin = RegExp(r'[A-Za-z0-9]').hasMatch(span.text);
    final hasArabic = RegExp(r'[\u0600-\u06FF]').hasMatch(span.text);
    if (!hasLatin || hasArabic) return span.text;
    return '\u2066${span.text}\u2069';
  }
}

/// A fenced code block: verbatim, left to right, scrolling sideways rather
/// than wrapping a line of code into nonsense.
class _CosmoCode extends StatelessWidget {
  const _CosmoCode(
      {required this.code, required this.onSurface, this.language});

  final String code;
  final String? language;
  final bool onSurface;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    final ink = onSurface ? t.onPrimary : t.ink;
    return Container(
      width: double.infinity,
      decoration: BoxDecoration(
        color: onSurface ? t.onPrimary.withValues(alpha: .12) : t.paperDeep,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(
            color:
                onSurface ? t.onPrimary.withValues(alpha: .35) : t.lineStrong),
      ),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              if (language != null)
                Directionality(
                  textDirection: TextDirection.ltr,
                  child: Text(language!,
                      style: QsType.micro(t).copyWith(
                          color: onSurface
                              ? t.onPrimary.withValues(alpha: .8)
                              : t.inkSoft,
                          fontWeight: FontWeight.w800)),
                ),
              const Spacer(),
              QsPressable(
                borderRadius: QsRadius.chip,
                minHitSize: 44,
                semanticLabel: 'انسخ الكود',
                onTap: () async {
                  final messenger = ScaffoldMessenger.of(context);
                  try {
                    await Clipboard.setData(ClipboardData(text: code));
                    messenger.showSnackBar(
                        const SnackBar(content: Text('اتنسخ الكود')));
                  } catch (_) {
                    messenger.showSnackBar(const SnackBar(
                        content:
                            Text('تعذر النسخ دلوقتي. حدّد الكود وانسخه.')));
                  }
                },
                child: Padding(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.copy_rounded,
                          size: 14,
                          color: onSurface ? t.onPrimary : t.inkSoft),
                      const SizedBox(width: 4),
                      Text('انسخ الكود',
                          style: QsType.micro(t).copyWith(
                              color: onSurface ? t.onPrimary : t.inkSoft,
                              fontWeight: FontWeight.w800)),
                    ],
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Directionality(
            textDirection: TextDirection.ltr,
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: SelectableText(
                code,
                style: TextStyle(
                  fontFamily: 'monospace',
                  fontSize: 12.5,
                  height: 1.5,
                  color: ink,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _CosmoTable extends StatelessWidget {
  const _CosmoTable({
    required this.header,
    required this.rows,
    required this.onSurface,
    this.references = const {},
  });

  final List<String> header;
  final List<List<String>> rows;
  final Map<String, String> references;

  /// A table inside the player's own bubble reads on the primary fill, not on
  /// the raised paper.
  final bool onSurface;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    final ink = onSurface ? t.onPrimary : t.ink;
    final line = onSurface ? t.onPrimary.withValues(alpha: .35) : t.lineStrong;
    return Container(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: line),
      ),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: DataTable(
          headingRowHeight: 36,
          dataRowMinHeight: 34,
          dataRowMaxHeight: 76,
          columnSpacing: 18,
          horizontalMargin: 10,
          headingRowColor: WidgetStatePropertyAll(
              onSurface ? t.onPrimary.withValues(alpha: .12) : t.paperDeep),
          border: TableBorder(
            horizontalInside: BorderSide(color: line, width: .5),
          ),
          columns: [
            for (final cell in header)
              DataColumn(
                label: _CosmoRichText(
                  spans: parseCosmoMarkdown(cell, references: references),
                  style: QsType.micro(t)
                      .copyWith(color: ink, fontWeight: FontWeight.w800),
                  onSurface: onSurface,
                ),
              ),
          ],
          rows: [
            for (final row in rows)
              DataRow(
                cells: [
                  for (var column = 0; column < header.length; column++)
                    DataCell(_CosmoRichText(
                      spans: parseCosmoMarkdown(
                          column < row.length ? row[column] : '',
                          references: references),
                      style: QsType.micro(t).copyWith(color: ink, height: 1.4),
                      onSurface: onSurface,
                    )),
                ],
              ),
          ],
        ),
      ),
    );
  }
}

/// The writing cursor at the end of a streaming answer, pulsing the way
/// the web's does. Brass on paper, no glow.
class _StreamingCursor extends StatefulWidget {
  const _StreamingCursor();

  @override
  State<_StreamingCursor> createState() => _StreamingCursorState();
}

class _StreamingCursorState extends State<_StreamingCursor> {
  Timer? _timer;
  bool _lit = true;
  bool _reduceMotion = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final reduce = qsReduceMotion(context);
    if (reduce == _reduceMotion && _timer != null) return;
    _reduceMotion = reduce;
    _timer?.cancel();
    _timer = null;
    _lit = true;
    if (!reduce) {
      _timer = Timer.periodic(const Duration(milliseconds: 530), (_) {
        if (mounted) setState(() => _lit = !_lit);
      });
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    return Padding(
      padding: const EdgeInsets.only(top: 2),
      child: AnimatedOpacity(
        opacity: _lit ? 1 : 0.15,
        duration: _reduceMotion
            ? Duration.zero
            : const Duration(milliseconds: 180),
        child: Container(
          width: 8,
          height: 16,
          decoration: BoxDecoration(
            color: t.accent,
            borderRadius: BorderRadius.circular(2),
          ),
        ),
      ),
    );
  }
}

/// The working state: what the screen is doing, as steps rather than a spinner
/// that says nothing. Each step is a chip; the one in hand is filled, the ones
/// behind it are checked, the one ahead is quiet.
class _WorkingBubble extends StatelessWidget {
  const _WorkingBubble({required this.stage, required this.hasAttachment});

  final CosmoStage stage;
  final bool hasAttachment;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    // (label, stage) in the order a turn actually takes them. A step is
    // done once the stage has moved past it, current while it is the stage,
    // and not started before that — never three spinners at once.
    final steps = <(String, CosmoStage)>[
      if (hasAttachment) ('بيقرأ المرفق', CosmoStage.reading),
      ('السؤال عند Cosmo', CosmoStage.thinking),
      ('بيكتب الرد', CosmoStage.writing),
    ];
    return Align(
      alignment: AlignmentDirectional.centerEnd,
      child: Container(
        margin: const EdgeInsets.only(bottom: QsSpace.sm),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        decoration: BoxDecoration(
          color: t.paperRaised,
          borderRadius: const BorderRadiusDirectional.only(
            topStart: Radius.circular(18),
            topEnd: Radius.circular(18),
            bottomStart: Radius.circular(18),
            bottomEnd: Radius.circular(6),
          ),
          border: Border.all(color: t.lineStrong),
          boxShadow: t.hardShadow(dx: 2, dy: 2),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            CosmoMascot(
                state: stage == CosmoStage.stopping
                    ? MascotState.waiting
                    : MascotState.thinking,
                size: 76),
            const SizedBox(width: 10),
            Flexible(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                for (final step in steps)
                  Builder(builder: (context) {
                    final stepState =
                        cosmoStepState(stage: stage, step: step.$2);
                    final done = stepState == CosmoStepState.done;
                    final current = stepState == CosmoStepState.current;
                    return Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 10, vertical: 6),
                      decoration: BoxDecoration(
                        color: done ? t.primaryFill : t.paperDeep,
                        borderRadius: BorderRadius.circular(999),
                        border: Border.all(
                            color: done
                                ? t.brass
                                : current
                                    ? t.accent
                                    : t.lineStrong),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (done) ...[
                            Icon(Icons.check_rounded,
                                size: 12, color: t.onPrimary),
                            const SizedBox(width: 4),
                          ] else if (current) ...[
                            SizedBox(
                              width: 9,
                              height: 9,
                              child: qsReduceMotion(context)
                                  ? Icon(Icons.hourglass_top_rounded,
                                      size: 10, color: t.accent)
                                  : CircularProgressIndicator(
                                      strokeWidth: 1.6, color: t.accent),
                            ),
                            const SizedBox(width: 5),
                          ] else ...[
                            Container(
                              width: 7,
                              height: 7,
                              decoration: BoxDecoration(
                                  color: t.inkFaint, shape: BoxShape.circle),
                            ),
                            const SizedBox(width: 5),
                          ],
                          // Flexible: the well is a touch narrower than the
                          // page was, and a chip's label has to give way
                          // rather than overflow it.
                          Flexible(
                            child: Text(step.$1,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: QsType.micro(t).copyWith(
                                    color: done
                                        ? t.onPrimary
                                        : current
                                            ? t.ink
                                            : t.inkSoft,
                                    fontWeight: done || current
                                        ? FontWeight.w700
                                        : null)),
                          ),
                        ],
                      ),
                    );
                  }),
              ],
            ),
                  const SizedBox(height: 6),
                  Semantics(
                    liveRegion: true,
                    child: Text(
                        switch (stage) {
                          CosmoStage.reading => 'Cosmo بيقرأ المرفق…',
                          CosmoStage.writing => 'Cosmo بيكتب الرد…',
                          CosmoStage.stopping => 'بوقف الرد…',
                          _ => 'Cosmo بيفكّر…',
                        },
                        style: QsType.micro(t)),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

}

/// The quiz the server built, under the words: title, size, difficulty, and
/// the one thing the member wants from it, opening the quiz.
class _CosmoQuizCard extends StatelessWidget {
  const _CosmoQuizCard({required this.quiz, this.onOpen});

  final CosmoQuizCardData quiz;
  final VoidCallback? onOpen;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      margin: const EdgeInsets.only(top: 10),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: theme.colorScheme.outlineVariant),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            quiz.title,
            style: theme.textTheme.titleSmall
                ?.copyWith(fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 4),
          Text(
            '${quiz.questionCount} سؤال · ${quiz.difficulty}',
            style: theme.textTheme.bodySmall,
          ),
          if (onOpen != null) ...[
            const SizedBox(height: 10),
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: FilledButton.tonal(
                onPressed: onOpen,
                child: const Text('ابدأ الاختبار'),
              ),
            ),
          ],
        ],
      ),
    );
  }
}
