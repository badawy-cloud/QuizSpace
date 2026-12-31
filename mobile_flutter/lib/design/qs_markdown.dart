// Cosmo's replies are written as light markdown, and the phone had no reader
// for it: the bubble was a plain Text, so every `**` showed as two asterisks
// and a web-search source was a dead string of characters.
//
// This is the smallest reader that answers what Cosmo actually writes: bold,
// italic, the `==key term==` accent, inline code, links (labelled and bare),
// headings, lists, quotes, fenced code, dividers and pipe tables. It also
// covers the shapes that break a naive split: bold that spans a line break, a
// bold run that is never closed, emphasis nested either way round, three
// asterisks, a link inside bold (and bold inside a link label), and a bare
// URL followed by Arabic punctuation. Nothing here is a general markdown
// engine; anything it does not understand is left as the text the model wrote,
// except an unclosed `**`/`==`/`~~`, whose markers are dropped so the words
// still read the way they were meant.

/// One run of text, and how it is drawn.
class CosmoSpan {
  const CosmoSpan(
    this.text, {
    this.bold = false,
    this.italic = false,
    this.accent = false,
    this.code = false,
    this.strikethrough = false,
    this.link,
  });

  final String text;
  final bool bold;
  final bool italic;

  /// A key term Cosmo marks with `==نص==`, drawn in the accent colour.
  final bool accent;

  /// Inline code: drawn monospace on a tinted ground, never re-parsed.
  final bool code;
  final bool strikethrough;

  /// The destination when this run is a link, already normalised
  /// (`www.` gains `https://`). Only http/https/mailto/tel ever land here.
  final String? link;

  bool get isLink => link != null;

  bool _sameStyle(CosmoSpan other) =>
      other.bold == bold &&
      other.italic == italic &&
      other.accent == accent &&
      other.code == code &&
      other.strikethrough == strikethrough &&
      other.link == link;

  @override
  bool operator ==(Object other) =>
      other is CosmoSpan && other.text == text && _sameStyle(other);

  @override
  int get hashCode =>
      Object.hash(text, bold, italic, accent, code, strikethrough, link);

  @override
  String toString() {
    final marks = [
      if (bold) 'bold',
      if (italic) 'italic',
      if (accent) 'accent',
      if (code) 'code',
      if (strikethrough) 'strike',
      if (link != null) 'link($link)',
    ].join('+');
    final body = text.replaceAll('\n', r'\n');
    return marks.isEmpty ? 'text($body)' : '$marks($body)';
  }
}

/// One piece of a reply: a run of text, or one of the block shapes.
sealed class CosmoBlock {
  const CosmoBlock();
}

class CosmoTextBlock extends CosmoBlock {
  const CosmoTextBlock(this.spans);

  final List<CosmoSpan> spans;
}

class CosmoHeadingBlock extends CosmoBlock {
  const CosmoHeadingBlock({required this.level, required this.spans});

  /// 1 (largest) to 6, as written.
  final int level;
  final List<CosmoSpan> spans;
}

class CosmoListItemBlock extends CosmoBlock {
  const CosmoListItemBlock({
    required this.spans,
    this.ordered = false,
    this.marker = '•',
    this.depth = 0,
  });

  final List<CosmoSpan> spans;
  final bool ordered;

  /// What stands before the words: `•`, the written number (`٣.`), or a
  /// checkbox (`☐`/`☑`).
  final String marker;

  /// Nesting from indentation, 0 at the top, capped at 3.
  final int depth;
}

class CosmoQuoteBlock extends CosmoBlock {
  const CosmoQuoteBlock(this.spans);

  final List<CosmoSpan> spans;
}

class CosmoCodeBlock extends CosmoBlock {
  const CosmoCodeBlock(this.code, {this.language});

  /// Verbatim, never re-parsed: asterisks and URLs inside stay characters.
  final String code;
  final String? language;
}

class CosmoDividerBlock extends CosmoBlock {
  const CosmoDividerBlock();
}

class CosmoTableBlock extends CosmoBlock {
  const CosmoTableBlock({
    required this.header,
    required this.rows,
    this.references = const {},
  });

  /// Raw cell text; the bubble runs each cell through [parseCosmoMarkdown]
  /// so bold and links inside a table render too.
  final List<String> header;
  final List<List<String>> rows;

  /// Reference-link definitions from the reply, for cells that use them.
  final Map<String, String> references;
}

// ---------------------------------------------------------------------------
// Inline parsing
// ---------------------------------------------------------------------------

class _Style {
  const _Style({
    this.bold = false,
    this.italic = false,
    this.accent = false,
    this.strikethrough = false,
    this.link,
  });

  final bool bold;
  final bool italic;
  final bool accent;
  final bool strikethrough;
  final String? link;

  _Style copyWith({
    bool? bold,
    bool? italic,
    bool? accent,
    bool? strikethrough,
    String? link,
  }) =>
      _Style(
        bold: bold ?? this.bold,
        italic: italic ?? this.italic,
        accent: accent ?? this.accent,
        strikethrough: strikethrough ?? this.strikethrough,
        link: link ?? this.link,
      );

  CosmoSpan span(String text, {bool code = false}) => CosmoSpan(
        text,
        bold: bold,
        italic: italic,
        accent: accent,
        code: code,
        strikethrough: strikethrough,
        link: link,
      );
}

/// Splits [input] into styled runs.
///
/// Rules, in order:
/// - `` `code` `` is verbatim; nothing inside it is a marker or a link.
/// - `[label](url)`, `![alt](url)`, `<https://…>` and bare `https://…` /
///   `www.…` are links. Trailing sentence punctuation (including ، ؛ ؟) is
///   not part of a bare URL, and an unmatched `)` stays outside it.
/// - `***x***`/`___x___` is bold italic, `**x**`/`__x__` bold, `*x*`/`_x_`
///   italic, `~~x~~` struck, `==x==` the accent run. Emphasis nests either
///   way (`**a *b* c**`, `*a **b** c*`) and may span a line break.
/// - A `**`/`==`/`~~` with no partner opens nothing: its characters are
///   dropped and the rest is plain, which is what the writer meant. A single
///   `*` or `_` with no partner stays a character, so `2 * 3` and
///   `cosmo_action_name` read as written.
List<CosmoSpan> parseCosmoMarkdown(String input,
        {Map<String, String> references = const {}}) =>
    _parseInline(input.replaceAll('\r\n', '\n'), const _Style(), references);

final _bareUrl = RegExp(r'''(?:https?://|www\.)[^\s<>"'`|،؛؟]+''');
final _autolink = RegExp(
    r'<((?:https?://|mailto:|tel:)[^\s<>]+|[\w.+-]+@[\w-]+(?:\.[\w-]+)+)>');
final _wordChar = RegExp(r'[\p{L}\p{N}_]', unicode: true);
const _escapable = r'\`*_{}[]()#+-.!|~=<>:';

List<CosmoSpan> _parseInline(
    String text, _Style style, Map<String, String> references) {
  final spans = <CosmoSpan>[];
  final buffer = StringBuffer();

  void add(CosmoSpan span) {
    if (span.text.isEmpty) return;
    if (spans.isNotEmpty && spans.last._sameStyle(span)) {
      final last = spans.removeLast();
      spans.add(CosmoSpan(
        last.text + span.text,
        bold: last.bold,
        italic: last.italic,
        accent: last.accent,
        code: last.code,
        strikethrough: last.strikethrough,
        link: last.link,
      ));
    } else {
      spans.add(span);
    }
  }

  void flush() {
    if (buffer.isEmpty) return;
    add(style.span(buffer.toString()));
    buffer.clear();
  }

  var i = 0;
  while (i < text.length) {
    final char = text[i];

    // An escaped marker is the character itself.
    if (char == r'\' &&
        i + 1 < text.length &&
        _escapable.contains(text[i + 1])) {
      buffer.write(text[i + 1]);
      i += 2;
      continue;
    }

    // Inline code, one or more backticks; the closing run must match.
    if (char == '`') {
      var run = 0;
      while (i + run < text.length && text[i + run] == '`') {
        run++;
      }
      final fence = '`' * run;
      final close = text.indexOf(fence, i + run);
      if (close >= 0) {
        var code = text.substring(i + run, close).replaceAll('\n', ' ');
        if (code.length > 1 &&
            code.startsWith(' ') &&
            code.endsWith(' ') &&
            code.trim().isNotEmpty) {
          code = code.substring(1, code.length - 1);
        }
        flush();
        add(style.span(code, code: true));
        i = close + run;
      } else {
        buffer.write(fence);
        i += run;
      }
      continue;
    }

    // A labelled link, or an image standing as a link to itself.
    if (char == '[' ||
        (char == '!' && i + 1 < text.length && text[i + 1] == '[')) {
      final parsed = _tryParseLink(text, i, references);
      if (parsed != null) {
        flush();
        final label = parsed.label.trim().isEmpty
            ? (parsed.url ?? parsed.label)
            : parsed.label;
        // A destination we will not open (javascript:, a relative path)
        // leaves its label as plain words rather than a dead link.
        final childStyle = parsed.url == null || style.link != null
            ? style
            : style.copyWith(link: parsed.url);
        for (final span in _parseInline(label, childStyle, references)) {
          add(span);
        }
        i = parsed.end;
        continue;
      }
      buffer.write(char);
      i++;
      continue;
    }

    // <https://…> and <name@example.com>.
    if (char == '<') {
      final match = _autolink.matchAsPrefix(text, i);
      if (match != null) {
        final raw = match.group(1)!;
        final url = raw.contains(':') ? raw : 'mailto:$raw';
        flush();
        add(style.link == null
            ? style.copyWith(link: url).span(raw)
            : style.span(raw));
        i = match.end;
        continue;
      }
      buffer.write(char);
      i++;
      continue;
    }

    // A bare URL. Not inside a link label (the label is already the link),
    // and not glued to a word character, so `xhttps://…` stays text.
    if (style.link == null &&
        (char == 'h' || char == 'w') &&
        (i == 0 || !_wordChar.hasMatch(text[i - 1]))) {
      final match = _bareUrl.matchAsPrefix(text, i);
      if (match != null) {
        final display = _trimBareUrl(match.group(0)!);
        final url = _normaliseUrl(display);
        if (url != null && display.length > 4) {
          flush();
          add(style.copyWith(link: url).span(display));
          i += display.length;
          continue;
        }
      }
    }

    // Emphasis and friends, longest marker first. When the longest has no
    // partner the shorter reading still gets its chance, so `***مهم**`
    // is bold rather than literal stars.
    final marker = _markerAt(text, i);
    if (marker != null) {
      var consumed = false;
      for (final candidate in marker.candidates) {
        if (!_opensAt(text, i, candidate)) continue;
        final close =
            _findClosing(text, i + candidate.length, candidate, references);
        if (close == null) continue;
        final content = text.substring(i + candidate.length, close.index);
        if (content.isEmpty) {
          // `****` is an empty run: both markers go, nothing is drawn.
          i = close.index + close.length;
          consumed = true;
          break;
        }
        flush();
        final childStyle =
            _styleFor(style, candidate, extraItalic: close.extraItalic);
        for (final span in _parseInline(content, childStyle, references)) {
          add(span);
        }
        i = close.index + close.length;
        consumed = true;
        break;
      }
      if (consumed) continue;
      // No partner anywhere: a double marker is dropped so the words read
      // plain; a single `*`/`_` is a character the writer typed.
      if (marker.longest.length >= 2) {
        i += marker.longest.length;
      } else {
        buffer.write(char);
        i++;
      }
      continue;
    }

    buffer.write(char);
    i++;
  }
  flush();
  return spans;
}

class _Marker {
  const _Marker(this.candidates);

  /// Readings of the marker at one position, longest first.
  final List<String> candidates;

  String get longest => candidates.first;
}

_Marker? _markerAt(String text, int i) {
  for (final marker in const ['***', '___', '**', '__', '~~', '==']) {
    if (text.startsWith(marker, i)) {
      return _Marker(switch (marker) {
        '***' => const ['***', '**', '*'],
        '___' => const ['___', '__', '_'],
        _ => [marker],
      });
    }
  }
  final char = text[i];
  if (char == '*' || char == '_') return _Marker([char]);
  return null;
}

_Style _styleFor(_Style style, String marker, {bool extraItalic = false}) =>
    switch (marker) {
      '***' || '___' => style.copyWith(bold: true, italic: true),
      '**' ||
      '__' =>
        style.copyWith(bold: true, italic: style.italic || extraItalic),
      '*' || '_' => style.copyWith(italic: true),
      '~~' => style.copyWith(strikethrough: true),
      '==' => style.copyWith(accent: true),
      _ => style,
    };

/// Whether [marker] at [i] may open a run. A single `*` needs a non-space
/// after it (`2 * 3` is arithmetic); `_` also needs a word boundary before
/// it (`cosmo_action_name` is one word). Double markers open anywhere,
/// including `** الخلاصة **` with spaces the model left inside.
bool _opensAt(String text, int i, String marker) {
  final after = i + marker.length;
  if (after >= text.length) return false;
  final next = text[after];
  if (marker.length == 1) {
    if (next == ' ' || next == '\n' || next == marker) return false;
  }
  if (marker.startsWith('_') && i > 0 && _wordChar.hasMatch(text[i - 1])) {
    return false;
  }
  return true;
}

class _Closing {
  const _Closing(this.index, this.length, {this.extraItalic = false});

  final int index;
  final int length;

  /// `**x***`: the third asterisk closes as italic too.
  final bool extraItalic;
}

/// Finds the partner for [marker], skipping escaped characters, code spans,
/// link destinations and bare URLs, so a marker inside any of those cannot
/// close a run it never opened. A single `*`/`_` search steps over a whole
/// `**…**` run, which is what lets `*a **b** c*` nest.
_Closing? _findClosing(
    String text, int from, String marker, Map<String, String> references) {
  var j = from;
  while (j < text.length) {
    final char = text[j];
    if (char == r'\' && j + 1 < text.length) {
      j += 2;
      continue;
    }
    if (char == '`') {
      var run = 0;
      while (j + run < text.length && text[j + run] == '`') {
        run++;
      }
      final close = text.indexOf('`' * run, j + run);
      j = close >= 0 ? close + run : j + run;
      continue;
    }
    if (char == '[' ||
        (char == '!' && j + 1 < text.length && text[j + 1] == '[')) {
      final link = _tryParseLink(text, j, references);
      if (link != null) {
        j = link.end;
        continue;
      }
    }
    if ((char == 'h' || char == 'w') &&
        (j == 0 || !_wordChar.hasMatch(text[j - 1]))) {
      final url = _bareUrl.matchAsPrefix(text, j);
      if (url != null) {
        j += _trimBareUrl(url.group(0)!).length;
        continue;
      }
    }
    if (marker.length == 1 &&
        text.startsWith(marker * 2, j) &&
        !text.startsWith(marker * 3, j)) {
      // A bold run inside an italic search: step over it whole.
      final boldClose = _findClosing(text, j + 2, marker * 2, references);
      j = boldClose != null ? boldClose.index + boldClose.length : j + 2;
      continue;
    }
    if (text.startsWith(marker, j)) {
      // `**x***` — three asterisks where two were expected, at a word's end.
      if (marker == '**' &&
          text.startsWith('***', j) &&
          (j + 3 >= text.length || !_wordChar.hasMatch(text[j + 3]))) {
        return _Closing(j, 3, extraItalic: true);
      }
      if (marker.length == 1) {
        final before = text[j - 1];
        if (before == ' ' || before == '\n' || before == marker) {
          j++;
          continue;
        }
        if (marker == '_' &&
            j + 1 < text.length &&
            _wordChar.hasMatch(text[j + 1])) {
          j++;
          continue;
        }
      }
      return _Closing(j, marker.length);
    }
    j++;
  }
  return null;
}

class _ParsedLink {
  const _ParsedLink(
      {required this.label, required this.url, required this.end});

  final String label;

  /// Null when the destination is one we will not open.
  final String? url;

  /// Index just past the closing `)`.
  final int end;
}

/// Parses `[label](destination "title")` at [i] (an image's `!` included).
/// The destination may hold balanced parentheses, as Wikipedia URLs do, and
/// the model sometimes leaves a space before the `(`.
_ParsedLink? _tryParseLink(String text, int i, Map<String, String> references) {
  var labelStart = i;
  if (text[i] == '!') labelStart++;
  if (labelStart >= text.length || text[labelStart] != '[') return null;

  var depth = 0;
  var labelEnd = -1;
  for (var j = labelStart; j < text.length; j++) {
    final char = text[j];
    if (char == r'\') {
      j++;
    } else if (char == '[') {
      depth++;
    } else if (char == ']') {
      depth--;
      if (depth == 0) {
        labelEnd = j;
        break;
      }
    } else if (char == '\n' && j + 1 < text.length && text[j + 1] == '\n') {
      return null;
    }
  }
  if (labelEnd < 0) return null;

  final label = text.substring(labelStart + 1, labelEnd);

  // [label][id], [label][] and a bare [id], resolved against the
  // definitions the reply carries at its foot.
  if (labelEnd + 1 < text.length && text[labelEnd + 1] == '[') {
    final idEnd = text.indexOf(']', labelEnd + 2);
    if (idEnd < 0) return null;
    final id = text.substring(labelEnd + 2, idEnd).trim();
    final url = references[(id.isEmpty ? label : id).trim().toLowerCase()];
    if (url == null) return null;
    return _ParsedLink(label: label, url: url, end: idEnd + 1);
  }

  var k = labelEnd + 1;
  while (k < text.length && (text[k] == ' ' || text[k] == '\t')) {
    k++;
  }
  if (k >= text.length || text[k] != '(') {
    final url = references[label.trim().toLowerCase()];
    if (url == null) return null;
    return _ParsedLink(label: label, url: url, end: labelEnd + 1);
  }
  k++;
  while (k < text.length && ' \t\n'.contains(text[k])) {
    k++;
  }

  final String destination;
  if (k < text.length && text[k] == '<') {
    final close = text.indexOf('>', k + 1);
    if (close < 0) return null;
    destination = text.substring(k + 1, close).trim();
    k = close + 1;
  } else {
    final start = k;
    var parens = 0;
    while (k < text.length) {
      final char = text[k];
      if (char == r'\') {
        k += 2;
        continue;
      }
      if (char == '(') parens++;
      if (char == ')') {
        if (parens == 0) break;
        parens--;
      }
      if (char == ' ' || char == '\t' || char == '\n') break;
      k++;
    }
    destination =
        text.substring(start, k).replaceAll(r'\(', '(').replaceAll(r'\)', ')');
  }

  while (k < text.length && ' \t\n'.contains(text[k])) {
    k++;
  }
  // An optional "title" after the destination.
  if (k < text.length && (text[k] == '"' || text[k] == "'")) {
    final close = text.indexOf(text[k], k + 1);
    if (close < 0) return null;
    k = close + 1;
    while (k < text.length && ' \t\n'.contains(text[k])) {
      k++;
    }
  }
  if (k >= text.length || text[k] != ')') return null;

  return _ParsedLink(
    label: label,
    url: _normaliseUrl(destination),
    end: k + 1,
  );
}

/// A destination we are willing to open, or null. `www.` gains a scheme;
/// anything that is not http/https/mailto/tel (or a host with no dot, which
/// is usually a URL still streaming in) is refused.
String? _normaliseUrl(String raw) {
  var url = raw.trim();
  if (url.isEmpty) return null;
  if (url.startsWith('www.')) url = 'https://$url';
  final uri = Uri.tryParse(url);
  if (uri == null) return null;
  if (uri.scheme == 'mailto' || uri.scheme == 'tel') {
    return uri.path.isEmpty ? null : url;
  }
  if (uri.scheme != 'http' && uri.scheme != 'https') return null;
  if (uri.host.isEmpty) return null;
  if (!uri.host.contains('.') && uri.host != 'localhost') return null;
  return url;
}

/// Strips what belongs to the sentence, not the URL: trailing punctuation
/// and brackets that the URL itself never opened.
String _trimBareUrl(String url) {
  var end = url.length;
  while (end > 0) {
    final char = url[end - 1];
    if ('.,;:!?…،؛؟\'"»›*~'.contains(char)) {
      end--;
      continue;
    }
    if (char == ')' || char == ']' || char == '}') {
      final open = char == ')' ? '(' : (char == ']' ? '[' : '{');
      final segment = url.substring(0, end);
      if (')]}'.allMatches(segment).length > '([{'.allMatches(segment).length ||
          open.allMatches(segment).length < char.allMatches(segment).length) {
        end--;
        continue;
      }
    }
    break;
  }
  return url.substring(0, end);
}

// ---------------------------------------------------------------------------
// Block parsing
// ---------------------------------------------------------------------------

final _heading = RegExp(r'^\s{0,3}(#{1,6})\s*(.+)$');
final _fence = RegExp(r'^\s*(`{3,}|~{3,})\s*([\w+-]*)\s*$');
final _divider = RegExp(r'^\s*([-*_])(\s*\1){2,}\s*$');
final _quote = RegExp(r'^\s*(>\s?)+');
final _listItem = RegExp(r'^(\s*)([-*+•]|\d{1,3}[.)]|[٠-٩]{1,3}[.)])\s+(.+)$');
final _checkbox = RegExp(r'^\[([ xX])\]\s+(.+)$');
final _separatorCell = RegExp(r'^:?-+:?$');

/// Splits a reply into headings, lists, quotes, code, dividers, tables and
/// paragraphs. A paragraph keeps its line breaks (and a blank line between
/// two stretches of prose), so bold spanning lines still parses as one run.
final _linkDefinition =
    RegExp(r"""^\s{0,3}\[([^\]]+)\]:\s*(\S+)(?:\s+["'(].*)?$""");

/// Parsed replies, kept so a bubble rebuild (scroll, a sibling streaming,
/// the long-press sheet) does not re-parse the same words. Insertion order
/// is recency: a hit moves its entry to the end, and the oldest entries
/// fall out past the cap. The lists handed out are the cached ones, so
/// callers must treat them (and the spans inside) as read-only.
final _blockCache = <String, List<CosmoBlock>>{};
const _blockCacheCap = 60;

/// Above this a reply is not kept: one huge answer would pin its blocks in
/// memory for the sake of a rebuild that may never come. It still parses
/// exactly as before, just uncached.
const _blockCacheMaxLength = 32768;

/// Splits a reply into blocks, reusing the last parse of the same text.
/// [cache] is false for text that is still changing (the streaming
/// typewriter's growing prefix): caching every prefix would fill the cache
/// with near-duplicates and evict the finished messages it exists for.
List<CosmoBlock> parseCosmoBlocks(String input, {bool cache = true}) {
  if (!cache || input.length > _blockCacheMaxLength) {
    return _parseCosmoBlocks(input);
  }
  final hit = _blockCache.remove(input);
  if (hit != null) {
    _blockCache[input] = hit;
    return hit;
  }
  final blocks = _parseCosmoBlocks(input);
  _blockCache[input] = blocks;
  while (_blockCache.length > _blockCacheCap) {
    _blockCache.remove(_blockCache.keys.first);
  }
  return blocks;
}

List<CosmoBlock> _parseCosmoBlocks(String input) {
  final lines = input.replaceAll('\r\n', '\n').split('\n');
  final references = <String, String>{};
  var inFence = false;
  for (var i = 0; i < lines.length; i++) {
    if (_fence.hasMatch(lines[i])) {
      inFence = !inFence;
      continue;
    }
    if (inFence) continue;
    final definition = _linkDefinition.firstMatch(lines[i]);
    if (definition == null) continue;
    final url = _normaliseUrl(definition.group(2)!);
    if (url == null) continue;
    references[definition.group(1)!.trim().toLowerCase()] = url;
    lines[i] = '';
  }
  List<CosmoSpan> inline(String text) =>
      parseCosmoMarkdown(text, references: references);
  final blocks = <CosmoBlock>[];
  var index = 0;

  bool isBlank(int i) => lines[i].trim().isEmpty;

  bool startsBlock(int i) {
    final line = lines[i];
    return _fence.hasMatch(line) ||
        _heading.hasMatch(line) ||
        _divider.hasMatch(line) ||
        _quote.hasMatch(line) ||
        _listItem.hasMatch(line) ||
        _isTableStart(lines, i);
  }

  while (index < lines.length) {
    if (isBlank(index)) {
      index++;
      continue;
    }
    final line = lines[index];

    final fence = _fence.firstMatch(line);
    if (fence != null) {
      final marker = fence.group(1)!;
      final body = <String>[];
      index++;
      while (index < lines.length) {
        final close = _fence.firstMatch(lines[index]);
        if (close != null &&
            close.group(1)![0] == marker[0] &&
            close.group(1)!.length >= marker.length) {
          index++;
          break;
        }
        body.add(lines[index]);
        index++;
      }
      final language = fence.group(2)!;
      blocks.add(CosmoCodeBlock(
        body.join('\n').trimRight(),
        language: language.isEmpty ? null : language,
      ));
      continue;
    }

    if (_isTableStart(lines, index)) {
      final table = _parseTable(lines, index, references);
      if (table != null) {
        blocks.add(table.block);
        index = table.nextIndex;
        continue;
      }
    }

    final heading = _heading.firstMatch(line);
    if (heading != null &&
        heading.group(2)!.trim().isNotEmpty &&
        !RegExp(r'^#+$').hasMatch(heading.group(2)!.trim())) {
      var text = heading.group(2)!.trim();
      // A closing run of hashes, `## العنوان ##`, is not part of the words.
      text = text.replaceFirst(RegExp(r'\s+#+\s*$'), '');
      blocks.add(CosmoHeadingBlock(
        level: heading.group(1)!.length,
        spans: inline(text),
      ));
      index++;
      continue;
    }

    if (_divider.hasMatch(line)) {
      blocks.add(const CosmoDividerBlock());
      index++;
      continue;
    }

    if (_quote.hasMatch(line)) {
      final quoted = <String>[];
      while (index < lines.length && _quote.hasMatch(lines[index])) {
        quoted.add(lines[index].replaceFirst(_quote, '').trimRight());
        index++;
      }
      final text = quoted.join('\n').trim();
      if (text.isNotEmpty) {
        blocks.add(CosmoQuoteBlock(inline(text)));
      }
      continue;
    }

    final item = _listItem.firstMatch(line);
    if (item != null && item.group(3)!.trim().isNotEmpty) {
      final indent = item.group(1)!.replaceAll('\t', '  ').length;
      final rawMarker = item.group(2)!;
      final ordered = !'-*+•'.contains(rawMarker);
      var content = item.group(3)!.trim();
      var marker =
          ordered ? '${rawMarker.substring(0, rawMarker.length - 1)}.' : '•';
      final checkbox = _checkbox.firstMatch(content);
      if (checkbox != null && !ordered) {
        marker = checkbox.group(1)!.toLowerCase() == 'x' ? '☑' : '☐';
        content = checkbox.group(2)!.trim();
      }
      index++;
      // Indented plain lines belong to the item they sit under; an
      // unindented line after a list is prose again.
      final parts = [content];
      while (index < lines.length &&
          !isBlank(index) &&
          RegExp(r'^\s{2,}\S').hasMatch(lines[index]) &&
          !_listItem.hasMatch(lines[index]) &&
          !startsBlock(index)) {
        parts.add(lines[index].trim());
        index++;
      }
      blocks.add(CosmoListItemBlock(
        spans: inline(parts.join('\n')),
        ordered: ordered,
        marker: marker,
        depth: (indent ~/ 2).clamp(0, 3),
      ));
      continue;
    }

    // Prose: gather until another block starts. Blank lines between two
    // stretches of prose stay inside the block, so a bold run crossing
    // them is still one run.
    final paragraph = <String>[];
    while (index < lines.length) {
      if (isBlank(index)) {
        var ahead = index;
        while (ahead < lines.length && isBlank(ahead)) {
          ahead++;
        }
        if (ahead >= lines.length || startsBlock(ahead)) break;
        paragraph.addAll(List.filled(ahead - index, ''));
        index = ahead;
        continue;
      }
      if (paragraph.isNotEmpty && startsBlock(index)) break;
      paragraph.add(lines[index].trim());
      index++;
    }
    final text = paragraph.join('\n').trim();
    if (text.isNotEmpty) {
      blocks.add(CosmoTextBlock(inline(text)));
    }
  }
  return blocks;
}

bool _isTableStart(List<String> lines, int index) {
  final line = lines[index].trim();
  if (!line.contains('|')) return false;
  if (index + 1 < lines.length && _isSeparatorRow(lines[index + 1])) {
    return _tableCells(line).length >= 2;
  }
  // The older shape Cosmo writes: pipe rows with no separator under them.
  return line.startsWith('|') &&
      line.endsWith('|') &&
      line.length > 2 &&
      index + 1 < lines.length &&
      lines[index + 1].trim().startsWith('|');
}

bool _isSeparatorRow(String line) {
  if (!line.contains('-')) return false;
  final cells = _tableCells(line);
  return cells.length >= 2 && cells.every(_separatorCell.hasMatch);
}

/// Cells of one row, with or without the outer pipes; `\|` is a literal
/// pipe inside a cell, not a divider.
List<String> _tableCells(String line) {
  var trimmed = line.trim();
  if (trimmed.startsWith('|')) trimmed = trimmed.substring(1);
  if (trimmed.endsWith('|') && !trimmed.endsWith(r'\|')) {
    trimmed = trimmed.substring(0, trimmed.length - 1);
  }
  final cells = <String>[];
  final buffer = StringBuffer();
  for (var i = 0; i < trimmed.length; i++) {
    if (trimmed[i] == r'\' && i + 1 < trimmed.length && trimmed[i + 1] == '|') {
      buffer.write('|');
      i++;
    } else if (trimmed[i] == '|') {
      cells.add(buffer.toString().trim());
      buffer.clear();
    } else {
      buffer.write(trimmed[i]);
    }
  }
  cells.add(buffer.toString().trim());
  return cells;
}

({CosmoTableBlock block, int nextIndex})? _parseTable(
    List<String> lines, int start, Map<String, String> references) {
  final header = _tableCells(lines[start]);
  if (header.length < 2) return null;
  final rows = <List<String>>[];
  var index = start + 1;
  while (index < lines.length) {
    final line = lines[index].trim();
    if (line.isEmpty || !line.contains('|')) break;
    if (!_isSeparatorRow(line)) rows.add(_tableCells(line));
    index++;
  }
  // A header with nothing under it is prose that happens to hold pipes.
  if (rows.isEmpty) return null;
  final width = header.length;
  return (
    block: CosmoTableBlock(
      header: header,
      references: references,
      rows: [
        for (final row in rows)
          [
            for (var column = 0; column < width; column++)
              column < row.length ? row[column] : '',
          ],
      ],
    ),
    nextIndex: index,
  );
}

/// Every link a reply carries, in order, each once — what the bubble's
/// long-press actions offer to copy. Table cells count; fenced code does
/// not, because a URL in code is text, not a source.
List<String> cosmoLinksIn(String input) =>
    cosmoLinksInBlocks(parseCosmoBlocks(input));

/// The same links, from blocks the caller already parsed — the bubble
/// draws the blocks and the media under them in one build, and parsing
/// the reply a second time just to find its links was half the cost.
List<String> cosmoLinksInBlocks(List<CosmoBlock> blocks) {
  final links = <String>[];
  void collect(List<CosmoSpan> spans) {
    for (final span in spans) {
      final link = span.link;
      if (link != null && !links.contains(link)) links.add(link);
    }
  }

  for (final block in blocks) {
    switch (block) {
      case CosmoTextBlock(:final spans):
        collect(spans);
      case CosmoHeadingBlock(:final spans):
        collect(spans);
      case CosmoListItemBlock(:final spans):
        collect(spans);
      case CosmoQuoteBlock(:final spans):
        collect(spans);
      case CosmoTableBlock(:final header, :final rows, :final references):
        for (final cell in [...header, for (final row in rows) ...row]) {
          collect(parseCosmoMarkdown(cell, references: references));
        }
      case CosmoCodeBlock():
      case CosmoDividerBlock():
        break;
    }
  }
  return links;
}
