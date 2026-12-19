-- Dropping a notification has to be a real delete.
--
-- The notification centre's dismiss path only flipped is_read, so a row the reader had just
-- removed came back on the next load: the list re-reads the server and every read row is still
-- there. public.notifications has no DELETE policy for authenticated (only select/insert/update),
-- so the client cannot delete its own row directly; this SECURITY DEFINER function deletes one
-- row, and only the caller's own.
--
-- Idempotent, safe to run twice.

CREATE OR REPLACE FUNCTION public.dismiss_own_notification(p_id text)
RETURNS boolean
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_uid text := auth.uid()::text;
  v_count integer := 0;
BEGIN
  IF v_uid IS NULL OR p_id IS NULL THEN
    RETURN false;
  END IF;
  DELETE FROM public.notifications WHERE id = p_id AND user_id = v_uid;
  GET DIAGNOSTICS v_count = ROW_COUNT;
  RETURN v_count > 0;
END;
$$;

REVOKE ALL ON FUNCTION public.dismiss_own_notification(text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.dismiss_own_notification(text) TO authenticated;

NOTIFY pgrst, 'reload schema';
