// The store loop (Phase 3, Slice D): confirm before spending, an honest
// insufficient-balance sheet, owned frames that equip and unequip,
// per-item busy, category segments and search, and a shelf failure that
// leaves the balances standing.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quizspace_mobile/data/quizspace_repository.dart';
import 'package:quizspace_mobile/design/qs_tokens.dart';
import 'package:quizspace_mobile/models/profile_models.dart';
import 'package:quizspace_mobile/models/reward_models.dart';
import 'package:quizspace_mobile/screens/store_screen.dart';

StoreItem _item(
  String id, {
  String type = 'frame',
  String nameAr = '',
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
      nameAr: nameAr.isEmpty ? 'عنصر $id' : nameAr,
      description: '',
      descriptionAr: 'وصف $id',
      pricePoints: points,
      priceCoins: coins,
      priceEgp: egp,
      minPlan: 'free',
      featured: featured,
      imageUrl: null,
      owned: owned,
    );

ProfileModel _profile({String activeFrameId = ''}) => ProfileModel(
      id: 'me',
      name: 'يوسف بدوي',
      customId: 'youssef',
      bio: '',
      location: '',
      photoUrl: '',
      activeFrameId: activeFrameId,
      isPremium: false,
      isFounder: false,
      xp: 0,
      createdQuizzes: const [],
      completions: const [],
    );

class _Stub extends QuizSpaceRepository {
  _Stub(
    this.items, {
    this.balance = const RewardBalance(stars: 4, coins: 900, points: 2000),
    this.shelfFails = false,
  }) : super(
            supabaseUrl: 'https://offline.invalid', supabaseAnonKey: 'offline');

  List<StoreItem> items;
  RewardBalance balance;
  String activeFrameId = '';
  bool shelfFails;
  final List<String> purchased = [];
  final List<String> equipped = [];
  int unequips = 0;
  Completer<String>? equipGate;

  @override
  Future<RewardBalance> loadRewardBalance() async => balance;

  @override
  Future<List<StoreItem>> loadStoreItems() async {
    if (shelfFails) {
      throw const MobileSessionException('تعذر تحميل رف المتجر دلوقتي.');
    }
    return items;
  }

  @override
  Future<ProfileModel?> cachedOwnProfile() async =>
      _profile(activeFrameId: activeFrameId);

  @override
  Future<ProfileModel> loadOwnProfile() async =>
      _profile(activeFrameId: activeFrameId);

  @override
  Future<StorePurchase> purchaseStoreItem(String itemId) async {
    purchased.add(itemId);
    items = [
      for (final item in items)
        if (item.id == itemId)
          _item(item.id,
              type: item.type,
              nameAr: item.nameAr,
              coins: item.priceCoins,
              points: item.pricePoints,
              owned: true)
        else
          item,
    ];
    return const StorePurchase(
        ok: true, message: 'ok', coins: 780, points: 2000);
  }

  @override
  Future<String> equipFrame(String frameId) async {
    equipped.add(frameId);
    final gate = equipGate;
    if (gate != null) return gate.future;
    activeFrameId = frameId;
    return frameId;
  }

  @override
  Future<String> unequipFrame() async {
    unequips += 1;
    activeFrameId = '';
    return '';
  }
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
}

Future<void> _pump(WidgetTester tester, _Stub stub) async {
  tester.view.physicalSize = const Size(390 * 3, 1600 * 3);
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(MaterialApp(
    theme: QsTheme.light(),
    home: Scaffold(body: SafeArea(child: StoreScreen(repository: stub))),
  ));
  await tester.pump(const Duration(milliseconds: 300));
  await tester.pump(const Duration(milliseconds: 300));
}

Future<void> _tapVisible(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.pump(const Duration(milliseconds: 60));
  await tester.tap(finder);
  await tester.pump(const Duration(milliseconds: 400));
  await tester.pump(const Duration(milliseconds: 400));
}

void main() {
  setUpAll(_loadFonts);

  testWidgets('insufficient points say the missing amount and offer routes',
      (tester) async {
    final stub = _Stub(
      [_item('frame_royal_emerald', nameAr: 'الزمرد الملكي', points: 120)],
      balance: const RewardBalance(stars: 4, coins: 50, points: 50),
    );
    await _pump(tester, stub);

    await _tapVisible(tester, find.text('اشتري'));

    expect(find.textContaining('ناقصك 70 نقطة'), findsOneWidget);
    expect(find.text('العب واكسب'), findsOneWidget);
    expect(stub.purchased, isEmpty);

    await _tapVisible(tester, find.text('إغلاق'));
    expect(find.textContaining('ناقصك'), findsNothing);
  });

  testWidgets('coins, pounds and unpriced-bundle rows take honest doors',
      (tester) async {
    final stub = _Stub([
      _item('frame_coins', nameAr: 'إطار بالعملات', coins: 120),
      _item('frame_cash', nameAr: 'إطار بالجنيه', egp: 150),
      _item('bundle_unpriced',
          type: 'points_bundle', nameAr: 'باقة من غير سعر', coins: 100),
      _item('bundle_priced',
          type: 'points_bundle', nameAr: 'باقة بسعر', egp: 60),
    ]);
    await _pump(tester, stub);

    // Coins purchase is not open in the app yet: visible, not buyable.
    expect(find.text('هيتفتح قريب'), findsOneWidget);
    expect(
        find.text(
            'الشراء بالعملات هيتفتح قريب، والعنصر ده لسه مش متاح للشراء من التطبيق.'),
        findsOneWidget);
    // A pounds-priced non-bundle never reaches the transfer sheet.
    expect(find.text('كمّل على الموقع'), findsOneWidget);
    expect(
        find.text(
            'العنصر ده سعره بالجنيه، وشراؤه بيكمل من متجر الموقع مش من التطبيق.'),
        findsOneWidget);
    // A bundle with no pounds price cannot quote a 0-EGP transfer; a
    // priced bundle still orders by transfer.
    expect(find.text('مش متاح دلوقتي'), findsOneWidget);
    expect(find.text('اطلب بالتحويل'), findsOneWidget);
    expect(find.text('اشتري'), findsNothing);
    expect(stub.purchased, isEmpty);
  });

  testWidgets('owned frame equips, reads مجهّز, and unequips', (tester) async {
    final stub = _Stub([
      _item('frame_royal_emerald',
          nameAr: 'الزمرد الملكي', coins: 120, owned: true),
    ]);
    await _pump(tester, stub);

    expect(find.text('مملوك'), findsOneWidget);
    await _tapVisible(tester, find.text('جهّزه'));
    expect(stub.equipped, ['frame_royal_emerald']);
    expect(find.text('مجهّز'), findsOneWidget);

    await _tapVisible(tester, find.text('شيل الإطار'));
    expect(stub.unequips, 1);
    expect(find.text('مجهّز'), findsNothing);
    expect(find.text('جهّزه'), findsOneWidget);
  });

  testWidgets('buy success stamps and equips from the sheet', (tester) async {
    final stub = _Stub([
      _item('frame_sea_crown', nameAr: 'تاج البحر', points: 120),
    ]);
    await _pump(tester, stub);

    await _tapVisible(tester, find.text('اشتري'));
    await _tapVisible(tester, find.text('اشتري').last);
    expect(stub.purchased, ['frame_sea_crown']);
    expect(find.text('جهّزه دلوقتي'), findsOneWidget);

    await _tapVisible(tester, find.text('جهّزه دلوقتي'));
    expect(stub.equipped, ['frame_sea_crown']);
    expect(find.textContaining('الإطار بقى مجهّز'), findsOneWidget);

    await _tapVisible(tester, find.text('تمام'));
    expect(find.text('مجهّز'), findsOneWidget);
  });

  testWidgets('per-item busy: one equip working leaves the other row live',
      (tester) async {
    final stub = _Stub([
      _item('frame_royal_emerald', nameAr: 'الزمرد الملكي', owned: true),
      _item('frame_sea_crown', nameAr: 'تاج البحر', owned: true),
    ]);
    stub.equipGate = Completer<String>();
    await _pump(tester, stub);

    await _tapVisible(tester, find.text('جهّزه').first);
    expect(stub.equipped, ['frame_royal_emerald']);

    // The second row still answers while the first is busy.
    stub.equipGate = null;
    await _tapVisible(tester, find.text('جهّزه').last);
    expect(stub.equipped, ['frame_royal_emerald', 'frame_sea_crown']);
  });

  testWidgets('categories and search filter honestly, unknown types visible',
      (tester) async {
    final stub = _Stub([
      _item('frame_royal_emerald', nameAr: 'الزمرد الملكي', coins: 120),
      _item('points_500',
          type: 'points_bundle', nameAr: 'باقة خمسمية', egp: 60),
      _item('cosmetic_glow',
          type: 'cosmetic', nameAr: 'توهج هادي', points: 300),
      _item('mystery_thing',
          type: 'seasonal', nameAr: 'حاجة موسمية', coins: 10),
    ]);
    await _pump(tester, stub);

    expect(find.text('أخرى'), findsOneWidget);
    expect(find.text('حاجة موسمية'), findsOneWidget);

    await _tapVisible(tester, find.text('باقات نقاط'));
    expect(find.text('باقة خمسمية'), findsOneWidget);
    expect(find.text('الزمرد الملكي'), findsNothing);
    expect(find.text('اطلب بالتحويل'), findsOneWidget);

    await _tapVisible(tester, find.text('الكل'));
    await tester.enterText(find.byType(TextField), 'توهج');
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('توهج هادي'), findsOneWidget);
    expect(find.text('الزمرد الملكي'), findsNothing);

    await tester.enterText(find.byType(TextField), 'مش موجود');
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('مفيش حاجة مطابقة'), findsOneWidget);
    await _tapVisible(tester, find.text('امسح البحث'));
    expect(find.text('الزمرد الملكي'), findsOneWidget);
  });

  testWidgets('featured row shows only flagged items', (tester) async {
    final stub = _Stub([
      _item('frame_royal_emerald',
          nameAr: 'الزمرد الملكي', coins: 120, featured: true),
      _item('frame_sea_crown', nameAr: 'تاج البحر', coins: 90),
    ]);
    await _pump(tester, stub);

    expect(find.text('مختارات مميزة'), findsOneWidget);
    // Featured card plus its catalog row.
    expect(find.text('الزمرد الملكي'), findsNWidgets(2));
    expect(find.text('تاج البحر'), findsOneWidget);
  });

  testWidgets('a shelf failure leaves the balances standing', (tester) async {
    final stub = _Stub(const [], shelfFails: true);
    await _pump(tester, stub);

    expect(find.text('تعذّر تحميل الرف'), findsOneWidget);
    expect(find.text('نجومك من الألعاب'), findsOneWidget);
    expect(find.text('حوّل النجوم لعملات'), findsOneWidget);
  });
}
