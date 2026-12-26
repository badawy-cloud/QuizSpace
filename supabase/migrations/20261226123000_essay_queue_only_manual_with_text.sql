-- THE ESSAY QUEUE ONLY HOLDS A MANUAL ESSAY THAT WAS ACTUALLY WRITTEN.
--
-- The admin panel reported "يوجد 55 إجابة مقالية معلقة". All 55 were one test attempt repeated by the
-- QA account on one of the owner's own quizzes on 10 Dec 2026, and not one of them contained a word of
-- essay text: there was nothing to read, so there was nothing that could ever clear them.
--
-- The cause was here. submit_quiz_attempt_v2 queued an attempt whenever the quiz held any essay
-- question, whatever essay_grading_mode said. An AI-graded attempt was therefore queued too, and
-- nothing ever cleared it - the taker's own session grades it, while only the creator or an admin can
-- close a queued row. A blank essay was queued with nothing to grade, and stayed.
--
-- The rule now: queue only when the quiz has an essay question, essay_grading_mode = 'manual', and at
-- least one essay answer carries non-blank text. submit_guest_quiz_attempt_v2 takes the same rule, so
-- the guest door cannot refill the same queue. The essay answers arrive keyed by question index as a
-- string, which is the key space both the web and the app send.
--
-- The 55 rows themselves were closed to 'completed' with their scores untouched (no notification, no
-- XP, history intact). That was a data change, not schema; this file is the exact pair of functions
-- that are live as of 26 Dec 2026.
--
-- Last definition of each before this: 20261210114000 (signed-in v2) and 20261111054631 (guest v2).
-- The last migration to touch the guest function at all is 20261113_security_privileges.sql, which
-- only REVOKEs and re-GRANTs it and does not redefine the body.

CREATE OR REPLACE FUNCTION public.submit_quiz_attempt_v2(p_quiz_id text, p_taker_id text, p_taker_name text, p_answers jsonb, p_rating integer DEFAULT NULL::integer, p_feedback text DEFAULT ''::text, p_essay_answers jsonb DEFAULT NULL::jsonb, p_client_attempt_key text DEFAULT NULL::text)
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
  v_essay_mode TEXT := 'manual';
  v_has_essay_text BOOLEAN := FALSE;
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
         EXISTS(SELECT 1 FROM jsonb_array_elements(COALESCE(q.questions,'[]'::JSONB)) x WHERE x->>'type'='essay'),
         COALESCE(NULLIF(q.essay_grading_mode,''),'manual')
    INTO v_quiz_title,v_questions,v_total_questions,v_has_essay,v_essay_mode
    FROM public.quizzes q WHERE q.id=v_quiz_id FOR SHARE;
  IF NOT FOUND OR v_total_questions <= 0 THEN RAISE EXCEPTION 'Quiz not found'; END IF;

  v_score := public.quizspace_score_objective_answers(v_questions,p_answers);
  -- A manual-mode essay quiz is queued only when the taker actually wrote something to read.
  -- AI-graded essays are decided in the taker's own session (and nothing would ever clear a
  -- queued row), so they never queue. An empty essay has nothing for the creator to grade.
  IF v_has_essay AND v_essay_mode = 'manual' THEN
    SELECT EXISTS (
      SELECT 1
        FROM jsonb_array_elements(COALESCE(v_questions,'[]'::JSONB)) WITH ORDINALITY AS qe(question, ordinal)
       WHERE qe.question->>'type' = 'essay'
         AND char_length(btrim(COALESCE(p_essay_answers->>((qe.ordinal-1)::TEXT),''))) > 0
    ) INTO v_has_essay_text;
    IF v_has_essay_text THEN
      v_review_status := 'pending_creator_review';
    END IF;
  END IF;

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
$function$
;

CREATE OR REPLACE FUNCTION public.submit_guest_quiz_attempt_v2(p_quiz_id text, p_guest_id text, p_guest_name text, p_answers jsonb, p_client_attempt_key text, p_rating integer DEFAULT NULL::integer, p_feedback text DEFAULT ''::text, p_essay_answers jsonb DEFAULT NULL::jsonb)
 RETURNS TABLE(id text, quiz_id text, taker_id text, taker_name text, score integer, total_questions integer, rating integer, feedback text, created_at timestamp with time zone, attempt_number integer, is_best boolean, review_status text)
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
  v_questions JSONB;
  v_total_questions INTEGER;
  v_score INTEGER;
  v_attempt_number INTEGER;
  v_previous_best INTEGER;
  v_id TEXT;
  v_name TEXT := trim(COALESCE(p_guest_name,''));
  v_has_essay BOOLEAN := FALSE;
  v_essay_mode TEXT := 'manual';
  v_has_essay_text BOOLEAN := FALSE;
  v_review_status TEXT := 'completed';
  v_inserted BOOLEAN := FALSE;
BEGIN
  IF auth.uid() IS NOT NULL THEN RAISE EXCEPTION 'Guest submission requires an anonymous session'; END IF;
  IF p_quiz_id IS NULL OR char_length(trim(p_quiz_id))=0 OR char_length(p_quiz_id)>200 THEN RAISE EXCEPTION 'Invalid quiz'; END IF;
  IF p_guest_id IS NULL OR p_guest_id !~ '^user-guest-[A-HJ-NP-Z2-9]{6}$' THEN RAISE EXCEPTION 'Invalid guest identity'; END IF;
  IF char_length(v_name) NOT BETWEEN 1 AND 120 THEN RAISE EXCEPTION 'Invalid guest name'; END IF;
  IF p_client_attempt_key IS NULL OR char_length(p_client_attempt_key) NOT BETWEEN 16 AND 120 THEN RAISE EXCEPTION 'Invalid attempt key'; END IF;
  IF p_rating IS NOT NULL AND (p_rating<1 OR p_rating>5) THEN RAISE EXCEPTION 'Invalid rating'; END IF;
  IF char_length(COALESCE(p_feedback,''))>2000 THEN RAISE EXCEPTION 'Feedback is too long'; END IF;

  SELECT q.questions,COALESCE(jsonb_array_length(q.questions),0),
         EXISTS(SELECT 1 FROM jsonb_array_elements(COALESCE(q.questions,'[]'::JSONB)) x WHERE x->>'type'='essay'),
         COALESCE(NULLIF(q.essay_grading_mode,''),'manual')
    INTO v_questions,v_total_questions,v_has_essay,v_essay_mode
    FROM public.quizzes q WHERE q.id=p_quiz_id FOR SHARE;
  IF NOT FOUND OR v_total_questions<=0 THEN RAISE EXCEPTION 'Quiz not found'; END IF;

  v_score := public.quizspace_score_objective_answers(v_questions,p_answers);
  -- Same rule as submit_quiz_attempt_v2: queue only a manual-mode essay that the guest
  -- actually wrote. AI-graded essays are decided in the guest's own session, and a blank
  -- essay has nothing for the creator to read.
  IF v_has_essay AND v_essay_mode = 'manual' THEN
    SELECT EXISTS (
      SELECT 1
        FROM jsonb_array_elements(COALESCE(v_questions,'[]'::JSONB)) WITH ORDINALITY AS qe(question, ordinal)
       WHERE qe.question->>'type' = 'essay'
         AND char_length(btrim(COALESCE(p_essay_answers->>((qe.ordinal-1)::TEXT),''))) > 0
    ) INTO v_has_essay_text;
    IF v_has_essay_text THEN
      v_review_status := 'pending_creator_review';
    END IF;
  END IF;

  PERFORM pg_advisory_xact_lock(hashtextextended(p_guest_id||':'||p_quiz_id,0));
  SELECT g.id INTO v_id FROM public.guest_quiz_attempts g
  WHERE g.guest_id=p_guest_id AND g.quiz_id=p_quiz_id AND g.client_attempt_key=p_client_attempt_key
  LIMIT 1;

  IF v_id IS NULL THEN
    SELECT count(*)::INTEGER,COALESCE(max(g.score),0)
      INTO v_attempt_number,v_previous_best
      FROM public.guest_quiz_attempts g WHERE g.quiz_id=p_quiz_id AND g.guest_id=p_guest_id;
    v_attempt_number := v_attempt_number+1;
    v_id := 'guestcomp_'||extract(epoch FROM clock_timestamp())::BIGINT||'_'||substr(md5(random()::TEXT),1,10);
    INSERT INTO public.guest_quiz_attempts(
      id,quiz_id,guest_id,guest_name,score,total_questions,rating,feedback,
      attempt_number,is_best,client_attempt_key,essay_answers,review_status
    ) VALUES (
      v_id,p_quiz_id,p_guest_id,v_name,v_score,v_total_questions,p_rating,COALESCE(p_feedback,''),
      v_attempt_number,(v_attempt_number=1 OR v_score>v_previous_best),p_client_attempt_key,p_essay_answers,v_review_status
    );
    v_inserted := TRUE;
  ELSE
    UPDATE public.guest_quiz_attempts g
    SET rating=COALESCE(p_rating,g.rating),
        feedback=CASE WHEN char_length(COALESCE(p_feedback,''))>0 THEN p_feedback ELSE g.feedback END,
        guest_name=v_name,
        essay_answers=COALESCE(p_essay_answers,g.essay_answers)
    WHERE g.id=v_id;
  END IF;

  IF v_inserted THEN
    UPDATE public.guest_quiz_attempts current_attempt SET is_best=FALSE
    WHERE current_attempt.quiz_id=p_quiz_id AND current_attempt.guest_id=p_guest_id
      AND current_attempt.id<>v_id
      AND current_attempt.score<(SELECT new_attempt.score FROM public.guest_quiz_attempts new_attempt WHERE new_attempt.id=v_id);
  END IF;

  RETURN QUERY
  SELECT g.id,g.quiz_id,g.guest_id,g.guest_name,g.score,g.total_questions,g.rating,g.feedback,
         g.created_at,g.attempt_number,g.is_best,g.review_status
  FROM public.guest_quiz_attempts g WHERE g.id=v_id;
END;
$function$
;
