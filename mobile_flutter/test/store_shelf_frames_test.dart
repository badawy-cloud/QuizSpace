// The shelf in both themes, and empty. A capture tool, not a test.
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quizspace_mobile/data/quizspace_repository.dart';
import 'package:quizspace_mobile/design/qs_tokens.dart';
import 'package:quizspace_mobile/models/reward_models.dart';
import 'package:quizspace_mobile/screens/store_screen.dart';

const _shot = Key('shot');

StoreItem _item(String id, String nameAr, String desc, {int coins = 0, int points = 0, double egp = 0, bool owned = false, String plan = 'free'}) =>
    StoreItem(
      id: id,
      type: 'frame',
      name: id,
      nameAr: nameAr,
      description: '',
      descriptionAr: desc,
      pricePoints: points,
      priceCoins: coins,
      priceEgp: egp,
      minPlan: plan,
      featured: false,
      imageUrl: null,
      owned: owned,
    );

class _Stub extends QuizSpaceRepository {
  _Stub(this.items)
      : super(supabaseUrl: 'https://offline.invalid', supabaseAnonKey: 'offline');

  final List<StoreItem> items;

  @override
  Future<RewardBalance> loadRewardBalance() async =>
      const RewardBalance(stars: 12, coins: 340);

  @override
  Future<List<StoreItem>> loadStoreItems() async => items;

  @override
  Future<StorePurchase> purchaseStoreItem(String itemId, {String? clientRequestId}) async =>
      const StorePurchase(ok: true, message: 'ok', coins: 220, points: null);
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
      '/tmp/sdk/flutter/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf';
  if (File(icons).existsSync()) {
    final loader = FontLoader('MaterialIcons')
      ..addFont(Future.value(ByteData.sublistView(File(icons).readAsBytesSync())));
    await loader.load();
  }
}

final _populated = [
  _item('frame_aurora_neon', 'الشفق النيوني', 'إطار مجاني بتوهج نيون.', coins: 0),
  _item('frame_bright_teal', 'تيل نيون مشع', 'هالة نيون بلون التيل الساطع.', coins: 100),
  _item('bundle_points', 'باقة نقاط', 'باقة نقاط للمخزون.', points: 500),
  _item('frame_coral_flame', 'لهب المرجان', 'إطار بشعلة مرجانية.', egp: 150),
];

Future<void> _render(WidgetTester tester, ThemeData theme, List<StoreItem> items, String name) async {
  tester.view.physicalSize = const Size(390 * 2, 1500 * 2);
  tester.view.devicePixelRatio = 2;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);

  await tester.pumpWidget(RepaintBoundary(
    key: _shot,
    child: MaterialApp(
      theme: theme,
      locale: const Locale('ar'),
      home: Scaffold(body: SafeArea(child: StoreScreen(repository: _Stub(items)))),
    ),
  ));
  await tester.pump(const Duration(milliseconds: 300));
  await tester.pump(const Duration(milliseconds: 300));

  await tester.runAsync(() async {
    final boundary = tester.renderObject<RenderRepaintBoundary>(find.byKey(_shot));
    final image = await boundary.toImage(pixelRatio: 1.6);
    final data = await image.toByteData(format: ui.ImageByteFormat.png);
    final path = '${Directory.systemTemp.path}/$name';
    File(path).writeAsBytesSync(data!.buffer.asUint8List());
    image.dispose();
    debugPrint('capture: $path');
  });
}

void main() {
  setUpAll(_loadFonts);

  testWidgets('shelf light', (tester) async {
    await _render(tester, QsTheme.light(), _populated, 'shelf-light.png');
  });
  testWidgets('shelf dark', (tester) async {
    await _render(tester, QsTheme.dark(), _populated, 'shelf-dark.png');
  });
  testWidgets('shelf empty', (tester) async {
    await _render(tester, QsTheme.light(), const [], 'shelf-empty.png');
  });
}
