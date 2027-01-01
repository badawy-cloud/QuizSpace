import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:quizspace_mobile/services/cosmo_pdf.dart';

const _sample = '''
# الكيمياء الحيوية

## الماء وسوائل الجسم
الماء هو **المذيب** الأساسي في الجسم.

> تعريف: الأسمولية هي تركيز الجسيمات الذائبة في المحلول.
> وتقاس بوحدة mOsm/kg.

- الماء داخل الخلايا
- الماء خارج الخلايا

1. الخطوة الأولى
2. الخطوة الثانية

| السائل | النسبة |
| --- | --- |
| داخل الخلايا | 40% |
| خارج الخلايا | 20% |

> اسكيمة الحفظ: ستون في المية ماء، ثلثاها داخل الخلية.

## الأحماض والقواعد
### الرقم الهيدروجيني

> معادلة: pH = -log[H+]

> تنبيه امتحان: ركّز على معادلة هندرسون هاسلبالخ.
''';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('parseCosmoPdfBlocks', () {
    test('parses headings, lists, tables and callouts', () {
      final blocks = parseCosmoPdfBlocks(_sample);
      final kinds = blocks.map((block) => block.kind).toList();

      expect(kinds, contains(CosmoPdfBlockKind.heading));
      expect(kinds, contains(CosmoPdfBlockKind.paragraph));
      expect(kinds.where((kind) => kind == CosmoPdfBlockKind.bullet),
          hasLength(2));
      expect(kinds.where((kind) => kind == CosmoPdfBlockKind.numbered),
          hasLength(2));

      final headings =
          blocks.where((block) => block.kind == CosmoPdfBlockKind.heading);
      expect(headings.map((block) => block.level), [1, 2, 2, 3]);

      final table =
          blocks.singleWhere((block) => block.kind == CosmoPdfBlockKind.table);
      expect(table.rows, hasLength(3));
      expect(table.rows.first, ['السائل', 'النسبة']);
      expect(table.rows[1], ['داخل الخلايا', '40%']);

      final callouts =
          blocks.where((block) => block.kind == CosmoPdfBlockKind.callout);
      expect(
        callouts.map((block) => block.calloutKind),
        [
          CosmoPdfCalloutKind.definition,
          CosmoPdfCalloutKind.memorisation,
          CosmoPdfCalloutKind.formula,
          CosmoPdfCalloutKind.examTip,
        ],
      );
      // Continuation `>` lines join the callout body.
      expect(callouts.first.text, contains('mOsm/kg'));
    });

    test('title comes from the first heading, else the fallback', () {
      expect(cosmoPdfTitle(_sample), 'الكيمياء الحيوية');
      expect(cosmoPdfTitle('نص بلا عنوان'), 'رد كوزمو');
      expect(cosmoPdfFileName('الكيمياء الحيوية'), 'الكيمياء الحيوية.pdf');
      expect(cosmoPdfFileName('a/b'), 'a b.pdf');
      // A heading-length title still saves: capped, one extension.
      expect(cosmoPdfFileName('${'عنوان ' * 40}ملف.pdf').length,
          lessThanOrEqualTo(84));
      expect(cosmoPdfFileName('.pdf'), 'cosmo.pdf');
      expect(cosmoPdfFileName('ملخص...'), 'ملخص.pdf');
    });
  });

  group('buildCosmoPdf', () {
    test('produces a valid multi-page PDF', () async {
      final bytes = await buildCosmoPdf(
        title: 'الكيمياء الحيوية',
        markdown: _sample,
      );

      expect(bytes.length, greaterThan(10000));
      final head = ascii.decode(bytes.sublist(0, 8), allowInvalid: true);
      expect(head, startsWith('%PDF-1.4'));

      final text = latin1.decode(bytes);
      // Cover + contents (level-2 fallback: the title heading is the
      // cover's) + flowing content; level-2 headings share pages.
      final count = RegExp(r'/Type /Pages /Kids \[[^\]]*\] /Count (\d+)')
          .firstMatch(text);
      expect(count, isNotNull);
      expect(int.parse(count!.group(1)!), greaterThanOrEqualTo(4));
      expect(RegExp(r'/Type /Page[^s]').allMatches(text).length,
          int.parse(count.group(1)!));
      expect(text, contains('/Filter /FlateDecode'));
      expect(text, contains('/MediaBox [0 0 595.28 841.89]'));
      expect(text.trimRight(), endsWith('%%EOF'));

      // The xref table points at real object starts.
      final startxref =
          int.parse(RegExp(r'startxref\s+(\d+)').firstMatch(text)!.group(1)!);
      expect(text.substring(startxref, startxref + 4), 'xref');
      final firstOffset = int.parse(RegExp(r'xref\n0 \d+\n'
              r'0000000000 65535 f \n(\d{10}) 00000 n')
          .firstMatch(text)!
          .group(1)!);
      expect(text.substring(firstOffset, firstOffset + 7), '1 0 obj');
    });

    test('level-1 headings start pages, level-2 headings flow', () async {
      final bytes = await buildCosmoPdf(
        title: 'مرجع',
        markdown: '# القسم الأول\nنص قصير.\n\n## عنوان فرعي\nنص آخر.\n\n'
            '# القسم الثاني\nنص أخير.',
      );
      final text = latin1.decode(bytes);
      // Cover + contents + one page per level-1 section; the level-2
      // subhead flows on the first section's page.
      expect(text, contains('/Count 4'));
    });

    test('a short answer still gets a cover and one page', () async {
      final bytes = await buildCosmoPdf(
        title: 'رد كوزمو',
        markdown: 'إجابة قصيرة من سطر واحد.',
      );
      final text = latin1.decode(bytes);
      expect(text, contains('/Count 2'));
    });
  });
}
