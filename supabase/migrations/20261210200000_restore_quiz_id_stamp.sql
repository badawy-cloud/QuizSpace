-- Restore the `_quizId` stamp on stored quiz questions.
--
-- 20261210180000_private_quiz_answer_keys_step_a.sql replaced
-- private.capture_quiz_answer_keys() with a merge-safe version that writes the
-- key table but no longer rewrote NEW.questions. The rewrite was load-bearing:
-- it stamped `_quizId` on every question object, which is the only thing that
-- carries the quiz id into the payload the client receives and sends back to
-- public.quizspace_score_objective_answers(jsonb, jsonb). Without it, every
-- attempt on a quiz created after the step A migration fails with
-- 'Question is missing its private answer-key reference'.
--
-- This restores the stamp and the cutover strip from
-- 20261210160000_wider_answer_key_resolution.sql while keeping the step A key
-- merge behaviour: a payload that carries no answer for a question keeps the
-- key that question already has instead of nulling it.

CREATE OR REPLACE FUNCTION private.capture_quiz_answer_keys()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'private', 'pg_temp'
AS $function$
DECLARE
  v_question JSONB;
  v_clean_question JSONB;
  v_clean_questions JSONB := '[]'::JSONB;
  v_question_id TEXT;
  v_question_type TEXT;
  v_options JSONB;
  v_correct_index INTEGER;
  v_correct_answer TEXT;
  v_explanation TEXT;
  v_has_answer BOOLEAN;
  v_ordinality INTEGER := 0;
  v_kept TEXT[] := ARRAY[]::TEXT[];
BEGIN
  -- Nothing changed and the stored payload carries no answer fields: leave the
  -- row exactly as it is.
  IF TG_OP = 'UPDATE'
     AND NEW.questions IS NOT DISTINCT FROM OLD.questions
     AND NOT EXISTS (
       SELECT 1
         FROM jsonb_array_elements(COALESCE(OLD.questions, '[]'::JSONB)) AS item(value)
        WHERE item.value ?| ARRAY[
          'correctIndex', 'correct_index', 'correctAnswer', 'correct_answer',
          'explanation', 'answerExplanation', 'answer_explanation'
        ]
     )
  THEN
    RETURN NEW;
  END IF;

  IF jsonb_typeof(COALESCE(NEW.questions, '[]'::JSONB)) IS DISTINCT FROM 'array' THEN
    RAISE EXCEPTION 'Quiz questions must be a JSON array';
  END IF;

  FOR v_question IN
    SELECT item.value
    FROM jsonb_array_elements(COALESCE(NEW.questions, '[]'::JSONB)) AS item(value)
  LOOP
    v_ordinality := v_ordinality + 1;
    IF jsonb_typeof(v_question) IS DISTINCT FROM 'object' THEN
      RAISE EXCEPTION 'Quiz question % must be an object', v_ordinality;
    END IF;

    v_question_id := NULLIF(BTRIM(v_question->>'id'), '');
    IF v_question_id IS NULL THEN
      v_question_id := 'q-' || gen_random_uuid()::TEXT;
      v_question := jsonb_set(v_question, '{id}', to_jsonb(v_question_id), TRUE);
    END IF;

    v_options := CASE
      WHEN jsonb_typeof(v_question->'options') = 'array' THEN v_question->'options'
      ELSE '[]'::JSONB
    END;
    v_correct_answer := NULLIF(BTRIM(COALESCE(v_question->>'correctAnswer', v_question->>'correct_answer')), '');
    v_explanation := NULLIF(BTRIM(v_question->>'explanation'), '');
    v_correct_index := private.resolve_quiz_option_index(v_question);

    v_has_answer := v_correct_index IS NOT NULL OR v_correct_answer IS NOT NULL;

    IF v_has_answer THEN
      v_question_type := COALESCE(NULLIF(LOWER(BTRIM(v_question->>'type')), ''), 'mcq');
      IF v_correct_index IS NOT NULL AND v_correct_answer IS NULL THEN
        v_correct_answer := v_options->>v_correct_index;
      END IF;
      INSERT INTO private.quiz_answer_keys (
        quiz_id, question_id, correct_index, correct_answer, explanation, question_type, updated_at
      ) VALUES (
        NEW.id, v_question_id, v_correct_index, v_correct_answer, v_explanation, v_question_type, now()
      )
      ON CONFLICT (quiz_id, question_id) DO UPDATE SET
        correct_index = EXCLUDED.correct_index,
        correct_answer = EXCLUDED.correct_answer,
        explanation = EXCLUDED.explanation,
        question_type = EXCLUDED.question_type,
        updated_at = now();
    ELSE
      -- No answer in the payload: keep whatever key this question already has. If it has none,
      -- record the question so it can still be audited as missing a key.
      INSERT INTO private.quiz_answer_keys (
        quiz_id, question_id, correct_index, correct_answer, explanation, question_type, updated_at
      ) VALUES (
        NEW.id, v_question_id, NULL, NULL, v_explanation,
        COALESCE(NULLIF(LOWER(BTRIM(v_question->>'type')), ''), 'mcq'), now()
      )
      ON CONFLICT (quiz_id, question_id) DO UPDATE SET
        explanation = COALESCE(EXCLUDED.explanation, private.quiz_answer_keys.explanation),
        question_type = EXCLUDED.question_type,
        updated_at = now();
    END IF;

    v_kept := v_kept || v_question_id;

    -- The payload the client receives: stamp the quiz id on every question so
    -- the attempt scorer can find the key, and strip the answer fields once the
    -- cutover marker exists.
    v_clean_question := v_question;
    IF to_regclass('private.quiz_answer_key_cutover') IS NOT NULL THEN
      v_clean_question := v_clean_question
        - 'correctIndex'
        - 'correct_index'
        - 'correctAnswer'
        - 'correct_answer'
        - 'explanation'
        - 'answerExplanation'
        - 'answer_explanation';
    END IF;
    v_clean_question := jsonb_set(v_clean_question, '{_quizId}', to_jsonb(NEW.id), TRUE);
    v_clean_questions := v_clean_questions || jsonb_build_array(v_clean_question);
  END LOOP;

  -- A question that is no longer in the quiz loses its key.
  DELETE FROM private.quiz_answer_keys
   WHERE quiz_id = NEW.id
     AND NOT (question_id = ANY (v_kept));

  NEW.questions := v_clean_questions;
  RETURN NEW;
END;
$function$;

REVOKE ALL ON FUNCTION private.capture_quiz_answer_keys() FROM PUBLIC, anon, authenticated;

-- Repair the two quizzes created between the step A migration and this one.
-- Their questions were stored without `_quizId`, which is why attempt saving
-- failed on them. Touching `questions` re-runs the trigger over the same
-- payload, which is exactly how the 20261210160000 backfill repaired rows.
DO $do$
DECLARE
  v_fixed INTEGER;
BEGIN
  WITH target AS (
    SELECT id FROM public.quizzes WHERE NOT ((questions->0) ? '_quizId')
  )
  UPDATE public.quizzes q
     SET questions = q.questions
    FROM target t
   WHERE q.id = t.id;
  GET DIAGNOSTICS v_fixed = ROW_COUNT;
  RAISE NOTICE 'restored _quizId on % quiz rows', v_fixed;
END;
$do$;
