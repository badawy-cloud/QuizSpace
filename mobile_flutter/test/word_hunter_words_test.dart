// The word bank against its web source, and the ladder it feeds.
//
// src/data/wordHunterWords.ts is the single source; lib/arcade/
// word_hunter_words.dart is generated from it by tool/gen_word_hunter.dart.
// This test parses the TypeScript itself, so a word edited on one side and
// not regenerated fails here instead of dealing different hunts. The
// counts are the web guard test's numbers, pinned exactly.

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:quizspace_mobile/arcade/word_hunter_engine.dart';
import 'package:quizspace_mobile/arcade/word_hunter_words.dart';

String _checksum(Iterable<(String, String)> entries) {
  var hash = 0x811c9dc5;
  final text = entries.map((e) => '${e.$1}|${e.$2}\n').join();
  for (final byte in utf8.encode(text)) {
    hash ^= byte;
    hash = (hash * 0x01000193) & 0xFFFFFFFF;
  }
  return hash.toRadixString(16).padLeft(8, '0');
}

/// The web bank, parsed the same way the generator parses it.
List<(String, String)> _webEntries() {
  final file = File('../src/data/wordHunterWords.ts');
  final text = file.readAsStringSync();
  final categories = RegExp(r"'([^']+)'")
      .allMatches(
        RegExp(r'WORD_HUNTER_CATEGORIES[^=]*=\s*\[(.*?)\];', dotAll: true)
            .firstMatch(text)!
            .group(1)!,
      )
      .map((m) => m.group(1)!)
      .toList();
  final bank = RegExp(r'const bank[^=]*=\s*\{(.*?)\n\};', dotAll: true)
      .firstMatch(text)!
      .group(1)!;
  return [
    for (final category in categories)
      for (final match in RegExp(r"'([^']+)'").allMatches(
        RegExp('${RegExp.escape(category)}\\s*:\\s*\\[(.*?)\\]', dotAll: true)
            .firstMatch(bank)!
            .group(1)!,
      ))
        (category, match.group(1)!),
  ];
}

void main() {
  group('bank', () {
    test('217 words in five categories, 40/38/42/51/46', () {
      expect(wordHunterWords.length, 217);
      expect(
          wordHunterCategories, ['حيوانات', 'فواكه', 'مهن', 'أماكن', 'أدوات']);
      final counts = {
        for (final category in wordHunterCategories)
          category: wordHunterWords.where((e) => e.category == category).length,
      };
      expect(counts, {
        'حيوانات': 40,
        'فواكه': 38,
        'مهن': 42,
        'أماكن': 51,
        'أدوات': 46,
      });
    });

    test('length histogram is 47/100/56/12/2 for 3-7 letters', () {
      final histogram = <int, int>{};
      for (final entry in wordHunterWords) {
        final length = entry.word.runes.length;
        histogram[length] = (histogram[length] ?? 0) + 1;
      }
      expect(histogram, {3: 47, 4: 100, 5: 56, 6: 12, 7: 2});
    });

    test('no duplicates anywhere and no tashkeel', () {
      final words = wordHunterWords.map((e) => e.word).toList();
      expect(words.toSet().length, words.length);
      final tashkeel = RegExp('[\\u064B-\\u065F\\u0670]');
      for (final entry in wordHunterWords) {
        expect(tashkeel.hasMatch(entry.word), isFalse, reason: entry.word);
        expect(tashkeel.hasMatch(entry.category), isFalse);
      }
    });

    test('checksum matches the Dart bank and the web source', () {
      final dartEntries = [
        for (final e in wordHunterWords) (e.category, e.word),
      ];
      expect(_checksum(dartEntries), wordHunterBankChecksum);
      final webEntries = _webEntries();
      expect(webEntries, dartEntries,
          reason: 'regenerate with dart tool/gen_word_hunter.dart');
      expect(_checksum(webEntries), wordHunterBankChecksum);
    });
  });

  group('ladder', () {
    test('level climbs every five solved words', () {
      expect([0, 4, 5, 9, 10, 25, 100].map(wordHunterLevel),
          [1, 1, 2, 2, 3, 6, 21]);
      expect(wordHunterLevel(-3), 1);
    });

    test('length ranges L1-L8', () {
      expect(
        [for (var level = 1; level <= 8; level++) wordHunterLengthRange(level)],
        [
          (min: 3, max: 4),
          (min: 4, max: 5),
          (min: 5, max: 5),
          (min: 5, max: 6),
          (min: 6, max: 6),
          (min: 6, max: 7),
          (min: 6, max: 7),
          (min: 6, max: 7),
        ],
      );
    });

    test('seconds narrow to the 15 floor', () {
      expect(
          [for (var level = 1; level <= 10; level++) wordHunterSeconds(level)],
          [30, 28, 26, 24, 22, 20, 18, 16, 15, 15]);
    });

    test('every level pool holds at least ten words', () {
      for (var level = 1; level <= 8; level++) {
        final range = wordHunterLengthRange(level);
        final pool = wordHunterWords.where((e) {
          final length = e.word.runes.length;
          return length >= range.min && length <= range.max;
        }).length;
        expect(pool, greaterThanOrEqualTo(10), reason: 'level $level');
      }
      // The thin top pools, pinned so a bank edit notices them.
      int poolFor(int level) {
        final range = wordHunterLengthRange(level);
        return wordHunterWords
            .where((e) =>
                e.word.runes.length >= range.min &&
                e.word.runes.length <= range.max)
            .length;
      }

      expect(poolFor(5), 12);
      expect(poolFor(6), 14);
    });
  });
}
