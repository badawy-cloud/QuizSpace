-- One aggregate for a player's counters, so no viewer has to page an attempt history.
--
-- The visitor view of a profile reads public.get_public_completions_by_user(), which
-- returns one bounded page of attempts. The client then counts that page and averages
-- it, so every visitor-facing total is a total of the page, not of the player:
-- measured live, that RPC returns 124 rows for a player with 1,818 attempts, so a
-- visitor sees "solved 124" and an accuracy computed from the most recent 124 only.
-- Raising the limit would only move the cliff; the count has to happen in the database.
--
-- This returns counts only, never rows: one attempt aggregate per player, computed the
-- same way public.get_leaderboard() computes solved and accuracy, which is
-- supabase/migrations/20261210133000_leaderboard_frame_and_cover.sql: one row per quiz a
-- taker has attempted holding their best percentage, then the plain mean of those
-- percentages, and quizzes_solved = the number of distinct quizzes. The score/total ratio
-- this file first used is deliberately gone: it was a different number for the same
-- attempts, and the profile would have kept disagreeing with the board through the server.
--
-- Deliberately absent: level. The XP ladder lives in src/lib/levelingSystem.ts and this
-- function returns xp; a second ladder in SQL is the exact defect this work removes.
-- Deliberately absent: points, coins, reward level. Those are wallet balances that
-- get_leaderboard does not expose and that anonymous callers have never been able to
-- read; the owner's own balance keeps coming from user_reward_balances. Adding them
-- here would widen a disclosure, not fix a counter.
--
-- Idempotent (create or replace). Apply in the Supabase SQL editor.

create or replace function public.get_player_stats(p_user_id text)
returns table (
  uid text,
  xp bigint,
  attempts bigint,
  quizzes_solved bigint,
  quizzes_created bigint,
  accuracy integer,
  perfect_attempts bigint,
  best_accuracy integer
)
language sql
stable
security definer
set search_path = public, pg_temp
as $$
  with target as (
    select u.uid,
           greatest(0, coalesce(u.xp, 0))::bigint as xp
      from public.users u
     where u.uid = p_user_id
     limit 1
  ),
  -- One row per quiz this player has attempted, holding their best percentage for it.
  per_quiz as (
    select c.taker_id,
           coalesce(nullif(c.quiz_id, ''), c.id) as quiz_key,
           max(
             case
               when coalesce(c.total_questions, 0) > 0
                 then least(100, greatest(0, 100.0 * coalesce(c.score, 0) / c.total_questions))
             end
           ) as pct
      from public.completions c
     where c.taker_id = p_user_id
     group by c.taker_id, coalesce(nullif(c.quiz_id, ''), c.id)
  ),
  history as (
    select c.taker_id,
           count(*)::bigint as attempts,
           (count(*) filter (where c.total_questions > 0 and c.score >= c.total_questions))::bigint as perfect_attempts,
           max(case when c.total_questions > 0
                    then round(100.0 * c.score / c.total_questions)::integer
                    else 0 end) as best_accuracy
      from public.completions c
     where c.taker_id = p_user_id
     group by c.taker_id
  ),
  -- The board's accuracy: the plain mean of those best percentages, rounded once.
  accuracy_stats as (
    select q.taker_id,
           count(q.quiz_key)::bigint as quizzes_solved,
           round(avg(q.pct))::integer as accuracy
      from per_quiz q
     group by q.taker_id
  ),
  authored as (
    select q.creator_id,
           count(*)::bigint as quizzes_created
      from public.quizzes q
     where q.creator_id = p_user_id
     group by q.creator_id
  )
  select t.uid,
         t.xp,
         coalesce(h.attempts, 0)          as attempts,
         coalesce(s.quizzes_solved, 0)    as quizzes_solved,
         coalesce(a.quizzes_created, 0)   as quizzes_created,
         -- Null, not zero, when nothing has been attempted: a player with no attempts has
         -- no accuracy, and the client shows a dash rather than inventing 0%.
         s.accuracy                       as accuracy,
         coalesce(h.perfect_attempts, 0)  as perfect_attempts,
         coalesce(h.best_accuracy, 0)     as best_accuracy
    from target t
    left join history h on h.taker_id = t.uid
    left join accuracy_stats s on s.taker_id = t.uid
    left join authored a on a.creator_id = t.uid;
$$;

comment on function public.get_player_stats(text) is
  'Whole-history counters for one player: xp from users.xp, attempts, perfect attempts and best attempt from every completions row, accuracy as the mean of the best percentage per quiz (the same definition get_leaderboard uses), quizzes authored from quizzes.creator_id. No rows, no balances, no level ladder.';

-- Same audience as public.get_leaderboard(): the site shows these counters on public
-- profiles and the board already publishes xp, solved and accuracy for every player.
revoke all on function public.get_player_stats(text) from public;
grant execute on function public.get_player_stats(text) to anon, authenticated;

notify pgrst, 'reload schema';
