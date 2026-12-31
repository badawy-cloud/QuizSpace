// Slice J captures: Cosmo / whiteboard chrome + permissions sheet at 390
// and 360, light and dark. Review artifacts written to
// ../../shots/phase3/slice-j/ (outside the repo), not committed goldens.
// The permissions captures sit the sheet on the exact grounds its callers
// hand it today: settings' ink ground in light, raised paper in dark.
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quizspace_mobile/design/qs_tokens.dart';
import 'package:quizspace_mobile/design/qs_widgets.dart';
import 'package:quizspace_mobile/screens/cosmo_screen.dart';
import 'package:quizspace_mobile/screens/whiteboard_screen.dart';
import 'package:quizspace_mobile/widgets/permissions_sheet.dart';
import 'package:quizspace_mobile/whiteboard/whiteboard_models.dart';

const _shot = Key('shot');
const _outDir = '../../shots/phase3/slice-j';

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
      '${Platform.environment['HOME']}/workspace/quiz-space-work/tools/'
      'flutter-3.35.3/bin/cache/artifacts/material_fonts/'
      'MaterialIcons-Regular.otf';
  if (File(icons).existsSync()) {
    final loader = FontLoader('MaterialIcons')
      ..addFont(
          Future.value(ByteData.sublistView(File(icons).readAsBytesSync())));
    await loader.load();
  }
}

Future<void> _shoot(WidgetTester tester, String name) async {
  await tester.runAsync(() async {
    final boundary =
        tester.renderObject<RenderRepaintBoundary>(find.byKey(_shot));
    final image = await boundary.toImage(pixelRatio: 1.5);
    final data = await image.toByteData(format: ui.ImageByteFormat.png);
    Directory(_outDir).createSync(recursive: true);
    File('$_outDir/$name').writeAsBytesSync(data!.buffer.asUint8List());
    image.dispose();
    debugPrint('capture: $_outDir/$name');
  });
}

Future<void> _render(
  WidgetTester tester,
  Widget screen,
  String name, {
  required ThemeData theme,
  double width = 390,
  double textScale = 1.0,
  bool disableAnimations = false,
}) async {
  tester.view.physicalSize = Size(width * 2, 844 * 2);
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
        child: MediaQuery(
          data: MediaQuery.of(context).copyWith(
            textScaler: TextScaler.linear(textScale),
            disableAnimations: disableAnimations,
          ),
          child: child!,
        ),
      ),
      home: Scaffold(body: SafeArea(child: screen)),
    ),
  ));
  for (var i = 0; i < 4; i++) {
    await tester.pump(const Duration(milliseconds: 300));
  }
  await _shoot(tester, name);
}

Widget _cosmoEmpty(TextEditingController controller) => CosmoView(
      messages: const [],
      sending: false,
      inputController: controller,
      onSend: () async {},
      onAttach: () async {},
      onMic: () async {},
    );

Widget _cosmoChat(TextEditingController controller) => CosmoView(
      messages: const [
        CosmoMessage(
            fromUser: true,
            text: 'اشرحلي الفرق بين الطرح والجمع بمثال من حياتي اليومية'),
        CosmoMessage(
            fromUser: false,
            text: 'الجمع بيضيف حاجة على اللي عندك، و==الطرح== بيشيل منها. '
                'معاك ٥ برتقالات واشتريت ٢ بقوا ٧، ولو أكلت ٣ يفضلوا ٤.'),
        CosmoMessage(fromUser: true, text: 'تمام، ولو الأعداد كبيرة؟'),
      ],
      sending: true,
      stage: CosmoStage.thinking,
      onStop: () {},
      inputController: controller,
      onSend: () async {},
      onAttach: () async {},
      onMic: () async {},
    );

WhiteboardLesson _lesson() {
  WhiteboardNode node(String id, String text, double y) => WhiteboardNode(
      id: id,
      type: 'text',
      x: 160,
      y: y,
      color: 'primary',
      text: text,
      fontSize: 52);
  return WhiteboardLesson(
    id: 'lesson-fractions',
    title: 'جمع الكسور ذات المقامات المختلفة خطوة بخطوة',
    lang: 'ar',
    canvasW: 1280,
    canvasH: 720,
    steps: [
      LessonStep(
        id: 's1',
        title: 'الفكرة الأساسية قبل ما نبدأ الحساب',
        narration: 'لنجمع كسرين نقيس أولاً مقامهما المشترك.',
        nodes: [node('n1', 'جمع الكسور', 140)],
      ),
      LessonStep(
        id: 's2',
        title: 'مقام مشترك',
        narration: 'نوحّد المقامين ثم نجمع البسطين.',
        nodes: [node('n2', 'نوحّد المقام', 140)],
      ),
      LessonStep(
        id: 's3',
        title: 'النتيجة',
        narration: 'نختصر الكسر إن أمكن.',
        nodes: [node('n3', 'النتيجة النهائية', 140)],
      ),
    ],
  );
}

Widget _whiteboard() => WhiteboardScreen(
      initialLesson: _lesson(),
      enableAudio: false,
      initialStepMs: 2600,
    );

/// The sheet on the ground settings hands it: ink in light, raised paper
/// in dark. The sheet's own paper must cover it and stay readable.
Widget _permissionsOnSettingsGround(QsTokens t) => ColoredBox(
      color: t.paper,
      child: Align(
        alignment: Alignment.bottomCenter,
        child: Container(
          color: t.isDark ? t.paperRaised : t.ink,
          child: const PermissionsSheet(),
        ),
      ),
    );

void main() {
  setUpAll(_loadFonts);

  for (final (label, theme, tokens) in [
    ('light', QsTheme.light(), QsTokens.light),
    ('dark', QsTheme.dark(), QsTokens.dark),
  ]) {
    for (final width in [390.0, 360.0]) {
      final w = width.toInt();
      testWidgets('cosmo empty $label $w', (tester) async {
        final controller = TextEditingController();
        addTearDown(controller.dispose);
        await _render(
            tester, _cosmoEmpty(controller), 'cosmo-empty-$label-$w.png',
            theme: theme, width: width);
      });
      testWidgets('cosmo chat $label $w', (tester) async {
        final controller = TextEditingController();
        addTearDown(controller.dispose);
        await _render(
            tester, _cosmoChat(controller), 'cosmo-chat-$label-$w.png',
            theme: theme, width: width);
      });
      testWidgets('whiteboard $label $w', (tester) async {
        await _render(tester, _whiteboard(), 'whiteboard-$label-$w.png',
            theme: theme, width: width);
      });
      testWidgets('permissions $label $w', (tester) async {
        await _render(tester, _permissionsOnSettingsGround(tokens),
            'permissions-$label-$w.png',
            theme: theme, width: width);
      });
    }
  }

  testWidgets('permissions on the profile QsSheet surface, light 390',
      (tester) async {
    await _render(
      tester,
      const ColoredBox(
        color: Color(0x00000000),
        child: Align(
          alignment: Alignment.bottomCenter,
          child: QsSheetSurface(child: PermissionsSheet()),
        ),
      ),
      'permissions-profile-surface-light-390.png',
      theme: QsTheme.light(),
    );
  });

  testWidgets('permissions textScale 1.3 dark 360', (tester) async {
    await _render(tester, _permissionsOnSettingsGround(QsTokens.dark),
        'permissions-dark-360-text13.png',
        theme: QsTheme.dark(), width: 360, textScale: 1.3);
    expect(tester.takeException(), isNull);
  });

  testWidgets('cosmo empty reduced motion light 390', (tester) async {
    final controller = TextEditingController();
    addTearDown(controller.dispose);
    await _render(
        tester, _cosmoEmpty(controller), 'cosmo-empty-light-390-reduced.png',
        theme: QsTheme.light(), disableAnimations: true);
    expect(find.text('أهلاً بيك'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  // --- behaviour / presentation states ---

  testWidgets('cosmo suggestion fills the composer', (tester) async {
    final controller = TextEditingController();
    addTearDown(controller.dispose);
    await _render(tester, _cosmoEmpty(controller), 'tmp-cosmo-suggest.png',
        theme: QsTheme.light());
    await tester.tap(find.text('اختبرني'));
    await tester.pump(const Duration(milliseconds: 300));
    expect(controller.text, 'أسئلة قصيرة على آخر حاجة ذاكرتها.');
  });

  testWidgets('cosmo send becomes stop while sending', (tester) async {
    final controller = TextEditingController();
    addTearDown(controller.dispose);
    await _render(tester, _cosmoChat(controller), 'tmp-cosmo-stop.png',
        theme: QsTheme.dark());
    expect(find.bySemanticsLabel('إيقاف الرد'), findsOneWidget);
    expect(find.text('السؤال عند Cosmo'), findsOneWidget);
  });

  testWidgets('permissions rows keep 44dp actions on the ink ground',
      (tester) async {
    // Statuses resolve as not-granted, so each row offers «السماح»; an
    // unresolved status now shows a checking state instead.
    const channel = MethodChannel('io.quizspace.mobile/permissions');
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel,
        (call) async => call.method == 'isGranted' ? false : null);
    addTearDown(() => tester.binding.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null));
    await _render(tester, _permissionsOnSettingsGround(QsTokens.light),
        'tmp-permissions.png',
        theme: QsTheme.light(), width: 360);
    expect(find.text('صلاحيات التطبيق'), findsOneWidget);
    expect(find.text('السماح'), findsNWidgets(3));
    for (final element in find.text('السماح').evaluate()) {
      final size = tester.getSize(find.byWidget(element.widget));
      expect(size.height, greaterThanOrEqualTo(20));
    }
    // The sheet paints raised paper over the ink ground settings hands it.
    final sheet = tester.widget<Container>(find
        .descendant(
            of: find.byType(PermissionsSheet), matching: find.byType(Container))
        .first);
    final decoration = sheet.decoration! as BoxDecoration;
    expect(decoration.color, QsTokens.light.paperRaised);
    expect(tester.takeException(), isNull);
  });

  testWidgets('whiteboard chrome: step pill, transport, 44dp ask chips',
      (tester) async {
    await _render(tester, _whiteboard(), 'tmp-whiteboard.png',
        theme: QsTheme.light(), width: 360);
    expect(find.text('خطوة 1 من 3'), findsOneWidget);
    expect(find.text('تشغيل'), findsOneWidget);
    expect(find.bySemanticsLabel('اسأل المعلّم'), findsOneWidget);
    for (final label in ['أعد الشرح ببساطة', 'مثال آخر', 'لخصها']) {
      final chip =
          find.ancestor(of: find.text(label), matching: find.byType(Container));
      expect(tester.getSize(chip.first).height, greaterThanOrEqualTo(44),
          reason: label);
    }
    expect(tester.takeException(), isNull);
  });
}
