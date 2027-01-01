// Slice D captures: the store at 390 and 360, light and dark, the catalog
// scrolled into view, the confirm sheet, and textScale 1.3. Review
// artifacts written to ../../shots/phase3/slice-d/ (outside the repo),
// not committed goldens.
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quizspace_mobile/data/quizspace_repository.dart';
import 'package:quizspace_mobile/design/qs_tokens.dart';
import 'package:quizspace_mobile/design/qs_widgets.dart';
import 'package:quizspace_mobile/models/profile_models.dart';
import 'package:quizspace_mobile/models/reward_models.dart';
import 'package:quizspace_mobile/screens/store_screen.dart';

const _shot = Key('shot');
const _outDir = '../../shots/phase3/slice-d';

StoreItem _item(
  String id,
  String nameAr,
  String desc, {
  String type = 'frame',
  int coins = 0,
  int points = 0,
  double egp = 0,
  bool owned = false,
  bool featured = false,
}) =>
    StoreItem(
      id: id,
      type: type,
      name: id,
      nameAr: nameAr,
      description: '',
      descriptionAr: desc,
      pricePoints: points,
      priceCoins: coins,
      priceEgp: egp,
      minPlan: 'free',
      featured: featured,
      imageUrl: null,
      owned: owned,
    );

final _items = [
  _item('frame_royal_emerald', 'الزمرد الملكي',
      'إطار أخضر بحواف ذهبية حوالين صورتك.',
      coins: 120, featured: true),
  _item('frame_sea_crown', 'تاج البحر', 'موجات هادية بتتوّج صورتك من فوق.',
      coins: 90, owned: true),
  _item('frame_wolf_guardian', 'حارس الذئب', 'ذئب واقف على جنب صورتك يحرسها.',
      coins: 2500),
  _item('points_500', 'باقة ٥٠٠ نقطة', 'نقاط مكافآت تتضاف لحسابك بعد المراجعة.',
      type: 'points_bundle', egp: 60),
  _item('cosmetic_glow', 'توهج هادي', 'لمعة خفيفة حوالين اسمك في القوائم.',
      type: 'cosmetic', points: 300),
];

ProfileModel get _profile => const ProfileModel(
      id: 'me',
      name: 'يوسف بدوي',
      customId: 'youssef',
      bio: '',
      location: 'القاهرة',
      photoUrl: '',
      activeFrameId: 'frame_sea_crown',
      isPremium: false,
      isFounder: true,
      xp: 2450,
      createdQuizzes: [],
      completions: [],
    );

class _Stub extends QuizSpaceRepository {
  _Stub() : super(supabaseUrl: 'https://offline.invalid', supabaseAnonKey: 'x');

  @override
  Future<RewardBalance> loadRewardBalance() async =>
      const RewardBalance(stars: 12, coins: 340, points: 1250);

  @override
  Future<List<StoreItem>> loadStoreItems() async => _items;

  @override
  Future<ProfileModel?> cachedOwnProfile() async => _profile;

  @override
  Future<ProfileModel> loadOwnProfile() async => _profile;

  @override
  Future<StorePurchase> purchaseStoreItem(String itemId, {String? clientRequestId}) async =>
      const StorePurchase(ok: true, message: 'ok', coins: 220, points: 1250);

  @override
  Future<String> equipFrame(String frameId) async => frameId;

  @override
  Future<String> unequipFrame() async => '';
}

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

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 4; i++) {
    await tester.pump(const Duration(milliseconds: 300));
  }
}

Future<void> _capture(WidgetTester tester, String name) async {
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
  String name, {
  required ThemeData theme,
  double width = 390,
  double textScale = 1.0,
  Future<void> Function(WidgetTester tester)? act,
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
        child: MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: TextScaler.linear(textScale)),
          child: child!,
        ),
      ),
      home: Scaffold(body: SafeArea(child: StoreScreen(repository: _Stub()))),
    ),
  ));
  await _settle(tester);
  if (act != null) {
    await act(tester);
    await _settle(tester);
  }
  await _capture(tester, name);
}

void main() {
  setUpAll(_loadFonts);

  for (final (label, theme) in [
    ('light', QsTheme.light()),
    ('dark', QsTheme.dark()),
  ]) {
    for (final width in [390.0, 360.0]) {
      final w = width.toInt();
      testWidgets('store $label $w', (tester) async {
        await _render(tester, 'store-$label-$w.png',
            theme: theme, width: width);
      });
    }
    testWidgets('store catalog $label 390', (tester) async {
      await _render(
        tester,
        'store-catalog-$label-390.png',
        theme: theme,
        act: (tester) async {
          await tester.drag(find.byType(ListView).first, const Offset(0, -640));
          await tester.pump(const Duration(milliseconds: 400));
        },
      );
    });
  }

  testWidgets('store confirm sheet light 390', (tester) async {
    await _render(
      tester,
      'store-confirm-light-390.png',
      theme: QsTheme.light(),
      act: (tester) async {
        await tester.drag(find.byType(ListView).first, const Offset(0, -640));
        await tester.pump(const Duration(milliseconds: 400));
        final buy = find.text('اشتري').first;
        await tester.ensureVisible(buy);
        await tester.pump(const Duration(milliseconds: 300));
        await tester.tap(buy);
        await tester.pump(const Duration(milliseconds: 400));
      },
    );
  });

  testWidgets('store insufficient sheet dark 390', (tester) async {
    await _render(
      tester,
      'store-insufficient-dark-390.png',
      theme: QsTheme.dark(),
      act: (tester) async {
        // The wolf frame costs more coins than the balance holds.
        await tester.scrollUntilVisible(find.text('حارس الذئب'), 300,
            scrollable: find.byType(Scrollable).first);
        await tester.pump(const Duration(milliseconds: 400));
        final row = find
            .ancestor(
                of: find.text('حارس الذئب'), matching: find.byType(QsCard))
            .first;
        final buy = find.descendant(of: row, matching: find.text('اشتري'));
        await tester.ensureVisible(buy);
        await tester.pump(const Duration(milliseconds: 300));
        await tester.tap(buy);
        await tester.pump(const Duration(milliseconds: 400));
      },
    );
  });

  testWidgets('store textScale 1.3 light 390', (tester) async {
    await _render(tester, 'store-light-390-text13.png',
        theme: QsTheme.light(), textScale: 1.3);
  });
}
