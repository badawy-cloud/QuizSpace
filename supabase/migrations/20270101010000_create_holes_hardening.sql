-- Create-flow holes (audit 2026-12-31 23:55, verified live 2027-01-01):
-- 1) Members could INSERT/UPDATE extraction_jobs (+chunks) directly through
--    PostgREST, bypassing the worker's paid gate and daily cap; the stalled
--    sweep then enqueued the row. No client code writes these tables (web and
--    app go through the worker, which uses the service role), so member
--    write access is revoked. SELECT-own stays.
-- 2) A direct quiz insert only had to name itself creator: stats, badge,
--    creator name and classroom_id were taken as sent, and every insert
--    minted 50 creator points with no daily cap. A BEFORE INSERT trigger
--    now forces server values, checks classroom membership for direct
--    member inserts, and the creator reward is capped per Cairo day.
--    A matching BEFORE UPDATE guard stops the same spoofing through the
--    owner update policy; it only binds direct member writes
--    (current_user='authenticated'), never service-role or definer RPCs
--    that legitimately move total_plays/avg_rating.
-- Youssef authorised 31 Dec (half-hour fixes + 22:14 manager/developer).

-- 1. Extraction jobs: worker-only writes.
REVOKE INSERT, UPDATE ON public.extraction_jobs FROM authenticated;
REVOKE INSERT, UPDATE ON public.extraction_job_chunks FROM authenticated;
DROP POLICY IF EXISTS extraction_jobs_insert_own ON public.extraction_jobs;
DROP POLICY IF EXISTS extraction_jobs_update_own ON public.extraction_jobs;
DROP POLICY IF EXISTS extraction_job_chunks_insert_own ON public.extraction_job_chunks;
DROP POLICY IF EXISTS extraction_job_chunks_update_own ON public.extraction_job_chunks;

-- 2. Quiz insert/update guard.
CREATE OR REPLACE FUNCTION public.guard_quiz_insert()
RETURNS trigger
LANGUAGE plpgsql
SET search_path = public
AS $$
DECLARE
  v_name text;
  v_badge_tier text;
  v_badge_color text;
  v_name_color text;
  v_is_premium boolean;
  v_is_admin boolean;
BEGIN
  -- Stats are earned, never declared.
  NEW.total_plays := 0;
  NEW.avg_rating := 0;
  NEW.ratings_count := 0;
  NEW.classification_attempts := 0;
  NEW.category_source := NULL;
  NEW.classified_at := NULL;
  NEW.classification_error := NULL;
  IF NEW.questions IS NOT NULL AND jsonb_typeof(NEW.questions) = 'array' THEN
    NEW.question_count := jsonb_array_length(NEW.questions);
  END IF;

  -- Creator identity comes from the profile, mirroring the web creator:
  -- badge/name-colour only for premium members, defaults otherwise.
  SELECT u.name, u.badge_tier, u.badge_color, u.name_color,
         coalesce(u.is_premium, false), coalesce(u.is_admin, false)
    INTO v_name, v_badge_tier, v_badge_color, v_name_color, v_is_premium, v_is_admin
    FROM public.users u
   WHERE u.uid = NEW.creator_id;
  IF FOUND THEN
    IF v_name IS NOT NULL AND btrim(v_name) <> '' THEN
      NEW.creator_name := v_name;
    END IF;
    IF v_is_premium THEN
      NEW.creator_badge_tier := coalesce(nullif(v_badge_tier, ''), 'none');
      NEW.creator_badge_color := coalesce(nullif(v_badge_color, ''), 'blue');
      NEW.creator_name_color := coalesce(nullif(v_name_color, ''), 'default');
    ELSE
      NEW.creator_badge_tier := 'none';
      NEW.creator_badge_color := 'blue';
      NEW.creator_name_color := 'default';
    END IF;
  ELSE
    NEW.creator_badge_tier := 'none';
    NEW.creator_badge_color := 'blue';
    NEW.creator_name_color := 'default';
  END IF;

  -- Classroom routing must be consistent, and a direct member insert may
  -- only land in a classroom the creator owns or belongs to (admins keep
  -- the web picker's publish-anywhere behaviour). Service-role paths
  -- (app edge create, backup restore, Cosmo persist) already check or
  -- null the classroom themselves and are not re-judged here.
  IF NEW.classroom_id IS NOT NULL AND btrim(NEW.classroom_id) = '' THEN
    NEW.classroom_id := NULL;
  END IF;
  IF NEW.classroom_id IS NOT NULL THEN
    IF current_user = 'authenticated' AND NOT coalesce(v_is_admin, false) THEN
      IF NOT EXISTS (SELECT 1 FROM public.classrooms c
                      WHERE c.id = NEW.classroom_id AND c.created_by = NEW.creator_id)
         AND NOT EXISTS (SELECT 1 FROM public.classroom_students cs
                          WHERE cs.class_id = NEW.classroom_id AND cs.student_id = NEW.creator_id) THEN
        RAISE EXCEPTION 'classroom_not_yours';
      END IF;
    END IF;
    NEW.distribution_routing := 'classroom';
  ELSIF NEW.distribution_routing = 'classroom' THEN
    NEW.distribution_routing := 'public';
  END IF;
  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS quizzes_guard_insert ON public.quizzes;
CREATE TRIGGER quizzes_guard_insert
BEFORE INSERT ON public.quizzes
FOR EACH ROW EXECUTE FUNCTION public.guard_quiz_insert();

CREATE OR REPLACE FUNCTION public.guard_quiz_update()
RETURNS trigger
LANGUAGE plpgsql
SET search_path = public
AS $$
DECLARE
  v_is_admin boolean;
BEGIN
  -- Only direct member writes are bound. Service-role and SECURITY DEFINER
  -- RPCs (submit/rating/classification) run as another role and keep
  -- moving the earned columns.
  IF current_user <> 'authenticated' THEN
    RETURN NEW;
  END IF;
  NEW.creator_id := OLD.creator_id;
  NEW.creator_name := OLD.creator_name;
  NEW.creator_badge_tier := OLD.creator_badge_tier;
  NEW.creator_badge_color := OLD.creator_badge_color;
  NEW.creator_name_color := OLD.creator_name_color;
  NEW.total_plays := OLD.total_plays;
  NEW.avg_rating := OLD.avg_rating;
  NEW.ratings_count := OLD.ratings_count;
  NEW.category_source := OLD.category_source;
  NEW.classified_at := OLD.classified_at;
  NEW.classification_attempts := OLD.classification_attempts;
  NEW.classification_error := OLD.classification_error;
  NEW.created_at := OLD.created_at;
  IF NEW.questions IS NOT NULL AND jsonb_typeof(NEW.questions) = 'array' THEN
    NEW.question_count := jsonb_array_length(NEW.questions);
  END IF;
  IF NEW.classroom_id IS NOT NULL AND btrim(NEW.classroom_id) = '' THEN
    NEW.classroom_id := NULL;
  END IF;
  IF NEW.classroom_id IS NOT NULL AND NEW.classroom_id IS DISTINCT FROM OLD.classroom_id THEN
    SELECT coalesce(u.is_admin, false) INTO v_is_admin
      FROM public.users u WHERE u.uid = NEW.creator_id;
    IF NOT coalesce(v_is_admin, false)
       AND NOT EXISTS (SELECT 1 FROM public.classrooms c
                        WHERE c.id = NEW.classroom_id AND c.created_by = NEW.creator_id)
       AND NOT EXISTS (SELECT 1 FROM public.classroom_students cs
                        WHERE cs.class_id = NEW.classroom_id AND cs.student_id = NEW.creator_id) THEN
      RAISE EXCEPTION 'classroom_not_yours';
    END IF;
  END IF;
  IF NEW.classroom_id IS NOT NULL THEN
    NEW.distribution_routing := 'classroom';
  ELSIF NEW.distribution_routing = 'classroom' THEN
    NEW.distribution_routing := 'public';
  END IF;
  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS quizzes_guard_update ON public.quizzes;
CREATE TRIGGER quizzes_guard_update
BEFORE UPDATE ON public.quizzes
FOR EACH ROW EXECUTE FUNCTION public.guard_quiz_update();

-- 3. Creator reward: 50 points, at most 10 rewarded creations per Cairo
-- day (creation itself stays unlimited; the badge is still granted).
CREATE OR REPLACE FUNCTION public.award_quiz_creator_reward()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_points integer := 50;
  v_rows integer := 0;
  v_today integer := 0;
BEGIN
  IF NEW.creator_id IS NULL OR NEW.creator_id::text = '' THEN RETURN NEW; END IF;
  INSERT INTO public.user_reward_badges(user_id, badge_id)
  VALUES (NEW.creator_id::text, 'creator') ON CONFLICT DO NOTHING;
  SELECT count(*) INTO v_today
    FROM public.reward_points_ledger
   WHERE user_id = NEW.creator_id::text
     AND event_type = 'quiz_creation'
     AND (created_at AT TIME ZONE 'Africa/Cairo')::date
       = (now() AT TIME ZONE 'Africa/Cairo')::date;
  IF v_today >= 10 THEN RETURN NEW; END IF;
  INSERT INTO public.reward_points_ledger (user_id, points, event_type, event_key, reference_id, metadata)
  VALUES (NEW.creator_id::text, v_points, 'quiz_creation', 'quiz_creation:' || NEW.id, NEW.id,
          jsonb_build_object('quiz_title', NEW.title))
  ON CONFLICT (user_id, event_key) DO NOTHING;
  GET DIAGNOSTICS v_rows = ROW_COUNT;
  INSERT INTO public.user_reward_balances (user_id, points, level)
  VALUES (NEW.creator_id::text, CASE WHEN v_rows > 0 THEN v_points ELSE 0 END,
          public.reward_level_for_points(CASE WHEN v_rows > 0 THEN v_points ELSE 0 END))
  ON CONFLICT (user_id) DO UPDATE SET
    points = public.user_reward_balances.points + CASE WHEN v_rows > 0 THEN v_points ELSE 0 END,
    level = public.reward_level_for_points(public.user_reward_balances.points + CASE WHEN v_rows > 0 THEN v_points ELSE 0 END),
    updated_at = now();
  RETURN NEW;
END;
$$;

NOTIFY pgrst, 'reload schema';
