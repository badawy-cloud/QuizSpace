-- ------------------------------------------------------- the admin delete audit
--
-- admin_delete_quiz removes a row and leaves nothing behind: it is the one
-- action on the site that cannot be undone, and the only one that wrote no
-- admin_audit_log row. This replaces it with the same checks in the same order
-- and the same signature, and adds one insert when a row actually went.
--
-- Nothing else moves: the caller must still be signed in, still be an admin by
-- the users row, and the row still goes with a plain delete by id. A refused
-- call writes no audit row, so no name is recorded against a delete that never
-- happened. create or replace keeps the function's existing grants.

create or replace function public.admin_delete_quiz(p_quiz_id text)
returns boolean
language plpgsql
security definer
set search_path to 'public'
as $function$
declare
  v_admin boolean := false;
  v_rows integer := 0;
  v_before public.quizzes;
  v_name text;
begin
  if auth.uid() is null then
    raise exception 'Authentication required';
  end if;

  select is_admin into v_admin from users where uid = auth.uid()::text;
  if v_admin is not true then
    raise exception 'not_admin';
  end if;

  -- Read before the delete, write only when the delete happened.
  select * into v_before from public.quizzes where id = p_quiz_id;

  delete from quizzes where id = p_quiz_id;
  get diagnostics v_rows = row_count;

  if v_rows > 0 then
    select u.name into v_name from public.users u where u.uid = auth.uid()::text;
    insert into public.admin_audit_log (actor_uid, actor_name, action, target_table, target_id, before, after)
    values (auth.uid()::text, v_name, 'admin_delete_quiz', 'quizzes', p_quiz_id, to_jsonb(v_before), null);
  end if;

  return v_rows > 0;
end;
$function$;
