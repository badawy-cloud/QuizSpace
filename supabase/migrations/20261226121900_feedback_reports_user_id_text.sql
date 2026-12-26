-- THE FEEDBACK ARCHIVE KEEPS EVERY MEMBER, INCLUDING THE ONES WITHOUT AN AUTH ROW.
--
-- feedback_reports.user_id was uuid with FOREIGN KEY (user_id) REFERENCES auth.users(id). The Worker
-- writes the member's uid as it has it, which is the uid from public.users. For a member who exists
-- only in public.users - the app's own sign-ups - that uid has no auth.users row, so every insert was
-- refused: 23503, feedback_reports_user_id_fkey, "Key (user_id)=(...) is not present in table users".
-- The mail had already gone by then, so the Worker answered {"ok":true,"stored":false,"mailed":true}
-- and nothing reached the archive. 8 of the 60 rows in public.users are in that state today, one of
-- them a paying member (MO Sophy, 17 Dec).
--
-- The column now holds the uid as text and points at public.users(uid), which every member has whether
-- they signed in from the site or the app. public.users.uid is the primary key, so it is a legal
-- target; nothing else in the database reads this column (no policy, view, function or trigger
-- mentions feedback_reports), and the Worker's own daily-cap filter compares it as a string.
--
-- The order matters: drop -> alter -> add. ALTER COLUMN TYPE re-validates an existing foreign key on
-- that column, and while the old constraint still points at auth.users(id) the type change is refused
-- with 42804 ("cannot be implemented ... incompatible types"). Drop the constraint first.
--
-- Applied to production by hand at 17:19 Cairo on 26 Dec 2026, as one transaction, after three
-- rolled-back proofs: the refused uid inserts, a null user_id inserts, and a Firebase-style uid
-- inserts as text. Run it the same way - the three statements belong to one transaction, so a
-- failure leaves the old constraint and the old type in place.
--
-- Rollback (also one transaction; it works only while every user_id resolves to auth.users):
--   BEGIN;
--   ALTER TABLE public.feedback_reports DROP CONSTRAINT IF EXISTS feedback_reports_user_id_fkey;
--   ALTER TABLE public.feedback_reports ALTER COLUMN user_id TYPE uuid USING user_id::uuid;
--   ALTER TABLE public.feedback_reports ADD CONSTRAINT feedback_reports_user_id_fkey
--     FOREIGN KEY (user_id) REFERENCES auth.users(id) ON DELETE SET NULL;
--   COMMIT;
--
-- Idempotent: the drop is IF EXISTS and the alter is a no-op on a text column, so re-running it
-- recreates the same constraint.

ALTER TABLE public.feedback_reports
  DROP CONSTRAINT IF EXISTS feedback_reports_user_id_fkey;

ALTER TABLE public.feedback_reports
  ALTER COLUMN user_id TYPE text USING user_id::text;

ALTER TABLE public.feedback_reports
  ADD CONSTRAINT feedback_reports_user_id_fkey
  FOREIGN KEY (user_id) REFERENCES public.users(uid) ON DELETE SET NULL;
