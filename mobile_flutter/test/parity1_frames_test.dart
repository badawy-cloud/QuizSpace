// Parity Pack 1 captures: bookmarks, notifications, legal index + page at
// phone width, light and dark. Review artifacts written to
// ../../shots/phase3/parity1/ (outside the repo), not committed goldens.
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quizspace_mobile/design/qs_tokens.dart';
import 'package:quizspace_mobile/models/inbox_models.dart';
import 'package:quizspace_mobile/models/profile_models.dart';
import 'package:quizspace_mobile/screens/bookmarks_screen.dart';
import 'package:quizspace_mobile/screens/legal_screen.dart';
import 'package:quizspace_mobile/screens/notifications_screen.dart';

const _shot = Key('shot');
const _outDir = '../../shots/phase3/parity1';

QuizModel _quiz(
        String id, String title, String category, int plays, double rating) =>
    QuizModel(
      id: id,
      title: title,
      description:
          'أسئلة مركزة للمراجعة السريعة قبل الامتحان، مع شرح لكل إجابة.',
      creatorName: 'يوسف بدوي',
      category: category,
      totalPlays: plays,
      averageRating: rating,
      questionsCount: 20,
      timeLimit: 15,
    );

Widget _bookmarks() => BookmarksView(
      items: [
        BookmarkedQuiz(
            quizId: 'q1',
            quiz: _quiz('q1', 'عواصم العالم الكبرى', 'جغرافيا', 128, 4.6)),
        BookmarkedQuiz(
            quizId: 'q2',
            quiz: _quiz('q2', 'مقدمة في علم وظائف الأعضاء البيطري', 'طب بيطري',
                64, 4.8)),
        const BookmarkedQuiz(quizId: 'q3'),
      ],
      loading: false,
      failed: false,
      onRefresh: () async {},
      onOpen: (_) {},
      onRemove: (_) {},
    );

Widget _notifications() => NotificationsView(
      items: [
        AppNotification(
          id: 'n1',
          title: 'سارة نشرت اختبارًا جديدًا',
          body: 'اختبار «تشريح الجهاز الهضمي» بقى متاح في الاستكشاف.',
          type: 'info',
          senderName: 'QuizSpace',
          createdAt: DateTime(2026, 12, 13, 11, 30),
          resourceType: 'quiz',
          resourceId: 'quiz-7',
        ),
        AppNotification(
          id: 'n2',
          title: 'كسبت نجومًا من صيّاد الكلمات',
          body: 'أنهيت المستوى الخامس وحصلت على ثلاث نجوم.',
          type: 'reward',
          senderName: 'QuizSpace',
          createdAt: DateTime(2026, 12, 13, 9),
        ),
        AppNotification(
          id: 'n3',
          title: 'عرض الشتاء على الباقة الماسية',
          body: 'خصم لفترة محدودة على الاشتراك الشهري.',
          type: 'promotion',
          senderName: 'QuizSpace',
          isRead: true,
          createdAt: DateTime(2026, 12, 12, 18),
          link: '/#/offer/winter',
        ),
      ],
      unreadCount: 2,
      loading: false,
      failed: false,
      now: DateTime(2026, 12, 13, 12),
      onRefresh: () async {},
      onOpen: (_) {},
      onMarkRead: (_) {},
      onMarkAllRead: () {},
      onDismiss: (_) {},
    );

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
}) async {
  tester.view.physicalSize = Size(width * 2, 844 * 2);
  tester.view.devicePixelRatio = 2;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(RepaintBoundary(
    key: _shot,
    child: MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: theme,
      locale: const Locale('ar'),
      builder: (context, child) => Directionality(
        textDirection: TextDirection.rtl,
        child: child!,
      ),
      home: Scaffold(body: SafeArea(child: screen)),
    ),
  ));
  for (var i = 0; i < 4; i++) {
    await tester.pump(const Duration(milliseconds: 300));
  }
  await _shoot(tester, name);
}

void main() {
  setUpAll(_loadFonts);

  for (final (label, theme) in [
    ('light', QsTheme.light()),
    ('dark', QsTheme.dark()),
  ]) {
    testWidgets('bookmarks $label 390', (tester) async {
      await _render(tester, _bookmarks(), 'bookmarks-$label-390.png',
          theme: theme);
    });
    testWidgets('notifications $label 390', (tester) async {
      await _render(tester, _notifications(), 'notifications-$label-390.png',
          theme: theme);
    });
    testWidgets('legal index $label 390', (tester) async {
      await _render(tester, const LegalScreen(), 'legal-index-$label-390.png',
          theme: theme);
    });
    testWidgets('legal privacy $label 390', (tester) async {
      await _render(tester, LegalPageScreen(page: legalPageByKey('privacy')!),
          'legal-privacy-$label-390.png',
          theme: theme);
    });
    testWidgets('notifications $label 360', (tester) async {
      await _render(tester, _notifications(), 'notifications-$label-360.png',
          theme: theme, width: 360);
    });
  }
}
