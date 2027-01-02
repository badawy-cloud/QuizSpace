// The arcade's two faces: what is read uses the body face, what carries weight
// uses the display face, and the screen's own text proves it.

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quizspace_mobile/design/qs_game_type.dart';
import 'package:quizspace_mobile/design/qs_tokens.dart';
import 'package:quizspace_mobile/design/qs_experiments.dart';
import 'package:quizspace_mobile/screens/secret_word_screen.dart';
import 'package:quizspace_mobile/data/quizspace_repository.dart';
import 'package:quizspace_mobile/models/reward_models.dart';

class _StubRepository extends QuizSpaceRepository {
  _StubRepository() : super(supabaseUrl: 'https://offline.invalid', supabaseAnonKey: 'offline');

  @override
  Future<MiniGamePlay> claimMiniGamePlay({required String game, required int score, GameRunTicket? ticket}) async =>
      const MiniGamePlay(ok: true, reason: null, coinsAwarded: 0, xpAwarded: 0, coins: 0, xp: 0, allowance: null);

  @override
  Future<Map<String, dynamic>> awardGameStars({required String game, required int level, required int stars, GameRunTicket? ticket}) async =>
      {'stars_awarded': 0, 'total_stars': 0};
}

void main() {
  // The older layout's faces: its title and its drag hint. The design file's
  // layout is the default now, so this asks for the older one by name.
  setUp(() => kSecretWordReferenceLayout = false);
  tearDown(() => kSecretWordReferenceLayout = true);

  test('every style names its family, and the two are never mixed', () {
    final t = QsTheme.light().extension<QsTokens>()!;
    expect(GameType.heading(t).fontFamily, gameDisplayFamily);
    expect(GameType.number(t).fontFamily, gameDisplayFamily);
    expect(GameType.label(t).fontFamily, gameBodyFamily);
    expect(GameType.body(t).fontFamily, gameBodyFamily);
    expect(GameType.letter(t, size: 20).fontFamily, gameBodyFamily);
    // The display face is for weight; nothing that is read line by line is set in it.
    expect(GameType.body(t).fontFamily, isNot(gameDisplayFamily));
  });

  testWidgets('the screen sets its heading in the display face and its text in the body face', (tester) async {
    tester.view.physicalSize = const Size(1023.75, 2215.5);
    tester.view.devicePixelRatio = 2.625;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(MaterialApp(
      theme: QsTheme.light(),
      home: SecretWordScreen(repository: _StubRepository(), seed: 11),
    ));
    await tester.pump(const Duration(milliseconds: 400));

    final heading = tester.widget<Text>(find.text('كلمة السر'));
    expect(heading.style?.fontFamily, gameDisplayFamily);

    final hintLine = tester.widget<Text>(find.textContaining('اسحب صباعك على حروف الكلمة'));
    expect(hintLine.style?.fontFamily, gameBodyFamily);
  });
}
