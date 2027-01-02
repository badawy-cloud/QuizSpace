// A member's place in the ladder, and what happens to it when the boards change.
//
// The ladder is the web's data. It can be re-laid between two runs of the app, so
// a copy saved against an older board has to resume cleanly: the stages a member
// cleared stay cleared, because that is their place and the ladder itself did not
// change, but the stage they were on is opened again from its first frame rather
// than onto letters that no longer exist. Nothing here clears a stage or pays a
// star: a clear is only ever recorded by finishing a stage.

import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:quizspace_mobile/arcade/secret_word_progress.dart';
import 'package:quizspace_mobile/arcade/secret_word_stages.dart';

void main() {
  test('a copy from an older board keeps the cleared stages and reopens the stage', () {
    const stale = SecretWordProgress(
      cleared: {1: 3, 2: 2, 3: 1},
      stagesSinceAd: 3,
      openStage: 3,
      stagesChecksum: '00000000',
    );

    final resumed = stale.reconciled();

    expect(resumed.isCurrentBoard, isTrue,
        reason: 'the resumed copy still names an old board');
    expect(resumed.stagesChecksum, secretWordStagesChecksum);
    expect(resumed.cleared, {1: 3, 2: 2, 3: 1},
        reason: 'a changed board must not take a cleared stage away');
    expect(resumed.openStage, 4,
        reason: 'the stage that was open must not be resumed onto an old board');
    expect(resumed.highestCleared, 3);
    expect(resumed.totalStars, 6);
  });

  test('a copy from this board resumes the stage it was on', () {
    const current = SecretWordProgress(
      cleared: {1: 3},
      openStage: 2,
    );
    final resumed = current.reconciled();
    expect(resumed.openStage, 2);
    expect(resumed.cleared, {1: 3});
  });

  test('a copy written before boards were named is treated as stale', () {
    final legacy = SecretWordProgress.fromJson({
      'cleared': {'1': 3, '2': 3},
      'stages_since_ad': 2,
    });
    expect(legacy.isCurrentBoard, isFalse);
    expect(legacy.reconciled().openStage, 3);
    expect(legacy.reconciled().cleared, {1: 3, 2: 3});
  });

  test('clearing a stage opens the one after it and never lowers what was paid', () {
    const start = SecretWordProgress(cleared: {1: 3}, openStage: 2);
    final cleared = start.record(2, 2);
    expect(cleared.cleared, {1: 3, 2: 2});
    expect(cleared.openStage, 3);
    expect(cleared.stagesChecksum, secretWordStagesChecksum);

    // A replay of a stage that paid three stars keeps the three.
    final replay = cleared.record(1, 1);
    expect(replay.starsFor(1), 3);
    expect(replay.openStage, 3);
  });

  test('the server\'s shape is read with this build\'s board', () {
    final fromServer = SecretWordProgress.fromServer({
      'cleared': [
        {'stage': 1, 'stars': 3},
        {'stage': 2, 'stars': 1},
        {'stage': 99, 'stars': 3},
      ],
      'highest_cleared': 2,
      'next_stage': 3,
      'stages_since_ad': 2,
      'total_stars': 40,
    });
    expect(fromServer.cleared, {1: 3, 2: 1},
        reason: 'a stage number outside the ladder is not part of it');
    expect(fromServer.openStage, 3);
    expect(fromServer.isCurrentBoard, isTrue);
  });

  test('merging a stale copy never moves the ladder backwards', () {
    const local = SecretWordProgress(
      cleared: {1: 3, 2: 2, 3: 1},
      stagesSinceAd: 3,
      openStage: 4,
    );
    // A server read taken before stage 3's queued clear flushed.
    const staleServer = SecretWordProgress(
      cleared: {1: 3, 2: 3},
      stagesSinceAd: 1,
      openStage: 3,
    );

    final merged = local.mergedWith(staleServer);

    expect(merged.cleared, {1: 3, 2: 3, 3: 1},
        reason: 'stages union and each keeps its best stars');
    expect(merged.openStage, 4);
    expect(merged.stagesSinceAd, 3);
    expect(merged.highestCleared, 3);

    // The merge is symmetric for the ladder itself.
    expect(staleServer.mergedWith(local).cleared, merged.cleared);
    expect(staleServer.mergedWith(local).openStage, 4);
  });

  test('a saved copy survives the round trip through the device', () {
    const copy = SecretWordProgress(
      cleared: {1: 2, 2: 3},
      stagesSinceAd: 2,
      openStage: 3,
    );
    final restored =
        SecretWordProgress.fromJson(jsonDecode(jsonEncode(copy.toJson())));
    expect(restored.cleared, copy.cleared);
    expect(restored.stagesSinceAd, 2);
    expect(restored.openStage, 3);
    expect(restored.isCurrentBoard, isTrue);
  });
}
