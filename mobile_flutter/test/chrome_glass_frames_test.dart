// The chrome the member sees after the 2026-12-26 changes, as frames: the
// inbox as a panel over a page, the glass top bar at rest and mid-scroll
// (one title size both times), the glass bottom bar with its discs, and the
// create screen while a file is being read.
//
// A capture tool, not a test: it asserts only what would make a frame lie
// (the title size, the panel really being open). PNGs land in `$QS_SHOT_DIR`.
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
import 'package:quizspace_mobile/models/inbox_models.dart';
import 'package:quizspace_mobile/models/profile_models.dart';
import 'package:quizspace_mobile/models/reward_models.dart';
import 'package:quizspace_mobile/screens/native_app_shell.dart';
import 'package:quizspace_mobile/screens/notifications_screen.dart';
import 'package:quizspace_mobile/screens/quiz_creator_screen.dart';
import 'package:quizspace_mobile/services/extraction_job_store.dart';
import 'package:quizspace_mobile/services/extraction_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

const String _member = 'member-abc';
const String _fileName = 'دورة الماء في الطبيعة.pdf';

class _Stub extends QuizSpaceRepository {
  _Stub({this.empty = false})
      : super(
            supabaseUrl: 'https://offline.invalid', supabaseAnonKey: 'offline');

  /// No published quizzes, so home draws its empty state - the case where
  /// the floating bar was covering the last line of the card.
  final bool empty;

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

  @override
  Future<List<QuizModel>> loadPublicQuizzes(
          {String search = '',
          String category = '',
          String tag = '',
          int limit = 20,
          int offset = 0}) async =>
      empty
          ? const <QuizModel>[]
          : const [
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
  Future<int> loadUnreadNotificationCount() async => 2;

  @override
  Future<NotificationsResult> loadNotifications(
      {int limit = 50, int offset = 0}) async {
    final now = DateTime.now();
    return NotificationsResult(
      unreadCount: 2,
      items: [
        AppNotification(
          id: 'n1',
          title: 'اختبارك «قوانين نيوتن» اتنشر',
          body: 'بقى ظاهر لكل الطلبة في قسم العلوم.',
          type: 'quiz',
          isRead: false,
          createdAt: now.subtract(const Duration(minutes: 12)),
        ),
        AppNotification(
          id: 'n2',
          title: 'حصلت على 50 نقطة',
          body: 'مكافأة إتمام سلسلة المهام اليومية.',
          type: 'reward',
          isRead: false,
          createdAt: now.subtract(const Duration(hours: 3)),
        ),
        AppNotification(
          id: 'n3',
          title: 'عرض جديد على باقة الماسي',
          body: 'خصم 30٪ لآخر الأسبوع.',
          type: 'promotion',
          isRead: true,
          createdAt: now.subtract(const Duration(days: 1)),
        ),
      ],
    );
  }

  @override
  Future<int> loadDmUnreadCount() async => 1;
}

class _FakeExtraction extends ExtractionService {
  _FakeExtraction()
      : super(
          repository: QuizSpaceRepository(
            supabaseUrl: 'https://offline.invalid',
            supabaseAnonKey: 'offline',
          ),
        );

  @override
  String get memberId => _member;

  @override
  Future<ExtractionJob> fetchJob(String jobId, {String? token}) async =>
      ExtractionJob(
        id: jobId,
        status: 'processing',
        progress: 45,
        message: 'بيتم قراءة الصفحة 4 من 9...',
        error: null,
        title: null,
        questions: const [],
        fileName: _fileName,
        createdAt: DateTime.now().subtract(const Duration(minutes: 2)),
      );

  @override
  Future<ExtractionJob> watch({
    required ExtractionJob job,
    required void Function(ExtractionJob job) onJob,
    Duration budget = const Duration(minutes: 6),
  }) async {
    onJob(job);
    throw ExtractionStillRunning(jobId: job.id, fileName: job.fileName);
  }
}

const Key _shotKey = Key('chrome-frame');

void main() {
  final outputDir =
      Directory(Platform.environment['QS_SHOT_DIR'] ?? '/tmp/qs_chrome');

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

  Widget app(_Stub stub, {bool dark = false}) => ThemeScope(
        notifier: ThemePref.memory(),
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: dark ? QsTheme.dark() : QsTheme.light(),
          home: Builder(
            builder: (context) => MediaQuery(
              data: MediaQuery.of(context).copyWith(
                textScaler: TextScaler.noScaling,
                disableAnimations: false,
              ),
              child: Directionality(
                textDirection: TextDirection.rtl,
                child: NativeAppShell(repository: stub),
              ),
            ),
          ),
        ),
      );

  Future<void> pumpShell(WidgetTester tester, Widget child,
      {double width = 390, double height = 844}) async {
    tester.view.physicalSize = Size(width * 2, height * 2);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    // The whole app, overlay included: a capture of the first
    // RepaintBoundary in the tree would photograph the page under the panel
    // and leave the panel out of the picture.
    await tester.pumpWidget(RepaintBoundary(key: _shotKey, child: child));
    await tester.runAsync(() async {
      final context = tester.element(find.byType(MaterialApp));
      await precacheImage(
          const AssetImage('assets/quizspace-logo.webp'), context);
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

  Finder homeScrollable() => find
      .descendant(
          of: find.byType(NativeAppShell), matching: find.byType(Scrollable))
      .first;

  /// The row's surface. Absent at the top of the scroll — the bare row draws
  /// nothing behind the icons (Youssef, 2026-12-27) — and present as soon as
  /// the page is under it.
  Finder headerGlass() => find.descendant(
      of: find.byType(QsHeaderBar), matching: find.byType(BackdropFilter));

  /// The search door's box. The icons must not move when the material
  /// arrives.
  Rect bellRect(WidgetTester tester) => tester.getRect(find.descendant(
      of: find.byType(QsHeaderBar),
      matching: find.byIcon(Icons.search_rounded)));

  testWidgets('the inbox is a panel over the page', (tester) async {
    await pumpShell(tester, app(_Stub()));
    // The badge makes the bell's spoken label carry the count, so the frame
    // taps the bell itself rather than matching a sentence.
    await tester.tap(find.descendant(
      of: find.byType(QsHeaderBar),
      matching: find.byIcon(Icons.notifications_active_rounded),
    ));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.byType(NotificationsScreen), findsOneWidget);
    await capture(tester, '1-notifications-panel');
  });

  testWidgets('the top bar is one title size at rest and mid-scroll',
      (tester) async {
    await pumpShell(tester, app(_Stub()));
    await capture(tester, '2-top-bar-at-rest');
    final atRest = bellRect(tester);
    expect(headerGlass(), findsNothing,
        reason: 'nothing is drawn behind the icons at the top of the scroll');
    await tester.drag(homeScrollable(), const Offset(0, -260));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pump(const Duration(milliseconds: 300));
    await capture(tester, '3-top-bar-mid-scroll');
    expect(headerGlass(), findsOneWidget,
        reason: 'the row is glass once the page is under it');
    expect(bellRect(tester), atRest,
        reason: 'the icons do not move when the material arrives');
  });

  testWidgets('the bottom bar over the page', (tester) async {
    await pumpShell(tester, app(_Stub()));
    await tester.drag(homeScrollable(), const Offset(0, -140));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.byType(QsBottomBar), findsOneWidget);
    await capture(tester, '4-bottom-bar');
  });

  /// The create screen as the shell composes it: the glass bar's row above
  /// it and the frost band reaching over the top of the page, which is the
  /// band that was cutting the wizard's own title.
  Future<void> pumpCreate(WidgetTester tester, {bool dark = false}) async {
    SharedPreferences.setMockInitialValues({});
    await const ExtractionJobStore()
        .save(memberId: _member, jobId: 'job-1', fileName: _fileName);
    tester.view.physicalSize = const Size(390 * 2, 844 * 2);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(RepaintBoundary(
      key: _shotKey,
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
                body: Stack(
                  children: [
                    Column(
                      children: [
                        const SizedBox(height: QsHeaderBar.rowHeight),
                        Expanded(
                          child: Padding(
                            padding: const EdgeInsets.only(
                                top: QsHeaderBar.glassOverlap),
                            child: QuizCreatorScreen(
                              repository: QuizSpaceRepository(
                                supabaseUrl: 'https://offline.invalid',
                                supabaseAnonKey: 'offline',
                              ),
                              extractionService: _FakeExtraction(),
                            ),
                          ),
                        ),
                      ],
                    ),
                    PositionedDirectional(
                      top: 0,
                      start: 0,
                      end: 0,
                      child: QsHeaderBar(
                        title: 'إنشاء اختبار',
                        onMenu: () {},
                        bottomGlass: QsHeaderBar.glassOverlap,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    ));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('بيتقرأ الملف دلوقتي'), findsOneWidget,
        reason: 'the running job has to be on screen, or the frame lies');
  }

  testWidgets('the create screen while the file is being read', (tester) async {
    await pumpCreate(tester);
    await capture(tester, '5-extraction-running');
  });

  Future<void> scrollToEnd(WidgetTester tester, Finder scrollable) async {
    final position = tester.state<ScrollableState>(scrollable).position;
    var previous = -1.0;
    for (var i = 0; i < 16 && position.maxScrollExtent != previous; i++) {
      previous = position.maxScrollExtent;
      position.jumpTo(previous);
      await tester.pump();
    }
    await tester.pump(const Duration(milliseconds: 400));
  }

  double listBottomInset(WidgetTester tester) {
    final list = tester.widget<ListView>(find
        .descendant(
            of: find.byType(NativeAppShell), matching: find.byType(ListView))
        .first);
    return (list.padding! as EdgeInsets).bottom;
  }

  testWidgets('the end of a long scroll clears the bar (حسابي)',
      (tester) async {
    await pumpShell(
        tester,
        app(
          _Stub(),
        ));
    // The bar names only the destination that is open; the others are
    // icons, so the tab is reached by its icon (main, 2026-12-27).
    await tester.tap(find.descendant(
      of: find.byType(QsBottomBar),
      matching: find.byIcon(Icons.person_outline_rounded),
    ));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 700));
    await scrollToEnd(tester, homeScrollable());
    expect(listBottomInset(tester),
        greaterThanOrEqualTo(QsSpace.bottomBarClearance),
        reason: 'the page has to carry the bar\'s room, or its last row '
            'comes to rest under the pill');
    // The bar leaves on a scroll-down, so the frame that proves the last row
    // clears it has to be taken with the bar back on screen.
    await tester.drag(homeScrollable(), const Offset(0, 40));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.byType(QsBottomBar), findsOneWidget);
    await capture(tester, '6-long-scroll-end');
  });

  testWidgets('the empty state ends above the bar', (tester) async {
    await pumpShell(tester, app(_Stub(empty: true)));
    await scrollToEnd(tester, homeScrollable());
    expect(listBottomInset(tester),
        greaterThanOrEqualTo(QsSpace.bottomBarClearance),
        reason: 'the empty state is the last thing on the page');
    await tester.drag(homeScrollable(), const Offset(0, 40));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    await capture(tester, '7-empty-state-end');
  });

  testWidgets('dark: the same frames', (tester) async {
    await pumpShell(tester, app(_Stub(), dark: true));
    await tester.tap(find.descendant(
      of: find.byType(QsHeaderBar),
      matching: find.byIcon(Icons.notifications_active_rounded),
    ));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));
    await tester.pump(const Duration(milliseconds: 300));
    await capture(tester, '1d-notifications-panel');
  });

  testWidgets('dark: top bar at rest and mid-scroll, bottom bar',
      (tester) async {
    await pumpShell(tester, app(_Stub(), dark: true));
    await capture(tester, '2d-top-bar-at-rest');
    final atRest = bellRect(tester);
    expect(headerGlass(), findsNothing);
    await tester.drag(homeScrollable(), const Offset(0, -260));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pump(const Duration(milliseconds: 300));
    await capture(tester, '3d-top-bar-mid-scroll');
    expect(headerGlass(), findsOneWidget);
    expect(bellRect(tester), atRest);
    await tester.drag(homeScrollable(), const Offset(0, 120));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pump(const Duration(milliseconds: 300));
    await capture(tester, '4d-bottom-bar');
  });

  testWidgets('dark: the create screen while the file is being read',
      (tester) async {
    await pumpCreate(tester, dark: true);
    await capture(tester, '5d-extraction-running');
  });
}
