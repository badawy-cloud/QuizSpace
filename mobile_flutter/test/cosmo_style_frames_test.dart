// The style he pointed at (Youssef, 2026-12-27), as frames: Cosmo empty, a
// conversation, the composer in use, and one ordinary screen showing the new
// button language — dark first, then the same in light.
//
// A capture tool, not a test: it asserts only what would make a frame lie
// (the screen really rendered its composer, the greeting really is there).
// PNGs land in `$QS_SHOT_DIR`.
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quizspace_mobile/data/quizspace_repository.dart';
import 'package:quizspace_mobile/design/qs_fonts.dart';
import 'package:quizspace_mobile/design/qs_tokens.dart';
import 'package:quizspace_mobile/design/theme_pref.dart';
import 'package:quizspace_mobile/screens/cosmo_screen.dart';
import 'package:quizspace_mobile/screens/native_app_shell.dart';
import 'package:quizspace_mobile/models/profile_models.dart';
import 'package:quizspace_mobile/models/reward_models.dart';
import 'package:shared_preferences/shared_preferences.dart';

const Key _shotKey = Key('cosmo-frame');

class _Stub extends QuizSpaceRepository {
  _Stub()
      : super(
            supabaseUrl: 'https://offline.invalid', supabaseAnonKey: 'offline');

  @override
  Future<ProfileModel> loadOwnProfile() async => ProfileModel(
        id: 'me',
        name: 'يوسف بدوي',
        customId: 'youssef',
        bio: '',
        location: 'القاهرة',
        photoUrl: '',
        activeFrameId: 'frame_royal_emerald',
        isPremium: false,
        isFounder: true,
        isAdmin: false,
        xp: 2450,
        createdQuizzes: const [],
        completions: const [],
      );

  @override
  Future<RewardBalance> loadRewardBalance() async =>
      const RewardBalance(stars: 3, coins: 340);
}

void main() {
  final outputDir =
      Directory(Platform.environment['QS_SHOT_DIR'] ?? '/tmp/qs_cosmo_style');

  setUpAll(() async {
    final families = <String, List<String>>{
      QsFont.family: [QsFont.semiBoldAsset, QsFont.heavyAsset],
      QsFont.displayFamily: [QsFont.displayAsset],
      QsFont.bodyFamily: [
        'assets/fonts/IBMPlexSansArabic-Regular.ttf',
        'assets/fonts/IBMPlexSansArabic-Medium.ttf',
        'assets/fonts/IBMPlexSansArabic-SemiBold.ttf',
        'assets/fonts/IBMPlexSansArabic-Bold.ttf',
      ],
    };
    for (final entry in families.entries) {
      final loader = FontLoader(entry.key);
      for (final path in entry.value) {
        loader.addFont(rootBundle.load(path));
      }
      await loader.load();
    }
    final flutterRoot = Platform.environment['FLUTTER_ROOT'];
    if (flutterRoot != null) {
      final iconFile = File(
        '$flutterRoot/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf',
      );
      if (iconFile.existsSync()) {
        final bytes = iconFile.readAsBytesSync();
        final icons = FontLoader('MaterialIcons')
          ..addFont(
            Future.value(ByteData.view(Uint8List.fromList(bytes).buffer)),
          );
        await icons.load();
      }
    }
    if (!outputDir.existsSync()) outputDir.createSync(recursive: true);
  });

  setUp(() => SharedPreferences.setMockInitialValues({}));

  Future<void> capture(WidgetTester tester, String name) async {
    await tester.runAsync(() async {
      final boundary =
          tester.renderObject(find.byKey(_shotKey)) as RenderRepaintBoundary;
      final image = await boundary.toImage(pixelRatio: 2);
      final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
      File('${outputDir.path}/$name.png')
          .writeAsBytesSync(bytes!.buffer.asUint8List());
      image.dispose();
    });
    debugPrint('capture: ${outputDir.path}/$name.png');
  }

  Future<void> pumpCosmo(
    WidgetTester tester, {
    required bool dark,
    List<CosmoMessage> messages = const [],
    String typed = '',
  }) async {
    tester.view.physicalSize = const Size(390 * 2, 844 * 2);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final controller = TextEditingController(text: typed);
    addTearDown(controller.dispose);
    await tester.pumpWidget(RepaintBoundary(
      key: _shotKey,
      child: ThemeScope(
        notifier: ThemePref.memory(),
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: dark ? QsTheme.dark() : QsTheme.light(),
          home: Builder(
            builder: (context) => MediaQuery(
              data: MediaQuery.of(context)
                  .copyWith(textScaler: TextScaler.noScaling),
              child: Directionality(
                textDirection: TextDirection.rtl,
                child: Scaffold(
                  body: CosmoView(
                    messages: messages,
                    sending: false,
                    inputController: controller,
                    onSend: () async {},
                    onAttach: () async {},
                    onPickImages: () async {},
                    loadMemoryEnabled: () async => true,
                    saveMemoryEnabled: (value) async => value,
                    planLabel: 'حساب مؤسس',
                    onUpgrade: () {},
                    onMenu: () {},
                    onSearch: () {},
                    onNewChat: () {},
                    onConversations: () {},
                    onMemory: () {},
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    ));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump(const Duration(milliseconds: 600));
  }

  Future<void> pumpShellScreen(WidgetTester tester,
      {required bool dark, String tab = 'create'}) async {
    tester.view.physicalSize = const Size(390 * 2, 844 * 2);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(RepaintBoundary(
      key: _shotKey,
      child: ThemeScope(
        notifier: ThemePref.memory(),
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: dark ? QsTheme.dark() : QsTheme.light(),
          home: Builder(
            builder: (context) => MediaQuery(
              data: MediaQuery.of(context)
                  .copyWith(textScaler: TextScaler.noScaling),
              child: Directionality(
                textDirection: TextDirection.rtl,
                child: NativeAppShell(repository: _Stub(), initialTab: tab),
              ),
            ),
          ),
        ),
      ),
    ));
    await tester.pump(const Duration(milliseconds: 900));
    await tester.pump(const Duration(milliseconds: 400));
  }

  const conversation = [
    CosmoMessage(fromUser: true, text: 'اشرحلي قانون نيوتن التاني ببساطة.'),
    CosmoMessage(
      fromUser: false,
      text: 'القانون التاني بيقول إن القوة = الكتلة × التسارع.\n\n'
          'يعني لو دفعت حاجة بنفس القوة، الحاجة التقيلة بتتسارع أقل من '
          'الخفيفة. تخيل عربية وعجلة: نفس الدفعة، العربية بتتحرك بالراحة '
          'والعجلة بتطير.',
    ),
    CosmoMessage(fromUser: true, text: 'طيب مثال من حياتي اليومية؟'),
    CosmoMessage(
      fromUser: false,
      text: 'لما تشيل شنطة تقيلة، بتحتاج قوة أكبر عشان تمشي بنفس سرعتك '
          'وانت مش شايلها. ده نفس القانون.',
    ),
  ];

  testWidgets('cosmo empty, dark', (tester) async {
    await pumpCosmo(tester, dark: true);
    expect(find.text('أهلاً بيك'), findsOneWidget);
    expect(find.text('ترقية'), findsOneWidget);
    await capture(tester, '1-cosmo-empty-dark');
  });

  testWidgets('cosmo conversation, dark', (tester) async {
    await pumpCosmo(tester, dark: true, messages: conversation);
    expect(find.text('طيب مثال من حياتي اليومية؟'), findsOneWidget);
    await capture(tester, '2-cosmo-conversation-dark');
  });

  testWidgets('cosmo composer in use, dark', (tester) async {
    await pumpCosmo(tester, dark: true, messages: conversation,
        typed: 'وإيه علاقة ده بالوزن؟');
    await capture(tester, '3-cosmo-composer-dark');
  });

  Future<void> openPlusMenu(WidgetTester tester) async {
    await tester.tap(find.descendant(
      of: find.byType(CosmoView),
      matching: find.byTooltip('إضافة'),
    ));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump(const Duration(milliseconds: 200));
  }

  testWidgets('the plus menu, dark', (tester) async {
    await pumpCosmo(tester, dark: true);
    await openPlusMenu(tester);
    expect(find.text('الصور'), findsOneWidget);
    expect(find.text('ملفات'), findsOneWidget);
    await capture(tester, '5-plus-menu-dark');
  });

  testWidgets('the More sheet, dark', (tester) async {
    await pumpCosmo(tester, dark: true);
    await openPlusMenu(tester);
    await tester.tap(find.text('المزيد'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('الذاكرة'), findsOneWidget);
    await capture(tester, '6-more-sheet-dark');
  });

  testWidgets('the plus menu and More sheet, light', (tester) async {
    await pumpCosmo(tester, dark: false);
    await openPlusMenu(tester);
    await capture(tester, '5l-plus-menu-light');
  });

  testWidgets('the More sheet, light', (tester) async {
    await pumpCosmo(tester, dark: false);
    await openPlusMenu(tester);
    await tester.tap(find.text('المزيد'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pump(const Duration(milliseconds: 300));
    await capture(tester, '6l-more-sheet-light');
  });

  testWidgets('the button language on an ordinary screen, dark',
      (tester) async {
    await pumpShellScreen(tester, dark: true);
    await capture(tester, '4-buttons-dark');
  });

  testWidgets('cosmo empty and conversation, light', (tester) async {
    await pumpCosmo(tester, dark: false);
    await capture(tester, '1l-cosmo-empty-light');
  });

  testWidgets('cosmo conversation, light', (tester) async {
    await pumpCosmo(tester, dark: false, messages: conversation);
    await capture(tester, '2l-cosmo-conversation-light');
  });

  testWidgets('the button language on an ordinary screen, light',
      (tester) async {
    await pumpShellScreen(tester, dark: false);
    await capture(tester, '4l-buttons-light');
  });
}
