// A finished stage in both themes, at 390: the overlay a player sees when the
// password is accepted. A capture tool, not a test.
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quizspace_mobile/arcade/secret_word_engine.dart';
import 'package:quizspace_mobile/arcade/secret_word_progress.dart';
import 'package:quizspace_mobile/arcade/secret_word_stages.dart';
import 'package:quizspace_mobile/data/quizspace_repository.dart';
import 'package:quizspace_mobile/design/qs_tokens.dart';
import 'package:quizspace_mobile/models/reward_models.dart';
import 'package:quizspace_mobile/screens/secret_word_screen.dart';

const _boardKey = Key('secret-word-board');
const _shot = Key('shot');

class _Stub extends QuizSpaceRepository {
  _Stub()
      : super(
            supabaseUrl: 'https://offline.invalid', supabaseAnonKey: 'offline');

  @override
  Future<SecretWordProgress?> loadSecretWordProgress() async =>
      SecretWordProgress.empty;

  @override
  Future<SecretWordClearResult> clearSecretWordStage(
          {required int stage,
          required int score,
          required int hintsUsed,
          required int wrongAttempts, String? expectedUid}) async =>
      SecretWordClearResult(ok: true, progress: SecretWordProgress.empty.record(stage, 3));

  @override
  Future<MiniGamePlay> claimMiniGamePlay(
          {required String game, required int score, GameRunTicket? ticket}) async =>
      const MiniGamePlay(
          ok: true,
          reason: null,
          coinsAwarded: 12,
          xpAwarded: 30,
          coins: 120,
          xp: 900,
          allowance: null);

  @override
  Future<Map<String, dynamic>> awardGameStars(
          {required String game,
          required int level,
          required int stars, GameRunTicket? ticket}) async =>
      {'stars_awarded': 3, 'total_stars': 42};
}

Offset _centre(WidgetTester tester, SecretWordPuzzle puzzle, (int, int) cell) {
  final rect = tester.getRect(find.byKey(_boardKey));
  final size = rect.width / puzzle.columns;
  final drawnColumn = puzzle.columns - 1 - cell.$2;
  return rect.topLeft +
      Offset(drawnColumn * size + size / 2, cell.$1 * size + size / 2);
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
      ..addFont(
          Future.value(ByteData.sublistView(File(icons).readAsBytesSync())));
    await loader.load();
  }
}

Future<void> _playToClear(WidgetTester tester, ThemeData theme) async {
  tester.view.physicalSize = const Size(390 * 2, 900 * 2);
  tester.view.devicePixelRatio = 2;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);

  final puzzle = puzzleFromStage(secretWordStages.first);
  await tester.pumpWidget(RepaintBoundary(
    key: _shot,
    child: MaterialApp(
      theme: theme,
      locale: const Locale('ar'),
      builder: (context, child) => Directionality(
        textDirection: TextDirection.rtl,
        child: child ?? const SizedBox.shrink(),
      ),
      home: Scaffold(
          body: SafeArea(child: SecretWordScreen(repository: _Stub()))),
    ),
  ));
  await tester.pump(const Duration(milliseconds: 300));
  await tester.pump(const Duration(milliseconds: 300));
  // The start envelope covers the board until it is opened.
  await tester.tap(find.text('ابدأ اللعب'));
  await tester.pump(const Duration(milliseconds: 300));

  for (final word in puzzle.words) {
    final points = [
      for (final cell in word.cells) _centre(tester, puzzle, cell)
    ];
    final gesture = await tester.startGesture(points.first);
    await tester.pump(const Duration(milliseconds: 40));
    for (var i = 1; i < points.length; i++) {
      await gesture.moveTo(points[i]);
      await tester.pump(const Duration(milliseconds: 40));
    }
    await gesture.up();
    await tester.pump(const Duration(milliseconds: 120));
  }

  final used = <int>{};
  for (final letter in puzzle.answer.split('')) {
    for (var i = 0; i < puzzle.leftoverLetters.length; i++) {
      if (used.contains(i) || puzzle.leftoverLetters[i] != letter) continue;
      final tile = find.byKey(ValueKey('bank-$i'));
      if (tile.evaluate().isEmpty) continue;
      await tester.ensureVisible(tile);
      await tester.pump(const Duration(milliseconds: 60));
      await tester.tap(tile);
      await tester.pump(const Duration(milliseconds: 60));
      used.add(i);
      break;
    }
  }
  final confirm = find.text('تحقق من كلمة السر');
  await tester.ensureVisible(confirm);
  await tester.pump(const Duration(milliseconds: 60));
  await tester.tap(confirm);
  await tester.pump(const Duration(milliseconds: 400));
  await tester.pump(const Duration(milliseconds: 400));
}

Future<void> _capture(WidgetTester tester, String name) async {
  await tester.runAsync(() async {
    final boundary =
        tester.renderObject<RenderRepaintBoundary>(find.byKey(_shot));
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

  testWidgets('finished light', (tester) async {
    await _playToClear(tester, QsTheme.light());
    expect(find.textContaining('خلصت المرحلة'), findsOneWidget);
    // The answer's chips read in the order the word is spelled: the first
    // letter is the rightmost chip on an Arabic page.
    final puzzle = puzzleFromStage(secretWordStages.first);
    final first = tester.getRect(find.text(puzzle.answer[0]).last);
    final last =
        tester.getRect(find.text(puzzle.answer[puzzle.answer.length - 1]).last);
    debugPrint(
        'first letter dx=${first.center.dx} last letter dx=${last.center.dx}');
    expect(first.center.dx, greaterThan(last.center.dx),
        reason: 'the answer chips read backwards');
    await _capture(tester, 'finished-light.png');
  });
  testWidgets('finished dark', (tester) async {
    await _playToClear(tester, QsTheme.dark());
    await _capture(tester, 'finished-dark.png');
  });
}
