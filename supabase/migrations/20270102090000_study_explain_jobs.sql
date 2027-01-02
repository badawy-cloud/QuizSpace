-- «مذاكرتي» explanation jobs (2027-01-02): a Cosmo explanation is now a
-- tracked job row, not a fire-and-forget save. Bug being fixed: the Cosmo
-- gateway's deferred ack text («استلمت الملف، بقرأه وبشتغل عليه…») was
-- being saved as the explanation body, so members saw the ack instead of
-- the شرح. The row now starts 'pending' with body_md NULL, the Worker
-- attaches the gateway job ids, and only the finished gateway reply
-- completes it (study_explain_complete_for); failures and stale jobs land
-- in 'failed' with an error_code and can be retried in place.
--
-- Shape:
--   * study_explanations gains status ('pending'|'failed'|'completed',
--     legacy rows default 'completed'), error_code, gateway_id/request_id
--     (server-only: stripped from every client shape and from the
--     authenticated column grant), attempt_count (<=10), requested_at /
--     completed_at / failed_at, updated_at. body_md is non-null exactly
--     when status='completed' (1..32768 trimmed), enforced by
--     study_explanations_body_status_check.
--   * Ack-only legacy rows (cosmo + completed + body starting with one of
--     the known ack/timeout prefixes) are flipped to failed/'ack_only'
--     with body_md NULL so the member can retry them.
--   * Caps count completed+pending (a pending job holds its slot);
--     usage.explanations counts completed only. Retention is unchanged:
--     the current-plan window from created_at.
--   * study_explain_request_for / _retry_for return everything the Worker
--     needs to build the gateway job (material + ready-file path); the
--     file_path is server-side only and never reaches a client shape.
--     study_explain_pending lists attached pending jobs for polling,
--     study_explain_sweep_stale fails pending jobs older than 30 minutes
--     ('timeout'). Complete/fail only land on a still-pending row whose
--     gateway_id matches, so a late reply from a superseded attempt
--     cannot overwrite a retry.
--
-- Security shape identical to v2/v3/v4: *_for twins are service_role-only
-- (the Worker passes the verified actor uid), suspended members refused
-- by study_timetable_assert_actor on request/retry, per-member advisory
-- lock on writes, over-plan subjects frozen. authenticated keeps
-- SELECT-own via RLS but only on the safe column list (no gateway_id /
-- request_id).
--
-- Idempotent. Rollback: drop the study_explain_* functions and
-- study_explanation_public_json, restore the 190000 study_hub_get_for and
-- 160000 study_explanation_add_for bodies, delete pending/failed rows,
-- restore body_md NOT NULL + its original length check, drop the added
-- columns/indexes, re-grant table SELECT to authenticated.

-- ---------------------------------------------------------------------------
-- 1) Job columns. Legacy rows read as completed explanations.
-- ---------------------------------------------------------------------------
ALTER TABLE public.study_explanations
  ADD COLUMN IF NOT EXISTS status text NOT NULL DEFAULT 'completed'
    CONSTRAINT study_explanations_status_check
    CHECK (status IN ('pending', 'failed', 'completed')),
  ADD COLUMN IF NOT EXISTS error_code text
    CONSTRAINT study_explanations_error_code_check
    CHECK (error_code IS NULL OR char_length(error_code) <= 80),
  ADD COLUMN IF NOT EXISTS gateway_id text
    CONSTRAINT study_explanations_gateway_id_check
    CHECK (gateway_id IS NULL OR char_length(gateway_id) <= 200),
  ADD COLUMN IF NOT EXISTS request_id text
    CONSTRAINT study_explanations_request_id_check
    CHECK (request_id IS NULL OR char_length(request_id) <= 200),
  ADD COLUMN IF NOT EXISTS attempt_count integer NOT NULL DEFAULT 0
    CONSTRAINT study_explanations_attempt_count_check
    CHECK (attempt_count BETWEEN 0 AND 10),
  ADD COLUMN IF NOT EXISTS requested_at timestamptz,
  ADD COLUMN IF NOT EXISTS completed_at timestamptz,
  ADD COLUMN IF NOT EXISTS failed_at timestamptz,
  ADD COLUMN IF NOT EXISTS updated_at timestamptz NOT NULL DEFAULT now();

-- body_md now exists exactly for completed rows. The original inline
-- length check has an auto-generated name, so drop every check constraint
-- mentioning body_md (on a re-run that includes the replacement below,
-- which is then re-added) instead of assuming a name.
ALTER TABLE public.study_explanations ALTER COLUMN body_md DROP NOT NULL;
DO $$
DECLARE
  v_con text;
BEGIN
  FOR v_con IN
    SELECT conname FROM pg_constraint
    WHERE conrelid = 'public.study_explanations'::regclass
      AND contype = 'c'
      AND pg_get_constraintdef(oid) LIKE '%body_md%'
  LOOP
    EXECUTE format(
      'ALTER TABLE public.study_explanations DROP CONSTRAINT %I', v_con);
  END LOOP;
END $$;
ALTER TABLE public.study_explanations
  ADD CONSTRAINT study_explanations_body_status_check CHECK (
    (status = 'completed' AND body_md IS NOT NULL
       AND char_length(trim(body_md)) BETWEEN 1 AND 32768)
    OR (status <> 'completed' AND body_md IS NULL));

-- Legacy completed rows finished when they were created.
UPDATE public.study_explanations
SET completed_at = created_at
WHERE status = 'completed' AND completed_at IS NULL;

-- Ack-only rows: the deferred Cosmo ack (or its timeout/failure sibling)
-- saved as the body. Flip to failed so the member sees a retryable state
-- instead of the ack text. Runs after the body/status check above; the
-- single UPDATE keeps every row valid under it.
UPDATE public.study_explanations
SET status = 'failed',
    error_code = 'ack_only',
    body_md = NULL,
    completed_at = NULL,
    failed_at = now(),
    updated_at = now()
WHERE source_kind = 'cosmo'
  AND status = 'completed'
  AND (body_md LIKE 'استلمت الملف، بقرأه وبشتغل عليه%'
       OR body_md LIKE 'استلمت الملف وطلبك%'
       OR body_md LIKE 'استلمت الرسالة الصوتية%'
       OR body_md LIKE 'الشرح بياخد وقت أطول%'
       OR body_md LIKE 'الشرح اتأخر أكتر من اللازم%'
       OR body_md LIKE 'مقدرتش أكمّل شرح الملف%');

CREATE INDEX IF NOT EXISTS study_explanations_material_status_idx
  ON public.study_explanations (material_id, status);
CREATE INDEX IF NOT EXISTS study_explanations_pending_requested_idx
  ON public.study_explanations (requested_at)
  WHERE status = 'pending';

-- ---------------------------------------------------------------------------
-- 2) Public shape of one explanation: gateway ids stripped, visible_until
--    added. Mirrors study_material_public_json; used by study_hub_get_for
--    and study_explanation_add_for so a gateway id never reaches a client.
-- ---------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.study_explanation_public_json(
  p_row public.study_explanations, p_retention_days integer
)
RETURNS jsonb
LANGUAGE sql STABLE
AS $$
  SELECT (to_jsonb(p_row) - 'gateway_id' - 'request_id')
         || jsonb_build_object(
              'visible_until',
              p_row.created_at + make_interval(days => p_retention_days));
$$;
REVOKE ALL ON FUNCTION public.study_explanation_public_json(public.study_explanations, integer)
  FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.study_explanation_public_json(public.study_explanations, integer)
  TO service_role;

-- The Worker-facing shape of a requested/retried job: everything needed
-- to build the gateway prompt, including the ready file's storage path.
-- Server-side only (service_role RPCs below); never a client shape.
CREATE OR REPLACE FUNCTION public.study_explain_request_json(
  p_explanation_id uuid,
  p_existing boolean,
  p_status text,
  p_subject_name text,
  p_material public.study_materials
)
RETURNS jsonb
LANGUAGE sql STABLE
AS $$
  SELECT jsonb_build_object(
    'explanation_id', p_explanation_id,
    'existing', p_existing,
    'status', p_status,
    'subject_id', p_material.subject_id,
    'subject_name', p_subject_name,
    'material_id', p_material.id,
    'material_title', p_material.title,
    'material_type', p_material.material_type,
    'kind', p_material.kind,
    'source_ref', p_material.source_ref,
    'note', p_material.note,
    'file_path', CASE WHEN p_material.file_status = 'ready'
                      THEN p_material.file_storage_path END,
    'file_name', p_material.file_name,
    'file_mime', p_material.file_mime);
$$;
REVOKE ALL ON FUNCTION public.study_explain_request_json(uuid, boolean, text, text, public.study_materials)
  FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.study_explain_request_json(uuid, boolean, text, text, public.study_materials)
  TO service_role;

-- ---------------------------------------------------------------------------
-- 3) study_hub_get_for: explanations (nested + top-level) via the public
--    shape, usage.explanations = completed only. Everything else is the
--    190000 body verbatim.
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
  v_explanation_completed_count integer;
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
      -- A pending first upload is not a material yet: invisible until
      -- finalize (a pending replace keeps its ready file visible).
      AND NOT (COALESCE(m.file_status, '') = 'pending' AND m.file_storage_path IS NULL)
  ) p ON true
  WHERE s.user_id = p_actor_uid AND s.target_month = v_month;

  SELECT COALESCE(jsonb_agg(
           public.study_material_public_json(m, v_retention)
           || jsonb_build_object(
             'explanations', COALESCE((
               SELECT jsonb_agg(
                        public.study_explanation_public_json(e, v_retention)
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
    AND m.created_at + make_interval(days => v_retention) > now()
    AND NOT (COALESCE(m.file_status, '') = 'pending' AND m.file_storage_path IS NULL);

  SELECT COALESCE(jsonb_agg(
           public.study_explanation_public_json(e, v_retention)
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
    AND m.created_at + make_interval(days => v_retention) > now()
    AND NOT (COALESCE(m.file_status, '') = 'pending' AND m.file_storage_path IS NULL);

  -- usage.explanations counts finished explanations only; pending/failed
  -- rows still ride in the lists above so the UI can show their state.
  SELECT count(*) INTO v_explanation_completed_count
  FROM public.study_explanations e
  JOIN public.study_subjects s ON s.id = e.subject_id
  WHERE e.user_id = p_actor_uid AND s.target_month = v_month
    AND e.status = 'completed'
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
      'explanations', COALESCE(v_explanation_completed_count, 0),
      'material_quizzes', COALESCE(v_quiz_link_count, 0),
      'file_storage_bytes',
        public.study_file_used_bytes(p_actor_uid, v_retention)),
    'month_focus', v_focus,
    'subjects', v_subjects,
    'materials', v_materials,
    'explanations', v_explanations);
END;
$$;
REVOKE ALL ON FUNCTION public.study_hub_get_for(text, text) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.study_hub_get_for(text, text) TO service_role;

-- ---------------------------------------------------------------------------
-- 4) study_explanation_add_for: the 160000 body, but the saved row is
--    explicitly completed, pending jobs count toward the cap, and the
--    return is the public shape. (The web wrapper study_explanation_add
--    calls this twin and needs no change.)
-- ---------------------------------------------------------------------------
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
  -- Pending Cosmo jobs hold a slot too, so a burst of requests cannot
  -- overshoot the cap when they all land; failed rows free theirs.
  SELECT count(*) INTO v_count FROM public.study_explanations
  WHERE subject_id = p_subject_id AND user_id = p_actor_uid
    AND status IN ('completed', 'pending')
    AND created_at + make_interval(days => v_retention) > now();
  IF v_count >= (v_limits ->> 'explanations_per_subject')::integer THEN
    RAISE EXCEPTION 'study_explanation_limit';
  END IF;
  INSERT INTO public.study_explanations (
    user_id, subject_id, material_id, title, body_md, source_kind,
    cosmo_job_ref, status, completed_at)
  VALUES (
    p_actor_uid, p_subject_id, p_material_id, trim(p_title), p_body_md,
    COALESCE(p_source_kind, 'cosmo'),
    NULLIF(trim(COALESCE(p_cosmo_job_ref, '')), ''), 'completed', now())
  RETURNING * INTO v_row;
  RETURN public.study_explanation_public_json(v_row, v_retention);
END;
$$;
REVOKE ALL ON FUNCTION public.study_explanation_add_for(text, uuid, text, text, text, text, uuid)
  FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.study_explanation_add_for(text, uuid, text, text, text, text, uuid)
  TO service_role;

-- ---------------------------------------------------------------------------
-- 5) Explanation job RPCs (service_role only). Request/retry assert the
--    actor and take the per-member lock like every study write; attach /
--    complete / fail are gateway bookkeeping keyed by (owner, pending,
--    gateway_id) so they still land if the member was suspended mid-job.
-- ---------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.study_explain_request_for(
  p_actor_uid text, p_material_id uuid
)
RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public
AS $$
DECLARE
  v_limits jsonb;
  v_retention integer;
  v_material public.study_materials%ROWTYPE;
  v_subject public.study_subjects%ROWTYPE;
  v_existing_id uuid;
  v_count integer;
  v_row public.study_explanations%ROWTYPE;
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
  v_subject := public.study_assert_subject_writable(
    p_actor_uid, v_material.subject_id,
    (v_limits ->> 'subjects_per_month')::integer);
  IF v_material.created_at + make_interval(days => v_retention) <= now() THEN
    RAISE EXCEPTION 'study_file_expired';
  END IF;

  -- One in-flight Cosmo job per material: a double tap (or a second
  -- device) joins the running job instead of starting a rival one.
  SELECT id INTO v_existing_id FROM public.study_explanations
  WHERE material_id = p_material_id AND user_id = p_actor_uid
    AND source_kind = 'cosmo' AND status = 'pending'
  ORDER BY created_at DESC
  LIMIT 1;
  IF v_existing_id IS NOT NULL THEN
    RETURN public.study_explain_request_json(
      v_existing_id, true, 'pending', v_subject.name, v_material);
  END IF;

  SELECT count(*) INTO v_count FROM public.study_explanations
  WHERE subject_id = v_material.subject_id AND user_id = p_actor_uid
    AND status IN ('completed', 'pending')
    AND created_at + make_interval(days => v_retention) > now();
  IF v_count >= (v_limits ->> 'explanations_per_subject')::integer THEN
    RAISE EXCEPTION 'study_explanation_limit';
  END IF;

  INSERT INTO public.study_explanations (
    user_id, subject_id, material_id, title, body_md, source_kind,
    status, attempt_count, requested_at)
  VALUES (
    p_actor_uid, v_material.subject_id, p_material_id,
    left('شرح ' || v_material.title, 200), NULL, 'cosmo',
    'pending', 1, now())
  RETURNING * INTO v_row;
  RETURN public.study_explain_request_json(
    v_row.id, false, 'pending', v_subject.name, v_material);
END;
$$;
REVOKE ALL ON FUNCTION public.study_explain_request_for(text, uuid)
  FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.study_explain_request_for(text, uuid)
  TO service_role;

CREATE OR REPLACE FUNCTION public.study_explain_retry_for(
  p_actor_uid text, p_explanation_id uuid
)
RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public
AS $$
DECLARE
  v_limits jsonb;
  v_retention integer;
  v_row public.study_explanations%ROWTYPE;
  v_material public.study_materials%ROWTYPE;
  v_subject public.study_subjects%ROWTYPE;
  v_count integer;
BEGIN
  PERFORM public.study_timetable_assert_actor(p_actor_uid);
  PERFORM pg_advisory_xact_lock(hashtext('study:' || p_actor_uid));
  v_limits := public.study_limits(public.membership_rank(p_actor_uid));
  v_retention := (v_limits ->> 'retention_days')::integer;

  SELECT * INTO v_row FROM public.study_explanations
  WHERE id = p_explanation_id AND user_id = p_actor_uid;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'not_found';
  END IF;
  IF v_row.status <> 'failed' THEN
    RAISE EXCEPTION 'invalid_explanation';
  END IF;
  IF v_row.material_id IS NULL THEN
    RAISE EXCEPTION 'not_found';
  END IF;
  IF v_row.attempt_count >= 10 THEN
    RAISE EXCEPTION 'study_explanation_attempts_exhausted';
  END IF;

  -- The failed row holds no slot; rejoining pending must fit the cap.
  SELECT count(*) INTO v_count FROM public.study_explanations
  WHERE subject_id = v_row.subject_id AND user_id = p_actor_uid
    AND status IN ('completed', 'pending')
    AND created_at + make_interval(days => v_retention) > now();
  IF v_count >= (v_limits ->> 'explanations_per_subject')::integer THEN
    RAISE EXCEPTION 'study_explanation_limit';
  END IF;

  SELECT * INTO v_material FROM public.study_materials
  WHERE id = v_row.material_id AND user_id = p_actor_uid;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'not_found';
  END IF;
  v_subject := public.study_assert_subject_writable(
    p_actor_uid, v_material.subject_id,
    (v_limits ->> 'subjects_per_month')::integer);
  IF v_material.created_at + make_interval(days => v_retention) <= now() THEN
    RAISE EXCEPTION 'study_file_expired';
  END IF;

  UPDATE public.study_explanations
  SET status = 'pending',
      body_md = NULL,
      error_code = NULL,
      gateway_id = NULL,
      request_id = NULL,
      attempt_count = attempt_count + 1,
      requested_at = now(),
      completed_at = NULL,
      failed_at = NULL,
      updated_at = now()
  WHERE id = p_explanation_id AND user_id = p_actor_uid
    AND status = 'failed';
  IF NOT FOUND THEN
    RAISE EXCEPTION 'invalid_explanation';
  END IF;
  RETURN public.study_explain_request_json(
    p_explanation_id, false, 'pending', v_subject.name, v_material);
END;
$$;
REVOKE ALL ON FUNCTION public.study_explain_retry_for(text, uuid)
  FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.study_explain_retry_for(text, uuid)
  TO service_role;

-- Bind the gateway job to the pending row. Returns false when the row is
-- no longer pending (already completed/failed/swept) so the Worker can
-- drop the job instead of polling a dead row.
CREATE OR REPLACE FUNCTION public.study_explain_attach_gateway_for(
  p_actor_uid text, p_explanation_id uuid,
  p_gateway_id text, p_request_id text
)
RETURNS boolean
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public
AS $$
BEGIN
  IF p_gateway_id IS NULL OR trim(p_gateway_id) = '' THEN
    RETURN false;
  END IF;
  UPDATE public.study_explanations
  SET gateway_id = p_gateway_id,
      request_id = p_request_id,
      updated_at = now()
  WHERE id = p_explanation_id AND user_id = p_actor_uid
    AND status = 'pending';
  RETURN FOUND;
END;
$$;
REVOKE ALL ON FUNCTION public.study_explain_attach_gateway_for(text, uuid, text, text)
  FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.study_explain_attach_gateway_for(text, uuid, text, text)
  TO service_role;

-- Land the finished شرح. Only the attempt that owns the gateway_id can
-- complete the row; an empty/blank body never completes it.
CREATE OR REPLACE FUNCTION public.study_explain_complete_for(
  p_actor_uid text, p_explanation_id uuid,
  p_gateway_id text, p_body_md text
)
RETURNS boolean
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public
AS $$
DECLARE
  v_body text := left(trim(COALESCE(p_body_md, '')), 32768);
BEGIN
  IF char_length(v_body) < 1 THEN
    RETURN false;
  END IF;
  UPDATE public.study_explanations
  SET status = 'completed',
      body_md = v_body,
      error_code = NULL,
      completed_at = now(),
      failed_at = NULL,
      updated_at = now()
  WHERE id = p_explanation_id AND user_id = p_actor_uid
    AND status = 'pending' AND gateway_id = p_gateway_id;
  RETURN FOUND;
END;
$$;
REVOKE ALL ON FUNCTION public.study_explain_complete_for(text, uuid, text, text)
  FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.study_explain_complete_for(text, uuid, text, text)
  TO service_role;

-- Fail the pending row. p_gateway_id NULL means "whatever attempt is
-- attached" (e.g. the Worker could not even create the gateway job).
CREATE OR REPLACE FUNCTION public.study_explain_fail_for(
  p_actor_uid text, p_explanation_id uuid,
  p_gateway_id text, p_error_code text
)
RETURNS boolean
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public
AS $$
BEGIN
  UPDATE public.study_explanations
  SET status = 'failed',
      body_md = NULL,
      error_code = left(p_error_code, 80),
      failed_at = now(),
      updated_at = now()
  WHERE id = p_explanation_id AND user_id = p_actor_uid
    AND status = 'pending'
    AND (p_gateway_id IS NULL OR gateway_id = p_gateway_id);
  RETURN FOUND;
END;
$$;
REVOKE ALL ON FUNCTION public.study_explain_fail_for(text, uuid, text, text)
  FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.study_explain_fail_for(text, uuid, text, text)
  TO service_role;

-- Attached pending jobs, oldest first, for the Worker's poll loop.
CREATE OR REPLACE FUNCTION public.study_explain_pending()
RETURNS jsonb
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public
AS $$
  SELECT COALESCE(
           jsonb_agg(
             jsonb_build_object(
               'id', p.id,
               'user_id', p.user_id,
               'gateway_id', p.gateway_id,
               'request_id', p.request_id,
               'requested_at', p.requested_at)
             ORDER BY p.requested_at),
           '[]'::jsonb)
  FROM (
    SELECT id, user_id, gateway_id, request_id, requested_at
    FROM public.study_explanations
    WHERE status = 'pending' AND gateway_id IS NOT NULL
    ORDER BY requested_at ASC
    LIMIT 20
  ) p;
$$;
REVOKE ALL ON FUNCTION public.study_explain_pending()
  FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.study_explain_pending()
  TO service_role;

-- A job pending past 30 minutes is dead (gateway reply lost or never
-- attached): fail it as 'timeout' so the member can retry. Returns how
-- many rows were swept.
CREATE OR REPLACE FUNCTION public.study_explain_sweep_stale()
RETURNS integer
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public
AS $$
DECLARE
  v_swept integer;
BEGIN
  UPDATE public.study_explanations
  SET status = 'failed',
      body_md = NULL,
      error_code = 'timeout',
      failed_at = now(),
      updated_at = now()
  WHERE status = 'pending'
    AND requested_at < now() - interval '30 minutes';
  GET DIAGNOSTICS v_swept = ROW_COUNT;
  RETURN v_swept;
END;
$$;
REVOKE ALL ON FUNCTION public.study_explain_sweep_stale()
  FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.study_explain_sweep_stale()
  TO service_role;

-- ---------------------------------------------------------------------------
-- 6) Column-level SELECT for authenticated: RLS still scopes to own rows,
--    but gateway_id/request_id are no longer readable even directly.
-- ---------------------------------------------------------------------------
REVOKE ALL ON TABLE public.study_explanations FROM PUBLIC, anon, authenticated;
GRANT SELECT (
  id, user_id, subject_id, material_id, title, body_md, source_kind,
  cosmo_job_ref, created_at, status, error_code, attempt_count,
  requested_at, completed_at, failed_at, updated_at
) ON TABLE public.study_explanations TO authenticated;
GRANT ALL ON TABLE public.study_explanations TO service_role;

NOTIFY pgrst, 'reload schema';
