-- «مذاكرتي» v3 (2027-01-01): Youssef's exact structure —
--   Subject مادة → materials typed محاضرة/سكشن (lecture|section; a subject
--   may have lectures only) → EACH material has ITS OWN saved AI
--   explanations (study_explanations.material_id, already in v2) and ITS
--   OWN quizzes (new study_material_quizzes link table) → completion per
--   material (مكتمل/غير مكتمل) rolling up to a subject %.
--
-- Caps/retention are UNCHANGED from 20270101160000 (free 3 subjects /
-- 10 materials per subject / 7d, silver 10/50/30d, gold 30/200/90d,
-- diamond 100/1000/365d; explanations 20/100/500/2000) so the plan
-- descriptions stay true. Quiz links do NOT count as materials; materials
-- count exactly as before. Explanations still count per subject.
--
-- Backward compatibility: existing materials default to material_type
-- 'lecture', completed=false. Legacy kind='quiz' materials stay readable
-- (and study_material_add still accepts kind='quiz' for old clients), but
-- the v3 UI creates quizzes under a material via study_material_quiz_link.
-- study_material_add gains p_material_type with a default; the old
-- signatures are dropped first so PostgREST named-arg calls stay
-- unambiguous (a defaulted overload would make old calls ambiguous).
--
-- Security shape identical to v2: authenticated SELECT-own only, all
-- writes through SECURITY DEFINER RPCs, *_for twins service_role-only for
-- the mobile Edge function, suspended members refused by
-- study_timetable_assert_actor, per-member advisory lock on writes,
-- over-plan subjects frozen (study_assert_subject_writable).
--
-- Idempotent. Rollback: drop study_material_quizzes + the new functions,
-- restore the v2 study_material_add / study_hub_get bodies, drop the three
-- added columns.

-- ---------------------------------------------------------------------------
-- 1) Material type + completion columns.
-- ---------------------------------------------------------------------------
ALTER TABLE public.study_materials
  ADD COLUMN IF NOT EXISTS material_type text NOT NULL DEFAULT 'lecture',
  ADD COLUMN IF NOT EXISTS completed boolean NOT NULL DEFAULT false,
  ADD COLUMN IF NOT EXISTS completed_at timestamptz;

DO $$
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM pg_constraint
    WHERE conname = 'study_materials_material_type_check'
      AND conrelid = 'public.study_materials'::regclass
  ) THEN
    ALTER TABLE public.study_materials
      ADD CONSTRAINT study_materials_material_type_check
      CHECK (material_type IN ('lecture','section'));
  END IF;
END $$;

CREATE INDEX IF NOT EXISTS study_materials_subject_type_idx
  ON public.study_materials (subject_id, material_type, created_at DESC);

-- ---------------------------------------------------------------------------
-- 2) Per-material quiz links. quiz_id is text (public.quizzes.id is text);
--    the FK cascades so deleting a quiz or a material drops its links.
--    Links are metadata, not materials: they never count toward the
--    materials-per-subject cap, and they live/die with their material
--    (retention hides the material, so its links hide with it).
-- ---------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.study_material_quizzes (
  material_id uuid NOT NULL REFERENCES public.study_materials(id) ON DELETE CASCADE,
  quiz_id text NOT NULL REFERENCES public.quizzes(id) ON DELETE CASCADE,
  user_id text NOT NULL,
  created_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (material_id, quiz_id)
);
CREATE INDEX IF NOT EXISTS study_material_quizzes_user_idx
  ON public.study_material_quizzes (user_id, created_at DESC);
CREATE INDEX IF NOT EXISTS study_material_quizzes_quiz_idx
  ON public.study_material_quizzes (quiz_id);

ALTER TABLE public.study_material_quizzes ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE public.study_material_quizzes FROM PUBLIC, anon, authenticated;
GRANT SELECT ON TABLE public.study_material_quizzes TO authenticated;
GRANT ALL ON TABLE public.study_material_quizzes TO service_role;

DROP POLICY IF EXISTS study_material_quizzes_own ON public.study_material_quizzes;
CREATE POLICY study_material_quizzes_own ON public.study_material_quizzes
  FOR SELECT USING (auth.uid()::text = user_id);

-- ---------------------------------------------------------------------------
-- 3) study_material_add extended with p_material_type (default lecture).
--    Old signatures dropped first: two overloads differing only by a
--    defaulted parameter would make existing named-arg calls ambiguous.
-- ---------------------------------------------------------------------------
DROP FUNCTION IF EXISTS public.study_material_add_for(text, uuid, text, text, text, text);
DROP FUNCTION IF EXISTS public.study_material_add(uuid, text, text, text, text);

CREATE OR REPLACE FUNCTION public.study_material_add_for(
  p_actor_uid text,
  p_subject_id uuid,
  p_kind text,
  p_title text,
  p_source_ref text DEFAULT NULL,
  p_note text DEFAULT NULL,
  p_material_type text DEFAULT 'lecture'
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
     OR COALESCE(p_material_type, 'lecture') NOT IN ('lecture','section')
     OR p_title IS NULL OR char_length(trim(p_title)) NOT BETWEEN 1 AND 200
     OR char_length(COALESCE(p_source_ref, '')) > 500
     OR char_length(COALESCE(p_note, '')) > 2000 THEN
    RAISE EXCEPTION 'invalid_material';
  END IF;
  IF p_kind = 'link' AND COALESCE(p_source_ref, '') !~ '^https://' THEN
    RAISE EXCEPTION 'invalid_material';
  END IF;
  IF p_kind = 'quiz' THEN
    -- Legacy path (old clients): link only a quiz that exists and is the
    -- member's own or public. v3 clients use study_material_quiz_link.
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
  INSERT INTO public.study_materials (
    user_id, subject_id, kind, material_type, title, source_ref, note)
  VALUES (p_actor_uid, p_subject_id, p_kind,
          COALESCE(p_material_type, 'lecture'), trim(p_title),
          NULLIF(trim(COALESCE(p_source_ref, '')), ''),
          NULLIF(trim(COALESCE(p_note, '')), ''))
  RETURNING * INTO v_row;
  RETURN to_jsonb(v_row) || jsonb_build_object(
    'visible_until', v_row.created_at + make_interval(days => v_retention),
    'explanations', '[]'::jsonb, 'quizzes', '[]'::jsonb);
END;
$$;
REVOKE ALL ON FUNCTION public.study_material_add_for(text, uuid, text, text, text, text, text)
  FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.study_material_add_for(text, uuid, text, text, text, text, text)
  TO service_role;

CREATE OR REPLACE FUNCTION public.study_material_add(
  p_subject_id uuid, p_kind text, p_title text,
  p_source_ref text DEFAULT NULL, p_note text DEFAULT NULL,
  p_material_type text DEFAULT 'lecture'
)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path = public
AS $$
BEGIN
  IF auth.uid() IS NULL THEN RAISE EXCEPTION 'not_authenticated'; END IF;
  RETURN public.study_material_add_for(
    auth.uid()::text, p_subject_id, p_kind, p_title, p_source_ref, p_note,
    p_material_type);
END;
$$;
REVOKE ALL ON FUNCTION public.study_material_add(uuid, text, text, text, text, text)
  FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.study_material_add(uuid, text, text, text, text, text)
  TO authenticated;

-- ---------------------------------------------------------------------------
-- 4) Completion toggle per material (مكتمل/غير مكتمل).
-- ---------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.study_material_set_completed_for(
  p_actor_uid text, p_material_id uuid, p_completed boolean
)
RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public
AS $$
DECLARE
  v_limits jsonb;
  v_retention integer;
  v_material public.study_materials%ROWTYPE;
  v_row public.study_materials%ROWTYPE;
BEGIN
  PERFORM public.study_timetable_assert_actor(p_actor_uid);
  PERFORM pg_advisory_xact_lock(hashtext('study:' || p_actor_uid));
  v_limits := public.study_limits(public.membership_rank(p_actor_uid));
  v_retention := (v_limits ->> 'retention_days')::integer;
  SELECT * INTO v_material FROM public.study_materials
  WHERE id = p_material_id AND user_id = p_actor_uid;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'not_found';
  END IF;
  PERFORM public.study_assert_subject_writable(
    p_actor_uid, v_material.subject_id,
    (v_limits ->> 'subjects_per_month')::integer);
  UPDATE public.study_materials
  SET completed = COALESCE(p_completed, false),
      completed_at = CASE WHEN COALESCE(p_completed, false) THEN now() ELSE NULL END
  WHERE id = p_material_id AND user_id = p_actor_uid
  RETURNING * INTO v_row;
  RETURN to_jsonb(v_row) || jsonb_build_object(
    'visible_until', v_row.created_at + make_interval(days => v_retention));
END;
$$;
REVOKE ALL ON FUNCTION public.study_material_set_completed_for(text, uuid, boolean)
  FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.study_material_set_completed_for(text, uuid, boolean)
  TO service_role;

CREATE OR REPLACE FUNCTION public.study_material_set_completed(
  p_material_id uuid, p_completed boolean
)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path = public
AS $$
BEGIN
  IF auth.uid() IS NULL THEN RAISE EXCEPTION 'not_authenticated'; END IF;
  RETURN public.study_material_set_completed_for(
    auth.uid()::text, p_material_id, p_completed);
END;
$$;
REVOKE ALL ON FUNCTION public.study_material_set_completed(uuid, boolean)
  FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.study_material_set_completed(uuid, boolean)
  TO authenticated;


-- ---------------------------------------------------------------------------
-- 4b) In-place material edit. The v2 web edit added a copy then deleted
--     the old row; under v3 that would cascade away the material's quiz
--     links, detach its explanations, and reset completion — so editing
--     is a real UPDATE with the same validation as add.
-- ---------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.study_material_update_for(
  p_actor_uid text,
  p_material_id uuid,
  p_kind text,
  p_title text,
  p_source_ref text DEFAULT NULL,
  p_note text DEFAULT NULL,
  p_material_type text DEFAULT 'lecture'
)
RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public
AS $$
DECLARE
  v_limits jsonb;
  v_retention integer;
  v_material public.study_materials%ROWTYPE;
  v_row public.study_materials%ROWTYPE;
BEGIN
  PERFORM public.study_timetable_assert_actor(p_actor_uid);
  PERFORM pg_advisory_xact_lock(hashtext('study:' || p_actor_uid));
  v_limits := public.study_limits(public.membership_rank(p_actor_uid));
  v_retention := (v_limits ->> 'retention_days')::integer;
  SELECT * INTO v_material FROM public.study_materials
  WHERE id = p_material_id AND user_id = p_actor_uid;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'not_found';
  END IF;
  PERFORM public.study_assert_subject_writable(
    p_actor_uid, v_material.subject_id,
    (v_limits ->> 'subjects_per_month')::integer);
  IF p_kind NOT IN ('file','quiz','note','link')
     OR COALESCE(p_material_type, 'lecture') NOT IN ('lecture','section')
     OR p_title IS NULL OR char_length(trim(p_title)) NOT BETWEEN 1 AND 200
     OR char_length(COALESCE(p_source_ref, '')) > 500
     OR char_length(COALESCE(p_note, '')) > 2000 THEN
    RAISE EXCEPTION 'invalid_material';
  END IF;
  IF p_kind = 'link' AND COALESCE(p_source_ref, '') !~ '^https://' THEN
    RAISE EXCEPTION 'invalid_material';
  END IF;
  IF p_kind = 'quiz' AND NOT EXISTS (
    SELECT 1 FROM public.quizzes q
    WHERE q.id = p_source_ref
      AND (q.creator_id = p_actor_uid
           OR COALESCE(q.distribution_routing, 'public') = 'public')
  ) THEN
    RAISE EXCEPTION 'not_found';
  END IF;
  UPDATE public.study_materials
  SET kind = p_kind,
      material_type = COALESCE(p_material_type, 'lecture'),
      title = trim(p_title),
      source_ref = NULLIF(trim(COALESCE(p_source_ref, '')), ''),
      note = NULLIF(trim(COALESCE(p_note, '')), '')
  WHERE id = p_material_id AND user_id = p_actor_uid
  RETURNING * INTO v_row;
  RETURN to_jsonb(v_row) || jsonb_build_object(
    'visible_until', v_row.created_at + make_interval(days => v_retention));
END;
$$;
REVOKE ALL ON FUNCTION public.study_material_update_for(text, uuid, text, text, text, text, text)
  FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.study_material_update_for(text, uuid, text, text, text, text, text)
  TO service_role;

CREATE OR REPLACE FUNCTION public.study_material_update(
  p_material_id uuid, p_kind text, p_title text,
  p_source_ref text DEFAULT NULL, p_note text DEFAULT NULL,
  p_material_type text DEFAULT 'lecture'
)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path = public
AS $$
BEGIN
  IF auth.uid() IS NULL THEN RAISE EXCEPTION 'not_authenticated'; END IF;
  RETURN public.study_material_update_for(
    auth.uid()::text, p_material_id, p_kind, p_title, p_source_ref, p_note,
    p_material_type);
END;
$$;
REVOKE ALL ON FUNCTION public.study_material_update(uuid, text, text, text, text, text)
  FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.study_material_update(uuid, text, text, text, text, text)
  TO authenticated;

-- ---------------------------------------------------------------------------
-- 5) Link / unlink a quiz to one material. Same quiz validation as v2:
--    the quiz must exist and be the member's own or public. Links do not
--    count toward any cap. Linking twice is idempotent.
-- ---------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.study_material_quiz_link_for(
  p_actor_uid text, p_material_id uuid, p_quiz_id text
)
RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public
AS $$
DECLARE
  v_limits jsonb;
  v_material public.study_materials%ROWTYPE;
  v_inserted integer;
  v_title text;
BEGIN
  PERFORM public.study_timetable_assert_actor(p_actor_uid);
  PERFORM pg_advisory_xact_lock(hashtext('study:' || p_actor_uid));
  v_limits := public.study_limits(public.membership_rank(p_actor_uid));
  SELECT * INTO v_material FROM public.study_materials
  WHERE id = p_material_id AND user_id = p_actor_uid;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'not_found';
  END IF;
  PERFORM public.study_assert_subject_writable(
    p_actor_uid, v_material.subject_id,
    (v_limits ->> 'subjects_per_month')::integer);
  SELECT q.title INTO v_title FROM public.quizzes q
  WHERE q.id = p_quiz_id
    AND (q.creator_id = p_actor_uid
         OR COALESCE(q.distribution_routing, 'public') = 'public');
  IF NOT FOUND THEN
    RAISE EXCEPTION 'not_found';
  END IF;
  INSERT INTO public.study_material_quizzes (material_id, quiz_id, user_id)
  VALUES (p_material_id, p_quiz_id, p_actor_uid)
  ON CONFLICT (material_id, quiz_id) DO NOTHING;
  GET DIAGNOSTICS v_inserted = ROW_COUNT;
  RETURN jsonb_build_object(
    'material_id', p_material_id, 'quiz_id', p_quiz_id, 'title', v_title,
    'linked', true, 'already_linked', v_inserted = 0);
END;
$$;
REVOKE ALL ON FUNCTION public.study_material_quiz_link_for(text, uuid, text)
  FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.study_material_quiz_link_for(text, uuid, text)
  TO service_role;

CREATE OR REPLACE FUNCTION public.study_material_quiz_link(
  p_material_id uuid, p_quiz_id text
)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path = public
AS $$
BEGIN
  IF auth.uid() IS NULL THEN RAISE EXCEPTION 'not_authenticated'; END IF;
  RETURN public.study_material_quiz_link_for(
    auth.uid()::text, p_material_id, p_quiz_id);
END;
$$;
REVOKE ALL ON FUNCTION public.study_material_quiz_link(uuid, text)
  FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.study_material_quiz_link(uuid, text)
  TO authenticated;

CREATE OR REPLACE FUNCTION public.study_material_quiz_unlink_for(
  p_actor_uid text, p_material_id uuid, p_quiz_id text
)
RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public
AS $$
DECLARE
  v_limits jsonb;
  v_material public.study_materials%ROWTYPE;
  v_deleted integer;
BEGIN
  PERFORM public.study_timetable_assert_actor(p_actor_uid);
  PERFORM pg_advisory_xact_lock(hashtext('study:' || p_actor_uid));
  v_limits := public.study_limits(public.membership_rank(p_actor_uid));
  SELECT * INTO v_material FROM public.study_materials
  WHERE id = p_material_id AND user_id = p_actor_uid;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'not_found';
  END IF;
  PERFORM public.study_assert_subject_writable(
    p_actor_uid, v_material.subject_id,
    (v_limits ->> 'subjects_per_month')::integer);
  DELETE FROM public.study_material_quizzes
  WHERE material_id = p_material_id AND quiz_id = p_quiz_id
    AND user_id = p_actor_uid;
  GET DIAGNOSTICS v_deleted = ROW_COUNT;
  -- Idempotent: unlinking an absent link still reports the end state.
  RETURN jsonb_build_object(
    'material_id', p_material_id, 'quiz_id', p_quiz_id,
    'linked', false, 'was_linked', v_deleted > 0);
END;
$$;
REVOKE ALL ON FUNCTION public.study_material_quiz_unlink_for(text, uuid, text)
  FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.study_material_quiz_unlink_for(text, uuid, text)
  TO service_role;

CREATE OR REPLACE FUNCTION public.study_material_quiz_unlink(
  p_material_id uuid, p_quiz_id text
)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path = public
AS $$
BEGIN
  IF auth.uid() IS NULL THEN RAISE EXCEPTION 'not_authenticated'; END IF;
  RETURN public.study_material_quiz_unlink_for(
    auth.uid()::text, p_material_id, p_quiz_id);
END;
$$;
REVOKE ALL ON FUNCTION public.study_material_quiz_unlink(uuid, text)
  FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.study_material_quiz_unlink(uuid, text)
  TO authenticated;

-- ---------------------------------------------------------------------------
-- 6) study_hub_get: per material material_type/completed/completed_at
--    (via to_jsonb), its own explanations[] and quizzes[]; per subject a
--    progress object (completed/total over retention-visible materials,
--    split by lecture/section). Top-level materials/explanations arrays
--    stay for v2 clients. A linked quiz is only surfaced while it is
--    still the member's own or public (same rule as linking).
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
  v_quiz_link_count integer;
BEGIN
  PERFORM public.study_timetable_assert_actor(p_actor_uid);
  PERFORM public.study_assert_month(v_month);
  v_rank := public.membership_rank(p_actor_uid);
  v_limits := public.study_limits(v_rank);
  v_retention := (v_limits ->> 'retention_days')::integer;

  SELECT COALESCE(jsonb_agg(
           to_jsonb(s) || jsonb_build_object('progress', jsonb_build_object(
             'materials_total', COALESCE(p.total, 0),
             'materials_completed', COALESCE(p.done, 0),
             'lectures_total', COALESCE(p.lectures_total, 0),
             'lectures_completed', COALESCE(p.lectures_done, 0),
             'sections_total', COALESCE(p.sections_total, 0),
             'sections_completed', COALESCE(p.sections_done, 0),
             'percent', CASE WHEN COALESCE(p.total, 0) > 0
               THEN round(100.0 * p.done / p.total)::integer ELSE 0 END))
           ORDER BY s.archived, s.sort_order, s.created_at), '[]'::jsonb),
         count(*) FILTER (WHERE NOT s.archived)
  INTO v_subjects, v_subject_count
  FROM public.study_subjects s
  LEFT JOIN LATERAL (
    SELECT count(*)::integer AS total,
           count(*) FILTER (WHERE m.completed)::integer AS done,
           count(*) FILTER (WHERE m.material_type = 'lecture')::integer AS lectures_total,
           count(*) FILTER (WHERE m.material_type = 'lecture' AND m.completed)::integer AS lectures_done,
           count(*) FILTER (WHERE m.material_type = 'section')::integer AS sections_total,
           count(*) FILTER (WHERE m.material_type = 'section' AND m.completed)::integer AS sections_done
    FROM public.study_materials m
    WHERE m.subject_id = s.id AND m.user_id = p_actor_uid
      AND m.created_at + make_interval(days => v_retention) > now()
  ) p ON true
  WHERE s.user_id = p_actor_uid AND s.target_month = v_month;

  SELECT COALESCE(jsonb_agg(
           to_jsonb(m) || jsonb_build_object(
             'visible_until', m.created_at + make_interval(days => v_retention),
             'explanations', COALESCE((
               SELECT jsonb_agg(
                        to_jsonb(e) || jsonb_build_object(
                          'visible_until',
                          e.created_at + make_interval(days => v_retention))
                        ORDER BY e.created_at DESC)
               FROM public.study_explanations e
               WHERE e.material_id = m.id AND e.user_id = p_actor_uid
                 AND e.created_at + make_interval(days => v_retention) > now()
             ), '[]'::jsonb),
             'quizzes', COALESCE((
               SELECT jsonb_agg(jsonb_build_object(
                        'quiz_id', l.quiz_id,
                        'title', q.title,
                        'is_own', q.creator_id = p_actor_uid,
                        'linked_at', l.created_at)
                      ORDER BY l.created_at DESC)
               FROM public.study_material_quizzes l
               JOIN public.quizzes q ON q.id = l.quiz_id
               WHERE l.material_id = m.id AND l.user_id = p_actor_uid
                 AND (q.creator_id = p_actor_uid
                      OR COALESCE(q.distribution_routing, 'public') = 'public')
             ), '[]'::jsonb))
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

  SELECT count(*) INTO v_quiz_link_count
  FROM public.study_material_quizzes l
  JOIN public.study_materials m ON m.id = l.material_id
  JOIN public.study_subjects s ON s.id = m.subject_id
  WHERE l.user_id = p_actor_uid AND s.target_month = v_month
    AND m.created_at + make_interval(days => v_retention) > now();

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
      'explanations', jsonb_array_length(v_explanations),
      'material_quizzes', COALESCE(v_quiz_link_count, 0)),
    'month_focus', v_focus,
    'subjects', v_subjects,
    'materials', v_materials,
    'explanations', v_explanations);
END;
$$;
REVOKE ALL ON FUNCTION public.study_hub_get_for(text, text) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.study_hub_get_for(text, text) TO service_role;

NOTIFY pgrst, 'reload schema';
