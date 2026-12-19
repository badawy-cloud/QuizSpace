-- Deleting a quiz has to take its notifications with it.
--
-- notify_followers_about_quiz() writes one notification per follower with
-- resource_type 'quiz' and resource_id = the quiz id. public.notifications has no foreign key
-- to quizzes (resource_id is plain text, the only FK on the table is user_id -> users), so
-- deleting the quiz left every follower holding a row whose target no longer resolves.
-- Clients cannot clean it up themselves either: notifications has no DELETE policy, so the
-- delete belongs in the same SECURITY DEFINER function that removes the quiz, where it is
-- atomic with the delete and cannot be skipped by a stale tab.
--
-- Idempotent, safe to run twice.

CREATE OR REPLACE FUNCTION delete_owned_quiz(p_quiz_id TEXT)
RETURNS BOOLEAN
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_deleted BOOLEAN := FALSE;
  v_deleted_count INTEGER := 0;
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'Authentication required';
  END IF;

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
  END IF;

  RETURN v_deleted;
END;
$$;

REVOKE ALL ON FUNCTION delete_owned_quiz(TEXT) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION delete_owned_quiz(TEXT) TO authenticated;

NOTIFY pgrst, 'reload schema';
