-- Mini-game plays.
--
-- Before this, how many plays a player had left today and what each play paid
-- lived in localStorage: the daily limit could be reset from the browser
-- console and the coin/xp reward was computed by the page. A play is now a
-- row. The row decides the reward, the day and the limit, so the browser
-- cannot choose any of the three.

create table if not exists public.mini_game_plays (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references auth.users (id) on delete cascade,
  game_id text not null check (game_id in ('secret_word', 'cosmic_match', 'spin_wheel')),
  played_on date not null default ((now() at time zone 'Africa/Cairo')::date),
  score integer not null default 0,
  reward_coins integer not null default 0,
  reward_xp integer not null default 0,
  created_at timestamptz not null default now()
);

create index if not exists mini_game_plays_user_game_day_idx
  on public.mini_game_plays (user_id, game_id, played_on);

alter table public.mini_game_plays enable row level security;

-- A player reads and adds only their own rows. There is no update or delete
-- policy: a recorded play is history.
drop policy if exists "read own mini game plays" on public.mini_game_plays;
create policy "read own mini game plays"
  on public.mini_game_plays for select to authenticated
  using (user_id = auth.uid());

drop policy if exists "insert own mini game plays" on public.mini_game_plays;
create policy "insert own mini game plays"
  on public.mini_game_plays for insert to authenticated
  with check (user_id = auth.uid());

create or replace function public.mini_game_plays_prepare()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
  caps jsonb := '{"secret_word": 3, "cosmic_match": 3, "spin_wheel": 1}'::jsonb;
  cap integer;
  used integer;
  today date := (now() at time zone 'Africa/Cairo')::date;
begin
  if auth.uid() is not null and new.user_id <> auth.uid() then
    raise exception 'mini_game_plays: row belongs to another user' using errcode = '42501';
  end if;

  cap := coalesce((caps ->> new.game_id)::integer, 3);
  used := (
    select count(*) from public.mini_game_plays p
    where p.user_id = new.user_id and p.game_id = new.game_id and p.played_on = today
  );
  if used >= cap then
    raise exception 'mini_game_plays: daily limit reached for %', new.game_id using errcode = 'P0001';
  end if;

  new.played_on := today;
  new.score := greatest(0, least(coalesce(new.score, 0), 1000000));
  new.reward_coins := greatest(10, floor(new.score * 0.25)::integer);
  new.reward_xp := greatest(15, floor(new.score * 0.4)::integer);
  new.created_at := now();
  return new;
end;
$$;

drop trigger if exists mini_game_plays_prepare on public.mini_game_plays;
create trigger mini_game_plays_prepare
  before insert on public.mini_game_plays
  for each row execute function public.mini_game_plays_prepare();

-- What a game asks for when it opens: plays left today, per game.
create or replace function public.get_mini_game_allowances()
returns jsonb
language plpgsql
stable
security definer
set search_path = public
as $$
declare
  caps jsonb := '{"secret_word": 3, "cosmic_match": 3, "spin_wheel": 1}'::jsonb;
  today date := (now() at time zone 'Africa/Cairo')::date;
  uid uuid := auth.uid();
  result jsonb := '{}'::jsonb;
  gid text;
  cap integer;
  used integer;
begin
  if uid is null then
    return null;
  end if;
  for gid, cap in select key, (value)::integer from jsonb_each_text(caps) loop
    used := (
      select count(*) from public.mini_game_plays p
      where p.user_id = uid and p.game_id = gid and p.played_on = today
    );
    result := result || jsonb_build_object(
      gid,
      jsonb_build_object(
        'maxDailyPlays', cap,
        'remainingPlays', greatest(0, cap - used),
        'canPlay', used < cap
      )
    );
  end loop;
  return result;
end;
$$;

revoke all on function public.get_mini_game_allowances() from public;
grant execute on function public.get_mini_game_allowances() to authenticated;

-- PostgREST reaches the table as `authenticated`. Without these grants the row
-- policies are never consulted and every request fails with 42501 before RLS
-- runs, so the feature would silently fall back to the local counter. anon
-- gets nothing: a signed-out visitor has no rows to read and nothing to add.
revoke all on public.mini_game_plays from anon;
grant select, insert on public.mini_game_plays to authenticated;
