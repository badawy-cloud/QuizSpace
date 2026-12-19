-- Follower quiz notifications: the function was live, the columns it writes were not.
--
-- 20260814_follower_quiz_notifications.sql (now inside the consolidated baseline) added
-- resource_type / resource_id to public.notifications and created
-- notify_followers_about_quiz(). The live project ended up with the function but without the
-- two columns, so every publish calls the RPC and gets back
--   POST /rest/v1/rpc/notify_followers_about_quiz -> 400
--   {"code":"42703","message":"column \"resource_type\" of relation \"notifications\" does not exist"}
-- src/lib/db.ts logs "Could not create follower quiz notifications" and carries on, so the quiz
-- publishes fine and notifies nobody: followers never hear about a new quiz.
--
-- Idempotent, safe to run on the live project, and safe to run twice.

ALTER TABLE public.notifications ADD COLUMN IF NOT EXISTS resource_type TEXT;
ALTER TABLE public.notifications ADD COLUMN IF NOT EXISTS resource_id TEXT;

CREATE INDEX IF NOT EXISTS idx_notifications_user_id_created
  ON public.notifications(user_id, created_at DESC);

CREATE OR REPLACE FUNCTION public.notify_followers_about_quiz(p_quiz_id text, p_quiz_title text)
RETURNS integer
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_uid text := auth.uid()::text;
  v_name text;
  v_count integer := 0;
BEGIN
  IF v_uid IS NULL OR p_quiz_id IS NULL OR char_length(COALESCE(p_quiz_title, '')) > 240 THEN
    RAISE EXCEPTION 'Invalid quiz notification';
  END IF;
  SELECT creator_name INTO v_name FROM public.quizzes WHERE id = p_quiz_id AND creator_id = v_uid;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Quiz not found';
  END IF;
  INSERT INTO public.notifications (id, user_id, type, title, body, sender_name, resource_type, resource_id, is_read, created_at)
  SELECT 'notif-fq-' || v_uid || '-' || p_quiz_id || '-' || f.follower_id,
         f.follower_id, 'info', 'كويز جديد من شخص تتابعه',
         left(COALESCE(v_name, 'عضو') || ' نشر كويزاً جديداً: ' || p_quiz_title, 220),
         COALESCE(v_name, 'QuizSpace'), 'quiz', p_quiz_id, false, now()
    FROM public.follows f
   WHERE f.following_id = v_uid AND f.follower_id <> v_uid
  ON CONFLICT (id) DO NOTHING;
  GET DIAGNOSTICS v_count = ROW_COUNT;
  RETURN v_count;
END;
$$;
REVOKE ALL ON FUNCTION public.notify_followers_about_quiz(text, text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.notify_followers_about_quiz(text, text) TO authenticated;

NOTIFY pgrst, 'reload schema';
