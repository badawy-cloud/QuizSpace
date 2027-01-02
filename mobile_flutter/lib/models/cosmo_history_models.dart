import 'dart:convert';

/// One line of a Cosmo conversation as the server keeps it.
///
/// The site stores the same two roles in cosmo_messages: the member's own turn
/// and Cosmo's answer. Nothing here knows about widgets or attachments; the
/// screen turns these into what it draws.
class CosmoStoredMessage {
  const CosmoStoredMessage(
      {required this.fromUser,
      required this.text,
      this.metadata,
      this.id = '',
      this.createdAt});

  final bool fromUser;
  final String text;

  /// What the client that wrote this turn attached to it, as the server keeps
  /// it. For a reply that came with a generated file it holds `cosmoFile`, the
  /// card's own spec, so the card can be drawn again on the next open.
  final Map<String, dynamic>? metadata;

  /// The server row's id when it sent one, empty otherwise. Only used to
  /// collapse the same row arriving twice in one payload.
  final String id;

  /// When the turn was stored, when the server said. A stamp in the future
  /// (a skewed server clock, a corrupt row) is clamped to now by the parser
  /// rather than sorting a reply after turns that have not happened yet.
  final DateTime? createdAt;

  /// One server row, or null when the row cannot be a turn: not a map, an
  /// unknown role, or no words. Corrupt rows are dropped, never drawn as a
  /// Dart map literal or the word "null".
  static CosmoStoredMessage? tryParse(Object? raw, {DateTime? now}) {
    if (raw is! Map) return null;
    final map = <String, dynamic>{
      for (final entry in raw.entries)
        if (entry.key is String) entry.key as String: entry.value,
    };
    final role = _scalarText(map['role']).trim().toLowerCase();
    // A system/developer/tool row is never a turn, whatever flags ride
    // beside it: drawn as a reply it would put instructions or tool
    // output in the member's chat.
    if (role == 'system' || role == 'developer' || role == 'tool') {
      return null;
    }
    final bool? fromUser = switch (role) {
      'user' || 'human' || 'member' => true,
      // The site writes 'cosmo'; older/other clients wrote the provider
      // spellings, and dropping those rows lost whole replies on reopen.
      'cosmo' || 'assistant' || 'model' || 'ai' => false,
      _ => map['fromUser'] is bool
          ? map['fromUser'] as bool
          : map['isUser'] is bool
              ? map['isUser'] as bool
              : null,
    };
    if (fromUser == null) return null;
    // The first key carrying words wins, not the first key present:
    // an empty `text` beside a full `content` used to drop the turn.
    final text =
        _clip(_firstScalarText(map, const ['text', 'content', 'body']), 200000);
    if (text.trim().isEmpty) return null;
    final id = _clip(
        _firstScalarText(map, const ['id', 'message_id', 'messageId']).trim(),
        200);
    return CosmoStoredMessage(
      fromUser: fromUser,
      text: text,
      metadata: _sanitizeMetadata(map['metadata']),
      // An id carrying whitespace/control characters is not an id; keeping
      // it would only poison de-duplication.
      id: RegExp(r'[\s\x00-\x1F\x7F]').hasMatch(id) ? '' : id,
      createdAt: _firstStamp(map, now: now ?? DateTime.now()),
    );
  }
}

/// The conversation the member left behind, ready to be drawn again.
class CosmoHistory {
  const CosmoHistory({required this.conversationId, required this.messages});

  const CosmoHistory.empty()
      : conversationId = '',
        messages = const [];

  /// The server's id for this conversation, empty when there is none yet. It is
  /// handed back on the next turn so the messages keep landing in the same one.
  final String conversationId;

  final List<CosmoStoredMessage> messages;

  /// A history payload as the server sends it
  /// (`{conversation_id, messages: [...]}` or a bare message list), read
  /// defensively: corrupt rows dropped, the same row id kept once, and the
  /// list held to the newest [maxMessages] turns so a runaway payload cannot
  /// make reopening the chat build thousands of bubbles.
  static CosmoHistory fromServerPayload(Object? raw,
      {DateTime? now, int maxMessages = 500}) {
    var conversationId = '';
    Object? rawMessages = raw;
    if (raw is Map) {
      conversationId = _clip(
          _scalarText(raw['conversation_id'] ?? raw['conversationId']).trim(),
          200);
      if (RegExp(r'[\s\x00-\x1F\x7F]').hasMatch(conversationId)) {
        conversationId = '';
      }
      rawMessages = raw['messages'];
    }
    final cap = maxMessages < 1 ? 1 : maxMessages;
    final messages = <CosmoStoredMessage>[];
    final seenIds = <String>{};
    if (rawMessages is List && rawMessages.length > cap) {
      // Over the cap, walk from the newest end and stop once the cap
      // is filled: parsing a runaway payload whole (every row's text
      // and metadata) just to keep its tail is the reopening hang.
      // The newest copy of a duplicated row is the one kept.
      for (final row in rawMessages.reversed) {
        if (messages.length >= cap) break;
        final message = CosmoStoredMessage.tryParse(row, now: now);
        if (message == null) continue;
        if (message.id.isNotEmpty && !seenIds.add(message.id)) continue;
        messages.add(message);
      }
      return CosmoHistory(
        conversationId: conversationId,
        messages: messages.reversed.toList(growable: false),
      );
    }
    if (rawMessages is List) {
      for (final row in rawMessages) {
        final message = CosmoStoredMessage.tryParse(row, now: now);
        if (message == null) continue;
        if (message.id.isNotEmpty && !seenIds.add(message.id)) continue;
        messages.add(message);
      }
    }
    return CosmoHistory(
      conversationId: conversationId,
      messages: messages,
    );
  }
}

/// Only a plain scalar is words. A nested map/list used to reach the bubble
/// through `toString()` as its Dart literal.
String _scalarText(Object? raw) => switch (raw) {
      String value => value,
      num value when value.isFinite => '$value',
      _ => '',
    };

/// The first of [keys] carrying actual words, in order.
String _firstScalarText(Map<String, dynamic> map, List<String> keys) {
  for (final key in keys) {
    final value = _scalarText(map[key]);
    if (value.trim().isNotEmpty) return value;
  }
  return '';
}

/// The first stamp key that parses, in order: a corrupt `created_at`
/// beside a good `timestamp` used to lose the turn's time entirely.
DateTime? _firstStamp(Map<String, dynamic> map, {required DateTime now}) {
  for (final key in const ['created_at', 'createdAt', 'timestamp']) {
    final stamp = _parseStamp(map[key], now: now);
    if (stamp != null) return stamp;
  }
  return null;
}

/// [text] held to [limit] characters without splitting a surrogate pair:
/// half an emoji is not a character the bubble or the JSON encoder wants.
String _clip(String text, int limit) {
  if (text.length <= limit) return text;
  var end = limit;
  final unit = text.codeUnitAt(end - 1);
  if (unit >= 0xD800 && unit <= 0xDBFF) end -= 1;
  return text.substring(0, end);
}

DateTime? _parseStamp(Object? raw, {required DateTime now}) {
  DateTime? stamp;
  // Epoch seconds, milliseconds or microseconds, as a number or a
  // numeric string; anything else is not a date. A microsecond stamp
  // read as milliseconds landed tens of thousands of years out and
  // clamped to now, sorting the turn after everything.
  final numeric = switch (raw) {
    num value when value.isFinite => value.toDouble(),
    String value => double.tryParse(value.trim()),
    _ => null,
  };
  if (numeric != null) {
    final millis = numeric.abs() >= 100000000000000
        ? numeric / 1000
        : numeric.abs() >= 100000000000
            ? numeric
            : numeric * 1000;
    stamp = DateTime.fromMillisecondsSinceEpoch(millis.round(), isUtc: true);
  } else if (raw is String && raw.trim().isNotEmpty) {
    stamp = DateTime.tryParse(raw.trim());
  }
  if (stamp == null) return null;
  if (stamp.year < 2000) return null;
  return stamp.isAfter(now) ? now : stamp;
}

/// Metadata as stored JSON only: plain scalars, lists and string-keyed maps,
/// a few levels deep, and small enough to redraw a card from. Anything else
/// (a NaN that would make re-encoding throw, a megabyte blob, a nested
/// structure no card reads) drops the metadata, not the message.
Map<String, dynamic>? _sanitizeMetadata(Object? raw) {
  Object? value = raw;
  if (value is String) {
    // A stored card's metadata is kilobytes; a megabyte string is not
    // decoded whole just to learn it cannot be kept.
    if (value.length > 262144) return null;
    try {
      value = jsonDecode(value);
    } on FormatException {
      return null;
    }
  }
  if (value is! Map || value.isEmpty) return null;
  final budget = _MetadataBudget();
  final clean = _sanitizeValue(value, 0, budget);
  if (budget.exceeded) return null;
  if (clean is! Map<String, dynamic> || clean.isEmpty) return null;
  try {
    if (jsonEncode(clean).length > 65536) return null;
  } catch (_) {
    return null;
  }
  return clean;
}

/// Running size of the metadata being sanitised. The per-field clips
/// alone still allowed fifty 40k strings to be copied and re-encoded
/// whole before the size check rejected them; the walk now stops
/// paying for a structure already past what can be stored.
class _MetadataBudget {
  var _chars = 0;
  var exceeded = false;

  void charge(int chars) {
    _chars += chars;
    if (_chars > 65536) exceeded = true;
  }
}

Object? _sanitizeValue(Object? raw, int depth, _MetadataBudget budget) {
  if (depth > 6 || budget.exceeded) return null;
  return switch (raw) {
    null || bool _ => raw,
    String value => () {
        final clipped = _clip(value, 40000);
        budget.charge(clipped.length);
        return clipped;
      }(),
    num value => value.isFinite ? value : null,
    List<dynamic> list => [
        for (final item in list.take(100))
          _sanitizeValue(item, depth + 1, budget),
      ],
    Map<dynamic, dynamic> map => <String, dynamic>{
        for (final entry in map.entries.take(50))
          if (entry.key is String)
            _clip(entry.key as String, 100):
                _sanitizeValue(entry.value, depth + 1, budget),
      },
    _ => null,
  };
}
