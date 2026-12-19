-- The model answer an essay is graded against comes from the server's own key table.
--
-- public.quizzes.questions carries no answer key once the cutover trigger has run, so the browser
-- cannot supply a trustworthy model answer: an honest request sends an empty one and the grader
-- falls back to inventing a reference, and a dishonest one sends its own text and is graded against
-- it. This function is the one place the reference answer can come from.
--
-- SECURITY DEFINER so it can read private.quiz_answer_keys, EXECUTE granted to service_role only so
-- no anon or authenticated session can call it. Append-only: no earlier migration is edited.

CREATE OR REPLACE FUNCTION public.essay_model_answer(p_quiz_id TEXT, p_question_text TEXT)
RETURNS TEXT
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, private, pg_temp
AS $$
  WITH quiz_questions AS (
    SELECT item.value AS question
    FROM public.quizzes AS quiz
    CROSS JOIN LATERAL jsonb_array_elements(COALESCE(quiz.questions, '[]'::JSONB)) AS item(value)
    WHERE quiz.id = p_quiz_id
      AND jsonb_typeof(item.value) = 'object'
  )
  SELECT key.correct_answer
  FROM quiz_questions
  JOIN private.quiz_answer_keys AS key
    ON key.quiz_id = p_quiz_id
   AND key.question_id = NULLIF(BTRIM(quiz_questions.question->>'id'), '')
  WHERE key.question_type = 'essay'
    AND NULLIF(BTRIM(key.correct_answer), '') IS NOT NULL
    AND BTRIM(quiz_questions.question->>'text') = BTRIM(COALESCE(p_question_text, ''))
  LIMIT 1;
$$;

REVOKE ALL ON FUNCTION public.essay_model_answer(TEXT, TEXT) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.essay_model_answer(TEXT, TEXT) FROM anon;
REVOKE ALL ON FUNCTION public.essay_model_answer(TEXT, TEXT) FROM authenticated;
GRANT EXECUTE ON FUNCTION public.essay_model_answer(TEXT, TEXT) TO service_role;

COMMENT ON FUNCTION public.essay_model_answer(TEXT, TEXT) IS
  'The stored model answer for one essay question, read from private.quiz_answer_keys. Service role only.';
