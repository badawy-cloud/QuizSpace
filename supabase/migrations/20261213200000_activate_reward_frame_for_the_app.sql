-- Equipping a profile frame from the app: the site's own rule, called
-- with the member in the request claims for this transaction only.
--
-- Why this file exists: `users.active_frame_id` is guarded by the
-- `users_verify_active_frame` trigger, which refuses every update that
-- does not carry `app.quizspace_allow_frame_update = 'true'` — and only
-- `activate_reward_frame` / `deactivate_reward_frame` set that flag,
-- after their ownership check. The app has no Supabase session (it
-- proves itself with a Firebase token and the session function resolves
-- the member), so it cannot call those functions as the member, and a
-- direct service-role update from the session function is refused by
-- the trigger. That refusal is the guard working as intended.
--
-- So, following the `purchase_reward_item_for` pattern: these wrappers
-- take the member as an argument, put them in the request claims for
-- this transaction, and let the site's own function body do the rest —
-- the same ownership rule (active inventory, rentals not expired, the
-- two free frames exempt), the same guard flag, the same write. One
-- implementation, two ways in; a frame equipped in the app is equipped
-- on the site and the other way round.
--
-- No table or column is created or altered: `users.photo_url`,
-- `users.cover_url` and `users.active_frame_id` already exist.
--
-- Nothing here is callable by a browser or the anon key. The wrappers
-- take the member as an argument, so only the session function, which
-- has already verified a Firebase token, may run them: revoked from
-- public, anon and authenticated, granted to service_role alone.

create or replace function public.activate_reward_frame_for(p_actor_uid text, p_item_id text)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
begin
  if p_actor_uid is null or btrim(p_actor_uid) = '' then
    raise exception 'Authentication required';
  end if;
  if p_item_id is null or btrim(p_item_id) = '' then
    raise exception 'Invalid frame selection';
  end if;
  perform set_config('request.jwt.claims',
                     json_build_object('sub', p_actor_uid, 'role', 'authenticated')::text,
                     true);
  perform set_config('request.jwt.claim.sub', p_actor_uid, true);
  return public.activate_reward_frame(p_item_id);
end;
$$;

create or replace function public.deactivate_reward_frame_for(p_actor_uid text)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
begin
  if p_actor_uid is null or btrim(p_actor_uid) = '' then
    raise exception 'Authentication required';
  end if;
  perform set_config('request.jwt.claims',
                     json_build_object('sub', p_actor_uid, 'role', 'authenticated')::text,
                     true);
  perform set_config('request.jwt.claim.sub', p_actor_uid, true);
  return public.deactivate_reward_frame();
end;
$$;

revoke all on function public.activate_reward_frame_for(text, text) from public, anon, authenticated;
revoke all on function public.deactivate_reward_frame_for(text) from public, anon, authenticated;
grant execute on function public.activate_reward_frame_for(text, text) to service_role;
grant execute on function public.deactivate_reward_frame_for(text) to service_role;

notify pgrst, 'reload schema';
