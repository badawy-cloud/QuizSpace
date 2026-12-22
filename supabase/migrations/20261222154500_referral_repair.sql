-- Referrals work again (web + app).
--
-- What was wrong: the app's referral door goes through the Edge function, which
-- calls attach_referral_for(p_actor_uid, p_referrer_id) as service_role. The
-- parity migration (20261214160000) revoked public/anon/authenticated on that
-- wrapper but never granted service_role, so every attach failed with
-- "permission denied for function". On the web, src/lib/db.ts called
-- add_referral(p_referred_user_id), a function that does not exist in the
-- database (and whose old body paid into user_balances, a table that is gone).
--
-- What this does:
--   1. grants service_role execute on attach_referral_for, which is what that
--      function was written for,
--   2. adds attach_referral(p_referrer) for the web: same contract, actor taken
--      from the session (auth.uid()), code accepted as @handle or uid, and the
--      whole rule set (once ever, never yourself, 5 credited per referrer per
--      month, 50 points each side through grant_reward_points) stays in
--      attach_referral_for, so there is one implementation, not two.
--
-- Nothing here touches plans, founder flags or balances directly; both payouts
-- go through the rewards ledger that the reward screens read.

grant execute on function public.attach_referral_for(text, text) to service_role;

drop function if exists public.attach_referral(text);

create or replace function public.attach_referral(p_referrer text)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_actor text := auth.uid()::text;
  v_code text := btrim(coalesce(p_referrer, ''));
  v_referrer_id text;
begin
  if v_actor is null then
    raise exception 'Authentication required' using errcode = '42501';
  end if;
  if v_code like '@%' then
    v_code := btrim(substr(v_code, 2));
  end if;
  if v_code = '' then
    return jsonb_build_object('success', false, 'reason', 'referrer_not_found');
  end if;

  select uid into v_referrer_id from public.users where uid = v_code limit 1;
  if v_referrer_id is null then
    select uid into v_referrer_id
    from public.users
    where lower(custom_id) = lower(v_code)
    limit 1;
  end if;
  if v_referrer_id is null then
    return jsonb_build_object('success', false, 'reason', 'referrer_not_found');
  end if;

  return public.attach_referral_for(v_actor, v_referrer_id);
end;
$$;

revoke all on function public.attach_referral(text) from public, anon;
grant execute on function public.attach_referral(text) to authenticated;

notify pgrst, 'reload schema';
