// Cosmo's reply bubble, before and after: the old plain Text beside the new
// reader, same text, same width, light and dark.
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quizspace_mobile/design/qs_markdown.dart';
import 'package:quizspace_mobile/design/qs_tokens.dart';
import 'package:quizspace_mobile/design/qs_widgets.dart';

const _shot = Key('shot');

// A reply written the way Cosmo writes, carrying all four shapes at once.
const _reply = 'أكيد، الفكرة أبسط من كده. **الخلاصة** إن الفرق بين الطرح والجمع '
    'إنك **بتزوّد أو بتقلّل\nعلى نفس العدد**، مش أكتر.\n'
    'يعني لو معاك ٣ تفاحات و**خدت ٢ كمان**، بقيت ٥.\n'
    'خد بالك من ***الإشارة***: السالب **مش دايماً بيقلب النتيجة '
    'ولو الحساب *سريع* هنا.';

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

/// The bubble as it was: one plain Text over the raw reply.
class _OldBubble extends StatelessWidget {
  const _OldBubble();

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    return Text(_reply,
        style: QsType.body(t).copyWith(color: t.ink, height: 1.6));
  }
}

/// The bubble as it is now.
class _NewBubble extends StatelessWidget {
  const _NewBubble();

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    return Text.rich(
      TextSpan(children: [
        for (final span in parseCosmoMarkdown(_reply))
          TextSpan(
            text: span.text,
            style: span.bold ? const TextStyle(fontWeight: FontWeight.w700) : null,
          ),
      ]),
      style: QsType.body(t).copyWith(color: t.ink, height: 1.6),
    );
  }
}

Future<void> _render(WidgetTester tester, ThemeData theme, String name, Widget bubble) async {
  tester.view.physicalSize = const Size(390 * 2, 640 * 2);
  tester.view.devicePixelRatio = 2;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);

  await tester.pumpWidget(RepaintBoundary(
    key: _shot,
    child: MaterialApp(
      theme: theme,
      locale: const Locale('ar'),
      builder: (context, child) => Directionality(
        textDirection: TextDirection.rtl,
        child: child ?? const SizedBox.shrink(),
      ),
      home: Scaffold(
        body: SafeArea(
          child: Padding(
            padding: const EdgeInsets.all(QsSpace.page),
            child: Align(
              alignment: AlignmentDirectional.topStart,
              child: QsCard(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [bubble],
                ),
              ),
            ),
          ),
        ),
      ),
    ),
  ));
  await tester.pump(const Duration(milliseconds: 300));

  await tester.runAsync(() async {
    final boundary = tester.renderObject<RenderRepaintBoundary>(find.byKey(_shot));
    final image = await boundary.toImage(pixelRatio: 1.6);
    final data = await image.toByteData(format: ui.ImageByteFormat.png);
    final path = '${Directory.systemTemp.path}/$name';
    File(path).writeAsBytesSync(data!.buffer.asUint8List());
    image.dispose();
    debugPrint('capture: $path');
  });
}

void main() {
  setUpAll(_loadFonts);

  testWidgets('bubble before, light', (tester) async {
    await _render(tester, QsTheme.light(), 'cosmo-bubble-before-light.png', const _OldBubble());
  });
  testWidgets('bubble after, light', (tester) async {
    await _render(tester, QsTheme.light(), 'cosmo-bubble-after-light.png', const _NewBubble());
  });
  testWidgets('bubble before, dark', (tester) async {
    await _render(tester, QsTheme.dark(), 'cosmo-bubble-before-dark.png', const _OldBubble());
  });
  testWidgets('bubble after, dark', (tester) async {
    await _render(tester, QsTheme.dark(), 'cosmo-bubble-after-dark.png', const _NewBubble());
  });
}
