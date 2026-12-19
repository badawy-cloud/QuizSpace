-- Sidebar unread dots.
-- One row per user and nav key records when that tab was last opened; a dot shows when
-- something newer than that exists for the key. Reads and writes go through the two
-- SECURITY DEFINER functions below, so the table itself stays closed to clients.

CREATE TABLE IF NOT EXISTS public.nav_seen_state (
  user_id TEXT NOT NULL,
  nav_key TEXT NOT NULL,
  seen_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  PRIMARY KEY (user_id, nav_key)
);

ALTER TABLE public.nav_seen_state ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.nav_seen_state FROM PUBLIC, anon, authenticated;

CREATE OR REPLACE FUNCTION public.mark_nav_seen(p_key TEXT)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_uid TEXT := auth.uid()::text;
BEGIN
  IF v_uid IS NULL OR p_key IS NULL OR length(p_key) = 0 OR length(p_key) > 64 THEN
    RETURN;
  END IF;
  INSERT INTO public.nav_seen_state (user_id, nav_key, seen_at)
  VALUES (v_uid, p_key, now())
  ON CONFLICT (user_id, nav_key) DO UPDATE SET seen_at = now();
END;
$$;

REVOKE ALL ON FUNCTION public.mark_nav_seen(TEXT) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.mark_nav_seen(TEXT) TO authenticated;

-- Every dot in one call. Each signal is isolated: if a source table or column ever
-- changes shape that signal goes quiet instead of breaking the sidebar.
CREATE OR REPLACE FUNCTION public.get_nav_unread()
RETURNS TABLE (nav_key TEXT, has_new BOOLEAN)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_uid TEXT := auth.uid()::text;
  v_seen JSONB := '{}'::jsonb;
  v_out JSONB := '{}'::jsonb;
  t TIMESTAMPTZ;
BEGIN
  IF v_uid IS NULL THEN
    RETURN;
  END IF;

  SELECT coalesce(jsonb_object_agg(s.nav_key, s.seen_at), '{}'::jsonb)
    INTO v_seen
    FROM public.nav_seen_state s
   WHERE s.user_id = v_uid;

  -- Someone finished one of your quizzes.
  BEGIN
    SELECT max(c.created_at) INTO t
      FROM public.completions c
      JOIN public.quizzes q ON q.id = c.quiz_id
     WHERE q.creator_id = v_uid AND coalesce(c.taker_id, '') <> v_uid;
    v_out := v_out || jsonb_build_object('my-quizzes',
      t IS NOT NULL AND t > coalesce((v_seen ->> 'my-quizzes')::timestamptz, '-infinity'::timestamptz));
  EXCEPTION WHEN OTHERS THEN NULL; END;

  -- Anything new inside a classroom you teach or attend.
  BEGIN
    SELECT max(x.t) INTO t FROM (
      SELECT m.created_at AS t
        FROM public.classroom_messages m
       WHERE m.classroom_id IN (
         SELECT id FROM public.classrooms WHERE created_by = v_uid
         UNION SELECT class_id FROM public.classroom_students WHERE student_id = v_uid)
      UNION ALL
      SELECT a.posted_at FROM public.classroom_announcements a
       WHERE a.class_id IN (
         SELECT id FROM public.classrooms WHERE created_by = v_uid
         UNION SELECT class_id FROM public.classroom_students WHERE student_id = v_uid)
      UNION ALL
      SELECT s.submitted_at FROM public.classroom_submissions s
       WHERE s.assignment_id IN (
         SELECT asg.id FROM public.classroom_assignments asg
          WHERE asg.class_id IN (SELECT id FROM public.classrooms WHERE created_by = v_uid))
         AND coalesce(s.student_id, '') <> v_uid
    ) x;
    v_out := v_out || jsonb_build_object('classrooms',
      t IS NOT NULL AND t > coalesce((v_seen ->> 'classrooms')::timestamptz, '-infinity'::timestamptz));
  EXCEPTION WHEN OTHERS THEN NULL; END;

  -- Classroom sub-tabs.
  BEGIN
    SELECT max(m.created_at) INTO t
      FROM public.classroom_messages m
     WHERE m.classroom_id IN (
       SELECT id FROM public.classrooms WHERE created_by = v_uid
       UNION SELECT class_id FROM public.classroom_students WHERE student_id = v_uid)
       AND coalesce(m.sender_id, '') <> v_uid;
    v_out := v_out || jsonb_build_object('classrooms:discussion',
      t IS NOT NULL AND t > coalesce((v_seen ->> 'classrooms:discussion')::timestamptz, '-infinity'::timestamptz));
  EXCEPTION WHEN OTHERS THEN NULL; END;

  BEGIN
    SELECT max(a.posted_at) INTO t
      FROM public.classroom_announcements a
     WHERE a.class_id IN (
       SELECT id FROM public.classrooms WHERE created_by = v_uid
       UNION SELECT class_id FROM public.classroom_students WHERE student_id = v_uid)
       AND coalesce(a.posted_by, '') <> v_uid;
    v_out := v_out || jsonb_build_object('classrooms:announcements',
      t IS NOT NULL AND t > coalesce((v_seen ->> 'classrooms:announcements')::timestamptz, '-infinity'::timestamptz));
  EXCEPTION WHEN OTHERS THEN NULL; END;

  BEGIN
    SELECT max(asg.created_at) INTO t
      FROM public.classroom_assignments asg
     WHERE asg.class_id IN (
       SELECT class_id FROM public.classroom_students WHERE student_id = v_uid);
    v_out := v_out || jsonb_build_object('classrooms:assignments',
      t IS NOT NULL AND t > coalesce((v_seen ->> 'classrooms:assignments')::timestamptz, '-infinity'::timestamptz));
  EXCEPTION WHEN OTHERS THEN NULL; END;

  BEGIN
    SELECT max(s.submitted_at) INTO t
      FROM public.classroom_submissions s
     WHERE s.assignment_id IN (
       SELECT asg.id FROM public.classroom_assignments asg
        WHERE asg.class_id IN (SELECT id FROM public.classrooms WHERE created_by = v_uid))
       AND coalesce(s.student_id, '') <> v_uid;
    v_out := v_out || jsonb_build_object('classrooms:grades',
      t IS NOT NULL AND t > coalesce((v_seen ->> 'classrooms:grades')::timestamptz, '-infinity'::timestamptz));
  EXCEPTION WHEN OTHERS THEN NULL; END;

  -- A badge earned and not opened yet.
  BEGIN
    SELECT max(b.earned_at) INTO t
      FROM public.user_reward_badges b
     WHERE b.user_id = v_uid;
    v_out := v_out || jsonb_build_object('achievements',
      t IS NOT NULL AND t > coalesce((v_seen ->> 'achievements')::timestamptz, '-infinity'::timestamptz));
  EXCEPTION WHEN OTHERS THEN NULL; END;

  -- Something claimable right now: today's daily gift not claimed yet.
  BEGIN
    IF NOT EXISTS (
      SELECT 1 FROM public.daily_gift_claims g
       WHERE g.user_id = v_uid AND g.claim_date = (now() AT TIME ZONE 'Africa/Cairo')::date
    ) THEN
      v_out := v_out || jsonb_build_object('rewards',
        coalesce((v_seen ->> 'rewards')::timestamptz, '-infinity'::timestamptz) < date_trunc('day', now() AT TIME ZONE 'Africa/Cairo'));
    END IF;
  EXCEPTION WHEN OTHERS THEN NULL; END;

  -- A new leaderboard season started.
  BEGIN
    SELECT max(s.start_date::timestamptz) INTO t
      FROM public.seasons s
     WHERE s.is_active;
    v_out := v_out || jsonb_build_object('leaderboard',
      t IS NOT NULL AND t > coalesce((v_seen ->> 'leaderboard')::timestamptz, '-infinity'::timestamptz));
  EXCEPTION WHEN OTHERS THEN NULL; END;

  -- An item added to the store.
  BEGIN
    SELECT max(i.created_at) INTO t
      FROM public.reward_store_items i
     WHERE i.is_active;
    v_out := v_out || jsonb_build_object('store',
      t IS NOT NULL AND t > coalesce((v_seen ->> 'store')::timestamptz, '-infinity'::timestamptz));
  EXCEPTION WHEN OTHERS THEN NULL; END;

  -- A new post from someone else.
  BEGIN
    SELECT max(p.created_at) INTO t
      FROM public.community_posts p
     WHERE coalesce(p.author_id, '') <> v_uid;
    v_out := v_out || jsonb_build_object('community',
      t IS NOT NULL AND t > coalesce((v_seen ->> 'community')::timestamptz, '-infinity'::timestamptz));
    v_out := v_out || jsonb_build_object('community:discussions',
      t IS NOT NULL AND t > coalesce((v_seen ->> 'community:discussions')::timestamptz, '-infinity'::timestamptz));
  EXCEPTION WHEN OTHERS THEN NULL; END;

  -- Someone else solved a quiz, which is what the solvers tab shows.
  BEGIN
    SELECT max(c.created_at) INTO t
      FROM public.completions c
     WHERE coalesce(c.taker_id, '') <> v_uid;
    v_out := v_out || jsonb_build_object('community:solvers',
      t IS NOT NULL AND t > coalesce((v_seen ->> 'community:solvers')::timestamptz, '-infinity'::timestamptz));
  EXCEPTION WHEN OTHERS THEN NULL; END;

  -- Plan ending within seven days, or a payment still waiting for review.
  BEGIN
    SELECT max(g.t) INTO t FROM (
      SELECT u.renewal_date::timestamptz AS t
        FROM public.users u
       WHERE u.uid = v_uid
         AND u.renewal_date IS NOT NULL
         AND u.renewal_date::timestamptz BETWEEN now() AND now() + interval '7 days'
      UNION ALL
      SELECT r.created_at FROM public.premium_requests r
       WHERE r.user_id = v_uid AND r.status = 'pending'
    ) g;
    v_out := v_out || jsonb_build_object('billing',
      t IS NOT NULL AND t > coalesce((v_seen ->> 'billing')::timestamptz, '-infinity'::timestamptz));
  EXCEPTION WHEN OTHERS THEN NULL; END;

  RETURN QUERY
    SELECT keys.key_name, coalesce((v_out ->> keys.key_name)::boolean, false)
      FROM jsonb_object_keys(v_out) AS keys(key_name);
END;
$$;

REVOKE ALL ON FUNCTION public.get_nav_unread() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.get_nav_unread() TO authenticated;
