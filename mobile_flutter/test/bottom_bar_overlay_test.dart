// The floating bottom bar stands *over* the page, never in a reserved
// strip: on every bar destination the page runs to the bottom edge, so
// cards pass behind the pill and show around it, and the last card can
// be scrolled fully clear of it on a phone whose gesture/navigation
// inset is taller than the one the clearance was measured against.
//
// Youssef, 2026-12-20 07:30: «إللي تحت دي لما بنزل بتختفي و ده الطبيعي
// بس تحتها خلفيه بنفس لون الشاشه مش عاوز الخلفيه دي».
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quizspace_mobile/data/quizspace_repository.dart';
import 'package:quizspace_mobile/design/qs_fonts.dart';
import 'package:quizspace_mobile/design/qs_tokens.dart';
import 'package:quizspace_mobile/design/qs_widgets.dart';
import 'package:quizspace_mobile/design/theme_pref.dart';
import 'package:quizspace_mobile/models/profile_models.dart';
import 'package:quizspace_mobile/models/reward_models.dart';
import 'package:quizspace_mobile/screens/home_screen.dart';
import 'package:quizspace_mobile/screens/native_app_shell.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// A phone with a gesture bar: the bar stands on that inset.
const _gestureInset = 24.0;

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
        xp: 112571,
        // Enough of the member's own quizzes that home really scrolls:
        // the clearance can only be checked on a list that overflows.
        createdQuizzes: List.generate(
          10,
          (i) => QuizModel(
            id: 'mine-$i',
            title: 'Management midterm bank ${i + 1}',
            description: '',
            category: 'عام',
            totalPlays: 8 - i,
            averageRating: 4.0,
            questionsCount: 6,
            timeLimit: 0,
          ),
        ),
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
            title: 'Saved Question Bank Sections',
            description: 'عشر أسئلة قصيرة عن الفيزياء.',
            category: 'عام',
            totalPlays: 12,
            averageRating: 4.4,
            questionsCount: 10,
            timeLimit: 5),
        QuizModel(
            id: 's2',
            title: 'Management midterm bank',
            description: 'عشر أسئلة قصيرة عن الحركة.',
            category: 'عام',
            totalPlays: 9,
            averageRating: 4.2,
            questionsCount: 10,
            timeLimit: 5),
        QuizModel(
            id: 's3',
            title: 'Physics unit three',
            description: 'عشر أسئلة قصيرة.',
            category: 'علوم',
            totalPlays: 5,
            averageRating: 4.0,
            questionsCount: 10,
            timeLimit: 5),
        QuizModel(
            id: 's4',
            title: 'Arabic grammar drill',
            description: 'عشر أسئلة قصيرة.',
            category: 'لغة',
            totalPlays: 3,
            averageRating: 3.8,
            questionsCount: 10,
            timeLimit: 5),
        QuizModel(
            id: 's5',
            title: 'Chemistry revision',
            description: 'عشر أسئلة قصيرة.',
            category: 'علوم',
            totalPlays: 2,
            averageRating: 3.6,
            questionsCount: 10,
            timeLimit: 5),
        QuizModel(
            id: 's6',
            title: 'Biology cells',
            description: 'عشر أسئلة قصيرة.',
            category: 'علوم',
            totalPlays: 1,
            averageRating: 3.4,
            questionsCount: 10,
            timeLimit: 5),
      ];
}

void main() {
  final outputDir =
      Directory(Platform.environment['QS_SHOT_DIR'] ?? '/tmp/qs_bottom_bar');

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
              Future.value(ByteData.view(Uint8List.fromList(bytes).buffer)));
        await icons.load();
      }
    }
    if (!outputDir.existsSync()) outputDir.createSync(recursive: true);
  });

  setUp(() => SharedPreferences.setMockInitialValues({}));

  Widget app({double inset = _gestureInset, bool dark = false}) {
    return ThemeScope(
      notifier: ThemePref.memory(),
      child: MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: dark ? QsTheme.dark() : QsTheme.light(),
        home: Builder(
          builder: (context) => MediaQuery(
            data: MediaQuery.of(context).copyWith(
              padding: EdgeInsets.only(bottom: inset),
              viewPadding: EdgeInsets.only(bottom: inset),
            ),
            child: Directionality(
              textDirection: TextDirection.rtl,
              child: NativeAppShell(repository: _Stub()),
            ),
          ),
        ),
      ),
    );
  }

  Future<void> pumpShell(WidgetTester tester, Widget child) async {
    tester.view.physicalSize = const Size(780, 1688);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(child);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 900));
    await tester.pump(const Duration(milliseconds: 400));
  }

  Finder homeScrollable() => find
      .descendant(of: find.byType(HomeScreen), matching: find.byType(Scrollable))
      .first;

  /// To the real end: a lazy list grows its estimate as rows build, so
  /// one jump lands short - jump again until the extent stops growing.
  Future<void> scrollToEnd(WidgetTester tester) async {
    final position = tester.state<ScrollableState>(homeScrollable()).position;
    var previous = -1.0;
    for (var i = 0; i < 12 && position.maxScrollExtent != previous; i++) {
      previous = position.maxScrollExtent;
      position.jumpTo(previous);
      await tester.pump();
    }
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

  testWidgets('the page runs under the bar: no strip of its own',
      (tester) async {
    await pumpShell(tester, app());
    expect(find.byType(QsBottomBar), findsOneWidget);
    // Both the page and its scrolling viewport reach the bottom edge, so
    // cards paint behind the pill instead of stopping above a band.
    expect(tester.getRect(find.byType(HomeScreen)).bottom, 844);
    expect(tester.getRect(homeScrollable()).bottom, 844);
  });

  testWidgets('cards pass behind the pill and show around it', (tester) async {
    await pumpShell(tester, app());
    // A short scroll keeps the bar up (it only leaves past 140px) while
    // the list slides under it.
    await tester.drag(homeScrollable(), const Offset(0, -120));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    final bar = tester.getRect(find.byType(QsBottomBar));
    final behind = tester
        .widgetList<QsQuizCard>(find.byType(QsQuizCard))
        .isNotEmpty
        ? tester.getRect(find.byType(QsQuizCard).last)
        : null;
    expect(behind, isNotNull);
    // The card's box overlaps the bar's, i.e. it really is under it.
    expect(behind!.top < bar.bottom && behind.bottom > bar.top, isTrue,
        reason: 'a card must be under the floating bar, not above it');
  });

  for (final inset in [24.0, 48.0]) {
    testWidgets('the last card clears the pill (inset $inset)', (tester) async {
      await pumpShell(tester, app(inset: inset));
      await scrollToEnd(tester);
      final bar = tester.getRect(find.byType(QsBottomBar));
      // The pill's own top edge: the bar's box starts 20dp higher for the
      // raised centre disc, then 5dp of bar padding, then the 36dp pill
      // centred in the 46dp row.
      final pillTop = bar.top + 20 + 5 + (QsBottomBar.rowHeight - 36) / 2;
      final last = tester.getRect(find.byType(QsQuizCard).last);
      expect(last.bottom, lessThanOrEqualTo(pillTop),
          reason: 'the last card comes to rest above the pill, not under it');
    });
  }

  testWidgets('clearance grows with the device inset', (tester) async {
    await pumpShell(tester, app(inset: 48));
    final list = tester.widget<ListView>(find
        .descendant(of: find.byType(HomeScreen), matching: find.byType(ListView))
        .first);
    final padding = list.padding! as EdgeInsets;
    expect(padding.bottom, QsSpace.bottomBarClearance + 48);
  });

  group('captures', () {
    testWidgets('bar over content', (tester) async {
      await pumpShell(tester, RepaintBoundary(child: app()));
      await tester.drag(homeScrollable(), const Offset(0, -120));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      await capture(tester, 'home-bar-over-content');
    });

    testWidgets('list end', (tester) async {
      await pumpShell(tester, RepaintBoundary(child: app()));
      await scrollToEnd(tester);
      await tester.drag(homeScrollable(), const Offset(0, 60));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      await capture(tester, 'home-list-end');
    });

    testWidgets('bar over content dark', (tester) async {
      await pumpShell(tester, RepaintBoundary(child: app(dark: true)));
      await tester.drag(homeScrollable(), const Offset(0, -120));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      await capture(tester, 'home-bar-over-content-dark');
    });
  });
}
