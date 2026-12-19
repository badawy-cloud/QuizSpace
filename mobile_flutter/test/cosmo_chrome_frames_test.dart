// Cosmo's bubble chrome at 390: the working steps, a pipe table, the copy sheet.
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quizspace_mobile/design/qs_tokens.dart';
import 'package:quizspace_mobile/screens/cosmo_screen.dart';

const _shot = Key('shot');

const _table = 'أهي المقارنة في سطرين:\n'
    '| العملية | الناتج | ملاحظة |\n|---|---|---|\n'
    '| ٥ - ٢ | ٣ | الفرق |\n'
    '| ٢ + ٣ | ٥ | المجموع |\n'
    'يعني ==الطرح== بيسأل عن الفرق، و==الجمع== عن المجموع.';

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
  final icons =
      '/tmp/sdk/flutter/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf';
  if (File(icons).existsSync()) {
    final loader = FontLoader('MaterialIcons')
      ..addFont(Future.value(ByteData.sublistView(File(icons).readAsBytesSync())));
    await loader.load();
  }
}

Future<void> _pump(WidgetTester tester, ThemeData theme,
    {required List<CosmoMessage> messages,
    bool sending = false,
    CosmoStage stage = CosmoStage.idle,
    VoidCallback? onStop}) async {
  tester.view.physicalSize = const Size(390 * 2, 760 * 2);
  tester.view.devicePixelRatio = 2;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  final controller = TextEditingController();
  addTearDown(controller.dispose);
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
          child: CosmoView(
            messages: messages,
            sending: sending,
            stage: stage,
            onStop: onStop,
            inputController: controller,
            onSend: () async {},
          ),
        ),
      ),
    ),
  ));
  for (var i = 0; i < 8; i++) {
    await tester.pump(const Duration(milliseconds: 200));
  }
}

Future<void> _shoot(WidgetTester tester, String name) async {
  await tester.runAsync(() async {
    final boundary = tester.renderObject<RenderRepaintBoundary>(find.byKey(_shot));
    final image = await boundary.toImage(pixelRatio: 1.6);
    final data = await image.toByteData(format: ui.ImageByteFormat.png);
    File('${Directory.systemTemp.path}/$name').writeAsBytesSync(data!.buffer.asUint8List());
    image.dispose();
    debugPrint('capture: ${Directory.systemTemp.path}/$name');
  });
}

void main() {
  setUpAll(_loadFonts);

  testWidgets('working state, light', (tester) async {
    await _pump(tester, QsTheme.light(), sending: true, stage: CosmoStage.thinking,
        onStop: () {},
        messages: const [CosmoMessage(fromUser: true, text: 'اشرحلي الطرح والجمع')]);
    await _shoot(tester, 'cosmo-working-light.png');
  });

  testWidgets('table reply, light', (tester) async {
    await _pump(tester, QsTheme.light(), messages: const [
      CosmoMessage(fromUser: true, text: 'قارن بين الطرح والجمع'),
      CosmoMessage(fromUser: false, text: _table),
    ]);
    await _shoot(tester, 'cosmo-table-light.png');
  });

  testWidgets('table reply, dark', (tester) async {
    await _pump(tester, QsTheme.dark(), messages: const [
      CosmoMessage(fromUser: true, text: 'قارن بين الطرح والجمع'),
      CosmoMessage(fromUser: false, text: _table),
    ]);
    await _shoot(tester, 'cosmo-table-dark.png');
  });

  testWidgets('copy sheet, light', (tester) async {
    await _pump(tester, QsTheme.light(), messages: const [
      CosmoMessage(fromUser: true, text: 'قارن بين الطرح والجمع'),
      CosmoMessage(fromUser: false, text: _table),
    ]);
    await tester.longPress(find.textContaining('المقارنة', findRichText: true));
    await tester.pump(const Duration(milliseconds: 400));
    await _shoot(tester, 'cosmo-copy-sheet-light.png');
  });
}
