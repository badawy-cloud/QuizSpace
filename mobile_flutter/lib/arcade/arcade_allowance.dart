// Plays a day per game, from the database.
//
// This used to be a device counter in SharedPreferences, the way the web kept
// its allowance in localStorage: a reinstall or a second phone reset it, and a
// play spent on one device was free on the other. The limit now lives in
// public.mini_game_plays next to the play itself, so both clients and the site
// count the same attempts.
import '../data/quizspace_repository.dart';
import '../models/reward_models.dart';

/// Plays left today for [game], as the database counts them.
Future<MiniGameAllowance> arcadePlaysLeft(QuizSpaceRepository repository, String game) async {
  final all = await repository.loadMiniGameAllowances();
  return all[game] ?? MiniGameAllowance.empty;
}
