// The bubble's chrome: copy, stop, and the working state.
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quizspace_mobile/design/qs_tokens.dart';
import 'package:quizspace_mobile/screens/cosmo_screen.dart';
import 'package:quizspace_mobile/services/mobile_ai_service.dart';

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

const _reply = '**الخلاصة**: الطرح بيسأل عن الفرق، والجمع عن المجموع.\n'
    '| العملية | الناتج |\n|---|---|\n| ٥ - ٢ | ٣ |\n| ٢ + ٣ | ٥ |\n'
    'خد بالك من ==الإشارة== قبل ما تجمع.';

Future<void> _pump(
  WidgetTester tester, {
  required bool sending,
  CosmoStage stage = CosmoStage.idle,
  VoidCallback? onStop,
}) async {
  tester.view.physicalSize = const Size(390 * 3, 1200 * 3);
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  final controller = TextEditingController();
  addTearDown(controller.dispose);
  await tester.pumpWidget(MaterialApp(
    theme: QsTheme.light(),
    home: Directionality(
      textDirection: TextDirection.rtl,
      child: Scaffold(
        body: CosmoView(
          messages: [
            const CosmoMessage(fromUser: true, text: 'اشرحلي الطرح'),
            const CosmoMessage(fromUser: false, text: _reply),
          ],
          sending: sending,
          stage: stage,
          onStop: onStop,
          inputController: controller,
          onSend: () async {},
        ),
      ),
    ),
  ));
  await tester.pump(const Duration(milliseconds: 300));
  await tester.pump(const Duration(milliseconds: 300));
}

void main() {
  setUpAll(_loadFonts);

  testWidgets('a long press copies the exact text of the message',
      (tester) async {
    final copied = <String>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') {
        copied.add((call.arguments as Map)['text'] as String);
      }
      return null;
    });
    addTearDown(() => tester.binding.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, null));

    await _pump(tester, sending: false);

    await tester.longPress(find.textContaining('الخلاصة', findRichText: true));
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('انسخ الرسالة'), findsOneWidget);
    await tester.tap(find.text('انسخ الرسالة'));
    await tester.pump(const Duration(milliseconds: 400));

    expect(copied, hasLength(1));
    expect(copied.single, _reply,
        reason: 'the clipboard must hold the message itself, not a cleaned version');
  });

  testWidgets('a table renders as a table, and the accent term is coloured',
      (tester) async {
    await _pump(tester, sending: false);

    expect(find.byType(DataTable), findsOneWidget);
    expect(find.text('العملية'), findsOneWidget);
    expect(find.text('٥ - ٢'), findsOneWidget);
    // The pipes are gone from the rendered text.
    expect(find.textContaining('|', findRichText: true), findsNothing);

    final accent = tester.widget<RichText>(
      find.byWidgetPredicate((widget) =>
          widget is RichText &&
          widget.text.toPlainText().contains('الإشارة')),
    );
    var coloured = false;
    accent.text.visitChildren((span) {
      if (span is TextSpan &&
          span.text == 'الإشارة' &&
          span.style?.color != null) {
        coloured = true;
      }
      return true;
    });
    expect(coloured, isTrue, reason: 'the ==accent== term was not drawn in a colour');
  });

  testWidgets('while a reply is on its way the control stops it', (tester) async {
    var stopped = 0;
    await _pump(tester, sending: true, stage: CosmoStage.thinking,
        onStop: () => stopped++);

    expect(find.byIcon(Icons.stop_rounded), findsOneWidget);
    await tester.tap(find.byIcon(Icons.stop_rounded));
    await tester.pump(const Duration(milliseconds: 200));
    expect(stopped, 1);
  });

  testWidgets('the working state shows the steps, not a bare spinner',
      (tester) async {
    await _pump(tester, sending: true, stage: CosmoStage.thinking);
    expect(find.text('السؤال عند Cosmo'), findsOneWidget);
    expect(find.text('بيكتب الرد'), findsOneWidget);
    // The drive pumps CosmoStage.thinking, and the screen's own words for that
    // stage are «Cosmo بيفكّر…»; the writing stage says «بيكتب الرد».
    expect(find.text('Cosmo بيفكّر…'), findsOneWidget);
  });

  test('stopping closes the request rather than flipping a flag', () {
    var closed = 0;
    final cancellation = CosmoCancellation();
    cancellation.bind(() => closed++);
    expect(closed, 0);
    cancellation.cancel();
    expect(closed, 1);
    expect(cancellation.isCancelled, isTrue);

    // Cancelled before the client existed: the bind closes it at once.
    var late = 0;
    final early = CosmoCancellation()..cancel();
    early.bind(() => late++);
    expect(late, 1);
  });
}
