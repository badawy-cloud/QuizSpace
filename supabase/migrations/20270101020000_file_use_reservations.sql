-- File-use ledger (paywall contradiction fix, 2027-01-01).
--
-- The site promises a Free member 3 file uses a day (QuizCreator's attempts
-- indicator), but the server said two different things: creating an
-- extraction job was paid-only, while the old /generate-file path let a Free
-- account run 10 file generations a day. One ledger now decides for every
-- file entry point: extraction jobs, /generate-file (+stream), and the
-- scanned-file sub-steps (cosmo-ocr, generate-from-transcription) that ride
-- on the same run key. A use is reserved once, atomically, before any model
-- work; a server-observed failure refunds it (the owner's rule that an AI
-- failure costs the member nothing). Limits by plan live in the worker
-- (free 3, silver 50, gold 600, diamond 1200 a day); this file only counts.
-- Youssef authorised 31 Dec (half-hour fixes + 22:14 manager/developer).

CREATE TABLE IF NOT EXISTS public.file_use_reservations (
  user_id text NOT NULL,
  use_key text NOT NULL CHECK (char_length(use_key) BETWEEN 8 AND 160),
  source text NOT NULL DEFAULT 'file' CHECK (char_length(source) BETWEEN 1 AND 60),
  status text NOT NULL DEFAULT 'reserved' CHECK (status IN ('reserved', 'refunded')),
  substep_calls integer NOT NULL DEFAULT 0 CHECK (substep_calls >= 0),
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (user_id, use_key)
);

CREATE INDEX IF NOT EXISTS file_use_reservations_user_day_idx
  ON public.file_use_reservations (user_id, created_at DESC);

-- Worker-only: the service role does the counting, members never see or
-- touch the ledger (a member who could delete a row could mint file uses).
ALTER TABLE public.file_use_reservations ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.file_use_reservations FROM anon, authenticated;
GRANT ALL ON public.file_use_reservations TO service_role;

-- Reserve one file use for today (UTC, the same day boundary as the AI caps).
-- Idempotent on (user_id, use_key): the same run re-asking is the same use,
-- never a second count. A key from an earlier day, or a refunded key, counts
-- again today if the member still has allowance. When p_max_substeps is set
-- the call is a sub-step of the run (OCR / transcription page calls): it
-- claims one of a bounded number of sub-step calls on the same reservation,
-- and a reservation older than three hours no longer admits sub-steps, so
-- one key cannot be reused to read files all day.
CREATE OR REPLACE FUNCTION public.reserve_file_use(
  p_user_id text,
  p_use_key text,
  p_source text,
  p_limit integer,
  p_max_substeps integer DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
SET search_path = public
AS $$
DECLARE
  v_day_start timestamptz := date_trunc('day', now() AT TIME ZONE 'utc') AT TIME ZONE 'utc';
  v_row public.file_use_reservations%ROWTYPE;
  v_used integer;
  v_limit integer := greatest(0, coalesce(p_limit, 0));
BEGIN
  IF nullif(trim(coalesce(p_user_id, '')), '') IS NULL
     OR char_length(trim(coalesce(p_use_key, ''))) NOT BETWEEN 8 AND 160 THEN
    RETURN jsonb_build_object('ok', false, 'code', 'invalid_key', 'used', 0, 'limit', v_limit);
  END IF;

  -- One member's reservations serialise, so a burst of parallel creates
  -- cannot all read the same count and slip past the limit together.
  PERFORM pg_advisory_xact_lock(hashtext('file_use:' || p_user_id));

  SELECT * INTO v_row
    FROM public.file_use_reservations
   WHERE user_id = p_user_id AND use_key = trim(p_use_key)
   FOR UPDATE;

  IF FOUND AND v_row.status = 'reserved' AND v_row.created_at >= v_day_start THEN
    -- The same run asking again: one use, already counted.
    IF p_max_substeps IS NOT NULL THEN
      IF v_row.created_at < now() - interval '3 hours' THEN
        RETURN jsonb_build_object('ok', false, 'code', 'file_use_expired',
          'used', v_limit, 'limit', v_limit, 'already', true);
      END IF;
      IF v_row.substep_calls >= greatest(0, p_max_substeps) THEN
        RETURN jsonb_build_object('ok', false, 'code', 'file_use_substeps_exceeded',
          'used', v_limit, 'limit', v_limit, 'already', true);
      END IF;
      UPDATE public.file_use_reservations
         SET substep_calls = substep_calls + 1, updated_at = now()
       WHERE user_id = p_user_id AND use_key = trim(p_use_key);
    END IF;
    SELECT count(*) INTO v_used
      FROM public.file_use_reservations
     WHERE user_id = p_user_id AND status = 'reserved' AND created_at >= v_day_start;
    RETURN jsonb_build_object('ok', true, 'code', 'already_reserved',
      'used', v_used, 'limit', v_limit, 'already', true);
  END IF;

  SELECT count(*) INTO v_used
    FROM public.file_use_reservations
   WHERE user_id = p_user_id AND status = 'reserved' AND created_at >= v_day_start;

  IF v_used >= v_limit THEN
    RETURN jsonb_build_object('ok', false, 'code', 'file_use_daily_limit',
      'used', v_used, 'limit', v_limit, 'already', false);
  END IF;

  INSERT INTO public.file_use_reservations (user_id, use_key, source, status, substep_calls, created_at, updated_at)
  VALUES (p_user_id, trim(p_use_key), left(coalesce(nullif(trim(p_source), ''), 'file'), 60),
          'reserved', CASE WHEN p_max_substeps IS NULL THEN 0 ELSE 1 END, now(), now())
  ON CONFLICT (user_id, use_key) DO UPDATE
     SET source = EXCLUDED.source,
         status = 'reserved',
         substep_calls = EXCLUDED.substep_calls,
         created_at = now(),
         updated_at = now();

  RETURN jsonb_build_object('ok', true, 'code', 'reserved',
    'used', v_used + 1, 'limit', v_limit, 'already', false);
END;
$$;

-- A server-observed failure gives the use back. Refunding an unknown or
-- already-refunded key is a no-op, so callers never have to check first.
CREATE OR REPLACE FUNCTION public.refund_file_use(p_user_id text, p_use_key text)
RETURNS boolean
LANGUAGE plpgsql
SET search_path = public
AS $$
DECLARE
  v_changed integer;
BEGIN
  UPDATE public.file_use_reservations
     SET status = 'refunded', updated_at = now()
   WHERE user_id = p_user_id AND use_key = trim(coalesce(p_use_key, ''))
     AND status = 'reserved';
  GET DIAGNOSTICS v_changed = ROW_COUNT;
  RETURN v_changed > 0;
END;
$$;

REVOKE ALL ON FUNCTION public.reserve_file_use(text, text, text, integer, integer) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.refund_file_use(text, text) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.reserve_file_use(text, text, text, integer, integer) TO service_role;
GRANT EXECUTE ON FUNCTION public.refund_file_use(text, text) TO service_role;
