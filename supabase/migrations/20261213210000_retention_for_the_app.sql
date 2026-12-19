-- Parity Pack 2 (retention): actor-scoped twins of the auth.uid()-bound
-- daily-quiz / rewards RPCs, for the mobile session function.
--
-- The Flutter app has no Supabase session: it authenticates with Firebase
-- and the Edge function (mobile-firebase-session-v2) resolves the app uid
-- and calls these with the service role. Every body below is the web
-- function's own body with exactly one change: the member arrives as
-- p_actor_uid instead of being read from auth.uid(). Tier derivation,
-- scoring, claim gates, Cairo-midnight box rules and payouts are the
-- database's, unchanged, so web and app can never pay differently.
--
-- Sources (latest tracked definition of each):
--   quizspace_resolve_daily_quiz_tier   20261110194201
--   get_user_daily_quiz_slot_v2         20261110212112
--   claim/release refresh               20261110194201
--   finalize_user_daily_quiz_refresh_v2 20261110212112
--   complete_user_daily_quiz            20261108110000
--   submit_user_daily_quiz_attempt_v2   20261110213904
--   claim_daily_challenge, weekly tasks, VIP leaderboard
--                                       20260728 consolidated baseline
--   claim_daily_reward_box, daily_reward_box_status
--                                       20261211103000 (Cairo midnight)
--   daily_reward_box_odds               20261210234500
--
-- An actor-taking function callable by anon/authenticated is an
-- impersonation hole, so every function here is service-role only.
-- Manual apply by the owner, like the other 20261213* files. Until it
-- lands, the Edge actions answer not_available and the app hides the
-- affected sections instead of faking them.

-- Abuse limits for the new mobile actions. Edge is stateless, so the
-- counter lives here: one fixed-window bucket per (user, action).
-- Returns true while the caller is within the limit.
CREATE TABLE IF NOT EXISTS public.mobile_action_rate_limits (
  user_id TEXT NOT NULL,
  action TEXT NOT NULL,
  window_start TIMESTAMPTZ NOT NULL,
  count INTEGER NOT NULL DEFAULT 0,
  PRIMARY KEY (user_id, action, window_start)
);

ALTER TABLE public.mobile_action_rate_limits ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.mobile_action_rate_limits FROM PUBLIC, anon, authenticated;

CREATE OR REPLACE FUNCTION public.mobile_rate_limit_hit(
  p_user TEXT, p_action TEXT, p_limit INTEGER, p_window_seconds INTEGER
)
RETURNS BOOLEAN
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_window TIMESTAMPTZ;
  v_count INTEGER;
BEGIN
  IF p_user IS NULL OR p_user = '' OR p_action IS NULL OR p_action = ''
     OR p_limit IS NULL OR p_limit < 1
     OR p_window_seconds IS NULL OR p_window_seconds < 1 THEN
    RETURN FALSE;
  END IF;
  v_window := to_timestamp(
    floor(extract(epoch FROM now()) / p_window_seconds) * p_window_seconds);
  INSERT INTO public.mobile_action_rate_limits (user_id, action, window_start, count)
  VALUES (p_user, p_action, v_window, 1)
  ON CONFLICT (user_id, action, window_start)
  DO UPDATE SET count = public.mobile_action_rate_limits.count + 1
  RETURNING count INTO v_count;
  -- Opportunistic sweep so the table cannot grow without bound.
  IF v_count = 1 THEN
    DELETE FROM public.mobile_action_rate_limits
    WHERE user_id = p_user AND window_start < now() - interval '2 days';
  END IF;
  RETURN v_count <= p_limit;
END;
$$;

CREATE OR REPLACE FUNCTION public.quizspace_resolve_daily_quiz_tier_for(p_actor_uid TEXT)
RETURNS TEXT
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_user public.users%ROWTYPE;
BEGIN
  IF p_actor_uid IS NULL OR p_actor_uid = '' THEN
    RAISE EXCEPTION 'Not authorized';
  END IF;

  SELECT * INTO v_user
  FROM public.users
  WHERE uid::TEXT = p_actor_uid
  LIMIT 1;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'User profile not found';
  END IF;

  IF NOT public.effective_membership_active(
    v_user.is_premium, v_user.is_lifetime, v_user.is_founder, v_user.renewal_date
  ) THEN
    RETURN 'free';
  END IF;

  IF lower(coalesce(v_user.plan_name, '')) LIKE '%diamond%'
     OR lower(coalesce(v_user.plan_name, '')) LIKE '%الماسي%'
     OR lower(coalesce(v_user.plan_name, '')) LIKE '%الماسية%' THEN
    RETURN 'diamond';
  END IF;

  IF lower(coalesce(v_user.plan_name, '')) LIKE '%gold%'
     OR lower(coalesce(v_user.plan_name, '')) LIKE '%الذهبي%'
     OR lower(coalesce(v_user.plan_name, '')) LIKE '%الذهبية%' THEN
    RETURN 'gold';
  END IF;

  -- Active legacy premium accounts without a recognized label retain Gold behavior.
  RETURN 'gold';
END;
$$;

CREATE OR REPLACE FUNCTION public.get_user_daily_quiz_slot_for(p_actor_uid TEXT)
RETURNS TABLE (
  quiz_id TEXT,
  quiz_payload JSONB,
  generated_at TIMESTAMPTZ,
  answered_at TIMESTAMPTZ,
  next_available_at TIMESTAMPTZ,
  refreshing BOOLEAN,
  refresh_interval_seconds INTEGER,
  seconds_until_refresh INTEGER
)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_tier TEXT := public.quizspace_resolve_daily_quiz_tier_for(p_actor_uid);
BEGIN
  -- Only slots created by the v2 server finalizer have a trusted bank_id.
  UPDATE public.daily_quiz_user_slots AS s
  SET quiz_id = NULL,
      quiz_payload = NULL,
      generated_at = NULL,
      refreshing = FALSE,
      bank_id = NULL
  WHERE s.user_id = p_actor_uid
    AND s.tier = v_tier
    AND s.answered_at IS NULL
    AND (
      (s.quiz_payload IS NOT NULL AND (
        s.bank_id IS NULL
        OR s.quiz_payload->>'source_bank_id' IS DISTINCT FROM s.bank_id
        OR NOT EXISTS (SELECT 1 FROM public.daily_quiz_bank b WHERE b.id = s.bank_id AND b.is_active)
      ))
      OR (s.quiz_payload IS NULL AND s.bank_id IS NOT NULL)
    );

  RETURN QUERY
  SELECT s.quiz_id,
         s.quiz_payload,
         s.generated_at,
         s.answered_at,
         s.next_available_at,
         s.refreshing,
         s.refresh_interval_seconds,
         CASE
           WHEN s.next_available_at IS NULL THEN 0
           ELSE GREATEST(0, CEIL(EXTRACT(EPOCH FROM (s.next_available_at - now())))::INTEGER)
         END
  FROM public.daily_quiz_user_slots AS s
  WHERE s.user_id = p_actor_uid
    AND s.tier = v_tier;
END;
$$;

CREATE OR REPLACE FUNCTION public.claim_user_daily_quiz_refresh_for(p_actor_uid TEXT)
RETURNS BOOLEAN
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  s public.daily_quiz_user_slots%ROWTYPE;
  v_tier TEXT := public.quizspace_resolve_daily_quiz_tier_for(p_actor_uid);
  v_interval INTEGER := public.quizspace_daily_quiz_interval(v_tier);
BEGIN
  INSERT INTO public.daily_quiz_user_slots (user_id, tier, refresh_interval_seconds)
  VALUES (p_actor_uid, v_tier, v_interval)
  ON CONFLICT (user_id, tier) DO UPDATE
    SET refresh_interval_seconds = EXCLUDED.refresh_interval_seconds;

  SELECT * INTO s
  FROM public.daily_quiz_user_slots
  WHERE user_id = p_actor_uid AND tier = v_tier
  FOR UPDATE;

  IF s.refreshing AND (s.generated_at IS NULL OR now() - s.generated_at > interval '10 minutes') THEN
    UPDATE public.daily_quiz_user_slots SET refreshing = false
    WHERE user_id = p_actor_uid AND tier = v_tier;
    s.refreshing := false;
  END IF;

  IF s.refreshing THEN RETURN false; END IF;

  IF s.quiz_payload IS NOT NULL AND s.answered_at IS NULL THEN
    IF s.generated_at IS NULL OR now() - s.generated_at < (v_interval * interval '1 second') THEN
      RETURN false;
    END IF;
    UPDATE public.daily_quiz_user_slots
    SET quiz_id = NULL, quiz_payload = NULL, generated_at = NULL
    WHERE user_id = p_actor_uid AND tier = v_tier;
  END IF;

  IF s.next_available_at IS NOT NULL AND now() < s.next_available_at THEN
    RETURN false;
  END IF;

  UPDATE public.daily_quiz_user_slots
  SET refreshing = true, refresh_interval_seconds = v_interval
  WHERE user_id = p_actor_uid AND tier = v_tier;
  RETURN true;
END;
$$;

CREATE OR REPLACE FUNCTION public.finalize_user_daily_quiz_refresh_for(p_actor_uid TEXT, p_quiz_request JSONB)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_tier TEXT := public.quizspace_resolve_daily_quiz_tier_for(p_actor_uid);
  v_interval INTEGER := public.quizspace_daily_quiz_interval(v_tier);
  v_quiz_id TEXT := p_quiz_request->>'id';
  v_parts TEXT[];
  v_bank_id TEXT;
  v_bank public.daily_quiz_bank%ROWTYPE;
  v_questions JSONB;
  v_payload JSONB;
  v_rows INTEGER;
BEGIN
  IF jsonb_typeof(p_quiz_request) IS DISTINCT FROM 'object' THEN
    RAISE EXCEPTION 'Invalid daily quiz request';
  END IF;

  v_parts := regexp_match(v_quiz_id, '^daily-(.+)-([0-9]+)-([0-9]{2})$');
  IF v_parts IS NULL OR v_parts[1] <> p_actor_uid THEN
    RAISE EXCEPTION 'Invalid daily quiz identifier';
  END IF;

  IF v_parts[2]::BIGINT < floor(extract(epoch FROM now()) / v_interval)::BIGINT - 1
     OR v_parts[2]::BIGINT > floor(extract(epoch FROM now()) / v_interval)::BIGINT + 1 THEN
    RAISE EXCEPTION 'Daily quiz window is invalid';
  END IF;

  v_bank_id := 'daily-bank-' || v_parts[3];
  SELECT * INTO v_bank
  FROM public.daily_quiz_bank
  WHERE id = v_bank_id AND is_active = TRUE;

  IF NOT FOUND THEN RAISE EXCEPTION 'Daily quiz bank is unavailable'; END IF;

  SELECT jsonb_agg(
    jsonb_build_object(
      'id', v_quiz_id || '-q' || q.ordinality,
      'text', q.question->>'text',
      'options', q.question->'options',
      'type', COALESCE(q.question->>'type', 'mcq'),
      'number', q.ordinality,
      'correctIndex', -1
    )
    ORDER BY q.ordinality
  )
  INTO v_questions
  FROM jsonb_array_elements(v_bank.questions) WITH ORDINALITY AS q(question, ordinality);

  IF v_questions IS NULL OR jsonb_array_length(v_questions) <> jsonb_array_length(v_bank.questions) THEN
    RAISE EXCEPTION 'Daily quiz bank is incomplete';
  END IF;

  v_payload := jsonb_build_object(
    'id', v_quiz_id,
    'source_bank_id', v_bank_id,
    'title', CASE WHEN p_quiz_request->>'lang' = 'en'
      THEN 'Daily Challenge — ' || v_bank.title_en
      ELSE 'التحدي اليومي — ' || v_bank.title_ar END,
    'description', CASE WHEN p_quiz_request->>'lang' = 'en'
      THEN v_bank.description_en ELSE v_bank.description_ar END,
    'category', CASE WHEN p_quiz_request->>'lang' = 'en'
      THEN 'Daily • ' || v_bank.category_en ELSE 'يومي • ' || v_bank.category_ar END,
    'questions', v_questions,
    'timeLimit', v_bank.time_limit,
    'creatorId', 'quizspace-daily-bank',
    'creatorName', CASE WHEN p_quiz_request->>'lang' = 'en'
      THEN 'QuizSpace • Rotating Challenge' ELSE 'QuizSpace • تحدٍ متجدد' END,
    'createdAt', now(),
    'totalPlays', 0,
    'avgRating', 0,
    'ratingsCount', 0
  );

  UPDATE public.daily_quiz_user_slots
  SET quiz_id = NULL,
      bank_id = v_bank_id,
      quiz_payload = v_payload,
      generated_at = now(),
      answered_at = NULL,
      next_available_at = NULL,
      refreshing = FALSE,
      refresh_interval_seconds = v_interval
  WHERE user_id = p_actor_uid
    AND tier = v_tier
    AND refreshing = TRUE;

  GET DIAGNOSTICS v_rows = ROW_COUNT;
  IF v_rows <> 1 THEN RAISE EXCEPTION 'Daily quiz refresh was not claimed'; END IF;
  RETURN v_payload;
END;
$$;

CREATE OR REPLACE FUNCTION public.release_user_daily_quiz_refresh_for(p_actor_uid TEXT)
RETURNS VOID
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_tier TEXT := public.quizspace_resolve_daily_quiz_tier_for(p_actor_uid);
BEGIN
  UPDATE public.daily_quiz_user_slots
  SET refreshing = false
  WHERE user_id = p_actor_uid AND tier = v_tier AND refreshing = true;
END;
$$;

CREATE OR REPLACE FUNCTION public.complete_user_daily_quiz_for(p_actor_uid TEXT, p_quiz_id TEXT)
RETURNS BOOLEAN
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_tier TEXT;
  v_interval INTEGER;
  v_updated INTEGER;
BEGIN
  IF p_actor_uid IS NULL OR p_actor_uid = '' THEN
    RAISE EXCEPTION 'Not authorized';
  END IF;

  SELECT tier INTO v_tier
    FROM public.daily_quiz_user_slots
   WHERE user_id = p_actor_uid
     AND answered_at IS NULL
     AND (quiz_payload->>'id' = p_quiz_id OR quiz_id = p_quiz_id)
   ORDER BY generated_at DESC NULLS LAST
   LIMIT 1
   FOR UPDATE;

  IF v_tier IS NULL THEN
    RETURN FALSE;
  END IF;

  v_interval := public.quizspace_daily_quiz_interval(v_tier);
  UPDATE public.daily_quiz_user_slots
     SET quiz_id = NULL,
         quiz_payload = NULL,
         answered_at = now(),
         next_available_at = now() + (v_interval * interval '1 second'),
         refresh_interval_seconds = v_interval,
         refreshing = false
   WHERE user_id = p_actor_uid
     AND tier = v_tier
     AND answered_at IS NULL
     AND (quiz_payload->>'id' = p_quiz_id OR quiz_id = p_quiz_id);

  GET DIAGNOSTICS v_updated = ROW_COUNT;
  RETURN v_updated = 1;
END;
$$;

CREATE OR REPLACE FUNCTION public.submit_user_daily_quiz_attempt_for(p_actor_uid text, p_quiz_id text, p_taker_name text, p_answers jsonb, p_rating integer DEFAULT NULL::integer, p_feedback text DEFAULT ''::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
  v_user_id TEXT := p_actor_uid;
  v_slot public.daily_quiz_user_slots%ROWTYPE;
  v_completion public.daily_quiz_completions%ROWTYPE;
  v_bank public.daily_quiz_bank%ROWTYPE;
  v_bank_id TEXT;
  v_completion_id TEXT;
  v_total INTEGER;
  v_score INTEGER;
  v_quiz_xp INTEGER := 0;
  v_points INTEGER := 0;
  v_points_awarded INTEGER := 0;
  v_total_points INTEGER := 0;
  v_rows INTEGER := 0;
  v_inserted BOOLEAN := FALSE;
  v_correct_answers JSONB;
  v_taker_name TEXT := left(COALESCE(NULLIF(trim(p_taker_name), ''), 'طالب متميز'), 100);
BEGIN
  IF v_user_id IS NULL THEN RAISE EXCEPTION 'Authentication required'; END IF;
  IF p_quiz_id IS NULL OR p_quiz_id !~ '^daily-[A-Za-z0-9-]{8,200}$' THEN
    RAISE EXCEPTION 'Invalid daily quiz identifier';
  END IF;
  IF p_rating IS NOT NULL AND (p_rating < 1 OR p_rating > 5) THEN RAISE EXCEPTION 'Invalid quiz rating'; END IF;
  IF length(COALESCE(p_feedback, '')) > 4000 THEN RAISE EXCEPTION 'Feedback is too long'; END IF;
  IF jsonb_typeof(p_answers) IS DISTINCT FROM 'array' THEN RAISE EXCEPTION 'Answers must be an array'; END IF;

  SELECT * INTO v_slot
  FROM public.daily_quiz_user_slots AS s
  WHERE s.user_id = v_user_id
    AND s.quiz_payload->>'id' = p_quiz_id
    AND s.bank_id IS NOT NULL
    AND s.answered_at IS NULL
  FOR UPDATE;

  IF NOT FOUND THEN
    SELECT * INTO v_completion
    FROM public.daily_quiz_completions AS c
    WHERE c.user_id = v_user_id AND c.quiz_id = p_quiz_id
    LIMIT 1;

    IF NOT FOUND THEN RAISE EXCEPTION 'Daily quiz is unavailable'; END IF;

    UPDATE public.daily_quiz_completions AS c
    SET rating = COALESCE(p_rating, v_completion.rating),
        feedback = CASE WHEN COALESCE(p_feedback, '') = '' THEN v_completion.feedback ELSE p_feedback END,
        taker_name = v_taker_name,
        updated_at = now()
    WHERE c.user_id = v_user_id AND c.quiz_id = p_quiz_id
    RETURNING * INTO v_completion;

    v_bank_id := 'daily-bank-' || substring(p_quiz_id FROM '([0-9]{2})$');
    SELECT COALESCE(jsonb_agg(jsonb_build_object(
      'question_id', p_quiz_id || '-q' || k.question_number,
      'correct_index', k.correct_index,
      'explanation_ar', k.explanation_ar,
      'explanation_en', k.explanation_en
    ) ORDER BY k.question_number), '[]'::JSONB)
    INTO v_correct_answers
    FROM public.daily_quiz_answer_keys AS k
    WHERE k.bank_id = v_bank_id;

    SELECT COALESCE(points, 0) INTO v_total_points
    FROM public.user_reward_balances WHERE user_id = v_user_id;

    RETURN jsonb_build_object(
      'id', v_completion.id, 'quiz_id', v_completion.quiz_id, 'taker_id', v_completion.user_id,
      'taker_name', v_completion.taker_name, 'score', v_completion.score,
      'total_questions', v_completion.total_questions, 'rating', v_completion.rating,
      'feedback', v_completion.feedback, 'created_at', v_completion.created_at,
      'xp_awarded', 0, 'points_awarded', 0, 'total_points', COALESCE(v_total_points, 0),
      'daily_completed', TRUE, 'correct_answers', v_correct_answers
    );
  END IF;

  v_bank_id := v_slot.bank_id;
  SELECT * INTO v_bank FROM public.daily_quiz_bank WHERE id = v_bank_id AND is_active = TRUE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Daily quiz bank is unavailable'; END IF;

  v_total := jsonb_array_length(v_bank.questions);
  IF jsonb_array_length(p_answers) <> v_total THEN RAISE EXCEPTION 'Answer count does not match quiz'; END IF;

  IF EXISTS (
    SELECT 1
    FROM jsonb_array_elements(p_answers) WITH ORDINALITY AS a(value, ordinality)
    JOIN jsonb_array_elements(v_bank.questions) WITH ORDINALITY AS q(question, ordinality)
      ON q.ordinality = a.ordinality
    WHERE a.value <> 'null'::JSONB
      AND CASE
        WHEN jsonb_typeof(a.value) = 'number' THEN
          (a.value #>> '{}')::NUMERIC <> trunc((a.value #>> '{}')::NUMERIC)
          OR (a.value #>> '{}')::INTEGER < 0
          OR (a.value #>> '{}')::INTEGER >= jsonb_array_length(q.question->'options')
        ELSE TRUE
      END
  ) THEN
    RAISE EXCEPTION 'One or more answers are invalid';
  END IF;

  IF (SELECT count(*) FROM public.daily_quiz_answer_keys WHERE bank_id = v_bank_id) <> v_total THEN
    RAISE EXCEPTION 'Daily quiz answer key is incomplete';
  END IF;

  SELECT count(*) FILTER (
    WHERE a.value <> 'null'::JSONB
      AND (a.value #>> '{}')::INTEGER = k.correct_index
  )
  INTO v_score
  FROM jsonb_array_elements(p_answers) WITH ORDINALITY AS a(value, ordinality)
  JOIN public.daily_quiz_answer_keys AS k
    ON k.bank_id = v_bank_id AND k.question_number = a.ordinality;

  SELECT jsonb_agg(jsonb_build_object(
    'question_id', p_quiz_id || '-q' || k.question_number,
    'correct_index', k.correct_index,
    'explanation_ar', k.explanation_ar,
    'explanation_en', k.explanation_en
  ) ORDER BY k.question_number)
  INTO v_correct_answers
  FROM public.daily_quiz_answer_keys AS k
  WHERE k.bank_id = v_bank_id;

  SELECT * INTO v_completion
  FROM public.daily_quiz_completions AS c
  WHERE c.user_id = v_user_id AND c.quiz_id = p_quiz_id
  LIMIT 1
  FOR UPDATE;

  IF FOUND THEN
    UPDATE public.daily_quiz_completions AS c
    SET rating = COALESCE(p_rating, v_completion.rating),
        feedback = CASE WHEN COALESCE(p_feedback, '') = '' THEN v_completion.feedback ELSE p_feedback END,
        taker_name = v_taker_name,
        updated_at = now()
    WHERE c.user_id = v_user_id AND c.quiz_id = p_quiz_id
    RETURNING * INTO v_completion;
  ELSE
    v_completion_id := 'daily_comp_' || extract(epoch FROM now())::BIGINT || '_' || substr(md5(random()::TEXT), 1, 8);
    v_quiz_xp := 10 + (v_score * 10);
    v_points := 10 + (v_score * 2);
    IF (v_score::NUMERIC / v_total::NUMERIC) >= 0.80 THEN v_points := v_points + 15; END IF;
    IF v_score >= v_total THEN v_points := v_points + 30; END IF;

    INSERT INTO public.daily_quiz_completions (
      id, user_id, quiz_id, quiz_title, taker_name, score, total_questions, rating, feedback
    ) VALUES (
      v_completion_id, v_user_id, p_quiz_id, v_bank.title_ar, v_taker_name,
      v_score, v_total, p_rating, COALESCE(p_feedback, '')
    )
    ON CONFLICT (user_id, quiz_id) DO NOTHING
    RETURNING * INTO v_completion;

    v_inserted := FOUND;
    IF NOT v_inserted THEN
      SELECT * INTO v_completion FROM public.daily_quiz_completions
      WHERE user_id = v_user_id AND quiz_id = p_quiz_id FOR UPDATE;
      v_quiz_xp := 0;
      v_points := 0;
    ELSE
      INSERT INTO public.reward_points_ledger (
        user_id, points, event_type, event_key, reference_id, metadata
      ) VALUES (
        v_user_id, v_points, 'quiz_completion', 'quiz_completion:' || v_completion.id,
        v_completion.id,
        jsonb_build_object('quiz_id', p_quiz_id, 'score', v_score, 'total_questions', v_total, 'source', 'daily_quiz')
      )
      ON CONFLICT (user_id, event_key) DO NOTHING;

      GET DIAGNOSTICS v_rows = ROW_COUNT;
      IF v_rows > 0 THEN
        v_points_awarded := v_points;
        INSERT INTO public.user_reward_balances (user_id, points, level)
        VALUES (v_user_id, v_points, public.reward_level_for_points(v_points))
        ON CONFLICT (user_id) DO UPDATE
        SET points = public.user_reward_balances.points + v_points,
            level = public.reward_level_for_points(public.user_reward_balances.points + v_points),
            updated_at = now()
        RETURNING points INTO v_total_points;

        PERFORM set_config('app.allow_progression_update', 'on', true);
        UPDATE public.users
        SET xp = COALESCE(xp, 0) + v_quiz_xp + (v_points * 10),
            updated_at = now()
        WHERE uid::TEXT = v_user_id;
        PERFORM set_config('app.allow_progression_update', 'off', true);
      END IF;
    END IF;
  END IF;

  IF NOT v_inserted THEN
    SELECT COALESCE(points, 0) INTO v_total_points
    FROM public.user_reward_balances WHERE user_id = v_user_id;
  END IF;

  UPDATE public.daily_quiz_user_slots
  SET quiz_payload = NULL,
      quiz_id = NULL,
      bank_id = NULL,
      answered_at = now(),
      next_available_at = now() + refresh_interval_seconds * interval '1 second',
      refreshing = FALSE
  WHERE user_id = v_user_id AND tier = v_slot.tier;

  RETURN jsonb_build_object(
    'id', v_completion.id, 'quiz_id', v_completion.quiz_id, 'taker_id', v_completion.user_id,
    'taker_name', v_completion.taker_name, 'score', v_completion.score,
    'total_questions', v_completion.total_questions, 'rating', v_completion.rating,
    'feedback', v_completion.feedback, 'created_at', v_completion.created_at,
    'xp_awarded', v_quiz_xp, 'points_awarded', v_points_awarded,
    'total_points', COALESCE(v_total_points, 0), 'daily_completed', TRUE,
    'correct_answers', v_correct_answers
  );
END;
$function$;

CREATE OR REPLACE FUNCTION public.claim_daily_challenge_for(p_actor_uid TEXT, p_challenge_id TEXT)
RETURNS JSONB
LANGUAGE plpgsql AS $$
DECLARE
  v_user_id TEXT := p_actor_uid;
  v_today DATE := (now() AT TIME ZONE 'UTC')::date;
  v_template RECORD;
  v_count INTEGER := 0;
  v_event_key TEXT;
  v_inserted INTEGER := 0;
  v_multiplier NUMERIC := 1.00;
  v_points INTEGER;
  v_coins INTEGER;
  v_total_points INTEGER;
BEGIN
  IF v_user_id IS NULL OR v_user_id = '' THEN RAISE EXCEPTION 'Authentication required'; END IF;
  SELECT * INTO v_template FROM public.reward_challenge_templates WHERE id = p_challenge_id AND is_active = true;
  IF NOT FOUND THEN RAISE EXCEPTION 'Challenge not found'; END IF;
  IF v_template.event_type = 'complete_quiz' THEN SELECT COUNT(*) INTO v_count FROM public.completions WHERE taker_id = v_user_id AND created_at::date = v_today;
  ELSIF v_template.event_type = 'score_80' THEN SELECT COUNT(*) INTO v_count FROM public.completions WHERE taker_id = v_user_id AND created_at::date = v_today AND total_questions > 0 AND score::numeric / total_questions::numeric >= 0.80;
  ELSIF v_template.event_type = 'perfect_score' THEN SELECT COUNT(*) INTO v_count FROM public.completions WHERE taker_id = v_user_id AND created_at::date = v_today AND total_questions > 0 AND score >= total_questions;
  ELSIF v_template.event_type = 'create_quiz' THEN SELECT COUNT(*) INTO v_count FROM public.quizzes WHERE creator_id = v_user_id AND created_at::date = v_today;
  END IF;
  IF v_count < v_template.target THEN RAISE EXCEPTION 'Challenge is not complete yet'; END IF;
  v_event_key := 'daily_challenge:' || v_today || ':' || p_challenge_id;
  SELECT points_multiplier INTO v_multiplier FROM public.vip_tiers t JOIN public.user_reward_balances b ON b.vip_tier = t.id WHERE b.user_id = v_user_id;
  v_points := ROUND(v_template.points_reward * COALESCE(v_multiplier, 1.00));
  v_coins := v_template.coins_reward;
  INSERT INTO public.reward_points_ledger(user_id, points, event_type, event_key, reference_id, metadata)
  VALUES (v_user_id, v_points, 'daily_challenge', v_event_key, p_challenge_id, jsonb_build_object('date', v_today, 'coins', v_coins)) ON CONFLICT (user_id, event_key) DO NOTHING;
  GET DIAGNOSTICS v_inserted = ROW_COUNT;
  IF v_inserted = 0 THEN RETURN jsonb_build_object('claimed', false, 'challenge_id', p_challenge_id, 'message', 'Already claimed'); END IF;
  INSERT INTO public.user_reward_balances(user_id, points, level, vip_tier) VALUES (v_user_id, v_points, public.reward_level_for_points(v_points), public.vip_tier_for_points(v_points)) ON CONFLICT (user_id) DO UPDATE SET points = public.user_reward_balances.points + v_points, coins = public.user_reward_balances.coins + v_coins, level = public.reward_level_for_points(public.user_reward_balances.points + v_points), vip_tier = public.vip_tier_for_points(public.user_reward_balances.points + v_points), vip_updated_at = now(), updated_at = now();
  SELECT points INTO v_total_points FROM public.user_reward_balances WHERE user_id = v_user_id;
  RETURN jsonb_build_object('claimed', true, 'challenge_id', p_challenge_id, 'points', v_points, 'coins', v_coins, 'total_points', v_total_points);
END;
$$;

CREATE OR REPLACE FUNCTION public.refresh_current_weekly_tasks_for(p_actor_uid TEXT)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_user_id TEXT := p_actor_uid;
  v_week_start DATE := date_trunc('week', timezone('UTC', now()))::date;
  v_completed_quizzes INTEGER := 0;
  v_high_scores INTEGER := 0;
  v_created_quizzes INTEGER := 0;
BEGIN
  IF v_user_id IS NULL THEN
    RAISE EXCEPTION 'Authentication is required';
  END IF;

  INSERT INTO public.user_weekly_task_progress (user_id, week_start, task_id)
  SELECT v_user_id, v_week_start, template.id
  FROM public.weekly_task_templates AS template
  WHERE template.is_active = true
  ON CONFLICT (user_id, week_start, task_id) DO NOTHING;

  SELECT COUNT(*)::integer INTO v_completed_quizzes
  FROM public.completions
  WHERE taker_id::text = v_user_id AND created_at >= v_week_start;

  SELECT COUNT(*)::integer INTO v_high_scores
  FROM public.completions
  WHERE taker_id::text = v_user_id
    AND created_at >= v_week_start
    AND total_questions > 0
    AND score::numeric / total_questions::numeric >= 0.80;

  SELECT COUNT(*)::integer INTO v_created_quizzes
  FROM public.quizzes
  WHERE creator_id::text = v_user_id AND created_at >= v_week_start;

  UPDATE public.user_weekly_task_progress AS progress
  SET
    progress = LEAST(template.target, CASE template.event_type
      WHEN 'quiz_completion' THEN v_completed_quizzes
      WHEN 'high_score' THEN v_high_scores
      WHEN 'quiz_creation' THEN v_created_quizzes
      ELSE 0
    END),
    completed_at = CASE
      WHEN LEAST(template.target, CASE template.event_type
        WHEN 'quiz_completion' THEN v_completed_quizzes
        WHEN 'high_score' THEN v_high_scores
        WHEN 'quiz_creation' THEN v_created_quizzes
        ELSE 0
      END) >= template.target AND progress.completed_at IS NULL THEN now()
      ELSE progress.completed_at
    END,
    updated_at = now()
  FROM public.weekly_task_templates AS template
  WHERE progress.user_id = v_user_id
    AND progress.week_start = v_week_start
    AND progress.task_id = template.id;
END;
$$;

CREATE OR REPLACE FUNCTION public.get_current_weekly_tasks_for(p_actor_uid TEXT)
RETURNS TABLE (
  id TEXT,
  name TEXT,
  name_ar TEXT,
  description TEXT,
  description_ar TEXT,
  event_type TEXT,
  target INTEGER,
  points_reward INTEGER,
  coins_reward INTEGER,
  icon TEXT,
  sort_order INTEGER,
  progress INTEGER,
  completed_at TIMESTAMPTZ,
  claimed_at TIMESTAMPTZ
)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_user_id TEXT := p_actor_uid;
  v_week_start DATE := date_trunc('week', timezone('UTC', now()))::date;
BEGIN
  IF v_user_id IS NULL THEN
    RAISE EXCEPTION 'Authentication is required';
  END IF;

  PERFORM public.refresh_current_weekly_tasks_for(p_actor_uid);

  RETURN QUERY
  SELECT template.id, template.name, template.name_ar, template.description, template.description_ar,
    template.event_type, template.target, template.points_reward, template.coins_reward,
    template.icon, template.sort_order, progress.progress, progress.completed_at, progress.claimed_at
  FROM public.weekly_task_templates AS template
  JOIN public.user_weekly_task_progress AS progress
    ON progress.task_id = template.id
    AND progress.user_id = v_user_id
    AND progress.week_start = v_week_start
  WHERE template.is_active = true
  ORDER BY template.sort_order, template.id;
END;
$$;

CREATE OR REPLACE FUNCTION public.claim_weekly_task_for(p_actor_uid TEXT, p_task_id TEXT)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_user_id TEXT := p_actor_uid;
  v_week_start DATE := date_trunc('week', timezone('UTC', now()))::date;
  v_task RECORD;
  v_rows INTEGER := 0;
  v_event_key TEXT;
  v_total_points INTEGER;
BEGIN
  IF v_user_id IS NULL THEN
    RAISE EXCEPTION 'Authentication is required';
  END IF;
  IF p_task_id IS NULL OR char_length(trim(p_task_id)) = 0 OR char_length(p_task_id) > 100 THEN
    RAISE EXCEPTION 'Invalid task';
  END IF;

  PERFORM public.refresh_current_weekly_tasks_for(p_actor_uid);

  SELECT template.*, progress.progress, progress.claimed_at
  INTO v_task
  FROM public.user_weekly_task_progress AS progress
  JOIN public.weekly_task_templates AS template ON template.id = progress.task_id
  WHERE progress.user_id = v_user_id
    AND progress.week_start = v_week_start
    AND progress.task_id = p_task_id
    AND template.is_active = true
  FOR UPDATE OF progress;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Task not found';
  END IF;
  IF v_task.claimed_at IS NOT NULL THEN
    RETURN jsonb_build_object('claimed', false, 'reason', 'already_claimed');
  END IF;
  IF v_task.progress < v_task.target THEN
    RETURN jsonb_build_object('claimed', false, 'reason', 'not_complete', 'progress', v_task.progress, 'target', v_task.target);
  END IF;

  v_event_key := format('weekly_task:%s:%s', v_week_start, v_task.id);
  INSERT INTO public.reward_points_ledger (user_id, points, coins, event_type, event_key, reference_id, metadata)
  VALUES (v_user_id, v_task.points_reward, v_task.coins_reward, 'weekly_task', v_event_key, v_task.id,
    jsonb_build_object('task_id', v_task.id, 'task_name', v_task.name, 'task_name_ar', v_task.name_ar, 'week_start', v_week_start))
  ON CONFLICT (user_id, event_key) DO NOTHING;
  GET DIAGNOSTICS v_rows = ROW_COUNT;

  IF v_rows = 0 THEN
    UPDATE public.user_weekly_task_progress
      SET claimed_at = coalesce(claimed_at, now()), updated_at = now()
      WHERE user_id = v_user_id AND week_start = v_week_start AND task_id = v_task.id;
    RETURN jsonb_build_object('claimed', false, 'reason', 'already_claimed');
  END IF;

  INSERT INTO public.user_reward_balances (user_id, points, coins, level)
  VALUES (v_user_id, v_task.points_reward, v_task.coins_reward, public.reward_level_for_points(v_task.points_reward))
  ON CONFLICT (user_id) DO UPDATE SET
    points = public.user_reward_balances.points + EXCLUDED.points,
    coins = public.user_reward_balances.coins + EXCLUDED.coins,
    level = public.reward_level_for_points(public.user_reward_balances.points + EXCLUDED.points),
    updated_at = now();

  UPDATE public.user_weekly_task_progress
    SET claimed_at = now(), updated_at = now()
    WHERE user_id = v_user_id AND week_start = v_week_start AND task_id = v_task.id;

  INSERT INTO public.notifications (id, user_id, type, title, body, sender_name, is_read, created_at)
  VALUES (
    'notif-weekly-' || gen_random_uuid()::text,
    v_user_id,
    'weekly_task',
    'مكافأة مهمة أسبوعية',
    format('حصلت على %s نقطة و%s عملة مقابل إكمال «%s».', v_task.points_reward, v_task.coins_reward, v_task.name_ar),
    'QuizSpace',
    false,
    now()
  );

  SELECT points INTO v_total_points
  FROM public.user_reward_balances
  WHERE user_id = v_user_id;

  RETURN jsonb_build_object(
    'claimed', true,
    'points', v_task.points_reward,
    'coins', v_task.coins_reward,
    'total_points', coalesce(v_total_points, 0),
    'task_id', v_task.id
  );
END;
$$;

CREATE OR REPLACE FUNCTION public.get_weekly_vip_leaderboard_for(p_actor_uid TEXT)
RETURNS TABLE (
  leaderboard_rank BIGINT,
  user_id TEXT,
  display_name TEXT,
  photo_url TEXT,
  vip_tier TEXT,
  weekly_points INTEGER,
  is_me BOOLEAN
)
LANGUAGE plpgsql AS $$
DECLARE
  v_week_start DATE := date_trunc('week', (now() AT TIME ZONE 'UTC')::date)::date;
BEGIN
  RETURN QUERY
  WITH weekly_scores AS (
    SELECT
      l.user_id,
      SUM(l.points)::INTEGER AS weekly_points
    FROM public.reward_points_ledger l
    INNER JOIN public.user_reward_balances b ON b.user_id = l.user_id
    WHERE l.created_at >= v_week_start::timestamp
      AND l.created_at < (v_week_start + 7)::timestamp
      AND b.vip_tier <> 'none'
      AND l.points > 0
    GROUP BY l.user_id
  ), ranked AS (
    SELECT
      ROW_NUMBER() OVER (ORDER BY ws.weekly_points DESC, ws.user_id ASC) AS leaderboard_rank,
      ws.user_id,
      ws.weekly_points
    FROM weekly_scores ws
  )
  SELECT
      r.leaderboard_rank,
    r.user_id,
    COALESCE(NULLIF(TRIM(u.name), ''), 'Quiz Space Player') AS display_name,
    u.photo_url,
    b.vip_tier,
    r.weekly_points,
    (r.user_id = p_actor_uid) AS is_me
  FROM ranked r
  INNER JOIN public.users u ON u.uid = r.user_id
  INNER JOIN public.user_reward_balances b ON b.user_id = r.user_id
  WHERE r.leaderboard_rank <= 50 OR r.user_id = p_actor_uid
  ORDER BY r.leaderboard_rank
  LIMIT 51;
END;
$$;

CREATE OR REPLACE FUNCTION public.claim_daily_reward_box_for(p_actor_uid TEXT)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  v_user_id TEXT := p_actor_uid;
  v_today DATE := (now() at time zone 'Africa/Cairo')::date;
  v_next TIMESTAMPTZ;
  v_last DATE;
  v_last_at TIMESTAMPTZ;
  v_streak INTEGER := 0;
  v_day INTEGER;
  v_plan TEXT;
  v_is_diamond BOOLEAN := false;
  v_has_paid BOOLEAN := false;
  v_inserted INTEGER := 0;
  v_bonus INTEGER := 0;
  v_rarity TEXT;
  v_target NUMERIC;
  v_prize JSONB;
  v_type TEXT;
  v_amount INTEGER := 0;
  v_points INTEGER := 0;
  v_coins INTEGER := 0;
  v_item_id TEXT;
  v_item_name TEXT;
  v_days INTEGER;
  v_expires TIMESTAMPTZ;
  v_label TEXT;
  v_balance RECORD;
BEGIN
  IF v_user_id IS NULL OR v_user_id = '' THEN
    RAISE EXCEPTION 'Authentication required' USING ERRCODE = '42501';
  END IF;

  -- The box reopens at the member's own midnight in Cairo, not 24 hours after the
  -- last open and not the UTC date. Every date below is a Cairo calendar date.
  v_next := (((now() at time zone 'Africa/Cairo')::date + 1)::timestamp at time zone 'Africa/Cairo');

  INSERT INTO public.user_reward_balances (user_id, points, level, vip_tier)
  VALUES (v_user_id, 0, 1, 'none')
  ON CONFLICT (user_id) DO NOTHING;

  SELECT last_daily_claim, last_daily_claim_at, daily_streak, vip_tier
  INTO v_last, v_last_at, v_streak
  FROM public.user_reward_balances
  WHERE user_id = v_user_id
  FOR UPDATE;

  -- One box per Cairo calendar day. The row above is locked, so two taps that
  -- arrive together cannot both pass this check. A claim made earlier today in
  -- Cairo keeps the box shut until the next Cairo midnight, however the UTC date
  -- reads, and a claim made yesterday reopens it at midnight even if that was
  -- only a few hours ago.
  IF v_last_at IS NOT NULL THEN
    v_last := (v_last_at at time zone 'Africa/Cairo')::date;
  END IF;

  IF v_last_at IS NOT NULL AND v_last >= v_today THEN
    RETURN jsonb_build_object(
      'claimed', false,
      'claim_date', v_today,
      'streak', v_streak,
      'next_available_at', v_next
    );
  END IF;

  IF v_last = v_today - 1 THEN
    v_streak := greatest(1, v_streak + 1);
  ELSE
    v_streak := 1;
  END IF;
  v_day := ((v_streak - 1) % 7) + 1;

  SELECT plan_id INTO v_plan FROM public.users WHERE uid = v_user_id;
  -- Active paid access at draw time. The week of Diamond is only for a member who
  -- has none: a paying member's own expiry is never rewritten or extended by a box.
  v_has_paid := EXISTS (
    SELECT 1 FROM public.users u
    WHERE u.uid = v_user_id
      AND public.effective_membership_active(u.is_premium, u.is_lifetime, u.is_founder, u.renewal_date)
  );
  v_is_diamond := lower(coalesce(v_plan, '')) = 'diamond'
    AND EXISTS (
      SELECT 1 FROM public.users u
      WHERE u.uid = v_user_id
        AND public.effective_membership_active(u.is_premium, u.is_lifetime, u.is_founder, u.renewal_date)
    );

  -- Rarity, rolled from the same weights the box prints. The seventh consecutive
  -- day removes ordinary from the roll, which is the streak boost: it cannot come
  -- back ordinary, and gold keeps its share of what is left.
  SELECT random() * sum((w ->> 'weight')::numeric)
  INTO v_target
  FROM jsonb_array_elements(public.daily_reward_box_rarity_weights()) AS w
  WHERE v_day <> 7 OR (w ->> 'rarity') <> 'ordinary';

  SELECT w ->> 'rarity' INTO v_rarity
  FROM (
    SELECT w, sum((w ->> 'weight')::numeric) OVER (ORDER BY ord) AS running
    FROM jsonb_array_elements(public.daily_reward_box_rarity_weights()) WITH ORDINALITY AS t(w, ord)
    WHERE v_day <> 7 OR (w ->> 'rarity') <> 'ordinary'
  ) AS weighted_rarity
  WHERE weighted_rarity.running >= v_target
  ORDER BY weighted_rarity.running
  LIMIT 1;

  -- Prize inside the rarity, weighted. The target is drawn once, outside the
  -- candidate rows, so every row is measured against the same number.
  SELECT random() * sum((p ->> 'weight')::numeric)
  INTO v_target
  FROM jsonb_array_elements(public.daily_reward_box_prizes()) AS t(p)
  WHERE p ->> 'rarity' = v_rarity
    AND NOT (v_has_paid AND (p ->> 'id') = 'membership_7d');

  SELECT p INTO v_prize
  FROM (
    SELECT p, sum((p ->> 'weight')::numeric) OVER (ORDER BY ord) AS running
    FROM jsonb_array_elements(public.daily_reward_box_prizes()) WITH ORDINALITY AS t(p, ord)
    WHERE p ->> 'rarity' = v_rarity
      AND NOT (v_has_paid AND (p ->> 'id') = 'membership_7d')
  ) AS weighted
  WHERE weighted.running >= v_target
  ORDER BY weighted.running
  LIMIT 1;

  v_type := v_prize ->> 'type';

  IF v_type = 'coins' THEN
    v_coins := (v_prize ->> 'amount')::integer;
    v_amount := v_coins;
    SELECT daily_coin_bonus INTO v_bonus
    FROM public.vip_tiers
    WHERE id = (SELECT vip_tier FROM public.user_reward_balances WHERE user_id = v_user_id);
    v_coins := v_coins + coalesce(v_bonus, 0);
    v_label := 'كيس عملات: ' || v_coins::text;
  ELSIF v_type = 'points' THEN
    v_points := (v_prize ->> 'amount')::integer;
    v_amount := v_points;
    v_label := 'نقاط: ' || v_points::text;
  ELSIF v_type = 'membership' AND v_has_paid THEN
    -- Belt and braces: the roll above already excludes it for a paying member.
    v_type := 'points';
    v_points := 1500;
    v_amount := v_points;
    v_label := 'نقاط: ' || v_points::text;
  ELSIF v_type = 'membership' THEN
    v_days := coalesce((v_prize ->> 'days')::integer, 7);
    v_expires := now() + make_interval(days => v_days);
    INSERT INTO public.reward_membership_grants (
      user_id, claim_date, expires_at,
      previous_plan_id, previous_plan_name, previous_is_premium,
      previous_renewal_date, previous_premium_until
    )
    SELECT v_user_id, v_today, v_expires,
      u.plan_id, u.plan_name, coalesce(u.is_premium, false),
      u.renewal_date, u.premium_until
    FROM public.users u WHERE u.uid = v_user_id
    ON CONFLICT (user_id, claim_date) DO NOTHING;

    PERFORM set_config('app.allow_subscription_update', 'on', true);
    UPDATE public.users
    SET
      is_premium = true,
      plan_id = 'diamond',
      plan_name = 'Diamond',
      renewal_date = greatest(coalesce(renewal_date, now()), now()) + make_interval(days => v_days),
      premium_until = greatest(coalesce(premium_until, now()), now()) + make_interval(days => v_days),
      updated_at = now()
    WHERE uid = v_user_id;

    v_label := 'أسبوع باقة Diamond';
  ELSIF v_type = 'frame' THEN
    IF v_rarity = 'ordinary' THEN
      v_days := CASE
        WHEN random() < 0.40 THEN 1
        WHEN random() < 0.667 THEN 2
        WHEN random() < 0.889 THEN 3
        ELSE 7
      END;
      SELECT id, name_ar INTO v_item_id, v_item_name
      FROM public.reward_store_items
      WHERE item_type = 'frame' AND is_active = true
        AND price_points <= 1200
        AND min_plan = 'free'
      ORDER BY
        (id IN (SELECT item_id FROM public.reward_inventory WHERE user_id = v_user_id)) ASC,
        random()
      LIMIT 1;
    ELSE
      -- Permanent for frames the store prices at 1200 or less; a 30-day rental
      -- may draw a higher-priced frame. Diamond-only frames join the pool only
      -- when the winner is a Diamond member at draw time.
      IF random() < 0.5 THEN
        SELECT id, name_ar INTO v_item_id, v_item_name
        FROM public.reward_store_items
        WHERE item_type = 'frame' AND is_active = true
          AND (
            (price_points <= 1200 AND (min_plan = 'free' OR (min_plan = 'diamond' AND v_is_diamond)))
          )
        ORDER BY
          (id IN (SELECT item_id FROM public.reward_inventory WHERE user_id = v_user_id)) ASC,
          random()
        LIMIT 1;
      ELSE
        v_days := 30;
        SELECT id, name_ar INTO v_item_id, v_item_name
        FROM public.reward_store_items
        WHERE item_type = 'frame' AND is_active = true
          AND (min_plan = 'free' OR (min_plan = 'diamond' AND v_is_diamond))
        ORDER BY
          (id IN (SELECT item_id FROM public.reward_inventory WHERE user_id = v_user_id)) ASC,
          random()
        LIMIT 1;
      END IF;
    END IF;

    IF v_item_id IS NULL THEN
      -- No frame left to give: the box pays its diamond points value instead of
      -- a prize that would do nothing.
      v_type := 'points';
      v_points := CASE WHEN v_rarity = 'diamond' THEN 1500 ELSE 40 END;
      v_label := 'نقاط: ' || v_points::text;
    ELSE
      PERFORM public.grant_frame_reward(v_user_id, v_item_id, v_days, 'daily_gift');
      v_label := coalesce(v_item_name, v_item_id) ||
        CASE WHEN v_days IS NULL THEN ' (دائم)' ELSE ' (' || v_days::text || ' أيام)' END;
    END IF;
  END IF;

  INSERT INTO public.daily_gift_claims (
    user_id, claim_date, day_number, points_reward, coins_reward,
    rarity, item_id, item_duration_days, rolls
  )
  VALUES (v_user_id, v_today, v_day, v_points, v_coins, v_rarity, v_item_id, v_days, 1)
  ON CONFLICT (user_id, claim_date) DO NOTHING;
  GET DIAGNOSTICS v_inserted = row_count;

  IF v_inserted = 0 THEN
    -- The ledger already holds a row for this Cairo date. The gate above cannot
    -- let this member's own claim reach here, so another path wrote it: report the
    -- wait instead of paying twice.
    RETURN jsonb_build_object(
      'claimed', false,
      'claim_date', v_today,
      'streak', v_streak,
      'next_available_at', v_next
    );
  END IF;

  INSERT INTO public.reward_points_ledger (user_id, points, event_type, event_key, reference_id, metadata)
  VALUES (
    v_user_id, v_points, 'daily_reward_box', 'daily_reward_box:' || v_today, v_today::text,
    jsonb_build_object('rarity', v_rarity, 'prize', v_prize ->> 'id', 'coins', v_coins, 'item_id', v_item_id)
  );

  UPDATE public.user_reward_balances
  SET
    points = points + v_points,
    coins = coins + v_coins,
    daily_streak = v_streak,
    last_daily_claim = v_today,
    last_daily_claim_at = now(),
    level = public.reward_level_for_points(points + v_points),
    vip_tier = public.vip_tier_for_points(points + v_points),
    vip_updated_at = now(),
    updated_at = now()
  WHERE user_id = v_user_id
  RETURNING points, coins, level INTO v_balance;

  RETURN jsonb_build_object(
    'claimed', true,
    'claim_date', v_today,
    'day_number', v_day,
    'streak', v_streak,
    'rarity', v_rarity,
    'prize', jsonb_build_object(
      'id', v_prize ->> 'id',
      'type', v_type,
      'amount', v_amount,
      'points', v_points,
      'coins', v_coins,
      'item_id', v_item_id,
      'item_name', v_item_name,
      'duration_days', v_days,
      'label', v_label
    ),
    'balance', jsonb_build_object('points', v_balance.points, 'coins', v_balance.coins, 'level', v_balance.level),
    'next_available_at', v_next
  );
END;
$function$;

CREATE OR REPLACE FUNCTION public.daily_reward_box_status_for(p_actor_uid TEXT)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  v_user_id TEXT := p_actor_uid;
  v_today DATE := (now() at time zone 'Africa/Cairo')::date;
  v_next TIMESTAMPTZ;
  v_last_at TIMESTAMPTZ;
  v_locked BOOLEAN := false;
  v_claim public.daily_gift_claims%ROWTYPE;
  v_streak INTEGER := 0;
  v_plan TEXT;
BEGIN
  IF v_user_id IS NULL OR v_user_id = '' THEN
    RAISE EXCEPTION 'Authentication required' USING ERRCODE = '42501';
  END IF;

  v_next := (((now() at time zone 'Africa/Cairo')::date + 1)::timestamp at time zone 'Africa/Cairo');

  SELECT daily_streak INTO v_streak FROM public.user_reward_balances WHERE user_id = v_user_id;
  SELECT plan_id INTO v_plan FROM public.users WHERE uid = v_user_id;

  -- One box per Cairo calendar day. The gate is the Cairo date of the member's
  -- own last claim against the Cairo date now: a claim at 23:50 keeps the box shut
  -- at 00:10 and opens it again at the next midnight.
  SELECT last_daily_claim_at INTO v_last_at
  FROM public.user_reward_balances
  WHERE user_id = v_user_id;

  v_locked := v_last_at IS NOT NULL
    AND (v_last_at at time zone 'Africa/Cairo')::date >= v_today;

  SELECT * INTO v_claim
  FROM public.daily_gift_claims
  WHERE user_id = v_user_id
  ORDER BY created_at DESC
  LIMIT 1;

  RETURN jsonb_build_object(
    'claimed_today', v_locked,
    'claim_date', v_today,
    'streak', coalesce(v_streak, 0),
    'plan_id', v_plan,
    'next_available_at', CASE
      WHEN v_locked THEN v_next
      ELSE now()
    END,
    'prize', CASE WHEN v_locked AND v_claim.id IS NOT NULL THEN jsonb_build_object(
      'rarity', v_claim.rarity,
      'item_id', v_claim.item_id,
      'duration_days', v_claim.item_duration_days,
      'points', v_claim.points_reward,
      'coins', v_claim.coins_reward
    ) ELSE NULL END
  );
END;
$function$;

CREATE OR REPLACE FUNCTION public.daily_reward_box_odds_for(p_actor_uid TEXT)
RETURNS JSONB
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_user_id TEXT := p_actor_uid;
  v_has_paid BOOLEAN := false;
BEGIN
  -- The odds a member is shown are the odds the draw uses for them, and the week
  -- of Diamond is not in a paying member's draw at all.
  IF v_user_id IS NOT NULL AND v_user_id <> '' THEN
    SELECT EXISTS (
      SELECT 1 FROM public.users u
      WHERE u.uid = v_user_id
        AND public.effective_membership_active(u.is_premium, u.is_lifetime, u.is_founder, u.renewal_date)
    ) INTO v_has_paid;
  END IF;

  RETURN (
  WITH rarities AS (
    SELECT (r ->> 'rarity') AS rarity, (r ->> 'weight')::numeric AS weight
    FROM jsonb_array_elements(public.daily_reward_box_rarity_weights()) AS r
  ),
  rarity_total AS (
    SELECT sum(weight) AS total FROM rarities
  ),
  prizes AS (
    SELECT
      (p ->> 'rarity') AS rarity,
      (p ->> 'id') AS id,
      (p ->> 'type') AS type,
      (p ->> 'weight')::numeric AS weight
    FROM jsonb_array_elements(public.daily_reward_box_prizes()) AS p
    WHERE NOT (v_has_paid AND (p ->> 'id') = 'membership_7d')
  ),
  prize_total AS (
    SELECT rarity, sum(weight) AS total FROM prizes GROUP BY rarity
  )
  SELECT jsonb_build_object(
    'rarities', (
      SELECT jsonb_agg(
        jsonb_build_object(
          'rarity', rarities.rarity,
          'percent', round(rarities.weight * 100.0 / rarity_total.total, 1)
        )
        ORDER BY rarities.weight DESC
      )
      FROM rarities, rarity_total
    ),
    'prizes', (
      SELECT jsonb_agg(
        jsonb_build_object(
          'id', prizes.id,
          'rarity', prizes.rarity,
          'type', prizes.type,
          'percent', round(
            prizes.weight * 100.0 / prize_total.total
            * (SELECT weight FROM rarities WHERE rarities.rarity = prizes.rarity)
            / rarity_total.total,
            2
          )
        )
        ORDER BY prizes.rarity, prizes.weight DESC
      )
      FROM prizes
      JOIN prize_total ON prize_total.rarity = prizes.rarity
      CROSS JOIN rarity_total
    )
  )
  );
END;
$$;

-- Service role only: the Edge function is the one caller, and it passes
-- the uid it resolved from the verified Firebase token, never a value
-- from the request body.
REVOKE ALL ON FUNCTION public.mobile_rate_limit_hit(TEXT, TEXT, INTEGER, INTEGER) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.quizspace_resolve_daily_quiz_tier_for(TEXT) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.get_user_daily_quiz_slot_for(TEXT) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.claim_user_daily_quiz_refresh_for(TEXT) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.finalize_user_daily_quiz_refresh_for(TEXT, JSONB) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.release_user_daily_quiz_refresh_for(TEXT) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.complete_user_daily_quiz_for(TEXT, TEXT) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.submit_user_daily_quiz_attempt_for(TEXT, TEXT, TEXT, JSONB, INTEGER, TEXT) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.claim_daily_challenge_for(TEXT, TEXT) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.refresh_current_weekly_tasks_for(TEXT) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.get_current_weekly_tasks_for(TEXT) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.claim_weekly_task_for(TEXT, TEXT) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.get_weekly_vip_leaderboard_for(TEXT) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.claim_daily_reward_box_for(TEXT) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.daily_reward_box_status_for(TEXT) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.daily_reward_box_odds_for(TEXT) FROM PUBLIC, anon, authenticated;

GRANT EXECUTE ON FUNCTION public.mobile_rate_limit_hit(TEXT, TEXT, INTEGER, INTEGER) TO service_role;
GRANT EXECUTE ON FUNCTION public.quizspace_resolve_daily_quiz_tier_for(TEXT) TO service_role;
GRANT EXECUTE ON FUNCTION public.get_user_daily_quiz_slot_for(TEXT) TO service_role;
GRANT EXECUTE ON FUNCTION public.claim_user_daily_quiz_refresh_for(TEXT) TO service_role;
GRANT EXECUTE ON FUNCTION public.finalize_user_daily_quiz_refresh_for(TEXT, JSONB) TO service_role;
GRANT EXECUTE ON FUNCTION public.release_user_daily_quiz_refresh_for(TEXT) TO service_role;
GRANT EXECUTE ON FUNCTION public.complete_user_daily_quiz_for(TEXT, TEXT) TO service_role;
GRANT EXECUTE ON FUNCTION public.submit_user_daily_quiz_attempt_for(TEXT, TEXT, TEXT, JSONB, INTEGER, TEXT) TO service_role;
GRANT EXECUTE ON FUNCTION public.claim_daily_challenge_for(TEXT, TEXT) TO service_role;
GRANT EXECUTE ON FUNCTION public.refresh_current_weekly_tasks_for(TEXT) TO service_role;
GRANT EXECUTE ON FUNCTION public.get_current_weekly_tasks_for(TEXT) TO service_role;
GRANT EXECUTE ON FUNCTION public.claim_weekly_task_for(TEXT, TEXT) TO service_role;
GRANT EXECUTE ON FUNCTION public.get_weekly_vip_leaderboard_for(TEXT) TO service_role;
GRANT EXECUTE ON FUNCTION public.claim_daily_reward_box_for(TEXT) TO service_role;
GRANT EXECUTE ON FUNCTION public.daily_reward_box_status_for(TEXT) TO service_role;
GRANT EXECUTE ON FUNCTION public.daily_reward_box_odds_for(TEXT) TO service_role;

NOTIFY pgrst, 'reload schema';
