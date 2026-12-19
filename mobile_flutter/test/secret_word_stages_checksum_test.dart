// The app's stage data against the web's, by checksum.
//
// src/lib/secretWordStages.ts is the single source of the ladder. The Dart file
// beside this test is generated from it, and the two can drift the moment
// someone re-lays a board on the web and nobody regenerates the app: the same
// stage number would then show two different puzzles. This test reads the web
// file itself, puts it into the same canonical form the generator uses, and
// compares checksums. A difference prints both sides' first differing stage.
//
// It also recomputes the checksum from the Dart data, so hand-editing the
// generated file fails here too rather than shipping.

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:quizspace_mobile/arcade/secret_word_stages.dart';

/// FNV-1a over the UTF-8 bytes of [text], as eight hex digits. The generator
/// computes the same number, so the two can be compared as strings.
String _checksum(String text) {
  var hash = 0x811c9dc5;
  for (final byte in utf8.encode(text)) {
    hash ^= byte;
    hash = (hash * 0x01000193) & 0xFFFFFFFF;
  }
  return hash.toRadixString(16).padLeft(8, '0');
}

/// One stage's canonical line: everything that decides what a player sees and
/// what a clear means, in a fixed order.
String _canonical({
  required Object id,
  required String title,
  required String type,
  required String difficulty,
  required Object size,
  required String clue,
  required String password,
  required String accent,
  required List<String> words,
  required List<String> gridRows,
  required List<String> placed,
  required List<String> passwordCells,
}) {
  return [
    id,
    title,
    type,
    difficulty,
    size,
    clue,
    password,
    accent,
    words.join(','),
    gridRows.join(','),
    placed.join(','),
    passwordCells.join('-'),
  ].join('|');
}

String _canonicalFromDart(SecretWordStage stage) => _canonical(
      id: stage.id,
      title: stage.title,
      type: stage.type,
      difficulty: stage.difficulty,
      size: stage.size,
      clue: stage.clue,
      password: stage.password,
      accent: stage.accent,
      words: stage.words,
      gridRows: [for (final row in stage.grid) row.join('')],
      placed: [
        for (final word in stage.placed)
          '${word.word}:'
              '${word.cells.map((cell) => '${cell.$1}.${cell.$2}').join('-')}',
      ],
      passwordCells: [
        for (final cell in stage.passwordCells) '${cell.$1}.${cell.$2}',
      ],
    );

String? _field(String block, String name) =>
    RegExp("$name: '([^']*)'").firstMatch(block)?.group(1);

List<String> _pairs(String text) => [
      for (final match in RegExp(r'\[(\d+), (\d+)\]').allMatches(text))
        '${match.group(1)}.${match.group(2)}',
    ];

/// The canonical lines of the web file, read out of the source itself.
List<String> _canonicalFromSource(String source) {
  final start = source.indexOf('export const SECRET_WORD_STAGES');
  expect(start, greaterThanOrEqualTo(0),
      reason: 'the web file no longer declares SECRET_WORD_STAGES');
  final open = source.indexOf('[', start);
  final close = source.lastIndexOf('];');
  expect(close, greaterThan(open), reason: 'the stage array is not closed');
  final body = source.substring(open, close);

  final blocks =
      body.split(RegExp(r'\n  \{\n    id: ')).skip(1).toList(growable: false);
  final lines = <String>[];
  for (final block in blocks) {
    final id = RegExp(r'^(\d+),').firstMatch(block)?.group(1);
    final size = RegExp(r'size: (\d+)').firstMatch(block)?.group(1);
    final wordsText =
        RegExp(r'words: \[(.*?)\]').firstMatch(block)?.group(1) ?? '';
    final gridBlock =
        RegExp(r'grid: \[\n([\s\S]*?)\n    \],').firstMatch(block)?.group(1) ??
            '';
    final placedBlock =
        RegExp(r'placed: \[\n([\s\S]*?)\n    \],').firstMatch(block)?.group(1) ??
            '';
    final passwordText = RegExp(r'passwordCells: \[(.*?)\],\n')
            .firstMatch(block)
            ?.group(1) ??
        '';

    final gridRows = <String>[];
    for (final row in gridBlock.split('\n')) {
      final letters = [
        for (final match in RegExp(r"'([^']*)'").allMatches(row))
          match.group(1) ?? '',
      ];
      if (letters.isNotEmpty) gridRows.add(letters.join(''));
    }

    final placed = <String>[];
    for (final row in placedBlock.split('\n')) {
      final entry = RegExp(r"word: '([^']*)', cells: \[(.*?)\] \}")
          .firstMatch(row);
      if (entry == null) continue;
      placed.add('${entry.group(1)}:${_pairs(entry.group(2) ?? '').join('-')}');
    }

    lines.add(_canonical(
      id: id ?? '',
      title: _field(block, 'title') ?? '',
      type: _field(block, 'type') ?? '',
      difficulty: _field(block, 'difficulty') ?? '',
      size: size ?? '',
      clue: _field(block, 'clue') ?? '',
      password: _field(block, 'password') ?? '',
      accent: _field(block, 'accent') ?? '',
      words: wordsText.isEmpty
          ? const []
          : [
              for (final word in wordsText.split("', '"))
                word.replaceAll("'", '').trim(),
            ],
      gridRows: gridRows,
      placed: placed,
      passwordCells: _pairs(passwordText),
    ));
  }
  return lines;
}

void main() {
  test('the app carries the web\'s ladder, to the letter', () {
    final file = File('../src/lib/secretWordStages.ts');
    expect(file.existsSync(), isTrue,
        reason: 'the web stage file is not beside the app: '
            'this test must run from mobile_flutter');

    final fromSource = _canonicalFromSource(file.readAsStringSync());
    final fromApp = [for (final stage in secretWordStages) _canonicalFromDart(stage)];

    expect(fromSource.length, 30, reason: 'the web file no longer has 30 stages');
    expect(fromApp.length, fromSource.length,
        reason: 'the app has ${fromApp.length} stages, the web has '
            '${fromSource.length}');

    final sourceChecksum = _checksum(fromSource.join('\n'));
    final appChecksum = _checksum(fromApp.join('\n'));

    // The number the generator wrote, which is what the app was built from.
    expect(appChecksum, secretWordStagesChecksum,
        reason: 'the generated Dart no longer matches its own checksum: it was '
            'edited by hand instead of regenerated');

    if (sourceChecksum != appChecksum) {
      final mismatch = <String>[];
      for (var i = 0; i < fromSource.length; i++) {
        if (fromSource[i] != fromApp[i]) {
          mismatch.add('stage ${i + 1}\n  web: ${fromSource[i]}\n'
              '  app: ${fromApp[i]}');
        }
      }
      fail('the app and the web disagree on the ladder.\n'
          'web checksum $sourceChecksum, app checksum $appChecksum\n'
          '${mismatch.join('\n')}');
    }

    expect(sourceChecksum, appChecksum);
  });

  test('the ladder is thirty stages numbered one to thirty, in order', () {
    expect(secretWordStages.length, 30);
    for (var i = 0; i < secretWordStages.length; i++) {
      expect(secretWordStages[i].id, i + 1,
          reason: 'stage at position $i is numbered ${secretWordStages[i].id}');
    }
  });
}
