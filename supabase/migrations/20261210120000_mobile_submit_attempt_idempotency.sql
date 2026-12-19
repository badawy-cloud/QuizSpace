-- The Flutter app does not call submit_quiz_attempt_v2. Its submit goes through
-- the edge function action submit_attempt, which grades with
-- submit_mobile_quiz_attempt_v2(...). That RPC had no attempt key and inserted a
-- completion unconditionally, so a submit that committed on the server but timed
-- out on the phone (the app gives up at 18s and shows "الخادم اتأخر في الرد"),
-- retried by the user, wrote a second completion and paid the points twice.
--
-- Same shape as 20261210114000 for the signed-in web RPC: the key lives on
-- completions, is unique per taker, and a repeated submit returns the row that is
-- already stored instead of writing another one.

alter table public.completions add column if not exists client_attempt_key text;

create unique index if not exists completions_taker_attempt_key_idx
  on public.completions (taker_id, client_attempt_key)
  where client_attempt_key is not null;

-- The 6-argument signature has to go: with both in place a 6-argument call is
-- ambiguous. The new signature keeps the same six parameters in the same order
-- with the same defaults, so an app on the current APK keeps resolving.
drop function if exists public.submit_mobile_quiz_attempt_v2(text, text, text, jsonb, integer, text);

CREATE OR REPLACE FUNCTION public.submit_mobile_quiz_attempt_v2(
  p_quiz_id TEXT,
  p_taker_id TEXT,
  p_taker_name TEXT,
  p_answers JSONB,
  p_rating INTEGER DEFAULT NULL,
  p_feedback TEXT DEFAULT '',
  p_client_attempt_key TEXT DEFAULT NULL
)
RETURNS TABLE (
  id TEXT,
  quiz_id TEXT,
  taker_id TEXT,
  taker_name TEXT,
  score INTEGER,
  total_questions INTEGER,
  rating INTEGER,
  feedback TEXT,
  created_at TIMESTAMPTZ,
  attempt_number INTEGER,
  is_best BOOLEAN,
  xp_awarded INTEGER
)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, private, pg_temp
AS $$
DECLARE
  v_completion_id TEXT;
  v_questions JSONB;
  v_total_questions INTEGER;
  v_attempt_number INTEGER;
  v_previous_best INTEGER;
  v_score INTEGER;
  v_xp_awarded INTEGER;
  v_is_best BOOLEAN;
  v_quiz_title TEXT;
  v_attempt_key TEXT := NULLIF(trim(COALESCE(p_client_attempt_key, '')), '');
  v_existing_id TEXT;
  v_conflict BOOLEAN := FALSE;
BEGIN
  IF COALESCE(auth.role(), '') <> 'service_role' THEN
    RAISE EXCEPTION 'Service role required' USING ERRCODE = '42501';
  END IF;
  IF p_taker_id IS NULL OR char_length(trim(p_taker_id)) = 0 THEN RAISE EXCEPTION 'Invalid taker'; END IF;
  IF p_quiz_id IS NULL OR char_length(trim(p_quiz_id)) = 0 OR char_length(p_quiz_id) > 256 THEN RAISE EXCEPTION 'Invalid quiz'; END IF;
  IF p_taker_name IS NULL OR char_length(trim(p_taker_name)) NOT BETWEEN 1 AND 160 THEN RAISE EXCEPTION 'Invalid taker name'; END IF;
  IF p_rating IS NOT NULL AND (p_rating < 1 OR p_rating > 5) THEN RAISE EXCEPTION 'Invalid rating'; END IF;
  IF p_feedback IS NOT NULL AND char_length(p_feedback) > 2000 THEN RAISE EXCEPTION 'Feedback is too long'; END IF;
  IF v_attempt_key IS NOT NULL AND char_length(v_attempt_key) > 120 THEN RAISE EXCEPTION 'Invalid attempt key'; END IF;

  -- Idempotency: a repeated submit of one attempt returns the completion that is
  -- already stored, with no points awarded the second time.
  IF v_attempt_key IS NOT NULL THEN
    SELECT c.id INTO v_existing_id
      FROM public.completions c
     WHERE c.taker_id = p_taker_id AND c.client_attempt_key = v_attempt_key
     LIMIT 1;
    IF v_existing_id IS NOT NULL THEN
      RETURN QUERY
      SELECT c.id, c.quiz_id, c.taker_id, c.taker_name, c.score, c.total_questions,
             c.rating, c.feedback, c.created_at, c.attempt_number, c.is_best, 0
        FROM public.completions c
       WHERE c.id = v_existing_id;
      RETURN;
    END IF;
  END IF;

  SELECT q.title, q.questions, GREATEST(0, COALESCE(jsonb_array_length(q.questions), 0))
    INTO v_quiz_title, v_questions, v_total_questions
    FROM public.quizzes q
   WHERE q.id = trim(p_quiz_id)
     AND (q.distribution_routing = 'public' OR q.creator_id = p_taker_id)
   FOR SHARE;
  IF NOT FOUND OR v_total_questions <= 0 THEN RAISE EXCEPTION 'Quiz not found'; END IF;

  v_score := public.quizspace_score_objective_answers(v_questions, p_answers);

  SELECT COUNT(*)::INTEGER, COALESCE(MAX(c.score), 0)
    INTO v_attempt_number, v_previous_best
    FROM public.completions c
   WHERE c.quiz_id = trim(p_quiz_id) AND c.taker_id = p_taker_id;
  v_attempt_number := v_attempt_number + 1;
  v_is_best := v_attempt_number = 1 OR v_score > v_previous_best;
  v_xp_awarded := CASE
    WHEN v_attempt_number = 1 THEN 10 + (v_score * 10)
    ELSE GREATEST(0, v_score - v_previous_best) * 10
  END;

  v_completion_id := 'comp_' || extract(epoch FROM clock_timestamp())::BIGINT || '_' || substr(md5(random()::TEXT), 1, 10);
  PERFORM set_config('quizspace.internal_completion_write', 'on', true);

  BEGIN
    IF v_is_best THEN
      UPDATE public.completions AS existing_completion
         SET is_best = false
       WHERE existing_completion.quiz_id = trim(p_quiz_id)
         AND existing_completion.taker_id = p_taker_id;
    END IF;
    INSERT INTO public.completions (
      id, quiz_id, quiz_title, taker_id, taker_name, score, total_questions,
      rating, feedback, attempt_number, is_best, client_attempt_key
    ) VALUES (
      v_completion_id, trim(p_quiz_id), v_quiz_title, p_taker_id, trim(p_taker_name),
      v_score, v_total_questions, p_rating, COALESCE(p_feedback, ''), v_attempt_number, v_is_best, v_attempt_key
    );
  EXCEPTION WHEN unique_violation THEN
    -- A concurrent submit with the same key won the race; return its row instead.
    v_conflict := TRUE;
    SELECT c.id INTO v_existing_id
      FROM public.completions c
     WHERE c.taker_id = p_taker_id AND c.client_attempt_key = v_attempt_key
     LIMIT 1;
  END;

  PERFORM set_config('quizspace.internal_completion_write', 'off', true);

  IF v_conflict THEN
    IF v_existing_id IS NOT NULL THEN
      RETURN QUERY
      SELECT c.id, c.quiz_id, c.taker_id, c.taker_name, c.score, c.total_questions,
             c.rating, c.feedback, c.created_at, c.attempt_number, c.is_best, 0
        FROM public.completions c
       WHERE c.id = v_existing_id;
      RETURN;
    END IF;
    RAISE EXCEPTION 'Attempt conflict';
  END IF;

  IF v_xp_awarded > 0 THEN
    UPDATE public.users AS u
       SET xp = COALESCE(u.xp, 0) + v_xp_awarded, updated_at = now()
     WHERE u.uid = p_taker_id;
  END IF;

  RETURN QUERY
  SELECT c.id, c.quiz_id, c.taker_id, c.taker_name, c.score, c.total_questions,
         c.rating, c.feedback, c.created_at, c.attempt_number, c.is_best, v_xp_awarded
    FROM public.completions c
   WHERE c.id = v_completion_id;
EXCEPTION WHEN OTHERS THEN
  PERFORM set_config('quizspace.internal_completion_write', 'off', true);
  RAISE;
END;
$$;

REVOKE ALL ON FUNCTION public.submit_mobile_quiz_attempt_v2(TEXT, TEXT, TEXT, JSONB, INTEGER, TEXT, TEXT) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.submit_mobile_quiz_attempt_v2(TEXT, TEXT, TEXT, JSONB, INTEGER, TEXT, TEXT) TO service_role;
