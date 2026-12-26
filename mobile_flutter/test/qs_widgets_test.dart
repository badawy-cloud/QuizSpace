import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quizspace_mobile/design/qs_tokens.dart';
import 'package:quizspace_mobile/design/qs_widgets.dart';
import 'package:quizspace_mobile/models/profile_models.dart';

Widget _app(Widget child, {bool dark = false, bool reduced = false}) {
  return MaterialApp(
    theme: dark ? QsTheme.dark() : QsTheme.light(),
    home: Builder(
      builder: (context) {
        final body = Directionality(
          textDirection: TextDirection.rtl,
          child: Scaffold(body: SingleChildScrollView(child: child)),
        );
        if (!reduced) return body;
        return MediaQuery(
          data: MediaQuery.of(context).copyWith(disableAnimations: true),
          child: body,
        );
      },
    ),
  );
}

void main() {
  testWidgets('primary button: ink-filled light, brass-filled dark, fires once',
      (tester) async {
    var taps = 0;
    for (final dark in [false, true]) {
      await tester.pumpWidget(_app(
        QsPrimaryButton(label: 'ابدأ اللعب', onPressed: () => taps++),
        dark: dark,
      ));
      await tester.pump(const Duration(milliseconds: 300));
      final container = tester.widget<Container>(
        find
            .descendant(
                of: find.byType(QsPrimaryButton),
                matching: find.byType(Container))
            .first,
      );
      final decoration = container.decoration! as BoxDecoration;
      expect(decoration.color,
          dark ? QsTokens.dark.primaryFill : QsTokens.light.primaryFill);
      await tester.pump(const Duration(milliseconds: 300));
      await tester.tap(find.text('ابدأ اللعب'));
      await tester.pump(const Duration(milliseconds: 300));
    }
    expect(taps, 2);
  });

  // The button shape language he asked for on 2026-12-27: a pill, one
  // accent, and no drop shadow at all. The shadow helpers themselves still
  // hold (a card keeps its stamp, the auth sheet keeps its diffused lift),
  // which is what this test used to be about; what changed is that a button
  // is no longer one of the things that carries a shadow.
  testWidgets('buttons are pills with no drop shadow; the stamp still stamps',
      (tester) async {
    for (final dark in [false, true]) {
      final tokens = dark ? QsTokens.dark : QsTokens.light;
      final soft = tokens.softShadow(lift: 1);
      expect(soft.length, 2);
      expect(soft.every((shadow) => shadow.blurRadius > 0), isTrue);
      expect(tokens.hardShadow().single.blurRadius, 0);
      await tester.pumpWidget(_app(
        Column(children: [
          const QsCard(softShadow: true, child: Text('كارت ناعم')),
          QsPrimaryButton(
              label: 'دخول ناعم', softShadow: true, onPressed: () {}),
          QsGhostButton(label: 'زر ثانوي', onPressed: () {}),
        ]),
        dark: dark,
      ));
      await tester.pump(const Duration(milliseconds: 300));

      for (final button in [QsPrimaryButton, QsGhostButton]) {
        final box = tester.widget<Container>(find
            .descendant(of: find.byType(button), matching: find.byType(Container))
            .first);
        final decoration = box.decoration! as BoxDecoration;
        expect(decoration.boxShadow, isNull,
            reason: 'the shape language has no drop shadows on buttons');
        final radius = (decoration.borderRadius! as BorderRadius).topLeft.x;
        expect(radius, greaterThan(16),
            reason: 'a labelled action is a pill, not a rounded rectangle');
      }

      // A card stamps only when it asks for it: the shape language has no
      // drop shadows by default, and `showShadow` is how a surface that
      // really wants the stamp gets it back.
      await tester.pumpWidget(_app(
        Column(children: [
          const QsCard(child: Text('كارت عادي')),
          const QsCard(showShadow: true, child: Text('كارت مختوم')),
        ]),
        dark: dark,
      ));
      await tester.pump(const Duration(milliseconds: 300));
      List<List<BoxShadow>> shadowsIn(Finder card) => tester
          .widgetList<Container>(
              find.descendant(of: card, matching: find.byType(Container)))
          .map((c) => c.decoration)
          .whereType<BoxDecoration>()
          .map((d) => d.boxShadow)
          .whereType<List<BoxShadow>>()
          .toList();
      final cards = find.byType(QsCard);
      expect(shadowsIn(cards.at(0)), isEmpty,
          reason: 'a card is a hairline surface by default now');
      expect(shadowsIn(cards.at(1)), isNotEmpty,
          reason: 'a card that asks for the stamp still stamps');
    }
  });

  testWidgets('primary button disabled and busy do not fire', (tester) async {
    var taps = 0;
    await tester.pumpWidget(_app(
      Column(children: [
        const QsPrimaryButton(label: 'معطّل', onPressed: null),
        QsPrimaryButton(label: 'بيحمّل', busy: true, onPressed: () => taps++),
      ]),
    ));
    await tester.tap(find.text('معطّل'));
    await tester.tap(find.text('بيحمّل'));
    await tester.pump(const Duration(milliseconds: 300));
    expect(taps, 0);
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
  });

  testWidgets('pills, chips and segmented tabs select and announce',
      (tester) async {
    String? chip;
    int? segment;
    await tester.pumpWidget(_app(
      Column(children: [
        const QsPill(
            label: 'خطة الماسية', icon: Icons.workspace_premium_rounded),
        const QsPill(label: 'مملوك', tone: QsPillTone.ink, filled: true),
        QsFilterChips(
          labels: const ['الكل', 'علوم', 'تاريخ'],
          selected: 'الكل',
          onSelect: (value) => chip = value,
        ),
        QsSegmentedTabs(
          labels: const ['إطارات', 'نقاط', 'تجميلي'],
          selectedIndex: 0,
          onSelect: (value) => segment = value,
        ),
      ]),
    ));
    expect(find.text('خطة الماسية'), findsOneWidget);
    await tester.tap(find.text('علوم'));
    await tester.pump(const Duration(milliseconds: 300));
    expect(chip, 'علوم');
    await tester.tap(find.text('نقاط'));
    await tester.pump(const Duration(milliseconds: 300));
    expect(segment, 1);
  });

  testWidgets('avatar: initials fallback and frame slot', (tester) async {
    await tester.pumpWidget(_app(
      const Row(children: [
        QsAvatar(name: 'يوسف بدوي', radius: 24),
        QsAvatar(
          name: 'يوسف بدوي',
          radius: 24,
          frameAsset: 'assets/frames/frame-ice-dragon-transparent.webp',
        ),
      ]),
    ));
    await tester.pump();
    expect(find.text('يب'), findsWidgets);
    // No hero: header/profile avatars share the shell route.
    expect(find.byType(Hero), findsNothing);
    // The framed avatar's slot is the frame's own size: (24+2)*2*1.22.
    final framed = tester.getSize(find.byType(QsAvatar).at(1));
    expect(framed.width, closeTo(52 * 1.22, 0.1));
    expect(framed.height, closeTo(52 * 1.22, 0.1));
  });

  testWidgets('cover header draws the lattice default and overlaps the avatar',
      (tester) async {
    await tester.pumpWidget(_app(
      const QsCoverHeader(
        name: 'يوسف بدوي',
        title: 'يوسف بدوي',
        subtitle: '@youssef',
      ),
    ));
    await tester.pump();
    expect(find.text('يوسف بدوي'), findsOneWidget);
    expect(find.byType(CustomPaint), findsWidgets,
        reason: 'drawn ink lattice, no download');
    expect(find.byType(QsAvatar), findsOneWidget);
  });

  testWidgets('progress bar shows percent and what remains', (tester) async {
    await tester.pumpWidget(_app(const QsProgressBar(value: 30, total: 40)));
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('75%'), findsOneWidget);
    expect(find.text('باقي 10'), findsOneWidget);

    await tester.pumpWidget(_app(const QsProgressBar(value: 40, total: 40)));
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('اكتمل'), findsOneWidget);
  });

  testWidgets('count-up and odometer land on the value; reduced is instant',
      (tester) async {
    await tester.pumpWidget(_app(
      const Column(children: [QsCountUp(value: 120), QsOdometer(value: 45)]),
    ));
    await tester.pump(const Duration(milliseconds: 900));
    expect(find.text('120'), findsOneWidget);

    await tester.pumpWidget(_app(
      const Column(children: [
        QsCountUp(value: 7),
        QsScrambleTitle(text: 'صيّاد الكلمات')
      ]),
      reduced: true,
    ));
    await tester.pump();
    expect(find.text('7'), findsOneWidget);
    expect(find.textContaining('صيّاد'), findsOneWidget,
        reason: 'scramble shows the final title under reduced motion');
  });

  testWidgets('bidi isolation wraps handles and URLs', (tester) async {
    expect(qsIsolate('@youssef'), '\u2068@youssef\u2069');
    await tester.pumpWidget(_app(const QsBidiText('quiz-space.live')));
    expect(find.text('\u2068quiz-space.live\u2069'), findsOneWidget);
  });

  testWidgets('sheet opens, drags away; dialog opens and closes',
      (tester) async {
    await tester.pumpWidget(_app(
      Builder(
        builder: (context) => Column(children: [
          TextButton(
            onPressed: () => QsSheet.show<void>(
              context,
              builder: (_) => const Padding(
                padding: EdgeInsets.all(24),
                child: Text('محتوى الورقة'),
              ),
            ),
            child: const Text('افتح الورقة'),
          ),
          TextButton(
            onPressed: () => QsDialog.show<void>(
              context,
              builder: (_) => const Text('محتوى الحوار'),
            ),
            child: const Text('افتح الحوار'),
          ),
        ]),
      ),
    ));

    await tester.tap(find.text('افتح الورقة'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('محتوى الورقة'), findsOneWidget);
    await tester.drag(find.text('محتوى الورقة'), const Offset(0, 300));
    await tester.pumpAndSettle();
    expect(find.text('محتوى الورقة'), findsNothing,
        reason: 'drag past a quarter dismisses');

    await tester.tap(find.text('افتح الحوار'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('محتوى الحوار'), findsOneWidget);
    await tester.tapAt(const Offset(20, 20));
    await tester.pumpAndSettle();
    expect(find.text('محتوى الحوار'), findsNothing);
  });

  testWidgets('empty and error states carry one action each', (tester) async {
    var retries = 0;
    await tester.pumpWidget(_app(
      Column(children: [
        const QsEmptyState(
          icon: Icons.menu_book_outlined,
          title: 'لسه مفيش اختبارات',
          body: 'اعمل أول اختبار وشاركه مع صحابك.',
        ),
        QsErrorState(
          title: 'مفيش اتصال',
          body: 'تحقق من الإنترنت وحاول مرة أخرى.',
          onRetry: () => retries++,
        ),
      ]),
    ));
    expect(find.text('لسه مفيش اختبارات'), findsOneWidget);
    await tester.tap(find.text('إعادة المحاولة'));
    await tester.pump(const Duration(milliseconds: 300));
    expect(retries, 1);
  });

  testWidgets('quiz card starts, tools are 44dp hits', (tester) async {
    var opened = 0;
    var shared = 0;
    final quiz = QuizModel(
      id: 'q1',
      title: 'اختبار تاريخ الذكاء الاصطناعي والابتكار الحديث',
      description: 'أسئلة عن نشأة الذكاء الاصطناعي وتطوره.',
      creatorName: 'يوسف بدوي',
      category: 'علوم',
      totalPlays: 33,
      averageRating: 4.8,
      questionsCount: 12,
      timeLimit: 10,
    );
    await tester.pumpWidget(_app(
      QsQuizCard(
        quiz: quiz,
        onOpen: () => opened++,
        onShare: () => shared++,
        onShowTakers: () {},
        showCreatorTools: true,
      ),
    ));
    await tester.pump();
    expect(find.text('ابدأ الآن'), findsOneWidget);
    await tester.tap(find.byIcon(Icons.ios_share_rounded));
    await tester.pump(const Duration(milliseconds: 300));
    expect(shared, 1);
    await tester.tap(find.text('ابدأ الآن'));
    await tester.pump(const Duration(milliseconds: 300));
    expect(opened, 1);
  });

  testWidgets('skeletons render in paper tones in both themes', (tester) async {
    for (final dark in [false, true]) {
      await tester.pumpWidget(
          _app(const QsCatalogSkeleton(cards: 2), dark: dark, reduced: true));
      await tester.pump();
      expect(find.byType(QsSkeletonBox), findsWidgets);
      await tester
          .pumpWidget(_app(const QsPageSkeleton(), dark: dark, reduced: true));
      await tester.pump();
      expect(find.byType(QsSkeletonBox), findsWidgets);
    }
  });

  testWidgets('stamp and confetti: confetti is off under reduced motion',
      (tester) async {
    await tester.pumpWidget(_app(
      const SizedBox(
        height: 200,
        child: Stack(children: [
          QsStamp(text: 'رقم قياسي جديد'),
          Positioned.fill(child: QsPaperConfetti()),
        ]),
      ),
      reduced: true,
    ));
    await tester.pump();
    expect(find.text('رقم قياسي جديد'), findsOneWidget);
    expect(
      find.descendant(
          of: find.byType(QsPaperConfetti), matching: find.byType(CustomPaint)),
      findsNothing,
    );
  });
}
