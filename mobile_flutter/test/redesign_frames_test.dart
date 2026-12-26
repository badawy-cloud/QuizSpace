// The pages he called badly laid out (Youssef, 2026-12-27): the create-quiz
// wizard and the home screen with the redesigned bottom bar.
//
// A capture tool, not a test. PNGs land in `$QS_SHOT_DIR`.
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
import 'package:quizspace_mobile/models/profile_models.dart';
import 'package:quizspace_mobile/models/reward_models.dart';
import 'package:quizspace_mobile/screens/native_app_shell.dart';
import 'package:quizspace_mobile/screens/quiz_creator_screen.dart';
import 'package:shared_preferences/shared_preferences.dart';

const Key _shotKey = Key('redesign-frame');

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
      Directory(Platform.environment['QS_SHOT_DIR'] ?? '/tmp/qs_redesign');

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

  Future<void> pumpShell(WidgetTester tester,
      {required bool dark, required String tab}) async {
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
    // The header's logo and the avatar's frame are images: without this the
    // logo's box photographs empty and the bar looks like it carries a blank
    // placeholder (main caught exactly that in the first set).
    await tester.runAsync(() async {
      final context = tester.element(find.byType(MaterialApp));
      final logo = AssetImage(dark
          ? 'assets/quizspace-logo-dark.webp'
          : 'assets/quizspace-logo.webp');
      await precacheImage(logo, context);
      // QsLogo asks for a resized decode, which is a different cache key
      // from the plain asset: without this the header's logo box photographs
      // empty and reads as a blank placeholder.
      await precacheImage(
          ResizeImage(logo, width: (40 * tester.view.devicePixelRatio).ceil()),
          context);
      await precacheImage(
        const AssetImage(
            'assets/frames/frame-royal-emerald-transparent.webp'),
        context,
      );
    });
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 900));
    await tester.pump(const Duration(milliseconds: 500));
  }

  Finder homeScrollable() => find
      .descendant(
          of: find.byType(NativeAppShell), matching: find.byType(Scrollable))
      .first;

  testWidgets('the create page, dark', (tester) async {
    await pumpShell(tester, dark: true, tab: 'create');
    // The step's scroll region ends above the pinned strip, not behind it:
    // the last line of the viewport is clipped at the strip's top edge.
    final list = find
        .descendant(
            of: find.byType(QuizCreatorScreen), matching: find.byType(ListView))
        .first;
    final next = find.text('التالي');
    expect(tester.getRect(list).bottom,
        lessThanOrEqualTo(tester.getRect(next).top),
        reason: 'the form scrolls to the strip, not under it');
    await capture(tester, '1-create-dark');
  });

  testWidgets('the create page, light', (tester) async {
    await pumpShell(tester, dark: false, tab: 'create');
    await capture(tester, '1l-create-light');
  });

  testWidgets('home with the new bar, dark', (tester) async {
    await pumpShell(tester, dark: true, tab: 'landing');
    await tester.drag(homeScrollable(), const Offset(0, -120));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await capture(tester, '2-home-dark');
  });

  testWidgets('home with the new bar, light', (tester) async {
    await pumpShell(tester, dark: false, tab: 'landing');
    await tester.drag(homeScrollable(), const Offset(0, -120));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await capture(tester, '2l-home-light');
  });
}
