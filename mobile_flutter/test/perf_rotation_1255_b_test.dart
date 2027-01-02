// Performance rotation 12:55 slice B: profile / customization /
// public profile. Each test pins a fixed defect: eager follower rows,
// per-keystroke full-page rebuilds + repeated frame partitioning,
// upload-progress rebuild storms, full-size crop decode.
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quizspace_mobile/design/qs_tokens.dart';
import 'package:quizspace_mobile/models/parity_models.dart';
import 'package:quizspace_mobile/models/profile_models.dart';
import 'package:quizspace_mobile/models/reward_models.dart';
import 'package:quizspace_mobile/screens/profile_customization_screen.dart';
import 'package:quizspace_mobile/screens/profile_screen.dart';
import 'package:quizspace_mobile/screens/public_profile_screen.dart';

Widget _app(Widget child) => MaterialApp(
      theme: QsTheme.light(),
      locale: const Locale('ar'),
      builder: (context, child) =>
          Directionality(textDirection: TextDirection.rtl, child: child!),
      home: Scaffold(body: SafeArea(child: child)),
    );

/// A frame whose `owned` reads are counted, so a test can prove the
/// owned/locked partition is not recomputed on unrelated rebuilds.
class _CountingFrame extends StoreItem {
  _CountingFrame(String id, String nameAr)
      : super(
          id: id,
          type: 'frame',
          name: id,
          nameAr: nameAr,
          description: '',
          descriptionAr: '',
          pricePoints: 500,
          priceCoins: 0,
          priceEgp: 0,
          minPlan: '',
          featured: false,
          imageUrl: null,
          owned: false,
        );

  int ownedReads = 0;

  @override
  bool get owned {
    ownedReads++;
    return false;
  }
}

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
      xp: 100,
      createdQuizzes: const [],
      completions: const [],
    );

Widget _customization(List<StoreItem> frames, {String activeFrameId = ''}) =>
    ProfileCustomizationView(
      profile: _profile(activeFrameId: activeFrameId),
      badges: null,
      frames: frames,
      onPickAvatar: () {},
      onPickCover: () {},
      onSaveFields: (_) async {},
      onEquipFrame: (_) async {},
      onPickBadge: (_) async {},
    );

void main() {
  testWidgets('follow list builds rows lazily, not the whole list',
      (tester) async {
    final users = [
      for (var i = 0; i < 200; i++)
        FollowUser(uid: 'u$i', name: 'عضو رقم $i', customId: 'user$i'),
    ];
    await tester.pumpWidget(_app(FollowListView(
      users: users,
      loading: false,
      errorMessage: null,
      followers: true,
      memberName: 'سارة',
      onRetry: () async {},
      onOpen: (_) {},
    )));
    await tester.pump();
    expect(find.textContaining('عضو رقم 0'), findsOneWidget);
    // Far-down rows are not built until scrolled to.
    expect(find.textContaining('عضو رقم 199'), findsNothing);
    expect(find.textContaining('عضو رقم 100'), findsNothing);
  });

  testWidgets('follow list still shows its empty state', (tester) async {
    await tester.pumpWidget(_app(FollowListView(
      users: const [],
      loading: false,
      errorMessage: null,
      followers: false,
      memberName: '',
      onRetry: () async {},
      onOpen: (_) {},
    )));
    await tester.pump();
    expect(find.text('لسه مش بيتابع حد'), findsOneWidget);
  });

  test('upload progress only rebuilds when the shown percent changes', () {
    expect(profileUploadProgressChanged(0.401, 0.404), isFalse);
    expect(profileUploadProgressChanged(0.401, 0.412), isTrue);
    expect(profileUploadProgressChanged(0, 0.001), isFalse);
    expect(profileUploadProgressChanged(0.994, 1), isTrue);
    expect(profileUploadProgressChanged(1, 1), isFalse);
  });

  testWidgets('crop sheet bounds the image decode', (tester) async {
    final png = base64Decode(
        'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8Xw8AAwMCAO+ip1sAAAAASUVORK5CYII=');
    await tester.pumpWidget(_app(SingleChildScrollView(
      child: ProfileCropSheet(bytes: png, kind: ProfileImageKind.avatar),
    )));
    await tester.pump();
    final image = tester.widget<Image>(find.byType(Image));
    expect(image.image, isA<ResizeImage>());
    expect((image.image as ResizeImage).width,
        ProfileImageRules.avatarMaxEdge * 2);
  });

  testWidgets(
      'customization: typing the handle does not re-partition frames, '
      'and equipping one still moves it out of the locked rows',
      (tester) async {
    tester.view.physicalSize = const Size(400, 2600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final frameA = _CountingFrame('frame_paid_a', 'إطار ألف');
    final frameB = _CountingFrame('frame_paid_b', 'إطار باء');
    final frames = <StoreItem>[frameA, frameB];

    await tester.pumpWidget(_app(_customization(frames)));
    await tester.pump();
    // Both locked: each carries its price pill.
    expect(find.text('500 نقطة'), findsNWidgets(2));
    final readsAfterFirstBuild = frameA.ownedReads + frameB.ownedReads;
    expect(readsAfterFirstBuild, greaterThan(0));

    // A keystroke in the handle field (no verdict to clear) must not
    // rebuild the page or recompute the partition.
    final handleField = find.byType(TextField).at(1);
    await tester.enterText(handleField, 'youssef2');
    await tester.pump();
    expect(frameA.ownedReads + frameB.ownedReads, readsAfterFirstBuild);

    // Rebuilding with the same frames list reuses the partition too.
    await tester.pumpWidget(_app(_customization(frames)));
    await tester.pump();
    expect(frameA.ownedReads + frameB.ownedReads, readsAfterFirstBuild);

    // A changed active frame invalidates it: frame A becomes owned
    // (choice, no price pill), frame B stays locked.
    await tester.pumpWidget(
        _app(_customization(frames, activeFrameId: 'frame_paid_a')));
    await tester.pump();
    expect(find.text('500 نقطة'), findsOneWidget);
    expect(find.text('إطار ألف'), findsOneWidget);
  });
}
