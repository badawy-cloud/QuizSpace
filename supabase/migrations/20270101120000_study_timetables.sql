-- «مذاكرتي» study hub (2027-01-01): per-member 7-day study timetable +
-- done marks, synced between web and app, plus truthful subscription plan
-- names/features (the app and web read public.subscription_plans).
--
-- Security shape mirrors the existing member RPCs:
--   * Web calls study_timetable_get/save/set_done — SECURITY DEFINER, the
--     actor is auth.uid()::text inside the function, never a client value.
--   * The app (no Supabase session) goes through the mobile Edge function,
--     which calls the *_for twins as service_role with the actor uid it
--     verified from the Firebase token. The twins are service_role-only.
--   * RLS on both tables is own-row (auth.uid()::text = user_id) as a
--     second wall; anon gets nothing.
--
-- Idempotent: CREATE TABLE IF NOT EXISTS / CREATE OR REPLACE / DROP POLICY
-- IF EXISTS before CREATE POLICY. Rollback: drop the six functions and the
-- two tables; plan names/features revert from
-- 20261111054101_seed_canonical_subscription_plans.sql.

-- ---------------------------------------------------------------------------
-- 1) Tables
-- ---------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.study_timetables (
  user_id text PRIMARY KEY,
  minutes_per_day integer NOT NULL CHECK (minutes_per_day IN (30, 60, 90)),
  exam_date date,
  start_date date NOT NULL,
  plan jsonb NOT NULL CHECK (jsonb_typeof(plan) = 'object'),
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now()
);

CREATE TABLE IF NOT EXISTS public.study_timetable_done (
  user_id text NOT NULL,
  item_id text NOT NULL CHECK (char_length(item_id) BETWEEN 1 AND 200),
  done boolean NOT NULL DEFAULT false,
  updated_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (user_id, item_id)
);
CREATE INDEX IF NOT EXISTS study_timetable_done_user_idx
  ON public.study_timetable_done (user_id, updated_at DESC);

ALTER TABLE public.study_timetables ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.study_timetable_done ENABLE ROW LEVEL SECURITY;

REVOKE ALL ON TABLE public.study_timetables FROM PUBLIC, anon;
REVOKE ALL ON TABLE public.study_timetable_done FROM PUBLIC, anon;
GRANT SELECT, INSERT, UPDATE, DELETE ON TABLE public.study_timetables TO authenticated;
GRANT SELECT, INSERT, UPDATE, DELETE ON TABLE public.study_timetable_done TO authenticated;
GRANT ALL ON TABLE public.study_timetables TO service_role;
GRANT ALL ON TABLE public.study_timetable_done TO service_role;

DROP POLICY IF EXISTS study_timetables_own ON public.study_timetables;
CREATE POLICY study_timetables_own ON public.study_timetables
  FOR ALL
  USING (auth.uid()::text = user_id)
  WITH CHECK (auth.uid()::text = user_id);

DROP POLICY IF EXISTS study_timetable_done_own ON public.study_timetable_done;
CREATE POLICY study_timetable_done_own ON public.study_timetable_done
  FOR ALL
  USING (auth.uid()::text = user_id)
  WITH CHECK (auth.uid()::text = user_id);

-- ---------------------------------------------------------------------------
-- 2) Shared validation. The actor must be a real member row; a suspended
--    member's still-valid token must not write (same rule as the roles
--    hardening: restrictive RLS does not run inside SECURITY DEFINER).
-- ---------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.study_timetable_assert_actor(p_actor_uid text)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
BEGIN
  IF p_actor_uid IS NULL OR char_length(trim(p_actor_uid)) = 0
     OR char_length(p_actor_uid) > 128 THEN
    RAISE EXCEPTION 'not_authenticated';
  END IF;
  IF NOT EXISTS (
    SELECT 1 FROM public.users
    WHERE uid = p_actor_uid
      AND COALESCE(is_suspended, false) = false
  ) THEN
    RAISE EXCEPTION 'not_authenticated';
  END IF;
END;
$$;
REVOKE ALL ON FUNCTION public.study_timetable_assert_actor(text)
  FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.study_timetable_assert_actor(text)
  TO service_role;

-- ---------------------------------------------------------------------------
-- 3) *_for twins (service_role only; the Edge function passes the verified
--    actor uid). Web wrappers below delegate with auth.uid()::text.
-- ---------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.study_timetable_get_for(p_actor_uid text)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_timetable jsonb;
  v_done jsonb;
BEGIN
  PERFORM public.study_timetable_assert_actor(p_actor_uid);
  SELECT to_jsonb(t) INTO v_timetable
  FROM public.study_timetables t
  WHERE t.user_id = p_actor_uid;
  SELECT COALESCE(jsonb_agg(
           jsonb_build_object(
             'item_id', d.item_id,
             'done', d.done,
             'updated_at', d.updated_at
           ) ORDER BY d.item_id
         ), '[]'::jsonb)
  INTO v_done
  FROM public.study_timetable_done d
  WHERE d.user_id = p_actor_uid;
  RETURN jsonb_build_object('timetable', v_timetable, 'done', v_done);
END;
$$;
REVOKE ALL ON FUNCTION public.study_timetable_get_for(text)
  FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.study_timetable_get_for(text)
  TO service_role;

CREATE OR REPLACE FUNCTION public.study_timetable_save_for(
  p_actor_uid text,
  p_minutes_per_day integer,
  p_exam_date date,
  p_start_date date,
  p_plan jsonb
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_row public.study_timetables%ROWTYPE;
  v_previous_start date;
BEGIN
  PERFORM public.study_timetable_assert_actor(p_actor_uid);
  IF p_minutes_per_day NOT IN (30, 60, 90) THEN
    RAISE EXCEPTION 'invalid_minutes_per_day';
  END IF;
  IF p_start_date IS NULL THEN
    RAISE EXCEPTION 'invalid_start_date';
  END IF;
  IF p_exam_date IS NOT NULL AND p_exam_date < p_start_date THEN
    RAISE EXCEPTION 'invalid_exam_date';
  END IF;
  IF p_plan IS NULL OR jsonb_typeof(p_plan) <> 'object'
     OR pg_column_size(p_plan) > 131072 THEN
    RAISE EXCEPTION 'invalid_plan';
  END IF;

  SELECT start_date INTO v_previous_start
  FROM public.study_timetables
  WHERE user_id = p_actor_uid;

  INSERT INTO public.study_timetables (
    user_id, minutes_per_day, exam_date, start_date, plan, updated_at
  ) VALUES (
    p_actor_uid, p_minutes_per_day, p_exam_date, p_start_date, p_plan, now()
  )
  ON CONFLICT (user_id) DO UPDATE
  SET minutes_per_day = EXCLUDED.minutes_per_day,
      exam_date = EXCLUDED.exam_date,
      start_date = EXCLUDED.start_date,
      plan = EXCLUDED.plan,
      updated_at = now()
  RETURNING * INTO v_row;

  -- A new week (different start date) starts with a clean done slate, so
  -- last week's marks never land on this week's items. Same-week rebuilds
  -- keep their marks; only marks dated before the plan start are pruned
  -- (web item ids start with their Cairo date).
  IF v_previous_start IS NOT NULL AND v_previous_start <> p_start_date THEN
    DELETE FROM public.study_timetable_done WHERE user_id = p_actor_uid;
  ELSE
    DELETE FROM public.study_timetable_done
    WHERE user_id = p_actor_uid
      AND substring(item_id FROM 1 FOR 10) < to_char(p_start_date, 'YYYY-MM-DD');
  END IF;

  RETURN to_jsonb(v_row);
END;
$$;
REVOKE ALL ON FUNCTION public.study_timetable_save_for(text, integer, date, date, jsonb)
  FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.study_timetable_save_for(text, integer, date, date, jsonb)
  TO service_role;

CREATE OR REPLACE FUNCTION public.study_timetable_set_done_for(
  p_actor_uid text,
  p_item_id text,
  p_done boolean
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_row public.study_timetable_done%ROWTYPE;
BEGIN
  PERFORM public.study_timetable_assert_actor(p_actor_uid);
  -- Item ids are minted by the deterministic planners: web uses
  -- <YYYY-MM-DD>:<error-review|quiz|mock|daily>:<quiz id or kind>, the app
  -- uses d<day-offset>-<kind>[-<quiz id>-<n>]. Both shapes, safe charset.
  IF p_item_id IS NULL
     OR char_length(p_item_id) > 200
     OR p_item_id !~ '^([0-9]{4}-[0-9]{2}-[0-9]{2}:(error-review|quiz|mock|daily):[A-Za-z0-9:_-]+|d[0-9]+-[A-Za-z0-9:_-]+)$' THEN
    RAISE EXCEPTION 'invalid_item_id';
  END IF;
  IF p_done IS NULL THEN
    RAISE EXCEPTION 'invalid_done';
  END IF;

  INSERT INTO public.study_timetable_done (user_id, item_id, done, updated_at)
  VALUES (p_actor_uid, p_item_id, p_done, now())
  ON CONFLICT (user_id, item_id) DO UPDATE
  SET done = EXCLUDED.done,
      updated_at = now()
  RETURNING * INTO v_row;

  RETURN to_jsonb(v_row);
END;
$$;
REVOKE ALL ON FUNCTION public.study_timetable_set_done_for(text, text, boolean)
  FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.study_timetable_set_done_for(text, text, boolean)
  TO service_role;

-- ---------------------------------------------------------------------------
-- 4) Web RPCs: actor is auth.uid()::text, nothing client-supplied.
-- ---------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.study_timetable_get()
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'not_authenticated';
  END IF;
  RETURN public.study_timetable_get_for(auth.uid()::text);
END;
$$;
REVOKE ALL ON FUNCTION public.study_timetable_get() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.study_timetable_get() TO authenticated;

CREATE OR REPLACE FUNCTION public.study_timetable_save(
  p_minutes_per_day integer,
  p_exam_date date,
  p_start_date date,
  p_plan jsonb
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'not_authenticated';
  END IF;
  RETURN public.study_timetable_save_for(
    auth.uid()::text, p_minutes_per_day, p_exam_date, p_start_date, p_plan
  );
END;
$$;
REVOKE ALL ON FUNCTION public.study_timetable_save(integer, date, date, jsonb)
  FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.study_timetable_save(integer, date, date, jsonb)
  TO authenticated;

CREATE OR REPLACE FUNCTION public.study_timetable_set_done(
  p_item_id text,
  p_done boolean
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'not_authenticated';
  END IF;
  RETURN public.study_timetable_set_done_for(auth.uid()::text, p_item_id, p_done);
END;
$$;
REVOKE ALL ON FUNCTION public.study_timetable_set_done(text, boolean)
  FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.study_timetable_set_done(text, boolean)
  TO authenticated;

-- ---------------------------------------------------------------------------
-- 5) Truthful plan names/features. Prices (150/300/1500 EGP) and monthly
--    durations are unchanged; only name/name_ar/features move to what the
--    plans actually grant today.
-- ---------------------------------------------------------------------------
INSERT INTO public.subscription_plans (
  id, name, name_ar, price, currency, duration_months,
  features, priority_level, is_lifetime, is_active
)
VALUES
  (
    'silver', 'Silver — for Students', 'الفضية — للطالب', 150, 'EGP', 1,
    ARRAY[
      'المساعد كوزمو: 50 طلب ذكاء اصطناعي في اليوم',
      'استخراج أو توليد من ملف 50 مرة في اليوم',
      'توليد صور 10 في اليوم',
      'كل مزايا المجانية'
    ]::TEXT[],
    2, FALSE, TRUE
  ),
  (
    'gold', 'Gold — Teachers & Serious Students', 'الذهبية — للمعلم والطالب الجاد', 300, 'EGP', 1,
    ARRAY[
      'كوزمو 150 طلب/يوم بمستوى جهد متوسط',
      'ملفات 600/يوم',
      'صور 20/يوم',
      'السبورة الذكية بالكتابة والرسم والصوت',
      'كل مزايا الفضية'
    ]::TEXT[],
    3, FALSE, TRUE
  ),
  (
    'diamond', 'Diamond — Maximum Use', 'الماسية — لأقصى استخدام', 1500, 'EGP', 1,
    ARRAY[
      'كوزمو 300 طلب/يوم بأعلى مستوى جهد',
      'ملفات 1200/يوم',
      'صور 40/يوم',
      'السبورة الذكية',
      'كل مزايا الذهبية'
    ]::TEXT[],
    4, FALSE, TRUE
  )
ON CONFLICT (id) DO UPDATE
SET name = EXCLUDED.name,
    name_ar = EXCLUDED.name_ar,
    price = EXCLUDED.price,
    currency = EXCLUDED.currency,
    duration_months = EXCLUDED.duration_months,
    features = EXCLUDED.features,
    priority_level = EXCLUDED.priority_level,
    is_lifetime = FALSE,
    is_active = TRUE;

NOTIFY pgrst, 'reload schema';
