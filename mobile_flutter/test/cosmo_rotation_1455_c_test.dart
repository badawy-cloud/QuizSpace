import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:quizspace_mobile/services/cosmo_attachments.dart';
import 'package:quizspace_mobile/services/cosmo_pdf.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('CosmoAttachments safeName / study door', () {
    test('a name of only dots, spaces or invisibles is not blank', () {
      expect(CosmoAttachments.safeName('...'), 'file');
      expect(CosmoAttachments.safeName('   '), 'file');
      expect(CosmoAttachments.safeName('\u200B\u200E'), 'file');
      expect(CosmoAttachments.safeName('.hidden.pdf'), 'hidden.pdf');
    });

    test('invisible direction marks cannot hide or reorder the type', () {
      expect(CosmoAttachments.safeName('lecture.pdf\u200B'), 'lecture.pdf');
      expect(
          CosmoAttachments.safeName('lec\u061Cture\u200E.pdf'), 'lec ture.pdf');
      expect(CosmoAttachments.safeName('a\u00ADb.txt'), 'a b.txt');
    });

    test('a very long extension does not break the length cap', () {
      final name = CosmoAttachments.safeName('file.${'x' * 300}');
      expect(name.length, lessThanOrEqualTo(100));
      expect(CosmoAttachments.safeName(name), name);
    });

    test('study door judges the sanitised name like the picker', () {
      expect(CosmoAttachments.studyFileError('folder/lecture.pdf\u200B', 10),
          isNull);
      expect(CosmoAttachments.studyFileError('lecture.exe', 10), isNotNull);
    });
  });

  group('CosmoAttachments payload validation', () {
    CosmoAttachment attachment(String data, int size) => CosmoAttachment(
          name: 'a.txt',
          mimeType: 'text/plain',
          sizeBytes: size,
          data: data,
        );

    test('non-canonical base64 padding bits are refused', () {
      // «QQ==» is the canonical encoding of one byte; «QR==» carries
      // non-zero unused bits no encoder produces.
      CosmoAttachments.validateForMessage([attachment('QQ==', 1)]);
      expect(() => CosmoAttachments.validateForMessage([attachment('QR==', 1)]),
          throwsA(isA<CosmoAttachmentException>()));
      CosmoAttachments.validateForMessage([attachment('QUI=', 2)]);
      expect(() => CosmoAttachments.validateForMessage([attachment('QUJ=', 2)]),
          throwsA(isA<CosmoAttachmentException>()));
    });

    test('byte values outside 0..255 get the Arabic refusal', () {
      expect(() => CosmoAttachments.fromBytes('a.txt', [65, 300]),
          throwsA(isA<CosmoAttachmentException>()));
      expect(() => CosmoAttachments.fromBytes('a.txt', [65, -1]),
          throwsA(isA<CosmoAttachmentException>()));
      expect(CosmoAttachments.fromBytes('a.txt', [65]).data, 'QQ==');
    });

    test('size label is honest at the unit boundaries', () {
      String label(int bytes) => CosmoAttachment(
            name: 'a.txt',
            mimeType: 'text/plain',
            sizeBytes: bytes,
            data: '',
          ).sizeLabel;
      expect(label(0), '0 ك.ب');
      expect(label(12), '12 بايت');
      expect(label(1024), '1 ك.ب');
      expect(label(1024 * 1024 - 1), '1.0 م.ب');
      expect(label((9.96 * 1024 * 1024).round()), '10 م.ب');
    });

    test('isImage does not depend on mime casing', () {
      const image = CosmoAttachment(
        name: 'a.png',
        mimeType: 'IMAGE/PNG',
        sizeBytes: 1,
        data: 'QQ==',
      );
      expect(image.isImage, isTrue);
    });
  });

  group('parseCosmoPdfBlocks malformed markdown', () {
    test('lone CR, BOM and Unicode line separators are line breaks', () {
      final blocks =
          parseCosmoPdfBlocks('\uFEFF# العنوان\rفقرة أولى\u2028فقرة ثانية');
      expect(blocks.first.kind, CosmoPdfBlockKind.heading);
      expect(blocks.first.text, 'العنوان');
      expect(blocks.length, greaterThan(1));
    });

    test('a heading of only markup paints no blank section', () {
      final blocks = parseCosmoPdfBlocks('## ** **\n\nنص');
      expect(blocks.where((b) => b.kind == CosmoPdfBlockKind.heading),
          isEmpty);
    });

    test('plus bullets, indented continuations, Eastern Arabic digits', () {
      final blocks = parseCosmoPdfBlocks(
          '+ نقطة أولى\n  تكملتها هنا\n+ نقطة ثانية\n\n۱. خطوة أولى');
      expect(blocks[0].kind, CosmoPdfBlockKind.bullet);
      expect(blocks[0].text, 'نقطة أولى تكملتها هنا');
      expect(blocks[1].text, 'نقطة ثانية');
      expect(blocks[2].kind, CosmoPdfBlockKind.numbered);
      expect(blocks[2].number, 1);
    });

    test('table: dash data row, fold/pad to header, bullet not swallowed',
        () {
      final blocks = parseCosmoPdfBlocks('''
| أ | ب |
| --- | --- |
| - | - |
| 1 | 2 | 3 |
| 4 |
- نقطة | مهمة
''');
      final table = blocks.firstWhere((b) => b.kind == CosmoPdfBlockKind.table);
      expect(table.rows, [
        ['أ', 'ب'],
        ['-', '-'],
        ['1', '2 | 3'],
        ['4', ''],
      ]);
      expect(blocks.last.kind, CosmoPdfBlockKind.bullet);
      expect(blocks.last.text, 'نقطة | مهمة');
    });

    test('escaped backslash before a pipe still splits the cell', () {
      final split = parseCosmoPdfBlocks(r'| a\\| b |');
      expect(split.single.rows.single, [r'a\', 'b']);
      final literal = parseCosmoPdfBlocks(r'| a\|b | c |');
      expect(literal.single.rows.single, ['a|b', 'c']);
    });

    test('callout label may end at a spaced dash, formula sign survives', () {
      final definition = parseCosmoPdfBlocks('> تعريف - نص التعريف');
      expect(definition.single.calloutKind, CosmoPdfCalloutKind.definition);
      expect(definition.single.text, 'نص التعريف');
      final formula = parseCosmoPdfBlocks('> معادلة: -5 + x');
      expect(formula.single.calloutKind, CosmoPdfCalloutKind.formula);
      expect(formula.single.text, '-5 + x');
    });

    test('a shorter fence inside a longer fence is content', () {
      final blocks =
          parseCosmoPdfBlocks('````\n```dart\ncode\n````\n\nبعد الكود');
      expect(blocks.first.verbatim, isTrue);
      expect(blocks.first.text, contains('```dart'));
      expect(blocks.first.text, contains('code'));
      expect(blocks.last.text, 'بعد الكود');
    });

    test('verbatim keeps first-line indentation', () {
      final blocks = parseCosmoPdfBlocks('```\n    indented\nnext\n```');
      expect(blocks.single.text, '    indented\nnext');
    });

    test('one huge paragraph/callout is chunked for the painter', () {
      final paragraph = parseCosmoPdfBlocks('كلمة ' * 4000);
      expect(paragraph.length, greaterThan(1));
      expect(paragraph.every((b) => b.text.length <= 12000), isTrue);

      final callout = parseCosmoPdfBlocks('> تعريف: ${'شرح ' * 4000}');
      expect(callout.length, greaterThan(1));
      expect(callout.first.calloutTitle, 'تعريف');
      expect(callout[1].calloutTitle, isEmpty);
    });
  });

  group('cosmoPdfTitle / cosmoPdfFileName / inline stripping', () {
    test('title skips fenced and empty headings', () {
      expect(
        cosmoPdfTitle('```\n# ليس عنوانًا\n```\n\n## ** **\n\n# العنوان الحقيقي'),
        'العنوان الحقيقي',
      );
    });

    test('nested emphasis strips, code-span markup stays literal', () {
      expect(cosmoPdfTitle('# **a *b* c** و `**x**` و _y_ و ~~z~~'),
          'a b c و **x** و y و z');
      expect(cosmoPdfTitle('# `[x](y)`'), '[x](y)');
    });

    test('link with nested parentheses and named entities', () {
      expect(
        cosmoPdfTitle('# [x](https://e.com/a_(b)) &copy; &amp;lt;'),
        'x (https://e.com/a_(b)) © &lt;',
      );
    });

    test('snake_case keeps its underscores in a title', () {
      expect(cosmoPdfTitle('# المتغير my_var_name هنا'),
          'المتغير my_var_name هنا');
    });

    test('filename is not hidden and carries no direction marks', () {
      expect(cosmoPdfFileName('.hidden'), 'hidden.pdf');
      expect(cosmoPdfFileName('a\u200Eb'), 'a b.pdf');
      expect(cosmoPdfFileName('\u200B'), 'cosmo.pdf');
    });
  });

  group('buildCosmoPdf', () {
    int pageCount(List<int> bytes) {
      final text = latin1.decode(bytes, allowInvalid: true);
      return int.parse(RegExp(r'/Count (\d+)').firstMatch(text)!.group(1)!);
    }

    test('English prose, verbatim code and an English table build', () async {
      final bytes = await buildCosmoPdf(
        title: 'English notes',
        markdown: 'This paragraph is English and reads left to right.\n\n'
            '- first point\n- second point\n\n'
            '```\n    indented code\n```\n\n'
            '| Name | Value |\n| --- | --- |\n| alpha | 1 |\n',
      );
      expect(latin1.decode(bytes.take(5).toList()), '%PDF-');
      expect(pageCount(bytes), 2);
    });

    test('unmatched inline markers do not hang the export', () async {
      final bytes = await buildCosmoPdf(
        title: 'markers',
        markdown: '${'[' * 3000} ${'**' * 3000} ${'<a' * 3000}',
      );
      expect(pageCount(bytes), greaterThan(1));
    });

    test('the page cap is a cap: no 81st page', () async {
      final markdown = [
        for (var section = 1; section <= 120; section++)
          '# قسم $section\n\nنص القسم $section.',
      ].join('\n\n');
      final bytes = await buildCosmoPdf(title: 'طويل', markdown: markdown);
      expect(pageCount(bytes), lessThanOrEqualTo(80));
    }, timeout: const Timeout(Duration(minutes: 3)));
  });
}
