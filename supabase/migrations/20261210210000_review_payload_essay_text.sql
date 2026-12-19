-- The written answer belongs to the attempt, not to the browser tab that typed it.
--
-- Both review payloads returned the answer keys and nothing else, so the result
-- report had to render the student's essay from React state. State is gone after
-- a reload, on another device, or in the creator's view, and the report then said
-- "لم يتم تسجيل إجابة مكتوبة" while the text sat in completions.essay_answers.
--
-- Additive: the field is new, and a client that does not read it behaves exactly
-- as before. The text is returned only to the taker (auth.uid()) or to the guest
-- holding the attempt key, which is the same access the payload already had.

CREATE OR REPLACE FUNCTION public.get_quiz_answer_review(p_quiz_id TEXT, p_completion_id TEXT)
RETURNS JSONB
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path TO 'public', 'private', 'pg_temp'
AS $function$
DECLARE
  v_completion public.completions%ROWTYPE;
  v_questions JSONB;
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'Authentication required' USING ERRCODE = '42501';
  END IF;

  SELECT *
    INTO v_completion
    FROM public.completions
   WHERE id = p_completion_id
     AND quiz_id = p_quiz_id
     AND taker_id = auth.uid()::TEXT;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Attempt not found' USING ERRCODE = '42501';
  END IF;

  SELECT COALESCE(jsonb_agg(jsonb_build_object(
    'question_id', question_row.question->>'id',
    'correct_index', answer_key.correct_index,
    'correct_answer', answer_key.correct_answer,
    'explanation', answer_key.explanation,
    'question_type', answer_key.question_type
  ) ORDER BY question_row.ordinality), '[]'::JSONB)
    INTO v_questions
    FROM public.quizzes quiz
    CROSS JOIN LATERAL jsonb_array_elements(quiz.questions) WITH ORDINALITY AS question_row(question, ordinality)
    LEFT JOIN private.quiz_answer_keys AS answer_key
      ON answer_key.quiz_id = quiz.id
     AND answer_key.question_id = question_row.question->>'id'
   WHERE quiz.id = p_quiz_id;

  RETURN jsonb_build_object(
    'completion_id', v_completion.id,
    'answers', COALESCE(v_questions, '[]'::JSONB),
    'essay_answers', COALESCE(v_completion.essay_answers, '{}'::JSONB),
    'review_status', v_completion.review_status
  );
END;
$function$;

REVOKE ALL ON FUNCTION public.get_quiz_answer_review(TEXT, TEXT) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.get_quiz_answer_review(TEXT, TEXT) TO authenticated;

CREATE OR REPLACE FUNCTION public.get_guest_quiz_answer_review(
  p_quiz_id TEXT,
  p_attempt_id TEXT,
  p_client_attempt_key TEXT
)
RETURNS JSONB
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path TO 'public', 'private', 'pg_temp'
AS $function$
DECLARE
  v_attempt public.guest_quiz_attempts%ROWTYPE;
  v_questions JSONB;
BEGIN
  IF auth.uid() IS NOT NULL THEN
    RAISE EXCEPTION 'Guest review requires an anonymous session' USING ERRCODE = '42501';
  END IF;
  IF p_client_attempt_key IS NULL OR char_length(p_client_attempt_key) NOT BETWEEN 16 AND 120 THEN
    RAISE EXCEPTION 'Invalid attempt key';
  END IF;

  SELECT *
    INTO v_attempt
    FROM public.guest_quiz_attempts
   WHERE id = p_attempt_id
     AND quiz_id = p_quiz_id
     AND client_attempt_key = p_client_attempt_key;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Attempt not found' USING ERRCODE = '42501';
  END IF;

  SELECT COALESCE(jsonb_agg(jsonb_build_object(
    'question_id', question_row.question->>'id',
    'correct_index', answer_key.correct_index,
    'correct_answer', answer_key.correct_answer,
    'explanation', answer_key.explanation,
    'question_type', answer_key.question_type
  ) ORDER BY question_row.ordinality), '[]'::JSONB)
    INTO v_questions
    FROM public.quizzes quiz
    CROSS JOIN LATERAL jsonb_array_elements(quiz.questions) WITH ORDINALITY AS question_row(question, ordinality)
    LEFT JOIN private.quiz_answer_keys AS answer_key
      ON answer_key.quiz_id = quiz.id
     AND answer_key.question_id = question_row.question->>'id'
   WHERE quiz.id = p_quiz_id;

  RETURN jsonb_build_object(
    'attempt_id', v_attempt.id,
    'answers', COALESCE(v_questions, '[]'::JSONB),
    'essay_answers', COALESCE(v_attempt.essay_answers, '{}'::JSONB),
    'review_status', v_attempt.review_status
  );
END;
$function$;

REVOKE ALL ON FUNCTION public.get_guest_quiz_answer_review(TEXT, TEXT, TEXT) FROM PUBLIC, authenticated;
GRANT EXECUTE ON FUNCTION public.get_guest_quiz_answer_review(TEXT, TEXT, TEXT) TO anon;
