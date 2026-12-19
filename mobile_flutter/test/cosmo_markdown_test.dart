// Cosmo's asterisks, on the phone.
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quizspace_mobile/design/qs_markdown.dart';
import 'package:quizspace_mobile/design/qs_tokens.dart';
import 'package:quizspace_mobile/screens/cosmo_screen.dart';
import 'package:quizspace_mobile/services/cosmo_attachments.dart';
import 'package:quizspace_mobile/services/mobile_ai_service.dart';

void main() {
  group('the four shapes that leak on the web', () {
    test('bold across a line break stays one bold run', () {
      expect(parseCosmoMarkdown('**سطر أول\nسطر تاني**'), [
        const CosmoSpan('سطر أول\nسطر تاني', bold: true),
      ]);
    });

    test('an unclosed bold is plain text, not asterisks', () {
      expect(parseCosmoMarkdown('**غير مقفول هنا'), [
        const CosmoSpan('غير مقفول هنا'),
      ]);
    });

    test('an asterisk pair inside the bold is italic inside it', () {
      expect(parseCosmoMarkdown('**نص *داخلي* نص**'), [
        const CosmoSpan('نص ', bold: true),
        const CosmoSpan('داخلي', bold: true, italic: true),
        const CosmoSpan(' نص', bold: true),
      ]);
    });

    test('three asterisks are bold italic, not a literal star', () {
      expect(parseCosmoMarkdown('***مهم***'),
          [const CosmoSpan('مهم', bold: true, italic: true)]);
    });
  });

  test('plain text, mixed Arabic and English, and an empty string', () {
    expect(parseCosmoMarkdown(''), isEmpty);
    expect(parseCosmoMarkdown('مفيش نجوم هنا'), [const CosmoSpan('مفيش نجوم هنا')]);
    expect(parseCosmoMarkdown('الإجابة **صحيحة** يا Youssef'), [
      const CosmoSpan('الإجابة '),
      const CosmoSpan('صحيحة', bold: true),
      const CosmoSpan(' يا Youssef'),
    ]);
  });

  testWidgets('Arabic bold inside an RTL line lays out right to left',
      (tester) async {
    final spans = parseCosmoMarkdown('الإجابة **مش** كده');
    await tester.pumpWidget(MaterialApp(
      theme: QsTheme.light(),
      home: Directionality(
        textDirection: TextDirection.rtl,
        child: Scaffold(
          body: Text.rich(
            TextSpan(
              children: [
                for (final span in spans)
                  TextSpan(
                    text: span.text,
                    style: span.bold
                        ? const TextStyle(fontWeight: FontWeight.w700)
                        : null,
                  ),
              ],
            ),
          ),
        ),
      ),
    ));
    final paragraph = tester.renderObject<RenderParagraph>(find.byType(RichText));
    expect(paragraph.textDirection, TextDirection.rtl);
    // The bold run kept its weight through the paragraph.
    final bold = paragraph.text.visitChildren((span) {
      if (span is TextSpan && span.style?.fontWeight == FontWeight.w700) {
        return false;
      }
      return true;
    });
    expect(bold, isFalse, reason: 'the bold run was flattened away');
    expect(tester.takeException(), isNull);
  });

  test('the request carries the image under both keys the route reads', () {
    final attachment = CosmoAttachment(
      name: 'صورة.jpg',
      mimeType: 'image/jpeg',
      sizeBytes: 4,
      data: 'AAAA',
    );
    final body = cosmoRequestBody(
      prompt: 'إيه ده؟',
      history: const [
        {'role': 'user', 'text': 'أهلاً'},
      ],
      attachments: [attachment],
    );

    expect(body['prompt'], 'إيه ده؟');
    expect(body['currentPage'], 'mobile-cosmo');
    expect(body['attachments'], [
      {'name': 'صورة.jpg', 'mimeType': 'image/jpeg', 'data': 'AAAA'},
    ]);
    // The singular key is the one the route's primary content builder reads.
    expect(body['attachment'],
        {'name': 'صورة.jpg', 'mimeType': 'image/jpeg', 'data': 'AAAA'});
  });

  test('a text-only message sends no file keys at all', () {
    final body = cosmoRequestBody(prompt: 'مرحبا', history: const []);
    expect(body.containsKey('attachments'), isFalse);
    expect(body.containsKey('attachment'), isFalse);
  });

  group('emphasis the way Cosmo actually writes it', () {
    test('bold glued to punctuation and to the next word', () {
      expect(parseCosmoMarkdown('**الخلاصة:** كلام (**تنبيه**) و**أ**ب'), [
        const CosmoSpan('الخلاصة:', bold: true),
        const CosmoSpan(' كلام ('),
        const CosmoSpan('تنبيه', bold: true),
        const CosmoSpan(') و'),
        const CosmoSpan('أ', bold: true),
        const CosmoSpan('ب'),
      ]);
      expect(parseCosmoMarkdown('** مهم **'),
          [const CosmoSpan(' مهم ', bold: true)]);
      expect(parseCosmoMarkdown('****'), isEmpty);
      expect(parseCosmoMarkdown(r'\**مش بولد\**'),
          [const CosmoSpan('**مش بولد**')]);
    });

    test('emphasis nests either way round', () {
      expect(parseCosmoMarkdown('**أ *ب* ج**'), [
        const CosmoSpan('أ ', bold: true),
        const CosmoSpan('ب', bold: true, italic: true),
        const CosmoSpan(' ج', bold: true),
      ]);
      expect(parseCosmoMarkdown('*أ **ب** ج*'), [
        const CosmoSpan('أ ', italic: true),
        const CosmoSpan('ب', bold: true, italic: true),
        const CosmoSpan(' ج', italic: true),
      ]);
    });

    test('underscores, strike and accent, without eating plain text', () {
      expect(
        parseCosmoMarkdown(
            '__أ__ و _ب_ و cosmo_action_name و 2 * 3 و ~~محذوف~~ و ==مهم=='),
        [
          const CosmoSpan('أ', bold: true),
          const CosmoSpan(' و '),
          const CosmoSpan('ب', italic: true),
          const CosmoSpan(' و cosmo_action_name و 2 * 3 و '),
          const CosmoSpan('محذوف', strikethrough: true),
          const CosmoSpan(' و '),
          const CosmoSpan('مهم', accent: true),
        ],
      );
    });

    test('inline code is verbatim, markers and URLs included', () {
      expect(parseCosmoMarkdown('`a **b** https://x.com` و **ج**'), [
        const CosmoSpan('a **b** https://x.com', code: true),
        const CosmoSpan(' و '),
        const CosmoSpan('ج', bold: true),
      ]);
      expect(parseCosmoMarkdown('``code ` tick``'),
          [const CosmoSpan('code ` tick', code: true)]);
    });
  });

  group('links', () {
    test('labelled links, bold either side of the label', () {
      expect(
        parseCosmoMarkdown('[المصدر](https://example.com/a_(b)) و '
            '**[مهم](https://example.org)** و '
            '[**غامق**](https://example.net)'),
        [
          const CosmoSpan('المصدر', link: 'https://example.com/a_(b)'),
          const CosmoSpan(' و '),
          const CosmoSpan('مهم', bold: true, link: 'https://example.org'),
          const CosmoSpan(' و '),
          const CosmoSpan('غامق', bold: true, link: 'https://example.net'),
        ],
      );
      expect(parseCosmoMarkdown('[أ](https://example.com "عنوان")'),
          [const CosmoSpan('أ', link: 'https://example.com')]);
      expect(parseCosmoMarkdown('[أ] (https://example.com)'),
          [const CosmoSpan('أ', link: 'https://example.com')]);
      expect(parseCosmoMarkdown('![صورة](https://example.com/i.png)'),
          [const CosmoSpan('صورة', link: 'https://example.com/i.png')]);
      expect(parseCosmoMarkdown('<https://example.com>'), [
        const CosmoSpan('https://example.com', link: 'https://example.com')
      ]);
    });

    test('bare URLs leave sentence punctuation outside', () {
      expect(
        parseCosmoMarkdown(
            'شوف https://example.com/path، وبعده www.example.org/x. تمام'),
        [
          const CosmoSpan('شوف '),
          const CosmoSpan('https://example.com/path',
              link: 'https://example.com/path'),
          const CosmoSpan('، وبعده '),
          const CosmoSpan('www.example.org/x',
              link: 'https://www.example.org/x'),
          const CosmoSpan('. تمام'),
        ],
      );
      expect(parseCosmoMarkdown('(https://example.com/a)'), [
        const CosmoSpan('('),
        const CosmoSpan('https://example.com/a', link: 'https://example.com/a'),
        const CosmoSpan(')'),
      ]);
    });

    test('a destination we will not open leaves plain words', () {
      expect(parseCosmoMarkdown('[اضغط](javascript:alert(1))'),
          [const CosmoSpan('اضغط')]);
      expect(parseCosmoMarkdown('[اضغط](/relative/path)'),
          [const CosmoSpan('اضغط')]);
    });

    test('reference links resolve against definitions at the foot', () {
      const reply = 'شوف [المصدر][1] و [التاني][] و [1]\n\n'
          '[1]: https://example.com/one\n'
          '[التاني]: https://example.org/two "عنوان"';
      final block = parseCosmoBlocks(reply).single as CosmoTextBlock;
      expect(block.spans, [
        const CosmoSpan('شوف '),
        const CosmoSpan('المصدر', link: 'https://example.com/one'),
        const CosmoSpan(' و '),
        const CosmoSpan('التاني', link: 'https://example.org/two'),
        const CosmoSpan(' و '),
        const CosmoSpan('1', link: 'https://example.com/one'),
      ]);
      expect(cosmoLinksIn(reply),
          ['https://example.com/one', 'https://example.org/two']);
      // An undefined reference stays the text that was written.
      expect(parseCosmoMarkdown('[مهم][9]'), [const CosmoSpan('[مهم][9]')]);
    });

    test('every link in a reply, once each, table cells included', () {
      const reply = '[أ](https://example.com) https://example.com و '
          'https://example.org\n\n'
          '| س | ر |\n|---|---|\n| أ | [ب](https://example.net) |\n'
          '```\nhttps://code.example.com\n```';
      expect(cosmoLinksIn(reply), [
        'https://example.com',
        'https://example.org',
        'https://example.net',
      ]);
    });
  });

  group('blocks', () {
    test('headings, lists, quote, divider, code and table', () {
      final blocks = parseCosmoBlocks('## العنوان **المهم**\n'
          'فقرة فيها *مائل* و `code`\n'
          '- أول\n'
          '- [x] تم\n'
          '  - متداخل\n'
          '١. واحد\n'
          '2) اتنين\n'
          '> اقتباس **مهم**\n'
          '---\n'
          '```dart\n'
          '**مش بولد** https://example.com\n'
          '```\n'
          '| الاسم | الرابط |\n'
          '|-|-|\n'
          '| **أ** | [مصدر](https://example.com) |');
      expect(blocks, hasLength(11));

      final heading = blocks[0] as CosmoHeadingBlock;
      expect(heading.level, 2);
      expect(heading.spans, [
        const CosmoSpan('العنوان '),
        const CosmoSpan('المهم', bold: true),
      ]);
      expect(blocks[1], isA<CosmoTextBlock>());

      final items = blocks.whereType<CosmoListItemBlock>().toList();
      expect(items.map((item) => item.marker), ['•', '☑', '•', '١.', '2.']);
      expect(items.map((item) => item.depth), [0, 0, 1, 0, 0]);
      expect(
          items.map((item) => item.ordered), [false, false, false, true, true]);

      final quote = blocks[7] as CosmoQuoteBlock;
      expect(quote.spans.last, const CosmoSpan('مهم', bold: true));
      expect(blocks[8], isA<CosmoDividerBlock>());

      final code = blocks[9] as CosmoCodeBlock;
      expect(code.language, 'dart');
      expect(code.code, '**مش بولد** https://example.com');

      final table = blocks[10] as CosmoTableBlock;
      expect(table.header, ['الاسم', 'الرابط']);
      expect(table.rows, [
        ['**أ**', '[مصدر](https://example.com)'],
      ]);
    });

    test('a heading with no space, and a table with no outer pipes', () {
      final heading = parseCosmoBlocks('##العنوان').single as CosmoHeadingBlock;
      expect(heading.level, 2);
      expect(heading.spans, [const CosmoSpan('العنوان')]);

      final table = parseCosmoBlocks('الاسم | القيمة\n---|---\nأ | ١').single
          as CosmoTableBlock;
      expect(table.header, ['الاسم', 'القيمة']);
      expect(table.rows, [
        ['أ', '١'],
      ]);
    });

    test('bold across a blank line stays one run in one block', () {
      final block = parseCosmoBlocks('**أ\n\nب**').single as CosmoTextBlock;
      expect(block.spans, [const CosmoSpan('أ\n\nب', bold: true)]);
    });
  });

  group('the bubble', () {
    setUpAll(_loadFonts);

    const reply = '## الخلاصة\n'
        '**المهم** و *المائل* و `x = 1` و '
        '[المصدر الرسمي](https://example.com/source) وكمان '
        'https://example.org/page، تمام.\n'
        '- نقطة أولى\n'
        '1. خطوة\n'
        '> ملحوظة ==مهمة==';

    testWidgets(
        'markdown renders, links are marked, tap opens, long press copies',
        (tester) async {
      final launched = <String>[];
      final copied = <String>[];
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/url_launcher'), (call) async {
        if (call.method == 'launch') {
          launched.add((call.arguments as Map)['url'] as String);
        }
        return true;
      });
      tester.binding.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'Clipboard.setData') {
          copied.add((call.arguments as Map)['text'] as String);
        }
        return null;
      });
      addTearDown(() {
        tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
            const MethodChannel('plugins.flutter.io/url_launcher'), null);
        tester.binding.defaultBinaryMessenger
            .setMockMethodCallHandler(SystemChannels.platform, null);
      });

      final controller = TextEditingController();
      addTearDown(controller.dispose);
      await _pumpReply(tester, controller, reply);

      // No markdown syntax survives into the drawn text.
      final drawn = tester
          .widgetList<RichText>(find.byType(RichText))
          .map((rich) => rich.text.toPlainText())
          .join('\n');
      expect(drawn, contains('الخلاصة'));
      expect(drawn, contains('نقطة أولى'));
      expect(drawn, isNot(contains('##')));
      expect(drawn, isNot(contains('**')));
      expect(drawn, isNot(contains('](')));
      expect(find.text('•'), findsOneWidget);
      expect(find.text('1.'), findsOneWidget);

      // The labelled link is accent, underlined, and tappable; the bold
      // and italic runs kept their styles.
      TextSpan? linkSpan;
      TextSpan? boldSpan;
      TextSpan? italicSpan;
      for (final rich in tester.widgetList<RichText>(find.byType(RichText))) {
        rich.text.visitChildren((span) {
          if (span is TextSpan) {
            if (span.text == 'المصدر الرسمي') linkSpan = span;
            if (span.text == 'المهم') boldSpan = span;
            if (span.text == 'المائل') italicSpan = span;
          }
          return true;
        });
      }
      expect(linkSpan, isNotNull);
      expect(linkSpan!.style?.color, QsTokens.light.accent);
      expect(linkSpan!.style?.decoration, TextDecoration.underline);
      expect(linkSpan!.recognizer, isNotNull);
      expect(boldSpan?.style?.fontWeight, FontWeight.w800);
      expect(italicSpan?.style?.fontStyle, FontStyle.italic);

      await tester.tapOnText(find.textRange.ofSubstring('المصدر الرسمي'));
      await tester.pump(const Duration(milliseconds: 300));
      expect(launched, ['https://example.com/source']);

      // Long press offers each link to copy on its own.
      await tester
          .longPress(find.textContaining('الخلاصة', findRichText: true));
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.textContaining('انسخ الرابط'), findsNWidgets(2));
      await tester.tap(find.textContaining('انسخ الرابط:').last);
      await tester.pump(const Duration(milliseconds: 400));
      expect(copied, ['https://example.org/page']);
      expect(find.text('اتنسخ الرابط'), findsOneWidget);
      await tester.pump(const Duration(seconds: 5));
      expect(tester.takeException(), isNull);
    });

    testWidgets('a changed reply rebinds its links, and leaving is clean',
        (tester) async {
      final launched = <String>[];
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/url_launcher'), (call) async {
        if (call.method == 'launch') {
          launched.add((call.arguments as Map)['url'] as String);
        }
        return true;
      });
      addTearDown(() => tester.binding.defaultBinaryMessenger
          .setMockMethodCallHandler(
              const MethodChannel('plugins.flutter.io/url_launcher'), null));

      final controller = TextEditingController();
      addTearDown(controller.dispose);
      await _pumpReply(
          tester, controller, '[رابط واحد](https://example.com/one)');
      await tester.tapOnText(find.textRange.ofSubstring('رابط واحد'));
      await tester.pump(const Duration(milliseconds: 300));

      // Same bubble, new words: the old recognizer is disposed and the tap
      // must land on the new destination, never the stale one.
      await _pumpReply(
          tester, controller, '[رابط اتنين](https://example.com/two)');
      await tester.tapOnText(find.textRange.ofSubstring('رابط اتنين'));
      await tester.pump(const Duration(milliseconds: 300));
      expect(launched, ['https://example.com/one', 'https://example.com/two']);

      await tester.pumpWidget(const SizedBox.shrink());
      expect(tester.takeException(), isNull);
    });
  });
}

Future<void> _loadFonts() async {
  Future<void> load(String family, List<String> files) async {
    final loader = FontLoader(family);
    for (final file in files) {
      loader.addFont(rootBundle.load(file));
    }
    await loader.load();
  }

  await load('QsGameBody', [
    'assets/fonts/IBMPlexSansArabic-Regular.ttf',
    'assets/fonts/IBMPlexSansArabic-Medium.ttf',
    'assets/fonts/IBMPlexSansArabic-SemiBold.ttf',
    'assets/fonts/IBMPlexSansArabic-Bold.ttf',
  ]);
  await load('QsGameDisplay', ['assets/fonts/BalooBhaijaan2.ttf']);
  await load('QsAppFont', [
    'assets/fonts/QsApp-SemiBold.ttf',
    'assets/fonts/QsApp-Heavy.ttf',
  ]);
}

Future<void> _pumpReply(
    WidgetTester tester, TextEditingController controller, String reply) async {
  tester.view.physicalSize = const Size(390 * 3, 1200 * 3);
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(MaterialApp(
    theme: QsTheme.light(),
    home: Directionality(
      textDirection: TextDirection.rtl,
      child: Scaffold(
        body: CosmoView(
          messages: [CosmoMessage(fromUser: false, text: reply)],
          sending: false,
          inputController: controller,
          onSend: () async {},
        ),
      ),
    ),
  ));
  await tester.pump(const Duration(milliseconds: 300));
  await tester.pump(const Duration(milliseconds: 300));
}
