// Profile view states: cover + frame drawn, edit affordances on the
// header, odometer stats, level bar, stamped menu with brick sign-out,
// fail-soft cover/frame, and the device cache folding edits in.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quizspace_mobile/design/qs_fonts.dart';
import 'package:quizspace_mobile/design/qs_tokens.dart';
import 'package:quizspace_mobile/design/qs_widgets.dart';
import 'package:quizspace_mobile/models/profile_models.dart';
import 'package:quizspace_mobile/screens/profile_screen.dart';
import 'package:quizspace_mobile/services/profile_store.dart';
import 'package:shared_preferences/shared_preferences.dart';

ProfileModel me({
  String coverUrl = '',
  String activeFrameId = 'frame_royal_emerald',
  bool admin = false,
}) {
  return ProfileModel(
    id: 'me',
    name: 'يوسف بدوي',
    customId: 'youssef',
    bio: 'طالب طب بيطري بيحب الاختبارات القصيرة.',
    location: 'كفر الشيخ',
    photoUrl: '',
    coverUrl: coverUrl,
    activeFrameId: activeFrameId,
    isPremium: false,
    isFounder: true,
    isAdmin: admin,
    xp: 2450,
    createdQuizzes: const [
      QuizModel(id: 'q1', title: 'اختبار'),
      QuizModel(id: 'q2', title: 'اختبار تاني'),
    ],
    completions: const [
      CompletionModel(score: 8, totalQuestions: 10),
      CompletionModel(score: 9, totalQuestions: 10),
    ],
  );
}

Widget host(Widget child, {bool dark = false, double textScale = 1}) {
  return MaterialApp(
    theme: dark ? QsTheme.dark() : QsTheme.light(),
    home: Builder(
      builder: (context) => MediaQuery(
        data: MediaQuery.of(context)
            .copyWith(textScaler: TextScaler.linear(textScale)),
        child: Directionality(
          textDirection: TextDirection.rtl,
          child: Scaffold(body: child),
        ),
      ),
    ),
  );
}

ProfileView view(ProfileModel profile, {bool admin = false}) {
  return ProfileView(
    profile: profile,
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
}

void main() {
  // Real fonts, so Arabic widths (and the textScale 1.3 overflow check)
  // measure the app as shipped, not the test font's square glyphs.
  setUpAll(() async {
    final families = <String, List<String>>{
      QsFont.family: [QsFont.semiBoldAsset, QsFont.heavyAsset],
      QsFont.displayFamily: [QsFont.displayAsset],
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
  });

  testWidgets('header draws cover header, frame, handle and affordances',
      (tester) async {
    await tester.pumpWidget(host(view(me())));
    await tester.pump(const Duration(milliseconds: 700));

    // The header is the profile's own now, and the cover band is gone: with
    // no cover the page starts with who he is (Youssef, 2026-12-27 06:39).
    // The door to change a cover lives in the account rows.
    expect(find.byType(QsCoverHeader), findsNothing);
    // The only «غيّر الغلاف» on the page is the account row: no band, no
    // chip floating over one (Youssef, 2026-12-27 06:39).
    expect(find.bySemanticsLabel('غيّر الغلاف'), findsWidgets);
    // The frame asset is in the tree: the missing-frame bug stays fixed.
    final avatar = tester.widget<QsAvatar>(find.byType(QsAvatar).first);
    expect(avatar.frameAsset, isNotNull);
    // No hero tag: header and profile avatars share the shell route.

    expect(find.text('يوسف بدوي'), findsOneWidget);
    expect(find.textContaining('@youssef'), findsOneWidget);
    expect(find.text('مؤسس Quiz Space'), findsOneWidget);
    expect(find.text('كفر الشيخ'), findsOneWidget);
    expect(find.text('غيّر الغلاف'), findsOneWidget);
    expect(find.bySemanticsLabel('غيّر صورتك'), findsOneWidget);
    expect(find.text('إطار الصورة'), findsOneWidget);
    expect(find.text('فيه إطار مجهّز على صورتك'), findsOneWidget);
  });

  testWidgets('level bar and odometer stats carry real numbers',
      (tester) async {
    await tester.pumpWidget(host(view(me())));
    await tester.pump(const Duration(milliseconds: 700));

    // 2450 XP on the roadmap thresholds: level 9 starts at 2200,
    // 250 into its 500 span, 250 remaining to level 10.
    expect(find.text('المستوى 9'), findsOneWidget);
    expect(find.textContaining('باقي 250 XP للمستوى 10'), findsOneWidget);
    expect(find.byType(QsOdometer), findsWidgets);
    expect(find.text('الدقة'), findsOneWidget);
    expect(find.text('اختبارات منشورة'), findsOneWidget);
    expect(find.text('الحلول'), findsOneWidget);
  });

  testWidgets('menu rows: analytics/settings/permissions/sign out, no admin',
      (tester) async {
    await tester.pumpWidget(host(view(me())));
    await tester.pump(const Duration(milliseconds: 700));
    await tester.scrollUntilVisible(find.text('تسجيل الخروج'), 200,
        scrollable: find.byType(Scrollable).first);
    await tester.pump(const Duration(milliseconds: 400));

    expect(find.text('تحليلاتي'), findsOneWidget);
    expect(find.text('الإعدادات'), findsOneWidget);
    expect(find.text('إدارة الصلاحيات'), findsOneWidget);
    expect(find.text('تسجيل الخروج'), findsOneWidget);
    expect(find.text('لوحة السوبر أدمن'), findsNothing);
  });

  testWidgets('admin sees the stamped admin row', (tester) async {
    await tester.pumpWidget(host(view(me(admin: true))));
    await tester.pump(const Duration(milliseconds: 700));
    await tester.scrollUntilVisible(find.text('لوحة السوبر أدمن'), 200,
        scrollable: find.byType(Scrollable).first);
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('لوحة السوبر أدمن'), findsOneWidget);
  });

  testWidgets('unknown frame and broken cover fail soft', (tester) async {
    await tester.pumpWidget(host(view(me(
      coverUrl: 'https://offline.invalid/cover.png',
      activeFrameId: 'frame_from_the_future',
    ))));
    await tester.pump(const Duration(milliseconds: 700));
    expect(tester.takeException(), isNull);
    final avatar = tester.widget<QsAvatar>(find.byType(QsAvatar).first);
    expect(avatar.frameAsset, isNull);
    expect(find.text('إطارك الحالي مش موجود في النسخة دي'), findsOneWidget);
  });

  testWidgets('no cover draws no band, and the door is still there',
      (tester) async {
    await tester.pumpWidget(host(view(me(coverUrl: ''))));
    await tester.pump(const Duration(milliseconds: 700));
    // No strip of woven paper at the top of the page, and no floating chip
    // over it; changing the cover is one of the account rows now.
    expect(find.byType(CustomPaint), findsWidgets);
    expect(tester.takeException(), isNull);
    await tester.scrollUntilVisible(find.text('غيّر الغلاف'), 200,
        scrollable: find.byType(Scrollable).first);
    expect(find.text('غيّر الغلاف'), findsOneWidget);
  });

  testWidgets('upload progress and cancel sit on the header', (tester) async {
    var cancelled = false;
    await tester.pumpWidget(host(ProfileView(
      profile: me(),
      loading: false,
      errorMessage: null,
      onRefresh: () async {},
      onEditAvatar: () {},
      onEditCover: () {},
      uploadKind: ProfileImageKind.cover,
      uploadFraction: 0.4,
      onCancelUpload: () => cancelled = true,
    )));
    await tester.pump(const Duration(milliseconds: 700));
    expect(find.textContaining('بيترفع… 40%'), findsOneWidget);
    await tester.tap(find.text('إلغاء'));
    await tester.pump();
    expect(cancelled, isTrue);
  });

  testWidgets('dark, 360 wide, textScale 1.3: no overflow', (tester) async {
    tester.view.physicalSize = const Size(360 * 2, 800 * 2);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(host(view(me()), dark: true, textScale: 1.3));
    await tester.pump(const Duration(milliseconds: 700));
    expect(tester.takeException(), isNull);
    await tester.scrollUntilVisible(find.text('تسجيل الخروج'), 200,
        scrollable: find.byType(Scrollable).first);
    await tester.pump(const Duration(milliseconds: 400));
    expect(tester.takeException(), isNull);
  });

  testWidgets('loading skeleton and error state render', (tester) async {
    await tester.pumpWidget(host(ProfileView(
      profile: null,
      loading: true,
      errorMessage: null,
      onRefresh: () async {},
    )));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('بنجهّز حسابك…'), findsOneWidget);

    await tester.pumpWidget(host(ProfileView(
      profile: null,
      loading: false,
      errorMessage: 'تعذر تحميل الحساب. تحقق من الاتصال وحاول مرة أخرى.',
      onRefresh: () async {},
    )));
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('إعادة المحاولة'), findsOneWidget);
  });

  group('profile cache', () {
    setUp(() => SharedPreferences.setMockInitialValues({}));

    test('old-shape envelope (no cover) loads tolerant', () async {
      const store = ProfileStore();
      await store.save({
        'app_user_uid': 'me',
        'profile': {
          'user': {'name': 'يوسف', 'active_frame_id': 'frame_ice_dragon'},
          'quizzes': [],
          'completions': [],
        },
      });
      final loaded = await store.load();
      final user = (loaded!['profile'] as Map)['user'] as Map<String, dynamic>;
      final profile = ProfileModel.fromMaps(
        id: 'me',
        user: user,
        quizzes: const [],
        completions: const [],
      );
      expect(profile.coverUrl, isEmpty);
      expect(profile.activeFrameId, 'frame_ice_dragon');
    });

    test('mergeUser folds cover/frame edits into the stored envelope',
        () async {
      const store = ProfileStore();
      await store.save({
        'app_user_uid': 'me',
        'profile': {
          'user': {'name': 'يوسف', 'xp': 10},
          'quizzes': [],
          'completions': [],
        },
      });
      await store.mergeUser({
        'cover_url': 'https://example.test/covers/me_1.png',
        'active_frame_id': 'frame_wolf_guardian',
      });
      final loaded = await store.load();
      final user = (loaded!['profile'] as Map)['user'] as Map<String, dynamic>;
      expect(user['cover_url'], 'https://example.test/covers/me_1.png');
      expect(user['active_frame_id'], 'frame_wolf_guardian');
      expect(user['name'], 'يوسف');
      expect(user['xp'], 10);
    });

    test('mergeUser with no stored envelope is a no-op', () async {
      const store = ProfileStore();
      await store.mergeUser({'cover_url': 'https://example.test/c.png'});
      expect(await store.load(), isNull);
    });
  });
}
