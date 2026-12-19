-- ------------------------------------------------ the owner delete's audit row
--
-- Two surfaces delete a member's own quiz and only one of them left a trace:
-- the app goes through delete_owned_quiz_for, which writes admin_audit_log,
-- while the website calls delete_owned_quiz directly and wrote nothing. A
-- delete cannot be undone, so both now leave the same row, written once, in
-- the one function both surfaces pass through.
--
-- The ownership rule does not move: only the creator's row is deleted, the
-- notification cleanup is the same, and the caller still gets the same
-- boolean. The row is read before the delete and written only when a row
-- actually went, so a refused delete leaves no name against somebody else's
-- quiz.

create or replace function public.delete_owned_quiz(p_quiz_id text)
returns boolean
language plpgsql
security definer
set search_path to 'public'
as $function$
DECLARE
  v_deleted BOOLEAN := FALSE;
  v_deleted_count INTEGER := 0;
  v_before public.quizzes;
  v_name TEXT;
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'Authentication required';
  END IF;

  -- Read before the delete, so the row says what went, not just that something did.
  SELECT * INTO v_before FROM public.quizzes WHERE id = p_quiz_id;

  DELETE FROM quizzes
  WHERE id = p_quiz_id
    AND creator_id = auth.uid()::text;

  GET DIAGNOSTICS v_deleted_count = ROW_COUNT;
  v_deleted := v_deleted_count > 0;

  -- Only the owner's successful delete clears the rows, and only the ones that point at this
  -- quiz, so a failed delete never removes somebody else's notification.
  IF v_deleted THEN
    DELETE FROM public.notifications
    WHERE resource_type = 'quiz'
      AND resource_id = p_quiz_id;

    SELECT u.name INTO v_name FROM public.users u WHERE u.uid = auth.uid()::text;
    INSERT INTO public.admin_audit_log (actor_uid, actor_name, action, target_table, target_id, before, after)
    VALUES (auth.uid()::text, v_name, 'delete_owned_quiz', 'quizzes', p_quiz_id, to_jsonb(v_before), NULL);
  END IF;

  RETURN v_deleted;
END;
$function$;

-- The app's wrapper delegates only: the row it used to write is now written by
-- delete_owned_quiz itself, so one delete leaves one row, not two. Its checks
-- and its return value are exactly as they were.

create or replace function public.delete_owned_quiz_for(p_actor_uid text, p_quiz_id text)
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
  return public.delete_owned_quiz(p_quiz_id);
end;
$function$;

revoke all on function public.delete_owned_quiz_for(text, text) from public, anon, authenticated;
grant execute on function public.delete_owned_quiz_for(text, text) to service_role;
