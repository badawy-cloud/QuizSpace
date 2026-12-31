// The store's shelf: the rows the site publishes, priced as the site prices
// them, bought on the server, and honest about the ones that cannot be bought
// from the app.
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
  int coins = 0,
  int points = 0,
  double egp = 0,
  String plan = 'free',
  bool owned = false,
}) =>
    StoreItem(
      id: id,
      type: 'frame',
      name: id,
      nameAr: 'عنصر $id',
      description: '',
      descriptionAr: 'وصف $id',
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
      : super(
            supabaseUrl: 'https://offline.invalid', supabaseAnonKey: 'offline');

  final List<StoreItem> items;
  final List<String> purchased = [];
  int shelfReads = 0;

  @override
  Future<RewardBalance> loadRewardBalance() async =>
      const RewardBalance(stars: 4, coins: 900, points: 2000);

  @override
  Future<ProfileModel?> cachedOwnProfile() async => const ProfileModel(
        id: 'me',
        name: 'يوسف بدوي',
        customId: 'youssef',
        bio: '',
        location: '',
        photoUrl: '',
        isPremium: false,
        isFounder: false,
        xp: 0,
        createdQuizzes: [],
        completions: [],
      );

  @override
  Future<ProfileModel> loadOwnProfile() async => (await cachedOwnProfile())!;

  @override
  Future<List<StoreItem>> loadStoreItems() async {
    shelfReads += 1;
    return items;
  }

  @override
  Future<StorePurchase> purchaseStoreItem(String itemId) async {
    purchased.add(itemId);
    return const StorePurchase(
        ok: true, message: 'ok', coins: 850, points: null);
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
  tester.view.physicalSize = const Size(390 * 3, 1400 * 3);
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

void main() {
  setUpAll(_loadFonts);

  testWidgets('the shelf prices a row the way the site prices it',
      (tester) async {
    final stub = _Stub([
      _item('coins', coins: 120),
      _item('points', points: 500),
      _item('cash', egp: 150),
      _item('mine', coins: 80, owned: true),
    ]);
    await _pump(tester, stub);

    expect(find.textContaining('120 عملة'), findsOneWidget);
    expect(find.textContaining('500 نقطة'), findsOneWidget);
    expect(find.textContaining('150 جنيه'), findsOneWidget);
    expect(find.text('مملوك'), findsOneWidget);

    // The pounds row is not a points bundle, so it never reaches the
    // transfer sheet: its door is the web store, reason said out loud.
    expect(
        find.text(
            'العنصر ده سعره بالجنيه، وشراؤه بيكمل من متجر الموقع مش من التطبيق.'),
        findsOneWidget);
    expect(find.text('كمّل على الموقع'), findsOneWidget);
    expect(find.text('اطلب بالتحويل'), findsNothing);
    // The coins row stays visible but is not buyable in the app yet;
    // only the points row can be bought, and the owned one has no button.
    expect(find.text('هيتفتح قريب'), findsOneWidget);
    expect(find.text('اشتري'), findsOneWidget);

    // One tap never buys: it opens the confirm sheet with the price and
    // the balance after, and only the sheet's own «اشتري» spends.
    expect(stub.shelfReads, 1);
    final buy = find.text('اشتري').first;
    await tester.ensureVisible(buy);
    await tester.pump(const Duration(milliseconds: 60));
    await tester.tap(buy);
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump(const Duration(milliseconds: 400));

    expect(find.text('تأكيد الشراء'), findsOneWidget);
    expect(find.textContaining('رصيدك بعد الشراء: 1500 نقطة'), findsOneWidget);
    expect(stub.purchased, isEmpty, reason: 'a tap bought without confirming');

    await tester.tap(find.text('اشتري').last);
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump(const Duration(milliseconds: 400));

    expect(stub.purchased, ['points']);
    expect(stub.shelfReads, 2,
        reason: 'the shelf was not reloaded after the purchase');
    expect(find.text('تم الشراء'), findsWidgets);
    expect(find.text('جهّزه دلوقتي'), findsOneWidget);
  });

  testWidgets('an empty shelf says nothing is published', (tester) async {
    await _pump(tester, _Stub(const []));
    expect(find.text('الرف فاضي دلوقتي'), findsOneWidget);
    expect(
      find.text(
          'مفيش حاجة معروضة في المتجر دلوقتي. الرف بيظهر لما يتم نشر عناصر عليه من الموقع.'),
      findsOneWidget,
    );
    expect(find.text('حدّث الرف'), findsOneWidget);
  });
}
