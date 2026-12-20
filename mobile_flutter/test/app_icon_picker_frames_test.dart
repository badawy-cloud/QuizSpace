// «أيقونة التطبيق» picker frames, light and dark, plus the behaviour
// the settings screen promises: a manual pick applies through the
// channel and turns automatic mode off, and the automatic switch
// applies today's variant. The native side is a mock channel handler
// that remembers the last variant, like Android's alias state would.
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quizspace_mobile/design/qs_motion.dart';
import 'package:quizspace_mobile/design/qs_tokens.dart';
import 'package:quizspace_mobile/design/qs_widgets.dart';
import 'package:quizspace_mobile/services/app_icon_service.dart';
import 'package:quizspace_mobile/widgets/app_icon_picker.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _shot = Key('shot');
const _channel = MethodChannel(AppIconService.channelName);

Future<void> _loadFonts() async {
  Future<void> load(String family, List<String> files) async {
    final loader = FontLoader(family);
    for (final file in files) {
      loader.addFont(rootBundle.load(file));
    }
    await loader.load();
  }

  await load('QsAppFont', [
    'assets/fonts/QsApp-SemiBold.ttf',
    'assets/fonts/QsApp-Heavy.ttf',
  ]);
  await load('QsGameDisplay', ['assets/fonts/BalooBhaijaan2.ttf']);
  // MaterialIcons, so the switch/check glyphs render instead of boxes.
  final home = Platform.environment['HOME'] ?? '';
  for (final icons in [
    '$home/workspace/quiz-space-work/tools/flutter-3.35.3/bin/cache/'
        'artifacts/material_fonts/MaterialIcons-Regular.otf',
    '/tmp/sdk/flutter/bin/cache/artifacts/material_fonts/'
        'MaterialIcons-Regular.otf',
  ]) {
    if (File(icons).existsSync()) {
      final loader = FontLoader('MaterialIcons')
        ..addFont(
            Future.value(ByteData.sublistView(File(icons).readAsBytesSync())));
      await loader.load();
      break;
    }
  }
  await load('QsGameBody', [
    'assets/fonts/IBMPlexSansArabic-Regular.ttf',
    'assets/fonts/IBMPlexSansArabic-Medium.ttf',
    'assets/fonts/IBMPlexSansArabic-SemiBold.ttf',
    'assets/fonts/IBMPlexSansArabic-Bold.ttf',
  ]);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(_loadFonts);

  late String nativeVariant;
  late List<String> applied;

  setUp(() {
    nativeVariant = 'ramadan';
    applied = [];
    SharedPreferences.setMockInitialValues({'app_icon_auto': true});
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_channel, (call) async {
      switch (call.method) {
        case 'getCurrentIcon':
          return nativeVariant;
        case 'setIcon':
          nativeVariant = (call.arguments as Map)['variant'] as String;
          applied.add(nativeVariant);
          return true;
      }
      return null;
    });
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_channel, null);
  });

  Future<void> pump(WidgetTester tester, ThemeData theme) async {
    tester.view.physicalSize = const Size(390 * 2, 844 * 2);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(RepaintBoundary(
      key: _shot,
      child: MaterialApp(
        theme: theme,
        builder: (context, child) => Directionality(
          textDirection: TextDirection.rtl,
          child: child ?? const SizedBox.shrink(),
        ),
        // The app puts a Material floor under the whole Navigator
        // (main.dart); the harness does the same for the switch tile.
        home: Builder(
          builder: (context) => Material(
            color: context.qs.paper,
            child: const Scaffold(
                body: QsPaper(
              child: SingleChildScrollView(
                padding: EdgeInsets.all(QsSpace.page),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    QsSectionHeader(
                      title: 'أيقونة التطبيق',
                      subtitle:
                          'غيّر شكل الأيقونة على الشاشة الرئيسية، أو سيبها تتغير مع المناسبات.',
                    ),
                    SizedBox(height: QsSpace.sm),
                    AppIconPicker(),
                  ],
                ),
              ),
            )),
          ),
        ),
      ),
    ));
    await tester.pump();
    // Let the preview PNGs actually decode before the frame is shot.
    await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 400)));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
  }

  Future<void> shoot(WidgetTester tester, String name) async {
    await tester.runAsync(() async {
      final boundary =
          tester.renderObject<RenderRepaintBoundary>(find.byKey(_shot));
      final image = await boundary.toImage(pixelRatio: 1.6);
      final data = await image.toByteData(format: ui.ImageByteFormat.png);
      File('${Directory.systemTemp.path}/$name')
          .writeAsBytesSync(data!.buffer.asUint8List());
      image.dispose();
      debugPrint('capture: ${Directory.systemTemp.path}/$name');
    });
  }

  Future<void> expand(tester) async {
    await tester.tap(find.text('أيقونات المناسبات'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
  }

  testWidgets('picker starts folded in its drawer', (tester) async {
    await pump(tester, QsTheme.light());
    expect(find.text('أيقونات المناسبات'), findsOneWidget);
    expect(find.text('رمضان'), findsNothing);
    expect(find.text('استعادة الأيقونة الافتراضية'), findsNothing);
    await shoot(tester, 'app-icon-drawer-collapsed.png');
    await expand(tester);
    expect(find.text('رمضان'), findsOneWidget);
  });

  testWidgets('picker, light', (tester) async {
    await pump(tester, QsTheme.light());
    await expand(tester);
    expect(find.text('رمضان'), findsOneWidget);
    expect(find.text('استعادة الأيقونة الافتراضية'), findsOneWidget);
    await shoot(tester, 'app-icon-picker-light.png');
  });

  testWidgets('picker, dark', (tester) async {
    await pump(tester, QsTheme.dark());
    await expand(tester);
    await shoot(tester, 'app-icon-picker-dark.png');
  });

  testWidgets('manual pick applies and turns automatic off', (tester) async {
    await pump(tester, QsTheme.light());
    await expand(tester);
    await tester.tap(find.text('الشتاء'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(applied, ['winter']);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getBool('app_icon_auto'), isFalse);
    expect(prefs.getString('app_icon_variant'), 'winter');
  });

  testWidgets('restore default applies the default variant', (tester) async {
    await pump(tester, QsTheme.light());
    await expand(tester);
    await tester.tap(find.text('استعادة الأيقونة الافتراضية'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(applied, ['default']);
  });
}
