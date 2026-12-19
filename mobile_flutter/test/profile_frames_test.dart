// Profile (Phase 3, Slice C) capture frames: 390×844 and 360-wide,
// light and dark, frame picker sheet, badge sheet, textScale 1.3 and
// reduced motion.
//
// PNGs land in `$QS_SHOT_DIR` (default `/tmp/qs_slice_c`). Captures are a
// review harness, not pixel assertions — layout exceptions still fail.
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quizspace_mobile/design/qs_fonts.dart';
import 'package:quizspace_mobile/design/qs_tokens.dart';
import 'package:quizspace_mobile/design/qs_widgets.dart';
import 'package:quizspace_mobile/models/profile_models.dart';
import 'package:quizspace_mobile/models/reward_models.dart';
import 'package:quizspace_mobile/screens/profile_screen.dart';
import 'package:quizspace_mobile/widgets/badge_detail_sheet.dart';

ProfileModel _me() => const ProfileModel(
      id: 'me',
      name: 'يوسف بدوي',
      customId: 'youssef',
      bio: 'طالب طب بيطري، بحب الاختبارات القصيرة اللي تخلص في دقيقة وتعلّمك حاجة جديدة.',
      location: 'كفر الشيخ',
      photoUrl: '',
      activeFrameId: 'frame_royal_emerald',
      isPremium: false,
      isFounder: true,
      isAdmin: true,
      xp: 2450,
      createdQuizzes: [
        QuizModel(id: 'q1', title: 'تشريح مقارن'),
        QuizModel(id: 'q2', title: 'فسيولوجي'),
        QuizModel(id: 'q3', title: 'كيمياء حيوية'),
      ],
      completions: [
        CompletionModel(score: 8, totalQuestions: 10),
        CompletionModel(score: 10, totalQuestions: 10),
        CompletionModel(score: 7, totalQuestions: 10),
        CompletionModel(score: 9, totalQuestions: 10),
      ],
    );

StoreItem _frame(String id, String nameAr,
        {bool owned = false, int priceCoins = 0}) =>
    StoreItem(
      id: id,
      type: 'frame',
      name: id,
      nameAr: nameAr,
      description: '',
      descriptionAr: '',
      pricePoints: 0,
      priceCoins: priceCoins,
      priceEgp: 0,
      minPlan: 'free',
      featured: false,
      imageUrl: null,
      owned: owned,
    );

void main() {
  final outputDir =
      Directory(Platform.environment['QS_SHOT_DIR'] ?? '/tmp/qs_slice_c');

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

  Widget app(
    Widget child, {
    bool dark = false,
    double textScale = 1,
    bool reduced = false,
  }) {
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: dark ? QsTheme.dark() : QsTheme.light(),
      home: Builder(
        builder: (context) => MediaQuery(
          data: MediaQuery.of(context).copyWith(
            textScaler: TextScaler.linear(textScale),
            disableAnimations: reduced,
          ),
          child: Directionality(
            textDirection: TextDirection.rtl,
            child: Scaffold(
              backgroundColor: context.qs.paper,
              body: RepaintBoundary(child: child),
            ),
          ),
        ),
      ),
    );
  }

  ProfileView profileView() => ProfileView(
        profile: _me(),
        loading: false,
        errorMessage: null,
        onRefresh: () async {},
        onEdit: () {},
        onEditAvatar: () {},
        onEditCover: () {},
        onEditFrame: () {},
        onSignOut: () async {},
        onAnalytics: () {},
        onSettings: () {},
        onAdmin: () {},
        onPermissions: () {},
      );

  Future<void> pumpShot(
    WidgetTester tester,
    Widget child, {
    double width = 390,
    double height = 844,
  }) async {
    tester.view.physicalSize = Size(width * 2, height * 2);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(child);
    await tester.runAsync(() async {
      final context = tester.element(find.byType(MaterialApp));
      for (final asset in [
        'assets/frames/frame-royal-emerald-transparent.webp',
        'assets/frames/frame-ice-dragon-transparent.webp',
        'assets/frames/frame-wolf-guardian-transparent.webp',
        'assets/frames/frame-sea-crown-transparent.webp',
        'assets/frames/frame-rose-thorn-transparent.webp',
        'assets/frames/frame-stone-moon-transparent.webp',
        'assets/badges/badge-ac1.webp',
        'assets/badges/badge-ac2.webp',
        'assets/badges/badge-ac3.webp',
        'assets/badges/badge-ac4.webp',
        'assets/badges/badge-ac5.webp',
      ]) {
        await precacheImage(AssetImage(asset), context);
      }
    });
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 900));
    await tester.pump(const Duration(milliseconds: 400));
  }

  Future<void> capture(WidgetTester tester, String name) async {
    await tester.runAsync(() async {
      final boundary = tester.renderObject(find.byType(RepaintBoundary).first)
          as RenderRepaintBoundary;
      final image = await boundary.toImage(pixelRatio: 2);
      final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
      File('${outputDir.path}/$name.png')
          .writeAsBytesSync(bytes!.buffer.asUint8List());
      image.dispose();
    });
  }

  testWidgets('profile 390 light', (tester) async {
    await pumpShot(tester, app(profileView()));
    await capture(tester, 'profile-390-light');
  });

  testWidgets('profile 390 dark', (tester) async {
    await pumpShot(tester, app(profileView(), dark: true));
    await capture(tester, 'profile-390-dark');
  });

  testWidgets('profile 360 light', (tester) async {
    await pumpShot(tester, app(profileView()), width: 360, height: 800);
    await capture(tester, 'profile-360-light');
  });

  testWidgets('profile 360 dark', (tester) async {
    await pumpShot(tester, app(profileView(), dark: true),
        width: 360, height: 800);
    await capture(tester, 'profile-360-dark');
  });

  testWidgets('profile textScale 1.3', (tester) async {
    await pumpShot(tester, app(profileView(), textScale: 1.3));
    await capture(tester, 'profile-390-textscale13');
  });

  testWidgets('profile reduced motion', (tester) async {
    await pumpShot(tester, app(profileView(), reduced: true));
    await capture(tester, 'profile-390-reduced-motion');
  });

  testWidgets('frame picker sheet', (tester) async {
    await pumpShot(
      tester,
      app(
        Align(
          alignment: Alignment.bottomCenter,
          child: QsSheetSurface(
            child: ProfileFramePickerSheet(
              profile: _me(),
              loadFrames: () async => [
                _frame('frame_royal_emerald', 'الزمرد الملكي', owned: true),
                _frame('frame_ice_dragon', 'تنين الجليد', owned: true),
                _frame('frame_wolf_guardian', 'حارس الذئب', priceCoins: 300),
                _frame('frame_sea_crown', 'تاج البحر', priceCoins: 500),
                _frame('frame_rose_thorn', 'شوكة الورد', owned: true),
                _frame('frame_stone_moon', 'قمر الحجر', priceCoins: 150),
              ],
              onEquip: (_) async {},
              onUnequip: () async {},
              onOpenStore: () {},
            ),
          ),
        ),
      ),
    );
    await capture(tester, 'frame-picker-390-light');
  });

  testWidgets('badge sheet', (tester) async {
    final badge = buildProfileBadges(_me())[3];
    await pumpShot(
      tester,
      app(
        Align(
          alignment: Alignment.bottomCenter,
          child: QsSheetSurface(child: BadgeDetailSheet(badge: badge)),
        ),
        dark: true,
      ),
    );
    await capture(tester, 'badge-sheet-390-dark');
  });
}
