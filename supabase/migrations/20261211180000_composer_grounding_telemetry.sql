-- Privacy-safe telemetry for scanned-PDF quiz composition. No source text is stored.
ALTER TABLE public.ai_performance_logs
  ADD COLUMN IF NOT EXISTS transcript_chars INTEGER,
  ADD COLUMN IF NOT EXISTS transcript_sha256 TEXT,
  ADD COLUMN IF NOT EXISTS candidates_in INTEGER,
  ADD COLUMN IF NOT EXISTS kept INTEGER,
  ADD COLUMN IF NOT EXISTS dropped_grounding INTEGER,
  ADD COLUMN IF NOT EXISTS dropped_dedup INTEGER;
