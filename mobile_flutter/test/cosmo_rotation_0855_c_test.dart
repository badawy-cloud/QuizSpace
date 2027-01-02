import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:quizspace_mobile/services/cosmo_attachments.dart';
import 'package:quizspace_mobile/services/cosmo_pdf.dart';

bool _hasLoneSurrogate(String text) {
  for (var i = 0; i < text.length; i++) {
    final unit = text.codeUnitAt(i);
    if (unit >= 0xD800 && unit <= 0xDBFF) {
      if (i + 1 >= text.length) return true;
      final next = text.codeUnitAt(i + 1);
      if (next < 0xDC00 || next > 0xDFFF) return true;
      i++;
    } else if (unit >= 0xDC00 && unit <= 0xDFFF) {
      return true;
    }
  }
  return false;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('attachment names', () {
    test('extension comes from the basename, spaces do not change type', () {
      expect(CosmoAttachments.extensionOf('my.files/lecture'), '');
      expect(CosmoAttachments.extensionOf('  lecture.PDF '), 'pdf');
      expect(CosmoAttachments.isSupported('lecture.pdf '), isTrue);
    });

    test('safeName strips bidi spoofs and illegal filename characters', () {
      expect(
        CosmoAttachments.safeName('invoice\u202Efdp.pdf'),
        'invoice fdp.pdf',
      );
      expect(CosmoAttachments.safeName('a:b*c?.pdf'), 'a b c.pdf');
      expect(CosmoAttachments.safeName('../../etc/ملف.pdf'), 'ملف.pdf');
      expect(CosmoAttachments.safeName('ملف... .pdf'), 'ملف.pdf');
    });

    test('safeName truncation never splits an emoji', () {
      final name = CosmoAttachments.safeName('a${'😀' * 60}.pdf');
      expect(name, endsWith('.pdf'));
      expect(_hasLoneSurrogate(name), isFalse);
    });

    test('fromBytes sanitises before judging the type', () {
      final attachment =
          CosmoAttachments.fromBytes('Downloads/ lecture.PDF ', [1, 2, 3]);
      expect(attachment.name, 'lecture.pdf');
      expect(attachment.mimeType, 'application/pdf');
    });

    test('size label for an empty claim is zero, not negative', () {
      const attachment = CosmoAttachment(
        name: 'a.pdf',
        mimeType: 'application/pdf',
        sizeBytes: 0,
        data: '',
      );
      expect(attachment.sizeLabel, '0 ك.ب');
    });
  });

  group('validateForMessage', () {
    CosmoAttachment variant({
      String name = 'a.pdf',
      String mimeType = 'application/pdf',
      int sizeBytes = 3,
      String data = 'AQID',
    }) =>
        CosmoAttachment(
          name: name,
          mimeType: mimeType,
          sizeBytes: sizeBytes,
          data: data,
        );

    test('a real picked payload passes', () {
      final attachment = CosmoAttachments.fromBytes('a.pdf', [1, 2, 3, 4, 5]);
      expect(
        () => CosmoAttachments.validateForMessage([attachment]),
        returnsNormally,
      );
      expect(() => CosmoAttachments.validateForMessage([variant()]),
          returnsNormally);
    });

    test('payload that is not exactly its claimed size is refused', () {
      // Truncated, over-long, wrong padding, data-URL prefix, and a
      // size claim the payload cannot back.
      for (final bad in [
        variant(data: 'AQI'),
        variant(data: 'AQIDBA=='),
        variant(sizeBytes: 4, data: 'AQIDBA'),
        variant(data: 'data:application/pdf;base64,AQID'),
        variant(sizeBytes: 6 * 1024 * 1024, data: 'AAAA'),
        variant(data: 'AQ!D'),
      ]) {
        expect(
          () => CosmoAttachments.validateForMessage([bad]),
          throwsA(isA<CosmoAttachmentException>()),
          reason: bad.data,
        );
      }
    });

    test('mime disagreeing with the extension is refused', () {
      expect(
        () => CosmoAttachments.validateForMessage(
            [variant(mimeType: 'image/png')]),
        throwsA(isA<CosmoAttachmentException>()),
      );
    });

    test('an unsanitised name never reaches the worker', () {
      for (final name in ['dir/a.pdf', 'a\u202Efdp.pdf', 'a:b.pdf']) {
        expect(
          () => CosmoAttachments.validateForMessage([variant(name: name)]),
          throwsA(isA<CosmoAttachmentException>()),
          reason: name,
        );
      }
    });
  });

  group('parseCosmoPdfBlocks callouts', () {
    test('a word starting with a label is not a callout label', () {
      final blocks = parseCosmoPdfBlocks('> تعريفات مهمة للامتحان');
      expect(blocks, hasLength(1));
      expect(blocks.single.calloutKind, CosmoPdfCalloutKind.note);
      expect(blocks.single.text, 'تعريفات مهمة للامتحان');
    });

    test('bolded label and nested quote markers still parse', () {
      final blocks = parseCosmoPdfBlocks('> **تعريف:** الأسمولية تركيز.\n'
          '\n'
          '>> ملاحظة متداخلة.');
      expect(blocks[0].calloutKind, CosmoPdfCalloutKind.definition);
      expect(blocks[0].text, 'الأسمولية تركيز.');
      expect(blocks[1].text, 'ملاحظة متداخلة.');
    });

    test('an empty quote makes no box', () {
      expect(parseCosmoPdfBlocks('>\n\nنص.'), hasLength(1));
    });
  });

  group('parseCosmoPdfBlocks code fences', () {
    test('fenced lines are verbatim, not headings or tables', () {
      final blocks = parseCosmoPdfBlocks('```dart\n'
          '# not a heading\n'
          'final x = a | b;\n'
          '```\n'
          'بعد الكود.');
      expect(blocks, hasLength(2));
      expect(blocks.first.verbatim, isTrue);
      expect(blocks.first.text, '# not a heading\nfinal x = a | b;');
      expect(blocks.last.text, 'بعد الكود.');
    });

    test('an unclosed fence runs to the end as code', () {
      final blocks = parseCosmoPdfBlocks('```\n# تعليق\nسطر أخير');
      expect(blocks, hasLength(1));
      expect(blocks.single.verbatim, isTrue);
    });
  });

  group('parseCosmoPdfBlocks tables', () {
    test('a table without outer pipes parses', () {
      final blocks = parseCosmoPdfBlocks('الاسم | النسبة\n'
          '--- | ---\n'
          'ماء | 60%');
      expect(blocks.single.kind, CosmoPdfBlockKind.table);
      expect(blocks.single.rows, [
        ['الاسم', 'النسبة'],
        ['ماء', '60%'],
      ]);
    });

    test('prose with a pipe over a rule is not a table', () {
      final blocks = parseCosmoPdfBlocks('أ | ب\n---\nنص.');
      expect(
        blocks.where((block) => block.kind == CosmoPdfBlockKind.table),
        isEmpty,
      );
    });

    test('escaped pipes stay in their cell', () {
      final blocks = parseCosmoPdfBlocks(r'| المجموعة | الوصف |'
          '\n| --- | --- |\n'
          r'| {x \| x > 0} | موجبة |');
      expect(blocks.single.rows[1], ['{x | x > 0}', 'موجبة']);
    });

    test('columns past the sixth fold into it instead of dropping', () {
      final blocks = parseCosmoPdfBlocks('| أ | ب | ج | د | هـ | و | ز | ح |\n'
          '| --- | --- | --- | --- | --- | --- | --- | --- |\n'
          '| 1 | 2 | 3 | 4 | 5 | 6 | 7 | 8 |');
      expect(blocks.single.rows.first, hasLength(6));
      expect(blocks.single.rows.first.last, 'و | ز | ح');
      expect(blocks.single.rows[1].last, '6 | 7 | 8');
    });
  });

  group('parseCosmoPdfBlocks headings and lists', () {
    test('closing hashes and link markup leave the title clean', () {
      expect(
        cosmoPdfTitle('# [الكيمياء الحيوية](https://example.com) ##'),
        'الكيمياء الحيوية (https://example.com)',
      );
    });

    test('Arabic-Indic digits number a list', () {
      final blocks = parseCosmoPdfBlocks('١. الأولى\n٢. الثانية');
      expect(blocks.map((block) => block.number), [1, 2]);
      expect(
        blocks.every((block) => block.kind == CosmoPdfBlockKind.numbered),
        isTrue,
      );
    });
  });

  group('cosmoPdfFileName', () {
    test('bidi controls are stripped', () {
      expect(cosmoPdfFileName('ملخص\u202Efdp'), 'ملخص fdp.pdf');
    });

    test('truncation never splits an emoji or leaves a trailing dot', () {
      final name = cosmoPdfFileName('a${'😀' * 60}');
      expect(name, endsWith('.pdf'));
      expect(_hasLoneSurrogate(name), isFalse);
      expect(cosmoPdfFileName('${'أ' * 79}.باقي'), '${'أ' * 79}.pdf');
    });
  });

  group('buildCosmoPdf', () {
    test('long title, skewed table and links still produce a PDF', () async {
      final bytes = await buildCosmoPdf(
        title: 'عنوان طويل جدًا ${'للمذاكرة والمراجعة ' * 8}\nسطر تاني',
        markdown: 'راجع [المصدر](https://example.com/a) و**النقطة**.\n\n'
            '| أ | عمود طويل جدًا في الشرح والتفصيل | عمود آخر طويل أيضًا | '
            'ثالث طويل | رابع طويل | خامس طويل |\n'
            '| --- | --- | --- | --- | --- | --- |\n'
            '| 1 | شرح | شرح | شرح | شرح | شرح |',
      );
      final text = latin1.decode(bytes);
      expect(text, startsWith('%PDF-1.4'));
      expect(text, contains('/Count 2'));
      expect(text.trimRight(), endsWith('%%EOF'));
    });

    test('empty markdown still produces cover plus one page', () async {
      final bytes = await buildCosmoPdf(title: '', markdown: '   ');
      expect(latin1.decode(bytes), contains('/Count 2'));
    });
  });
}
