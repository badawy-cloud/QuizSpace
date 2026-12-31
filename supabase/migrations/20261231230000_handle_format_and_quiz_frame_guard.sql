-- Task B (31 Dec 2026, Youssef full manager/developer authority):
-- 1) active_quiz_frame_id guard, codified. The live database already had
--    activate/deactivate_reward_quiz_frame + users_verify_active_quiz_frame
--    (verified by census 31 Dec: direct updates refused unless the RPC set
--    app.quizspace_allow_quiz_frame_update; aurora/cyber/crystal need an
--    active membership, electric/solar are store items needing owned
--    inventory or an included-frame claim). None of it was in any migration,
--    so a rebuild from this repo would have reopened the hole: a member
--    setting a premium quiz-card frame by direct update. Bodies below are
--    the live ones verbatim, with one tightening: owned inventory must not
--    be expired (the profile-frame rule already required that).
--    Plus _for wrappers so the app (Firebase token, no Supabase session)
--    equips through the same rule via the session Edge function, exactly
--    like activate_reward_frame_for.
-- 2) custom_id format, enforced server-side on CHANGE only. Census 31 Dec:
--    64 users, 5 handles set (+1 empty string), 4 match ^[a-z0-9_]{3,24}$,
--    1 is a 2-character legacy handle, 1 is the reserved word 'cosmo'
--    already in use. A CHECK constraint would fail on those rows and a
--    blanket trigger would break their owners' unrelated profile saves, so
--    the trigger validates only when the value actually changes (or on
--    insert): existing handles keep working untouched, every new or changed
--    handle must match the app/Edge alphabet (3-24 lowercase letters,
--    digits, _) and must not be a reserved platform word. Admins and the
--    service role may still assign a reserved word (support grants); the
--    format itself binds everyone. Empty string normalizes to NULL.
--    The web's old 3-20 client rule is unified to 3-24 in the same change.
--
-- Idempotent: re-running recreates the same functions/triggers.

-- ------------------------------------------------- 1. quiz-card frame RPCs
CREATE OR REPLACE FUNCTION public.activate_reward_quiz_frame(p_item_id TEXT)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_user_id TEXT := auth.uid()::TEXT;
  v_item_id TEXT := trim(p_item_id);
  v_user public.users%ROWTYPE;
  v_item public.reward_store_items%ROWTYPE;
  v_membership_active BOOLEAN := FALSE;
BEGIN
  IF v_user_id IS NULL THEN
    RAISE EXCEPTION 'Authentication required' USING ERRCODE = '42501';
  END IF;
  IF v_item_id IS NULL OR length(v_item_id) = 0 OR length(v_item_id) > 100 THEN
    RAISE EXCEPTION 'Invalid quiz-card frame selection' USING ERRCODE = '22023';
  END IF;

  SELECT * INTO v_user FROM public.users WHERE uid = v_user_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'User profile not found'; END IF;
  v_membership_active := public.effective_membership_active(
    v_user.is_premium, v_user.is_lifetime, v_user.is_founder, v_user.renewal_date
  );

  -- Keep the original, non-store premium frames working for active members.
  IF v_item_id IN ('quiz_frame_aurora', 'quiz_frame_cyber', 'quiz_frame_crystal') THEN
    IF NOT v_membership_active THEN
      RAISE EXCEPTION 'This quiz-card frame requires an active membership.' USING ERRCODE = '42501';
    END IF;
    PERFORM set_config('app.quizspace_allow_quiz_frame_update', 'true', TRUE);
    UPDATE public.users SET active_quiz_frame_id = v_item_id, updated_at = now() WHERE uid = v_user_id;
    RETURN jsonb_build_object('success', TRUE, 'active_quiz_frame_id', v_item_id);
  END IF;

  SELECT * INTO v_item
  FROM public.reward_store_items
  WHERE id = v_item_id AND item_type = 'quiz_frame';
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Invalid quiz-card frame selection' USING ERRCODE = '22023';
  END IF;

  IF NOT EXISTS (
    SELECT 1 FROM public.reward_inventory
    WHERE user_id = v_user_id AND item_id = v_item_id AND is_active = TRUE
      AND (expires_at IS NULL OR expires_at > now())
  ) THEN
    IF NOT (v_item.is_active AND v_item.subscription_free AND v_membership_active) THEN
      RAISE EXCEPTION 'Purchase or claim this quiz-card frame before activating it.' USING ERRCODE = '42501';
    END IF;
    -- A member selecting a visible included frame from profile settings receives
    -- the same zero-cost inventory grant as a claim made in the points store.
    PERFORM public.purchase_reward_item(v_item_id);
  END IF;

  PERFORM set_config('app.quizspace_allow_quiz_frame_update', 'true', TRUE);
  UPDATE public.users SET active_quiz_frame_id = v_item_id, updated_at = now() WHERE uid = v_user_id;
  RETURN jsonb_build_object('success', TRUE, 'active_quiz_frame_id', v_item_id);
END;
$$;
REVOKE ALL ON FUNCTION public.activate_reward_quiz_frame(TEXT) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.activate_reward_quiz_frame(TEXT) TO authenticated, service_role;

CREATE OR REPLACE FUNCTION public.deactivate_reward_quiz_frame()
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_user_id TEXT := auth.uid()::TEXT;
BEGIN
  IF v_user_id IS NULL THEN
    RAISE EXCEPTION 'Authentication required' USING ERRCODE = '42501';
  END IF;
  PERFORM set_config('app.quizspace_allow_quiz_frame_update', 'true', TRUE);
  UPDATE public.users SET active_quiz_frame_id = NULL, updated_at = now() WHERE uid = v_user_id;
  RETURN jsonb_build_object('success', TRUE, 'active_quiz_frame_id', NULL);
END;
$$;
REVOKE ALL ON FUNCTION public.deactivate_reward_quiz_frame() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.deactivate_reward_quiz_frame() TO authenticated, service_role;

-- The freeze: a direct member update of active_quiz_frame_id is refused
-- unless the entitled RPC above set the flag for this transaction.
CREATE OR REPLACE FUNCTION public.prevent_unverified_active_quiz_frame_update()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
BEGIN
  IF NEW.active_quiz_frame_id IS DISTINCT FROM OLD.active_quiz_frame_id
     AND current_setting('app.quizspace_allow_quiz_frame_update', TRUE) IS DISTINCT FROM 'true' THEN
    RAISE EXCEPTION 'Quiz-card frames must be selected from eligible membership or owned inventory.' USING ERRCODE = '42501';
  END IF;
  RETURN NEW;
END;
$$;
REVOKE ALL ON FUNCTION public.prevent_unverified_active_quiz_frame_update() FROM PUBLIC, anon, authenticated;

DROP TRIGGER IF EXISTS users_verify_active_quiz_frame ON public.users;
CREATE TRIGGER users_verify_active_quiz_frame
  BEFORE UPDATE OF active_quiz_frame_id ON public.users
  FOR EACH ROW
  EXECUTE FUNCTION public.prevent_unverified_active_quiz_frame_update();

-- App door: same rule, member put in the claims for this transaction only.
-- Only the session Edge function (Firebase token already verified) may run
-- these; never a browser or the anon key.
CREATE OR REPLACE FUNCTION public.activate_reward_quiz_frame_for(p_actor_uid TEXT, p_item_id TEXT)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
BEGIN
  IF p_actor_uid IS NULL OR btrim(p_actor_uid) = '' THEN
    RAISE EXCEPTION 'Authentication required';
  END IF;
  IF p_item_id IS NULL OR btrim(p_item_id) = '' THEN
    RAISE EXCEPTION 'Invalid quiz-card frame selection';
  END IF;
  PERFORM set_config('request.jwt.claims',
                     json_build_object('sub', p_actor_uid, 'role', 'authenticated')::TEXT,
                     TRUE);
  PERFORM set_config('request.jwt.claim.sub', p_actor_uid, TRUE);
  RETURN public.activate_reward_quiz_frame(p_item_id);
END;
$$;

CREATE OR REPLACE FUNCTION public.deactivate_reward_quiz_frame_for(p_actor_uid TEXT)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
BEGIN
  IF p_actor_uid IS NULL OR btrim(p_actor_uid) = '' THEN
    RAISE EXCEPTION 'Authentication required';
  END IF;
  PERFORM set_config('request.jwt.claims',
                     json_build_object('sub', p_actor_uid, 'role', 'authenticated')::TEXT,
                     TRUE);
  PERFORM set_config('request.jwt.claim.sub', p_actor_uid, TRUE);
  RETURN public.deactivate_reward_quiz_frame();
END;
$$;

REVOKE ALL ON FUNCTION public.activate_reward_quiz_frame_for(TEXT, TEXT) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.deactivate_reward_quiz_frame_for(TEXT) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.activate_reward_quiz_frame_for(TEXT, TEXT) TO service_role;
GRANT EXECUTE ON FUNCTION public.deactivate_reward_quiz_frame_for(TEXT) TO service_role;

-- ------------------------------------------------- 2. custom_id format
CREATE OR REPLACE FUNCTION public.validate_custom_id_format()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_handle TEXT;
BEGIN
  -- Unchanged value (including legacy/reserved handles already in use and
  -- unrelated profile saves that resend the same handle): never judged.
  IF TG_OP = 'UPDATE' AND NEW.custom_id IS NOT DISTINCT FROM OLD.custom_id THEN
    RETURN NEW;
  END IF;

  v_handle := lower(btrim(coalesce(NEW.custom_id, '')));
  v_handle := regexp_replace(v_handle, '^@', '');

  IF v_handle = '' THEN
    NEW.custom_id := NULL;
    RETURN NEW;
  END IF;

  IF v_handle !~ '^[a-z0-9_]{3,24}$' THEN
    RAISE EXCEPTION 'المعرف لازم يكون من ٣ لـ ٢٤ حرفًا إنجليزيًا صغيرًا أو رقمًا أو _.'
      USING ERRCODE = '22023';
  END IF;

  IF v_handle IN ('admin','administrator','support','quizspace','quiz_space',
                  'cosmo','system','root','null','undefined','profile',
                  'explore','settings','login','register','official',
                  'moderator','staff','help')
     AND (auth.jwt() ->> 'role') IS DISTINCT FROM 'service_role'
     AND NOT public.current_user_is_admin() THEN
    RAISE EXCEPTION 'المعرف ده محجوز للمنصة. جرّب معرفًا تاني.'
      USING ERRCODE = '42501';
  END IF;

  NEW.custom_id := v_handle;
  RETURN NEW;
END;
$$;
REVOKE ALL ON FUNCTION public.validate_custom_id_format() FROM PUBLIC, anon, authenticated;

DROP TRIGGER IF EXISTS users_validate_custom_id ON public.users;
CREATE TRIGGER users_validate_custom_id
  BEFORE INSERT OR UPDATE OF custom_id ON public.users
  FOR EACH ROW
  EXECUTE FUNCTION public.validate_custom_id_format();

NOTIFY pgrst, 'reload schema';
