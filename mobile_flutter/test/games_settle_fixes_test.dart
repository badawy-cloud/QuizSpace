// Run-scoped game settle (games rotation): the two payout legs run
// concurrently under the run's own ticket, each leg's outcome stands
// alone, and a run that earned no stars sends no stars leg.
import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:quizspace_mobile/data/quizspace_repository.dart';
import 'package:quizspace_mobile/models/reward_models.dart';

class _Stub extends QuizSpaceRepository {
  _Stub()
      : super(
            supabaseUrl: 'https://offline.invalid', supabaseAnonKey: 'offline');

  final claimGate = Completer<MiniGamePlay>();
  final starsGate = Completer<Map<String, dynamic>>();
  bool claimStarted = false;
  bool starsStarted = false;
  GameRunTicket? claimTicket;
  GameRunTicket? starsTicket;
  int starsCalls = 0;

  @override
  Future<MiniGamePlay> claimMiniGamePlay(
      {required String game,
      required int score,
      GameRunTicket? ticket}) {
    claimStarted = true;
    claimTicket = ticket;
    return claimGate.future;
  }

  @override
  Future<Map<String, dynamic>> awardGameStars(
      {required String game,
      required int level,
      required int stars,
      GameRunTicket? ticket}) {
    starsStarted = true;
    starsCalls += 1;
    starsTicket = ticket;
    return starsGate.future;
  }
}

void main() {
  test('both legs start before either finishes, under the run ticket',
      () async {
    final stub = _Stub();
    final ticket = GameRunTicket(
      game: 'cosmic_match',
      ownerUid: 'uid-a',
      sessionId: Future<String?>.value('session-1'),
    );
    final settling = stub.settleGameRun(
      game: 'cosmic_match',
      score: 120,
      level: 3,
      stars: 3,
      ticket: ticket,
    );
    await Future<void>.delayed(Duration.zero);
    expect(stub.claimStarted, isTrue);
    expect(stub.starsStarted, isTrue,
        reason: 'the stars leg must not wait on the claim leg');
    expect(identical(stub.claimTicket, ticket), isTrue);
    expect(identical(stub.starsTicket, ticket), isTrue);

    // Stars land while the claim is still in flight, then the claim
    // fails: each outcome is reported on its own leg.
    stub.starsGate.complete({'stars_awarded': 3, 'total_stars': 42});
    stub.claimGate.completeError(
        const MobileSessionException('اللعبة غير معروفة.'));
    final settlement = await settling;
    expect(settlement.award?['stars_awarded'], 3);
    expect(settlement.awardError, isNull);
    expect(settlement.play, isNull);
    expect(settlement.playError, isA<MobileSessionException>());
  });

  test('a run with no stars sends no stars leg', () async {
    final stub = _Stub();
    final settling = stub.settleGameRun(
      game: 'word_hunter',
      score: 0,
      level: 1,
      stars: 0,
    );
    await Future<void>.delayed(Duration.zero);
    expect(stub.claimStarted, isTrue);
    expect(stub.starsCalls, 0);
    stub.claimGate.complete(const MiniGamePlay(
      ok: false,
      reason: 'no_session',
      coinsAwarded: 0,
      xpAwarded: 0,
      coins: 0,
      xp: 0,
      allowance: null,
    ));
    final settlement = await settling;
    expect(settlement.play?.reason, 'no_session');
    expect(settlement.award, isNull);
    expect(settlement.awardError, isNull);
  });

  test('a signed-out run still gets a ticket, with no session', () async {
    final stub = _Stub();
    final ticket = stub.startMiniGameSession('cosmic_match');
    expect(ticket.game, 'cosmic_match');
    expect(ticket.ownerUid, isNull);
    expect(await ticket.sessionId, isNull,
        reason: 'play stays open; only the claim is refused');
  });
}
