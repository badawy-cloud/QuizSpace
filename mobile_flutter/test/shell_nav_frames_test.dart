// Shell navigation (Phase 3, Slice B): hybrid bottom bar + grouped
// drawer + contextual top bar, tested on the real shell with a stub
// repository, plus capture frames at 390×844 and 360-wide, light and
// dark, textScale 1.3 and reduced motion.
//
// PNGs land in `$QS_SHOT_DIR` (default `/tmp/qs_slice_b`). Captures are a
// review harness, not pixel assertions — layout exceptions still fail.
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quizspace_mobile/arcade/secret_word_progress.dart';
import 'package:quizspace_mobile/data/quizspace_repository.dart';
import 'package:quizspace_mobile/design/qs_fonts.dart';
import 'package:quizspace_mobile/design/qs_tokens.dart';
import 'package:quizspace_mobile/design/qs_widgets.dart';
import 'package:quizspace_mobile/design/theme_pref.dart';
import 'package:quizspace_mobile/models/profile_models.dart';
import 'package:quizspace_mobile/models/reward_models.dart';
import 'package:quizspace_mobile/screens/arcade_screen.dart';
import 'package:quizspace_mobile/screens/categories_screen.dart';
import 'package:quizspace_mobile/screens/cosmo_screen.dart';
import 'package:quizspace_mobile/screens/home_screen.dart';
import 'package:quizspace_mobile/screens/native_app_shell.dart';
import 'package:quizspace_mobile/screens/notifications_screen.dart';
import 'package:quizspace_mobile/screens/profile_screen.dart';
import 'package:quizspace_mobile/widgets/nav_drawer.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Stub extends QuizSpaceRepository {
  _Stub({this.admin = false})
      : super(
            supabaseUrl: 'https://offline.invalid', supabaseAnonKey: 'offline');

  final bool admin;
  bool signedOut = false;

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
        isAdmin: admin,
        xp: 2450,
        createdQuizzes: const [
          QuizModel(
            id: 'mine',
            title: 'اختباري في التاريخ',
            description: '',
            category: 'تاريخ',
            totalPlays: 8,
            averageRating: 4.0,
            questionsCount: 6,
            timeLimit: 0,
          ),
        ],
        completions: const [],
      );

  @override
  Future<RewardBalance> loadRewardBalance() async =>
      const RewardBalance(stars: 3, coins: 340);

  @override
  Future<List<QuizModel>> loadPublicQuizzes(
          {String search = '',
          String category = '',
          String tag = '',
          int limit = 20,
          int offset = 0}) async =>
      const [
        QuizModel(
          id: 's1',
          title: 'مقدمة في الفيزياء',
          description: 'عشر أسئلة قصيرة عن الفيزياء.',
          category: 'علوم',
          totalPlays: 12,
          averageRating: 4.4,
          questionsCount: 10,
          timeLimit: 5,
        ),
        QuizModel(
          id: 's2',
          title: 'قوانين نيوتن',
          description: 'عشر أسئلة قصيرة عن الحركة.',
          category: 'علوم',
          totalPlays: 9,
          averageRating: 4.2,
          questionsCount: 10,
          timeLimit: 5,
        ),
      ];

  @override
  Future<GameProgress?> loadGameProgress(String game) async =>
      GameProgress(game: game, clearedLevels: 2, stars: 5, totalStars: 15);

  @override
  Future<SecretWordProgress?> loadSecretWordProgress() async =>
      const SecretWordProgress(cleared: {1: 3});

  @override
  Future<void> signOut() async => signedOut = true;
}

/// The top row's screen name. It is a semantic label now, not a drawn
/// title (Youssef, 2026-12-27): the name lives in the content or in the
/// open bottom destination, so the contract is what the row announces.
String headerName(WidgetTester tester) =>
    tester.widget<QsHeaderBar>(find.byType(QsHeaderBar)).title;

void main() {
  final outputDir =
      Directory(Platform.environment['QS_SHOT_DIR'] ?? '/tmp/qs_slice_b');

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

  /// Badge medallion art, so a capture can warm it at its resized key.
  final badgeAssets = <String>[
    for (final f in Directory('assets/badges').listSync().whereType<File>())
      f.path,
  ];

  // Home reads the device's copy of the profile before the server, so
  // the plugin has to answer here or the skeleton never lifts.
  setUp(() => SharedPreferences.setMockInitialValues({}));

  Widget app({
    required _Stub stub,
    ThemePref? pref,
    bool dark = false,
    String? initialTab,
    double textScale = 1,
    bool reduced = false,
  }) {
    return ThemeScope(
      notifier: pref ?? ThemePref.memory(),
      child: MaterialApp(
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
              child: NativeAppShell(repository: stub, initialTab: initialTab),
            ),
          ),
        ),
      ),
    );
  }

  Future<void> pumpShell(WidgetTester tester, Widget child,
      {double width = 390, double height = 844}) async {
    tester.view.physicalSize = Size(width * 2, height * 2);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(child);
    await tester.runAsync(() async {
      final context = tester.element(find.byType(MaterialApp));
      await precacheImage(
          const AssetImage('assets/quizspace-logo.webp'), context);
      await precacheImage(
          const AssetImage('assets/quizspace-logo-dark.webp'), context);
      await precacheImage(
        const AssetImage('assets/frames/frame-royal-emerald-transparent.webp'),
        context,
      );
    });
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 900));
    await tester.pump(const Duration(milliseconds: 400));
  }

  Future<void> capture(WidgetTester tester, String name) async {
    // Widgets ask for their art at a resized key (cacheWidth), which the
    // plain precache in pumpShell does not cover. Without this the avatar
    // frame, the badge medallions and the logo are still decoding when the
    // frame is taken and come out blank (2026-12-27).
    await tester.runAsync(() async {
      final ctx = tester.element(find.byType(MaterialApp));
      for (var w = 100; w <= 240; w++) {
        await precacheImage(
          ResizeImage(
              const AssetImage(
                  'assets/frames/frame-royal-emerald-transparent.webp'),
              width: w),
          ctx,
        );
      }
      for (final asset in badgeAssets) {
        for (var w = 80; w <= 88; w++) {
          await precacheImage(ResizeImage(AssetImage(asset), width: w), ctx);
        }
      }
      for (final logo in [
        'assets/quizspace-logo.webp',
        'assets/quizspace-logo-dark.webp',
      ]) {
        for (var w = 56; w <= 64; w++) {
          await precacheImage(ResizeImage(AssetImage(logo), width: w), ctx);
        }
      }
    });
    await tester.pump();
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

  Future<void> openDrawer(WidgetTester tester) async {
    await tester.tap(find.bySemanticsLabel('القائمة'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));
    await tester.pump(const Duration(milliseconds: 400));
  }

  group('drawer structure', () {
    testWidgets('every destination exactly once, حسابي in the حساب group',
        (tester) async {
      await pumpShell(tester, app(stub: _Stub(admin: true)));
      await openDrawer(tester);

      final drawer = tester.widget<QsNavDrawer>(find.byType(QsNavDrawer));
      final ids = [
        for (final group in drawer.groups)
          for (final d in group.destinations) d.id,
      ];
      expect(ids.length, 29);
      expect(ids.toSet().length, 29, reason: 'no destination twice');
      expect(
          ids,
          containsAll([
            'study-hub',
            'bookmarks',
            'classrooms',
            'community',
            'messages',
            'notifications',
            'daily-tasks',
            'offers',
            'billing',
            'mock-exam',
            'knowledge-duel'
          ]));
      expect(
        [for (final g in drawer.groups) g.label],
        ['تعلّم', 'تواصل', 'تقدّمي', 'أدوات', 'حساب', 'الإدارة'],
      );
      final account = drawer.groups.firstWhere((g) => g.label == 'حساب');
      expect([for (final d in account.destinations) d.id],
          ['notifications', 'profile', 'customization', 'settings', 'support']);
      expect(
        account.destinations[1].label,
        'حسابي',
        reason: 'the missing drawer item is back, under its own name',
      );
      final admin = drawer.groups.last.destinations.single;
      expect(admin.id, 'admin');
      expect(admin.stamped, isTrue);

      // The profile header is the account, not a logo and «القائمة».
      expect(find.text('يوسف بدوي'), findsOneWidget);
      expect(find.text('القائمة'), findsNothing);
      expect(find.text('Quiz Space'), findsNothing);
    });

    testWidgets('admin row hidden for non-admins', (tester) async {
      await pumpShell(tester, app(stub: _Stub()));
      await openDrawer(tester);
      final drawer = tester.widget<QsNavDrawer>(find.byType(QsNavDrawer));
      final ids = [
        for (final group in drawer.groups)
          for (final d in group.destinations) d.id,
      ];
      expect(ids.length, 28);
      expect(ids, isNot(contains('admin')));
      expect(find.text('لوحة الإدارة'), findsNothing);
    });

    testWidgets('drawer row selects its tab and closes', (tester) async {
      await pumpShell(tester, app(stub: _Stub()));
      await openDrawer(tester);
      await tester.tap(find.descendant(
        of: find.byType(QsNavDrawer),
        matching: find.text('التصنيفات'),
      ));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 600));
      // The row follows the same selected state, as its announced name.
      expect(headerName(tester), 'التصنيفات');
      // التصنيفات is not a main destination: the bar leaves entirely,
      // with no reserved strip under the page.
      expect(find.byType(QsBottomBar), findsNothing);
      expect(tester.getRect(find.byType(CategoriesScreen)).bottom, 844);
    });
  });

  group('bottom bar', () {
    testWidgets('four destinations, tap selects, the open one names itself',
        (tester) async {
      // The bar is icons only since the redesign (Youssef, 2026-12-27), so a
      // destination is found by the name it announces; the open one is the
      // only one that also shows a word, inside its pill.
      final semantics = tester.ensureSemantics();
      await pumpShell(tester, app(stub: _Stub()));
      final bar = find.byType(QsBottomBar);
      for (final label in [
        'الرئيسية',
        'استكشاف',
        'المكافآت والألعاب',
        'حسابي'
      ]) {
        expect(
          find.descendant(of: bar, matching: find.bySemanticsLabel(label)),
          findsWidgets,
          reason: '$label is announced, even with no word on screen',
        );
      }
      expect(tester.widget<QsBottomBar>(bar).selectedIndex, 0);
      expect(find.descendant(of: bar, matching: find.text('الرئيسية')),
          findsOneWidget,
          reason: 'the open destination names itself inside its pill');
      expect(find.descendant(of: bar, matching: find.text('استكشاف')),
          findsNothing,
          reason: 'the others stay quiet');

      await tester.tap(
          find.descendant(of: bar, matching: find.bySemanticsLabel('استكشاف')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 600));
      expect(tester.widget<QsBottomBar>(bar).selectedIndex, 1);
      expect(headerName(tester), 'استكشاف');

      await tester.tap(
          find.descendant(of: bar, matching: find.bySemanticsLabel('حسابي')));
      semantics.dispose();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 600));
      expect(tester.widget<QsBottomBar>(bar).selectedIndex, 3);
    });

    testWidgets('centre «+» goes straight to creating a quiz', (tester) async {
      await pumpShell(tester, app(stub: _Stub()));
      final bar = find.byType(QsBottomBar);
      final centre = find.descendant(
        of: bar,
        matching: find.bySemanticsLabel('إنشاء اختبار'),
      );
      expect(centre, findsOneWidget);
      expect(
        find.descendant(of: bar, matching: find.byIcon(Icons.add_rounded)),
        findsOneWidget,
      );
      // The disc sits in the middle of the bar, raised above its edge.
      final barRect = tester.getRect(bar);
      final centreRect = tester.getRect(centre);
      expect((centreRect.center.dx - barRect.center.dx).abs(), lessThan(2));
      expect(centreRect.top, lessThan(barRect.top + 24));

      await tester.tap(centre);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 600));
      expect(headerName(tester), 'إنشاء اختبار');
      final updated = tester.widget<QsBottomBar>(bar);
      expect(updated.centreActive, isTrue);
      // Create is not a bar destination: no pill stays lit.
      expect(updated.selectedIndex, -1);
    });

    // The bar stands only on the main destinations: its four tabs plus
    // create, the centre «+»'s page.
    for (final tab in ['landing', 'explore', 'rewards', 'profile', 'create']) {
      testWidgets('bar stands on $tab', (tester) async {
        await pumpShell(tester, app(stub: _Stub(), initialTab: tab));
        expect(find.byType(QsBottomBar), findsOneWidget);
      });
    }

    // Every other tab gets the full height: no bar in the tree and no
    // reserved strip under the page. Cosmo is named because its
    // composer anchors to the bottom edge.
    for (final tab in ['categories', 'aichat', 'whiteboard', 'notifications']) {
      testWidgets('no bar and no strip on $tab', (tester) async {
        await pumpShell(tester, app(stub: _Stub(), initialTab: tab));
        expect(find.byType(QsBottomBar), findsNothing);
      });
    }

    testWidgets('Cosmo reaches the bottom edge, no reserved strip',
        (tester) async {
      await pumpShell(tester, app(stub: _Stub(), initialTab: 'aichat'));
      expect(find.byType(QsBottomBar), findsNothing);
      expect(tester.getRect(find.byType(CosmoScreen)).bottom, 844);
    });

    testWidgets('on a main tab the bar floats, reserving no strip',
        (tester) async {
      await pumpShell(tester, app(stub: _Stub()));
      expect(find.byType(QsBottomBar), findsOneWidget);
      // The page takes the full height under the floating bar. The old
      // reserved strip stayed behind as an empty beige band whenever
      // the bar hid on scroll (creator 2026-12-19, profile 2026-12-20).
      expect(tester.getRect(find.byType(HomeScreen)).bottom, 844);
    });

    testWidgets('profile reaches the bottom edge, no beige strip',
        (tester) async {
      await pumpShell(tester, app(stub: _Stub(), initialTab: 'profile'));
      expect(find.byType(QsBottomBar), findsOneWidget);
      expect(tester.getRect(find.byType(ProfileScreen)).bottom, 844);
    });

    testWidgets('drawer open hides the bar, closing brings it back',
        (tester) async {
      await pumpShell(tester, app(stub: _Stub()));
      expect(find.byType(QsBottomBar), findsOneWidget);

      await openDrawer(tester);
      expect(find.byType(QsBottomBar), findsNothing,
          reason: 'nothing of the bar peeks past the drawer scrim');

      // RTL: the drawer sits at the right, so the scrim is on the left.
      await tester.tapAt(const Offset(20, 422));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 600));
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.byType(QsBottomBar), findsOneWidget);
    });

    testWidgets('hides on scroll-down, returns on scroll-up', (tester) async {
      // The arcade lobby: home with stub data barely scrolls (max ~80px),
      // below the hide threshold by design.
      await pumpShell(tester, app(stub: _Stub(), initialTab: 'rewards'));
      bool visible() =>
          tester.widget<QsBottomBar>(find.byType(QsBottomBar)).visible;
      expect(visible(), isTrue);
      final scrollable = find.descendant(
          of: find.byType(ArcadeScreen), matching: find.byType(Scrollable));
      for (var i = 0; i < 4 && visible(); i++) {
        await tester.drag(scrollable, const Offset(0, -320));
        await tester.pump(const Duration(milliseconds: 350));
      }
      expect(visible(), isFalse, reason: 'scroll-down hides the bar');
      for (var i = 0; i < 4 && !visible(); i++) {
        await tester.drag(scrollable, const Offset(0, 320));
        await tester.pump(const Duration(milliseconds: 350));
      }
      expect(visible(), isTrue, reason: 'scroll-up brings it back');
    });

    testWidgets('reduced motion keeps the bar static', (tester) async {
      await pumpShell(
          tester, app(stub: _Stub(), reduced: true, initialTab: 'rewards'));
      final scrollable = find.descendant(
          of: find.byType(ArcadeScreen), matching: find.byType(Scrollable));
      for (var i = 0; i < 3; i++) {
        await tester.drag(scrollable, const Offset(0, -320));
        await tester.pump(const Duration(milliseconds: 200));
      }
      expect(
        tester.widget<QsBottomBar>(find.byType(QsBottomBar)).visible,
        isTrue,
      );
    });
  });

  group('header', () {
    testWidgets('bell opens the inbox, no eyebrow, no mark in the row',
        (tester) async {
      await pumpShell(tester, app(stub: _Stub()));
      // The bell stands now that a real inbox stands behind it.
      expect(find.byIcon(Icons.notifications_none_rounded), findsOneWidget);
      expect(find.text('Quiz Space'), findsNothing);
      // The brand mark left the row with the title (2026-12-27): it was
      // never a door, only the mark on home.
      expect(
        find.descendant(
            of: find.byType(QsHeaderBar), matching: find.byType(QsLogo)),
        findsNothing,
      );
      expect(headerName(tester), 'الرئيسية');

      await tester.tap(find.descendant(
          of: find.byType(QsBottomBar),
          matching: find.bySemanticsLabel('استكشاف')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 600));
      expect(headerName(tester), 'استكشاف');

      // The bell really opens the inbox, and it opens it as a panel over
      // the page the member is on, not as a destination of its own
      // (Youssef, 2026-12-26). The stub has no inbox behind it, so the
      // panel answers with the screen's honest error state.
      await tester.tap(find.bySemanticsLabel('الإشعارات'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 600));
      expect(find.byType(NotificationsScreen), findsOneWidget,
          reason: 'the bell must open the inbox');
      expect(
        find.descendant(
            of: find.byType(QsHeaderBar), matching: find.text('الإشعارات')),
        findsNothing,
        reason: 'the inbox is a panel; the header keeps the page title',
      );
    });

    testWidgets('create action on اختباراتي really opens create',
        (tester) async {
      await pumpShell(tester, app(stub: _Stub(), initialTab: 'my-quizzes'));
      final action = find.descendant(
        of: find.byType(QsHeaderBar),
        matching: find.bySemanticsLabel('إنشاء اختبار'),
      );
      expect(action, findsOneWidget);
      await tester.tap(action);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 600));
      expect(headerName(tester), 'إنشاء اختبار');
    });
  });

  group('drawer footer', () {
    testWidgets('theme toggle offers فاتح/داكن/النظام and writes the pref',
        (tester) async {
      final pref = ThemePref.memory();
      await pumpShell(tester, app(stub: _Stub(), pref: pref));
      await openDrawer(tester);
      expect(pref.mode, ThemeMode.light,
          reason: 'new installs start on the light sheet');

      await tester.tap(find.text('داكن'));
      await tester.pump();
      expect(pref.mode, ThemeMode.dark);

      await tester.tap(find.text('فاتح'));
      await tester.pump();
      expect(pref.mode, ThemeMode.light);

      await tester.tap(find.text('النظام'));
      await tester.pump();
      expect(pref.mode, ThemeMode.system);
    });

    testWidgets('sign out is wired to the repository', (tester) async {
      final stub = _Stub();
      await pumpShell(tester, app(stub: stub));
      await openDrawer(tester);
      await tester.tap(find.text('تسجيل الخروج'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(stub.signedOut, isTrue);
    });
  });

  group('captures', () {
    Future<void> shot(
      WidgetTester tester,
      String name, {
      bool dark = false,
      double width = 390,
      String? initialTab,
      double textScale = 1,
      bool reduced = false,
      bool drawer = false,
      bool drawerToBottom = false,
      bool pageScroll = false,
    }) async {
      await pumpShell(
        tester,
        RepaintBoundary(
          child: app(
            stub: _Stub(admin: true),
            dark: dark,
            initialTab: initialTab,
            textScale: textScale,
            reduced: reduced,
          ),
        ),
        width: width,
      );
      if (drawer) await openDrawer(tester);
      if (drawerToBottom) {
        final list = find
            .descendant(
                of: find.byType(QsNavDrawer), matching: find.byType(Scrollable))
            .last;
        for (var i = 0; i < 3; i++) {
          await tester.drag(list, const Offset(0, -420));
          await tester.pump(const Duration(milliseconds: 350));
        }
      }
      if (pageScroll) {
        final scrollable = find.byType(Scrollable).hitTestable().first;
        for (var i = 0; i < 3; i++) {
          await tester.drag(scrollable, const Offset(0, -420));
          await tester.pump(const Duration(milliseconds: 350));
        }
        await tester.pump(const Duration(milliseconds: 400));
      }
      await capture(tester, name);
    }

    testWidgets('shell home 390 light', (tester) async {
      await shot(tester, 'shell-home-390-light');
    });
    testWidgets('shell home 390 dark', (tester) async {
      await shot(tester, 'shell-home-390-dark', dark: true);
    });
    testWidgets('shell home 360 light', (tester) async {
      await shot(tester, 'shell-home-360-light', width: 360);
    });
    testWidgets('shell drawer 390 light', (tester) async {
      await shot(tester, 'shell-drawer-390-light', drawer: true);
    });
    testWidgets('shell drawer 390 dark', (tester) async {
      await shot(tester, 'shell-drawer-390-dark', dark: true, drawer: true);
    });
    testWidgets('shell drawer 360 light', (tester) async {
      await shot(tester, 'shell-drawer-360-light', width: 360, drawer: true);
    });
    testWidgets('shell drawer 390 textScale 1.3', (tester) async {
      await shot(tester, 'shell-drawer-390-text13',
          textScale: 1.3, drawer: true);
    });
    testWidgets('shell drawer 390 reduced motion', (tester) async {
      await shot(tester, 'shell-drawer-390-reduced',
          reduced: true, drawer: true);
    });
    testWidgets('shell rewards selected 390 light', (tester) async {
      await shot(tester, 'shell-rewards-390-light', initialTab: 'rewards');
    });
    testWidgets('shell drawer bottom 390 light', (tester) async {
      await shot(tester, 'shell-drawer-bottom-390-light',
          drawer: true, drawerToBottom: true);
    });
    testWidgets('shell home scrolled 390 light', (tester) async {
      await shot(tester, 'shell-home-scrolled-390-light', pageScroll: true);
    });
    testWidgets('shell home scrolled 390 dark', (tester) async {
      await shot(tester, 'shell-home-scrolled-390-dark',
          dark: true, pageScroll: true);
    });
    testWidgets('shell profile 390 light', (tester) async {
      await shot(tester, 'shell-profile-390-light', initialTab: 'profile');
    });
    testWidgets('shell profile scrolled 390 light', (tester) async {
      await shot(tester, 'shell-profile-scrolled-390-light',
          initialTab: 'profile', pageScroll: true);
    });
    testWidgets('shell profile scrolled 390 dark', (tester) async {
      await shot(tester, 'shell-profile-scrolled-390-dark',
          initialTab: 'profile', dark: true, pageScroll: true);
    });
    testWidgets('shell profile 390 dark', (tester) async {
      await shot(tester, 'shell-profile-390-dark',
          initialTab: 'profile', dark: true);
    });
    testWidgets('shell no bottom selection 390 dark', (tester) async {
      await shot(tester, 'shell-categories-390-dark',
          dark: true, initialTab: 'categories');
    });
  });
}
