-- Two submits of the same attempt used to create two completions a few milliseconds
-- apart (the QA account left two on quiz-1payt5kmq at 00:52:02, and another pair on
-- quiz-ai-intro), which double-awarded points and double-notified.
--
-- The guest RPC already carried a client attempt key; the signed-in RPC did not.
-- This adds the key to completions, enforces it per taker, and makes the RPC return
-- the existing completion instead of writing a second one.

alter table public.completions add column if not exists client_attempt_key text;

create unique index if not exists completions_taker_attempt_key_idx
  on public.completions (taker_id, client_attempt_key)
  where client_attempt_key is not null;

drop function if exists public.submit_quiz_attempt_v2(text, text, text, jsonb, integer, text, jsonb);

CREATE OR REPLACE FUNCTION public.submit_quiz_attempt_v2(
  p_quiz_id text,
  p_taker_id text,
  p_taker_name text,
  p_answers jsonb,
  p_rating integer DEFAULT NULL::integer,
  p_feedback text DEFAULT ''::text,
  p_essay_answers jsonb DEFAULT NULL::jsonb,
  p_client_attempt_key text DEFAULT NULL::text
)
 RETURNS TABLE(id text, quiz_id text, taker_id text, taker_name text, score integer, total_questions integer, rating integer, feedback text, created_at timestamp with time zone, attempt_number integer, is_best boolean, xp_awarded integer, review_status text)
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
  v_quiz_id TEXT := trim(COALESCE(p_quiz_id,''));
  v_questions JSONB;
  v_completion_id TEXT;
  v_total_questions INTEGER;
  v_attempt_number INTEGER;
  v_previous_best INTEGER;
  v_score INTEGER;
  v_xp_awarded INTEGER := 0;
  v_reward_result JSONB;
  v_is_best BOOLEAN;
  v_quiz_title TEXT;
  v_has_essay BOOLEAN := FALSE;
  v_review_status TEXT := 'completed';
  v_attempt_key TEXT := NULLIF(trim(COALESCE(p_client_attempt_key,'')), '');
  v_existing_id TEXT;
  v_conflict BOOLEAN := FALSE;
BEGIN
  IF auth.uid() IS NULL OR auth.uid()::TEXT <> p_taker_id THEN
    RAISE EXCEPTION 'Not authorized' USING ERRCODE = '42501';
  END IF;
  IF v_quiz_id = '' OR char_length(v_quiz_id) > 200 THEN RAISE EXCEPTION 'Invalid quiz'; END IF;
  IF p_taker_name IS NULL OR char_length(trim(p_taker_name)) NOT BETWEEN 1 AND 120 THEN
    RAISE EXCEPTION 'Invalid taker name';
  END IF;
  IF p_rating IS NOT NULL AND (p_rating < 1 OR p_rating > 5) THEN RAISE EXCEPTION 'Invalid rating'; END IF;
  IF char_length(COALESCE(p_feedback,'')) > 2000 THEN RAISE EXCEPTION 'Feedback is too long'; END IF;
  IF v_attempt_key IS NOT NULL AND char_length(v_attempt_key) > 120 THEN RAISE EXCEPTION 'Invalid attempt key'; END IF;

  -- Idempotency: a repeated submit of the same attempt returns the completion that
  -- already exists, so a double tap cannot award the points twice.
  IF v_attempt_key IS NOT NULL THEN
    SELECT c.id INTO v_existing_id
      FROM public.completions c
     WHERE c.taker_id = p_taker_id AND c.client_attempt_key = v_attempt_key
     LIMIT 1;
    IF v_existing_id IS NOT NULL THEN
      RETURN QUERY
      SELECT c.id,c.quiz_id,c.taker_id,c.taker_name,c.score,c.total_questions,c.rating,c.feedback,
             c.created_at,c.attempt_number,c.is_best,0,c.review_status
      FROM public.completions c WHERE c.id=v_existing_id;
      RETURN;
    END IF;
  END IF;

  SELECT q.title,q.questions,COALESCE(jsonb_array_length(q.questions),0),
         EXISTS(SELECT 1 FROM jsonb_array_elements(COALESCE(q.questions,'[]'::JSONB)) x WHERE x->>'type'='essay')
    INTO v_quiz_title,v_questions,v_total_questions,v_has_essay
    FROM public.quizzes q WHERE q.id=v_quiz_id FOR SHARE;
  IF NOT FOUND OR v_total_questions <= 0 THEN RAISE EXCEPTION 'Quiz not found'; END IF;

  v_score := public.quizspace_score_objective_answers(v_questions,p_answers);
  IF v_has_essay THEN v_review_status := 'pending_creator_review'; END IF;

  SELECT count(*)::INTEGER,COALESCE(max(c.score),0)
    INTO v_attempt_number,v_previous_best
    FROM public.completions c
   WHERE c.quiz_id=v_quiz_id AND c.taker_id=p_taker_id;
  v_attempt_number := v_attempt_number + 1;
  v_is_best := v_attempt_number=1 OR v_score>v_previous_best;

  v_completion_id := 'comp_'||extract(epoch FROM clock_timestamp())::BIGINT||'_'||substr(md5(random()::TEXT),1,10);
  PERFORM set_config('quizspace.internal_completion_write','on',TRUE);

  BEGIN
    IF v_is_best THEN
      UPDATE public.completions AS existing_completion SET is_best=FALSE
      WHERE existing_completion.quiz_id=v_quiz_id AND existing_completion.taker_id=p_taker_id;
    END IF;

    INSERT INTO public.completions(
      id,quiz_id,quiz_title,taker_id,taker_name,score,total_questions,
      rating,feedback,attempt_number,is_best,essay_answers,review_status,client_attempt_key
    ) VALUES (
      v_completion_id,v_quiz_id,v_quiz_title,p_taker_id,trim(p_taker_name),v_score,v_total_questions,
      p_rating,COALESCE(p_feedback,''),v_attempt_number,v_is_best,p_essay_answers,v_review_status,v_attempt_key
    );
  EXCEPTION WHEN unique_violation THEN
    -- A concurrent submit with the same key won the race; return its row instead.
    v_conflict := TRUE;
    SELECT c.id INTO v_existing_id
      FROM public.completions c
     WHERE c.taker_id = p_taker_id AND c.client_attempt_key = v_attempt_key
     LIMIT 1;
  END;

  PERFORM set_config('quizspace.internal_completion_write','off',TRUE);

  IF v_conflict THEN
    IF v_existing_id IS NOT NULL THEN
      RETURN QUERY
      SELECT c.id,c.quiz_id,c.taker_id,c.taker_name,c.score,c.total_questions,c.rating,c.feedback,
             c.created_at,c.attempt_number,c.is_best,0,c.review_status
      FROM public.completions c WHERE c.id=v_existing_id;
      RETURN;
    END IF;
    RAISE EXCEPTION 'Attempt conflict';
  END IF;

  -- Award points and XP exactly once through the canonical reward ledger.
  v_reward_result := public.award_quiz_completion_rewards(v_completion_id);
  v_xp_awarded := COALESCE((v_reward_result->>'points_awarded')::INTEGER,0) * 10;

  RETURN QUERY
  SELECT c.id,c.quiz_id,c.taker_id,c.taker_name,c.score,c.total_questions,c.rating,c.feedback,
         c.created_at,c.attempt_number,c.is_best,v_xp_awarded,c.review_status
  FROM public.completions c WHERE c.id=v_completion_id;
EXCEPTION WHEN OTHERS THEN
  PERFORM set_config('quizspace.internal_completion_write','off',TRUE);
  PERFORM set_config('app.allow_progression_update','off',TRUE);
  RAISE;
END;
$function$;

REVOKE ALL ON FUNCTION public.submit_quiz_attempt_v2(TEXT,TEXT,TEXT,JSONB,INTEGER,TEXT,JSONB,TEXT) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.submit_quiz_attempt_v2(TEXT,TEXT,TEXT,JSONB,INTEGER,TEXT,JSONB,TEXT) FROM anon;
GRANT EXECUTE ON FUNCTION public.submit_quiz_attempt_v2(TEXT,TEXT,TEXT,JSONB,INTEGER,TEXT,JSONB,TEXT) TO authenticated;
