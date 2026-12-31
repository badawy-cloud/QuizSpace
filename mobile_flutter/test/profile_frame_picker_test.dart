// The frame picker states: owned preview + equip, locked dimmed with
// price and a store door, unequip, load failure with retry, and the
// repository equip API Slice D reuses.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quizspace_mobile/data/quizspace_repository.dart';
import 'package:quizspace_mobile/design/qs_tokens.dart';
import 'package:quizspace_mobile/models/profile_models.dart';
import 'package:quizspace_mobile/models/reward_models.dart';
import 'package:quizspace_mobile/screens/profile_screen.dart';

StoreItem frame(
  String id, {
  String nameAr = '',
  bool owned = false,
  int priceCoins = 0,
  int pricePoints = 0,
  double priceEgp = 0,
}) {
  return StoreItem(
    id: id,
    type: 'frame',
    name: id,
    nameAr: nameAr.isEmpty ? id : nameAr,
    description: '',
    descriptionAr: '',
    pricePoints: pricePoints,
    priceCoins: priceCoins,
    priceEgp: priceEgp,
    minPlan: 'free',
    featured: false,
    imageUrl: null,
    owned: owned,
  );
}

ProfileModel me({String activeFrameId = ''}) => ProfileModel(
      id: 'me',
      name: 'يوسف بدوي',
      customId: 'youssef',
      bio: '',
      location: '',
      photoUrl: '',
      activeFrameId: activeFrameId,
      isPremium: false,
      isFounder: false,
      xp: 1200,
      createdQuizzes: const [],
      completions: const [],
    );

Widget host(Widget child) {
  return MaterialApp(
    theme: QsTheme.light(),
    home: Directionality(
      textDirection: TextDirection.rtl,
      child: Scaffold(body: SingleChildScrollView(child: child)),
    ),
  );
}

void main() {
  // Phone-sized surface: the sheet is tall, and taps below the fold of
  // the default 800x600 test surface never land.
  setUp(() {
    final view = TestWidgetsFlutterBinding.ensureInitialized()
        .platformDispatcher
        .views
        .first;
    view.physicalSize = const Size(390 * 2, 844 * 2);
    view.devicePixelRatio = 2;
    addTearDown(view.resetPhysicalSize);
    addTearDown(view.resetDevicePixelRatio);
  });

  group('framePriceLabel', () {
    test('names the currency the shelf priced in', () {
      expect(framePriceLabel(frame('a', priceCoins: 300)), '300 عملة');
      expect(framePriceLabel(frame('b', pricePoints: 500)), '500 نقطة');
      expect(framePriceLabel(frame('c', priceEgp: 50)), '50 جنيه');
      expect(framePriceLabel(frame('d')), 'مجاني');
    });
  });

  testWidgets('owned frame previews and equips; active frame is marked',
      (tester) async {
    String? equipped;
    await tester.pumpWidget(host(ProfileFramePickerSheet(
      profile: me(activeFrameId: 'frame_royal_emerald'),
      loadFrames: () async => [
        frame('frame_royal_emerald', nameAr: 'الزمرد الملكي', owned: true),
        frame('frame_ice_dragon', nameAr: 'تنين الجليد', owned: true),
        frame('frame_wolf_guardian', nameAr: 'حارس الذئب', priceCoins: 300),
      ],
      onEquip: (id) async => equipped = id,
      onUnequip: () async {},
    )));
    await tester.pump(const Duration(milliseconds: 500));

    expect(find.textContaining('المجهّز'), findsWidgets);
    expect(find.text('ده إطارك الحالي'), findsOneWidget);

    await tester.tap(find.text('تنين الجليد'));
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('عندك الإطار ده'), findsOneWidget);
    expect(find.text('استخدم الإطار'), findsOneWidget);

    await tester.tap(find.text('استخدم الإطار'));
    await tester.pump(const Duration(milliseconds: 400));
    expect(equipped, 'frame_ice_dragon');
  });

  testWidgets('locked frame is dimmed with price and opens the store',
      (tester) async {
    var storeOpened = false;
    await tester.pumpWidget(host(ProfileFramePickerSheet(
      profile: me(),
      loadFrames: () async => [
        frame('frame_wolf_guardian', nameAr: 'حارس الذئب', priceCoins: 300),
      ],
      onEquip: (_) async => fail('locked frame must not equip'),
      onUnequip: () async {},
      onOpenStore: () => storeOpened = true,
    )));
    await tester.pump(const Duration(milliseconds: 500));

    await tester.tap(find.text('حارس الذئب'));
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.textContaining('مقفول'), findsOneWidget);
    expect(find.textContaining('300 عملة'), findsWidgets);
    expect(find.text('استخدم الإطار'), findsNothing);

    await tester.tap(find.textContaining('هاته من المتجر'));
    await tester.pump(const Duration(milliseconds: 300));
    expect(storeOpened, isTrue);
  });

  testWidgets('unequip is offered only with an active frame', (tester) async {
    var unequipped = false;
    await tester.pumpWidget(host(ProfileFramePickerSheet(
      profile: me(activeFrameId: 'frame_ice_dragon'),
      loadFrames: () async => [
        frame('frame_ice_dragon', nameAr: 'تنين الجليد', owned: true),
      ],
      onEquip: (_) async {},
      onUnequip: () async => unequipped = true,
    )));
    await tester.pump(const Duration(milliseconds: 500));
    await tester.tap(find.text('من غير إطار'));
    await tester.pump(const Duration(milliseconds: 400));
    expect(unequipped, isTrue);
  });

  testWidgets('free frames count as owned without inventory',
      (tester) async {
    await tester.pumpWidget(host(ProfileFramePickerSheet(
      profile: me(),
      loadFrames: () async => [
        frame('frame_free_1', nameAr: 'الإطار المجاني', priceCoins: 100),
      ],
      onEquip: (_) async {},
      onUnequip: () async {},
    )));
    await tester.pump(const Duration(milliseconds: 500));
    await tester.tap(find.text('الإطار المجاني'));
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('استخدم الإطار'), findsOneWidget);
  });

  testWidgets('load failure keeps the current frame and offers retry',
      (tester) async {
    var attempts = 0;
    await tester.pumpWidget(host(ProfileFramePickerSheet(
      profile: me(activeFrameId: 'frame_ice_dragon'),
      loadFrames: () async {
        attempts++;
        if (attempts == 1) throw Exception('offline');
        return [frame('frame_ice_dragon', nameAr: 'تنين الجليد', owned: true)];
      },
      onEquip: (_) async {},
      onUnequip: () async {},
    )));
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.text('تعذر تحميل الإطارات'), findsOneWidget);
    expect(find.text('من غير إطار'), findsOneWidget);

    await tester.tap(find.text('إعادة المحاولة'));
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.text('تنين الجليد'), findsWidgets);
  });

  testWidgets('equip refusal stays in the sheet with the next step',
      (tester) async {
    await tester.pumpWidget(host(ProfileFramePickerSheet(
      profile: me(),
      loadFrames: () async => [
        frame('frame_ice_dragon', nameAr: 'تنين الجليد', owned: true),
      ],
      onEquip: (_) async => throw const MobileSessionException(
        'الإطار ده مش في ممتلكاتك. هاته من المتجر الأول وبعدين جهّزه.',
      ),
      onUnequip: () async {},
    )));
    await tester.pump(const Duration(milliseconds: 500));
    await tester.tap(find.text('تنين الجليد'));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.text('استخدم الإطار'));
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.textContaining('مش في ممتلكاتك'), findsOneWidget);
  });

  group('repository equip API (Slice D door)', () {
    test('equipFrame sends only the frame and returns it', () async {
      final repo = _RecordingRepository();
      final result = await repo.equipFrame(' frame_ice_dragon ');
      expect(result, 'frame_ice_dragon');
      expect(repo.lastPatch, {'activeFrameId': 'frame_ice_dragon'});
    });

    test('unequipFrame sends the empty frame', () async {
      final repo = _RecordingRepository();
      expect(await repo.unequipFrame(), isEmpty);
      expect(repo.lastPatch, {'activeFrameId': ''});
    });

    test('equipFrame refuses an empty id before any request', () async {
      final repo = _RecordingRepository();
      await expectLater(
        repo.equipFrame('  '),
        throwsA(isA<MobileSessionException>()),
      );
      expect(repo.lastPatch, isNull);
    });
  });
}

class _RecordingRepository extends QuizSpaceRepository {
  _RecordingRepository()
      : super(supabaseUrl: 'https://offline.invalid', supabaseAnonKey: 'x');

  Map<String, dynamic>? lastPatch;

  @override
  Future<Map<String, dynamic>> updateOwnProfile({
    String? name,
    String? customId,
    String? bio,
    String? location,
    String? photoUrl,
    String? coverUrl,
    String? activeFrameId,
    String? activeQuizFrameId,
    String? gender,
    String? birthdate,
    bool? onboarded,
    bool? socialVisible,
  }) async {
    lastPatch = {
      if (name != null) 'name': name,
      if (bio != null) 'bio': bio,
      if (location != null) 'location': location,
      if (photoUrl != null) 'photoUrl': photoUrl,
      if (coverUrl != null) 'coverUrl': coverUrl,
      if (activeFrameId != null) 'activeFrameId': activeFrameId,
      if (activeQuizFrameId != null) 'activeQuizFrameId': activeQuizFrameId,
    };
    return {
      'active_frame_id': activeFrameId ?? '',
      'active_quiz_frame_id': activeQuizFrameId ?? '',
    };
  }
}
