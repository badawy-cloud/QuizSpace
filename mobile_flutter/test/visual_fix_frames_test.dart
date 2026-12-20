// Visual fix 2026-12-18: screens pushed as routes must inherit Material,
// the paper background, a sane default text style and the top safe area
// from the route itself — several screens are bare ListViews (they are
// shell tabs first), so a pushed copy used to render with Flutter's
// missing-Material fallback (yellow double underlines), a transparent
// (black) background, content under the status bar, and Material-only
// widgets (SwitchListTile) throwing into the grey error box.
//
// Unlike the older capture harnesses this does NOT wrap the screen in a
// Scaffold: it pushes it with QsRoute exactly as the app does, from a
// home route whose Scaffold is not an ancestor of the pushed page.
// PNGs land in $QS_SHOT_DIR (default /tmp/qs_visual_fix), 390x844 with a
// simulated 47dp status bar, light and dark.
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:quizspace_mobile/data/quizspace_repository.dart';
import 'package:quizspace_mobile/design/qs_fonts.dart';
import 'package:quizspace_mobile/design/qs_markdown.dart';
import 'package:quizspace_mobile/design/qs_motion.dart';
import 'package:quizspace_mobile/design/qs_tokens.dart';
import 'package:quizspace_mobile/design/qs_widgets.dart';
import 'package:quizspace_mobile/design/theme_pref.dart';
import 'package:quizspace_mobile/models/inbox_models.dart';
import 'package:quizspace_mobile/models/profile_models.dart';
import 'package:quizspace_mobile/screens/analytics_screen.dart';
import 'package:quizspace_mobile/screens/cosmo_screen.dart';
import 'package:quizspace_mobile/screens/guest_landing_screen.dart';
import 'package:quizspace_mobile/screens/legal_screen.dart';
import 'package:quizspace_mobile/screens/notifications_screen.dart';
import 'package:quizspace_mobile/screens/settings_screen.dart';
import 'package:quizspace_mobile/screens/support_screen.dart';

class _Stub extends QuizSpaceRepository {
  _Stub()
      : super(
            supabaseUrl: 'https://offline.invalid', supabaseAnonKey: 'offline');

  @override
  Future<NotificationPreferences> loadNotificationPreferences() async =>
      const NotificationPreferences();

  @override
  Future<void> signOut() async {}
}

ProfileModel _profile() => ProfileModel(
      id: 'me',
      name: 'يوسف بدوي',
      customId: 'youssef',
      bio: '',
      location: '',
      photoUrl: '',
      isPremium: false,
      isFounder: false,
      xp: 2450,
      createdQuizzes: const [],
      completions: [
        for (final score in [9, 8, 10, 7, 8, 6, 9, 5, 7, 4])
          CompletionModel(score: score, totalQuestions: 10),
      ],
    );

/// The exact structure Youssef pasted from a Cosmo answer (2026-12-18):
/// #/##/###/#### headings, --- rules, numbered + bulleted lists, **bold**,
/// and source links whose URLs are percent-encoded and carry an Arabic
/// path. The installed build showed it raw with faint unclickable links.
const _cosmoSample = '''
# شرح مبسط للجهاز الهضمي
الجهاز الهضمي بيحوّل الأكل لطاقة، و**المعدة** هي محطته الأساسية.
---
## المراحل الأساسية
1. **المضغ** في الفم وخلط الأكل باللعاب
2. **البلع** عبر المريء
3. **الهضم** في المعدة والأمعاء
### تفاصيل المعدة
- حمض الهيدروكلوريك بيكسّر البروتين
- إنزيم **الببسين** بيبدأ هضم البروتينات
#### ملحوظة مهمة
الحركة الدودية بتدفع الأكل لقدام طول الوقت.
---
## المصادر
- [تشريح الجهاز الهضمي](https://example.com/%D8%AA%D8%B4%D8%B1%D9%8A%D8%AD)
- [وظائف المعدة بالتفصيل](https://example.com/المعدة/الوظائف)
''';

void main() {
  final outputDir =
      Directory(Platform.environment['QS_SHOT_DIR'] ?? '/tmp/qs_visual_fix');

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

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    PackageInfo.setMockInitialValues(
      appName: 'Quiz Space',
      packageName: 'live.quizspace.app',
      version: '3.4.0',
      buildNumber: '1',
      buildSignature: '',
    );
  });

  Widget app(ThemeMode mode, Widget home) {
    final pref = ThemePref.memory(mode);
    return ThemeScope(
      notifier: pref,
      child: MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: QsTheme.light(),
        darkTheme: QsTheme.dark(),
        themeMode: mode,
        builder: (context, child) => Directionality(
          textDirection: TextDirection.rtl,
          child: child ?? const SizedBox.shrink(),
        ),
        home: home,
      ),
    );
  }

  Future<void> pump390(WidgetTester tester, Widget child) async {
    tester.view.physicalSize = const Size(390 * 2, 844 * 2);
    tester.view.devicePixelRatio = 2;
    // A real phone's status bar, edge-to-edge: 47dp top, 34dp bottom.
    tester.view.padding = const FakeViewPadding(top: 47 * 2, bottom: 34 * 2);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(RepaintBoundary(child: child));
    await tester.pump();
  }

  Future<void> capture(WidgetTester tester, String name) async {
    await tester.runAsync(() async {
      final boundary = tester.renderObject(find.byType(RepaintBoundary).first)
          as RenderRepaintBoundary;
      final image = await boundary.toImage(pixelRatio: 1);
      final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
      File('${outputDir.path}/$name.png')
          .writeAsBytesSync(bytes!.buffer.asUint8List());
      image.dispose();
    });
  }

  /// Push [screen] with QsRoute from a throwaway home, settle, capture,
  /// then assert the route gave it Material + a clean default text style.
  Future<void> pushed(
    WidgetTester tester, {
    required String name,
    required ThemeMode mode,
    required Widget screen,
    required Type screenType,
  }) async {
    await pump390(
      tester,
      app(
        mode,
        Scaffold(
          body: Builder(
            builder: (context) => Center(
              child: ElevatedButton(
                onPressed: () => Navigator.of(context)
                    .push(QsRoute<void>(builder: (_) => screen)),
                child: const Text('open'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));
    await tester.pump(const Duration(milliseconds: 600));
    await capture(tester, name);
    expect(tester.takeException(), isNull,
        reason: '$name threw while building');
    final element = tester.element(find.byType(screenType).first);
    expect(
      element.findAncestorWidgetOfExactType<Material>(),
      isNotNull,
      reason: '$name has no Material ancestor (yellow underlines / grey box)',
    );
    final style = DefaultTextStyle.of(element).style;
    expect(style.decoration, isNot(TextDecoration.underline),
        reason: '$name inherited the missing-Material fallback text style');
    // The back pill, where the screen has one, clears the status bar and
    // is a compact pill, not a 150x50 block.
    final back = find.text('رجوع');
    if (back.evaluate().isNotEmpty) {
      final rect = tester.getRect(back.first);
      expect(rect.top, greaterThanOrEqualTo(47),
          reason: '$name back pill overlaps the status bar');
      final pressable =
          find.ancestor(of: back.first, matching: find.byType(QsPressable));
      if (pressable.evaluate().isNotEmpty) {
        expect(tester.getSize(pressable.first).height, lessThanOrEqualTo(46),
            reason: '$name back pill is oversized');
        expect(tester.getSize(pressable.first).width, lessThanOrEqualTo(120),
            reason: '$name back pill is oversized');
      }
    }
  }

  for (final (mode, suffix) in [
    (ThemeMode.light, 'light'),
    (ThemeMode.dark, 'dark'),
  ]) {
    testWidgets('landing $suffix', (tester) async {
      await pump390(
        tester,
        app(mode, GuestLandingScreen(onSignIn: () {}, onSupport: () {})),
      );
      await tester.pump(const Duration(milliseconds: 900));
      await capture(tester, 'landing-$suffix-390');
      expect(tester.takeException(), isNull);
      // One CTA above the fold, three short features max visible.
      expect(find.text('إنشاء حساب مجاني أو تسجيل الدخول'), findsOneWidget);
    });

    testWidgets('support pushed $suffix', (tester) async {
      await pushed(tester,
          name: 'support-$suffix-390',
          mode: mode,
          screen: const SupportScreen(),
          screenType: SupportScreen);
    });

    testWidgets('legal pushed $suffix', (tester) async {
      await pushed(tester,
          name: 'legal-$suffix-390',
          mode: mode,
          screen: const LegalScreen(),
          screenType: LegalScreen);
    });

    testWidgets('analytics pushed $suffix', (tester) async {
      await pushed(tester,
          name: 'analytics-$suffix-390',
          mode: mode,
          screen: AnalyticsView(
              profile: _profile(),
              loading: false,
              failed: false,
              onRetry: () {}),
          screenType: AnalyticsView);
    });

    testWidgets('settings pushed $suffix (notification switches render)',
        (tester) async {
      await pushed(tester,
          name: 'settings-$suffix-390',
          mode: mode,
          screen: SettingsScreen(repository: _Stub()),
          screenType: SettingsScreen);
      // The switches render as the house animated switch now; the grey
      // box this guarded against was Material-only widgets throwing.
      expect(find.byType(QsAnimatedSwitch), findsWidgets);
      // The appearance card grew a live preview, so the notification
      // group starts below the fold; scroll it into the sheet.
      await tester.scrollUntilVisible(find.text('تنبيهات QuizSpace'), 240,
          scrollable: find.byType(Scrollable).first);
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.text('تنبيهات QuizSpace'), findsOneWidget);
    });

    testWidgets('notifications pushed $suffix', (tester) async {
      await pushed(tester,
          name: 'notifications-$suffix-390',
          mode: mode,
          screen: NotificationsView(
            items: [
              AppNotification(
                id: 'n1',
                title: 'سارة نشرت اختبارًا جديدًا',
                body: 'اختبار «تشريح الجهاز الهضمي» بقى متاح في الاستكشاف.',
                type: 'info',
                senderName: 'QuizSpace',
                createdAt: DateTime(2026, 12, 18, 11, 30),
              ),
              AppNotification(
                id: 'n2',
                title: 'كسبت نجومًا من صيّاد الكلمات',
                body: 'أنهيت المستوى الخامس وحصلت على ثلاث نجوم.',
                type: 'reward',
                senderName: 'QuizSpace',
                createdAt: DateTime(2026, 12, 18, 9),
              ),
            ],
            unreadCount: 2,
            loading: false,
            failed: false,
            now: DateTime(2026, 12, 18, 12),
            onRefresh: () async {},
            onOpen: (_) {},
            onMarkRead: (_) {},
            onMarkAllRead: () {},
            onDismiss: (_) {},
          ),
          screenType: NotificationsView);
    });

    testWidgets('cosmo sample structure $suffix', (tester) async {
      // Parser level: hierarchy, rules, lists, bold, both link shapes,
      // and no raw markdown markers left in any span.
      final blocks = parseCosmoBlocks(_cosmoSample);
      final headings = [
        for (final b in blocks)
          if (b is CosmoHeadingBlock) b.level
      ];
      expect(headings, [1, 2, 3, 4, 2]);
      expect(blocks.whereType<CosmoDividerBlock>().length, 2);
      final items = blocks.whereType<CosmoListItemBlock>().toList();
      expect(items.where((i) => i.ordered).map((i) => i.marker),
          ['1.', '2.', '3.']);
      expect(items.where((i) => !i.ordered).length, greaterThanOrEqualTo(4));
      final links = cosmoLinksIn(_cosmoSample);
      expect(links,
          contains('https://example.com/%D8%AA%D8%B4%D8%B1%D9%8A%D8%AD'));
      expect(links, contains('https://example.com/المعدة/الوظائف'));
      final allSpans = <CosmoSpan>[
        for (final b in blocks)
          ...switch (b) {
            CosmoTextBlock(:final spans) => spans,
            CosmoHeadingBlock(:final spans) => spans,
            CosmoListItemBlock(:final spans) => spans,
            CosmoQuoteBlock(:final spans) => spans,
            _ => const <CosmoSpan>[],
          },
      ];
      expect(
          allSpans.any((sp) => sp.bold && sp.text.contains('المعدة')), isTrue);
      for (final span in allSpans) {
        expect(span.text, isNot(contains('**')), reason: 'raw bold marker');
        expect(span.text, isNot(contains('](')), reason: 'raw link syntax');
        expect(span.text.trim(), isNot(startsWith('#')),
            reason: 'raw heading marker');
      }

      // Rendered level: the real bubble, light/dark, captured.
      final controller = TextEditingController();
      addTearDown(controller.dispose);
      await pump390(
        tester,
        app(
          mode,
          Scaffold(
            body: CosmoView(
              messages: const [
                CosmoMessage(text: _cosmoSample, fromUser: false)
              ],
              sending: false,
              inputController: controller,
              onSend: () async {},
            ),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 900));
      await capture(tester, 'cosmo-sample-$suffix-390');
      expect(tester.takeException(), isNull);
      // No raw markers on screen; headings and link labels are text.
      expect(find.textContaining('#'), findsNothing);
      expect(find.textContaining('**'), findsNothing);
      expect(find.textContaining('شرح مبسط للجهاز الهضمي'), findsWidgets);
      // Link spans are coloured + underlined (not faint plain text).
      var linkStyled = false;
      for (final widget in tester.widgetList<Text>(find.byType(Text))) {
        final span = widget.textSpan;
        if (span == null) continue;
        span.visitChildren((child) {
          if (child is TextSpan &&
              (child.text?.contains('تشريح الجهاز الهضمي') ?? false)) {
            linkStyled = child.style?.decoration == TextDecoration.underline &&
                child.style?.color != null &&
                child.recognizer != null;
          }
          return true;
        });
      }
      expect(linkStyled, isTrue,
          reason: 'source link is not coloured/underlined/tappable');
      // Copyable: long-press offers each link on its own.
      await tester.longPress(find.textContaining('شرح مبسط').first);
      await tester.pump(const Duration(milliseconds: 600));
      expect(find.textContaining('انسخ الرابط'), findsWidgets);
    });
  }
}
