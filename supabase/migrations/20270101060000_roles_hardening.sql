-- Roles/security hardening (half-hour rotation 2027-01-01, server lane).
-- Verified against the latest tracked definitions in this repo; live-only
-- objects are handled defensively (policy sweep by shape, not by name).
--
-- Holes closed here:
--  1. Any admin could rewrite ANOTHER admin's row (premium/lifetime/founder,
--     badge, name, photo, custom_id, xp...): the protect trigger froze only
--     email/is_admin/is_suspended/category_id/created_at for admin actors,
--     and admin_update_user_subscription had no target check and no audit.
--     Now: an admin touching another admin's row changes nothing (trigger),
--     the subscription RPC refuses with a clear error, and every privileged
--     admin->member change is written to admin_user_change_audit.
--     Self-edits are unchanged, so the owner granting himself still works;
--     service_role (owner via SQL/Edge) is unchanged except the last-admin
--     guards below.
--  2. public.users was world-readable with every column (live permissive
--     SELECT USING(true), incl. email/phone/birthdate). Cross-user client
--     reads only ever need public profile fields, so they move to
--     get_public_profiles_by_ids (web updated in the same change, with a
--     direct-read fallback until this migration lands) and the table goes
--     back to self-or-admin, as the baseline's hardening section intended.
--  3. Suspension did not apply to admins (is_current_user_suspended and the
--     auth-ban sync both exempted them, current_user_is_admin ignored the
--     flag) and nothing stopped demoting/suspending the last admin.
--     Suspension now applies to admins too; the last active admin can be
--     neither demoted nor suspended, by anyone, service_role included.
--     Admins still cannot suspend/demote each other from a client session
--     (trigger); suspending an admin remains an owner/service-role action,
--     but once set it now actually bites. Member suspension from the admin
--     panel also starts working: it was silently frozen by the trigger for
--     every actor, so updateAdminUserSuspension never changed anything.
--  4. An institution manager could mint/demote/revoke other managers via
--     assign_institution_member / revoke_institution_member. Managers now
--     manage teachers only; manager-role changes need the institution
--     owner or a platform admin.
--  5. Classroom broadcast sender-name spoofing: notify_classroom_members
--     trusted p_sender_name, and the member-to-member quiz notice in
--     send_app_notification trusted it too. Sender names are now derived
--     from the actor's own profile row for non-privileged callers.
--  6. Suspended-token window: restrictive RLS does not run inside SECURITY
--     DEFINER functions. Closed for every admin-gated RPC (they all funnel
--     through current_user_is_admin, which now requires not-suspended) and
--     for the notification/institution functions redefined here. A blanket
--     guard inside every member RPC is deliberately NOT done in this file:
--     it needs a live census first (see report). The auth ban already stops
--     token refresh, so the remaining member-RPC window is one access-token
--     lifetime.
--  7. PUBLIC EXECUTE leftovers on SECURITY DEFINER functions: revoked where
--     an explicit anon/authenticated/service_role grant proves the intended
--     audience (nobody loses access). PUBLIC-only functions are left alone
--     and listed via NOTICE for the next census, because a member RPC
--     relying on PUBLIC would break if revoked blind.
--  8. Community *_for twins had no service_role grant although the mobile
--     Edge function calls them as service_role (fail-closed, app feature
--     broken). Granted.
--
-- Idempotent: CREATE OR REPLACE / DROP IF EXISTS / guarded sweeps.
-- Rollback: re-apply the previous definitions from 20261231220000 (protect
-- trigger), 20261226123500 (subscription RPC), 20261129140000 (suspension),
-- 20270101050000 (notifications), 20261129100000 + baseline (institution);
-- users policies: drop users_read_self_or_admin and recreate the permissive
-- read only if the owner explicitly wants the leak back. Audit rows are
-- kept either way.

-- ---------------------------------------------------------------------------
-- 1) Audit trail for privileged admin -> member changes.
-- ---------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.admin_user_change_audit (
  id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  actor_id text NOT NULL,
  target_id text NOT NULL,
  changed jsonb NOT NULL,
  created_at timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS admin_user_change_audit_target_idx
  ON public.admin_user_change_audit (target_id, created_at DESC);
ALTER TABLE public.admin_user_change_audit ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE public.admin_user_change_audit FROM PUBLIC, anon, authenticated;
GRANT ALL ON TABLE public.admin_user_change_audit TO service_role;

-- ---------------------------------------------------------------------------
-- 2) Who counts as admin / suspended. Suspension applies to admins too.
-- ---------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.current_user_is_admin()
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
  SELECT EXISTS (
    SELECT 1
    FROM public.users
    WHERE uid = auth.uid()::text
      AND is_admin IS TRUE
      AND COALESCE(is_suspended, false) = false
  );
$$;
REVOKE ALL ON FUNCTION public.current_user_is_admin() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.current_user_is_admin() TO authenticated;

CREATE OR REPLACE FUNCTION public.is_current_user_suspended()
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
  SELECT COALESCE((
    SELECT u.is_suspended = true
    FROM public.users u
    WHERE u.uid = auth.uid()::text
  ), false);
$$;
REVOKE ALL ON FUNCTION public.is_current_user_suspended() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.is_current_user_suspended() TO authenticated;

-- Ban sync: a suspended admin is banned like anyone else. Fires only when
-- is_suspended actually changes; no backfill, so no existing account is
-- touched by applying this file.
CREATE OR REPLACE FUNCTION public.sync_auth_ban_on_suspension()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
BEGIN
  BEGIN
    IF NEW.is_suspended IS TRUE THEN
      UPDATE auth.users SET banned_until = 'infinity' WHERE id::text = NEW.uid;
    ELSIF COALESCE(NEW.is_suspended, false) = false THEN
      UPDATE auth.users SET banned_until = NULL WHERE id::text = NEW.uid AND banned_until IS NOT NULL;
    END IF;
  EXCEPTION WHEN OTHERS THEN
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

-- ---------------------------------------------------------------------------
-- 3) Protect trigger: other-admin rows are untouchable from a client
--    session, member suspension by an admin works, privileged admin edits
--    are audited, last-admin guards bind every actor. Everything else is
--    verbatim from 20261231220000.
-- ---------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.protect_privileged_user_columns()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
DECLARE
  v_is_admin BOOLEAN;
  v_is_service_role BOOLEAN;
  v_badge_update_allowed BOOLEAN;
  v_subscription_update_allowed BOOLEAN;
  v_progression_update_allowed BOOLEAN;
  v_auth_uid TEXT;
  v_auth_email TEXT;
  v_changed JSONB := '{}'::jsonb;
  v_col TEXT;
BEGIN
  -- Last-admin guards bind every actor, service_role included: the platform
  -- must never be left with no active admin by a single update.
  IF TG_OP = 'UPDATE' AND COALESCE(OLD.is_admin, FALSE) THEN
    IF NOT COALESCE(NEW.is_admin, FALSE)
       AND NOT EXISTS (SELECT 1 FROM public.users WHERE uid <> OLD.uid AND is_admin = true) THEN
      RAISE EXCEPTION 'Cannot demote the last admin' USING ERRCODE = '42501';
    END IF;
    IF COALESCE(NEW.is_suspended, FALSE) AND NOT COALESCE(OLD.is_suspended, FALSE)
       AND NOT EXISTS (SELECT 1 FROM public.users
                        WHERE uid <> OLD.uid AND is_admin = true
                          AND COALESCE(is_suspended, FALSE) = FALSE) THEN
      RAISE EXCEPTION 'Cannot suspend the last active admin' USING ERRCODE = '42501';
    END IF;
  END IF;

  v_is_service_role := (auth.jwt() ->> 'role') = 'service_role';
  v_auth_uid := auth.uid()::TEXT;
  IF v_is_service_role OR v_auth_uid IS NULL THEN RETURN NEW; END IF;

  IF TG_OP = 'INSERT' THEN
    IF NEW.uid IS DISTINCT FROM v_auth_uid THEN RAISE EXCEPTION 'Users may only create their own profile'; END IF;
    SELECT email INTO v_auth_email FROM auth.users WHERE id::TEXT = v_auth_uid;
    NEW.email := v_auth_email;
    NEW.is_premium := FALSE; NEW.plan_id := NULL; NEW.plan_name := 'Free';
    NEW.is_lifetime := FALSE; NEW.is_founder := FALSE; NEW.is_suspended := FALSE;
    NEW.is_admin := FALSE; NEW.category_id := NULL; NEW.renewal_date := NULL;
    NEW.premium_until := NULL; NEW.xp := 0; NEW.level := 1;
    NEW.badge_tier := 'none'; NEW.name_color := 'default';
    NEW.badge_symbol := ''; NEW.badge_color := ''; NEW.active_frame_id := NULL;
    NEW.active_verification_badge_id := NULL;
    NEW.active_quiz_frame_id := NULL;
    NEW.verification_badge_granted_by_admin := FALSE;
    RETURN NEW;
  END IF;

  -- A suspended admin is not an admin actor.
  SELECT is_admin AND NOT COALESCE(is_suspended, FALSE)
    INTO v_is_admin FROM public.users WHERE uid = v_auth_uid;

  -- Another admin's row is untouchable from a client session: every column
  -- reverts, only the updated_at bump survives. jsonb round-trip covers
  -- columns added later without naming them here.
  IF COALESCE(v_is_admin, FALSE) AND COALESCE(OLD.is_admin, FALSE)
     AND OLD.uid <> v_auth_uid THEN
    NEW := jsonb_populate_record(NEW, to_jsonb(OLD) || jsonb_build_object('updated_at', NEW.updated_at));
    RETURN NEW;
  END IF;

  NEW.email := OLD.email;
  NEW.is_admin := OLD.is_admin;
  NEW.category_id := OLD.category_id;
  NEW.created_at := OLD.created_at;
  -- Suspension: an admin may suspend/restore a member (this was frozen for
  -- everyone before, so the admin panel silently did nothing). Nobody
  -- suspends themself or, per the freeze above, another admin.
  IF NOT (COALESCE(v_is_admin, FALSE) AND OLD.uid <> v_auth_uid) THEN
    NEW.is_suspended := OLD.is_suspended;
  END IF;

  v_subscription_update_allowed := COALESCE(current_setting('app.allow_subscription_update',TRUE),'') = 'on';
  v_progression_update_allowed := COALESCE(current_setting('app.allow_progression_update',TRUE),'') = 'on';

  IF NOT COALESCE(v_is_admin,FALSE) THEN
    IF NOT v_progression_update_allowed THEN
      NEW.xp := OLD.xp;
      NEW.level := OLD.level;
    END IF;
    IF NOT v_subscription_update_allowed THEN
      NEW.is_premium := OLD.is_premium;
      NEW.plan_id := OLD.plan_id;
      NEW.plan_name := OLD.plan_name;
      NEW.is_lifetime := OLD.is_lifetime;
      NEW.is_founder := OLD.is_founder;
      NEW.renewal_date := OLD.renewal_date;
      NEW.premium_until := OLD.premium_until;
    END IF;
    NEW.verification_badge_granted_by_admin := OLD.verification_badge_granted_by_admin;
  END IF;

  v_badge_update_allowed := COALESCE(current_setting('app.allow_badge_update',TRUE),'') = 'on';
  IF NOT v_badge_update_allowed THEN
    NEW.badge_tier := OLD.badge_tier;
    NEW.name_color := OLD.name_color;
    NEW.badge_color := OLD.badge_color;
    NEW.badge_symbol := OLD.badge_symbol;
    IF NOT COALESCE(v_is_admin,FALSE) THEN
      NEW.active_verification_badge_id := OLD.active_verification_badge_id;
    END IF;
  END IF;

  -- Audit privileged admin -> member changes (subscription RPC, suspension,
  -- badge grants, premium approvals all pass through here).
  IF COALESCE(v_is_admin, FALSE) AND OLD.uid <> v_auth_uid THEN
    FOREACH v_col IN ARRAY ARRAY[
      'is_premium','plan_id','plan_name','is_lifetime','is_founder',
      'renewal_date','premium_until','is_suspended','category_id',
      'xp','level','badge_tier','name_color','badge_symbol','badge_color',
      'active_verification_badge_id','verification_badge_granted_by_admin',
      'name','photo_url','custom_id'
    ] LOOP
      IF (to_jsonb(OLD) -> v_col) IS DISTINCT FROM (to_jsonb(NEW) -> v_col) THEN
        v_changed := v_changed || jsonb_build_object(
          v_col, jsonb_build_object('old', to_jsonb(OLD) -> v_col, 'new', to_jsonb(NEW) -> v_col));
      END IF;
    END LOOP;
    IF v_changed <> '{}'::jsonb THEN
      INSERT INTO public.admin_user_change_audit (actor_id, target_id, changed)
      VALUES (v_auth_uid, OLD.uid, v_changed);
    END IF;
  END IF;

  RETURN NEW;
END;
$$;

-- ---------------------------------------------------------------------------
-- 4) Subscription RPC: refuse another admin as target (clear error instead
--    of the trigger's silent freeze). Body otherwise verbatim from
--    20261226123500; the audit row comes from the trigger above.
-- ---------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.admin_update_user_subscription(p_user_id text, p_is_premium boolean, p_plan_name text, p_plan_id text DEFAULT NULL::text, p_is_lifetime boolean DEFAULT false, p_is_founder boolean DEFAULT false, p_renewal_date timestamp with time zone DEFAULT NULL::timestamp with time zone)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE v_renewal TIMESTAMPTZ;
BEGIN
  IF NOT public.current_user_is_admin() THEN RAISE EXCEPTION 'Admin access required'; END IF;
  IF p_user_id IS NULL OR length(trim(p_user_id))=0 THEN RAISE EXCEPTION 'Invalid user id'; END IF;
  IF p_user_id <> auth.uid()::text AND EXISTS (
    SELECT 1 FROM public.users WHERE uid = p_user_id AND is_admin = true
  ) THEN
    RAISE EXCEPTION 'Admin accounts cannot be changed by another admin' USING ERRCODE = '42501';
  END IF;
  v_renewal:=CASE WHEN NOT COALESCE(p_is_premium,false) OR COALESCE(p_is_lifetime,false) OR COALESCE(p_is_founder,false) THEN NULL WHEN p_renewal_date IS NOT NULL THEN p_renewal_date ELSE greatest(coalesce((SELECT u.renewal_date FROM public.users u WHERE u.uid = p_user_id), now()), now()) + interval '30 days' END;
  UPDATE public.users SET is_premium=COALESCE(p_is_premium,false),plan_name=CASE WHEN COALESCE(p_is_premium,false) THEN COALESCE(NULLIF(trim(p_plan_name),''),'Premium') ELSE 'Free' END,plan_id=CASE WHEN COALESCE(p_is_premium,false) THEN NULLIF(trim(p_plan_id),'') ELSE NULL END,is_lifetime=COALESCE(p_is_lifetime,false) AND COALESCE(p_is_premium,false),is_founder=COALESCE(p_is_founder,false) AND COALESCE(p_is_premium,false),renewal_date=v_renewal,premium_until=v_renewal,updated_at=now() WHERE uid=p_user_id;
  IF NOT FOUND THEN RAISE EXCEPTION 'User not found'; END IF;
  RETURN jsonb_build_object('user_id',p_user_id,'is_premium',COALESCE(p_is_premium,false),'renewal_date',v_renewal,'is_lifetime',COALESCE(p_is_lifetime,false),'is_founder',COALESCE(p_is_founder,false));
END;
$function$;
REVOKE ALL ON FUNCTION public.admin_update_user_subscription(text, boolean, text, text, boolean, boolean, timestamptz) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.admin_update_user_subscription(text, boolean, text, text, boolean, boolean, timestamptz) TO authenticated;

-- ---------------------------------------------------------------------------
-- 5) users table: public profile fields via RPC, table self-or-admin.
--    Public set mirrors get_public_profiles plus frame_photo_pan and the
--    membership dates the profile card already reads for other members.
--    Never email/phone/birthdate/gender/is_admin/is_suspended/category_id.
-- ---------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.get_public_profiles_by_ids(p_ids text[])
RETURNS TABLE(
  uid text, custom_id text, name text, photo_url text, bio text,
  location text, cover_url text, is_premium boolean, plan_name text,
  renewal_date timestamptz, is_lifetime boolean, is_founder boolean,
  badge_tier text, name_color text, badge_symbol text, badge_color text,
  active_frame_id text, active_quiz_frame_id text, frame_photo_pan jsonb,
  xp integer, created_at timestamptz
)
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
  SELECT u.uid, u.custom_id, u.name, u.photo_url, u.bio,
         u.location, u.cover_url, u.is_premium, u.plan_name,
         u.renewal_date, u.is_lifetime, u.is_founder,
         u.badge_tier, u.name_color, u.badge_symbol, u.badge_color,
         u.active_frame_id, u.active_quiz_frame_id, u.frame_photo_pan,
         COALESCE(u.xp, 0)::integer, u.created_at
  FROM public.users u
  WHERE u.uid = ANY (COALESCE(p_ids, ARRAY[]::text[]))
     OR u.custom_id = ANY (COALESCE(p_ids, ARRAY[]::text[]))
  LIMIT 100;
$$;
REVOKE ALL ON FUNCTION public.get_public_profiles_by_ids(text[]) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.get_public_profiles_by_ids(text[]) TO anon, authenticated, service_role;

-- Drop any permissive always-true policy on users, whatever it is named
-- live (users_read_own USING(true) at audit time), for read/write/delete.
-- Restrictive suspension policies are untouched.
DO $$
DECLARE r record;
BEGIN
  FOR r IN
    SELECT policyname, cmd FROM pg_policies
    WHERE schemaname = 'public' AND tablename = 'users'
      AND permissive = 'PERMISSIVE'
      AND cmd IN ('SELECT', 'UPDATE', 'DELETE', 'ALL')
      AND (qual = 'true' OR qual IS NULL)
  LOOP
    EXECUTE format('DROP POLICY IF EXISTS %I ON public.users', r.policyname);
    RAISE NOTICE 'dropped permissive users policy % (%)', r.policyname, r.cmd;
  END LOOP;
END $$;

DROP POLICY IF EXISTS users_read_self_or_admin ON public.users;
CREATE POLICY users_read_self_or_admin
  ON public.users FOR SELECT TO authenticated
  USING ((auth.uid()::text = uid) OR public.current_user_is_admin());
DROP POLICY IF EXISTS users_insert_self ON public.users;
CREATE POLICY users_insert_self
  ON public.users FOR INSERT TO authenticated
  WITH CHECK (auth.uid()::text = uid);
DROP POLICY IF EXISTS users_update_self_or_admin ON public.users;
CREATE POLICY users_update_self_or_admin
  ON public.users FOR UPDATE TO authenticated
  USING ((auth.uid()::text = uid) OR public.current_user_is_admin())
  WITH CHECK ((auth.uid()::text = uid) OR public.current_user_is_admin());

REVOKE ALL ON TABLE public.users FROM PUBLIC, anon;
GRANT SELECT, INSERT, UPDATE ON TABLE public.users TO authenticated;

-- ---------------------------------------------------------------------------
-- 6) Institution managers manage teachers only. Bodies from 20261129100000
--    (assign) and the baseline (revoke), plus the owner/admin gate for
--    manager-role changes and a suspension check.
-- ---------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.assign_institution_member(
    p_institution_id UUID,
    p_member_email TEXT,
    p_role TEXT DEFAULT 'teacher'
)
RETURNS TABLE(user_id TEXT, member_role TEXT, seat_limit INTEGER, active_seats INTEGER)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
#variable_conflict use_column
DECLARE
    v_target_user_id TEXT;
    v_seat_limit INTEGER;
    v_active_seats INTEGER;
    v_existing_role TEXT;
    v_actor_is_owner BOOLEAN;
BEGIN
    IF public.is_current_user_suspended() THEN
        RAISE EXCEPTION 'غير مصرح بإدارة مقاعد المؤسسة' USING ERRCODE = '42501';
    END IF;
    IF NOT is_institution_manager(p_institution_id) THEN
        RAISE EXCEPTION 'غير مصرح بإدارة مقاعد المؤسسة';
    END IF;

    IF p_role NOT IN ('manager', 'teacher') THEN
        RAISE EXCEPTION 'الدور المطلوب غير صالح';
    END IF;

    SELECT u.uid INTO v_target_user_id
    FROM users u
    WHERE lower(u.email) = lower(trim(COALESCE(p_member_email, '')))
    LIMIT 1;

    IF v_target_user_id IS NULL THEN
        RAISE EXCEPTION 'هذا البريد غير مسجل في QuizSpace بعد';
    END IF;

    SELECT i.seat_limit INTO v_seat_limit
    FROM institutions i
    WHERE i.id = p_institution_id AND i.status = 'active';

    IF v_seat_limit IS NULL THEN
        RAISE EXCEPTION 'المؤسسة غير نشطة';
    END IF;

    SELECT role INTO v_existing_role
    FROM institution_members
    WHERE institution_id = p_institution_id
      AND user_id = v_target_user_id
      AND status = 'active';

    -- Minting or demoting a manager is the owner's (or a platform admin's)
    -- call, never another manager's.
    v_actor_is_owner := public.current_user_is_admin()
      OR EXISTS (SELECT 1 FROM institutions i
                  WHERE i.id = p_institution_id AND i.owner_id = auth.uid()::text)
      OR EXISTS (SELECT 1 FROM institution_members m
                  WHERE m.institution_id = p_institution_id
                    AND m.user_id = auth.uid()::text
                    AND m.status = 'active' AND m.role = 'owner');
    IF NOT v_actor_is_owner AND (p_role = 'manager' OR v_existing_role = 'manager') THEN
        RAISE EXCEPTION 'تعيين المديرين أو تغيير دورهم من صلاحية مالك المؤسسة فقط'
          USING ERRCODE = '42501';
    END IF;

    SELECT count(*)::INTEGER INTO v_active_seats
    FROM institution_members m
    WHERE m.institution_id = p_institution_id AND m.status = 'active';

    IF v_existing_role IS NOT NULL THEN
        IF v_existing_role = 'owner' THEN
            RETURN QUERY SELECT v_target_user_id, v_existing_role, v_seat_limit, v_active_seats;
            RETURN;
        END IF;

        UPDATE institution_members
        SET role = p_role, added_by = auth.uid()::text
        WHERE institution_id = p_institution_id AND user_id = v_target_user_id;

        INSERT INTO institution_audit_log (institution_id, actor_id, action, target_user_id, metadata)
        VALUES (p_institution_id, auth.uid()::text, 'member_role_changed', v_target_user_id, jsonb_build_object('role', p_role));

        RETURN QUERY SELECT v_target_user_id, p_role, v_seat_limit, v_active_seats;
        RETURN;
    END IF;

    IF v_active_seats >= v_seat_limit THEN
        RAISE EXCEPTION 'اكتمل عدد المقاعد المتاحة في المؤسسة';
    END IF;

    INSERT INTO institution_members (institution_id, user_id, role, status, added_by)
    VALUES (p_institution_id, v_target_user_id, p_role, 'active', auth.uid()::text)
    ON CONFLICT (institution_id, user_id)
    DO UPDATE SET role = EXCLUDED.role, status = 'active', added_by = EXCLUDED.added_by;

    INSERT INTO institution_audit_log (institution_id, actor_id, action, target_user_id, metadata)
    VALUES (p_institution_id, auth.uid()::text, 'seat_assigned', v_target_user_id, jsonb_build_object('role', p_role));

    RETURN QUERY SELECT v_target_user_id, p_role, v_seat_limit, v_active_seats + 1;
END;
$$;
REVOKE ALL ON FUNCTION public.assign_institution_member(uuid, text, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.assign_institution_member(uuid, text, text) TO authenticated;

CREATE OR REPLACE FUNCTION public.revoke_institution_member(
    p_institution_id UUID,
    p_member_user_id TEXT
)
RETURNS VOID
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
    v_role TEXT;
    v_actor_is_owner BOOLEAN;
BEGIN
    IF public.is_current_user_suspended() THEN
        RAISE EXCEPTION 'غير مصرح بإدارة مقاعد المؤسسة' USING ERRCODE = '42501';
    END IF;
    IF NOT is_institution_manager(p_institution_id) THEN
        RAISE EXCEPTION 'غير مصرح بإدارة مقاعد المؤسسة';
    END IF;

    SELECT role INTO v_role
    FROM institution_members
    WHERE institution_id = p_institution_id AND user_id = p_member_user_id AND status = 'active';

    IF v_role IS NULL THEN
        RAISE EXCEPTION 'هذا العضو لا يشغل مقعداً نشطاً';
    END IF;

    IF v_role = 'owner' THEN
        RAISE EXCEPTION 'لا يمكن إزالة مالك المؤسسة';
    END IF;

    v_actor_is_owner := public.current_user_is_admin()
      OR EXISTS (SELECT 1 FROM institutions i
                  WHERE i.id = p_institution_id AND i.owner_id = auth.uid()::text)
      OR EXISTS (SELECT 1 FROM institution_members m
                  WHERE m.institution_id = p_institution_id
                    AND m.user_id = auth.uid()::text
                    AND m.status = 'active' AND m.role = 'owner');
    IF v_role = 'manager' AND NOT v_actor_is_owner THEN
        RAISE EXCEPTION 'إزالة مدير من صلاحية مالك المؤسسة فقط' USING ERRCODE = '42501';
    END IF;

    UPDATE institution_members
    SET status = 'revoked'
    WHERE institution_id = p_institution_id AND user_id = p_member_user_id;

    INSERT INTO institution_audit_log (institution_id, actor_id, action, target_user_id)
    VALUES (p_institution_id, auth.uid()::text, 'seat_revoked', p_member_user_id);
END;
$$;
REVOKE ALL ON FUNCTION public.revoke_institution_member(uuid, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.revoke_institution_member(uuid, text) TO authenticated;

-- ---------------------------------------------------------------------------
-- 7) Sender names are derived, never trusted, for non-privileged callers.
--    Bodies from 20270101050000 plus sender derivation + suspension check.
-- ---------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.send_app_notification(
  p_user_id text, p_type text, p_title text, p_body text,
  p_sender_name text DEFAULT 'QuizSpace'::text)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
  v_id text;
  v_actor text := auth.uid()::text;
  v_role text := coalesce(auth.jwt() ->> 'role', '');
  v_type text := lower(coalesce(nullif(trim(p_type), ''), 'system'));
  v_internal boolean := coalesce(current_setting('app.internal_notification', true), '') = 'on';
  v_privileged boolean;
  v_recent integer;
  v_sender_name text;
BEGIN
  IF p_user_id IS NULL OR length(trim(p_user_id)) = 0
     OR p_title IS NULL OR char_length(trim(p_title)) NOT BETWEEN 1 AND 200
     OR char_length(coalesce(p_body, '')) > 2000 THEN
    RETURN jsonb_build_object('success', false, 'error', 'Invalid notification');
  END IF;
  IF v_type NOT IN ('info','community','system','promotion','lesson','weekly_task',
                    'direct_message','quiz','reward','subscription','admin_alert','security') THEN
    RETURN jsonb_build_object('success', false, 'error', 'Invalid notification type');
  END IF;

  v_privileged := v_role = 'service_role' OR public.current_user_is_admin();
  IF NOT v_privileged AND NOT v_internal THEN
    IF v_actor IS NULL THEN
      RETURN jsonb_build_object('success', false, 'error', 'Authentication is required');
    END IF;
    IF public.is_current_user_suspended() THEN
      RETURN jsonb_build_object('success', false, 'error', 'Not authorized');
    END IF;
    IF p_user_id <> v_actor THEN
      IF v_type <> 'quiz' THEN
        RETURN jsonb_build_object('success', false, 'error', 'Not authorized');
      END IF;
      IF NOT EXISTS (
        SELECT 1 FROM public.completions c
        JOIN public.quizzes q ON q.id = c.quiz_id
        WHERE c.taker_id = v_actor AND q.creator_id = p_user_id
          AND c.created_at > now() - interval '15 minutes'
      ) THEN
        RETURN jsonb_build_object('success', false, 'error', 'Not authorized');
      END IF;
      SELECT count(*) INTO v_recent FROM public.notification_send_attempts
       WHERE actor_id = v_actor AND kind = 'quiz' AND created_at > now() - interval '1 hour';
      IF v_recent >= 30 THEN
        RETURN jsonb_build_object('success', false, 'error', 'notification_rate_limited');
      END IF;
      SELECT count(*) INTO v_recent FROM public.notification_send_attempts
       WHERE actor_id = v_actor AND target_id = p_user_id AND kind = 'quiz'
         AND created_at > now() - interval '1 hour';
      IF v_recent >= 5 THEN
        RETURN jsonb_build_object('success', false, 'error', 'notification_rate_limited');
      END IF;
      INSERT INTO public.notification_send_attempts (actor_id, target_id, kind)
      VALUES (v_actor, p_user_id, 'quiz');
    ELSIF v_type IN ('security','admin_alert','promotion','system','subscription','reward') THEN
      RETURN jsonb_build_object('success', false, 'error', 'Not authorized');
    END IF;
  END IF;

  -- A member's sender name is their own profile name, whatever they sent.
  -- Admin/service/internal callers keep the name they passed (the classroom
  -- fan-out passes the already-derived actor name).
  IF v_privileged OR v_internal THEN
    v_sender_name := left(coalesce(nullif(trim(p_sender_name), ''), 'QuizSpace'), 120);
  ELSE
    SELECT left(coalesce(nullif(trim(u.name), ''), 'QuizSpace'), 120)
      INTO v_sender_name FROM public.users u WHERE u.uid = v_actor;
    v_sender_name := coalesce(v_sender_name, 'QuizSpace');
  END IF;

  v_id := 'notif-' || gen_random_uuid()::text;
  INSERT INTO public.notifications (id, user_id, type, title, body, sender_name, is_read, created_at)
  VALUES (v_id, p_user_id, v_type, trim(p_title), coalesce(trim(p_body), ''),
          v_sender_name, false, now());
  RETURN jsonb_build_object('success', true, 'id', v_id);
END;
$function$;
REVOKE ALL ON FUNCTION public.send_app_notification(text, text, text, text, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.send_app_notification(text, text, text, text, text) TO authenticated, service_role;

CREATE OR REPLACE FUNCTION public.notify_classroom_members(
  p_class_id text, p_sender_id text DEFAULT NULL::text,
  p_type text DEFAULT 'classroom'::text,
  p_title text DEFAULT 'إشعار جديد من الفصل'::text,
  p_body text DEFAULT ''::text, p_sender_name text DEFAULT 'فصلك الدراسي'::text)
RETURNS integer
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
DECLARE
  v_rec record;
  v_count integer := 0;
  v_actor text := auth.uid()::text;
  v_owner text;
  v_is_member boolean := false;
  v_type text;
  v_recent integer;
  v_sender_name text;
BEGIN
  IF v_actor IS NULL OR public.is_current_user_suspended() THEN
    RAISE EXCEPTION 'Not authorized' USING ERRCODE = '42501';
  END IF;
  IF p_title IS NULL OR char_length(trim(p_title)) NOT BETWEEN 1 AND 200
     OR char_length(coalesce(p_body, '')) > 2000 THEN
    RAISE EXCEPTION 'Invalid notification';
  END IF;
  SELECT c.created_by INTO v_owner FROM public.classrooms c WHERE c.id = p_class_id;
  IF v_owner IS NULL THEN
    RAISE EXCEPTION 'Classroom not found' USING ERRCODE = 'P0002';
  END IF;
  SELECT EXISTS (SELECT 1 FROM public.classroom_students s
                  WHERE s.class_id = p_class_id AND s.student_id = v_actor) INTO v_is_member;
  IF NOT (v_owner = v_actor OR v_is_member OR public.current_user_is_admin()) THEN
    RAISE EXCEPTION 'Not authorized for this classroom' USING ERRCODE = '42501';
  END IF;
  IF NOT public.current_user_is_admin() THEN
    SELECT count(*) INTO v_recent FROM public.notification_send_attempts
     WHERE actor_id = v_actor AND kind = 'classroom' AND created_at > now() - interval '1 hour';
    IF v_recent >= 10 THEN
      RAISE EXCEPTION 'notification_rate_limited';
    END IF;
    INSERT INTO public.notification_send_attempts (actor_id, target_id, kind)
    VALUES (v_actor, p_class_id, 'classroom');
  END IF;
  v_type := lower(coalesce(nullif(trim(p_type), ''), 'community'));
  IF v_type NOT IN ('info','community','lesson') THEN
    v_type := 'community';
  END IF;
  -- p_sender_id / p_sender_name are ignored: the sender is the actor.
  SELECT left(coalesce(nullif(trim(u.name), ''), 'فصلك الدراسي'), 120)
    INTO v_sender_name FROM public.users u WHERE u.uid = v_actor;
  v_sender_name := coalesce(v_sender_name, 'فصلك الدراسي');
  PERFORM set_config('app.internal_notification', 'on', true);
  FOR v_rec IN
    SELECT DISTINCT s.student_id FROM public.classroom_students s
     WHERE s.class_id = p_class_id AND s.student_id <> v_actor
  LOOP
    IF v_rec.student_id IS NOT NULL AND length(trim(v_rec.student_id)) > 0 THEN
      PERFORM public.send_app_notification(v_rec.student_id, v_type, p_title, p_body,
                                           v_sender_name);
      v_count := v_count + 1;
    END IF;
  END LOOP;
  IF v_owner <> v_actor THEN
    PERFORM public.send_app_notification(v_owner, v_type, p_title, p_body,
                                         v_sender_name);
    v_count := v_count + 1;
  END IF;
  PERFORM set_config('app.internal_notification', '', true);
  RETURN v_count;
END;
$function$;
REVOKE ALL ON FUNCTION public.notify_classroom_members(text, text, text, text, text, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.notify_classroom_members(text, text, text, text, text, text) TO authenticated;

-- ---------------------------------------------------------------------------
-- 8) Community *_for twins: the mobile Edge function calls them as
--    service_role; grant what the revoke-only definitions forgot.
-- ---------------------------------------------------------------------------
GRANT EXECUTE ON FUNCTION public.update_community_post_for(text, text, text) TO service_role;
GRANT EXECUTE ON FUNCTION public.delete_community_post_for(text, text) TO service_role;
GRANT EXECUTE ON FUNCTION public.toggle_post_reaction_for(text, text, text) TO service_role;
GRANT EXECUTE ON FUNCTION public.toggle_post_like_for(text, text) TO service_role;
GRANT EXECUTE ON FUNCTION public.delete_own_direct_message_for(text, text) TO service_role;

-- ---------------------------------------------------------------------------
-- 9) PUBLIC EXECUTE sweep on SECURITY DEFINER functions, only where an
--    explicit grant already names the intended audience. PUBLIC-only
--    leftovers are reported, not revoked blind.
-- ---------------------------------------------------------------------------
DO $$
DECLARE
  r record;
  v_revoked integer := 0;
  v_left text[] := ARRAY[]::text[];
BEGIN
  FOR r IN
    SELECT p.oid, p.proname,
           pg_get_function_identity_arguments(p.oid) AS args,
           EXISTS (SELECT 1 FROM aclexplode(p.proacl) a
                    WHERE a.privilege_type = 'EXECUTE'
                      AND a.grantee IN (SELECT oid FROM pg_roles
                                         WHERE rolname IN ('anon', 'authenticated', 'service_role')))
             AS has_explicit
    FROM pg_proc p
    JOIN pg_namespace n ON n.oid = p.pronamespace
    WHERE n.nspname = 'public' AND p.prosecdef
      AND (p.proacl IS NULL  -- default ACL: PUBLIC execute, nothing explicit
           OR EXISTS (SELECT 1 FROM aclexplode(p.proacl) a
                       WHERE a.privilege_type = 'EXECUTE' AND a.grantee = 0))
  LOOP
    IF r.has_explicit THEN
      EXECUTE format('REVOKE EXECUTE ON FUNCTION public.%I(%s) FROM PUBLIC', r.proname, r.args);
      v_revoked := v_revoked + 1;
    ELSE
      v_left := v_left || (r.proname || '(' || r.args || ')');
    END IF;
  END LOOP;
  RAISE NOTICE 'PUBLIC execute revoked on % definer functions with explicit grants', v_revoked;
  RAISE NOTICE 'PUBLIC-only definer functions left for census: %', array_to_string(v_left, ', ');
END $$;

-- ---------------------------------------------------------------------------
-- 10) Behaviour test, fully rolled back: fake admins/member in a
--     subtransaction, real accounts untouched. Fails the apply loud if the
--     trigger does not behave. (pg_net queueing is transactional, so the
--     premium-activation notice for the fake member rolls back too.)
-- ---------------------------------------------------------------------------
DO $$
DECLARE
  v_a CONSTANT text := '00000000-0000-4000-8000-0000000000a1';
  v_b CONSTANT text := '00000000-0000-4000-8000-0000000000b2';
  v_m CONSTANT text := '00000000-0000-4000-8000-0000000000c3';
  v_row public.users%ROWTYPE;
BEGIN
  BEGIN
    INSERT INTO public.users (uid, name, email, is_admin) VALUES
      (v_a, 'Roles Test Admin A', 'roles-a@example.invalid', true),
      (v_b, 'Roles Test Admin B', 'roles-b@example.invalid', true),
      (v_m, 'Roles Test Member', 'roles-m@example.invalid', false);

    PERFORM set_config('request.jwt.claims',
      jsonb_build_object('sub', v_a, 'role', 'authenticated')::text, true);
    PERFORM set_config('request.jwt.claim.sub', v_a, true);

    -- Admin A cannot rewrite admin B.
    UPDATE public.users
       SET is_premium = true, is_lifetime = true, name = 'hacked',
           custom_id = 'hacked-handle', xp = 999999
     WHERE uid = v_b;
    SELECT * INTO v_row FROM public.users WHERE uid = v_b;
    IF v_row.is_premium OR v_row.is_lifetime OR v_row.name = 'hacked'
       OR v_row.custom_id IS NOT NULL OR v_row.xp = 999999 THEN
      RAISE EXCEPTION 'roles test: admin rewrote another admin';
    END IF;

    -- Admin A can suspend and grant a member, and both are audited.
    UPDATE public.users SET is_suspended = true WHERE uid = v_m;
    UPDATE public.users SET is_premium = true, plan_name = 'Premium' WHERE uid = v_m;
    SELECT * INTO v_row FROM public.users WHERE uid = v_m;
    IF NOT v_row.is_suspended OR NOT v_row.is_premium THEN
      RAISE EXCEPTION 'roles test: admin member edit did not apply';
    END IF;
    IF (SELECT count(*) FROM public.admin_user_change_audit
         WHERE actor_id = v_a AND target_id = v_m) < 2 THEN
      RAISE EXCEPTION 'roles test: admin member edits were not audited';
    END IF;

    -- The subscription RPC refuses an admin target.
    BEGIN
      PERFORM public.admin_update_user_subscription(v_b, true, 'Premium');
      RAISE EXCEPTION 'roles test: subscription RPC accepted admin target';
    EXCEPTION WHEN insufficient_privilege THEN
      NULL; -- expected 42501
    END;

    RAISE EXCEPTION 'roles-test-rollback';
  EXCEPTION WHEN raise_exception THEN
    IF SQLERRM <> 'roles-test-rollback' THEN RAISE; END IF;
  END;

  IF EXISTS (SELECT 1 FROM public.users WHERE uid IN (v_a, v_b, v_m)) THEN
    RAISE EXCEPTION 'roles test: fake rows survived rollback';
  END IF;
  -- Structural: no permissive always-true policy left on users.
  IF EXISTS (SELECT 1 FROM pg_policies
              WHERE schemaname = 'public' AND tablename = 'users'
                AND permissive = 'PERMISSIVE' AND cmd IN ('SELECT','UPDATE','DELETE','ALL')
                AND (qual = 'true' OR qual IS NULL)) THEN
    RAISE EXCEPTION 'roles test: permissive users policy remains';
  END IF;
END $$;

NOTIFY pgrst, 'reload schema';
