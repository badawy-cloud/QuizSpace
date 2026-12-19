// The profile snow globe: tapping the avatar opens it, the snow is
// really there, dragging and flinging it shakes the flakes without
// breaking, and reduced motion keeps the snow still.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quizspace_mobile/design/qs_tokens.dart';
import 'package:quizspace_mobile/design/qs_widgets.dart';
import 'package:quizspace_mobile/models/profile_models.dart';
import 'package:quizspace_mobile/screens/profile_screen.dart';
import 'package:quizspace_mobile/widgets/profile_snow_globe.dart';

Widget host(Widget child, {bool reducedMotion = false}) {
  return MaterialApp(
    theme: QsTheme.light(),
    home: Builder(
      builder: (context) => MediaQuery(
        data: MediaQuery.of(context).copyWith(disableAnimations: reducedMotion),
        child: Directionality(
          textDirection: TextDirection.rtl,
          child: Scaffold(body: child),
        ),
      ),
    ),
  );
}

ProfileView profileView() {
  return ProfileView(
    profile: ProfileModel(
      id: 'me',
      name: 'يوسف بدوي',
      customId: 'youssef',
      bio: '',
      location: '',
      photoUrl: '',
      coverUrl: '',
      activeFrameId: 'frame_royal_emerald',
      isPremium: false,
      isFounder: true,
      isAdmin: false,
      xp: 2450,
      createdQuizzes: const [],
      completions: const [],
    ),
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

QsSnowPainter snowPainter(WidgetTester tester) {
  final paint = tester.widget<CustomPaint>(
    find.descendant(
      of: find.byType(QsSnowGlobe),
      matching: find.byType(CustomPaint),
    ),
  );
  return paint.painter! as QsSnowPainter;
}

void main() {
  testWidgets('tapping the profile avatar opens the snow globe',
      (tester) async {
    await tester.pumpWidget(host(profileView()));
    await tester.pump(const Duration(milliseconds: 500));

    expect(find.byType(QsSnowGlobe), findsNothing);
    await tester.tap(find.byType(QsSnowGlobeAvatarTap));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    expect(find.byType(QsSnowGlobe), findsOneWidget);
    expect(find.text('كرة التلج'), findsOneWidget);
    expect(find.text('اسحب الكرة وهزها عشان التلج يتحرك'), findsOneWidget);
    // The equipped frame stands inside the glass with the photo.
    expect(
      find.descendant(
          of: find.byType(QsSnowGlobe), matching: find.byType(QsAvatar)),
      findsOneWidget,
    );
    // The snow exists, at the count the globe promises.
    expect(snowPainter(tester).flakes.length, QsSnowGlobe.particleCount);
    expect(tester.takeException(), isNull);

    // Close it again and let the route finish leaving.
    await tester.tap(find.text('إغلاق'));
    await tester.pumpAndSettle();
    expect(find.byType(QsSnowGlobe), findsNothing);
  });

  testWidgets('dragging and flinging the globe shakes the snow safely',
      (tester) async {
    await tester.pumpWidget(host(
      const Center(
        child: QsSnowGlobe(name: 'يوسف بدوي', diameter: 280),
      ),
    ));
    await tester.pump(const Duration(milliseconds: 300));
    final before =
        snowPainter(tester).flakes.map((f) => Offset(f.x, f.y)).toList();

    await tester.drag(find.byType(QsSnowGlobe), const Offset(140, -90));
    await tester.pump(const Duration(milliseconds: 120));
    await tester.fling(find.byType(QsSnowGlobe), const Offset(-160, 60), 900);
    await tester.pump(const Duration(milliseconds: 500));

    expect(tester.takeException(), isNull);
    final after =
        snowPainter(tester).flakes.map((f) => Offset(f.x, f.y)).toList();
    var moved = 0;
    for (var i = 0; i < before.length; i++) {
      if ((after[i] - before[i]).distance > 0.01) moved++;
    }
    expect(moved, greaterThan(20),
        reason: 'the shake should move a good share of the snow');

    // Left alone, the snow settles and the ticker stops: the whole
    // tree can settle instead of animating forever.
    await tester.pumpAndSettle(const Duration(milliseconds: 100),
        EnginePhase.sendSemanticsUpdate, const Duration(seconds: 30));
    expect(snowPainter(tester).flakes.every((f) => f.settled), isTrue);
    expect(tester.takeException(), isNull);
  });

  testWidgets('reduced motion draws static snow that drags cannot move',
      (tester) async {
    await tester.pumpWidget(host(
      const Center(
        child: QsSnowGlobe(name: 'يوسف بدوي', diameter: 280),
      ),
      reducedMotion: true,
    ));
    await tester.pump();
    final before =
        snowPainter(tester).flakes.map((f) => Offset(f.x, f.y)).toList();
    expect(before.length, QsSnowGlobe.particleCount);

    await tester.drag(find.byType(QsSnowGlobe), const Offset(140, -90));
    await tester.pump(const Duration(milliseconds: 500));

    final after =
        snowPainter(tester).flakes.map((f) => Offset(f.x, f.y)).toList();
    expect(after, before);
    expect(tester.takeException(), isNull);
  });
}
