-- ------------------------------------------- the admin delete, from the phone
--
-- The website calls admin_delete_quiz with the admin's own JWT. The app has no
-- Supabase session, so it needs the same function reached with the uid the
-- session function verified from the Firebase token. This is that door and
-- nothing else: it sets the claims the function reads and calls admin_delete_quiz
-- itself, so there is one gate and one audit row, not a second copy of either.
--
-- Service role only. A refused call raises not_admin from the function below it
-- and writes no row.

create or replace function public.admin_delete_quiz_for(p_actor_uid text, p_quiz_id text)
returns boolean
language plpgsql
security definer
set search_path to 'public'
as $function$
begin
  if p_actor_uid is null or p_actor_uid = '' then
    raise exception 'Authentication required';
  end if;
  if p_quiz_id is null or p_quiz_id = '' then
    raise exception 'Invalid quiz';
  end if;

  perform set_config('request.jwt.claims',
                     json_build_object('sub', p_actor_uid, 'role', 'authenticated')::text,
                     true);
  perform set_config('request.jwt.claim.sub', p_actor_uid, true);
  return public.admin_delete_quiz(p_quiz_id);
end;
$function$;

revoke all on function public.admin_delete_quiz_for(text, text) from public, anon, authenticated;
grant execute on function public.admin_delete_quiz_for(text, text) to service_role;
