// Instrumented probe: prints the real layout numbers of the two arcade rooms
// so a change can be argued from geometry instead of from a frame.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quizspace_mobile/arcade/secret_word_engine.dart';
import 'package:quizspace_mobile/arcade/secret_word_progress.dart';
import 'package:quizspace_mobile/arcade/secret_word_stages.dart';
import 'package:quizspace_mobile/data/quizspace_repository.dart';
import 'package:quizspace_mobile/design/qs_experiments.dart';
import 'package:quizspace_mobile/design/qs_tokens.dart';
import 'package:quizspace_mobile/models/reward_models.dart';
import 'package:quizspace_mobile/screens/secret_word_screen.dart';
import 'package:quizspace_mobile/screens/word_hunter_screen.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _boardKey = Key('secret-word-board');

class _SwStub extends QuizSpaceRepository {
  _SwStub()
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
          {required String game, required int level, required int stars, GameRunTicket? ticket}) async =>
      {'stars_awarded': stars, 'total_stars': 42};
}

class _WhStub extends QuizSpaceRepository {
  _WhStub()
      : super(
            supabaseUrl: 'https://offline.invalid', supabaseAnonKey: 'offline');

  @override
  Future<GameProgress?> loadGameProgress(String game) async =>
      const GameProgress(clearedLevels: 4, stars: 9, totalStars: 30);

  @override
  Future<MiniGamePlay> claimMiniGamePlay(
          {required String game, required int score, GameRunTicket? ticket}) async =>
      const MiniGamePlay(
          ok: true,
          reason: null,
          coinsAwarded: 25,
          xpAwarded: 40,
          coins: 125,
          xp: 940,
          allowance: null);

  @override
  Future<Map<String, dynamic>> awardGameStars(
          {required String game, required int level, required int stars, GameRunTicket? ticket}) async =>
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

void _row(String label, WidgetTester tester, Finder finder) {
  if (finder.evaluate().isEmpty) {
    debugPrint('GEOM $label: absent');
    return;
  }
  final r = tester.getRect(finder.first);
  debugPrint('GEOM $label: top=${r.top.toStringAsFixed(1)} '
      'bottom=${r.bottom.toStringAsFixed(1)} '
      'w=${r.width.toStringAsFixed(1)} h=${r.height.toStringAsFixed(1)}');
}

Finder _byTypeName(String name) => find.byWidgetPredicate(
    (w) => w.runtimeType.toString() == name, description: name);

void main() {
  setUpAll(_loadFonts);

  testWidgets('hunt play geometry 390x844', (tester) async {
    SharedPreferences.setMockInitialValues({'qs_word_hunter_best': 850});
    tester.view.physicalSize = const Size(780, 1688);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(MaterialApp(
      theme: QsTheme.dark(),
      locale: const Locale('ar'),
      builder: (context, child) =>
          Directionality(textDirection: TextDirection.rtl, child: child!),
      home: Scaffold(
          body: SafeArea(child: WordHunterScreen(repository: _WhStub(), seed: 7))),
    ));
    for (var i = 0; i < 4; i++) {
      await tester.pump(const Duration(milliseconds: 250));
    }
    await tester.tap(find.text('ابدأ اللعب'));
    await tester.pump(const Duration(milliseconds: 200));
    await tester.pump(const Duration(milliseconds: 400));
    final tiles = find.byWidgetPredicate((widget) =>
        widget.key is ValueKey<String> &&
        (widget.key! as ValueKey<String>).value.startsWith('wh-tile-'));
    await tester.tap(tiles.first);
    await tester.pump(const Duration(milliseconds: 150));
    await tester.tap(tiles.at(1));
    await tester.pump(const Duration(milliseconds: 400));

    debugPrint('GEOM viewport: 390x844');
    _row('page', tester, find.byType(Scaffold));
    _row('scrollview', tester, find.byType(SingleChildScrollView));
    final pos = tester
        .state<ScrollableState>(find.byType(Scrollable).first)
        .position;
    debugPrint('GEOM scroll: viewport=${pos.viewportDimension.toStringAsFixed(1)} '
        'maxScroll=${pos.maxScrollExtent.toStringAsFixed(1)} '
        'pixels=${pos.pixels.toStringAsFixed(1)}');
    _row('header', tester, _byTypeName('_Header'));
    _row('statrow', tester, _byTypeName('_StatRow'));
    _row('timerbar', tester, _byTypeName('_TimerBar'));
    _row('category', tester, _byTypeName('_CategoryLine'));
    _row('slots', tester, _byTypeName('_SlotsRow'));
    _row('tiles', tester, _byTypeName('_TilesRow'));
    _row('tools', tester, _byTypeName('_ToolsRow'));
    final firstSlot = find.byWidgetPredicate((w) =>
        w.runtimeType.toString() == '_Slot' ||
        w.runtimeType.toString() == '_HuntSlot');
    if (firstSlot.evaluate().isNotEmpty) {
      _row('slot[0]', tester, firstSlot);
      if (firstSlot.evaluate().length > 1) {
        final a = tester.getRect(firstSlot.at(0));
        final b = tester.getRect(firstSlot.at(1));
        debugPrint('GEOM slot pitch=${(b.center.dx - a.center.dx).abs().toStringAsFixed(1)}');
      }
    }
    _row('tile[0]', tester, tiles);
    if (tiles.evaluate().length > 1) {
      final a = tester.getRect(tiles.at(0));
      final b = tester.getRect(tiles.at(1));
      debugPrint('GEOM tile pitch=${(b.center.dx - a.center.dx).abs().toStringAsFixed(1)}');
    }
  });

  for (final size in const [Size(390, 980), Size(320, 568)]) {
    testWidgets('secret word reveal geometry ${size.width.toInt()}', (tester) async {
      kSecretWordReferenceLayout = true;
      addTearDown(() => kSecretWordReferenceLayout = false);
      tester.view.physicalSize = Size(size.width * 2, size.height * 2);
      tester.view.devicePixelRatio = 2;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final puzzle = puzzleFromStage(secretWordStages.first);
      await tester.pumpWidget(MaterialApp(
        theme: QsTheme.dark(),
        locale: const Locale('ar'),
        builder: (context, child) =>
            Directionality(textDirection: TextDirection.rtl, child: child!),
        home: Scaffold(
            body: SafeArea(child: SecretWordScreen(repository: _SwStub()))),
      ));
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pump(const Duration(milliseconds: 300));
      await tester.tap(find.text('ابدأ اللعب'));
      await tester.pump(const Duration(milliseconds: 300));
      final rect = tester.getRect(find.byKey(_boardKey));
      final cell = rect.width / puzzle.columns;
      for (final word in puzzle.words) {
        final points = [
          for (final c in word.cells)
            rect.topLeft +
                Offset((puzzle.columns - 1 - c.$2) * cell + cell / 2,
                    c.$1 * cell + cell / 2)
        ];
        final g = await tester.startGesture(points.first);
        await tester.pump(const Duration(milliseconds: 40));
        for (var i = 1; i < points.length; i++) {
          await g.moveTo(points[i]);
          await tester.pump(const Duration(milliseconds: 40));
        }
        await g.up();
        await tester.pump(const Duration(milliseconds: 120));
      }
      await tester.pump(const Duration(milliseconds: 300));

      debugPrint('GEOM ==== secret word reveal '
          '${size.width.toInt()}x${size.height.toInt()}');
      final cubes = find.byWidgetPredicate((w) =>
          w.key is ValueKey<String> &&
          (w.key! as ValueKey<String>).value.startsWith('reveal-cube-'));
      final letters = find.byWidgetPredicate((w) =>
          w.key is ValueKey<String> &&
          (w.key! as ValueKey<String>).value.startsWith('reveal-letter-'));
      debugPrint('GEOM cubes=${cubes.evaluate().length} '
          'letters=${letters.evaluate().length}');
      _row('clue', tester, find.text(puzzle.riddle.question));
      if (cubes.evaluate().isNotEmpty) {
        _row('cube[0]', tester, cubes);
        if (cubes.evaluate().length > 1) {
          final a = tester.getRect(cubes.at(0));
          final b = tester.getRect(cubes.at(1));
          debugPrint('GEOM cube pitch='
              '${(b.center.dx - a.center.dx).abs().toStringAsFixed(1)}');
        }
        final deco = tester.widget<DecoratedBox>(find
            .descendant(of: cubes.first, matching: find.byType(DecoratedBox))
            .first);
        final box = deco.decoration as BoxDecoration;
        debugPrint('GEOM cube[0] fill=${box.color} border='
            '${(box.border as Border?)?.top.color}');
      }
      if (letters.evaluate().isNotEmpty) {
        _row('letter[0]', tester, letters);
        if (letters.evaluate().length > 1) {
          final a = tester.getRect(letters.at(0));
          final b = tester.getRect(letters.at(1));
          debugPrint('GEOM letter pitch='
              '${(b.center.dx - a.center.dx).abs().toStringAsFixed(1)}');
        }
      }
      _row('undo', tester, find.text('تراجع'));
      _row('check', tester, find.text('تحقق من كلمة السر'));
    });
  }
}
