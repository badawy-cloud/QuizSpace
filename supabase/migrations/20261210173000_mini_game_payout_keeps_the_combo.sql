-- The live database caps a mini-game score at 1000 and the coins at 250, so every
-- good round pays the same 250 coins / 400 XP whatever the combo was. The client
-- sends the real score (a perfect الذاكرة الفضائية round sends about 3165), and the
-- trigger throws everything above 1000 away.
--
-- One number sets the ceiling: 1600. Coins and XP are derived from it by the same
-- rates the repo already uses (25% and 40%), so a max-combo round pays 400 coins and
-- 640 XP instead of a flat 250 and 400, and a weaker round still pays less.
--
-- It only redefines the function the trigger already calls, so running it twice is
-- harmless, and the deployed function ends up identical to the file in the repo.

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
  new.score := greatest(0, least(coalesce(new.score, 0), 1600));
  new.reward_coins := greatest(10, floor(new.score * 0.25)::integer);
  new.reward_xp := greatest(15, floor(new.score * 0.4)::integer);
  new.created_at := now();
  return new;
end;
$$;
