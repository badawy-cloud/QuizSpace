-- The web leaderboard renders more per row than the first version returned, and
-- its accuracy is not a score/total ratio: db.ts summarizeCompletions takes the
-- best percentage per quiz, averages those, and counts distinct quizzes solved.
-- Switching the site to this function must change no visible field, so the row
-- carries the same numbers computed the same way, plus the frame and cover the
-- card draws.
--
-- Adding columns to a RETURNS TABLE changes the return type, so the function is
-- dropped and recreated.

drop function if exists public.get_leaderboard(integer);

create or replace function public.get_leaderboard(p_limit integer default 50)
returns table (
  rank integer,
  uid text,
  name text,
  photo_url text,
  custom_id text,
  xp bigint,
  quizzes_solved bigint,
  accuracy integer,
  is_premium boolean,
  badge_tier text,
  active_frame_id text,
  cover_url text
)
language sql
stable
security definer
set search_path = public, pg_temp
as $$
  with base as (
    select u.uid,
           u.name,
           u.photo_url,
           u.custom_id,
           u.is_premium,
           u.badge_tier,
           u.active_frame_id,
           u.cover_url,
           greatest(0, coalesce(u.xp, 0))::bigint as xp
      from public.users u
  ),
  -- One row per quiz a taker has attempted, holding their best percentage.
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
     group by c.taker_id, coalesce(nullif(c.quiz_id, ''), c.id)
  ),
  stats as (
    select taker_id,
           count(quiz_key)::bigint as solved,
           round(avg(pct))::integer as accuracy
      from per_quiz
     group by taker_id
  ),
  scored as (
    select b.uid, b.name, b.photo_url, b.custom_id, b.is_premium, b.badge_tier,
           b.active_frame_id, b.cover_url, b.xp,
           case when b.xp > 0 then nullif(s.solved, 0) end as solved,
           case when b.xp > 0 then s.accuracy end as accuracy
      from base b
      left join stats s on s.taker_id = b.uid
  ),
  ranked as (
    select row_number() over (
             order by xp desc,
                      coalesce(solved, 0) desc,
                      name asc nulls last,
                      uid asc
           )::integer as rank,
           uid, name, photo_url, custom_id, xp, solved, accuracy,
           is_premium, badge_tier, active_frame_id, cover_url
      from scored
  )
  select r.rank, r.uid, r.name, r.photo_url, r.custom_id, r.xp,
         r.solved, r.accuracy, r.is_premium, r.badge_tier,
         r.active_frame_id, r.cover_url
    from ranked r
   order by r.rank
   limit greatest(1, least(coalesce(p_limit, 50), 200));
$$;

revoke all on function public.get_leaderboard(integer) from public;
grant execute on function public.get_leaderboard(integer) to anon, authenticated;
