// «تحدي التسلسل» — the pure rules: the twenty-level ladder, the pad set,
// the seeded sequence generator and the score/star arithmetic.
//
// Nothing here knows about widgets, timers or the server. The screen owns
// the watch/repeat clock and resolves each pad's [SequencePadTone] against
// the paper tokens, so this file stays testable with a plain `Random` and
// the generator's constraints can be pinned over a thousand seeds.

import 'dart:math' as math;

import 'package:flutter/material.dart' show IconData, Icons;

/// The game id the server knows this game by (claim, stars, progress).
const String sequenceChallengeGameId = 'sequence_challenge';

/// Levels in the ladder. Clearing one opens the next; play and rewards
/// never lock, whatever the day.
const int sequenceChallengeLevels = 20;

/// Sequences to repeat inside one level.
const int sequenceChallengeSequencesPerLevel = 3;

/// Wrong taps that fail a level. Each strike replays the sequence once.
const int sequenceChallengeMaxStrikes = 3;

/// SharedPreferences key for the locally cached highest cleared level, so
/// the right level opens before (or without) the server's answer.
const String sequenceChallengeClearedKey = 'qs_sequence_challenge_cleared';

/// Which paper token a pad is inked with. The screen resolves the tone to
/// a fill and its readable foreground; a pad is never colour-only — it
/// always carries its icon and Arabic label too.
enum SequencePadTone { brass, ink, brick, success, inkSoft, brassBright }

/// One medallion the player watches and taps.
class SequencePad {
  const SequencePad({
    required this.icon,
    required this.label,
    required this.tone,
  });

  final IconData icon;

  /// Arabic name, shown on the pad and read by semantics.
  final String label;
  final SequencePadTone tone;
}

/// The six pads, in the order levels introduce them: four from level 1,
/// the fifth at level 9, the sixth at level 15.
const List<SequencePad> sequencePads = [
  SequencePad(
      icon: Icons.star_rounded, label: 'نجمة', tone: SequencePadTone.brass),
  SequencePad(
      icon: Icons.nightlight_round, label: 'قمر', tone: SequencePadTone.ink),
  SequencePad(
      icon: Icons.favorite_rounded, label: 'قلب', tone: SequencePadTone.brick),
  SequencePad(
      icon: Icons.park_rounded, label: 'شجرة', tone: SequencePadTone.success),
  SequencePad(
      icon: Icons.key_rounded, label: 'مفتاح', tone: SequencePadTone.inkSoft),
  SequencePad(
      icon: Icons.bolt_rounded,
      label: 'برق',
      tone: SequencePadTone.brassBright),
];

/// One rung of the ladder: how many pads are in play, how long each
/// sequence runs, and how fast the watch phase flashes it.
class SequenceLevelSpec {
  const SequenceLevelSpec({
    required this.number,
    required this.pads,
    required this.length,
    required this.flashMs,
    required this.gapMs,
  });

  /// 1..[sequenceChallengeLevels].
  final int number;

  /// Pads in play: 4 (levels 1–8), 5 (9–14), 6 (15–20).
  final int pads;

  /// Taps per sequence: 3 at level 1, +1 every two levels, capped at 12.
  final int length;

  /// How long one pad stays lit while watching: 700ms at level 1,
  /// 20ms faster per level, floored at 320ms.
  final int flashMs;

  /// Dark pause between flashes: 180ms at level 1 easing to 110ms at 20.
  final int gapMs;

  /// Score multiplier for a correct tap: ×1, then ×2 from level 10 and
  /// ×3 at level 20.
  int get multiplier => 1 + number ~/ 10;

  /// Total watch time for one sequence, flash and gap per step. Reduced
  /// motion keeps this total; only the flash's rendering changes.
  int get watchMs => length * (flashMs + gapMs);
}

/// The spec for [level], clamped into the ladder so a stale saved level
/// can never deal an impossible board.
SequenceLevelSpec sequenceLevelSpec(int level) {
  final number = level.clamp(1, sequenceChallengeLevels);
  return SequenceLevelSpec(
    number: number,
    pads: number <= 8 ? 4 : (number <= 14 ? 5 : 6),
    length: math.min(12, 3 + (number - 1) ~/ 2),
    flashMs: math.max(320, 700 - 20 * (number - 1)),
    gapMs: 180 - (70 * (number - 1) / 19).round(),
  );
}

/// Points for one correct tap at [level]: 10 × the level multiplier.
/// A position already scored in this sequence (reached again after a
/// strike replay) pays nothing twice — the screen tracks that.
int sequenceTapPoints(int level) => 10 * sequenceLevelSpec(level).multiplier;

/// Bonus for repeating a whole sequence with no strike inside it.
const int sequencePerfectBonus = 25;

/// The best a level can score: every tap paid once, every sequence
/// perfect. Shown nowhere as a promise; it bounds the arithmetic in tests.
int sequenceMaxScore(int level) {
  final spec = sequenceLevelSpec(level);
  return sequenceChallengeSequencesPerLevel *
      (spec.length * sequenceTapPoints(level) + sequencePerfectBonus);
}

/// Stars a completed level pays by strikes taken: none → 3, one → 2,
/// two → 1. A failed level (three strikes) pays none.
int sequenceStarsForStrikes(int strikes) {
  if (strikes <= 0) return 3;
  if (strikes == 1) return 2;
  if (strikes == 2) return 1;
  return 0;
}

/// Whether [sequence] obeys every generator constraint for [spec]:
/// no pad three times in a row, never all the same pad, and from level 5
/// at least `min(3, pads)` distinct pads.
bool sequenceObeysConstraints(SequenceLevelSpec spec, List<int> sequence) {
  if (sequence.length != spec.length) return false;
  if (sequence.any((pad) => pad < 0 || pad >= spec.pads)) return false;
  for (var i = 2; i < sequence.length; i++) {
    if (sequence[i] == sequence[i - 1] && sequence[i] == sequence[i - 2]) {
      return false;
    }
  }
  final distinct = sequence.toSet().length;
  if (distinct < 2) return false;
  if (spec.number >= 5 && distinct < math.min(3, spec.pads)) return false;
  return true;
}

/// One sequence for [spec], drawn from [random] under the constraints in
/// [sequenceObeysConstraints]. [firstOfLevel] additionally refuses an
/// all-same opener (already implied by the no-three-in-a-row rule at
/// these lengths, kept explicit so the promise survives a ladder edit).
///
/// Rejection sampling with a bounded retry, then a rotating fallback, so
/// generation always terminates and always obeys the constraints.
List<int> generateSequence(
  SequenceLevelSpec spec,
  math.Random random, {
  bool firstOfLevel = false,
}) {
  for (var attempt = 0; attempt < 200; attempt++) {
    final sequence = <int>[];
    while (sequence.length < spec.length) {
      final pad = random.nextInt(spec.pads);
      final n = sequence.length;
      if (n >= 2 && sequence[n - 1] == pad && sequence[n - 2] == pad) {
        continue;
      }
      sequence.add(pad);
    }
    if (firstOfLevel && sequence.toSet().length < 2) continue;
    if (sequenceObeysConstraints(spec, sequence)) return sequence;
  }
  // Practically unreachable; a shuffled rotation obeys every constraint
  // by construction (distinct pads first, never three in a row).
  final order = [for (var i = 0; i < spec.pads; i++) i]..shuffle(random);
  return [for (var i = 0; i < spec.length; i++) order[i % spec.pads]];
}

/// The three sequences of one level attempt, from one seeded stream so a
/// seed replays the same level exactly (captures and tests rely on it).
List<List<int>> generateLevelSequences(SequenceLevelSpec spec, int seed) {
  final random = math.Random(seed);
  return [
    for (var i = 0; i < sequenceChallengeSequencesPerLevel; i++)
      generateSequence(spec, random, firstOfLevel: i == 0),
  ];
}
