-- Enforce account suspension in the database, not only in the app UI.
--
-- Before: is_suspended was checked only by the client (on login and every 30s), so a suspended
-- user with a valid session could still call the Supabase API directly.
--
-- Layers added here:
--   1. public.is_current_user_suspended(): SECURITY DEFINER helper. Returns false for admins, for
--      anonymous callers and when no users row exists, so it can never lock out an admin or a normal user.
--   2. A RESTRICTIVE RLS policy on every RLS-enabled public table (and storage.objects) for the
--      "authenticated" role: suspended users get no rows and no writes. On public.users a suspended
--      user can still read their OWN row (so the app can see the flag and sign them out).
--   3. A trigger that bans/unbans the auth user (auth.users.banned_until) when is_suspended changes,
--      so sign-in and token refresh are refused too. Admins are never banned.
--
-- No data is deleted. Idempotent: safe to run more than once.
--
-- ROLLBACK (manual, only if needed):
--   DO $$ DECLARE r record; BEGIN
--     FOR r IN SELECT schemaname, tablename, policyname FROM pg_policies WHERE policyname LIKE 'suspended_block%' LOOP
--       EXECUTE format('DROP POLICY %I ON %I.%I', r.policyname, r.schemaname, r.tablename);
--     END LOOP; END $$;
--   DROP TRIGGER IF EXISTS sync_auth_ban_on_suspension ON public.users;
--   DROP FUNCTION IF EXISTS public.sync_auth_ban_on_suspension();
--   DROP FUNCTION IF EXISTS public.is_current_user_suspended();
--   UPDATE auth.users SET banned_until = NULL WHERE id::text IN (SELECT uid FROM public.users WHERE is_suspended);

CREATE OR REPLACE FUNCTION public.is_current_user_suspended()
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
  SELECT COALESCE((
    SELECT u.is_suspended = true AND COALESCE(u.is_admin, false) = false
    FROM public.users u
    WHERE u.uid = auth.uid()::text
  ), false);
$$;
REVOKE ALL ON FUNCTION public.is_current_user_suspended() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.is_current_user_suspended() TO authenticated;

-- 2. Restrictive policies.
DO $$
DECLARE r record;
BEGIN
  FOR r IN
    SELECT n.nspname AS schema_name, c.relname AS table_name
    FROM pg_class c
    JOIN pg_namespace n ON n.oid = c.relnamespace
    WHERE n.nspname = 'public' AND c.relkind IN ('r', 'p') AND c.relrowsecurity
      AND c.relname <> 'users'
  LOOP
    EXECUTE format('DROP POLICY IF EXISTS suspended_block ON %I.%I', r.schema_name, r.table_name);
    EXECUTE format(
      'CREATE POLICY suspended_block ON %I.%I AS RESTRICTIVE FOR ALL TO authenticated USING (NOT (SELECT public.is_current_user_suspended())) WITH CHECK (NOT (SELECT public.is_current_user_suspended()))',
      r.schema_name, r.table_name);
  END LOOP;
END $$;

-- public.users: suspended users may still read their own row (the app needs the flag), nothing else.
DROP POLICY IF EXISTS suspended_block_select ON public.users;
CREATE POLICY suspended_block_select ON public.users AS RESTRICTIVE FOR SELECT TO authenticated
  USING (uid = auth.uid()::text OR NOT (SELECT public.is_current_user_suspended()));
DROP POLICY IF EXISTS suspended_block_insert ON public.users;
CREATE POLICY suspended_block_insert ON public.users AS RESTRICTIVE FOR INSERT TO authenticated
  WITH CHECK (NOT (SELECT public.is_current_user_suspended()));
DROP POLICY IF EXISTS suspended_block_update ON public.users;
CREATE POLICY suspended_block_update ON public.users AS RESTRICTIVE FOR UPDATE TO authenticated
  USING (NOT (SELECT public.is_current_user_suspended())) WITH CHECK (NOT (SELECT public.is_current_user_suspended()));
DROP POLICY IF EXISTS suspended_block_delete ON public.users;
CREATE POLICY suspended_block_delete ON public.users AS RESTRICTIVE FOR DELETE TO authenticated
  USING (NOT (SELECT public.is_current_user_suspended()));

-- Storage (best effort: skipped with a notice if this role cannot manage storage policies).
DO $$
BEGIN
  EXECUTE 'DROP POLICY IF EXISTS suspended_block ON storage.objects';
  EXECUTE 'CREATE POLICY suspended_block ON storage.objects AS RESTRICTIVE FOR ALL TO authenticated USING (NOT (SELECT public.is_current_user_suspended())) WITH CHECK (NOT (SELECT public.is_current_user_suspended()))';
EXCEPTION WHEN OTHERS THEN
  RAISE NOTICE 'storage.objects suspension policy skipped: %', SQLERRM;
END $$;

-- 3. Ban / unban the auth user so sign-in and token refresh are refused.
CREATE OR REPLACE FUNCTION public.sync_auth_ban_on_suspension()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
BEGIN
  BEGIN
    IF NEW.is_suspended IS TRUE AND COALESCE(NEW.is_admin, false) = false THEN
      UPDATE auth.users SET banned_until = 'infinity' WHERE id::text = NEW.uid;
    ELSIF COALESCE(NEW.is_suspended, false) = false THEN
      UPDATE auth.users SET banned_until = NULL WHERE id::text = NEW.uid AND banned_until IS NOT NULL;
    END IF;
  EXCEPTION WHEN OTHERS THEN
    -- Never block the admin's suspend/restore action itself; RLS above still enforces the block.
    RAISE WARNING 'auth ban sync failed for %: %', NEW.uid, SQLERRM;
  END;
  RETURN NEW;
END;
$$;
REVOKE ALL ON FUNCTION public.sync_auth_ban_on_suspension() FROM PUBLIC, anon, authenticated;

DROP TRIGGER IF EXISTS sync_auth_ban_on_suspension ON public.users;
CREATE TRIGGER sync_auth_ban_on_suspension
  AFTER UPDATE OF is_suspended ON public.users
  FOR EACH ROW WHEN (OLD.is_suspended IS DISTINCT FROM NEW.is_suspended)
  EXECUTE FUNCTION public.sync_auth_ban_on_suspension();

-- Apply to accounts that are already suspended (non-admins only).
DO $$
BEGIN
  UPDATE auth.users a SET banned_until = 'infinity'
  FROM public.users u
  WHERE a.id::text = u.uid AND u.is_suspended IS TRUE AND COALESCE(u.is_admin, false) = false;
EXCEPTION WHEN OTHERS THEN
  RAISE NOTICE 'backfill of auth bans skipped: %', SQLERRM;
END $$;
