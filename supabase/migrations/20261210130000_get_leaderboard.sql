-- The app's leaderboard read public.get_public_profiles(), which returns a profile
-- directory with no points column at all. Every row therefore carried xp = 0, the
-- app sorted 5000 profiles by that zero, and the board showed a wall of identical
-- scores in alphabetical order. The web never had this problem because it follows
-- the roster with one get_enhanced_public_profile call per user to fetch the real
-- xp; that is 5000 round trips on the site and nothing at all in the app.
--
-- One function now answers the whole board from the same source the profile and
-- the points system use: public.users.xp, which every submit path updates. The
-- ordering is the ranking, so no client can invent one.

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
  badge_tier text
)
language sql
stable
security definer
set search_path = public, pg_temp
as $$
  with scored as (
    select u.uid,
           u.name,
           u.photo_url,
           u.custom_id,
           u.is_premium,
           u.badge_tier,
           greatest(0, coalesce(u.xp, 0))::bigint as xp
      from public.users u
     where coalesce(trim(u.name), '') <> ''
  ),
  history as (
    select c.taker_id,
           count(*)::bigint as solved,
           round(100.0 * sum(c.score) / nullif(sum(c.total_questions), 0))::integer as accuracy
      from public.completions c
     group by c.taker_id
  ),
  ranked as (
    select row_number() over (
             order by s.xp desc,
                      coalesce(h.solved, 0) desc,
                      s.name asc,
                      s.uid asc
           )::integer as rank,
           s.uid, s.name, s.photo_url, s.custom_id, s.xp,
           coalesce(h.solved, 0)::bigint as quizzes_solved,
           coalesce(h.accuracy, 0)::integer as accuracy,
           s.is_premium, s.badge_tier
      from scored s
      left join history h on h.taker_id = s.uid
  )
  select r.rank, r.uid, r.name, r.photo_url, r.custom_id, r.xp,
         r.quizzes_solved, r.accuracy, r.is_premium, r.badge_tier
    from ranked r
   order by r.rank
   limit greatest(1, least(coalesce(p_limit, 50), 200));
$$;

-- The board is public on the site, and it exposes only what the site already
-- shows: display name, photo, custom id, points, solved count, accuracy, premium
-- and badge tier. Nothing else on the row is reachable through it.
revoke all on function public.get_leaderboard(integer) from public;
grant execute on function public.get_leaderboard(integer) to anon, authenticated;
