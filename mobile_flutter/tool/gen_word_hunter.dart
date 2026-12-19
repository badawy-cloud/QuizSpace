// Generates lib/arcade/word_hunter_words.dart from the web word bank.
//
// src/data/wordHunterWords.ts is the single source of the «صياد الكلمات»
// bank: the same 217 words, in the same category order, must be dealt on the
// web and in the app, so the Dart copy is generated, never hand-copied. Run
// from anywhere:
//
//   dart tool/gen_word_hunter.dart
//
// Optional arguments override the input and output paths (the test beside
// the generated file parses the TypeScript itself and compares checksums,
// so a bank edited on one side only fails there instead of being played).

import 'dart:convert';
import 'dart:io';

/// FNV-1a over the UTF-8 bytes of [text], as eight hex digits — the same
/// checksum shape the secret-word stages use.
String checksum(String text) {
  var hash = 0x811c9dc5;
  for (final byte in utf8.encode(text)) {
    hash ^= byte;
    hash = (hash * 0x01000193) & 0xFFFFFFFF;
  }
  return hash.toRadixString(16).padLeft(8, '0');
}

/// One entry's canonical line: category and word, in bank order.
String canonicalLine(String category, String word) => '$category|$word\n';

void main(List<String> args) {
  final toolDir = File.fromUri(Platform.script).parent;
  final appDir = toolDir.parent;
  final source = args.isNotEmpty
      ? File(args[0])
      : File('${appDir.parent.path}/src/data/wordHunterWords.ts');
  final output = args.length > 1
      ? File(args[1])
      : File('${appDir.path}/lib/arcade/word_hunter_words.dart');

  final text = source.readAsStringSync();

  // Category order comes from WORD_HUNTER_CATEGORIES, not from the bank
  // literal, so the flattened Dart list matches WORD_HUNTER_WORDS exactly.
  final categoriesBlock = RegExp(
    r'WORD_HUNTER_CATEGORIES[^=]*=\s*\[(.*?)\];',
    dotAll: true,
  ).firstMatch(text);
  if (categoriesBlock == null) {
    stderr.writeln('WORD_HUNTER_CATEGORIES not found in ${source.path}');
    exitCode = 1;
    return;
  }
  final categories = RegExp(r"'([^']+)'")
      .allMatches(categoriesBlock.group(1)!)
      .map((match) => match.group(1)!)
      .toList();
  if (categories.isEmpty) {
    stderr.writeln('No categories parsed from ${source.path}');
    exitCode = 1;
    return;
  }

  final bankBlock = RegExp(
    r'const bank[^=]*=\s*\{(.*?)\n\};',
    dotAll: true,
  ).firstMatch(text);
  if (bankBlock == null) {
    stderr.writeln('Word bank literal not found in ${source.path}');
    exitCode = 1;
    return;
  }
  final bankText = bankBlock.group(1)!;

  final wordsByCategory = <String, List<String>>{};
  for (final category in categories) {
    final block = RegExp(
      '${RegExp.escape(category)}\\s*:\\s*\\[(.*?)\\]',
      dotAll: true,
    ).firstMatch(bankText);
    if (block == null) {
      stderr.writeln('Category $category not found in the bank literal');
      exitCode = 1;
      return;
    }
    wordsByCategory[category] = RegExp(r"'([^']+)'")
        .allMatches(block.group(1)!)
        .map((match) => match.group(1)!)
        .toList();
  }

  final entries = <(String, String)>[
    for (final category in categories)
      for (final word in wordsByCategory[category]!) (category, word),
  ];
  final seen = <String>{};
  for (final (_, word) in entries) {
    if (!seen.add(word)) {
      stderr.writeln('Duplicate word in the bank: $word');
      exitCode = 1;
      return;
    }
  }

  final sum = checksum(
    entries.map((entry) => canonicalLine(entry.$1, entry.$2)).join(),
  );

  final buffer = StringBuffer()
    ..writeln('// GENERATED from src/data/wordHunterWords.ts — do not edit.')
    ..writeln('//')
    ..writeln('// Regenerate with: dart tool/gen_word_hunter.dart')
    ..writeln('// The web bank is the source; test/word_hunter_words_test.dart')
    ..writeln('// parses it again and compares [wordHunterBankChecksum], so a')
    ..writeln(
        '// word changed on one side only fails the test, not the player.')
    ..writeln()
    ..writeln('/// One huntable word and the category shown as its hint.')
    ..writeln('class WordHunterEntry {')
    ..writeln('  const WordHunterEntry(this.word, this.category);')
    ..writeln()
    ..writeln('  final String word;')
    ..writeln('  final String category;')
    ..writeln('}')
    ..writeln()
    ..writeln('/// The five hint categories, in the web bank\'s order.')
    ..writeln('const List<String> wordHunterCategories = [');
  for (final category in categories) {
    buffer.writeln("  '$category',");
  }
  buffer
    ..writeln('];')
    ..writeln()
    ..writeln(
        '/// Every word the hunt can deal, flattened category by category')
    ..writeln('/// exactly as WORD_HUNTER_WORDS flattens the web bank.')
    ..writeln('const List<WordHunterEntry> wordHunterWords = [');
  for (final category in categories) {
    buffer.writeln('  // $category (${wordsByCategory[category]!.length})');
    for (final word in wordsByCategory[category]!) {
      buffer.writeln("  WordHunterEntry('$word', '$category'),");
    }
  }
  buffer
    ..writeln('];')
    ..writeln()
    ..writeln(
        '/// FNV-1a over one `category|word` line per entry, in bank order.')
    ..writeln("const String wordHunterBankChecksum = '$sum';");

  output.writeAsStringSync(buffer.toString());
  stdout.writeln(
    'Wrote ${entries.length} words '
    '(${categories.map((c) => '$c ${wordsByCategory[c]!.length}').join(', ')}) '
    'checksum $sum to ${output.path}',
  );
}
