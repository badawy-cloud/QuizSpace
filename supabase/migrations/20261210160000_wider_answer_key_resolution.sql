-- Wider answer-key resolution.
--
-- The first capture pass resolved a key only from an explicit correctIndex or an
-- exact match of correctAnswer against an option's text. That left real quizzes
-- with no key at all: generated and extracted questions store the answer as a
-- letter ("B") while their options carry a label prefix ("B) Mars"), and
-- true/false questions store "True" while their options are Arabic ("صح"/"خطأ").
--
-- The chain is fixed and ordered: an in-range correctIndex, then correctAnswer
-- exactly, then a numeric answer read as an index, then both sides compared with
-- their label prefix stripped, then a bare letter (A-H), then true/false in
-- English or Arabic. Nothing is guessed: a question the chain cannot resolve
-- stays NULL, which is what makes it show up as a problem for a human.

CREATE OR REPLACE FUNCTION private.strip_option_prefix(p_text TEXT)
RETURNS TEXT
LANGUAGE sql
IMMUTABLE
AS $$
  -- Only a label-shaped prefix is removed: "(B) ", "B) ", "B. ", "2) ". A bare
  -- digit prefix needs a following space so "1.5 kg" survives intact.
  SELECT BTRIM(regexp_replace(COALESCE(p_text, ''), '^\s*(\([A-Za-z]\)|[A-Za-z][\)\.]|[0-9]{1,2}[\)\.]\s)\s*', ''));
$$;

CREATE OR REPLACE FUNCTION private.resolve_quiz_option_index(p_question JSONB)
RETURNS INTEGER
LANGUAGE plpgsql
IMMUTABLE
AS $$
DECLARE
  v_type TEXT := COALESCE(NULLIF(LOWER(BTRIM(p_question->>'type')), ''), 'mcq');
  v_options JSONB := CASE
    WHEN jsonb_typeof(p_question->'options') = 'array' THEN p_question->'options'
    ELSE '[]'::JSONB
  END;
  v_count INTEGER := CASE
    WHEN jsonb_typeof(p_question->'options') = 'array' THEN jsonb_array_length(p_question->'options')
    ELSE 0
  END;
  v_raw_index TEXT;
  v_answer TEXT;
  v_stripped TEXT;
  v_letter TEXT;
  v_truth TEXT;
  v_index INTEGER;
  v_true_words TEXT[] := ARRAY['true', 't', 'صح', 'صحيح', 'correct', 'right', 'yes'];
  v_false_words TEXT[] := ARRAY['false', 'f', 'خطأ', 'خطا', 'incorrect', 'wrong', 'no'];
BEGIN
  IF v_type = 'essay' OR v_count <= 0 THEN
    RETURN NULL;
  END IF;

  -- 1. An explicit index that points at a real option.
  v_raw_index := COALESCE(p_question->>'correctIndex', p_question->>'correct_index');
  IF v_raw_index ~ '^-?[0-9]+$'
     AND v_raw_index::NUMERIC >= 0
     AND v_raw_index::NUMERIC < v_count THEN
    RETURN v_raw_index::INTEGER;
  END IF;

  v_answer := NULLIF(BTRIM(COALESCE(p_question->>'correctAnswer', p_question->>'correct_answer')), '');
  IF v_answer IS NULL THEN
    RETURN NULL;
  END IF;

  -- 2. The answer is the option's text, exactly.
  SELECT (option_row.ordinality - 1)::INTEGER
    INTO v_index
    FROM jsonb_array_elements(v_options) WITH ORDINALITY AS option_row(value, ordinality)
   WHERE option_row.value #>> '{}' = v_answer
   LIMIT 1;
  IF v_index IS NOT NULL THEN
    RETURN v_index;
  END IF;

  -- 3. The answer is a plain number naming the option's position.
  IF v_answer ~ '^[0-9]+$' AND v_answer::NUMERIC < v_count THEN
    RETURN v_answer::INTEGER;
  END IF;

  -- 4. Both sides without their "B) " label.
  v_stripped := private.strip_option_prefix(v_answer);
  IF v_stripped <> '' THEN
    SELECT (option_row.ordinality - 1)::INTEGER
      INTO v_index
      FROM jsonb_array_elements(v_options) WITH ORDINALITY AS option_row(value, ordinality)
     WHERE private.strip_option_prefix(option_row.value #>> '{}') = v_stripped
     LIMIT 1;
    IF v_index IS NOT NULL THEN
      RETURN v_index;
    END IF;
  END IF;

  -- 5. The answer is a bare letter.
  v_letter := UPPER(v_stripped);
  IF v_letter ~ '^[A-H]$' THEN
    v_index := ASCII(v_letter) - ASCII('A');
    IF v_index < v_count THEN
      RETURN v_index;
    END IF;
  END IF;

  -- 6. The answer is true/false in English or Arabic and the options are the
  -- matching pair in either language.
  v_truth := LOWER(v_stripped);
  IF v_truth = ANY(v_true_words) OR v_truth = ANY(v_false_words) THEN
    SELECT (option_row.ordinality - 1)::INTEGER
      INTO v_index
      FROM jsonb_array_elements(v_options) WITH ORDINALITY AS option_row(value, ordinality)
     WHERE LOWER(private.strip_option_prefix(option_row.value #>> '{}'))
           = ANY(CASE WHEN v_truth = ANY(v_true_words) THEN v_true_words ELSE v_false_words END)
     LIMIT 1;
    IF v_index IS NOT NULL THEN
      RETURN v_index;
    END IF;
  END IF;

  RETURN NULL;
END;
$$;

CREATE OR REPLACE FUNCTION private.capture_quiz_answer_keys()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, private, pg_temp
AS $$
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
  v_ordinality INTEGER := 0;
BEGIN
  IF TG_OP = 'UPDATE'
     AND NEW.questions IS NOT DISTINCT FROM OLD.questions
     AND NOT EXISTS (
       SELECT 1
       FROM jsonb_array_elements(COALESCE(OLD.questions, '[]'::JSONB)) AS existing_question(value)
       WHERE existing_question.value ?| ARRAY[
         'correctIndex', 'correct_index', 'correctAnswer', 'correct_answer',
         'explanation', 'answerExplanation', 'answer_explanation'
       ]
     ) THEN
    RETURN NEW;
  END IF;

  DELETE FROM private.quiz_answer_keys WHERE quiz_id = NEW.id;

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

    v_question_type := COALESCE(NULLIF(LOWER(BTRIM(v_question->>'type')), ''), 'mcq');
    v_options := CASE
      WHEN jsonb_typeof(v_question->'options') = 'array' THEN v_question->'options'
      ELSE '[]'::JSONB
    END;
    v_correct_answer := NULLIF(BTRIM(COALESCE(v_question->>'correctAnswer', v_question->>'correct_answer')), '');
    v_explanation := NULLIF(BTRIM(v_question->>'explanation'), '');

    v_correct_index := private.resolve_quiz_option_index(v_question);

    IF v_correct_index IS NOT NULL AND v_correct_answer IS NULL THEN
      v_correct_answer := v_options->>v_correct_index;
    END IF;

    INSERT INTO private.quiz_answer_keys (
      quiz_id, question_id, correct_index, correct_answer, explanation, question_type, updated_at
    ) VALUES (
      NEW.id, v_question_id, v_correct_index, v_correct_answer, v_explanation, v_question_type, now()
    );

    -- Preparation phase: keep the legacy public payload compatible while
    -- copying keys into private storage. A later cutover migration creates
    -- private.quiz_answer_key_cutover; only then does this trigger strip keys.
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

  NEW.questions := v_clean_questions;
  RETURN NEW;
END;
$$;

-- A record of each backfill pass, so the number of keys the wider chain changed
-- is a stored fact rather than something read off one session's console.
CREATE TABLE IF NOT EXISTS private.quiz_answer_key_backfill_runs (
  id BIGSERIAL PRIMARY KEY,
  run_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  total_keys INTEGER NOT NULL,
  changed_keys INTEGER NOT NULL,
  newly_resolved INTEGER NOT NULL,
  still_unresolved INTEGER NOT NULL
);
REVOKE ALL ON TABLE private.quiz_answer_key_backfill_runs FROM PUBLIC, anon, authenticated;
GRANT SELECT, INSERT ON TABLE private.quiz_answer_key_backfill_runs TO service_role;
GRANT USAGE ON SEQUENCE private.quiz_answer_key_backfill_runs_id_seq TO service_role;

-- Recompute every stored key under the wider chain through the same trigger the
-- app and the site write through, and record what actually changed.
DO $$
DECLARE
  v_total INTEGER;
  v_changed INTEGER;
  v_newly INTEGER;
  v_unresolved INTEGER;
BEGIN
  CREATE TEMP TABLE backfill_before ON COMMIT DROP AS
    SELECT quiz_id, question_id, correct_index FROM private.quiz_answer_keys;

  UPDATE public.quizzes SET questions = questions;

  SELECT count(*),
         count(*) FILTER (WHERE k.correct_index IS DISTINCT FROM b.correct_index),
         count(*) FILTER (WHERE b.correct_index IS NULL AND k.correct_index IS NOT NULL),
         count(*) FILTER (WHERE k.correct_index IS NULL)
    INTO v_total, v_changed, v_newly, v_unresolved
    FROM private.quiz_answer_keys k
    JOIN backfill_before b ON b.quiz_id = k.quiz_id AND b.question_id = k.question_id;

  INSERT INTO private.quiz_answer_key_backfill_runs (total_keys, changed_keys, newly_resolved, still_unresolved)
  VALUES (v_total, v_changed, v_newly, v_unresolved);
END;
$$;
