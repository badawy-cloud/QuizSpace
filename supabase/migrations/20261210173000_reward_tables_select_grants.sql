-- Two reward tables the app reads and the signed-in role cannot.
--
-- getRewardsSummary() fans out to eight tables. Two of them are missing a table-level
-- SELECT grant, so every signed-in reader gets 42501 ("permission denied for table") and
-- the client quietly renders the result as empty:
--
--   reward_challenge_templates  the daily/weekly challenge list  -> always empty
--   daily_gift_claims           today's chest claim row          -> gift state never known
--
-- Measured live on the QA account (uid d963dbb7-...) while signed in:
--   GET /rest/v1/reward_challenge_templates -> 403, hint "GRANT SELECT ON
--   public.reward_challenge_templates TO authenticated"
--   GET /rest/v1/daily_gift_claims          -> 403, same shape
-- Both answer 200 for the tables that do have the grant, so this is the grant, not RLS.
--
-- These are read-only grants on catalogue/claim data the app already asks for. RLS stays
-- in charge of which rows a caller may see: daily_gift_claims still needs its own policy
-- to limit a caller to their own claims, and this migration does not add one.
--
-- Idempotent. Apply in the Supabase SQL editor. Not applied by the agent that wrote it.

grant select on public.reward_challenge_templates to authenticated;
grant select on public.daily_gift_claims to authenticated;

-- Visitors read public profiles through the same summary call. If the anonymous surface is
-- meant to show challenges or the chest at all, these two lines are what it needs; they are
-- commented out because that is a product decision, not a bug fix.
-- grant select on public.reward_challenge_templates to anon;
-- grant select on public.daily_gift_claims to anon;

notify pgrst, 'reload schema';
