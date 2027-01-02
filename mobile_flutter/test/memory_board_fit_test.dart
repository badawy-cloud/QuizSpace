// The memory room's board takes the page it is given, and the worst case is
// twenty-four cards on the smallest phone the app supports.
//
// The room is tapped constantly, so the check is not only that nothing
// overflows: every card has to stay a target a thumb can hit, and the page
// must not start scrolling to reach the last row.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quizspace_mobile/data/quizspace_repository.dart';
import 'package:quizspace_mobile/design/qs_tokens.dart';
import 'package:quizspace_mobile/models/reward_models.dart';
import 'package:quizspace_mobile/screens/memory_game_screen.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Stub extends QuizSpaceRepository {
  _Stub()
      : super(
            supabaseUrl: 'https://offline.invalid', supabaseAnonKey: 'offline');

  @override
  Future<GameProgress?> loadGameProgress(String game) async =>
      const GameProgress(clearedLevels: 9, stars: 12, totalStars: 30);

  @override
  Future<MiniGamePlay> claimMiniGamePlay(
          {required String game, required int score, GameRunTicket? ticket}) async =>
      const MiniGamePlay(
          ok: true,
          reason: null,
          coinsAwarded: 40,
          xpAwarded: 64,
          coins: 140,
          xp: 964,
          allowance: null);

  @override
  Future<Map<String, dynamic>> awardGameStars(
          {required String game,
          required int level,
          required int stars, GameRunTicket? ticket}) async =>
      {'stars_awarded': stars, 'total_stars': 42};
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
  final flutterRoot = Platform.environment['FLUTTER_ROOT'];
  for (final path in [
    if (flutterRoot != null)
      '$flutterRoot/bin/cache/artifacts/material_fonts/'
          'MaterialIcons-Regular.otf',
    '/tmp/fsdk/flutter/bin/cache/artifacts/material_fonts/'
        'MaterialIcons-Regular.otf',
  ]) {
    final icons = File(path);
    if (!icons.existsSync()) continue;
    final loader = FontLoader('MaterialIcons')
      ..addFont(Future.value(ByteData.sublistView(icons.readAsBytesSync())));
    await loader.load();
    break;
  }
}

void main() {
  setUpAll(_loadFonts);
  setUp(() => SharedPreferences.setMockInitialValues({}));

  for (final size in const [Size(320, 568), Size(360, 800), Size(390, 844)]) {
    for (final level in const [3, 9]) {
      final cards = level == 3 ? 16 : 24;
      testWidgets('the ${cards ~/ 2}-pair board fits ${size.width.toInt()}',
          (tester) async {
        tester.view.physicalSize = size * 2;
        tester.view.devicePixelRatio = 2;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        await tester.pumpWidget(MaterialApp(
          theme: QsTheme.light(),
          locale: const Locale('ar'),
          builder: (context, child) =>
              Directionality(textDirection: TextDirection.rtl, child: child!),
          home: Scaffold(
            body: SafeArea(
              child: MemoryGameScreen(
                  repository: _Stub(), seed: 11, initialLevel: level),
            ),
          ),
        ));
        await tester.pump(const Duration(milliseconds: 900));
        await tester.tap(find.text('ابدأ اللعب'));
        await tester.pump(const Duration(milliseconds: 750));
        await tester.pump(const Duration(milliseconds: 400));

        final where = '${size.width.toInt()}x${size.height.toInt()}';
        expect(find.byKey(Key('memory-card-${cards - 1}')), findsOneWidget,
            reason: 'the board did not deal: $where');
        expect(tester.takeException(), isNull, reason: where);
        expect(find.byType(Scrollable), findsNothing,
            reason: 'the board scrolls: $where');

        // A pair is two identical things, so every cell on the board is the
        // same box: the card sizes to its column, never to its content
        // (main, 2026-12-27).
        final first = tester.getRect(find.byKey(const Key('memory-card-0')));
        for (var i = 1; i < cards; i++) {
          final rect = tester.getRect(find.byKey(Key('memory-card-$i')));
          expect(rect.width, moreOrLessEquals(first.width, epsilon: .01),
              reason: 'card $i is a different width from card 0: $where');
          expect(rect.height, moreOrLessEquals(first.height, epsilon: .01),
              reason: 'card $i is a different height from card 0: $where');
        }

        for (var i = 0; i < cards; i++) {
          final rect = tester.getRect(find.byKey(Key('memory-card-$i')));
          expect(rect.width, greaterThanOrEqualTo(44),
              reason: 'card $i is too small to hit: $where');
          expect(rect.height, greaterThanOrEqualTo(44),
              reason: 'card $i is too short to hit: $where');
          expect(rect.bottom, lessThanOrEqualTo(size.height),
              reason: 'card $i is under the fold: $where');
        }

        // Every card, turned over: the label has to be whole on the card. A
        // label cut to its first word is the first thing a player sees on a
        // small phone (main, 2026-12-27).
        for (var i = 0; i < cards; i++) {
          await tester.tap(find.byKey(Key('memory-card-$i')));
          await tester.pump(const Duration(milliseconds: 300));
          final paragraph = tester.renderObject<RenderParagraph>(find
              .descendant(
                  of: find.byKey(Key('memory-card-$i')),
                  matching: find.byType(RichText))
              .first);
          expect(paragraph.didExceedMaxLines, isFalse,
              reason: 'card $i label is cut: $where');
          expect(paragraph.size.height, greaterThan(0), reason: where);
        }
        expect(tester.takeException(), isNull, reason: where);
      });
    }
  }
}
