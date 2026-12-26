-- EXTRACTION JOBS CAN CARRY MEMBER-FACING WARNINGS.
--
-- When the worker cannot trust a PDF's text layer it now reads the pages with a vision model instead
-- of failing, and the member should be told: the text layer was unreadable, so the pages were read as
-- images. There was nowhere to put that, so the push lane was riding it in quiz_description - a column
-- the member sees forever, on the quiz itself, and one no client can tell apart from a real
-- description.
--
-- The column is additive and unconstrained: jsonb, nullable, no default, no check. Adding a nullable
-- column with no default is a catalogue-only change, so the existing rows are not rewritten; a job
-- with nothing to say leaves it NULL, which clients can read the same as an empty array. The shape the
-- worker already uses for this idea in worker/src/attachmentPipeline.ts is string[], so an array of
-- strings is the natural content - but nothing in the database enforces that, by design.
--
-- Checked before adding, because a column nobody needs is worse than no column: no table in public
-- stores per-job notices. The candidates and why they are not it - ai_performance_logs (internal
-- telemetry: chunk counts, dropped candidates, no member-facing text), monitoring_logs (service
-- health), push_notification_events (delivery and open receipts), quiz_analysis_jobs (a different job
-- type, with its own result jsonb), and extraction_jobs itself, which had only the single strings
-- error_message and progress_message.
--
-- Applied to production by hand at 21:00 Cairo on 26 Dec 2026.
--
-- Rollback:
--   ALTER TABLE public.extraction_jobs DROP COLUMN IF EXISTS warnings;
--
-- Idempotent: ADD COLUMN IF NOT EXISTS.

ALTER TABLE public.extraction_jobs
  ADD COLUMN IF NOT EXISTS warnings jsonb;
