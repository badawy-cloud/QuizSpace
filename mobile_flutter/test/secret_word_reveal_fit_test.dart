// The reveal page has to fit the phone it is given.
//
// The page clears away and leaves the clue, the cubes and the letters on the
// sheet with the actions at the bottom, and it never scrolls: the player asked
// to reach the words without a scroll, and an action hidden under a fold is
// worse than a smaller piece. That promise is checked here across every stage
// at the smallest phone the app supports (320x568) and at the design phone
// (390x844): nothing overflows, nothing scrolls, the confirm action is on
// screen, the cubes stay on one row, and a cube is still big enough to hit.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quizspace_mobile/arcade/secret_word_cards.dart';
import 'package:quizspace_mobile/arcade/secret_word_engine.dart';
import 'package:quizspace_mobile/arcade/secret_word_stages.dart';
import 'package:quizspace_mobile/design/qs_tokens.dart';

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

Future<void> _pumpReveal(
    WidgetTester tester, SecretWordPuzzle puzzle, Size size) async {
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
        child: SwSecretReveal(
          clue: puzzle.riddle.question,
          slots: [for (var i = 0; i < puzzle.answer.length; i++) null],
          hintSlots: 0,
          tray: [
            for (final letter in puzzle.leftoverLetters)
              (letter: letter, spent: false)
          ],
          accent: const Color(0xFFC79A3C),
          canRevealLetter: true,
          onPick: (_) {},
          onUndo: () {},
          onClear: () {},
          onCheck: () {},
          onRevealLetter: () {},
        ),
      ),
    ),
  ));
  await tester.pump(const Duration(milliseconds: 400));
  await tester.pump(const Duration(milliseconds: 400));
}

void main() {
  setUpAll(_loadFonts);

  for (final size in const [Size(320, 568), Size(390, 844), Size(390, 980)]) {
    testWidgets(
        'every stage\'s reveal fits ${size.width.toInt()}x${size.height.toInt()}',
        (tester) async {
      for (var i = 0; i < secretWordStages.length; i++) {
        final puzzle = puzzleFromStage(secretWordStages[i]);
        await _pumpReveal(tester, puzzle, size);
        final where = 'stage ${i + 1} at '
            '${size.width.toInt()}x${size.height.toInt()}';
        expect(tester.takeException(), isNull, reason: where);
        expect(find.byType(Scrollable), findsNothing,
            reason: 'the reveal page scrolls: $where');

        final confirm = find.text('تحقق من كلمة السر');
        expect(confirm, findsOneWidget, reason: where);
        expect(tester.getRect(confirm).bottom, lessThanOrEqualTo(size.height),
            reason: 'the confirm action is under the fold: $where');

        final cubes = find.byWidgetPredicate((widget) =>
            widget.key is ValueKey<String> &&
            (widget.key! as ValueKey<String>).value.startsWith('reveal-cube-'));
        expect(cubes.evaluate().length, puzzle.answer.length, reason: where);
        final firstTop = tester.getRect(cubes.first).top;
        for (var c = 1; c < cubes.evaluate().length; c++) {
          expect(tester.getRect(cubes.at(c)).top, moreOrLessEquals(firstTop),
              reason: 'the cubes wrapped onto a second row: $where');
        }
        final cube = tester.getRect(cubes.first);
        expect(cube.width, greaterThanOrEqualTo(34),
            reason: 'a cube is too small to hit: $where');
        expect(cube.width, lessThanOrEqualTo(56), reason: where);

        final letters = find.byWidgetPredicate((widget) =>
            widget.key is ValueKey<String> &&
            (widget.key! as ValueKey<String>)
                .value
                .startsWith('reveal-letter-'));
        final tile = tester.getRect(letters.first);
        expect(tile.width, greaterThanOrEqualTo(44),
            reason: 'a letter is too small to hit: $where');
        expect(tile.width, lessThanOrEqualTo(72), reason: where);
        expect(tile.bottom, lessThanOrEqualTo(size.height), reason: where);
      }
    });
  }
}
