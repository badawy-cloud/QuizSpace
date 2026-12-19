-- The app's way into the one star bank.
--
-- Additive only: two new functions and their grants. Nothing dropped, no
-- existing function or row rewritten, and the web's own path
-- (exchange_stars_for_coins and a direct read of user_reward_balances) is
-- untouched.
--
-- These are the same two operations with the player passed in, for the mobile
-- session edge function: it verifies a Firebase identity and resolves the
-- app user id itself, so the player can never be named by the caller. The
-- rate, the ledger entry and the event key are the web's exactly: 20 coins a
-- star, event_type 'star_exchange', key 'star-exchange:<user>:<uuid>'.
--
-- Granted to service_role only. Never anon, never authenticated.

create or replace function public.mobile_reward_balance(p_user text)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_user text := nullif(btrim(coalesce(p_user, '')), '');
  v_stars integer;
  v_coins integer;
begin
  if v_user is null then
    raise exception 'invalid_user';
  end if;

  select stars, coins into v_stars, v_coins
  from public.user_reward_balances
  where user_id = v_user;

  return jsonb_build_object(
    'stars', coalesce(v_stars, 0),
    'coins', coalesce(v_coins, 0)
  );
end;
$$;

create or replace function public.mobile_exchange_stars_for_coins(p_user text, p_stars integer)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_user text := nullif(btrim(coalesce(p_user, '')), '');
  v_rate constant integer := 20;
  v_coins integer;
  v_left integer;
  v_result jsonb;
begin
  if v_user is null then
    raise exception 'invalid_user';
  end if;
  if p_stars is null or p_stars < 1 or p_stars > 100000 then
    raise exception 'invalid_star_amount';
  end if;

  update public.user_reward_balances
  set stars = stars - p_stars, updated_at = now()
  where user_id = v_user and stars >= p_stars
  returning stars into v_left;

  if v_left is null then
    raise exception 'not_enough_stars';
  end if;

  v_coins := p_stars * v_rate;
  v_result := public.grant_reward_coins(
    v_user,
    v_coins,
    'star_exchange',
    'star-exchange:' || v_user || ':' || gen_random_uuid()::text,
    null,
    jsonb_build_object('stars', p_stars, 'rate', v_rate)
  );

  return jsonb_build_object(
    'coins_awarded', v_coins,
    'total_coins', (v_result->>'total_coins')::integer,
    'stars_left', v_left
  );
end;
$$;

revoke all on function public.mobile_reward_balance(text) from public, anon, authenticated;
revoke all on function public.mobile_exchange_stars_for_coins(text, integer) from public, anon, authenticated;
grant execute on function public.mobile_reward_balance(text) to service_role;
grant execute on function public.mobile_exchange_stars_for_coins(text, integer) to service_role;
