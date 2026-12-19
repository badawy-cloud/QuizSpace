// The design file's layout is what the app opens with.
//
// This file never touches the flag: that is the point. It asks the question a
// release asks, which is what a build that says nothing gets.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quizspace_mobile/arcade/secret_word_cards.dart';
import 'package:quizspace_mobile/arcade/secret_word_progress.dart';
import 'package:quizspace_mobile/data/quizspace_repository.dart';
import 'package:quizspace_mobile/design/qs_experiments.dart';
import 'package:quizspace_mobile/design/qs_tokens.dart';
import 'package:quizspace_mobile/screens/secret_word_screen.dart';

class _Stub extends QuizSpaceRepository {
  _Stub()
      : super(
            supabaseUrl: 'https://offline.invalid', supabaseAnonKey: 'offline');

  @override
  Future<SecretWordProgress?> loadSecretWordProgress() async =>
      SecretWordProgress.empty;
}

void main() {
  test('the design file layout is the default', () {
    expect(kSecretWordReferenceLayout, isTrue,
        reason: 'a build with no flag would ship the old layout');
  });

  testWidgets('the game opens in the new layout with the flag untouched',
      (tester) async {
    tester.view.physicalSize = const Size(390 * 3, 844 * 3);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(MaterialApp(
      theme: QsTheme.light(),
      home: Scaffold(
          body: SafeArea(child: SecretWordScreen(repository: _Stub()))),
    ));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump(const Duration(milliseconds: 300));
    // The start envelope covers the board until it is opened.
    await tester.tap(find.text('ابدأ اللعب'));
    await tester.pump(const Duration(milliseconds: 300));

    // The five cards of the file are what is on screen.
    expect(find.byType(SwHeaderCard), findsOneWidget);
    expect(find.byType(SwBoardCard), findsOneWidget);
    expect(find.byType(SwWordBankCard), findsOneWidget);

    // And the older layout's own wording is nowhere.
    expect(find.text('الحروف اللي فضلت على اللوحة'), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
