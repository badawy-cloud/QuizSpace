import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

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

  List<Map<String, dynamic>> get questions {
    final raw = quiz['questions'];
    if (raw is! List) return const [];
    return [
      for (final row in raw)
        if (row is Map) Map<String, dynamic>.from(row),
    ];
  }

  bool get hasKey => questions.any((q) => correctIndexOf(q) != null);

  /// The correct option position for one raw question, or null when the
  /// question carries no usable key (an essay, or a keyless row).
  static int? correctIndexOf(Map<String, dynamic> question) {
    final options = question['options'];
    if (options is! List || options.isEmpty) return null;
    final rawIndex = question['correctIndex'] ?? question['correct_index'];
    final parsed =
        rawIndex is int ? rawIndex : int.tryParse('${rawIndex ?? ''}');
    if (parsed != null && parsed >= 0 && parsed < options.length) {
      return parsed;
    }
    final answer =
        (question['correctAnswer'] ?? question['correct_answer'] ?? '')
            .toString()
            .trim();
    if (answer.isEmpty) return null;
    final byText = options.indexWhere((o) => o.toString().trim() == answer);
    return byText >= 0 ? byText : null;
  }

  /// Instant verdict for one pick, or null when this pack cannot judge
  /// it (essay / keyless) — never a guess dressed as a verdict.
  bool? verdict(int questionIndex, int selectedIndex) {
    if (questionIndex < 0) return null;
    final raw = quiz['questions'];
    if (raw is! List) return null;
    // Same indexing as [questions] (non-map rows are skipped), but only
    // the judged row is copied — this runs on every tap, so it must not
    // rebuild the whole question list to answer for one question.
    var seen = 0;
    for (final row in raw) {
      if (row is! Map) continue;
      if (seen == questionIndex) {
        final key = correctIndexOf(Map<String, dynamic>.from(row));
    if (key == null) return null;
    return selectedIndex == key;
  }
      seen++;
    }
    return null;
  }

  /// Provisional offline score over the objective questions, counted
  /// the way the server counts: essays are not objective picks, so they
  /// sit outside both numbers until a person grades them.
  ({int score, int total}) localScore(List<String?> answers) {
    var score = 0;
    var total = 0;
    final all = questions;
    for (var i = 0; i < all.length; i++) {
      final key = correctIndexOf(all[i]);
      if (key == null) continue;
      total++;
      final chosen = i < answers.length ? answers[i] : null;
      if (chosen == null) continue;
      final options = all[i]['options'];
      // Score by the correct option's text, not by the first index
      // carrying the chosen text: duplicate option texts made a
      // correct pick on the second copy score 0 while the per-tap
      // verdict (by index) said correct.
      if (options is List &&
          key < options.length &&
          options[key].toString() == chosen) {
        score++;
      }
    }
    return (score: score, total: total);
  }

  Map<String, dynamic> toMap() => {
        'quiz_id': quizId,
        'owner_uid': ownerUid,
        'fetched_at_ms': fetchedAtMs,
        'quiz': quiz,
      };

  static QuizOfflinePack? fromMap(Map<String, dynamic> map) {
    final quizId = (map['quiz_id'] ?? '').toString();
    final ownerUid = (map['owner_uid'] ?? '').toString();
    final quiz = map['quiz'];
    if (quizId.isEmpty || ownerUid.isEmpty || quiz is! Map) return null;
    return QuizOfflinePack(
      quizId: quizId,
      ownerUid: ownerUid,
      fetchedAtMs: (map['fetched_at_ms'] as num?)?.toInt() ?? 0,
      quiz: Map<String, dynamic>.from(quiz),
    );
  }
}

/// The shelf of packs on this phone: per-quiz entries, newest kept,
/// expired and other accounts' packs invisible.
class QuizOfflinePackStore {
  QuizOfflinePackStore({SharedPreferences? prefs}) : _injectedPrefs = prefs;

  static final QuizOfflinePackStore instance = QuizOfflinePackStore();

  static const String _indexKey = 'qs_quiz_packs_index_v1';
  static const String _packPrefix = 'qs_quiz_pack_v1_';

  /// Only the last few entered quizzes ride on the phone.
  static const int maxPacks = 10;

  /// A week is plenty for «أحل بعدين»; older than that the key leaves.
  static const Duration maxAge = Duration(days: 7);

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

  void _remember(String raw, QuizOfflinePack pack) {
    final key = (pack.quizId, pack.ownerUid);
    _cache.remove(key);
    _cache[key] = (raw: raw, pack: pack);
    // The shelf holds at most [maxPacks]; memory holds no more.
    while (_cache.length > maxPacks) {
      _cache.remove(_cache.keys.first);
    }
  }

  /// A future fetch time (clock moved, row tampered with) would
  /// otherwise keep the key alive indefinitely.
  static bool _expired(QuizOfflinePack pack) {
    final age = DateTime.now().millisecondsSinceEpoch - pack.fetchedAtMs;
    return age < 0 || age > maxAge.inMilliseconds;
  }

  Future<SharedPreferences> _prefs() async {
    final injected = _injectedPrefs;
    if (injected != null) return injected;
    return SharedPreferences.getInstance();
  }

  Future<List<String>> _index(SharedPreferences prefs) async {
    final raw = prefs.getString(_indexKey);
    if (raw == null || raw.isEmpty) return [];
    try {
      final decoded = jsonDecode(raw);
      if (decoded is List) {
        return [for (final id in decoded) id.toString()];
      }
    } catch (_) {}
    return [];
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

  Future<void> save(QuizOfflinePack pack) =>
      _serialized(() => _save(pack));

  Future<void> _save(QuizOfflinePack pack) async {
    final prefs = await _prefs();
    final raw = _encode(jsonEncode(pack.toMap()));
    final stored = await prefs.setString('$_packPrefix${pack.quizId}', raw);
    // Whatever was decoded for this quiz before — any account — is
    // stale the moment a new pack lands (or fails to).
    _forgetQuiz(pack.quizId);
    // A refused write must not mutate the index or evict a real pack
    // to make room for one that never landed.
    if (!stored) return;
    final index = await _index(prefs);
    index.remove(pack.quizId);
    index.add(pack.quizId);
    // Index rows whose pack file is already gone (expired, cleared)
    // must not count toward the shelf or evict a real pack.
    index.removeWhere(
      (quizId) =>
        quizId != pack.quizId &&
          prefs.getString('$_packPrefix$quizId') == null,
    );
    while (index.length > maxPacks) {
      final evicted = index.removeAt(0);
      _forgetQuiz(evicted);
      await prefs.remove('$_packPrefix$evicted');
    }
    await prefs.setString(_indexKey, jsonEncode(index));
    // The pack just written is the one the next taps will judge with;
    // serving it from memory skips the first decode too. Only when it
    // actually landed — a refused write must not leave a key in memory
    // that preferences never accepted.
    _remember(raw, pack);
  }

  /// The pack for [quizId] if this account entered it recently enough.
  Future<QuizOfflinePack?> load(String quizId, String ownerUid) async {
    if (quizId.isEmpty || ownerUid.isEmpty) return null;
    final prefs = await _prefs();
    final raw = prefs.getString('$_packPrefix$quizId');
    if (raw == null || raw.isEmpty) {
      _forgetQuiz(quizId);
      return null;
    }
    final cached = _cache[(quizId, ownerUid)];
    if (cached != null && (identical(cached.raw, raw) || cached.raw == raw)) {
      // Expiry is enforced on the cached copy exactly as on a fresh
      // decode: a pack that crosses the week while the app stays open
      // still leaves, key and all.
      if (_expired(cached.pack)) {
        await _removePack(prefs, quizId);
        return null;
      }
      return cached.pack;
    }
    if (cached != null) {
      // The stored row changed under this entry (another save, a
      // clear, a tamper): the decoded copy no longer describes it.
      _cache.remove((quizId, ownerUid));
    }
    QuizOfflinePack? pack;
    try {
      final decoded = jsonDecode(_decode(raw));
      if (decoded is Map) {
        pack = QuizOfflinePack.fromMap(Map<String, dynamic>.from(decoded));
      }
    } catch (_) {
      pack = null;
    }
    if (pack == null || pack.quizId != quizId) {
      // Corrupt or mismatched row: take the key material off the
      // phone instead of leaving it for a later load to trip over.
      await _removePack(prefs, quizId);
      return null;
    }
    // Another account's pack is never cached under this account's
    // key, and never served to it.
    if (pack.ownerUid != ownerUid) return null;
    if (_expired(pack)) {
      await _removePack(prefs, quizId);
      return null;
    }
    _remember(raw, pack);
    return pack;
  }

  Future<void> _removePack(SharedPreferences prefs, String quizId) async {
    _forgetQuiz(quizId);
    await prefs.remove('$_packPrefix$quizId');
    final index = await _index(prefs);
    if (index.remove(quizId)) {
      await prefs.setString(_indexKey, jsonEncode(index));
    }
  }

  /// Sign-out takes every key off the phone with it.
  Future<void> clearAll() => _serialized(_clearAll);

  Future<void> _clearAll() async {
    // Memory first: even if a preferences write below fails, no
    // decoded key survives sign-out in this process.
    _cache.clear();
    final prefs = await _prefs();
    for (final quizId in await _index(prefs)) {
      await prefs.remove('$_packPrefix$quizId');
    }
    // Orphans too: a pack written just before a kill (or after the
    // index was lost) is not in the index, but load() would still
    // find it by quiz id — sign-out must not leave answer keys
    // behind just because the index never recorded them.
    for (final key in prefs.getKeys().toList()) {
      if (key.startsWith(_packPrefix)) await prefs.remove(key);
    }
    await prefs.remove(_indexKey);
  }
}
