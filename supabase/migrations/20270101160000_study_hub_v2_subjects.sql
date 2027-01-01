-- «مذاكرتي» v2 (2027-01-01, Phase A): monthly subjects, materials inside a
-- subject, saved Cosmo/manual explanations, and the month focus — with
-- plan caps and retention enforced on the server, fail-closed.
--
-- Plan truth is membership_rank(uid) (1 free البداية / 2 silver 150 /
-- 3 gold 300 / 4 diamond 1500, monthly; trial = gold, lapsed = free).
-- Cosmo/files/images daily limits (10/50/150/300, 3/50/600/1200,
-- 5/10/20/40) stay enforced by the Cosmo gateway + create path; an AI
-- explanation is generated there (personal-Muse gateway only, counted
-- against the Cosmo daily limit) and only *saved* through here. A quiz on
-- a subject is created through the existing create user path and linked
-- here as a material. No external model touches member content.
--
-- Caps (per month / per subject) and retention (explanations + material
-- metadata, from created_at, judged by the *current* plan — derive, do
-- not destroy: upgrade extends visibility, lapse shortens it, renewal
-- brings back whatever is inside the new window):
--   subjects/month 3/10/30/100 · materials/subject 10/50/200/1000
--   explanations/subject 20/100/500/2000 · retention 7/30/90/365 days
-- Subject rows and month focus are tiny metadata kept 13 months on every
-- plan. study_prune_expired() (service_role only) is the only hard delete:
-- explanations/materials older than 395 days, subjects older than 13 months.
--
-- Security shape mirrors 20270101120000_study_timetables.sql, tightened:
-- authenticated gets SELECT-own only (direct writes would bypass caps);
-- all writes go through SECURITY DEFINER RPCs. Web wrappers use
-- auth.uid()::text; *_for twins are service_role-only for the mobile Edge
-- function, which passes the Firebase-verified actor uid. Suspended
-- members are refused by the shared study_timetable_assert_actor. A
-- per-member advisory xact lock serialises cap checks against races.
--
-- Idempotent. Rollback: drop the study_* functions added here and the four
-- tables; plan features revert from 20270101120000_study_timetables.sql.

-- ---------------------------------------------------------------------------
-- 1) Tables
-- ---------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.study_subjects (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id text NOT NULL,
  name text NOT NULL CHECK (char_length(trim(name)) BETWEEN 1 AND 120),
  target_month text NOT NULL CHECK (target_month ~ '^[0-9]{4}-(0[1-9]|1[0-2])$'),
  exam_date date,
  color_key text NOT NULL DEFAULT 'turquoise'
    CHECK (color_key IN ('turquoise','orange','amber','rose','violet','sky','emerald','slate')),
  icon_key text NOT NULL DEFAULT 'book'
    CHECK (icon_key IN ('book','flask','calculator','languages','globe','heart','scale','code','palette','music','dumbbell','leaf')),
  sort_order integer NOT NULL DEFAULT 0,
  archived boolean NOT NULL DEFAULT false,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS study_subjects_user_month_idx
  ON public.study_subjects (user_id, target_month, archived, sort_order, created_at);

CREATE TABLE IF NOT EXISTS public.study_materials (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id text NOT NULL,
  subject_id uuid NOT NULL REFERENCES public.study_subjects(id) ON DELETE CASCADE,
  kind text NOT NULL CHECK (kind IN ('file','quiz','note','link')),
  title text NOT NULL CHECK (char_length(trim(title)) BETWEEN 1 AND 200),
  source_ref text CHECK (source_ref IS NULL OR char_length(source_ref) <= 500),
  note text CHECK (note IS NULL OR char_length(note) <= 2000),
  created_at timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS study_materials_subject_idx
  ON public.study_materials (subject_id, created_at DESC);
CREATE INDEX IF NOT EXISTS study_materials_user_idx
  ON public.study_materials (user_id, created_at DESC);

CREATE TABLE IF NOT EXISTS public.study_explanations (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id text NOT NULL,
  subject_id uuid NOT NULL REFERENCES public.study_subjects(id) ON DELETE CASCADE,
  material_id uuid REFERENCES public.study_materials(id) ON DELETE SET NULL,
  title text NOT NULL CHECK (char_length(trim(title)) BETWEEN 1 AND 200),
  body_md text NOT NULL CHECK (char_length(trim(body_md)) BETWEEN 1 AND 32768),
  source_kind text NOT NULL DEFAULT 'cosmo' CHECK (source_kind IN ('cosmo','manual')),
  cosmo_job_ref text CHECK (cosmo_job_ref IS NULL OR char_length(cosmo_job_ref) <= 200),
  created_at timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS study_explanations_subject_idx
  ON public.study_explanations (subject_id, created_at DESC);
CREATE INDEX IF NOT EXISTS study_explanations_user_idx
  ON public.study_explanations (user_id, created_at DESC);

CREATE TABLE IF NOT EXISTS public.study_month_focus (
  user_id text NOT NULL,
  month_key text NOT NULL CHECK (month_key ~ '^[0-9]{4}-(0[1-9]|1[0-2])$'),
  focus text NOT NULL DEFAULT '' CHECK (char_length(focus) <= 500),
  goal_quizzes integer CHECK (goal_quizzes IS NULL OR goal_quizzes BETWEEN 0 AND 1000),
  updated_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (user_id, month_key)
);

ALTER TABLE public.study_subjects ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.study_materials ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.study_explanations ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.study_month_focus ENABLE ROW LEVEL SECURITY;

-- SELECT-own only for authenticated: writes must pass the cap RPCs.
REVOKE ALL ON TABLE public.study_subjects FROM PUBLIC, anon, authenticated;
REVOKE ALL ON TABLE public.study_materials FROM PUBLIC, anon, authenticated;
REVOKE ALL ON TABLE public.study_explanations FROM PUBLIC, anon, authenticated;
REVOKE ALL ON TABLE public.study_month_focus FROM PUBLIC, anon, authenticated;
GRANT SELECT ON TABLE public.study_subjects TO authenticated;
GRANT SELECT ON TABLE public.study_materials TO authenticated;
GRANT SELECT ON TABLE public.study_explanations TO authenticated;
GRANT SELECT ON TABLE public.study_month_focus TO authenticated;
GRANT ALL ON TABLE public.study_subjects TO service_role;
GRANT ALL ON TABLE public.study_materials TO service_role;
GRANT ALL ON TABLE public.study_explanations TO service_role;
GRANT ALL ON TABLE public.study_month_focus TO service_role;

DROP POLICY IF EXISTS study_subjects_own ON public.study_subjects;
CREATE POLICY study_subjects_own ON public.study_subjects
  FOR SELECT USING (auth.uid()::text = user_id);
DROP POLICY IF EXISTS study_materials_own ON public.study_materials;
CREATE POLICY study_materials_own ON public.study_materials
  FOR SELECT USING (auth.uid()::text = user_id);
DROP POLICY IF EXISTS study_explanations_own ON public.study_explanations;
CREATE POLICY study_explanations_own ON public.study_explanations
  FOR SELECT USING (auth.uid()::text = user_id);
DROP POLICY IF EXISTS study_month_focus_own ON public.study_month_focus;
CREATE POLICY study_month_focus_own ON public.study_month_focus
  FOR SELECT USING (auth.uid()::text = user_id);

-- ---------------------------------------------------------------------------
-- 2) Limits by rank — the one table both enforcement and the UI read.
-- ---------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.study_limits(p_rank integer)
RETURNS jsonb
LANGUAGE sql IMMUTABLE
AS $$
  SELECT CASE COALESCE(p_rank, 1)
    WHEN 4 THEN jsonb_build_object(
      'tier','diamond','subjects_per_month',100,'materials_per_subject',1000,
      'explanations_per_subject',2000,'retention_days',365,
      'cosmo_per_day',300,'files_per_day',1200,'images_per_day',40)
    WHEN 3 THEN jsonb_build_object(
      'tier','gold','subjects_per_month',30,'materials_per_subject',200,
      'explanations_per_subject',500,'retention_days',90,
      'cosmo_per_day',150,'files_per_day',600,'images_per_day',20)
    WHEN 2 THEN jsonb_build_object(
      'tier','silver','subjects_per_month',10,'materials_per_subject',50,
      'explanations_per_subject',100,'retention_days',30,
      'cosmo_per_day',50,'files_per_day',50,'images_per_day',10)
    ELSE jsonb_build_object(
      'tier','free','subjects_per_month',3,'materials_per_subject',10,
      'explanations_per_subject',20,'retention_days',7,
      'cosmo_per_day',10,'files_per_day',3,'images_per_day',5)
  END;
$$;
REVOKE ALL ON FUNCTION public.study_limits(integer) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.study_limits(integer) TO service_role;

-- Cairo month key helpers (the member's month, not UTC's).
CREATE OR REPLACE FUNCTION public.study_current_month()
RETURNS text
LANGUAGE sql STABLE
AS $$
  SELECT to_char((now() AT TIME ZONE 'Africa/Cairo')::date, 'YYYY-MM');
$$;
REVOKE ALL ON FUNCTION public.study_current_month() FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.study_current_month() TO service_role;

CREATE OR REPLACE FUNCTION public.study_assert_month(p_month text)
RETURNS void
LANGUAGE plpgsql STABLE
AS $$
DECLARE
  v_current text := public.study_current_month();
BEGIN
  IF p_month IS NULL OR p_month !~ '^[0-9]{4}-(0[1-9]|1[0-2])$'
     OR p_month < to_char((to_date(v_current || '-01', 'YYYY-MM-DD') - interval '12 months'), 'YYYY-MM')
     OR p_month > to_char((to_date(v_current || '-01', 'YYYY-MM-DD') + interval '12 months'), 'YYYY-MM') THEN
    RAISE EXCEPTION 'invalid_month';
  END IF;
END;
$$;
REVOKE ALL ON FUNCTION public.study_assert_month(text) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.study_assert_month(text) TO service_role;

-- A subject is writable only while it sits inside the plan's subject cap
-- for its month (oldest first). After a downgrade the excess stays readable
-- but frozen until the member is back under the cap.
CREATE OR REPLACE FUNCTION public.study_assert_subject_writable(
  p_actor_uid text, p_subject_id uuid, p_subject_cap integer
)
RETURNS public.study_subjects
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public
AS $$
DECLARE
  v_subject public.study_subjects%ROWTYPE;
  v_position integer;
BEGIN
  SELECT * INTO v_subject FROM public.study_subjects
  WHERE id = p_subject_id AND user_id = p_actor_uid;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'not_found';
  END IF;
  SELECT count(*) + 1 INTO v_position
  FROM public.study_subjects s
  WHERE s.user_id = p_actor_uid
    AND s.target_month = v_subject.target_month
    AND s.archived = false
    AND (s.created_at, s.id) < (v_subject.created_at, v_subject.id);
  IF NOT v_subject.archived AND v_position > p_subject_cap THEN
    RAISE EXCEPTION 'study_subject_over_plan';
  END IF;
  RETURN v_subject;
END;
$$;
REVOKE ALL ON FUNCTION public.study_assert_subject_writable(text, uuid, integer)
  FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.study_assert_subject_writable(text, uuid, integer)
  TO service_role;

-- ---------------------------------------------------------------------------
-- 3) *_for twins (service_role only).
-- ---------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.study_hub_get_for(
  p_actor_uid text, p_month text DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public
AS $$
DECLARE
  v_rank integer;
  v_limits jsonb;
  v_retention integer;
  v_month text := COALESCE(p_month, public.study_current_month());
  v_subjects jsonb;
  v_materials jsonb;
  v_explanations jsonb;
  v_focus jsonb;
  v_subject_count integer;
BEGIN
  PERFORM public.study_timetable_assert_actor(p_actor_uid);
  PERFORM public.study_assert_month(v_month);
  v_rank := public.membership_rank(p_actor_uid);
  v_limits := public.study_limits(v_rank);
  v_retention := (v_limits ->> 'retention_days')::integer;

  SELECT COALESCE(jsonb_agg(to_jsonb(s) ORDER BY s.archived, s.sort_order, s.created_at), '[]'::jsonb),
         count(*) FILTER (WHERE NOT s.archived)
  INTO v_subjects, v_subject_count
  FROM public.study_subjects s
  WHERE s.user_id = p_actor_uid AND s.target_month = v_month;

  SELECT COALESCE(jsonb_agg(
           to_jsonb(m) || jsonb_build_object(
             'visible_until', m.created_at + make_interval(days => v_retention))
           ORDER BY m.created_at DESC), '[]'::jsonb)
  INTO v_materials
  FROM public.study_materials m
  JOIN public.study_subjects s ON s.id = m.subject_id
  WHERE m.user_id = p_actor_uid AND s.target_month = v_month
    AND m.created_at + make_interval(days => v_retention) > now();

  SELECT COALESCE(jsonb_agg(
           to_jsonb(e) || jsonb_build_object(
             'visible_until', e.created_at + make_interval(days => v_retention))
           ORDER BY e.created_at DESC), '[]'::jsonb)
  INTO v_explanations
  FROM public.study_explanations e
  JOIN public.study_subjects s ON s.id = e.subject_id
  WHERE e.user_id = p_actor_uid AND s.target_month = v_month
    AND e.created_at + make_interval(days => v_retention) > now();

  SELECT to_jsonb(f) INTO v_focus FROM public.study_month_focus f
  WHERE f.user_id = p_actor_uid AND f.month_key = v_month;

  RETURN jsonb_build_object(
    'month', v_month,
    'rank', v_rank,
    'tier', v_limits ->> 'tier',
    'limits', v_limits,
    'retention_days', v_retention,
    'usage', jsonb_build_object(
      'subjects', COALESCE(v_subject_count, 0),
      'materials', jsonb_array_length(v_materials),
      'explanations', jsonb_array_length(v_explanations)),
    'month_focus', v_focus,
    'subjects', v_subjects,
    'materials', v_materials,
    'explanations', v_explanations);
END;
$$;
REVOKE ALL ON FUNCTION public.study_hub_get_for(text, text) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.study_hub_get_for(text, text) TO service_role;

CREATE OR REPLACE FUNCTION public.study_subject_upsert_for(
  p_actor_uid text,
  p_subject_id uuid,
  p_name text,
  p_target_month text,
  p_exam_date date DEFAULT NULL,
  p_color_key text DEFAULT 'turquoise',
  p_icon_key text DEFAULT 'book',
  p_sort_order integer DEFAULT 0,
  p_archived boolean DEFAULT false
)
RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public
AS $$
DECLARE
  v_limits jsonb;
  v_row public.study_subjects%ROWTYPE;
  v_count integer;
BEGIN
  PERFORM public.study_timetable_assert_actor(p_actor_uid);
  PERFORM pg_advisory_xact_lock(hashtext('study:' || p_actor_uid));
  v_limits := public.study_limits(public.membership_rank(p_actor_uid));
  IF p_name IS NULL OR char_length(trim(p_name)) NOT BETWEEN 1 AND 120 THEN
    RAISE EXCEPTION 'invalid_name';
  END IF;
  PERFORM public.study_assert_month(p_target_month);
  IF COALESCE(p_color_key, 'turquoise') NOT IN
       ('turquoise','orange','amber','rose','violet','sky','emerald','slate')
     OR COALESCE(p_icon_key, 'book') NOT IN
       ('book','flask','calculator','languages','globe','heart','scale','code','palette','music','dumbbell','leaf') THEN
    RAISE EXCEPTION 'invalid_style';
  END IF;

  IF p_subject_id IS NULL THEN
    IF NOT COALESCE(p_archived, false) THEN
      SELECT count(*) INTO v_count FROM public.study_subjects
      WHERE user_id = p_actor_uid AND target_month = p_target_month
        AND archived = false;
      IF v_count >= (v_limits ->> 'subjects_per_month')::integer THEN
        RAISE EXCEPTION 'study_subject_limit';
      END IF;
    END IF;
    INSERT INTO public.study_subjects (
      user_id, name, target_month, exam_date, color_key, icon_key,
      sort_order, archived)
    VALUES (
      p_actor_uid, trim(p_name), p_target_month, p_exam_date,
      COALESCE(p_color_key, 'turquoise'), COALESCE(p_icon_key, 'book'),
      COALESCE(p_sort_order, 0), COALESCE(p_archived, false))
    RETURNING * INTO v_row;
  ELSE
    -- Un-archiving or moving into a month re-checks that month's cap.
    SELECT * INTO v_row FROM public.study_subjects
    WHERE id = p_subject_id AND user_id = p_actor_uid;
    IF NOT FOUND THEN
      RAISE EXCEPTION 'not_found';
    END IF;
    IF NOT COALESCE(p_archived, false)
       AND (v_row.archived OR v_row.target_month <> p_target_month) THEN
      SELECT count(*) INTO v_count FROM public.study_subjects
      WHERE user_id = p_actor_uid AND target_month = p_target_month
        AND archived = false AND id <> p_subject_id;
      IF v_count >= (v_limits ->> 'subjects_per_month')::integer THEN
        RAISE EXCEPTION 'study_subject_limit';
      END IF;
    END IF;
    UPDATE public.study_subjects
    SET name = trim(p_name), target_month = p_target_month,
        exam_date = p_exam_date,
        color_key = COALESCE(p_color_key, 'turquoise'),
        icon_key = COALESCE(p_icon_key, 'book'),
        sort_order = COALESCE(p_sort_order, 0),
        archived = COALESCE(p_archived, false),
        updated_at = now()
    WHERE id = p_subject_id AND user_id = p_actor_uid
    RETURNING * INTO v_row;
  END IF;
  RETURN to_jsonb(v_row);
END;
$$;
REVOKE ALL ON FUNCTION public.study_subject_upsert_for(text, uuid, text, text, date, text, text, integer, boolean)
  FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.study_subject_upsert_for(text, uuid, text, text, date, text, text, integer, boolean)
  TO service_role;

CREATE OR REPLACE FUNCTION public.study_subject_delete_for(
  p_actor_uid text, p_subject_id uuid
)
RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public
AS $$
DECLARE
  v_deleted integer;
BEGIN
  PERFORM public.study_timetable_assert_actor(p_actor_uid);
  DELETE FROM public.study_subjects
  WHERE id = p_subject_id AND user_id = p_actor_uid;
  GET DIAGNOSTICS v_deleted = ROW_COUNT;
  IF v_deleted = 0 THEN
    RAISE EXCEPTION 'not_found';
  END IF;
  RETURN jsonb_build_object('deleted', true, 'subject_id', p_subject_id);
END;
$$;
REVOKE ALL ON FUNCTION public.study_subject_delete_for(text, uuid)
  FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.study_subject_delete_for(text, uuid) TO service_role;

CREATE OR REPLACE FUNCTION public.study_material_add_for(
  p_actor_uid text,
  p_subject_id uuid,
  p_kind text,
  p_title text,
  p_source_ref text DEFAULT NULL,
  p_note text DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public
AS $$
DECLARE
  v_limits jsonb;
  v_retention integer;
  v_row public.study_materials%ROWTYPE;
  v_count integer;
BEGIN
  PERFORM public.study_timetable_assert_actor(p_actor_uid);
  PERFORM pg_advisory_xact_lock(hashtext('study:' || p_actor_uid));
  v_limits := public.study_limits(public.membership_rank(p_actor_uid));
  v_retention := (v_limits ->> 'retention_days')::integer;
  PERFORM public.study_assert_subject_writable(
    p_actor_uid, p_subject_id, (v_limits ->> 'subjects_per_month')::integer);
  IF p_kind NOT IN ('file','quiz','note','link')
     OR p_title IS NULL OR char_length(trim(p_title)) NOT BETWEEN 1 AND 200
     OR char_length(COALESCE(p_source_ref, '')) > 500
     OR char_length(COALESCE(p_note, '')) > 2000 THEN
    RAISE EXCEPTION 'invalid_material';
  END IF;
  IF p_kind = 'link' AND COALESCE(p_source_ref, '') !~ '^https://' THEN
    RAISE EXCEPTION 'invalid_material';
  END IF;
  IF p_kind = 'quiz' THEN
    -- Link only a quiz that exists and is the member's own or public.
    IF NOT EXISTS (
      SELECT 1 FROM public.quizzes q
      WHERE q.id = p_source_ref
        AND (q.creator_id = p_actor_uid
             OR COALESCE(q.distribution_routing, 'public') = 'public')
    ) THEN
      RAISE EXCEPTION 'not_found';
    END IF;
  END IF;
  SELECT count(*) INTO v_count FROM public.study_materials
  WHERE subject_id = p_subject_id AND user_id = p_actor_uid
    AND created_at + make_interval(days => v_retention) > now();
  IF v_count >= (v_limits ->> 'materials_per_subject')::integer THEN
    RAISE EXCEPTION 'study_material_limit';
  END IF;
  INSERT INTO public.study_materials (user_id, subject_id, kind, title, source_ref, note)
  VALUES (p_actor_uid, p_subject_id, p_kind, trim(p_title),
          NULLIF(trim(COALESCE(p_source_ref, '')), ''),
          NULLIF(trim(COALESCE(p_note, '')), ''))
  RETURNING * INTO v_row;
  RETURN to_jsonb(v_row) || jsonb_build_object(
    'visible_until', v_row.created_at + make_interval(days => v_retention));
END;
$$;
REVOKE ALL ON FUNCTION public.study_material_add_for(text, uuid, text, text, text, text)
  FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.study_material_add_for(text, uuid, text, text, text, text)
  TO service_role;

CREATE OR REPLACE FUNCTION public.study_material_delete_for(
  p_actor_uid text, p_material_id uuid
)
RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public
AS $$
DECLARE
  v_deleted integer;
BEGIN
  PERFORM public.study_timetable_assert_actor(p_actor_uid);
  DELETE FROM public.study_materials
  WHERE id = p_material_id AND user_id = p_actor_uid;
  GET DIAGNOSTICS v_deleted = ROW_COUNT;
  IF v_deleted = 0 THEN
    RAISE EXCEPTION 'not_found';
  END IF;
  RETURN jsonb_build_object('deleted', true, 'material_id', p_material_id);
END;
$$;
REVOKE ALL ON FUNCTION public.study_material_delete_for(text, uuid)
  FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.study_material_delete_for(text, uuid) TO service_role;

CREATE OR REPLACE FUNCTION public.study_explanation_add_for(
  p_actor_uid text,
  p_subject_id uuid,
  p_title text,
  p_body_md text,
  p_source_kind text DEFAULT 'cosmo',
  p_cosmo_job_ref text DEFAULT NULL,
  p_material_id uuid DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public
AS $$
DECLARE
  v_limits jsonb;
  v_retention integer;
  v_row public.study_explanations%ROWTYPE;
  v_count integer;
BEGIN
  PERFORM public.study_timetable_assert_actor(p_actor_uid);
  PERFORM pg_advisory_xact_lock(hashtext('study:' || p_actor_uid));
  v_limits := public.study_limits(public.membership_rank(p_actor_uid));
  v_retention := (v_limits ->> 'retention_days')::integer;
  PERFORM public.study_assert_subject_writable(
    p_actor_uid, p_subject_id, (v_limits ->> 'subjects_per_month')::integer);
  IF p_title IS NULL OR char_length(trim(p_title)) NOT BETWEEN 1 AND 200
     OR p_body_md IS NULL OR char_length(trim(p_body_md)) NOT BETWEEN 1 AND 32768
     OR COALESCE(p_source_kind, 'cosmo') NOT IN ('cosmo','manual')
     OR char_length(COALESCE(p_cosmo_job_ref, '')) > 200 THEN
    RAISE EXCEPTION 'invalid_explanation';
  END IF;
  IF p_material_id IS NOT NULL AND NOT EXISTS (
    SELECT 1 FROM public.study_materials
    WHERE id = p_material_id AND user_id = p_actor_uid
      AND subject_id = p_subject_id
  ) THEN
    RAISE EXCEPTION 'not_found';
  END IF;
  SELECT count(*) INTO v_count FROM public.study_explanations
  WHERE subject_id = p_subject_id AND user_id = p_actor_uid
    AND created_at + make_interval(days => v_retention) > now();
  IF v_count >= (v_limits ->> 'explanations_per_subject')::integer THEN
    RAISE EXCEPTION 'study_explanation_limit';
  END IF;
  INSERT INTO public.study_explanations (
    user_id, subject_id, material_id, title, body_md, source_kind, cosmo_job_ref)
  VALUES (
    p_actor_uid, p_subject_id, p_material_id, trim(p_title), p_body_md,
    COALESCE(p_source_kind, 'cosmo'),
    NULLIF(trim(COALESCE(p_cosmo_job_ref, '')), ''))
  RETURNING * INTO v_row;
  RETURN to_jsonb(v_row) || jsonb_build_object(
    'visible_until', v_row.created_at + make_interval(days => v_retention));
END;
$$;
REVOKE ALL ON FUNCTION public.study_explanation_add_for(text, uuid, text, text, text, text, uuid)
  FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.study_explanation_add_for(text, uuid, text, text, text, text, uuid)
  TO service_role;

CREATE OR REPLACE FUNCTION public.study_explanation_delete_for(
  p_actor_uid text, p_explanation_id uuid
)
RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public
AS $$
DECLARE
  v_deleted integer;
BEGIN
  PERFORM public.study_timetable_assert_actor(p_actor_uid);
  DELETE FROM public.study_explanations
  WHERE id = p_explanation_id AND user_id = p_actor_uid;
  GET DIAGNOSTICS v_deleted = ROW_COUNT;
  IF v_deleted = 0 THEN
    RAISE EXCEPTION 'not_found';
  END IF;
  RETURN jsonb_build_object('deleted', true, 'explanation_id', p_explanation_id);
END;
$$;
REVOKE ALL ON FUNCTION public.study_explanation_delete_for(text, uuid)
  FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.study_explanation_delete_for(text, uuid) TO service_role;

CREATE OR REPLACE FUNCTION public.study_month_focus_set_for(
  p_actor_uid text, p_month text, p_focus text, p_goal_quizzes integer DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public
AS $$
DECLARE
  v_row public.study_month_focus%ROWTYPE;
BEGIN
  PERFORM public.study_timetable_assert_actor(p_actor_uid);
  PERFORM public.study_assert_month(p_month);
  IF char_length(COALESCE(p_focus, '')) > 500
     OR (p_goal_quizzes IS NOT NULL AND p_goal_quizzes NOT BETWEEN 0 AND 1000) THEN
    RAISE EXCEPTION 'invalid_focus';
  END IF;
  INSERT INTO public.study_month_focus (user_id, month_key, focus, goal_quizzes, updated_at)
  VALUES (p_actor_uid, p_month, COALESCE(trim(p_focus), ''), p_goal_quizzes, now())
  ON CONFLICT (user_id, month_key) DO UPDATE
  SET focus = EXCLUDED.focus, goal_quizzes = EXCLUDED.goal_quizzes,
      updated_at = now()
  RETURNING * INTO v_row;
  RETURN to_jsonb(v_row);
END;
$$;
REVOKE ALL ON FUNCTION public.study_month_focus_set_for(text, text, text, integer)
  FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.study_month_focus_set_for(text, text, text, integer)
  TO service_role;

-- The only hard delete. Reads are retention-filtered regardless, so a
-- missing schedule leaks nothing; this just reclaims storage.
CREATE OR REPLACE FUNCTION public.study_prune_expired()
RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public
AS $$
DECLARE
  v_explanations integer;
  v_materials integer;
  v_subjects integer;
BEGIN
  DELETE FROM public.study_explanations
  WHERE created_at < now() - interval '395 days';
  GET DIAGNOSTICS v_explanations = ROW_COUNT;
  DELETE FROM public.study_materials
  WHERE created_at < now() - interval '395 days';
  GET DIAGNOSTICS v_materials = ROW_COUNT;
  DELETE FROM public.study_subjects
  WHERE target_month < to_char(
    (to_date(public.study_current_month() || '-01', 'YYYY-MM-DD')
     - interval '13 months'), 'YYYY-MM');
  GET DIAGNOSTICS v_subjects = ROW_COUNT;
  RETURN jsonb_build_object(
    'explanations', v_explanations, 'materials', v_materials,
    'subjects', v_subjects);
END;
$$;
REVOKE ALL ON FUNCTION public.study_prune_expired() FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.study_prune_expired() TO service_role;

-- ---------------------------------------------------------------------------
-- 4) Web RPCs: actor is auth.uid()::text, nothing client-supplied.
-- ---------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.study_hub_get(p_month text DEFAULT NULL)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path = public
AS $$
BEGIN
  IF auth.uid() IS NULL THEN RAISE EXCEPTION 'not_authenticated'; END IF;
  RETURN public.study_hub_get_for(auth.uid()::text, p_month);
END;
$$;
REVOKE ALL ON FUNCTION public.study_hub_get(text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.study_hub_get(text) TO authenticated;

CREATE OR REPLACE FUNCTION public.study_subject_upsert(
  p_subject_id uuid, p_name text, p_target_month text,
  p_exam_date date DEFAULT NULL, p_color_key text DEFAULT 'turquoise',
  p_icon_key text DEFAULT 'book', p_sort_order integer DEFAULT 0,
  p_archived boolean DEFAULT false
)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path = public
AS $$
BEGIN
  IF auth.uid() IS NULL THEN RAISE EXCEPTION 'not_authenticated'; END IF;
  RETURN public.study_subject_upsert_for(
    auth.uid()::text, p_subject_id, p_name, p_target_month, p_exam_date,
    p_color_key, p_icon_key, p_sort_order, p_archived);
END;
$$;
REVOKE ALL ON FUNCTION public.study_subject_upsert(uuid, text, text, date, text, text, integer, boolean)
  FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.study_subject_upsert(uuid, text, text, date, text, text, integer, boolean)
  TO authenticated;

CREATE OR REPLACE FUNCTION public.study_subject_delete(p_subject_id uuid)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path = public
AS $$
BEGIN
  IF auth.uid() IS NULL THEN RAISE EXCEPTION 'not_authenticated'; END IF;
  RETURN public.study_subject_delete_for(auth.uid()::text, p_subject_id);
END;
$$;
REVOKE ALL ON FUNCTION public.study_subject_delete(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.study_subject_delete(uuid) TO authenticated;

CREATE OR REPLACE FUNCTION public.study_material_add(
  p_subject_id uuid, p_kind text, p_title text,
  p_source_ref text DEFAULT NULL, p_note text DEFAULT NULL
)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path = public
AS $$
BEGIN
  IF auth.uid() IS NULL THEN RAISE EXCEPTION 'not_authenticated'; END IF;
  RETURN public.study_material_add_for(
    auth.uid()::text, p_subject_id, p_kind, p_title, p_source_ref, p_note);
END;
$$;
REVOKE ALL ON FUNCTION public.study_material_add(uuid, text, text, text, text)
  FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.study_material_add(uuid, text, text, text, text)
  TO authenticated;

CREATE OR REPLACE FUNCTION public.study_material_delete(p_material_id uuid)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path = public
AS $$
BEGIN
  IF auth.uid() IS NULL THEN RAISE EXCEPTION 'not_authenticated'; END IF;
  RETURN public.study_material_delete_for(auth.uid()::text, p_material_id);
END;
$$;
REVOKE ALL ON FUNCTION public.study_material_delete(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.study_material_delete(uuid) TO authenticated;

CREATE OR REPLACE FUNCTION public.study_explanation_add(
  p_subject_id uuid, p_title text, p_body_md text,
  p_source_kind text DEFAULT 'cosmo', p_cosmo_job_ref text DEFAULT NULL,
  p_material_id uuid DEFAULT NULL
)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path = public
AS $$
BEGIN
  IF auth.uid() IS NULL THEN RAISE EXCEPTION 'not_authenticated'; END IF;
  RETURN public.study_explanation_add_for(
    auth.uid()::text, p_subject_id, p_title, p_body_md, p_source_kind,
    p_cosmo_job_ref, p_material_id);
END;
$$;
REVOKE ALL ON FUNCTION public.study_explanation_add(uuid, text, text, text, text, uuid)
  FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.study_explanation_add(uuid, text, text, text, text, uuid)
  TO authenticated;

CREATE OR REPLACE FUNCTION public.study_explanation_delete(p_explanation_id uuid)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path = public
AS $$
BEGIN
  IF auth.uid() IS NULL THEN RAISE EXCEPTION 'not_authenticated'; END IF;
  RETURN public.study_explanation_delete_for(auth.uid()::text, p_explanation_id);
END;
$$;
REVOKE ALL ON FUNCTION public.study_explanation_delete(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.study_explanation_delete(uuid) TO authenticated;

CREATE OR REPLACE FUNCTION public.study_month_focus_set(
  p_month text, p_focus text, p_goal_quizzes integer DEFAULT NULL
)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path = public
AS $$
BEGIN
  IF auth.uid() IS NULL THEN RAISE EXCEPTION 'not_authenticated'; END IF;
  RETURN public.study_month_focus_set_for(
    auth.uid()::text, p_month, p_focus, p_goal_quizzes);
END;
$$;
REVOKE ALL ON FUNCTION public.study_month_focus_set(text, text, integer)
  FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.study_month_focus_set(text, text, integer)
  TO authenticated;

-- ---------------------------------------------------------------------------
-- 5) Plan descriptions match the enforced numbers exactly. Prices and
--    monthly durations unchanged; the free tier has no subscription_plans
--    row (priority 1 reserved, rendered by the UI) — its exact limits are
--    in study_limits(1) and the Phase A spec.
-- ---------------------------------------------------------------------------
UPDATE public.subscription_plans SET features = ARRAY[
  'المساعد كوزمو: 50 طلب ذكاء اصطناعي في اليوم',
  'استخراج أو توليد من ملف 50 مرة في اليوم',
  'توليد صور 10 في اليوم',
  'مذاكرتي: 10 مواد في الشهر، 50 عنصرًا و100 شرح محفوظ في المادة',
  'الاحتفاظ بشروحات ومواد مذاكرتي 30 يوم',
  'كل مزايا المجانية'
]::TEXT[] WHERE id = 'silver';

UPDATE public.subscription_plans SET features = ARRAY[
  'كوزمو 150 طلب/يوم بمستوى جهد متوسط',
  'ملفات 600/يوم',
  'صور 20/يوم',
  'السبورة الذكية بالكتابة والرسم والصوت',
  'مذاكرتي: 30 مادة في الشهر، 200 عنصر و500 شرح محفوظ في المادة',
  'الاحتفاظ بشروحات ومواد مذاكرتي 90 يوم',
  'كل مزايا الفضية'
]::TEXT[] WHERE id = 'gold';

UPDATE public.subscription_plans SET features = ARRAY[
  'كوزمو 300 طلب/يوم بأعلى مستوى جهد',
  'ملفات 1200/يوم',
  'صور 40/يوم',
  'السبورة الذكية',
  'مذاكرتي: 100 مادة في الشهر، 1000 عنصر و2000 شرح محفوظ في المادة',
  'الاحتفاظ بشروحات ومواد مذاكرتي 365 يوم',
  'كل مزايا الذهبية'
]::TEXT[] WHERE id = 'diamond';

NOTIFY pgrst, 'reload schema';
