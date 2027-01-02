import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart' show compute;
import 'package:flutter/painting.dart';
import 'package:flutter/services.dart'
    show MissingPluginException, PlatformException;
import 'package:file_picker/file_picker.dart';

import '../design/qs_fonts.dart';
import '../design/qs_tokens.dart';

/// Styled PDF export for Cosmo answers and generated files, with no pdf
/// package: light markdown is parsed into blocks, each A4 page is drawn
/// with a [ui.PictureRecorder] (Flutter shapes Arabic RTL correctly with
/// the bundled fonts), rasterised, and embedded as a FlateDecode image
/// XObject in a hand-written PDF with a correct xref table.
///
/// The look follows the owner's reference document: dark-green/gold
/// cover, a coloured table of contents, a colour band per section,
/// definition / memorisation / formula / exam-tip callout boxes, styled
/// tables, and a footer with page numbers. Colours come from
/// [QsTokens.light] (paper/ink/brass), tinted with [Color.lerp].

enum CosmoPdfBlockKind {
  heading,
  paragraph,
  bullet,
  numbered,
  table,
  callout,
}

enum CosmoPdfCalloutKind { definition, memorisation, formula, examTip, note }

class CosmoPdfBlock {
  const CosmoPdfBlock({
    required this.kind,
    this.text = '',
    this.level = 0,
    this.number = 0,
    this.rows = const [],
    this.calloutKind = CosmoPdfCalloutKind.note,
    this.calloutTitle = '',
    this.verbatim = false,
  });

  final CosmoPdfBlockKind kind;
  final String text;

  /// Heading level 1..3 when [kind] is heading.
  final int level;

  /// The written number when [kind] is numbered.
  final int number;

  /// Table rows, header first, when [kind] is table.
  final List<List<String>> rows;

  final CosmoPdfCalloutKind calloutKind;
  final String calloutTitle;

  /// Fenced code: [text] is drawn exactly as written, line breaks and
  /// markdown-looking characters included, never re-read as markup.
  final bool verbatim;
}

const _calloutLabels = <String, (CosmoPdfCalloutKind, String)>{
  'تعريف': (CosmoPdfCalloutKind.definition, 'تعريف'),
  'اسكيمة الحفظ': (CosmoPdfCalloutKind.memorisation, 'اسكيمة الحفظ'),
  'معادلة': (CosmoPdfCalloutKind.formula, 'معادلة'),
  'تنبيه امتحان': (CosmoPdfCalloutKind.examTip, 'تنبيه امتحان'),
};

// Compiled once: the parser runs these per line and the inline pass
// per block, and recompiling a RegExp for every line of a long answer
// was measurable work before a single page was drawn. The inline
// patterns are also length-bounded, so a malformed answer full of
// unmatched markers cannot make matching quadratic in its length.
final RegExp _hrPattern = RegExp(r'^(-{3,}|\*{3,}|_{3,})$');
final RegExp _fencePattern = RegExp(r'^(```+|~~~+)');
final RegExp _headingPattern = RegExp(r'^(#{1,6})\s+(.+)$');
final RegExp _closingHashesPattern = RegExp(r'\s+#+\s*$');
final RegExp _tableSeparatorCell = RegExp(r'^\s*:?-{1,}:?\s*$');
final RegExp _unquotePattern = RegExp(r'^(>\s?)+');
final RegExp _bulletPattern = RegExp(r'^[-*+•]\s+(.+)$');
final RegExp _numberedPattern =
    RegExp(r'^([0-9٠-٩۰-۹]{1,3})[.)]\s+(.+)$');
final RegExp _arabicDigitPattern = RegExp(r'[٠-٩۰-۹]');
final RegExp _whitespacePattern = RegExp(r'\s+');
final RegExp _imagePattern = RegExp(r'!\[([^\]]{0,500})\]\(([^)]{0,2000})\)');
final RegExp _linkPattern =
    RegExp(r'\[([^\]]{1,500})\]\(((?:[^()]|\([^()]*\)){0,2000})\)');
final RegExp _autolinkPattern = RegExp(r'<((?:https?|mailto):[^>\s]{1,2000})>');
final RegExp _brPattern = RegExp(r'<br\s*/?>', caseSensitive: false);
final RegExp _htmlTagPattern = RegExp(r'</?[a-zA-Z][^>]{0,500}>');
final RegExp _entityPattern = RegExp(r'&#([xX][0-9a-fA-F]+|\d+);');
final RegExp _codeSpanPattern = RegExp(r'(`{1,3})([^`]{1,4000}?)\1');
final RegExp _inlinePattern = RegExp(
    r'(`{1,3})([^`]{1,4000}?)\1'
    r'|\*\*\*(.{1,4000}?)\*\*\*'
    r'|\*\*(.{1,4000}?)\*\*'
    r'|==(.{1,4000}?)=='
    r'|~~(.{1,4000}?)~~'
    r'|\*([^\s*](?:[^*]{0,4000}?[^\s*])?)\*'
    // Underscore emphasis only at word boundaries, so snake_case
    // identifiers keep their underscores.
    r'|(?<![A-Za-z0-9_])_([^\s_](?:[^_]{0,4000}?[^\s_])?)_(?![A-Za-z0-9_])');
final RegExp _unsafeFileNameChars = RegExp(
    r'[\\/:*?"<>|\x00-\x1F\x7F\u00AD\u061C\u180E\u200B\u200E\u200F'
    r'\u202A-\u202E\u2060\u2066-\u2069\uFEFF]');
final RegExp _invisibleTitleChars = RegExp(
    r'[\x00-\x1F\x7F\u00AD\u061C\u180E\u200B\u200E\u200F'
    r'\u202A-\u202E\u2060\u2066-\u2069\uFEFF]');

const Map<String, String> _namedEntities = {
  '&nbsp;': ' ',
  '&lt;': '<',
  '&gt;': '>',
  '&quot;': '"',
  '&apos;': "'",
  '&copy;': '©',
  '&reg;': '®',
  '&trade;': '™',
  '&hellip;': '…',
  '&mdash;': '—',
  '&ndash;': '–',
  '&laquo;': '«',
  '&raquo;': '»',
  '&deg;': '°',
  '&plusmn;': '±',
  '&times;': '×',
  '&divide;': '÷',
  '&le;': '≤',
  '&ge;': '≥',
  '&ne;': '≠',
  '&infin;': '∞',
  '&alpha;': 'α',
  '&beta;': 'β',
  '&gamma;': 'γ',
  '&delta;': 'δ',
  '&lambda;': 'λ',
  '&mu;': 'μ',
  '&pi;': 'π',
  '&sigma;': 'σ',
  '&omega;': 'ω',
};

/// Splits one very long block's text into painter-sized chunks at a
/// space or line break near the limit. A single 100k-character
/// paragraph was laid out whole (twice: probe and real pass) before
/// the page cap could stop anything; chunked, layout stops at the cap
/// like every other block. Normal blocks pass through untouched.
List<String> _chunkText(String text, {bool preferNewline = false}) {
  const limit = 12000;
  if (text.length <= limit) return [text];
  final chunks = <String>[];
  var rest = text;
  while (rest.length > limit) {
    var cut = preferNewline
        ? rest.lastIndexOf('\n', limit)
        : rest.lastIndexOf(' ', limit);
    if (cut < limit ~/ 2) cut = rest.lastIndexOf(' ', limit);
    if (cut < limit ~/ 2) {
      cut = limit;
      final last = rest.codeUnitAt(cut - 1);
      if (last >= 0xD800 && last <= 0xDBFF) cut--;
      chunks.add(rest.substring(0, cut));
      rest = rest.substring(cut);
    } else {
      chunks.add(rest.substring(0, cut));
      rest = rest.substring(cut + 1);
      if (!preferNewline) rest = rest.trimLeft();
    }
  }
  if (rest.isNotEmpty) chunks.add(rest);
  return chunks;
}

/// Whether [text] reads right-to-left, by its first strong character:
/// an English answer's paragraphs belong on the left in LTR order, not
/// right-aligned with their punctuation mirrored by an RTL paragraph.
bool _readsRtl(String text) {
  for (final rune in text.runes) {
    if ((rune >= 0x0590 && rune <= 0x05FF) || // Hebrew
        (rune >= 0x0600 && rune <= 0x06FF) || // Arabic
        (rune >= 0x0750 && rune <= 0x077F) ||
        (rune >= 0x08A0 && rune <= 0x08FF) ||
        (rune >= 0xFB50 && rune <= 0xFDFF) ||
        (rune >= 0xFE70 && rune <= 0xFEFF)) {
      return true;
    }
    if ((rune >= 0x41 && rune <= 0x5A) ||
        (rune >= 0x61 && rune <= 0x7A) ||
        (rune >= 0x00C0 && rune <= 0x024F)) {
      return false;
    }
  }
  return true;
}

/// Parses the light markdown Cosmo writes — the same conventions as the
/// web: `#`/`##`/`###` headings, `-` bullets, `1.` numbered items,
/// `| tables |`, and `> تعريف:` / `> اسكيمة الحفظ:` / `> معادلة:` /
/// `> تنبيه امتحان:` callouts (continuation `>` lines join the callout).
List<CosmoPdfBlock> parseCosmoPdfBlocks(String markdown) {
  final blocks = <CosmoPdfBlock>[];
  // CRLF, lone CR (old exports) and the Unicode line separators are
  // all line breaks; a leading BOM is not part of the first heading.
  final lines = markdown
      .replaceFirst('\uFEFF', '')
      .replaceAll('\r\n', '\n')
      .replaceAll('\r', '\n')
      .replaceAll('\u2028', '\n')
      .replaceAll('\u2029', '\n')
      .split('\n');
  var paragraph = <String>[];

  void flushParagraph() {
    if (paragraph.isEmpty) return;
    final text = paragraph.join(' ').trim();
    paragraph = <String>[];
    if (text.isNotEmpty) {
      for (final chunk in _chunkText(text)) {
        blocks.add(
            CosmoPdfBlock(kind: CosmoPdfBlockKind.paragraph, text: chunk));
      }
    }
  }

  bool isTableRow(String line) =>
      line.startsWith('|') && line.endsWith('|') && line.length > 2;
  // Splits on unescaped pipes only: a cell may carry a literal «\|»
  // (a formula, a set), and splitting there invents a column and
  // shifts every cell after it into the wrong one.
  List<String> splitCells(String line) {
    var body = line.trim();
    if (body.startsWith('|')) body = body.substring(1);
    if (body.endsWith('|')) {
      // The closing pipe is a delimiter unless an odd run of
      // backslashes escapes it («\|» literal, «\\|» delimiter).
      var backslashes = 0;
      for (var index = body.length - 2;
          index >= 0 && body[index] == r'\';
          index--) {
        backslashes++;
      }
      if (backslashes.isEven) {
        body = body.substring(0, body.length - 1);
      }
    }
    final cells = <String>[];
    final current = StringBuffer();
    for (var index = 0; index < body.length; index++) {
      final char = body[index];
      if (char == r'\' &&
          index + 1 < body.length &&
          (body[index + 1] == '|' || body[index + 1] == r'\')) {
        // «\|» is a literal pipe in the cell; «\\|» is a literal
        // backslash and then a real delimiter, so the escaped
        // backslash is consumed here and the pipe still splits.
        current.write(body[index + 1]);
        index++;
      } else if (char == '|') {
        cells.add(current.toString());
        current.clear();
      } else {
        current.write(char);
      }
    }
    cells.add(current.toString());
    return cells;
  }

  bool isTableSeparator(String line) {
    if (!line.contains('-')) return false;
    final cells = splitCells(line);
    return cells.isNotEmpty &&
        cells.every((cell) => _tableSeparatorCell.hasMatch(cell));
  }

  List<String> tableCells(String line) {
    final cells = splitCells(line).map((cell) {
      final clean = cell.trim();
      // One book-length cell would be laid out whole before its first
      // slice paints; a table cell is a phrase, not a chapter.
      return _truncate(clean, 4000);
    }).toList();
    // The page draws at most six columns. Columns past the sixth are
    // folded into it, not dropped: a wide comparison table losing its
    // last columns silently is worse than one crowded cell.
    if (cells.length > 6) {
      return [...cells.take(5), cells.skip(5).join(' | ')];
    }
    return cells;
  }

  var i = 0;

  /// Indented lines under a bullet/numbered item are its wrapped
  /// continuation, not a new paragraph at full width with a gap.
  String collectContinuation(String first) {
    var text = first;
    while (i < lines.length) {
      final raw = lines[i];
      final trimmed = raw.trim();
      if (trimmed.isEmpty) break;
      if (!raw.startsWith('  ') && !raw.startsWith('\t')) break;
      if (trimmed.startsWith('#') ||
          trimmed.startsWith('>') ||
          _hrPattern.hasMatch(trimmed) ||
          _fencePattern.hasMatch(trimmed) ||
          _bulletPattern.hasMatch(trimmed) ||
          _numberedPattern.hasMatch(trimmed) ||
          isTableRow(trimmed)) {
        break;
      }
      text = '$text $trimmed';
      i++;
    }
    return text;
  }

  while (i < lines.length) {
    final line = lines[i].trim();
    i++;
    if (line.isEmpty) {
      flushParagraph();
      continue;
    }
    if (_hrPattern.hasMatch(line)) {
      flushParagraph();
      continue;
    }
    final fence = _fencePattern.firstMatch(line);
    // A fence that also closes on the same line is inline code in a
    // sentence, not a block: opening a block there would swallow the
    // rest of the answer as code.
    if (fence != null &&
        !line.substring(fence.end).contains(fence.group(1)![0] * 3)) {
      flushParagraph();
      final marker = fence.group(1)![0];
      final fenceLength = fence.group(1)!.length;
      final code = <String>[];
      // Raw lines, untrimmed: indentation and line breaks are the
      // content. An unclosed fence (a truncated answer) runs to the
      // end rather than leaking its lines back into the prose parser,
      // where a «# comment» would become a section heading. Only a
      // bare run of at least the opening length closes it: a shorter
      // fence or a fence with an info string inside a longer block
      // is content, not the end.
      while (i < lines.length) {
        final raw = lines[i];
        i++;
        final trimmed = raw.trim();
        if (trimmed.length >= fenceLength &&
            trimmed.split('').every((char) => char == marker)) {
          break;
        }
        code.add(raw);
      }
      // Blank lines at the edges go; the first line's indentation is
      // content and stays.
      while (code.isNotEmpty && code.first.trim().isEmpty) {
        code.removeAt(0);
      }
      while (code.isNotEmpty && code.last.trim().isEmpty) {
        code.removeLast();
      }
      final text = _truncate(code.join('\n'), 60000);
      if (text.trim().isNotEmpty) {
        for (final chunk in _chunkText(text, preferNewline: true)) {
          blocks.add(CosmoPdfBlock(
            kind: CosmoPdfBlockKind.paragraph,
            text: chunk,
            verbatim: true,
          ));
        }
      }
      continue;
    }
    final heading = _headingPattern.firstMatch(line);
    if (heading != null) {
      flushParagraph();
      // A closing run of hashes («## العنوان ##») is markup, not part
      // of the title the cover and contents repeat.
      final headingText = _truncate(
          _stripInline(heading
              .group(2)!
              .trim()
              .replaceAll(_closingHashesPattern, '')
              .trim()),
          300);
      // A heading whose text was only markup («## ** **») would paint
      // a blank section band and a blank contents row; it is not a
      // section.
      if (headingText.isNotEmpty) {
        blocks.add(CosmoPdfBlock(
          kind: CosmoPdfBlockKind.heading,
          level: math.min(3, heading.group(1)!.length),
          text: headingText,
        ));
      }
      continue;
    }
    // A table may also be written without the outer pipes («الاسم |
    // النسبة» over «--- | ---»); the separator row under it, with the
    // same cell count, is what tells it apart from prose with a pipe.
    final bareTable = !isTableRow(line) &&
        line.contains('|') &&
        i < lines.length &&
        isTableSeparator(lines[i].trim()) &&
        splitCells(line).length == splitCells(lines[i].trim()).length;
    if (isTableRow(line) || bareTable) {
      flushParagraph();
      final rows = <List<String>>[];
      var current = line;
      // Only the separator under the header is markup. A later row of
      // dashes is data («| - | - |» in a comparison) and stays.
      var separatorPending = true;
      while (true) {
        if (separatorPending && rows.length <= 1 && isTableSeparator(current)) {
          separatorPending = false;
        } else {
          rows.add(tableCells(current));
          if (rows.length > 1) separatorPending = false;
        }
        if (i >= lines.length) break;
        final next = lines[i].trim();
        // A following block is not a row just because it contains a
        // pipe: a bullet, a numbered step, a fence or a rule after a
        // table used to be swallowed into it.
        if (next.startsWith('#') ||
            next.startsWith('>') ||
            _hrPattern.hasMatch(next) ||
            _fencePattern.hasMatch(next) ||
            _bulletPattern.hasMatch(next) ||
            _numberedPattern.hasMatch(next)) {
          break;
        }
        if (!isTableRow(next) && !next.contains('|')) break;
        current = next;
        i++;
      }
      if (rows.isNotEmpty) {
        // The header decides the column count. A wider data row folds
        // its extra cells into the last column instead of inventing
        // a column that shifts the header out of alignment; a
        // narrower row pads with empty cells.
        final width = rows.first.length;
        final normalised = <List<String>>[
          for (final row in rows)
            if (row.length > width)
              [...row.take(width - 1), row.skip(width - 1).join(' | ')]
            else if (row.length < width)
              [...row, ...List<String>.filled(width - row.length, '')]
            else
              row,
        ];
        blocks.add(
            CosmoPdfBlock(kind: CosmoPdfBlockKind.table, rows: normalised));
      }
      continue;
    }
    if (line.startsWith('>')) {
      flushParagraph();
      final body = <String>[];
      // Repeated markers are a nested quote, not text: «>>» must not
      // leave a stray «>» at the start of the box.
      String unquote(String quoted) =>
          quoted.replaceFirst(_unquotePattern, '').trim();
      var current = unquote(line);
      CosmoPdfCalloutKind kind = CosmoPdfCalloutKind.note;
      var title = 'ملاحظة';
      for (final entry in _calloutLabels.entries) {
        // The label must end at its colon (or stand alone): without
        // that, «> تعريفات مهمة» matched «تعريف» and the box ate the
        // first letters of the sentence it was quoting. Cosmo also
        // bolds the label sometimes («> **تعريف:**»), so the bold
        // markers around it are markup here, not text.
        final match = RegExp(
                '^\\*{0,2}${entry.key}\\*{0,2}'
                '(?:\\s*[:：]\\*{0,2}\\s*(.*)|\\s+[-–—]\\s+(.*))?\$')
            .firstMatch(current);
        if (match != null) {
          kind = entry.value.$1;
          title = entry.value.$2;
          current = (match.group(1) ?? match.group(2) ?? '').trim();
          break;
        }
      }
      if (current.isNotEmpty) body.add(current);
      while (i < lines.length && lines[i].trim().startsWith('>')) {
        final extra = unquote(lines[i].trim());
        if (extra.isNotEmpty) body.add(extra);
        i++;
      }
      // An empty quote is not a note worth a box on the page.
      if (body.isNotEmpty) {
        final chunks = _chunkText(body.join(' '));
        for (var chunkIndex = 0; chunkIndex < chunks.length; chunkIndex++) {
          blocks.add(CosmoPdfBlock(
            kind: CosmoPdfBlockKind.callout,
            text: chunks[chunkIndex],
            calloutKind: kind,
            // Continuation chunks of one huge callout do not repeat
            // the title halfway down the box.
            calloutTitle: chunkIndex == 0 ? title : '',
          ));
        }
      }
      continue;
    }
    final bullet = _bulletPattern.firstMatch(line);
    if (bullet != null) {
      flushParagraph();
      final chunks =
          _chunkText(collectContinuation(bullet.group(1)!.trim()));
      for (var chunkIndex = 0; chunkIndex < chunks.length; chunkIndex++) {
        blocks.add(CosmoPdfBlock(
          // Continuation chunks of one huge item carry no second
          // marker halfway through it.
          kind: chunkIndex == 0
              ? CosmoPdfBlockKind.bullet
              : CosmoPdfBlockKind.paragraph,
          text: chunks[chunkIndex],
        ));
      }
      continue;
    }
    // Arabic-Indic digits («١.», and the Eastern «۱.») are how an
    // Arabic answer often numbers its steps; they are the same list,
    // not prose starting with a stray digit.
    final numbered = _numberedPattern.firstMatch(line);
    if (numbered != null) {
      flushParagraph();
      final digits = numbered.group(1)!.replaceAllMapped(_arabicDigitPattern,
          (match) {
        final unit = match.group(0)!.codeUnitAt(0);
        return '${unit - (unit >= 0x6F0 ? 0x6F0 : 0x660)}';
      });
      final chunks =
          _chunkText(collectContinuation(numbered.group(2)!.trim()));
      for (var chunkIndex = 0; chunkIndex < chunks.length; chunkIndex++) {
        blocks.add(CosmoPdfBlock(
          kind: chunkIndex == 0
              ? CosmoPdfBlockKind.numbered
              : CosmoPdfBlockKind.paragraph,
          number: int.parse(digits),
          text: chunks[chunkIndex],
        ));
      }
      continue;
    }
    paragraph.add(line);
  }
  flushParagraph();
  return blocks;
}

/// The document title for an answer: its first heading, or [fallback].
/// Scans lines only until that heading (a heading inside a fenced
/// block is code, not a title) instead of parsing the whole answer,
/// which the export then parses again anyway.
String cosmoPdfTitle(String markdown, {String fallback = 'رد كوزمو'}) {
  String? fenceMarker;
  var fenceLength = 0;
  for (final rawLine in markdown
      .replaceAll('\r\n', '\n')
      .replaceAll('\r', '\n')
      .replaceAll('\u2028', '\n')
      .replaceAll('\u2029', '\n')
      .split('\n')) {
    final line = rawLine.trim().replaceFirst('\uFEFF', '');
    final fence = _fencePattern.firstMatch(line);
    if (fenceMarker != null) {
      if (line.length >= fenceLength &&
          line.split('').every((char) => char == fenceMarker)) {
        fenceMarker = null;
      }
      continue;
    }
    if (fence != null &&
        !line.substring(fence.end).contains(fence.group(1)![0] * 3)) {
      fenceMarker = fence.group(1)![0];
      fenceLength = fence.group(1)!.length;
      continue;
    }
    final heading = _headingPattern.firstMatch(line);
    if (heading != null) {
      final text = _truncate(
          _stripInline(heading
              .group(2)!
              .trim()
              .replaceAll(_closingHashesPattern, '')
              .trim()),
          300);
      if (text.isNotEmpty) return text;
    }
  }
  return fallback;
}

/// A filesystem-safe `.pdf` name for [title].
String cosmoPdfFileName(String title) {
  var base = title
      .replaceAll(_unsafeFileNameChars, ' ')
      .replaceAll(_whitespacePattern, ' ')
      .trim();
  if (base.toLowerCase().endsWith('.pdf')) {
    base = base.substring(0, base.length - 4).trim();
  }
  base = base.replaceAll(RegExp(r'\.+\s*$'), '').trim();
  // A leading dot makes a hidden file the save dialog then cannot
  // show him; the visible name is the one to save under.
  base = base.replaceAll(RegExp(r'^[.\s]+'), '').trim();
  // A heading-length title is a filename no filesystem accepts; the
  // save dialog failing on name length looks like the export broke.
  // The cut can land after a dot or inside an emoji, so it is cleaned
  // again afterwards rather than trusted.
  base = _truncate(base, 80).replaceAll(RegExp(r'[.\s]+$'), '').trim();
  final stem = base.isEmpty ? 'cosmo' : base;
  return '$stem.pdf';
}

/// [text] cut to at most [maxLength] code units without splitting a
/// surrogate pair, so a cap never leaves half an emoji to render as a
/// replacement box in the document or its file name.
String _truncate(String text, int maxLength) {
  if (text.length <= maxLength) return text;
  var cut = text.substring(0, maxLength);
  final last = cut.codeUnitAt(cut.length - 1);
  if (last >= 0xD800 && last <= 0xDBFF) {
    cut = cut.substring(0, cut.length - 1);
  }
  while (cut.endsWith('\u200D')) {
    cut = cut.substring(0, cut.length - 1);
  }
  return cut;
}

/// Links, images and HTML written into an answer, as the words a
/// printed page can carry. A raster page cannot be tapped, so a link
/// keeps its address beside its text (unless the text already is the
/// address); an image keeps its alt text; `<br>` is a line break and
/// other tags are markup. Entities decode once, `&amp;` last so an
/// escaped `&amp;lt;` stays the literal text it was written as.
String _cleanInline(String text) {
  // Code spans are literal: a link, tag or entity written inside
  // backticks is the content being shown, not markup to resolve.
  // They pass through untouched (backticks included) for the span
  // painter; everything between them is cleaned.
  if (!text.contains('`')) return _cleanInlineSegment(text);
  final out = StringBuffer();
  var start = 0;
  for (final match in _codeSpanPattern.allMatches(text)) {
    out.write(_cleanInlineSegment(text.substring(start, match.start)));
    out.write(match.group(0));
    start = match.end;
  }
  out.write(_cleanInlineSegment(text.substring(start)));
  return out.toString();
}

String _cleanInlineSegment(String text) {
  if (!text.contains('[') && !text.contains('<') && !text.contains('&')) {
    return text;
  }
  var cleaned = text.replaceAllMapped(
    _imagePattern,
    (match) => match.group(1)!.trim(),
  );
  cleaned = cleaned.replaceAllMapped(
    _linkPattern,
    (match) {
      final label = match.group(1)!.trim();
      // Drop an optional «"title"» after the address, and unwrap an
      // angle-bracketed address («[x](<https://…>)»).
      var url = match.group(2)!.trim();
      if (url.startsWith('<') && url.contains('>')) {
        url = url.substring(1, url.indexOf('>'));
      } else {
        url = url.split(_whitespacePattern).first;
      }
      if (url.isEmpty || url == label) return label;
      return '$label ($url)';
    },
  );
  cleaned = cleaned.replaceAllMapped(
    _autolinkPattern,
    (match) => match.group(1)!,
  );
  cleaned = cleaned.replaceAll(_brPattern, '\n');
  cleaned = cleaned.replaceAll(_htmlTagPattern, '');
  cleaned = cleaned.replaceAllMapped(
    _entityPattern,
    (match) {
      final body = match.group(1)!;
      final code = body.startsWith('x') || body.startsWith('X')
          ? int.tryParse(body.substring(1), radix: 16)
          : int.tryParse(body);
      if (code == null ||
          code <= 0 ||
          code > 0x10FFFF ||
          (code >= 0xD800 && code <= 0xDFFF)) {
        return match.group(0)!;
      }
      return String.fromCharCode(code);
    },
  );
  if (cleaned.contains('&')) {
    for (final entry in _namedEntities.entries) {
      cleaned = cleaned.replaceAll(entry.key, entry.value);
    }
    // «&amp;» last, so an escaped «&amp;lt;» stays literal text.
    cleaned = cleaned.replaceAll('&amp;', '&');
  }
  return cleaned;
}

String _stripInline(String text) {
  // Code-span content is literal even in a heading title («`**x**`»
  // keeps its asterisks); park it behind placeholders while the
  // emphasis markers around it are stripped.
  final codeSpans = <String>[];
  final parked = _cleanInline(text).replaceAllMapped(_codeSpanPattern, (match) {
    codeSpans.add(match.group(2)!);
    return '\uE000${codeSpans.length - 1}\uE001';
  });
  var stripped = parked;
  // Repeated, so nested emphasis («**a *b* c**») strips both layers.
  for (var pass = 0; pass < 4; pass++) {
    final next = stripped.replaceAllMapped(
      _inlinePattern,
      (match) =>
          match.group(3) ??
          match.group(4) ??
          match.group(5) ??
          match.group(6) ??
          match.group(7) ??
          match.group(8) ??
          match.group(0)!,
    );
    if (next == stripped) break;
    stripped = next;
  }
  stripped = stripped.replaceAll('`', '').trim();
  for (var index = 0; index < codeSpans.length; index++) {
    stripped =
        stripped.replaceAll('\uE000$index\uE001', codeSpans[index]);
  }
  return stripped.trim();
}

/// Builds the styled PDF bytes for [markdown] under [title].
Future<Uint8List> buildCosmoPdf({
  required String title,
  required String markdown,
}) async {
  // One line, whatever the caller handed over: a title with line
  // breaks painted them into the cover and wrapped the footer off
  // the page.
  final rawTitle = title
      .replaceAll(_invisibleTitleChars, ' ')
      .replaceAll(_whitespacePattern, ' ')
      .trim();
  // The cover, footer and PDF info dictionary all carry the title; an
  // answer-length "title" painted over the whole cover. A title of
  // only invisible direction controls is no title at all.
  final truncatedTitle = _truncate(rawTitle, 160).trim();
  final cleanTitle = truncatedTitle.isEmpty ? 'رد كوزمو' : truncatedTitle;
  final truncated = markdown.length > 300000;
  final capped = truncated ? _truncate(markdown, 300000) : markdown;
  var blocks = parseCosmoPdfBlocks(capped);
  // The cover carries the title; a matching first heading would repeat it.
  if (blocks.isNotEmpty &&
      blocks.first.kind == CosmoPdfBlockKind.heading &&
      blocks.first.level == 1 &&
      blocks.first.text == cleanTitle) {
    blocks = blocks.sublist(1);
  }
  if (blocks.isEmpty) {
    blocks = const [
      CosmoPdfBlock(kind: CosmoPdfBlockKind.paragraph, text: 'لا يوجد محتوى.'),
    ];
  }
  if (truncated) {
    // Said on the first page, not discovered at the abrupt end: the
    // export holds the first part of a very long answer, and a
    // student revising from it should know the rest is missing.
    blocks = [
      const CosmoPdfBlock(
        kind: CosmoPdfBlockKind.callout,
        text: 'المحتوى أطول من حد التصدير، فالملف ده فيه أول جزء منه بس.',
        calloutKind: CosmoPdfCalloutKind.note,
        calloutTitle: 'ملاحظة',
      ),
      ...blocks,
    ];
  }

  // Pass 1 lays the document out to learn the page count and where each
  // section lands (for the contents page and the footer totals); pass 2
  // draws it for real. Layout is deterministic, so both agree.
  final probe = _Renderer(
    title: cleanTitle,
    blocks: blocks,
    totalPages: null,
    sectionPages: const {},
  );
  final probePages = probe.render();
  final sectionPages = probe.foundSectionPages;
  final totalPages = probePages.length;
  for (final picture in probePages) {
    picture.dispose();
  }

  final renderer = _Renderer(
    title: cleanTitle,
    blocks: blocks,
    totalPages: totalPages,
    sectionPages: sectionPages,
  );
  final pages = renderer.render();
  final images = <Uint8List>[];
  try {
    for (final picture in pages) {
      images.add(await _rasterise(picture));
    }
  } finally {
    // Disposed even when a rasterise fails halfway: each picture holds
    // native display-list memory the GC does not hurry to reclaim.
    for (final picture in pages) {
      picture.dispose();
    }
  }
  return _assemblePdf(images, cleanTitle);
}

/// Builds the styled PDF and hands it to the system save dialog, so the member
/// picks where it lands: Downloads, Drive, anywhere they can open it later.
///
/// The app's own documents folder is private on Android. A PDF written there
/// exists, but no file manager on the phone can show it and nothing in the app
/// can reopen it, so «اتحفظ» was true and useless at the same time. The save has
/// to go through the picker for the file to be really his.
///
/// Returns the location it was saved to, or null when he cancelled the dialog.
Future<String?> saveCosmoStyledPdf({
  required String title,
  required String markdown,
}) async {
  final bytes = await buildCosmoPdf(title: title, markdown: markdown);
  // The same call the backup download in the security cards uses: a name and
  // the bytes, no type filter. On Android the picker writes the bytes itself
  // and hands back where they landed; a custom type filter is ignored there
  // and only adds a way for the call to fail.
  try {
    return await FilePicker.saveFile(
      dialogTitle: 'احفظ ملف PDF',
      fileName: cosmoPdfFileName(title),
      bytes: bytes,
    );
  } on PlatformException {
    throw StateError('تعذر حفظ ملف PDF. حاول تاني.');
  } on MissingPluginException {
    throw StateError('تعذر حفظ ملف PDF. حاول تاني.');
  }
}

Future<Uint8List> _rasterise(ui.Picture picture) async {
  final image =
      await picture.toImage(_Renderer.pageWidth, _Renderer.pageHeight);
  try {
    final data = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
    if (data == null) throw StateError('تعذر رسم صفحة PDF');
    // ~2.2M pixels of RGBA->RGB plus zlib per page used to run on the
    // UI isolate and freeze the chat while a summary exported; the
    // conversion is pure bytes, so it travels to a background isolate.
    final rgba =
        data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
    return compute(_compressRgbaPage, rgba);
  } finally {
    image.dispose();
  }
}

/// RGBA -> RGB + zlib for one rasterised page. Top-level and pure so
/// [compute] can run it off the UI isolate; the alpha byte is dropped
/// because PDF image XObjects here carry DeviceRGB with no mask.
Uint8List _compressRgbaPage(Uint8List rgba) {
  final rgb = Uint8List(rgba.length ~/ 4 * 3);
  var target = 0;
  for (var source = 0; source + 3 < rgba.length; source += 4) {
    rgb[target++] = rgba[source];
    rgb[target++] = rgba[source + 1];
    rgb[target++] = rgba[source + 2];
  }
  return Uint8List.fromList(ZLibEncoder().convert(rgb));
}

/// Minimal PDF 1.4: catalog, pages tree, then page/content/image objects
/// per page, an info dictionary, and a byte-accurate xref table.
Uint8List _assemblePdf(List<Uint8List> compressedPages, String title) {
  const pageWidthPt = 595.28;
  const pageHeightPt = 841.89;
  final pageCount = compressedPages.length;
  // Object numbers: 1 catalog, 2 pages, 3 info, then 3 per page.
  int pageObject(int index) => 4 + index * 3;
  int contentObject(int index) => 5 + index * 3;
  int imageObject(int index) => 6 + index * 3;
  final objectCount = 3 + pageCount * 3;

  final out = BytesBuilder();
  final offsets = List<int>.filled(objectCount + 1, 0);
  void write(String text) => out.add(Uint8List.fromList(text.codeUnits));
  void beginObject(int number) {
    offsets[number] = out.length;
    write('$number 0 obj\n');
  }

  write('%PDF-1.4\n%');
  out.add(Uint8List.fromList(const [0xE2, 0xE3, 0xCF, 0xD3]));
  write('\n');

  beginObject(1);
  write('<< /Type /Catalog /Pages 2 0 R >>\nendobj\n');

  beginObject(2);
  final kids = [for (var i = 0; i < pageCount; i++) '${pageObject(i)} 0 R'];
  write('<< /Type /Pages /Kids [${kids.join(' ')}] /Count $pageCount >>\n'
      'endobj\n');

  beginObject(3);
  write('<< /Title ${_pdfText(title)} /Producer (Quiz Space Cosmo) >>\n'
      'endobj\n');

  for (var i = 0; i < pageCount; i++) {
    beginObject(pageObject(i));
    write('<< /Type /Page /Parent 2 0 R '
        '/MediaBox [0 0 $pageWidthPt $pageHeightPt] '
        '/Resources << /XObject << /Im$i ${imageObject(i)} 0 R >> >> '
        '/Contents ${contentObject(i)} 0 R >>\nendobj\n');

    final content = 'q $pageWidthPt 0 0 $pageHeightPt 0 0 cm /Im$i Do Q\n';
    beginObject(contentObject(i));
    write('<< /Length ${content.length} >>\nstream\n$content'
        'endstream\nendobj\n');

    final image = compressedPages[i];
    beginObject(imageObject(i));
    write('<< /Type /XObject /Subtype /Image '
        '/Width ${_Renderer.pageWidth} /Height ${_Renderer.pageHeight} '
        '/ColorSpace /DeviceRGB /BitsPerComponent 8 '
        '/Filter /FlateDecode /Length ${image.length} >>\nstream\n');
    out.add(image);
    write('\nendstream\nendobj\n');
  }

  final xrefOffset = out.length;
  write('xref\n0 ${objectCount + 1}\n');
  write('0000000000 65535 f \n');
  for (var number = 1; number <= objectCount; number++) {
    write('${offsets[number].toString().padLeft(10, '0')} 00000 n \n');
  }
  write('trailer\n<< /Size ${objectCount + 1} /Root 1 0 R /Info 3 0 R >>\n'
      'startxref\n$xrefOffset\n%%EOF\n');
  return out.takeBytes();
}

/// A PDF text string as UTF-16BE hex, so an Arabic title survives.
String _pdfText(String text) {
  final buffer = StringBuffer('<FEFF');
  final units = text.codeUnits;
  for (var index = 0; index < units.length; index++) {
    var unit = units[index];
    // A lone surrogate is not valid UTF-16; some readers reject the
    // whole info dictionary over it. It becomes the replacement
    // character it would have rendered as anyway.
    if (unit >= 0xD800 && unit <= 0xDBFF) {
      final paired = index + 1 < units.length &&
          units[index + 1] >= 0xDC00 &&
          units[index + 1] <= 0xDFFF;
      if (!paired) unit = 0xFFFD;
    } else if (unit >= 0xDC00 && unit <= 0xDFFF) {
      final paired = index > 0 &&
          units[index - 1] >= 0xD800 &&
          units[index - 1] <= 0xDBFF;
      if (!paired) unit = 0xFFFD;
    }
    buffer.write(unit.toRadixString(16).padLeft(4, '0').toUpperCase());
  }
  buffer.write('>');
  return buffer.toString();
}

/// Draws the document page by page. One instance per pass; [render]
/// returns one picture per page (cover, contents when there are at least
/// two sections, then the content).
class _Renderer {
  _Renderer({
    required this.title,
    required this.blocks,
    required this.totalPages,
    required this.sectionPages,
  });

  static const pageWidth = 1240;
  static const pageHeight = 1754;
  static const _margin = 96.0;
  static const _top = 110.0;
  static const _bottom = pageHeight - 150.0;
  static const _contentWidth = pageWidth - _margin * 2;
  static const _right = pageWidth - _margin;
  static const _maxPages = 80;

  final String title;
  final List<CosmoPdfBlock> blocks;

  /// Null on the layout probe pass.
  final int? totalPages;

  /// Block index -> absolute page number, from the probe pass.
  final Map<int, int> sectionPages;

  /// Filled during [render]: where each section heading landed.
  final Map<int, int> foundSectionPages = {};

  final _t = QsTokens.light;
  final List<ui.Picture> _pages = [];
  ui.PictureRecorder? _recorder;
  Canvas? _canvas;
  double _y = _top;
  int _sectionNumber = 0;

  /// Section band colours, rotating: ink-green, brass, brick, deep green.
  List<Color> get _palette => [
        Color.lerp(_t.ink, _t.success, 0.45)!,
        _t.brassDeep,
        _t.brick,
        _t.inkSoft,
        Color.lerp(_t.success, _t.brass, 0.35)!,
      ];

  List<ui.Picture> render() {
    _drawCover();
    // The contents lists the level-1 sections; a document written with
    // level-2 headings only lists those instead.
    var sections = <int>[
      for (var i = 0; i < blocks.length; i++)
        if (blocks[i].kind == CosmoPdfBlockKind.heading && blocks[i].level == 1)
          i,
    ];
    if (sections.isEmpty) {
      sections = <int>[
        for (var i = 0; i < blocks.length; i++)
          if (blocks[i].kind == CosmoPdfBlockKind.heading &&
              blocks[i].level == 2)
            i,
      ];
    }
    // The contents lists at most the first hundred sections: a document
    // of nothing but headings otherwise spent more pages on its index
    // than the page cap allows the document itself.
    if (sections.length >= 2) _drawContents(sections.take(100).toList());
    _beginPage();
    for (var i = 0; i < blocks.length; i++) {
      if (_pages.length >= _maxPages) break;
      _drawBlock(blocks[i], i);
    }
    if (_pages.length >= _maxPages) {
      // The cap is already reached in completed pages, so the page
      // still open is past it (a section band or flow opened it after
      // the last in-cap page closed). Discard it instead of shipping
      // an 81st page the footer total then contradicts.
      _recorder!.endRecording().dispose();
      _recorder = null;
      _canvas = null;
    } else {
      _endPage();
    }
    return _pages;
  }

  // --- page scaffolding -------------------------------------------------

  void _beginPage() {
    _recorder = ui.PictureRecorder();
    _canvas = Canvas(_recorder!);
    _canvas!.drawRect(
      const Rect.fromLTWH(0, 0, pageWidth * 1.0, pageHeight * 1.0),
      Paint()..color = _t.paperRaised,
    );
    _y = _top;
  }

  void _endPage({bool footer = true}) {
    final canvas = _canvas!;
    if (footer) _drawFooter(canvas, _pages.length + 1);
    _pages.add(_recorder!.endRecording());
    _recorder = null;
    _canvas = null;
  }

  void _newPage() {
    _endPage();
    _beginPage();
  }

  /// Moves to a fresh page when [height] does not fit what is left.
  void _ensure(double height) {
    if (_y + height > _bottom && _y > _top) _newPage();
  }

  void _drawFooter(Canvas canvas, int pageNumber) {
    final lineY = pageHeight - 108.0;
    canvas.drawLine(
      Offset(_margin, lineY),
      Offset(_right, lineY),
      Paint()
        ..color = _t.brass.withValues(alpha: 0.55)
        ..strokeWidth = 2,
    );
    final style = TextStyle(
      fontFamily: QsFont.bodyFamily,
      fontSize: 23,
      color: _t.inkFaint,
    );
    _paintText(canvas, title, style,
        x: _margin + 220,
        width: _contentWidth - 220,
        y: lineY + 16,
        maxLines: 1);
    final total = totalPages;
    final label =
        total == null ? 'صفحة $pageNumber' : 'صفحة $pageNumber من $total';
    _paintText(canvas, label, style,
        x: _margin,
        width: 210,
        y: lineY + 16,
        align: TextAlign.left,
        maxLines: 1);
  }

  // --- text helpers -----------------------------------------------------

  TextPainter _painter(
    String text,
    TextStyle style, {
    required double width,
    TextAlign align = TextAlign.right,
    bool rich = false,
    bool onDark = false,
    int? maxLines,
    TextDirection direction = TextDirection.rtl,
  }) {
    final painter = TextPainter(
      text: rich
          ? TextSpan(children: _inlineSpans(text, style, onDark: onDark))
          : TextSpan(text: text, style: style),
      textDirection: direction,
      textAlign: align,
      // A one-line slot (footer, contents row, chip) ellipsises a long
      // title instead of wrapping it over the rows below or off the
      // foot of the page.
      maxLines: maxLines,
      ellipsis: maxLines == null ? null : '…',
    )..layout(minWidth: width, maxWidth: width);
    return painter;
  }

  /// Emphasis spans over the base style: code, `**bold**`, `==accent==`,
  /// `~~struck~~`, `*italic*` and `_italic_`, nested («**a *b* c**»
  /// keeps both). On a dark ground (a table header) the emphasis
  /// colours flip with it: ink on ink-green was a bold word nobody
  /// could read. Code spans are matched first, so markup written
  /// inside backticks stays literal.
  List<TextSpan> _inlineSpans(String text, TextStyle base,
      {bool onDark = false, int depth = 0}) {
    final cleaned = depth == 0 ? _cleanInline(text) : text;
    final spans = <TextSpan>[];
    var start = 0;
    for (final match in _inlinePattern.allMatches(cleaned)) {
      if (match.start > start) {
        spans.add(TextSpan(
            text: cleaned.substring(start, match.start), style: base));
      }
      final String inner;
      final TextStyle innerStyle;
      if (match.group(2) != null) {
        // Code: literal, no nested markup.
        inner = match.group(2)!;
        innerStyle = base.copyWith(fontWeight: FontWeight.w700);
        spans.add(TextSpan(text: inner, style: innerStyle));
        start = match.end;
        continue;
      } else if (match.group(3) != null || match.group(4) != null) {
        inner = (match.group(3) ?? match.group(4))!;
        innerStyle = base.copyWith(
          fontWeight: FontWeight.w700,
          fontStyle:
              match.group(3) != null ? FontStyle.italic : base.fontStyle,
          color: onDark ? _t.onPrimary : _t.ink,
        );
      } else if (match.group(5) != null) {
        inner = match.group(5)!;
        innerStyle = base.copyWith(
          fontWeight: FontWeight.w700,
          color: onDark ? _t.brassBright : _t.brassDeep,
        );
      } else if (match.group(6) != null) {
        inner = match.group(6)!;
        innerStyle =
            base.copyWith(decoration: TextDecoration.lineThrough);
      } else {
        inner = (match.group(7) ?? match.group(8))!;
        innerStyle = base.copyWith(fontStyle: FontStyle.italic);
      }
      if (depth < 4 && _inlinePattern.hasMatch(inner)) {
        spans.addAll(
            _inlineSpans(inner, innerStyle, onDark: onDark, depth: depth + 1));
      } else {
        spans.add(TextSpan(text: inner, style: innerStyle));
      }
      start = match.end;
    }
    if (start < cleaned.length) {
      spans.add(TextSpan(text: cleaned.substring(start), style: base));
    }
    return spans.isEmpty ? [TextSpan(text: cleaned, style: base)] : spans;
  }

  void _paintText(
    Canvas canvas,
    String text,
    TextStyle style, {
    required double x,
    required double width,
    required double y,
    TextAlign align = TextAlign.right,
    int? maxLines,
  }) {
    _painter(text, style, width: width, align: align, maxLines: maxLines)
        .paint(canvas, Offset(x, y));
  }

  TextStyle get _bodyStyle => TextStyle(
        fontFamily: QsFont.bodyFamily,
        fontSize: 30,
        height: 1.65,
        color: Color.lerp(_t.ink, _t.inkSoft, 0.35),
      );

  /// Flows a laid-out painter down the page line by line, breaking across
  /// pages. [decorate] paints behind each page segment (callout boxes,
  /// list markers) before its lines are drawn.
  void _flow(
    TextPainter painter, {
    required double x,
    double gapAfter = 14,
    double padTop = 0,
    double padBottom = 0,
    void Function(Rect segment, bool first, bool last)? decorate,
  }) {
    final lineHeights = [
      for (final metric in painter.computeLineMetrics()) metric.height,
    ];
    if (lineHeights.isEmpty) lineHeights.add(painter.height);
    var line = 0;
    var painted = 0.0;
    var first = true;
    while (line < lineHeights.length) {
      // The block loop checks the page cap between blocks, but one huge
      // paragraph/callout flows page after page inside this loop and
      // never came back to that check.
      if (_pages.length >= _maxPages) return;
      final topPad = first ? padTop : 10.0;
      final available = _bottom - _y - topPad - padBottom;
      if (available < lineHeights[line] && _y > _top) {
        _newPage();
        continue;
      }
      var take = 0;
      var height = 0.0;
      while (line + take < lineHeights.length &&
          (take == 0 || height + lineHeights[line + take] <= available)) {
        height += lineHeights[line + take];
        take++;
      }
      final last = line + take >= lineHeights.length;
      final segmentHeight = topPad + height + (last ? padBottom : 10.0);
      decorate?.call(
        Rect.fromLTWH(_margin, _y, _contentWidth, segmentHeight),
        first,
        last,
      );
      _canvas!.save();
      _canvas!
          .clipRect(Rect.fromLTWH(0, _y + topPad, pageWidth * 1.0, height + 4));
      painter.paint(_canvas!, Offset(x, _y + topPad - painted));
      _canvas!.restore();
      _y += segmentHeight;
      painted += height;
      line += take;
      first = false;
      if (!last) _newPage();
    }
    _y += gapAfter;
  }

  // --- cover and contents ----------------------------------------------

  void _drawCover() {
    _beginPage();
    final canvas = _canvas!;
    final deep = QsTokens.dark.paperDeep;
    final bright = Color.lerp(_t.success, _t.ink, 0.25)!;
    canvas.drawRect(
      const Rect.fromLTWH(0, 0, pageWidth * 1.0, pageHeight * 1.0),
      Paint()
        ..shader = ui.Gradient.linear(
          const Offset(0, 0),
          const Offset(pageWidth * 0.6, pageHeight * 1.0),
          [deep, bright],
        ),
    );
    // Gold rings, top corner.
    for (final radius in [190.0, 300.0, 420.0]) {
      canvas.drawCircle(
        const Offset(pageWidth - 60, 90),
        radius,
        Paint()
          ..color = _t.brassBright.withValues(alpha: 0.30)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 3,
      );
    }
    canvas.drawCircle(
      const Offset(70, pageHeight - 120),
      240,
      Paint()
        ..color = _t.brassBright.withValues(alpha: 0.18)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 3,
    );

    var y = 300.0;
    _paintText(
      canvas,
      'QUIZ SPACE · COSMO',
      TextStyle(
        fontFamily: QsFont.family,
        fontSize: 30,
        fontWeight: QsFont.heavy,
        color: _t.brassBright,
        letterSpacing: 6,
      ),
      x: _margin,
      width: _contentWidth,
      y: y,
    );
    y += 90;
    // A long title steps down in size until it fits its band: at the
    // full display size a 160-character title ran over the badge, the
    // description and the foot of the cover.
    var titlePainter = _painter(
      title,
      TextStyle(
        fontFamily: QsFont.displayFamily,
        fontSize: 82,
        height: 1.45,
        fontWeight: QsFont.display,
        color: _t.onPrimary,
      ),
      width: _contentWidth,
    );
    for (final fontSize in [68.0, 56.0, 46.0, 38.0]) {
      if (titlePainter.height <= 600) break;
      titlePainter = _painter(
        title,
        TextStyle(
          fontFamily: QsFont.displayFamily,
          fontSize: fontSize,
          height: 1.45,
          fontWeight: QsFont.display,
          color: _t.onPrimary,
        ),
        width: _contentWidth,
      );
    }
    titlePainter.paint(canvas, Offset(_margin, y));
    y += titlePainter.height + 44;
    canvas.drawRect(
      Rect.fromLTWH(_right - 220, y, 220, 8),
      Paint()..color = _t.brassBright,
    );
    y += 56;
    // Gold badge.
    const badge = 'مرجع مذاكرة';
    final badgePainter = _painter(
      badge,
      TextStyle(
        fontFamily: QsFont.family,
        fontSize: 32,
        fontWeight: QsFont.heavy,
        color: _t.onBrass,
      ),
      width: 320,
      align: TextAlign.center,
    );
    final badgeRect = RRect.fromRectAndRadius(
      Rect.fromLTWH(_right - 320, y, 320, 72),
      const Radius.circular(36),
    );
    canvas.drawRRect(badgeRect, Paint()..color = _t.brassBright);
    badgePainter.paint(canvas, Offset(_right - 320, y + 12));
    y += 140;
    _paintText(
      canvas,
      'ملخص منظم بأقسام ملوّنة وجداول وصناديق حفظ، جاهز للمذاكرة والطباعة.',
      TextStyle(
        fontFamily: QsFont.bodyFamily,
        fontSize: 34,
        height: 1.8,
        color: Color.lerp(_t.onPrimary, _t.success, 0.35),
      ),
      x: _margin,
      width: _contentWidth - 160,
      y: y,
    );
    _paintText(
      canvas,
      'أُعدّ بواسطة Cosmo في Quiz Space',
      TextStyle(
        fontFamily: QsFont.bodyFamily,
        fontSize: 30,
        color: Color.lerp(_t.onPrimary, _t.success, 0.45),
      ),
      x: _margin,
      width: _contentWidth,
      y: pageHeight - 190,
    );
    _endPage(footer: false);
  }

  void _drawContents(List<int> sections) {
    const rowHeight = 84.0;
    var index = 0;
    while (index < sections.length) {
      _beginPage();
      final canvas = _canvas!;
      _paintText(
        canvas,
        'فهرس المحتويات',
        TextStyle(
          fontFamily: QsFont.displayFamily,
          fontSize: 56,
          fontWeight: QsFont.display,
          color: _t.ink,
        ),
        x: _margin,
        width: _contentWidth,
        y: _top,
      );
      canvas.drawRect(
        Rect.fromLTWH(_right - 260, _top + 104, 260, 7),
        Paint()..color = _t.brassBright,
      );
      var y = _top + 170;
      while (index < sections.length && y + rowHeight <= _bottom) {
        final blockIndex = sections[index];
        final colour = _palette[index % _palette.length];
        final row = RRect.fromRectAndRadius(
          Rect.fromLTWH(_margin, y, _contentWidth, rowHeight - 14),
          const Radius.circular(18),
        );
        canvas.drawRRect(
            row, Paint()..color = Color.lerp(_t.paper, colour, 0.10)!);
        // Number chip on the right (the RTL start).
        final chip = RRect.fromRectAndRadius(
          Rect.fromLTWH(_right - 96, y + 12, 72, 46),
          const Radius.circular(12),
        );
        canvas.drawRRect(chip, Paint()..color = colour);
        _paintText(
          canvas,
          '${index + 1}',
          TextStyle(
            fontFamily: QsFont.family,
            fontSize: 30,
            fontWeight: QsFont.heavy,
            color: _t.onPrimary,
          ),
          x: _right - 96,
          width: 72,
          y: y + 16,
          align: TextAlign.center,
          maxLines: 1,
        );
        _paintText(
          canvas,
          blocks[blockIndex].text,
          TextStyle(
            fontFamily: QsFont.family,
            fontSize: 32,
            fontWeight: QsFont.heavy,
            color: _t.ink,
            height: 1.3,
          ),
          x: _margin + 130,
          width: _contentWidth - 260,
          y: y + 14,
          maxLines: 1,
        );
        final page = sectionPages[blockIndex];
        _paintText(
          canvas,
          page == null ? '–' : '$page',
          TextStyle(
            fontFamily: QsFont.family,
            fontSize: 30,
            fontWeight: QsFont.heavy,
            color: _t.brassDeep,
          ),
          x: _margin + 16,
          width: 90,
          y: y + 16,
          align: TextAlign.left,
          maxLines: 1,
        );
        y += rowHeight;
        index++;
      }
      _endPage();
    }
  }

  // --- blocks ------------------------------------------------------------

  void _drawBlock(CosmoPdfBlock block, int blockIndex) {
    switch (block.kind) {
      case CosmoPdfBlockKind.heading:
        if (block.level == 1) {
          _drawSectionBand(block, blockIndex);
        } else if (block.level == 2) {
          _drawSubHeading(block, blockIndex, major: true);
        } else {
          _drawSubHeading(block, blockIndex, major: false);
        }
      case CosmoPdfBlockKind.paragraph:
        // Verbatim code and English prose read left-to-right: an RTL
        // paragraph mirrored code indentation and put English full
        // stops at the wrong end of the line.
        final rtl = !block.verbatim && _readsRtl(block.text);
        _flow(
          _painter(block.text, _bodyStyle,
              width: _contentWidth,
              rich: !block.verbatim,
              align: rtl ? TextAlign.right : TextAlign.left,
              direction: rtl ? TextDirection.rtl : TextDirection.ltr),
          x: _margin,
          gapAfter: 18,
        );
      case CosmoPdfBlockKind.bullet:
        final rtl = _readsRtl(block.text);
        _flow(
          _painter(block.text, _bodyStyle,
              width: _contentWidth - 64,
              rich: true,
              align: rtl ? TextAlign.right : TextAlign.left,
              direction: rtl ? TextDirection.rtl : TextDirection.ltr),
          x: rtl ? _margin : _margin + 64,
          gapAfter: 8,
          decorate: (segment, first, last) {
            if (!first) return;
            _canvas!.drawCircle(
              Offset(rtl ? _right - 22 : _margin + 22, segment.top + 26),
              9,
              Paint()..color = _t.brass,
            );
          },
        );
      case CosmoPdfBlockKind.numbered:
        final rtl = _readsRtl(block.text);
        _flow(
          _painter(block.text, _bodyStyle,
              width: _contentWidth - 76,
              rich: true,
              align: rtl ? TextAlign.right : TextAlign.left,
              direction: rtl ? TextDirection.rtl : TextDirection.ltr),
          x: rtl ? _margin : _margin + 76,
          gapAfter: 8,
          decorate: (segment, first, last) {
            if (!first) return;
            final centre =
                Offset(rtl ? _right - 26 : _margin + 26, segment.top + 27);
            _canvas!.drawCircle(centre, 24, Paint()..color = _t.ink);
            _paintText(
              _canvas!,
              '${block.number}',
              TextStyle(
                fontFamily: QsFont.family,
                // Three digits at the two-digit size ellipsised inside
                // the chip («10…» for step 100).
                fontSize: block.number >= 100 ? 20 : 26,
                fontWeight: QsFont.heavy,
                color: _t.onPrimary,
              ),
              x: centre.dx - 24,
              width: 48,
              y: centre.dy - (block.number >= 100 ? 15 : 19),
              align: TextAlign.center,
              maxLines: 1,
            );
          },
        );
      case CosmoPdfBlockKind.table:
        _drawTable(block);
      case CosmoPdfBlockKind.callout:
        _drawCallout(block);
    }
  }

  void _drawSectionBand(CosmoPdfBlock block, int blockIndex) {
    // A section opens on a fresh page, like the reference document,
    // unless the page is still empty.
    if (_y > _top) _newPage();
    _sectionNumber++;
    foundSectionPages[blockIndex] = _pages.length + 1;
    final colour = _palette[(_sectionNumber - 1) % _palette.length];
    final canvas = _canvas!;
    final painter = TextPainter(
      text: TextSpan(children: [
        TextSpan(
          text: 'SECTION ${_sectionNumber.toString().padLeft(2, '0')}\n',
          style: TextStyle(
            fontFamily: QsFont.family,
            fontSize: 24,
            fontWeight: QsFont.heavy,
            color: _t.onPrimary.withValues(alpha: 0.85),
            letterSpacing: 4,
            height: 1.6,
          ),
        ),
        TextSpan(
          text: block.text,
          style: TextStyle(
            fontFamily: QsFont.displayFamily,
            fontSize: 52,
            height: 1.4,
            fontWeight: QsFont.display,
            color: _t.onPrimary,
          ),
        ),
      ]),
      textDirection: TextDirection.rtl,
      textAlign: TextAlign.right,
    )..layout(minWidth: _contentWidth - 64, maxWidth: _contentWidth - 64);
    final bandHeight = painter.height + 52;
    final band = RRect.fromRectAndRadius(
      Rect.fromLTWH(_margin, _y, _contentWidth, bandHeight),
      const Radius.circular(24),
    );
    canvas.drawRRect(band, Paint()..color = colour);
    canvas.drawRect(
      Rect.fromLTWH(_margin + 32, _y + bandHeight - 12, 150, 6),
      Paint()..color = _t.brassBright,
    );
    painter.paint(canvas, Offset(_margin + 32, _y + 24));
    _y += bandHeight + 36;
  }

  int _subHeadNumber = 0;

  /// A level-2 heading flows on the current page as a subhead with a
  /// rotating colour bar; level 3 is smaller with the gold bar. Neither
  /// starts a page, but [_ensure] keeps a heading from being orphaned at
  /// the foot of one.
  void _drawSubHeading(CosmoPdfBlock block, int blockIndex,
      {required bool major}) {
    if (major) _subHeadNumber++;
    final colour = major
        ? _palette[(_subHeadNumber - 1) % _palette.length]
        : _t.brassBright;
    final painter = _painter(
      block.text,
      TextStyle(
        fontFamily: major ? QsFont.displayFamily : QsFont.family,
        fontSize: major ? 44 : 38,
        height: 1.45,
        fontWeight: major ? QsFont.display : QsFont.heavy,
        color: _t.ink,
      ),
      width: _contentWidth - (major ? 48 : 40),
    );
    // Orphan protection: the heading plus a couple of body lines, or it
    // moves to the next page whole.
    _ensure(painter.height + (major ? 130 : 100));
    foundSectionPages[blockIndex] = _pages.length + 1;
    _y += major ? 26 : 16;
    final barWidth = major ? 14.0 : 10.0;
    _canvas!.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromLTWH(_right - barWidth, _y + 6, barWidth, painter.height - 8),
        Radius.circular(barWidth / 2),
      ),
      Paint()..color = colour,
    );
    painter.paint(_canvas!, Offset(_margin, _y));
    _y += painter.height + (major ? 22 : 18);
  }

  (Color, Color) _calloutColours(CosmoPdfCalloutKind kind) {
    switch (kind) {
      case CosmoPdfCalloutKind.definition:
        return (_t.success, Color.lerp(_t.paperRaised, _t.success, 0.12)!);
      case CosmoPdfCalloutKind.memorisation:
        return (
          _t.brassDeep,
          Color.lerp(_t.paperRaised, _t.brassBright, 0.20)!
        );
      case CosmoPdfCalloutKind.formula:
        final blue = Color.lerp(_t.ink, _t.brick, 0.18)!;
        return (blue, Color.lerp(_t.paperRaised, blue, 0.10)!);
      case CosmoPdfCalloutKind.examTip:
        return (_t.brick, Color.lerp(_t.paperRaised, _t.brick, 0.10)!);
      case CosmoPdfCalloutKind.note:
        return (_t.inkSoft, Color.lerp(_t.paperRaised, _t.inkSoft, 0.10)!);
    }
  }

  void _drawCallout(CosmoPdfBlock block) {
    final (accent, background) = _calloutColours(block.calloutKind);
    final isFormula = block.calloutKind == CosmoPdfCalloutKind.formula;
    final painter = TextPainter(
      text: TextSpan(children: [
        // Continuation chunks of a huge callout carry no title; an
        // empty title span would paint a blank line in the box.
        if (block.calloutTitle.isNotEmpty)
          TextSpan(
            text: '${block.calloutTitle}\n',
            style: TextStyle(
              fontFamily: QsFont.family,
              fontSize: 31,
              height: 1.55,
              fontWeight: QsFont.heavy,
              color: accent,
            ),
          ),
        ..._inlineSpans(
          block.text,
          _bodyStyle.copyWith(
            fontSize: isFormula ? 33 : 30,
            fontWeight: isFormula ? FontWeight.w700 : null,
            color: isFormula ? accent : null,
          ),
        ),
      ]),
      textDirection: TextDirection.rtl,
      textAlign: isFormula ? TextAlign.center : TextAlign.right,
    )..layout(minWidth: _contentWidth - 84, maxWidth: _contentWidth - 84);
    _flow(
      painter,
      x: _margin + 42,
      gapAfter: 24,
      padTop: 26,
      padBottom: 26,
      decorate: (segment, first, last) {
        final canvas = _canvas!;
        final rect =
            RRect.fromRectAndRadius(segment, const Radius.circular(20));
        canvas.drawRRect(rect, Paint()..color = background);
        if (block.calloutKind == CosmoPdfCalloutKind.memorisation) {
          _drawDashedBorder(canvas, segment, accent);
        }
        // Thick accent bar on the RTL start edge.
        canvas.drawRRect(
          RRect.fromRectAndRadius(
            Rect.fromLTWH(
                _right - 12, segment.top + 10, 12, segment.height - 20),
            const Radius.circular(6),
          ),
          Paint()..color = accent,
        );
      },
    );
  }

  void _drawDashedBorder(Canvas canvas, Rect rect, Color colour) {
    final paint = Paint()
      ..color = colour.withValues(alpha: 0.75)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 3;
    const dash = 16.0;
    const gap = 11.0;
    void line(Offset from, Offset to) {
      final length = (to - from).distance;
      final step = (to - from) / length;
      var travelled = 0.0;
      while (travelled < length) {
        final end = math.min(travelled + dash, length);
        canvas.drawLine(from + step * travelled, from + step * end, paint);
        travelled = end + gap;
      }
    }

    final inset = rect.deflate(4);
    line(inset.topLeft, inset.topRight);
    line(inset.topRight, inset.bottomRight);
    line(inset.bottomRight, inset.bottomLeft);
    line(inset.bottomLeft, inset.topLeft);
  }

  void _drawTable(CosmoPdfBlock block) {
    final rows = block.rows;
    if (rows.isEmpty) return;
    final columnCount =
        rows.map((row) => row.length).reduce(math.max).clamp(1, 6);
    // Column widths follow the longest cell, within reason.
    final weights = List<double>.filled(columnCount, 1);
    for (var column = 0; column < columnCount; column++) {
      var longest = 4;
      for (final row in rows) {
        if (column < row.length) {
          longest = math.max(longest, row[column].length);
        }
      }
      weights[column] = math.min(34, longest).toDouble();
    }
    final totalWeight = weights.reduce((a, b) => a + b);
    // Every column keeps a floor width before the rest is shared by
    // weight: one short column beside five long ones used to come out
    // narrower than its own padding, and its text was laid out at a
    // negative width.
    const minColumnWidth = 96.0;
    final shared = _contentWidth - minColumnWidth * columnCount;
    final widths = [
      for (final weight in weights)
        minColumnWidth + shared * weight / totalWeight,
    ];
    // The first column sits at the reading start: right for an Arabic
    // table, left for an English one (whose columns used to come out
    // in reverse order).
    final rtl = _readsRtl(rows.first.join(' '));
    final lefts = List<double>.filled(columnCount, 0);
    var cursor = rtl ? _right : _margin;
    for (var column = 0; column < columnCount; column++) {
      if (rtl) cursor -= widths[column];
      lefts[column] = cursor;
      if (!rtl) cursor += widths[column];
    }

    _y += 8;
    for (var rowIndex = 0; rowIndex < rows.length; rowIndex++) {
      if (_pages.length >= _maxPages) return;
      final header = rowIndex == 0;
      final style = TextStyle(
        fontFamily: header ? QsFont.family : QsFont.bodyFamily,
        fontSize: 28,
        height: 1.5,
        fontWeight: header ? QsFont.heavy : null,
        color: header ? _t.onPrimary : Color.lerp(_t.ink, _t.inkSoft, 0.3),
      );
      final cells = <TextPainter?>[
        for (var column = 0; column < columnCount; column++)
          column < rows[rowIndex].length
              ? _painter(rows[rowIndex][column], style,
                  width: widths[column] - 36,
                  rich: true,
                  onDark: header,
                  align: rtl ? TextAlign.right : TextAlign.left,
                  direction: rtl ? TextDirection.rtl : TextDirection.ltr)
              : null,
      ];
      final rowHeight = cells.fold<double>(
              0, (max, cell) => math.max(max, cell?.height ?? 0)) +
          30;
      // A row taller than a page is painted in clipped slices.
      var painted = 0.0;
      var firstSlice = true;
      // The row loop checks the page cap between rows, but one row
      // with a book-length cell slices across page after page inside
      // this loop and never came back to that check.
      while (painted < rowHeight && _pages.length < _maxPages) {
        if (_bottom - _y < 60 && _y > _top) _newPage();
        final slice = math.min(rowHeight - painted, _bottom - _y);
        final canvas = _canvas!;
        final background = header
            ? Color.lerp(_t.ink, _t.success, 0.4)!
            : rowIndex.isEven
                ? Color.lerp(_t.paperRaised, _t.success, 0.07)!
                : _t.paperRaised;
        canvas.drawRect(
          Rect.fromLTWH(_margin, _y, _contentWidth, slice),
          Paint()..color = background,
        );
        for (var column = 0; column < columnCount; column++) {
          final cell = cells[column];
          if (cell == null) continue;
          canvas.save();
          canvas.clipRect(
              Rect.fromLTWH(lefts[column], _y, widths[column], slice));
          cell.paint(canvas, Offset(lefts[column] + 18, _y + 15 - painted));
          canvas.restore();
          if (column > 0) {
            final dividerX =
                rtl ? lefts[column] + widths[column] : lefts[column];
            canvas.drawLine(
              Offset(dividerX, _y),
              Offset(dividerX, _y + slice),
              Paint()
                ..color = _t.lineStrong
                ..strokeWidth = 1.5,
            );
          }
        }
        if (firstSlice) {
          canvas.drawLine(
            Offset(_margin, _y),
            Offset(_right, _y),
            Paint()
              ..color = _t.lineStrong
              ..strokeWidth = 1.5,
          );
        }
        _y += slice;
        painted += slice;
        firstSlice = false;
        if (painted < rowHeight) _newPage();
      }
    }
    _canvas!.drawLine(
      Offset(_margin, _y),
      Offset(_right, _y),
      Paint()
        ..color = _t.lineStrong
        ..strokeWidth = 1.5,
    );
    _y += 28;
  }
}
