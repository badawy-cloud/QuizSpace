import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quizspace_mobile/data/quizspace_repository.dart';
import 'package:quizspace_mobile/design/qs_fonts.dart';
import 'package:quizspace_mobile/design/qs_motion.dart';
import 'package:quizspace_mobile/design/qs_tokens.dart';
import 'package:quizspace_mobile/design/qs_widgets.dart';
import 'package:quizspace_mobile/models/profile_models.dart';
import 'package:quizspace_mobile/models/reward_models.dart';
import 'package:quizspace_mobile/screens/admin_overview_screen.dart';
import 'package:quizspace_mobile/screens/home_screen.dart';
import 'package:quizspace_mobile/screens/store_screen.dart';

/// Capture harness for Slice A (Phase 3 foundation): the widget gallery and
/// three existing screens on the new sheet, at 390×844 and 360-wide, light
/// and dark, plus textScale 1.3 and reduced-motion gallery variants.
///
/// PNGs land in `$QS_SHOT_DIR` (default `/tmp/qs_slice_a`). This is a review
/// harness, not a pixel assertion — but layout exceptions still fail it.
void main() {
  final outputDir = Directory(
    Platform.environment['QS_SHOT_DIR'] ?? '/tmp/qs_slice_a',
  );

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

  Future<void> capture(
    WidgetTester tester,
    String name,
    Widget child, {
    bool dark = false,
    double width = 390,
    double height = 844,
    double textScale = 1,
    bool reduced = false,
    double scrollBy = 0,
  }) async {
    tester.view.physicalSize = Size(width * 2, height * 2);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final key = GlobalKey();
    await tester.pumpWidget(
      RepaintBoundary(
        key: key,
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: dark ? QsTheme.dark() : QsTheme.light(),
          home: Builder(
            builder: (context) {
              Widget body = Directionality(
                textDirection: TextDirection.rtl,
                child: child,
              );
              body = MediaQuery(
                data: MediaQuery.of(context).copyWith(
                  textScaler: TextScaler.linear(textScale),
                  disableAnimations: reduced,
                ),
                child: body,
              );
              return body;
            },
          ),
        ),
      ),
    );
    await tester.runAsync(() async {
      final context = tester.element(find.byType(MaterialApp));
      await precacheImage(
        const AssetImage('assets/quizspace-logo.webp'),
        context,
      );
      await precacheImage(
        const AssetImage('assets/quizspace-logo-dark.webp'),
        context,
      );
      await precacheImage(
        const AssetImage('assets/frames/frame-ice-dragon-transparent.webp'),
        context,
      );
      await precacheImage(
        const AssetImage('assets/frames/frame-royal-emerald-transparent.webp'),
        context,
      );
    });
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 900));
    await tester.pump(const Duration(milliseconds: 400));
    if (scrollBy > 0) {
      final position =
          tester.state<ScrollableState>(find.byType(Scrollable).first).position;
      // A lazy list only knows its full extent once the end is built.
      for (var i = 0; i < 4; i++) {
        position.jumpTo(
          scrollBy.clamp(0, position.maxScrollExtent).toDouble(),
        );
        await tester.pump(const Duration(milliseconds: 120));
      }
      await tester.pump(const Duration(milliseconds: 600));
      await tester.pump(const Duration(milliseconds: 300));
    }
    await tester.runAsync(() async {
      final boundary =
          key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
      final image = await boundary.toImage(pixelRatio: 2);
      final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
      File('${outputDir.path}/$name.png')
          .writeAsBytesSync(bytes!.buffer.asUint8List());
      image.dispose();
    });
    // ignore: avoid_print
    print('SHOT ${outputDir.path}/$name.png');
    // Dispose repeating tickers (shimmer) so teardown does not wait on them.
    await tester.pumpWidget(const SizedBox());
  }

  Widget gallery() {
    return Builder(
      builder: (context) {
        final t = context.qs;
        Widget label(String text) => Padding(
              padding: const EdgeInsets.only(top: 22, bottom: 8),
              child: Text(text, style: QsType.section(t)),
            );
        Widget swatch(String name, Color color) => Expanded(
              child: Column(
                children: [
                  Container(
                    height: 44,
                    decoration: BoxDecoration(
                      color: color,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: t.lineStrong),
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(name, style: QsType.micro(t), maxLines: 1),
                ],
              ),
            );
        final quiz = QuizModel(
          id: 'q1',
          title: 'اختبار تاريخ الذكاء الاصطناعي والابتكار الحديث',
          description: 'أسئلة عن نشأة الذكاء الاصطناعي وتطوره على مر التاريخ.',
          creatorName: 'يوسف بدوي',
          category: 'علوم',
          totalPlays: 33,
          averageRating: 4.8,
          questionsCount: 12,
          timeLimit: 10,
        );
        return Scaffold(
          body: QsPaper(
            child: SafeArea(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
                children: [
                  const QsCoverHeader(
                    name: 'يوسف بدوي',
                    frameAsset:
                        'assets/frames/frame-royal-emerald-transparent.webp',
                    title: 'يوسف بدوي',
                    subtitle: '@youssef · القاهرة',
                    trailing: QsPill(
                      label: 'حساب مؤسس',
                      icon: Icons.workspace_premium_rounded,
                      filled: true,
                    ),
                  ),
                  const SizedBox(height: 18),
                  Text('أهلًا بيك في مساحتك', style: QsType.hero(t)),
                  const SizedBox(height: 4),
                  Text(
                    'ورق وحبر ونحاس: خامة واحدة لكل التطبيق، من الألعاب لحد الإدارة.',
                    style: QsType.small(t),
                  ),
                  label('التوكنز'),
                  Row(children: [
                    swatch('ورق', t.paper),
                    const SizedBox(width: 8),
                    swatch('مرفوع', t.paperRaised),
                    const SizedBox(width: 8),
                    swatch('حبر', t.ink),
                    const SizedBox(width: 8),
                    swatch('نحاس', t.brass),
                    const SizedBox(width: 8),
                    swatch('طوبي', t.brick),
                  ]),
                  label('الأزرار'),
                  QsPrimaryButton(
                    label: 'ابدأ اللعب',
                    icon: Icons.play_arrow_rounded,
                    onPressed: () {},
                  ),
                  const SizedBox(height: 10),
                  QsQuietButton(
                      label: 'خروج والعودة للرئيسية', onPressed: () {}),
                  const SizedBox(height: 10),
                  QsGhostButton(
                    label: 'اكتشف اختبارات عامة',
                    icon: Icons.explore_outlined,
                    onPressed: () {},
                  ),
                  const SizedBox(height: 10),
                  const QsPrimaryButton(label: 'زر معطّل', onPressed: null),
                  label('شرائح وتبويبات'),
                  const Wrap(spacing: 8, runSpacing: 8, children: [
                    QsPill(
                        label: 'خطة الماسية',
                        icon: Icons.workspace_premium_rounded),
                    QsPill(label: '12 سؤال', tone: QsPillTone.ink),
                    QsPill(label: 'غلط', tone: QsPillTone.brick),
                    QsPill(label: 'علوم', tone: QsPillTone.neutral),
                    QsPill(label: 'مجهّز', filled: true),
                  ]),
                  const SizedBox(height: 12),
                  QsFilterChips(
                    labels: const ['الكل', 'علوم', 'تاريخ', 'رياضيات', 'لغات'],
                    selected: 'علوم',
                    onSelect: (_) {},
                  ),
                  const SizedBox(height: 12),
                  QsSegmentedTabs(
                    labels: const ['إطارات', 'باقات نقاط', 'تجميلي'],
                    selectedIndex: 0,
                    onSelect: (_) {},
                  ),
                  const SizedBox(height: 12),
                  const QsSearchField(),
                  label('أرقام وتقدم'),
                  Row(children: [
                    Expanded(
                      child: QsStatCard(
                        value: '1067477',
                        label: 'إجمالي النقاط',
                        icon: Icons.diamond_rounded,
                        tone: t.brassBright,
                      ),
                    ),
                    const SizedBox(width: 10),
                    const Expanded(
                      child: QsStatCard(
                        value: '83%',
                        label: 'الدقة',
                        icon: Icons.track_changes_rounded,
                      ),
                    ),
                  ]),
                  const SizedBox(height: 14),
                  QsCard(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Row(children: [
                          Text('نقاطك', style: QsType.small(t)),
                          const Spacer(),
                          const QsOdometer(value: 1067477),
                        ]),
                        const SizedBox(height: 10),
                        const QsProgressBar(value: 30, total: 40),
                        const SizedBox(height: 12),
                        Row(children: [
                          const QsCountUp(value: 128),
                          const SizedBox(width: 8),
                          Text('اختبار اتحل', style: QsType.small(t)),
                          const Spacer(),
                          const QsStamp(text: 'رقم قياسي جديد', brass: true),
                        ]),
                      ],
                    ),
                  ),
                  label('صور وإطارات'),
                  const Row(children: [
                    QsAvatar(name: 'يوسف بدوي', radius: 28),
                    SizedBox(width: 16),
                    QsAvatar(
                      name: 'يوسف بدوي',
                      radius: 28,
                      frameAsset:
                          'assets/frames/frame-ice-dragon-transparent.webp',
                    ),
                    SizedBox(width: 16),
                    QsAvatar(radius: 28),
                  ]),
                  label('بطاقة اختبار'),
                  QsQuizCard(
                    quiz: quiz,
                    onOpen: () {},
                    onShare: () {},
                    onShowTakers: () {},
                    onEdit: () {},
                    showCreatorTools: true,
                  ),
                  label('تحميل وحالات'),
                  const QsPageSkeleton(),
                  const SizedBox(height: 14),
                  const QsEmptyState(
                    icon: Icons.menu_book_outlined,
                    title: 'لسه مفيش اختبارات هنا',
                    body:
                        'اعمل أول اختبار وشاركه مع صحابك عشان يظهر في المكان ده.',
                  ),
                  const SizedBox(height: 14),
                  QsErrorState(
                    title: 'مفيش اتصال دلوقتي',
                    body: 'تحقق من الإنترنت وحاول مرة أخرى.',
                    onRetry: () {},
                  ),
                  label('ورقة وحوار'),
                  QsSheetSurface(
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(20, 4, 20, 24),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Text('تأكيد الشراء', style: QsType.title(t)),
                          const SizedBox(height: 6),
                          Text(
                            'هتشتري إطار التنين الجليدي بـ 150 عملة. رصيدك بعد الشراء 890 عملة.',
                            style: QsType.small(t),
                          ),
                          const SizedBox(height: 16),
                          QsPrimaryButton(label: 'اشتري', onPressed: () {}),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 16),
                  QsDialogSurface(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Text('تحذف الاختبار؟', style: QsType.title(t)),
                        const SizedBox(height: 6),
                        Text(
                          'الحذف نهائي ومش هتقدر ترجع الاختبار بعد كده.',
                          style: QsType.small(t),
                        ),
                        const SizedBox(height: 16),
                        QsPrimaryButton(
                            label: 'احذف الاختبار', onPressed: () {}),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  final quiz = QuizModel(
    id: 'quiz-ai-intro',
    title: 'اختبار تاريخ الذكاء الاصطناعي والابتكار',
    description: 'اختبار ممتع عن نشأة الذكاء الاصطناعي وتطوره.',
    creatorName: 'فريق Quiz Space',
    category: 'ذكاء اصطناعي',
    totalPlays: 33,
    averageRating: 5,
    questionsCount: 3,
    timeLimit: 3,
  );
  final profile = ProfileModel(
    id: 'user-1',
    name: 'Youssef Badawy',
    customId: 'youssef',
    bio: '',
    location: 'القاهرة',
    photoUrl: '',
    isPremium: true,
    isFounder: true,
    xp: 1067477,
    createdQuizzes: [quiz],
    completions: const [CompletionModel(score: 3, totalQuestions: 3)],
  );

  Widget shell(String title, Widget body) {
    return Builder(
      builder: (context) => Scaffold(
        body: SafeArea(
          bottom: false,
          child: Column(
            children: [
              QsHeaderBar(title: title, onMenu: () {}),
              Expanded(child: body),
            ],
          ),
        ),
      ),
    );
  }

  for (final dark in [false, true]) {
    final suffix = dark ? 'dark' : 'light';
    testWidgets('gallery 390 $suffix', (tester) async {
      await capture(tester, 'gallery-390-$suffix', gallery(), dark: dark);
    });
    testWidgets('gallery 390 $suffix scrolled', (tester) async {
      await capture(
        tester,
        'gallery-390-$suffix-scroll',
        gallery(),
        dark: dark,
        scrollBy: 2800,
      );
    });
    testWidgets('gallery 360 $suffix', (tester) async {
      await capture(
        tester,
        'gallery-360-$suffix',
        gallery(),
        dark: dark,
        width: 360,
        height: 780,
      );
    });
    testWidgets('home 390 $suffix', (tester) async {
      await capture(
        tester,
        'home-390-$suffix',
        shell(
          'الرئيسية',
          HomeDashboardView(
            profile: profile,
            onRefresh: () async {},
            onShowTakers: (_) {},
            onOpenQuiz: (_) {},
            onCreateQuiz: () {},
          ),
        ),
        dark: dark,
      );
    });
    testWidgets('store shelf 390 $suffix', (tester) async {
      await capture(
        tester,
        'store-390-$suffix',
        shell(
          'المتجر',
          ListView(
            padding: const EdgeInsets.fromLTRB(16, 18, 16, 24),
            children: [
              StarsShelfView(
                balance: const RewardBalance(stars: 12, coins: 1040),
                onExchange: (_) {},
              ),
            ],
          ),
        ),
        dark: dark,
      );
    });
    testWidgets('admin overview 390 $suffix', (tester) async {
      await capture(
        tester,
        'admin-390-$suffix',
        AdminOverviewScreen(repository: _FakeAdminRepository()),
        dark: dark,
      );
    });
  }

  testWidgets('gallery textScale 1.3 light', (tester) async {
    await capture(
      tester,
      'gallery-390-light-text13',
      gallery(),
      textScale: 1.3,
    );
  });
  testWidgets('gallery textScale 1.3 dark scrolled', (tester) async {
    await capture(
      tester,
      'gallery-390-dark-text13-scroll',
      gallery(),
      dark: true,
      textScale: 1.3,
      scrollBy: 1600,
    );
  });
  testWidgets('gallery reduced motion light', (tester) async {
    await capture(
      tester,
      'gallery-390-light-reduced',
      gallery(),
      reduced: true,
    );
  });
  testWidgets('home 360 dark', (tester) async {
    await capture(
      tester,
      'home-360-dark',
      shell(
        'الرئيسية',
        HomeDashboardView(
          profile: profile,
          onRefresh: () async {},
          onShowTakers: (_) {},
          onOpenQuiz: (_) {},
          onCreateQuiz: () {},
        ),
      ),
      dark: true,
      width: 360,
      height: 780,
    );
  });
}

class _FakeAdminRepository extends QuizSpaceRepository {
  _FakeAdminRepository()
      : super(
            supabaseUrl: 'https://example.supabase.co',
            supabaseAnonKey: 'test-key');

  @override
  Future<AdminOverview> loadAdminOverview() async =>
      const AdminOverview(users: 12480, quizzes: 3912, completions: 88410);

  @override
  Future<List<Map<String, dynamic>>> loadAdminQuizKeyProblems(
          {int limit = 50}) async =>
      [
        {
          'quiz_id': 'q1',
          'quiz_title': 'اختبار تاريخ الذكاء الاصطناعي',
          'question_index': 2,
          'question_text': 'من هو العالم الذي صاغ اختبار التورينج؟',
        },
        {
          'quiz_id': 'q2',
          'quiz_title': 'مراجعة الفيزياء — الحركة والقوى',
          'question_index': 0,
          'question_text': 'ما وحدة قياس القوة؟',
        },
      ];
}
