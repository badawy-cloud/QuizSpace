-- One server answer for "what is this account entitled to", and every perk
-- reads it. Derive, do not destroy: a lapse is the read path refusing, never a
-- job deleting data, so renewal brings everything back and a payment approved a
-- day late costs the member nothing.
--
-- What this fixes (each proven in the audit of 26 Dec):
--   * the verification badge outlived the subscription, because
--     get_public_verification_badge never asked whether the member was paid;
--   * the purple check (badge_tier) and the plan label were served raw to
--     visitors, so a lapsed Gold still read as Gold;
--   * a plan-gated frame stayed worn on the leaderboard and the quiz cards;
--   * set_active_verification_badge had no paid check at all, so a free account
--     could wear a badge by calling the RPC directly;
--   * get_selectable_verification_badges existed only in the live database and
--     was defined in no migration.
--
-- Idempotent: re-running recreates the same functions, adds the same column and
-- replaces the same trigger. Nothing here deletes or rewrites member data.

-- ------------------------------------------- 0. the admin support grant column
-- Added first because the functions below read it.
ALTER TABLE public.users
  ADD COLUMN IF NOT EXISTS verification_badge_granted_by_admin BOOLEAN NOT NULL DEFAULT false;

-- ---------------------------------------------------------------- 1. rank
-- Same 1..4 scale reward_plan_rank already uses, so a frame's min_plan and an
-- account's plan compare directly. A lapsed row is rank 1 whatever its label.
CREATE OR REPLACE FUNCTION public.membership_rank(p_uid TEXT)
RETURNS INTEGER
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public, pg_temp
AS $$
  SELECT CASE
    WHEN u.uid IS NULL THEN 1
    WHEN NOT public.effective_membership_active(u.is_premium, u.is_lifetime, u.is_founder, u.renewal_date) THEN 1
    -- A live trial counts like Gold, exactly as the worker's effort cap does.
    WHEN lower(coalesce(u.plan_id, '')) LIKE 'trial\_%'
      OR lower(coalesce(u.plan_name, '')) LIKE '%trial%'
      OR coalesce(u.plan_name, '') LIKE '%تجريب%' THEN 3
    -- A legacy premium row with no recognisable label keeps Gold behaviour, the
    -- same fallback quizspace_resolve_daily_quiz_tier already applies. Silver
    -- stays Silver: 2 is a real rank and must not be lifted to Gold.
    WHEN greatest(public.reward_plan_rank(u.plan_id), public.reward_plan_rank(u.plan_name)) <= 1 THEN 3
    ELSE greatest(public.reward_plan_rank(u.plan_id), public.reward_plan_rank(u.plan_name))
  END
  FROM (SELECT 1) AS one
  LEFT JOIN public.users u ON u.uid = p_uid;
$$;
REVOKE ALL ON FUNCTION public.membership_rank(TEXT) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.membership_rank(TEXT) TO authenticated, service_role;

-- --------------------------------------------------- 2. the single answer
CREATE OR REPLACE FUNCTION public.membership_entitlements(p_uid TEXT)
RETURNS JSONB
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public, pg_temp
AS $$
DECLARE
  v_user public.users%ROWTYPE;
  v_active BOOLEAN;
  v_rank INTEGER;
BEGIN
  IF coalesce(trim(p_uid), '') = '' THEN
    RETURN NULL;
  END IF;

  SELECT * INTO v_user FROM public.users WHERE uid = p_uid;
  IF NOT FOUND THEN
    RETURN NULL;
  END IF;

  v_active := public.effective_membership_active(
    v_user.is_premium, v_user.is_lifetime, v_user.is_founder, v_user.renewal_date
  );
  v_rank := public.membership_rank(p_uid);

  RETURN jsonb_build_object(
    'uid', v_user.uid,
    'active', v_active,
    'status', CASE
      WHEN NOT coalesce(v_user.is_premium, false) THEN 'free'
      WHEN v_active THEN 'active'
      ELSE 'expired'
    END,
    'is_expired', coalesce(v_user.is_premium, false) AND NOT v_active,
    'plan_id', v_user.plan_id,
    'plan_name', CASE WHEN v_active THEN v_user.plan_name ELSE 'Free' END,
    'rank', v_rank,
    'tier', CASE v_rank WHEN 4 THEN 'diamond' WHEN 3 THEN 'gold' WHEN 2 THEN 'silver' ELSE 'free' END,
    'is_trial', (
      lower(coalesce(v_user.plan_id, '')) LIKE 'trial\_%'
      OR lower(coalesce(v_user.plan_name, '')) LIKE '%trial%'
      OR coalesce(v_user.plan_name, '') LIKE '%تجريب%'
    ),
    'is_lifetime', coalesce(v_user.is_lifetime, false),
    'is_founder', coalesce(v_user.is_founder, false),
    'renewal_date', v_user.renewal_date,
    -- Perks. Every one is a function of the state above, never of a stored grant.
    'cosmo', v_active,
    'cosmo_effort', CASE WHEN NOT v_active THEN 'low' WHEN v_rank >= 4 THEN 'high' WHEN v_rank >= 3 THEN 'medium' ELSE 'low' END,
    'whiteboard', v_active AND v_rank >= 3,
    'extractor', v_active,
    'daily_challenge_tier', CASE WHEN NOT v_active THEN 'free' WHEN v_rank >= 4 THEN 'diamond' ELSE 'gold' END,
    'verification_badge', v_active OR coalesce(v_user.verification_badge_granted_by_admin, false),
    'active_verification_badge_id', v_user.active_verification_badge_id,
    'name_color', v_active,
    'frames_rank', v_rank,
    'lanyard', v_active,
    -- There is no ad system in the product yet; the key exists so both
    -- platforms read the same shape and a future ad-free tier has one place to live.
    'ad_free', false
  );
END;
$$;
REVOKE ALL ON FUNCTION public.membership_entitlements(TEXT) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.membership_entitlements(TEXT) TO service_role;

-- Web reads its own; the app's Edge function reads for the verified actor.
CREATE OR REPLACE FUNCTION public.my_entitlements()
RETURNS JSONB
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public, pg_temp
AS $$
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'Authentication required' USING ERRCODE = '42501';
  END IF;
  RETURN public.membership_entitlements(auth.uid()::text);
END;
$$;
REVOKE ALL ON FUNCTION public.my_entitlements() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.my_entitlements() TO authenticated;

CREATE OR REPLACE FUNCTION public.my_entitlements_for(p_actor_uid TEXT)
RETURNS JSONB
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public, pg_temp
AS $$
  SELECT public.membership_entitlements(p_actor_uid);
$$;
REVOKE ALL ON FUNCTION public.my_entitlements_for(TEXT) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.my_entitlements_for(TEXT) TO service_role;

-- ------------------------------------- 3. an admin support badge survives a lapse
-- The owner's rule (10 Dec): the super admin may hand out a badge as technical
-- support. That grant is the one badge that must outlive the subscription, so
-- it is recorded when it happens, whichever admin RPC wrote it.
CREATE OR REPLACE FUNCTION public.track_verification_badge_source()
RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp
AS $$
BEGIN
  IF NEW.active_verification_badge_id IS DISTINCT FROM OLD.active_verification_badge_id THEN
    NEW.verification_badge_granted_by_admin :=
      NEW.active_verification_badge_id IS NOT NULL AND public.current_user_is_admin();
  END IF;
  RETURN NEW;
END;
$$;
REVOKE ALL ON FUNCTION public.track_verification_badge_source() FROM PUBLIC, anon, authenticated;

DROP TRIGGER IF EXISTS trg_track_verification_badge_source ON public.users;
CREATE TRIGGER trg_track_verification_badge_source
  BEFORE UPDATE ON public.users
  FOR EACH ROW EXECUTE FUNCTION public.track_verification_badge_source();

-- ------------------------------------------- 4. the badge picker and its save
-- Defined here because the function the web calls (src/lib/db.ts:272) exists in
-- no migration: a rebuild from this repo would leave the picker broken. The
-- shape matches what the client already reads (id plus the catalog columns).
-- Return type changes (SETOF uuid -> TABLE), so the old one must go first; its grants are restored below.
DROP FUNCTION IF EXISTS public.get_selectable_verification_badges();

CREATE OR REPLACE FUNCTION public.get_selectable_verification_badges()
RETURNS TABLE(id UUID, name TEXT, name_ar TEXT, image_url TEXT, description TEXT, description_ar TEXT)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public, pg_temp
AS $$
  SELECT b.id, b.name, b.name_ar, b.image_url, b.description, b.description_ar
  FROM public.verification_badges b
  WHERE b.is_active = true
    AND (
      public.current_user_is_admin()
      OR coalesce((public.membership_entitlements(auth.uid()::text) ->> 'verification_badge')::boolean, false)
    )
  ORDER BY b.sort_order, b.created_at;
$$;
REVOKE ALL ON FUNCTION public.get_selectable_verification_badges() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.get_selectable_verification_badges() TO authenticated;
-- service_role held execute before this migration; keep it.
GRANT EXECUTE ON FUNCTION public.get_selectable_verification_badges() TO service_role;

-- The save now refuses what the picker no longer offers. Before this, the
-- function checked only that the badge was active, so a free account could wear
-- any badge by calling the RPC directly.
CREATE OR REPLACE FUNCTION public.set_active_verification_badge(p_badge_id UUID)
RETURNS BOOLEAN
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp
AS $$
BEGIN
  IF auth.uid() IS NULL THEN RAISE EXCEPTION 'Authentication required'; END IF;

  IF p_badge_id IS NOT NULL THEN
    IF NOT coalesce((public.membership_entitlements(auth.uid()::text) ->> 'verification_badge')::boolean, false) THEN
      RAISE EXCEPTION 'A paid plan is required to wear a verification badge' USING ERRCODE = '42501';
    END IF;
    IF NOT EXISTS (
      SELECT 1 FROM public.verification_badges WHERE id = p_badge_id AND is_active = true
    ) THEN
      RAISE EXCEPTION 'Verification badge is not available';
    END IF;
  END IF;

  UPDATE public.users SET active_verification_badge_id = p_badge_id, updated_at = now()
  WHERE uid = auth.uid()::text;
  RETURN FOUND;
END;
$$;
REVOKE ALL ON FUNCTION public.set_active_verification_badge(UUID) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.set_active_verification_badge(UUID) TO authenticated;
-- service_role held execute before this migration; keep it.
GRANT EXECUTE ON FUNCTION public.set_active_verification_badge(UUID) TO service_role;

-- The public badge read asks the same question. A badge chosen while paid
-- disappears when the plan lapses and returns on renewal, because the choice is
-- still stored; an admin-granted badge stays.
CREATE OR REPLACE FUNCTION public.get_public_verification_badge(p_user_id TEXT)
RETURNS TABLE(id UUID, name TEXT, name_ar TEXT, image_url TEXT, description TEXT, description_ar TEXT)
LANGUAGE SQL STABLE SECURITY DEFINER SET search_path = public, pg_temp
AS $$
  SELECT b.id, b.name, b.name_ar, b.image_url, b.description, b.description_ar
  FROM public.users u
  JOIN public.verification_badges b ON b.id = u.active_verification_badge_id
  WHERE (u.uid = p_user_id OR (u.custom_id IS NOT NULL AND lower(u.custom_id) = lower(p_user_id)))
    AND b.is_active = true
    AND (
      coalesce(u.verification_badge_granted_by_admin, false)
      OR public.effective_membership_active(u.is_premium, u.is_lifetime, u.is_founder, u.renewal_date)
    )
  LIMIT 1;
$$;
REVOKE ALL ON FUNCTION public.get_public_verification_badge(TEXT) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.get_public_verification_badge(TEXT) TO anon, authenticated;

-- -------------------------------------------- 5. wearing a plan-gated frame
-- Ownership stays (it was earned or bought under a paid plan). Wearing is the
-- entitlement, so it is decided at read time. A frame with no catalog row is
-- left alone: nothing proves it is paid, and the legacy archive has such ids.
CREATE OR REPLACE FUNCTION public.wearable_frame(p_uid TEXT, p_frame_id TEXT)
RETURNS TEXT
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public, pg_temp
AS $$
  SELECT CASE
    WHEN p_frame_id IS NULL OR p_frame_id = '' THEN p_frame_id
    WHEN EXISTS (
      SELECT 1 FROM public.reward_store_items si
      WHERE si.id = p_frame_id
        AND public.membership_rank(p_uid) < public.reward_plan_rank(si.min_plan)
    ) THEN NULL
    ELSE p_frame_id
  END;
$$;
REVOKE ALL ON FUNCTION public.wearable_frame(TEXT, TEXT) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.wearable_frame(TEXT, TEXT) TO authenticated, service_role;

-- ------------------------------------------------- 6. public reads, derived
-- Same columns, same order, same grants: the clients map these fields by name,
-- so returning the derived value in the same column fixes them without a client
-- change. is_premium becomes "effectively paid", badge_tier and name_color are
-- emptied for a lapsed account, the frame is dropped when the plan no longer
-- covers it, and the plan label reads Free when the plan is not live.
DROP FUNCTION IF EXISTS public.get_public_profile(TEXT);
CREATE OR REPLACE FUNCTION public.get_public_profile(p_user_id TEXT)
RETURNS TABLE(
  uid TEXT,
  name TEXT,
  photo_url TEXT,
  bio TEXT,
  location TEXT,
  custom_id TEXT,
  badge_tier TEXT,
  badge_symbol TEXT,
  badge_color TEXT,
  name_color TEXT,
  cover_url TEXT,
  is_premium BOOLEAN,
  active_frame_id TEXT,
  active_quiz_frame_id TEXT,
  xp INTEGER,
  created_at TIMESTAMPTZ,
  plan_name TEXT
)
LANGUAGE SQL STABLE SECURITY DEFINER SET search_path = public, pg_temp
AS $$
  SELECT u.uid,
         u.name,
         u.photo_url,
         u.bio,
         u.location,
         u.custom_id,
         CASE WHEN public.effective_membership_active(u.is_premium, u.is_lifetime, u.is_founder, u.renewal_date)
              THEN u.badge_tier ELSE 'none' END,
         u.badge_symbol,
         u.badge_color,
         CASE WHEN public.effective_membership_active(u.is_premium, u.is_lifetime, u.is_founder, u.renewal_date)
              THEN u.name_color ELSE 'default' END,
         u.cover_url,
         public.effective_membership_active(u.is_premium, u.is_lifetime, u.is_founder, u.renewal_date),
         public.wearable_frame(u.uid, u.active_frame_id),
         public.wearable_frame(u.uid, u.active_quiz_frame_id),
         COALESCE(u.xp, 0)::INTEGER,
         u.created_at,
         CASE WHEN public.effective_membership_active(u.is_premium, u.is_lifetime, u.is_founder, u.renewal_date)
              THEN u.plan_name ELSE 'Free' END
  FROM public.users u
  WHERE u.uid = p_user_id
     OR (u.custom_id IS NOT NULL AND LOWER(u.custom_id) = LOWER(p_user_id))
  LIMIT 1;
$$;
GRANT EXECUTE ON FUNCTION public.get_public_profile(TEXT) TO anon, authenticated;

DROP FUNCTION IF EXISTS public.get_public_profiles();
CREATE OR REPLACE FUNCTION public.get_public_profiles()
RETURNS TABLE(
  uid TEXT,
  name TEXT,
  photo_url TEXT,
  bio TEXT,
  location TEXT,
  custom_id TEXT,
  badge_tier TEXT,
  badge_symbol TEXT,
  badge_color TEXT,
  name_color TEXT,
  cover_url TEXT,
  is_premium BOOLEAN,
  active_frame_id TEXT,
  active_quiz_frame_id TEXT,
  xp INTEGER,
  created_at TIMESTAMPTZ,
  plan_name TEXT
)
LANGUAGE SQL STABLE SECURITY DEFINER SET search_path = public, pg_temp
AS $$
  SELECT u.uid,
         u.name,
         u.photo_url,
         u.bio,
         u.location,
         u.custom_id,
         CASE WHEN public.effective_membership_active(u.is_premium, u.is_lifetime, u.is_founder, u.renewal_date)
              THEN u.badge_tier ELSE 'none' END,
         u.badge_symbol,
         u.badge_color,
         CASE WHEN public.effective_membership_active(u.is_premium, u.is_lifetime, u.is_founder, u.renewal_date)
              THEN u.name_color ELSE 'default' END,
         u.cover_url,
         public.effective_membership_active(u.is_premium, u.is_lifetime, u.is_founder, u.renewal_date),
         public.wearable_frame(u.uid, u.active_frame_id),
         public.wearable_frame(u.uid, u.active_quiz_frame_id),
         COALESCE(u.xp, 0)::INTEGER,
         u.created_at,
         CASE WHEN public.effective_membership_active(u.is_premium, u.is_lifetime, u.is_founder, u.renewal_date)
              THEN u.plan_name ELSE 'Free' END
  FROM public.users u
  ORDER BY u.xp DESC NULLS LAST, u.name NULLS LAST
  LIMIT 500;
$$;
GRANT EXECUTE ON FUNCTION public.get_public_profiles() TO anon, authenticated;

-- The leaderboard carries the same three fields on every row.
drop function if exists public.get_leaderboard(integer);
create or replace function public.get_leaderboard(p_limit integer default 50)
returns table (
  rank integer,
  uid text,
  name text,
  photo_url text,
  custom_id text,
  xp bigint,
  quizzes_solved bigint,
  accuracy integer,
  is_premium boolean,
  badge_tier text,
  active_frame_id text,
  cover_url text
)
language sql
stable
security definer
set search_path = public, pg_temp
as $$
  with base as (
    select u.uid,
           u.name,
           u.photo_url,
           u.custom_id,
           public.effective_membership_active(u.is_premium, u.is_lifetime, u.is_founder, u.renewal_date) as is_premium,
           case when public.effective_membership_active(u.is_premium, u.is_lifetime, u.is_founder, u.renewal_date)
                then u.badge_tier else 'none' end as badge_tier,
           public.wearable_frame(u.uid, u.active_frame_id) as active_frame_id,
           u.cover_url,
           greatest(0, coalesce(u.xp, 0))::bigint as xp
      from public.users u
  ),
  per_quiz as (
    select c.taker_id,
           coalesce(nullif(c.quiz_id, ''), c.id) as quiz_key,
           max(
             case
               when coalesce(c.total_questions, 0) > 0
                 then least(100, greatest(0, 100.0 * coalesce(c.score, 0) / c.total_questions))
             end
           ) as pct
      from public.completions c
     group by c.taker_id, coalesce(nullif(c.quiz_id, ''), c.id)
  ),
  stats as (
    select taker_id,
           count(quiz_key)::bigint as solved,
           round(avg(pct))::integer as accuracy
      from per_quiz
     group by taker_id
  ),
  scored as (
    select b.uid, b.name, b.photo_url, b.custom_id, b.is_premium, b.badge_tier,
           b.active_frame_id, b.cover_url, b.xp,
           case when b.xp > 0 then nullif(s.solved, 0) end as solved,
           case when b.xp > 0 then s.accuracy end as accuracy
      from base b
      left join stats s on s.taker_id = b.uid
  ),
  ranked as (
    select row_number() over (
             order by xp desc,
                      coalesce(solved, 0) desc,
                      name asc nulls last,
                      uid asc
           )::integer as rank,
           uid, name, photo_url, custom_id, xp, solved, accuracy,
           is_premium, badge_tier, active_frame_id, cover_url
      from scored
  )
  select r.rank, r.uid, r.name, r.photo_url, r.custom_id, r.xp,
         r.solved, r.accuracy, r.is_premium, r.badge_tier,
         r.active_frame_id, r.cover_url
    from ranked r
   order by r.rank
   limit greatest(1, least(coalesce(p_limit, 50), 200));
$$;
revoke all on function public.get_leaderboard(integer) from public;
grant execute on function public.get_leaderboard(integer) to anon, authenticated;

-- ---------------------------------------- 7. wearing is refused, not just hidden
-- Equip time asks the same question, so the picker cannot set a frame the read
-- path would then hide. Body is verbatim from 20261210233000 with one predicate.
CREATE OR REPLACE FUNCTION public.activate_reward_frame(p_item_id TEXT)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_user_id TEXT := auth.uid()::text;
  v_item_id TEXT := trim(p_item_id);
BEGIN
  IF v_user_id IS NULL THEN
    RAISE EXCEPTION 'Authentication required' USING ERRCODE = '42501';
  END IF;

  IF v_item_id IS NULL OR length(v_item_id) = 0 OR length(v_item_id) > 100 THEN
    RAISE EXCEPTION 'Invalid frame selection' USING ERRCODE = '22023';
  END IF;

  IF NOT EXISTS (
    SELECT 1 FROM public.reward_store_items AS item
    WHERE item.id = v_item_id AND item.is_active = true AND item.item_type = 'frame'
  ) THEN
    RAISE EXCEPTION 'Invalid frame selection' USING ERRCODE = '22023';
  END IF;

  IF v_item_id NOT IN ('frame_free_1', 'frame_free_2') AND NOT EXISTS (
    SELECT 1
    FROM public.reward_inventory AS inventory
    WHERE inventory.user_id = v_user_id
      AND inventory.item_id = v_item_id
      AND inventory.is_active = true
      AND (inventory.expires_at IS NULL OR inventory.expires_at > now())
  ) THEN
    RAISE EXCEPTION 'You do not own this frame' USING ERRCODE = '42501';
  END IF;

  -- The plan the frame needs is a live entitlement, not a purchase receipt.
  IF public.wearable_frame(v_user_id, v_item_id) IS DISTINCT FROM v_item_id THEN
    RAISE EXCEPTION 'This frame needs a higher plan' USING ERRCODE = '42501';
  END IF;

  PERFORM set_config('app.quizspace_allow_frame_update', 'true', true);
  UPDATE public.users
  SET active_frame_id = v_item_id, updated_at = now()
  WHERE uid = v_user_id;

  RETURN jsonb_build_object('success', true, 'active_frame_id', v_item_id);
END;
$$;

REVOKE ALL ON FUNCTION public.activate_reward_frame(TEXT) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.activate_reward_frame(TEXT) TO authenticated;

-- --------------------------------- 8. the sweep can now say it ran, and it can fail loudly
-- The sweep stays, demoted to a cache refresher: nothing above reads it for
-- authorization, so a late or dead sweep can no longer grant anything. This
-- table is how a dead sweep becomes visible instead of silent.
CREATE TABLE IF NOT EXISTS public.membership_sweep_runs (
  id BIGSERIAL PRIMARY KEY,
  started_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  finished_at TIMESTAMPTZ,
  expired INTEGER,
  ok BOOLEAN NOT NULL DEFAULT true,
  detail TEXT
);
ALTER TABLE public.membership_sweep_runs ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE public.membership_sweep_runs FROM PUBLIC, anon, authenticated;
GRANT ALL ON TABLE public.membership_sweep_runs TO service_role;

NOTIFY pgrst, 'reload schema';
