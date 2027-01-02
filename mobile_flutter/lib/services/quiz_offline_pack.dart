import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import 'offline_queue.dart' show QsStorageLock;

/// One entered quiz, kept on the phone with its answer key so it can be
/// solved and checked with no connection at all.
///
/// Youssef asked for this explicitly (2026-12-20): «الإجابات تتسحب من
/// قاعدة البيانات أول ما المستخدم يدخل الاختبار، عشان ممكن يحل بعدين
/// أو أوفلاين». The trade-off is stated plainly: a key on the device can
/// be read by whoever holds the device. It is kept as narrow as that
/// request allows — only the quiz actually entered, only for the account
/// that entered it, a handful of quizzes at most, and gone after a week
/// or on sign-out. The server still grades the stored attempt when it
/// syncs; the local key only drives the instant right/wrong colours and
/// the provisional score shown offline.
class QuizOfflinePack {
  const QuizOfflinePack({
    required this.quizId,
    required this.ownerUid,
    required this.fetchedAtMs,
    required this.quiz,
  });

  final String quizId;
  final String ownerUid;
  final int fetchedAtMs;

  /// The raw quiz map as the server sent it, questions carrying
  /// correctIndex / correctAnswer.
  final Map<String, dynamic> quiz;

  /// One entry per stored row, in stored order: a non-map row keeps
  /// its slot as an empty map. Callers address this list (and
  /// [verdict]/[localScore]) by server position, so compacting a
  /// malformed row out would shift every later question onto its
  /// neighbour's key and answers.
  List<Map<String, dynamic>> get questions {
    final raw = _questionRows(quiz);
    if (raw == null) return const [];
    return [
      // Frozen deep copies: a shallow copy shared the nested
      // options list with the pack, so a caller mutating a row it
      // was handed rewrote the key the next verdict judges by.
      for (final row in raw)
        if (row is Map) _frozenMap(row) else const <String, dynamic>{},
    ];
  }

  /// Whether any question the member is actually shown carries a
  /// key. A keyed-but-unshown row (blank text, fewer than two real
  /// options) judges nothing on screen, so counting it here claimed
  /// offline verdicts the pack could never deliver.
  bool get hasKey =>
      questions.any((q) => _isShownObjective(q) && correctIndexOf(q) != null);

  /// Whether any stored row is a question the detail screen would
  /// present at all (objective or essay). A pack with none is a
  /// glitched fetch, not a quiz: saving it would overwrite a good
  /// pack with an empty paper.
  bool get hasShownQuestion => questions.any(_isShownQuestion);

  /// The correct option position for one raw question, or null when the
  /// question carries no usable key (an essay, or a keyless row).
  static int? correctIndexOf(Map<String, dynamic> question) {
    // An essay is graded by a person even if a stale key rides along
    // in its row; judging it here would count it as objective. The
    // essay spelling may sit in either alias ("open_ended" included)
    // beside a blank or "mcq" other alias.
    if (_isEssayRow(question)) return null;
    final options = question['options'];
    if (options is! List || options.isEmpty) return null;
    // First usable alias: a blank/fractional first field must not
    // shadow the valid second one in a merged row. Usable means
    // naming a real option: an index past the options (or on a
    // blank slot) and an answer text naming no option are stale
    // copies, so a later alias that does name an option wins over
    // them instead of the key vanishing with the first field.
    final indexCandidates =
        _integralCandidates(question, const ['correctIndex', 'correct_index']);
    final answerCandidates =
        _scalarCandidates(question, const ['correctAnswer', 'correct_answer']);
    var answer = answerCandidates.isEmpty ? '' : answerCandidates.first;
    for (final candidate in answerCandidates) {
      if (options.any((o) => _scalarText(o) == candidate)) {
        answer = candidate;
        break;
      }
    }
    final byText = answer.isEmpty
        ? -1
        : options.indexWhere((o) => _scalarText(o) == answer);
    // Index aliases landing on a non-blank option, in alias order.
    // A key pointing at a blank/non-scalar option names nothing;
    // judging every pick against "" would fabricate verdicts.
    final byPositions = [
      for (final candidate in indexCandidates)
        if (candidate >= 0 &&
            candidate < options.length &&
            _scalarText(options[candidate]).isNotEmpty)
          candidate,
    ];
    if (byText >= 0) {
      // The model (and the server, which grades submitted texts)
      // lets a disagreeing answer text win over the stored
      // position; judging by position alone here made the offline
      // verdict contradict both. An index alias pointing at a copy
      // of that same text keeps its exact copy.
      for (final position in byPositions) {
        if (_scalarText(options[position]) == answer) return position;
      }
      return byText;
    }
    return byPositions.isEmpty ? null : byPositions.first;
  }

  /// Instant verdict for one pick, or null when this pack cannot judge
  /// it (essay / keyless) — never a guess dressed as a verdict.
  bool? verdict(int questionIndex, int selectedIndex) {
    if (questionIndex < 0) return null;
    final raw = _questionRows(quiz);
    if (raw == null) return null;
    // Server indexing, as [questions]: a non-map row still occupies
    // its position. Only the judged row is copied — this runs on
    // every tap, so it must not rebuild the whole question list to
    // answer for one question.
    for (var seen = 0; seen < raw.length; seen++) {
      final row = raw[seen];
      if (seen == questionIndex) {
        if (row is! Map) return null;
        final question = _stringMap(row);
        // A row the detail filter never presented was never picked
        // from; judging it anyway pinned a verdict on a question
        // the member never saw (and [localScore] excludes it).
        if (!_isShownObjective(question)) return null;
        final key = correctIndexOf(question);
        if (key == null) return null;
        final options = question['options'];
        // A pick outside the stored options is a stale index, not
        // a wrong answer: unknown lets the caller fall back to the
        // server instead of locking in a fabricated "wrong".
        if (options is! List ||
            selectedIndex < 0 ||
            selectedIndex >= options.length) {
          return null;
        }
        // Judge by the correct option's text, exactly as
        // [localScore] does: duplicate option texts made the second
        // copy verdict-wrong by index while the score counted the
        // same pick right (and a key recovered from correctAnswer
        // text only ever names the first copy).
        return _scalarText(options[selectedIndex]) == _scalarText(options[key]);
      }
    }
    return null;
  }

  /// Provisional offline score over the objective questions the
  /// member was actually shown, [answers] in server positions:
  /// essays sit outside both numbers until a person grades them, and
  /// so do rows the detail filter never presented (blank text, fewer
  /// than two real options) — counting a keyed-but-unshown row
  /// deflated the percentage, while dropping a shown-but-keyless
  /// objective question inflated it. An unanswered shown question
  /// still counts in the total.
  ({int score, int total}) localScore(List<String?> answers) {
    var score = 0;
    var total = 0;
    final all = questions;
    for (var i = 0; i < all.length; i++) {
      final question = all[i];
      if (!_isShownObjective(question)) continue;
      final options = question['options'];
      total++;
      final key = correctIndexOf(question);
      final chosen = i < answers.length ? answers[i] : null;
      if (key == null || chosen == null || chosen.trim().isEmpty) continue;
      // Score by the correct option's text, not by the first index
      // carrying the chosen text: duplicate option texts made a
      // correct pick on the second copy score 0 while the per-tap
      // verdict (by index) said correct.
      if (options is List &&
          key < options.length &&
          _scalarText(options[key]) == chosen.trim()) {
        score++;
      }
    }
    return (score: score, total: total);
  }

  Map<String, dynamic> toMap() => {
        'quiz_id': quizId,
        'owner_uid': ownerUid,
        'fetched_at_ms': fetchedAtMs,
        // A deep copy: handing out the pack's own quiz map let a
        // caller editing the map rewrite the paper and key this
        // pack still judges by.
        'quiz': _deepCopyMap(quiz),
      };

  static QuizOfflinePack? fromMap(Map<String, dynamic> map) {
    final quizId = _firstId(map, const ['quiz_id', 'quizId']);
    final ownerUid = _firstId(map, const ['owner_uid', 'ownerUid']);
    final quiz = map['quiz'];
    if (quizId.isEmpty || ownerUid.isEmpty || quiz is! Map) return null;
    // The quiz inside must be the quiz the row claims: a row whose
    // inner id names a different quiz would serve that quiz's paper
    // and key under this quiz's slot (and submit against the inner
    // id). An absent inner id is tolerated — older rows omit it.
    final innerId =
        _firstId(_stringMap(quiz), const ['id', 'quiz_id', 'quizId']);
    if (innerId.isNotEmpty && innerId != quizId) return null;
    return QuizOfflinePack(
      quizId: quizId,
      ownerUid: ownerUid,
      // A string/NaN timestamp must not throw the cast and get the
      // whole pack deleted as corrupt; unparseable reads as epoch,
      // which the expiry check then removes.
      // A zero/negative first alias is corruption, not a fetch
      // time; it must not bury a real timestamp in the second
      // alias and get a fresh pack discarded as epoch-expired.
      fetchedAtMs:
          _firstPositiveIntegral(map, const ['fetched_at_ms', 'fetchedAtMs']) ??
              _firstIntegral(map, const ['fetched_at_ms', 'fetchedAtMs']) ??
              0,
      // Deep-frozen: a decoded pack is cached and handed to every
      // tap; a caller mutating the map it received must not rewrite
      // the key the next verdict judges by.
      quiz: _frozenMap(quiz),
    );
  }
}

/// Text from a scalar payload value; nulls and nested maps/lists are
/// blank, never their `toString()` ("null", "{...}") judged as an
/// option or an answer. Booleans are content (a true/false row
/// stored as JSON booleans), and an integral double reads in its
/// integer form, matching the model: options [1.0, 2.0] beside
/// correctAnswer 1 named no matching option while the double kept
/// its ".0". String values are never rewritten.
String _scalarText(dynamic value) {
  if (value is String) return value.trim();
  if (value is bool) return '$value';
  if (value is num && value.isFinite) {
    if (value is double &&
        value == value.truncateToDouble() &&
        value.abs() < 9007199254740992) {
      return '${value.toInt()}';
    }
    return '$value';
  }
  return '';
}

/// The first alias carrying usable text; a blank/non-scalar first
/// alias must not shadow a valid later one in a merged row.
String _firstScalar(Map<String, dynamic> map, List<String> keys) {
  for (final key in keys) {
    final text = _scalarText(map[key]);
    if (text.isNotEmpty) return text;
  }
  return '';
}

/// An id from a persisted row: like [_scalarText], except an
/// integral number reads as its integer form. A quiz id stored as
/// 123.0 must still match the "123" a load asks for, instead of
/// reading as a different quiz and getting the pack discarded.
String _idText(dynamic value) {
  // A boolean is corruption, not the id "true".
  if (value is bool) return '';
  if (value is num &&
      value.isFinite &&
      value.abs() < 9007199254740992 &&
      value == value.truncate()) {
    return '${value.toInt()}';
  }
  return _scalarText(value);
}

/// Every alias carrying usable text, in alias order.
List<String> _scalarCandidates(Map<String, dynamic> map, List<String> keys) => [
      for (final key in keys)
        if (_scalarText(map[key]).isNotEmpty) _scalarText(map[key]),
    ];

/// The question rows under whichever list key carries them: a
/// merged payload may name the paper `items` beside an empty or
/// absent `questions`, and reading only `questions` saved (or
/// served) an empty paper. Mirrors the detail model's reading so
/// the pack and the screen speak about the same questions.
List<dynamic>? _questionRows(Map<dynamic, dynamic> quiz) {
  List<dynamic>? firstList;
  for (final key in const ['questions', 'items']) {
    final value = quiz[key];
    if (value is List) {
      if (value.isNotEmpty) return value;
      firstList ??= value;
    }
  }
  return firstList;
}

/// A mutable deep copy with string keys, whatever key types the
/// nested rows arrived with.
Map<String, dynamic> _deepCopyMap(Map<dynamic, dynamic> map) => {
      for (final entry in map.entries)
        '${entry.key}': _deepCopyValue(entry.value),
    };

dynamic _deepCopyValue(dynamic value) {
  if (value is Map) return _deepCopyMap(value);
  if (value is List) return [for (final item in value) _deepCopyValue(item)];
  return value;
}

String _firstId(Map<String, dynamic> map, List<String> keys) {
  for (final key in keys) {
    final id = _idText(map[key]);
    if (id.isNotEmpty) return id;
  }
  return '';
}

Map<String, dynamic> _stringMap(Map<dynamic, dynamic> map) => {
      for (final entry in map.entries) '${entry.key}': entry.value,
    };

/// A deep-frozen copy: every nested map/list unmodifiable, so a
/// cached pack's paper and key cannot be rewritten through a
/// reference a caller was handed.
Map<String, dynamic> _frozenMap(Map<dynamic, dynamic> map) =>
    Map<String, dynamic>.unmodifiable({
      for (final entry in map.entries)
        '${entry.key}': _frozenValue(entry.value),
    });

dynamic _frozenValue(dynamic value) {
  if (value is Map) return _frozenMap(value);
  if (value is List) {
    return List<dynamic>.unmodifiable(value.map(_frozenValue));
  }
  return value;
}

/// Whether a stored row is a written question, however its type
/// alias spells it. Worker/import rows use "open_ended" and
/// "short_answer" for the same thing (the generator normalizes
/// that set); judging one objectively because only the exact
/// string "essay" was recognised marked a person-graded answer
/// against a stale key.
bool _isEssayRow(Map<String, dynamic> question) {
  for (final key in const ['type', 'questionType']) {
    // Separators are spelling, not meaning: "open ended" and
    // "short answer" are essays too, as the detail model reads
    // them; judging one here contradicted the screen.
    final type = _scalarText(question[key])
        .toLowerCase()
        .replaceAll(RegExp(r'[\s-]+'), '_');
    if (type == 'essay' ||
        type == 'open' ||
        type == 'open_ended' ||
        type == 'openended' ||
        type == 'short_answer') {
      return true;
    }
  }
  return false;
}

/// A row the detail screen presents: real text, and either a
/// written question or at least two real options. Mirrors the
/// detail filter so verdicts, scores and [QuizOfflinePack.hasKey]
/// all speak about the same paper the member saw.
bool _isShownQuestion(Map<String, dynamic> question) {
  final text =
      _firstScalar(question, const ['question', 'questionText', 'text']);
  if (text.isEmpty) return false;
  if (_isEssayRow(question)) return true;
  final options = question['options'];
  if (options is! List) return false;
  return options.where((o) => _scalarText(o).isNotEmpty).length >= 2;
}

bool _isShownObjective(Map<String, dynamic> question) =>
    !_isEssayRow(question) && _isShownQuestion(question);

/// A number from a numeric string, Arabic-Indic digits included:
/// generated/imported rows write "١" where a Western payload
/// writes "1", and `double.tryParse` reads the Arabic form as no
/// number at all — the key silently vanished. The Arabic decimal
/// and thousands separators ride along; nothing else is rewritten.
double? _parseNumberString(String raw) {
  final buffer = StringBuffer();
  for (final unit in raw.trim().codeUnits) {
    if (unit >= 0x660 && unit <= 0x669) {
      buffer.writeCharCode(0x30 + unit - 0x660);
    } else if (unit >= 0x6F0 && unit <= 0x6F9) {
      buffer.writeCharCode(0x30 + unit - 0x6F0);
    } else if (unit == 0x66B) {
      buffer.write('.');
    } else if (unit == 0x66C) {
      continue;
    } else if (unit == 0x2212) {
      buffer.write('-');
    } else {
      buffer.writeCharCode(unit);
    }
  }
  var text = buffer.toString();
  // Western grouping/decimal commas, as in the detail model:
  // "1,000" and "4,5" read as no number at all without this.
  if (RegExp(r'^-?\d{1,3}(,\d{3})+(\.\d+)?$').hasMatch(text)) {
    text = text.replaceAll(',', '');
  } else if (RegExp(r'^-?\d+,\d+$').hasMatch(text)) {
    text = text.replaceAll(',', '.');
  }
  return double.tryParse(text);
}

/// An exact integer from an int, an integral double (1.0), or a
/// numeric string ("1", "1.0", "١"); fractional/non-finite/
/// out-of-range values are null, never rounded onto a different
/// option.
int? _integralValue(dynamic value) {
  if (value is int) return value;
  final parsed = value is num
      ? value.toDouble()
      : value is String
          ? _parseNumberString(value)
          : null;
  if (parsed == null || !parsed.isFinite) return null;
  if (parsed != parsed.truncateToDouble()) return null;
  if (parsed >= 9223372036854775808.0 || parsed < -9223372036854775808.0) {
    return null;
  }
  return parsed.toInt();
}

/// The first alias carrying an exact integer; an invalid first
/// alias (fractional, NaN, text) does not shadow a valid second.
int? _firstIntegral(Map<String, dynamic> map, List<String> keys) {
  for (final key in keys) {
    final value = _integralValue(map[key]);
    if (value != null) return value;
  }
  return null;
}

/// Every alias carrying an exact integer, in alias order.
List<int> _integralCandidates(Map<String, dynamic> map, List<String> keys) => [
      for (final key in keys)
        if (_integralValue(map[key]) != null) _integralValue(map[key])!,
    ];

/// The first alias carrying a positive exact integer.
int? _firstPositiveIntegral(Map<String, dynamic> map, List<String> keys) {
  for (final value in _integralCandidates(map, keys)) {
    if (value > 0) return value;
  }
  return null;
}

/// The shelf of packs on this phone: per-quiz entries, newest kept,
/// expired and other accounts' packs invisible.
class QuizOfflinePackStore {
  QuizOfflinePackStore({SharedPreferences? prefs}) : _injectedPrefs = prefs;

  static final QuizOfflinePackStore instance = QuizOfflinePackStore();

  static const String _indexKey = 'qs_quiz_packs_index_v1';

  /// Legacy storage: one slot per quiz, whoever entered it last, so
  /// a second account entering the same quiz overwrote the first
  /// account's pack (and a direct account switch left the previous
  /// account's key in the slot the new account reads). Legacy rows
  /// are still loadable by their owner and swept by [clearAll]; new
  /// saves write the owner-keyed slot below and retire a same-owner
  /// legacy row, never another account's.
  static const String _legacyPackPrefix = 'qs_quiz_pack_v1_';

  /// Owner-keyed storage: `qs_quiz_pack_v2_<ownerLen>_<owner>_<quiz>`.
  /// The length prefix keeps owner/quiz parsing unambiguous whatever
  /// either id contains.
  static const String _packPrefix = 'qs_quiz_pack_v2_';

  static String _packKey(String ownerUid, String quizId) =>
      '$_packPrefix${ownerUid.length}_${ownerUid}_$quizId';

  static bool _isPackKey(String key) =>
      key.startsWith(_packPrefix) || key.startsWith(_legacyPackPrefix);

  /// (quizId, ownerUid) named by a v2 key, or null for legacy keys
  /// (whose owner only the row itself knows).
  static (String, String)? _parsePackKey(String key) {
    if (!key.startsWith(_packPrefix)) return null;
    final rest = key.substring(_packPrefix.length);
    final sep = rest.indexOf('_');
    if (sep <= 0) return null;
    final ownerLen = int.tryParse(rest.substring(0, sep));
    // A negative length from a tampered key would make the substring
    // bounds below throw inside save's eviction loop.
    if (ownerLen == null ||
        ownerLen <= 0 ||
        rest.length < sep + 1 + ownerLen + 1) {
      return null;
    }
    final ownerUid = rest.substring(sep + 1, sep + 1 + ownerLen);
    final quizId = rest.substring(sep + 1 + ownerLen + 1);
    if (ownerUid.isEmpty || quizId.isEmpty) return null;
    return (quizId, ownerUid);
  }

  /// Only the last few entered quizzes ride on the phone.
  static const int maxPacks = 10;

  /// A week is plenty for «أحل بعدين»; older than that the key leaves.
  static const Duration maxAge = Duration(days: 7);

  /// Encoded-size ceiling for one stored pack. A quiz holds at
  /// most 200 questions of text, so a multi-megabyte row is a
  /// glitched/tampered payload (an inlined image, a runaway
  /// explanation): storing it bloats every preferences read on
  /// the phone and evicts real packs, and decoding one on load
  /// stalls the tap that asked. Oversized saves are refused and
  /// oversized rows discarded, keeping any good pack standing.
  static const int maxStoredChars = 4 * 1024 * 1024;

  final SharedPreferences? _injectedPrefs;

  /// Serializes save/clear: concurrent saves read-modify-wrote the
  /// index and the loser's pack became an orphan the shelf bound
  /// never evicted, and a save interleaved with sign-out's clear
  /// wrote the answer key back after the purge.
  Future<void> _mutationChain = Future<void>.value();

  Future<T> _serialized<T>(Future<T> Function() op) {
    final result = _mutationChain.then((_) => op());
    _mutationChain = result.then<void>((_) {}, onError: (_) {});
    return result;
  }

  /// Decoded packs, keyed by (quizId, ownerUid), each kept beside the
  /// exact stored string it was decoded from. The verdict path loads
  /// the pack on every tap; without this, every tap re-ran base64 +
  /// XOR + JSON over the whole quiz. A hit is only served while
  /// preferences still hold that same string, so a save/clear through
  /// any store instance (or a tampered row) misses and re-reads, and
  /// expiry is re-checked on every load, hit or not.
  final Map<(String, String), ({String raw, QuizOfflinePack pack})> _cache = {};

  void _forgetQuiz(String quizId) =>
      _cache.removeWhere((key, _) => key.$1 == quizId);

  void _forgetPack(String quizId, String ownerUid) =>
      _cache.remove((quizId, ownerUid));

  /// Bumped by every save/clear in this isolate. A load that started
  /// before a clear must not re-cache (or serve) a key the clear
  /// took off the phone while the load was in flight.
  int _generation = 0;

  void _remember(String raw, QuizOfflinePack pack) {
    final key = (pack.quizId, pack.ownerUid);
    _cache.remove(key);
    _cache[key] = (raw: raw, pack: pack);
    // The shelf holds at most [maxPacks]; memory holds no more.
    while (_cache.length > maxPacks) {
      _cache.remove(_cache.keys.first);
    }
  }

  /// A fetch time far in the future (clock moved, row tampered
  /// with) would otherwise keep the key alive indefinitely. A
  /// small negative age is just clock skew between the fetch and
  /// the check, so it clamps to fresh instead of expiring a pack
  /// the member entered a minute ago.
  static bool _expired(QuizOfflinePack pack) {
    final ageMs = DateTime.now().millisecondsSinceEpoch - pack.fetchedAtMs;
    if (ageMs < 0) return ageMs < -Duration(days: 1).inMilliseconds;
    return ageMs > maxAge.inMilliseconds;
  }

  Future<SharedPreferences> _prefs() async {
    final injected = _injectedPrefs;
    if (injected != null) return injected;
    return SharedPreferences.getInstance();
  }

  /// A stored value of the wrong type (a tampered or legacy row)
  /// makes `getString` throw, which would wedge every load/save on
  /// that row. Read untyped and check: a wrong-typed row reads as
  /// absent, and the next save/clear overwrites or removes it.
  static String? _stringPref(SharedPreferences prefs, String key) {
    final value = prefs.get(key);
    return value is String ? value : null;
  }

  /// Indexed pack storage keys, oldest first. Legacy index rows
  /// named bare quiz ids; they normalize to their legacy slot.
  List<String> _index(SharedPreferences prefs) {
    final raw = _stringPref(prefs, _indexKey);
    // Ten short keys never approach this; a giant index string is
    // tampered, and decoding it would stall every save. The
    // rebuild recovers the real rows as orphans without it.
    if (raw == null || raw.isEmpty || raw.length > 64 * 1024) return [];
    try {
      final decoded = jsonDecode(raw);
      if (decoded is List) {
        // The shelf holds at most [maxPacks]; an index naming far
        // more is corrupt or tampered, and walking all of it (with
        // the rebuild's per-entry removal) would stall every save.
        // The newest entries are the tail, so keep those; rows the
        // cap drops are recovered as orphans by the rebuild.
        final entries = decoded.length > 128
            ? decoded.sublist(decoded.length - 128)
            : decoded;
        return [
          for (final entry in entries)
            if (_isPackKey(entry.toString()))
              entry.toString()
            else
              '$_legacyPackPrefix$entry',
        ];
      }
    } catch (_) {}
    return [];
  }

  /// The shelf as it actually stands: every pack row in preferences,
  /// indexed order preserved, rows the index lost (corrupt index,
  /// kill mid-save) recovered at the front as the oldest so the
  /// shelf bound evicts them first instead of orphaning them
  /// forever. Rows already gone drop out.
  List<String> _rebuiltIndex(SharedPreferences prefs, {String? excludeKey}) {
    final present = {
      for (final key in prefs.getKeys())
        if (_isPackKey(key) && key != excludeKey) key,
    };
    // A duplicated index entry must not count twice against the
    // shelf bound and evict a real pack to make room for a phantom;
    // the last occurrence is the newest position.
    final indexed = <String>[];
    for (final key in _index(prefs)) {
      if (!present.contains(key)) continue;
      indexed.remove(key);
      indexed.add(key);
    }
    final orphans = present.difference(indexed.toSet()).toList()..sort();
    return [...orphans, ...indexed];
  }

  // Stored obfuscated (XOR + base64), never as a plain readable answer
  // list in preferences. This is not encryption against the device
  // owner — nothing on-device can be — it only stops casual reading.
  static String _encode(String raw) {
    final bytes = utf8.encode(raw);
    return 'v2:${base64Encode([
          for (var i = 0; i < bytes.length; i++) bytes[i] ^ 0x5A ^ (i & 0xFF)
        ])}';
  }

  static String _decode(String raw) {
    if (!raw.startsWith('v2:')) return raw;
    final bytes = base64Decode(raw.substring(3));
    return utf8.decode([
      for (var i = 0; i < bytes.length; i++) bytes[i] ^ 0x5A ^ (i & 0xFF),
    ]);
  }

  Future<void> save(QuizOfflinePack pack) {
    // Snapshot the quiz map now, before the mutation queue: the
    // caller still holds the map it handed over, and mutating it
    // while this save waits behind another would store a paper
    // (or a different quiz's paper) nobody asked to save.
    // A deep copy with string keys: a JSON round trip threw on
    // nested rows keyed by non-strings (which the pack's own
    // readers stringify happily), so such a pack silently never
    // saved. Values JSON cannot encode still refuse at encode
    // time in [_save], as before.
    final snapshot = QuizOfflinePack(
      quizId: pack.quizId,
      ownerUid: pack.ownerUid,
      fetchedAtMs: pack.fetchedAtMs,
      quiz: _deepCopyMap(pack.quiz),
    );
    return _serialized(() => QsStorageLock.run(() => _save(snapshot)));
  }

  Future<void> _save(QuizOfflinePack pack) async {
    _generation++;
    // An unowned/unnamed pack can never be loaded back, yet would
    // still occupy a shelf slot and evict a real one. Ids are stored
    // trimmed so save and load name the same slot.
    final quizId = pack.quizId.trim();
    final ownerUid = pack.ownerUid.trim();
    if (quizId.isEmpty || ownerUid.isEmpty) return;
    // An already-expired pack (fetched over a week ago, or stamped
    // far in the future) can never be loaded back, yet saving it
    // would overwrite a good pack for this quiz and evict another
    // quiz's pack to make room. Refuse it and keep what stands.
    if (_expired(pack)) return;
    // A pack whose inner quiz names a different quiz, or which
    // carries no question the member could be shown, is a glitched
    // fetch: storing it would overwrite a good pack with another
    // quiz's paper (or an empty one) under this quiz's slot.
    final innerId = _firstId(pack.quiz, const ['id', 'quiz_id', 'quizId']);
    if ((innerId.isNotEmpty && innerId != quizId) || !pack.hasShownQuestion) {
      return;
    }
    if (quizId != pack.quizId || ownerUid != pack.ownerUid) {
      pack = QuizOfflinePack(
        quizId: quizId,
        ownerUid: ownerUid,
        fetchedAtMs: pack.fetchedAtMs,
        quiz: pack.quiz,
      );
    }
    final prefs = await _prefs();
    // See other isolates' writes before rebuilding the shelf, so
    // this save does not evict or orphan a pack they just landed.
    try {
      await prefs.reload();
    } catch (_) {}
    final key = _packKey(pack.ownerUid, pack.quizId);
    // A quiz map that cannot be encoded (a NaN, a live object) is
    // a refused save, like a refused write: fail soft and leave the
    // pack already on the shelf standing instead of throwing.
    final String raw;
    try {
      raw = _encode(jsonEncode(pack.toMap()));
    } catch (_) {
      return;
    }
    if (raw.length > maxStoredChars) return;
    // Rows that are empty or of the wrong type are never a pack
    // anyone can load, yet they count against the shelf and evict
    // real packs to make room for themselves. They carry no
    // readable key and no owner, so pruning them here cannot take
    // another account's usable pack.
    for (final storedKey in prefs.getKeys().toList()) {
      if (!_isPackKey(storedKey)) continue;
      final value = _stringPref(prefs, storedKey);
      if (value != null && value.isNotEmpty) continue;
      final parsed = _parsePackKey(storedKey);
      if (parsed != null) {
        _forgetPack(parsed.$1, parsed.$2);
      } else {
        _forgetQuiz(storedKey.substring(_legacyPackPrefix.length));
      }
      try {
        await prefs.remove(storedKey);
      } catch (_) {}
    }
    bool stored;
    try {
      stored = await prefs.setString(key, raw);
    } catch (_) {
      stored = false;
    }
    // This account's decoded copy is stale the moment a new pack
    // lands (or fails to). Another account's pack for the same quiz
    // is a different slot now and stays valid.
    _forgetPack(pack.quizId, pack.ownerUid);
    // A refused write must not mutate the index or evict a real pack
    // to make room for one that never landed.
    if (!stored) return;
    // Retire a same-owner legacy row for this quiz (migration); a
    // legacy row belonging to another account, or unreadable, is
    // left for its owner / clearAll — never overwritten here.
    final legacyKey = '$_legacyPackPrefix${pack.quizId}';
    final legacyRaw = _stringPref(prefs, legacyKey);
    if (legacyRaw != null && _tryDecode(legacyRaw)?.ownerUid == pack.ownerUid) {
      try {
        await prefs.remove(legacyKey);
      } catch (_) {}
    }
    // Rebuild from what is actually stored: a corrupt or lost index
    // recovers its orphans here instead of leaking them past the
    // shelf bound. The pack just written is newest.
    final index = _rebuiltIndex(prefs)..remove(key);
    index.add(key);
    while (index.length > maxPacks) {
      // A dead row — expired, corrupt, oversized, or naming a
      // different quiz/owner than its slot — can never be loaded
      // by anyone, yet left standing it evicts a fresh pack to
      // make room for itself. Sweep dead rows first, wherever
      // they sit; only then evict the oldest living pack. The
      // pack just written is never swept.
      var evicted = index.first;
      for (final candidate in index) {
        if (candidate == key) continue;
        if (_isDeadRow(prefs, candidate)) {
          evicted = candidate;
          break;
        }
      }
      index.remove(evicted);
      final parsed = _parsePackKey(evicted);
      if (parsed != null) {
        _forgetPack(parsed.$1, parsed.$2);
      } else {
        _forgetQuiz(evicted.substring(_legacyPackPrefix.length));
      }
      // A refused removal leaves an orphan the next rebuild finds
      // again at the front of the shelf; it is not lost track of.
      // A throwing removal must not abort the save either: the new
      // pack is already stored and loadable by its own key.
      try {
        await prefs.remove(evicted);
      } catch (_) {}
    }
    // A refused index write likewise heals on the next save's
    // rebuild from the stored rows.
    try {
      await prefs.setString(_indexKey, jsonEncode(index));
    } catch (_) {}
    // The pack just written is the one the next taps will judge with;
    // serving it from memory skips the first decode too. Only when it
    // actually landed — a refused write must not leave a key in memory
    // that preferences never accepted. Cache the decoded copy, not
    // the caller's object: the caller still holds (and may mutate)
    // the quiz map it handed over, and the cache must keep judging
    // by what was actually stored.
    // Only the decoded copy is cached: falling back to the
    // caller's object when decoding somehow fails would cache a
    // pack that was never verified against what was stored.
    final decoded = _tryDecode(raw);
    if (decoded != null) _remember(raw, decoded);
  }

  /// Whether a stored row can never serve anyone: oversized,
  /// undecodable, expired, or naming a different quiz/owner than
  /// its slot (such a row is unreachable — each account loads by
  /// its own slot, and a legacy row serves only the quiz its slot
  /// names). A living row is remembered decoded, so repeated
  /// shelf-pressure saves do not re-decode the whole shelf.
  bool _isDeadRow(SharedPreferences prefs, String key) {
    final raw = _stringPref(prefs, key);
    if (raw == null || raw.isEmpty) return true;
    final parsed = _parsePackKey(key);
    if (parsed != null) {
      final cached = _cache[(parsed.$1, parsed.$2)];
      if (cached != null && cached.raw == raw) {
        return _expired(cached.pack);
      }
    }
    final pack = _tryDecode(raw);
    if (pack == null || _expired(pack)) return true;
    if (parsed != null) {
      if (pack.quizId != parsed.$1 || pack.ownerUid != parsed.$2) {
        return true;
      }
    } else if (pack.quizId != key.substring(_legacyPackPrefix.length)) {
      return true;
    }
    _remember(raw, pack);
    return false;
  }

  QuizOfflinePack? _tryDecode(String raw) {
    if (raw.length > maxStoredChars) return null;
    try {
      final decoded = jsonDecode(_decode(raw));
      if (decoded is Map) {
        return QuizOfflinePack.fromMap(_stringMap(decoded));
      }
    } catch (_) {}
    return null;
  }

  /// The pack for [quizId] if this account entered it recently enough.
  Future<QuizOfflinePack?> load(String quizId, String ownerUid) =>
      _load(quizId, ownerUid, retried: false);

  Future<QuizOfflinePack?> _load(String quizId, String ownerUid,
      {required bool retried}) async {
    quizId = quizId.trim();
    ownerUid = ownerUid.trim();
    if (quizId.isEmpty || ownerUid.isEmpty) return null;
    final generation = _generation;
    final prefs = await _prefs();
    // This account's slot first, then the legacy per-quiz slot. A
    // slot holding an empty or wrong-typed value is garbage, not
    // an absent pack: left in place it counts against the shelf
    // and evicts real packs, so it is removed (re-checked under
    // the mutation lock, in case a save landed meanwhile) before
    // falling through. Such a row carries no readable key or
    // owner, whichever account wrote it.
    var key = _packKey(ownerUid, quizId);
    var raw = _stringPref(prefs, key);
    if (raw == null || raw.isEmpty) {
      if (prefs.containsKey(key) &&
          await _removeInvalidPackRow(key, quizId, ownerUid)) {
        // A valid pack landed in the slot while the garbage was
        // being judged; read the shelf as it now stands.
        return retried ? null : _load(quizId, ownerUid, retried: true);
      }
      key = '$_legacyPackPrefix$quizId';
      raw = _stringPref(prefs, key);
    }
    if (raw == null || raw.isEmpty) {
      if (prefs.containsKey(key) &&
          await _removeInvalidPackRow(key, quizId, ownerUid)) {
        return retried ? null : _load(quizId, ownerUid, retried: true);
      }
      _forgetPack(quizId, ownerUid);
      return null;
    }
    // Discard the judged row, then look once more when the row
    // changed under us or a legacy row may still serve this account:
    // a corrupt/expired owner slot must not hide a good legacy pack
    // until the next tap.
    Future<QuizOfflinePack?> discard(String judgedKey, String judgedRaw) async {
      final removed =
          await _removePackIfUnchanged(judgedKey, judgedRaw, quizId, ownerUid);
      final legacyRaw = _stringPref(prefs, '$_legacyPackPrefix$quizId');
      if (!retried &&
          (!removed ||
              (judgedKey.startsWith(_packPrefix) &&
                  legacyRaw != null &&
                  legacyRaw.isNotEmpty))) {
        return _load(quizId, ownerUid, retried: true);
      }
      return null;
    }

    final cached = _cache[(quizId, ownerUid)];
    if (cached != null && (identical(cached.raw, raw) || cached.raw == raw)) {
      // Expiry is enforced on the cached copy exactly as on a fresh
      // decode: a pack that crosses the week while the app stays open
      // still leaves, key and all.
      if (_expired(cached.pack)) {
        return discard(key, raw);
      }
      return cached.pack;
    }
    if (cached != null) {
      // The stored row changed under this entry (another save, a
      // clear, a tamper): the decoded copy no longer describes it.
      _cache.remove((quizId, ownerUid));
    }
    final pack = _tryDecode(raw);
    if (pack == null) {
      // Corrupt row: take the key material off the phone instead of
      // leaving it for a later load to trip over.
      return discard(key, raw);
    }
    // Another account's pack (only reachable via the legacy slot)
    // is never cached under this account's key, never served to
    // it, and never deleted by it — even when its row names a
    // different quiz: it stays for its owner.
    if (pack.ownerUid != ownerUid) return null;
    // A pack with no shown question (stored by an older build, or
    // tampered) serves an empty paper offline; discard it like a
    // corrupt row so the member gets the honest offline error —
    // or the good legacy pack behind it — instead.
    if (pack.quizId != quizId || _expired(pack) || !pack.hasShownQuestion) {
      return discard(key, raw);
    }
    // A save/clear that ran while this load was in flight wins: if
    // the stored row is no longer the one decoded, do not serve or
    // re-cache it (a clear must not be undone by a slow load).
    if (generation != _generation && _stringPref(prefs, key) != raw) {
      return retried ? null : _load(quizId, ownerUid, retried: true);
    }
    _remember(raw, pack);
    return pack;
  }

  /// Removes a pack slot holding an empty or wrong-typed value,
  /// serialized and locked like every other mutation, re-checking
  /// after a reload that the slot is still garbage: a fresh pack
  /// saved meanwhile must not be deleted by a load that read the
  /// garbage predecessor. Returns true only when the slot turned
  /// out to hold a valid row after all, so the caller re-reads
  /// the shelf instead of falling through to an older legacy pack.
  Future<bool> _removeInvalidPackRow(
      String key, String quizId, String ownerUid) {
    return _serialized(() => QsStorageLock.run(() async {
          final prefs = await _prefs();
          try {
            await prefs.reload();
          } catch (_) {}
          final current = _stringPref(prefs, key);
          if (current != null && current.isNotEmpty) return true;
          if (!prefs.containsKey(key)) return false;
          _forgetPack(quizId, ownerUid);
          bool removed;
          try {
            removed = await prefs.remove(key);
          } catch (_) {
            removed = false;
          }
          try {
            await prefs.setString(
                _indexKey,
                jsonEncode(
                    _rebuiltIndex(prefs, excludeKey: removed ? key : null)));
          } catch (_) {}
          return false;
        }));
  }

  /// Removes one pack row, serialized with save/clear in this
  /// isolate and locked across isolates, re-checking after a
  /// reload that the row is still the one the caller judged: a
  /// fresh pack saved meanwhile (same quiz re-entered) must not be
  /// deleted by a load that read the expired/corrupt predecessor.
  /// False when the row changed and nothing was removed.
  Future<bool> _removePackIfUnchanged(
      String key, String expectedRaw, String quizId, String ownerUid) {
    return _serialized(() => QsStorageLock.run(() async {
          final prefs = await _prefs();
          try {
            await prefs.reload();
          } catch (_) {}
          if (_stringPref(prefs, key) != expectedRaw) return false;
          _forgetPack(quizId, ownerUid);
          bool removed;
          try {
            removed = await prefs.remove(key);
          } catch (_) {
            removed = false;
          }
          // Rebuild the index from stored rows either way: it heals
          // a corrupt index, and if the removal was refused the row
          // stays indexed (front-of-shelf orphan) instead of lost.
          try {
            await prefs.setString(
                _indexKey,
                jsonEncode(
                    _rebuiltIndex(prefs, excludeKey: removed ? key : null)));
          } catch (_) {}
          return removed;
        }));
  }

  /// Sign-out takes every key off the phone with it.
  Future<void> clearAll() => _serialized(() => QsStorageLock.run(_clearAll));

  Future<void> _clearAll() async {
    _generation++;
    // Memory first: even if a preferences write below fails, no
    // decoded key survives sign-out in this process.
    _cache.clear();
    final prefs = await _prefs();
    try {
      await prefs.reload();
    } catch (_) {}
    // Every pack row actually stored, indexed or orphan (a pack
    // written just before a kill, or after the index was lost):
    // sign-out must not leave answer keys behind just because the
    // index never recorded them. A refused removal stays findable
    // by the next clear/save scan, and the index goes last.
    // One throwing removal must not stop the rest: sign-out is
    // exactly when every remaining key still has to leave.
    for (final key in prefs.getKeys().toList()) {
      if (!_isPackKey(key)) continue;
      try {
        await prefs.remove(key);
      } catch (_) {}
    }
    try {
      await prefs.remove(_indexKey);
    } catch (_) {}
  }
}
