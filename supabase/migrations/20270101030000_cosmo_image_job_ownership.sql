-- Cosmo image-job ownership (2027-01-01, manager/developer mandate).
--
-- Until now POST /api/ai/image/job trusted the client's jobId + keyIndex:
-- any signed-in member who learned another member's provider job id could
-- poll it and receive that member's generated image (and the worker would
-- copy it into the caller's own storage). The provider job id is not a
-- capability. This table is the ownership record the worker writes at
-- submit time (both submit paths: /api/ai/image/generate and the Cosmo
-- generate_image tool) and checks at poll time; the stored key_index is
-- authoritative, the client's copy is ignored.
--
-- No prompt or image bytes live here: job id, owner, provider key index,
-- and an expiry. Normal jobs expire with the 3-day Cosmo chat-file window;
-- incognito (no-store) jobs get a 1-hour expiry from the worker. Expired
-- rows are deleted opportunistically by the worker on insert.
-- Idempotent; safe to re-apply.

CREATE TABLE IF NOT EXISTS public.cosmo_image_jobs (
  job_id text PRIMARY KEY CHECK (char_length(job_id) BETWEEN 1 AND 200),
  user_id text NOT NULL CHECK (char_length(user_id) BETWEEN 1 AND 200),
  key_index integer NOT NULL CHECK (key_index >= 1),
  created_at timestamptz NOT NULL DEFAULT now(),
  expires_at timestamptz NOT NULL DEFAULT (now() + interval '3 days')
);

CREATE INDEX IF NOT EXISTS cosmo_image_jobs_user_idx
  ON public.cosmo_image_jobs (user_id, created_at DESC);
CREATE INDEX IF NOT EXISTS cosmo_image_jobs_expires_idx
  ON public.cosmo_image_jobs (expires_at);

-- Worker-only, like file_use_reservations: members never read or write the
-- ownership ledger directly (a member who could insert a row could claim
-- another member's job). RLS on with no policies = deny for anon and
-- authenticated; only the service role (the worker) touches it.
ALTER TABLE public.cosmo_image_jobs ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.cosmo_image_jobs FROM anon, authenticated;
GRANT ALL ON public.cosmo_image_jobs TO service_role;
