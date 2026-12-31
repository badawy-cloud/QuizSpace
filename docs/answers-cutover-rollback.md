# Answers cutover — rollback plan (written before the cutover, 2027-01-01)

Migration: `supabase/migrations/20270101023000_answers_cutover.sql`
Applied by: `.github/workflows/db-apply-20270101-answers.yml`
(`scripts/db/apply_20270101_answers.sh`, Supabase Management API with the
repo `SUPABASE_ACCESS_TOKEN` secret; no secret values are printed).

## What the cutover changes

1. `authenticated` (and `anon`, already without it) loses `SELECT` on
   `public.quizzes.questions`; every other column stays readable, so the
   catalog, cards, profiles and the admin list keep working.
2. The answer fields are stripped out of the stored `questions` payload
   (the Dec-13 Block A marker). Keys already live in
   `private.quiz_answer_keys` (census 2027-01-01: 5,247 keys for 5,247
   questions) and stay there; the strip is a move, not a delete.
3. `quizzes_read` tightens from "any signed-in member reads every row" to
   public / owner / admin / classroom member.
4. Entry is served by `get_quiz_entry` (one quiz, visibility-checked,
   keyless except owner/admin), the answers-once pack by
   `get_quiz_offline_pack` (same check, classroom members included), and
   the web mock exam by `mock_exam_subjects/start/score` (server-dealt,
   like the app). Web and app clients shipped in the same commit no
   longer read the `questions` column directly.

## Rollback, in order (only if solving breaks and fix-forward fails)

Run in the Supabase SQL editor (or a one-off workflow like the apply
script). Steps 1–2 alone restore the old read path; step 3 restores the
stored payload; step 4 is optional cleanup.

```sql
-- 1. Hand the column back (undoes the bulk-read close).
GRANT SELECT ON TABLE public.quizzes TO authenticated;

-- 2. Restore the old read policy.
DROP POLICY IF EXISTS quizzes_read ON public.quizzes;
CREATE POLICY quizzes_read ON public.quizzes
  FOR SELECT TO public
  USING ((auth.uid() IS NOT NULL) OR (id <> 'quiz-k34qk2edw'::text));

-- 3. Put the answers back into the stored payload from the private keys,
--    then remove the strip marker so future writes keep them there.
--    (The capture trigger re-derives the same keys from this payload.)
UPDATE public.quizzes q
   SET questions = private.quiz_questions_payload(q.id, true);
DROP TABLE IF EXISTS private.quiz_answer_key_cutover;

-- 4. Optional: the new RPCs are additive and harmless to leave.
--    DROP FUNCTION IF EXISTS public.get_quiz_entry(text);
--    DROP FUNCTION IF EXISTS public.mock_exam_subjects();
--    DROP FUNCTION IF EXISTS public.mock_exam_start(text, integer);
--    DROP FUNCTION IF EXISTS public.mock_exam_score(uuid, jsonb);
--    DROP FUNCTION IF EXISTS public.quiz_row_visible(text, text, text);

NOTIFY pgrst, 'reload schema';
```

Notes:

- The client code shipped with the cutover works against both states:
  it calls the RPCs and never selects `questions`, so a database
  rollback needs no client rollback. The reverse is not true — an old
  client against the cut-over database loses the mock-exam pool, the
  Drive backup questions and classroom entry, which is why the client
  commit deploys before the SQL is applied.
- Step 3 must run before dropping the marker is forgotten: while the
  marker exists, any quiz write re-strips the payload (the keys stay
  safe in `private.quiz_answer_keys` either way).
- Nothing in the cutover deletes data: completions, keys, sheets and
  packs are untouched, so rollback never has to restore user data.
