-- EXTRACTION WORKS FOR EVERY MEMBER, INCLUDING THE ONES WITHOUT AN AUTH ROW.
--
-- extraction_jobs.user_id was uuid with FOREIGN KEY (user_id) REFERENCES auth.users(id) ON DELETE
-- CASCADE. The Worker writes the member's uid as it has it - context.userId from the signed-in
-- member, which is the uid in public.users - so for a member who exists only in public.users (the
-- app's own sign-ups) the insert is refused: 23503, extraction_jobs_user_id_fkey, "Key (user_id)=(...)
-- is not present in table users".
--
-- What made this worse than the feedback bug is how it surfaced. PostgREST answers a foreign key
-- refusal with HTTP 409, and createOrGetExtractionJob in worker/src/extraction/lifecycle.ts reads 409
-- as "another request created the same job": it re-reads by idempotency key, finds nothing (no row was
-- ever written), and throws "Job creation failed: 409". So the UAT drive saw 409 on every attempt at
-- 10:35, 11:28, 12:42 and 15:48 on 26 Dec, with nothing in the response naming the constraint. It was
-- deterministic, not intermittent: no retry could ever succeed.
--
-- 8 of the 60 rows in public.users have no auth.users row today, one of them a paying member. For
-- every one of them extraction - the launch feature - was dead on arrival.
--
-- The column now holds the uid as text and points at public.users(uid), which every member has
-- whether they signed in from the site or the app. public.users.uid is the primary key, so it is a
-- legal target. NOT NULL stays: a job without a sender cannot be read back or charged to anyone.
-- UNIQUE (user_id, idempotency_key) stays as it is, and the duplicate refusal still works (proof 3).
--
-- ORDER MATTERS, AND IT IS LONGER THAN THE FOREIGN KEY ALONE.
-- ALTER COLUMN TYPE re-validates an existing foreign key on that column, so the constraint has to be
-- dropped first (the feedback migration's lesson). This column is also named in six row-level
-- security policies, three on extraction_jobs and three on extraction_job_chunks (they read
-- jobs.user_id inside an EXISTS), and Postgres refuses the type change outright while any policy
-- depends on the column: 0A000, "cannot alter type of a column used in a policy definition". So the
-- policies are dropped first, re-created after, and their comparison becomes auth.uid()::text, since
-- the column is text now and uuid = text has no operator.
--
-- Applied to production by hand at 17:57 Cairo on 26 Dec 2026, as one transaction, after four
-- rolled-back proofs: (1) an insert with da48cfe6-9bdd-4fa0-8aa6-eef0462b1fce, the app member with no
-- auth.users row, now succeeds; (2) an insert with d963dbb7-f377-4385-80b4-b89bf5e3f2ef, present in
-- both tables, still succeeds; (3) the same idempotency key for the same user is still refused with
-- 23505 on extraction_jobs_user_id_idempotency_key_key; (3b) a uid absent from public.users is still
-- refused with 23503 on the new constraint. Row count 763 before and after, all 763 with a user_id.
-- Run it the same way - one transaction, so a failure leaves the old constraint, the old type and the
-- old policies in place.
--
-- Rollback (one transaction; it works only while every user_id is a uuid that resolves in auth.users,
-- which the eight app-only members are not):
--   BEGIN;
--   DROP POLICY IF EXISTS extraction_jobs_insert_own ON public.extraction_jobs;
--   DROP POLICY IF EXISTS extraction_jobs_select_own ON public.extraction_jobs;
--   DROP POLICY IF EXISTS extraction_jobs_update_own ON public.extraction_jobs;
--   DROP POLICY IF EXISTS extraction_job_chunks_select_own ON public.extraction_job_chunks;
--   DROP POLICY IF EXISTS extraction_job_chunks_insert_own ON public.extraction_job_chunks;
--   DROP POLICY IF EXISTS extraction_job_chunks_update_own ON public.extraction_job_chunks;
--   ALTER TABLE public.extraction_jobs DROP CONSTRAINT IF EXISTS extraction_jobs_user_id_fkey;
--   ALTER TABLE public.extraction_jobs ALTER COLUMN user_id TYPE uuid USING user_id::uuid;
--   ALTER TABLE public.extraction_jobs ADD CONSTRAINT extraction_jobs_user_id_fkey
--     FOREIGN KEY (user_id) REFERENCES auth.users(id) ON DELETE CASCADE;
--   CREATE POLICY extraction_jobs_insert_own ON public.extraction_jobs FOR INSERT TO authenticated
--     WITH CHECK ((SELECT auth.uid()) = user_id);
--   CREATE POLICY extraction_jobs_select_own ON public.extraction_jobs FOR SELECT TO authenticated
--     USING ((SELECT auth.uid()) = user_id);
--   CREATE POLICY extraction_jobs_update_own ON public.extraction_jobs FOR UPDATE TO authenticated
--     USING ((SELECT auth.uid()) = user_id) WITH CHECK ((SELECT auth.uid()) = user_id);
--   CREATE POLICY extraction_job_chunks_select_own ON public.extraction_job_chunks FOR SELECT TO authenticated
--     USING (EXISTS (SELECT 1 FROM public.extraction_jobs jobs
--       WHERE jobs.id = extraction_job_chunks.parent_job_id AND jobs.user_id = (SELECT auth.uid())));
--   CREATE POLICY extraction_job_chunks_insert_own ON public.extraction_job_chunks FOR INSERT TO authenticated
--     WITH CHECK (EXISTS (SELECT 1 FROM public.extraction_jobs jobs
--       WHERE jobs.id = extraction_job_chunks.parent_job_id AND jobs.user_id = (SELECT auth.uid())));
--   CREATE POLICY extraction_job_chunks_update_own ON public.extraction_job_chunks FOR UPDATE TO authenticated
--     USING (EXISTS (SELECT 1 FROM public.extraction_jobs jobs
--       WHERE jobs.id = extraction_job_chunks.parent_job_id AND jobs.user_id = (SELECT auth.uid())))
--     WITH CHECK (EXISTS (SELECT 1 FROM public.extraction_jobs jobs
--       WHERE jobs.id = extraction_job_chunks.parent_job_id AND jobs.user_id = (SELECT auth.uid())));
--   COMMIT;
--
-- Idempotent: the drops are IF EXISTS, the type change is a no-op on a text column, and the foreign
-- key is added only when it is missing, so re-running recreates the same state.

BEGIN;

DROP POLICY IF EXISTS extraction_jobs_insert_own ON public.extraction_jobs;
DROP POLICY IF EXISTS extraction_jobs_select_own ON public.extraction_jobs;
DROP POLICY IF EXISTS extraction_jobs_update_own ON public.extraction_jobs;
DROP POLICY IF EXISTS extraction_job_chunks_select_own ON public.extraction_job_chunks;
DROP POLICY IF EXISTS extraction_job_chunks_insert_own ON public.extraction_job_chunks;
DROP POLICY IF EXISTS extraction_job_chunks_update_own ON public.extraction_job_chunks;

ALTER TABLE public.extraction_jobs
  DROP CONSTRAINT IF EXISTS extraction_jobs_user_id_fkey;

ALTER TABLE public.extraction_jobs
  ALTER COLUMN user_id TYPE text USING user_id::text;

DO $$
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM pg_constraint
    WHERE conrelid = 'public.extraction_jobs'::regclass
      AND conname = 'extraction_jobs_user_id_fkey'
  ) THEN
    ALTER TABLE public.extraction_jobs
      ADD CONSTRAINT extraction_jobs_user_id_fkey
      FOREIGN KEY (user_id) REFERENCES public.users(uid) ON DELETE CASCADE;
  END IF;
END $$;

CREATE POLICY extraction_jobs_insert_own ON public.extraction_jobs
  FOR INSERT TO authenticated
  WITH CHECK (((SELECT auth.uid())::text) = user_id);

CREATE POLICY extraction_jobs_select_own ON public.extraction_jobs
  FOR SELECT TO authenticated
  USING (((SELECT auth.uid())::text) = user_id);

CREATE POLICY extraction_jobs_update_own ON public.extraction_jobs
  FOR UPDATE TO authenticated
  USING (((SELECT auth.uid())::text) = user_id)
  WITH CHECK (((SELECT auth.uid())::text) = user_id);

CREATE POLICY extraction_job_chunks_select_own ON public.extraction_job_chunks
  FOR SELECT TO authenticated
  USING (EXISTS (
    SELECT 1 FROM public.extraction_jobs jobs
    WHERE jobs.id = extraction_job_chunks.parent_job_id
      AND jobs.user_id = ((SELECT auth.uid())::text)
  ));

CREATE POLICY extraction_job_chunks_insert_own ON public.extraction_job_chunks
  FOR INSERT TO authenticated
  WITH CHECK (EXISTS (
    SELECT 1 FROM public.extraction_jobs jobs
    WHERE jobs.id = extraction_job_chunks.parent_job_id
      AND jobs.user_id = ((SELECT auth.uid())::text)
  ));

CREATE POLICY extraction_job_chunks_update_own ON public.extraction_job_chunks
  FOR UPDATE TO authenticated
  USING (EXISTS (
    SELECT 1 FROM public.extraction_jobs jobs
    WHERE jobs.id = extraction_job_chunks.parent_job_id
      AND jobs.user_id = ((SELECT auth.uid())::text)
  ))
  WITH CHECK (EXISTS (
    SELECT 1 FROM public.extraction_jobs jobs
    WHERE jobs.id = extraction_job_chunks.parent_job_id
      AND jobs.user_id = ((SELECT auth.uid())::text)
  ));

COMMIT;
