-- Account/security/notifications holes (half-hour rotation 2027-01-01,
-- Youssef 31 Dec half-hour fixes + 22:14 full manager/developer).
-- Live census 53064805843 / 53064981176 proved:
--  * send_app_notification (live-only, absent from repo) was SECURITY DEFINER
--    executable by every authenticated member with NO actor check: anyone
--    could push any title/body/sender_name, of any type (incl. 'security',
--    'admin_alert', 'promotion', 'system'), to any member, unlimited --
--    the notifications trigger then dispatched a real push. Phishing/spam.
--  * notify_classroom_members let any classroom member broadcast unlimited
--    notifications of privileged types to the whole class, via the above.
--  * save_push_subscription accepted unbounded endpoint/keys and any origin.
--  * anon held SELECT grants on notifications/push_subscriptions/
--    user_sessions/ai_performance_logs (RLS returned nothing, grant hygiene).
-- Legitimate callers kept working: account-security Edge (service role,
-- type 'security'), web quiz-solver -> creator notice (type 'quiz', proven
-- by a fresh completion), classroom notices (internal flag, capped types),
-- admin notices, and a member notifying themself.

-- 'security' was missing from the type check, so the account-security
-- approval inbox notice silently failed its insert; the targeted FCM push
-- and the trusted-device poll were the only paths that worked.
ALTER TABLE public.notifications DROP CONSTRAINT IF EXISTS notifications_type_check;
ALTER TABLE public.notifications ADD CONSTRAINT notifications_type_check CHECK (type IN (
  'info','community','system','promotion','lesson','weekly_task','direct_message',
  'quiz','reward','subscription','admin_alert','security'
)) NOT VALID;

CREATE TABLE IF NOT EXISTS public.notification_send_attempts (
  id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  actor_id text NOT NULL,
  target_id text,
  kind text NOT NULL,
  created_at timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS notification_send_attempts_actor_idx
  ON public.notification_send_attempts (actor_id, kind, created_at DESC);
ALTER TABLE public.notification_send_attempts ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE public.notification_send_attempts FROM PUBLIC, anon, authenticated;
GRANT ALL ON TABLE public.notification_send_attempts TO service_role;

CREATE OR REPLACE FUNCTION public.send_app_notification(
  p_user_id text, p_type text, p_title text, p_body text,
  p_sender_name text DEFAULT 'QuizSpace'::text)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
  v_id text;
  v_actor text := auth.uid()::text;
  v_role text := coalesce(auth.jwt() ->> 'role', '');
  v_type text := lower(coalesce(nullif(trim(p_type), ''), 'system'));
  v_internal boolean := coalesce(current_setting('app.internal_notification', true), '') = 'on';
  v_privileged boolean;
  v_recent integer;
BEGIN
  IF p_user_id IS NULL OR length(trim(p_user_id)) = 0
     OR p_title IS NULL OR char_length(trim(p_title)) NOT BETWEEN 1 AND 200
     OR char_length(coalesce(p_body, '')) > 2000 THEN
    RETURN jsonb_build_object('success', false, 'error', 'Invalid notification');
  END IF;
  IF v_type NOT IN ('info','community','system','promotion','lesson','weekly_task',
                    'direct_message','quiz','reward','subscription','admin_alert','security') THEN
    RETURN jsonb_build_object('success', false, 'error', 'Invalid notification type');
  END IF;

  v_privileged := v_role = 'service_role' OR public.current_user_is_admin();
  IF NOT v_privileged AND NOT v_internal THEN
    IF v_actor IS NULL THEN
      RETURN jsonb_build_object('success', false, 'error', 'Authentication is required');
    END IF;
    IF p_user_id <> v_actor THEN
      -- The one member-to-member path: telling a quiz creator their quiz was
      -- just solved. Proven by the caller's own fresh completion, type
      -- pinned, and rate limited per actor and per target.
      IF v_type <> 'quiz' THEN
        RETURN jsonb_build_object('success', false, 'error', 'Not authorized');
      END IF;
      IF NOT EXISTS (
        SELECT 1 FROM public.completions c
        JOIN public.quizzes q ON q.id = c.quiz_id
        WHERE c.taker_id = v_actor AND q.creator_id = p_user_id
          AND c.created_at > now() - interval '15 minutes'
      ) THEN
        RETURN jsonb_build_object('success', false, 'error', 'Not authorized');
      END IF;
      SELECT count(*) INTO v_recent FROM public.notification_send_attempts
       WHERE actor_id = v_actor AND kind = 'quiz' AND created_at > now() - interval '1 hour';
      IF v_recent >= 30 THEN
        RETURN jsonb_build_object('success', false, 'error', 'notification_rate_limited');
      END IF;
      SELECT count(*) INTO v_recent FROM public.notification_send_attempts
       WHERE actor_id = v_actor AND target_id = p_user_id AND kind = 'quiz'
         AND created_at > now() - interval '1 hour';
      IF v_recent >= 5 THEN
        RETURN jsonb_build_object('success', false, 'error', 'notification_rate_limited');
      END IF;
      INSERT INTO public.notification_send_attempts (actor_id, target_id, kind)
      VALUES (v_actor, p_user_id, 'quiz');
    ELSIF v_type IN ('security','admin_alert','promotion','system','subscription','reward') THEN
      RETURN jsonb_build_object('success', false, 'error', 'Not authorized');
    END IF;
  END IF;

  v_id := 'notif-' || gen_random_uuid()::text;
  INSERT INTO public.notifications (id, user_id, type, title, body, sender_name, is_read, created_at)
  VALUES (v_id, p_user_id, v_type, trim(p_title), coalesce(trim(p_body), ''),
          left(coalesce(nullif(trim(p_sender_name), ''), 'QuizSpace'), 120), false, now());
  RETURN jsonb_build_object('success', true, 'id', v_id);
END;
$function$;
REVOKE ALL ON FUNCTION public.send_app_notification(text, text, text, text, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.send_app_notification(text, text, text, text, text) TO authenticated, service_role;

-- Classroom notices: same membership rule as live, but types pinned to
-- classroom-appropriate ones, sizes capped, broadcasts rate limited, and the
-- internal flag (transaction-local, set only here) lets the fan-out through
-- send_app_notification without opening it to direct callers.
CREATE OR REPLACE FUNCTION public.notify_classroom_members(
  p_class_id text, p_sender_id text DEFAULT NULL::text,
  p_type text DEFAULT 'classroom'::text,
  p_title text DEFAULT 'إشعار جديد من الفصل'::text,
  p_body text DEFAULT ''::text, p_sender_name text DEFAULT 'فصلك الدراسي'::text)
RETURNS integer
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
DECLARE
  v_rec record;
  v_count integer := 0;
  v_actor text := auth.uid()::text;
  v_owner text;
  v_is_member boolean := false;
  v_type text;
  v_recent integer;
BEGIN
  IF v_actor IS NULL THEN
    RAISE EXCEPTION 'Not authorized' USING ERRCODE = '42501';
  END IF;
  IF p_title IS NULL OR char_length(trim(p_title)) NOT BETWEEN 1 AND 200
     OR char_length(coalesce(p_body, '')) > 2000 THEN
    RAISE EXCEPTION 'Invalid notification';
  END IF;
  SELECT c.created_by INTO v_owner FROM public.classrooms c WHERE c.id = p_class_id;
  IF v_owner IS NULL THEN
    RAISE EXCEPTION 'Classroom not found' USING ERRCODE = 'P0002';
  END IF;
  SELECT EXISTS (SELECT 1 FROM public.classroom_students s
                  WHERE s.class_id = p_class_id AND s.student_id = v_actor) INTO v_is_member;
  IF NOT (v_owner = v_actor OR v_is_member OR public.current_user_is_admin()) THEN
    RAISE EXCEPTION 'Not authorized for this classroom' USING ERRCODE = '42501';
  END IF;
  IF NOT public.current_user_is_admin() THEN
    SELECT count(*) INTO v_recent FROM public.notification_send_attempts
     WHERE actor_id = v_actor AND kind = 'classroom' AND created_at > now() - interval '1 hour';
    IF v_recent >= 10 THEN
      RAISE EXCEPTION 'notification_rate_limited';
    END IF;
    INSERT INTO public.notification_send_attempts (actor_id, target_id, kind)
    VALUES (v_actor, p_class_id, 'classroom');
  END IF;
  v_type := lower(coalesce(nullif(trim(p_type), ''), 'community'));
  IF v_type NOT IN ('info','community','lesson') THEN
    v_type := 'community';
  END IF;
  PERFORM set_config('app.internal_notification', 'on', true);
  FOR v_rec IN
    SELECT DISTINCT s.student_id FROM public.classroom_students s
     WHERE s.class_id = p_class_id AND s.student_id <> v_actor
  LOOP
    IF v_rec.student_id IS NOT NULL AND length(trim(v_rec.student_id)) > 0 THEN
      PERFORM public.send_app_notification(v_rec.student_id, v_type, p_title, p_body,
                                           coalesce(p_sender_name, 'فصلك الدراسي'));
      v_count := v_count + 1;
    END IF;
  END LOOP;
  IF v_owner <> v_actor THEN
    PERFORM public.send_app_notification(v_owner, v_type, p_title, p_body,
                                         coalesce(p_sender_name, 'فصلك الدراسي'));
    v_count := v_count + 1;
  END IF;
  PERFORM set_config('app.internal_notification', '', true);
  RETURN v_count;
END;
$function$;
REVOKE ALL ON FUNCTION public.notify_classroom_members(text, text, text, text, text, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.notify_classroom_members(text, text, text, text, text, text) TO authenticated;

-- Push subscription registration: bounded, https endpoint, primary origin
-- only (a spoofed origin would either duplicate or silence delivery).
CREATE OR REPLACE FUNCTION public.save_push_subscription(
  p_endpoint text, p_p256dh text, p_auth text,
  p_user_agent text DEFAULT NULL::text, p_origin text DEFAULT NULL::text)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
DECLARE v_uid text := auth.uid()::text;
BEGIN
  IF v_uid IS NULL OR p_endpoint IS NULL
     OR length(p_endpoint) NOT BETWEEN 10 AND 2048
     OR p_endpoint !~ '^https://'
     OR length(coalesce(p_p256dh, '')) > 512
     OR length(coalesce(p_auth, '')) > 512 THEN
    RAISE EXCEPTION 'Invalid push subscription';
  END IF;
  INSERT INTO public.push_subscriptions (user_id, endpoint, p256dh, auth, user_agent, origin, updated_at)
  VALUES (v_uid, p_endpoint, p_p256dh, p_auth, left(p_user_agent, 500),
          CASE WHEN p_origin = 'https://www.quiz-space.live' THEN p_origin ELSE NULL END, now())
  ON CONFLICT (endpoint) DO UPDATE
    SET user_id = EXCLUDED.user_id, p256dh = EXCLUDED.p256dh, auth = EXCLUDED.auth,
        user_agent = EXCLUDED.user_agent, origin = EXCLUDED.origin, updated_at = now();
END;
$function$;
REVOKE ALL ON FUNCTION public.save_push_subscription(text, text, text, text, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.save_push_subscription(text, text, text, text, text) TO authenticated;

-- Grant hygiene: anon never reads these (RLS already returned nothing).
REVOKE ALL ON TABLE public.notifications FROM anon;
REVOKE ALL ON TABLE public.push_subscriptions FROM anon;
REVOKE ALL ON TABLE public.user_sessions FROM anon;
REVOKE ALL ON TABLE public.ai_performance_logs FROM anon;
