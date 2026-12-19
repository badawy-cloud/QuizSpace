-- ------------------------------------------------------------- the delete audit
--
-- delete_owned_quiz_for is the app's way to the site's own delete_owned_quiz.
-- This replaces only the wrapper so a delete that happened leaves a row in
-- admin_audit_log with the actor's name and the quiz as it was. The ownership
-- rule is untouched: delete_owned_quiz still decides, and a refused delete
-- writes no audit row. Same signature, same grants, so nothing else moves.

create or replace function public.delete_owned_quiz_for(p_actor_uid text, p_quiz_id text)
returns boolean
language plpgsql
security definer
set search_path = public
as $$
declare
  v_before public.quizzes;
  v_name text;
  v_deleted boolean := false;
begin
  if p_actor_uid is null or p_actor_uid = '' then
    raise exception 'Authentication required';
  end if;
  if p_quiz_id is null or p_quiz_id = '' then
    raise exception 'Invalid quiz';
  end if;

  -- Read before the delete and write only when it happened, so a refused delete
  -- leaves no name against somebody else's quiz.
  select * into v_before from public.quizzes where id = p_quiz_id;

  perform set_config('request.jwt.claims',
                     json_build_object('sub', p_actor_uid, 'role', 'authenticated')::text,
                     true);
  perform set_config('request.jwt.claim.sub', p_actor_uid, true);
  v_deleted := public.delete_owned_quiz(p_quiz_id);

  if v_deleted then
    select u.name into v_name from public.users u where u.uid = p_actor_uid;
    insert into public.admin_audit_log (actor_uid, actor_name, action, target_table, target_id, before, after)
    values (p_actor_uid, v_name, 'delete_owned_quiz', 'quizzes', p_quiz_id, to_jsonb(v_before), null);
  end if;

  return v_deleted;
end;
$$;

revoke all on function public.delete_owned_quiz_for(text, text) from public, anon, authenticated;
grant execute on function public.delete_owned_quiz_for(text, text) to service_role;
