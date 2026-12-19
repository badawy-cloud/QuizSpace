-- ANSWER-KEY CUTOVER. Prepared, not applied. The owner applies this one.
--
-- This is the same migration that was written on Dec 10 as
-- 20261210230000_answer_key_cutover.sql and held. It is renumbered here because that
-- version is now taken by 20261210230000_delete_quiz_clears_its_notifications.sql, which
-- landed on Dec 12; two files cannot share a version.
--
-- STATE TODAY (measured against the live database on Dec 13):
--   * private.quiz_answer_key_cutover does not exist, so private.capture_quiz_answer_keys
--     is still writing correctIndex / correct_answer / explanation into
--     public.quizzes.questions. 3,726 answer fields are stored in the public row.
--   * anon already cannot read them: anon holds no SELECT on public.quizzes and no grant
--     on the questions column. That revoke was applied by hand on Dec 10, before this
--     file existed, which is why BLOCK B is written to be idempotent: it records the
--     state the database is already in, so a rebuild from migrations cannot hand the
--     column back to anon.
--   * authenticated still holds the questions column. That is BLOCK C, and it is
--     commented out on purpose (see its own note).
--
-- WHAT BLOCK A DOES TO THE 3,726 STORED ANSWERS: it rewrites every quiz row in place and
-- the capture trigger takes the answer fields out of the stored questions column. The keys
-- are not deleted: the trigger writes them into private.quiz_answer_keys, which is where
-- the scorers already read them from (the table holds them today), and only then removes
-- them from the public row. So it is a move, not a copy and not a delete, and the private
-- table is the one place they exist afterwards.
-- Size and time: 90 quizzes, 3,726 question objects, one UPDATE. Measured shape: a single
-- sequential rewrite of a small table, under a second on this database. The whole of
-- BLOCK A is one transaction, so a failure leaves the marker absent and the rows untouched.
--
-- PREREQUISITES before applying BLOCK A:
--   1. The client that takes its per-question review verdict from the server is live
--      (get_quiz_review / get_guest_quiz_answer_review, and the flashcards that read their
--      answer from those rows). Live on the web since commit a8edc54, Dec 13.
--   2. The Flutter app installed on the tester's phone takes its review verdict from the
--      server too. mobile_flutter/lib/.../quiz_solve_screen.dart still scores locally from
--      correctIndex, so an installed build that predates that change would mark every
--      question wrong once the strip lands. Check the installed build before running this.
--
-- Scoring is unaffected throughout: both save RPCs (submit_quiz_attempt_v2,
-- submit_mobile_quiz_attempt) read q.questions server-side and score from
-- private.quiz_answer_keys, not from the payload.

-- ============================== BLOCK A ==============================
-- Strip the stored payloads. One transaction: the marker and the backfill land together,
-- so there is no window where the marker exists and old payloads are still served with
-- answers.
BEGIN;

CREATE TABLE IF NOT EXISTS private.quiz_answer_key_cutover (
  id boolean PRIMARY KEY DEFAULT true CHECK (id),
  created_at timestamptz NOT NULL DEFAULT now()
);
INSERT INTO private.quiz_answer_key_cutover (id) VALUES (true) ON CONFLICT DO NOTHING;
REVOKE ALL ON TABLE private.quiz_answer_key_cutover FROM PUBLIC, anon, authenticated;

-- Re-run the capture trigger over every stored payload so the strip applies now rather
-- than on the next edit of each quiz. Expected: 90 rows.
UPDATE public.quizzes SET questions = questions;

DO $do$
DECLARE
  v_total INTEGER;
  v_with_answers INTEGER;
  v_missing_stamp INTEGER;
  v_keys INTEGER;
BEGIN
  SELECT count(*) INTO v_total FROM public.quizzes;
  SELECT count(*) INTO v_with_answers
    FROM public.quizzes q, jsonb_array_elements(q.questions) e
   WHERE e.value ?| ARRAY['correctIndex','correct_index','correctAnswer','correct_answer','explanation'];
  SELECT count(*) INTO v_missing_stamp
    FROM public.quizzes WHERE NOT ((questions->0) ? '_quizId');
  SELECT count(*) INTO v_keys FROM private.quiz_answer_keys;

  IF v_with_answers <> 0 OR v_missing_stamp <> 0 THEN
    RAISE EXCEPTION 'cutover backfill incomplete: % answer fields still stored, % quizzes missing _quizId (of %)',
      v_with_answers, v_missing_stamp, v_total;
  END IF;
  IF v_keys = 0 THEN
    RAISE EXCEPTION 'cutover backfill left no rows in private.quiz_answer_keys; refusing to strip the only copy';
  END IF;
  RAISE NOTICE 'cutover backfill ok: % quizzes, 0 answer fields stored, 0 missing _quizId, % private keys',
    v_total, v_keys;
END;
$do$;

COMMIT;

-- ============================== BLOCK B ==============================
-- Guests lose the questions column; they read through get_quiz_play, which is SECURITY
-- DEFINER and strips the answer fields itself.
--
-- ALREADY IN THIS STATE, APPLIED BY HAND ON 2026-12-10 with no migration to record it.
-- Kept here so the schema is reproducible from the migration files. Safe to re-run.
-- Undo, one statement: grant select on public.quizzes to anon;
REVOKE SELECT ON TABLE public.quizzes FROM anon;
GRANT SELECT (
  id, title, description, creator_id, creator_name, total_plays, avg_rating,
  ratings_count, time_limit, category, distribution_routing, classroom_id,
  created_at, creator_badge_tier, creator_badge_color, creator_name_color,
  essay_grading_mode, question_count, tags, category_source, classified_at,
  classification_attempts, classification_error
) ON TABLE public.quizzes TO anon;

DO $do$
BEGIN
  IF has_column_privilege('anon', 'public.quizzes', 'questions', 'select') THEN
    RAISE EXCEPTION 'anon can still read public.quizzes.questions';
  END IF;
  RAISE NOTICE 'anon cannot read public.quizzes.questions';
END;
$do$;

-- ============================== BLOCK C ==============================
-- Signed-in users lose the column too. NOT READY, do not uncomment yet. Two readers still
-- need it first:
--   1. Classroom and otherwise non-public quizzes: get_quiz_play refuses them, so a member
--      opening one would lose the quiz entirely until a member-scoped play RPC exists.
--   2. The mock exam builds its pool from getQuizzesWithQuestions(), which selects the whole
--      row for every quiz at once.
-- Undo, one statement: grant select on public.quizzes to authenticated;
--
-- REVOKE SELECT ON TABLE public.quizzes FROM authenticated;
-- GRANT SELECT (
--   id, title, description, creator_id, creator_name, total_plays, avg_rating,
--   ratings_count, time_limit, category, distribution_routing, classroom_id,
--   created_at, creator_badge_tier, creator_badge_color, creator_name_color,
--   essay_grading_mode, question_count, tags, category_source, classified_at,
--   classification_attempts, classification_error
-- ) ON TABLE public.quizzes TO authenticated;
