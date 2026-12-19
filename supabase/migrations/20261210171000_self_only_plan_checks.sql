-- Prepared, not applied. Send with the deploy agent.
--
-- user_has_live_paid_plan(p_uid) and user_has_used_trial(p_uid) are SECURITY DEFINER and take an
-- arbitrary uid, so any signed-in caller can ask whether any other user has a paid plan or has
-- used a trial. Verified live: as the QA account, user_has_live_paid_plan('ec7d1f35-...') returns
-- true. Privacy only - it grants no access and no credits.
--
-- Fix: keep the bodies identical, refuse to answer for a uid that is not the caller's, except for
-- the service role and admins, which the server and the admin panel rely on. auth.role() reads the
-- JWT claim, so it still reports the caller inside a SECURITY DEFINER function.

create or replace function public.user_has_live_paid_plan(p_uid text)
returns boolean
language plpgsql
security definer
set search_path = public
as $$
begin
  if coalesce(auth.role(), '') <> 'service_role'
     and not public.current_user_is_admin()
     and auth.uid()::text is distinct from p_uid then
    return false;
  end if;

  return coalesce((
    select (u.is_lifetime = true or u.is_founder = true
            or (u.is_premium = true and (u.renewal_date is null or u.renewal_date > now())))
           and coalesce(u.plan_name,'') not ilike '%تجريب%'
           and coalesce(u.plan_name,'') not ilike '%trial%'
           and coalesce(u.plan_id,'') not ilike '%trial%'
    from public.users u where u.uid = p_uid
  ), false);
end;
$$;

create or replace function public.user_has_used_trial(p_uid text)
returns boolean
language plpgsql
security definer
set search_path = public
as $$
begin
  if coalesce(auth.role(), '') <> 'service_role'
     and not public.current_user_is_admin()
     and auth.uid()::text is distinct from p_uid then
    return false;
  end if;

  return exists (select 1 from public.premium_requests r
                  where r.user_id = p_uid and r.status = 'approved'
                    and r.payment_screenshot like 'TRIAL\_OFFER\_%')
      or exists (select 1 from public.users u
                  where u.uid = p_uid and coalesce(u.plan_id,'') like 'trial\_%');
end;
$$;

revoke all on function public.user_has_live_paid_plan(text) from public, anon;
revoke all on function public.user_has_used_trial(text) from public, anon;
grant execute on function public.user_has_live_paid_plan(text) to authenticated, service_role;
grant execute on function public.user_has_used_trial(text) to authenticated, service_role;
