-- Durations for reward-box prizes, and the record of what the daily box drew.
--
-- Additive only. No existing row is rewritten: every frame already in
-- reward_inventory keeps a null expires_at, and null means permanent, so every
-- frame owned today stays owned forever. Nothing is dropped except the
-- reward_inventory read policy, which is immediately recreated with one extra
-- predicate.
--
-- The daily box pays a random prize across three rarities. Ordinary and gold
-- pay coins and points; ordinary and diamond also pay frames, and a frame can
-- now be a rental. This file is the schema half: the duration, the read path
-- that hides an expired rental, the cleanup that clears an expired active
-- frame, and the columns the claim record needs to remember what it drew. The
-- draw itself is a later change.

-- 1. A prize can expire. NULL is permanent and stays the default, so nothing
--    that exists today changes meaning.
ALTER TABLE public.reward_inventory
  ADD COLUMN IF NOT EXISTS expires_at TIMESTAMPTZ;

COMMENT ON COLUMN public.reward_inventory.expires_at IS
  'When a rental frame stops being owned. NULL means permanent, which is every row that existed before rentals.';

-- Only rentals are indexed; permanent rows are the bulk and need no expiry scan.
CREATE INDEX IF NOT EXISTS reward_inventory_rental_expiry_idx
  ON public.reward_inventory (expires_at)
  WHERE expires_at IS NOT NULL;

-- 2. Read path. The client lists its frames straight from reward_inventory, so
--    the policy is where an expired rental stops being visible. Admins keep the
--    full view they had.
DROP POLICY IF EXISTS reward_inventory_own_read ON public.reward_inventory;
CREATE POLICY reward_inventory_own_read ON public.reward_inventory
  FOR SELECT TO authenticated
  USING (
    (
      user_id = auth.uid()::text
      AND (expires_at IS NULL OR expires_at > now())
    )
    OR EXISTS (
      SELECT 1 FROM public.users u
      WHERE u.uid = auth.uid()::text AND u.is_admin = true
    )
  );

-- 3. activate_reward_frame() runs as definer and does its own ownership check,
--    which bypasses the policy above, so it has to refuse a rental that has run
--    out. One predicate added; identical for every permanent frame.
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

  PERFORM set_config('app.quizspace_allow_frame_update', 'true', true);
  UPDATE public.users
  SET active_frame_id = v_item_id, updated_at = now()
  WHERE uid = v_user_id;

  RETURN jsonb_build_object('success', true, 'active_frame_id', v_item_id);
END;
$$;

REVOKE ALL ON FUNCTION public.activate_reward_frame(TEXT) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.activate_reward_frame(TEXT) TO authenticated;

-- 4. Lazy cleanup, safe to call on every load. It deletes the caller's rentals
--    that have run out and clears an active frame that is no longer owned. The
--    two always-free frames are never cleared, because they never needed
--    inventory to be activated.
CREATE OR REPLACE FUNCTION public.sync_my_frame_entitlements()
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_user_id TEXT := auth.uid()::text;
  v_active TEXT;
  v_cleared BOOLEAN := false;
BEGIN
  IF v_user_id IS NULL OR v_user_id = '' THEN
    RAISE EXCEPTION 'Authentication required' USING ERRCODE = '42501';
  END IF;

  DELETE FROM public.reward_inventory
  WHERE user_id = v_user_id
    AND expires_at IS NOT NULL
    AND expires_at <= now();

  SELECT active_frame_id INTO v_active
  FROM public.users
  WHERE uid = v_user_id;

  IF v_active IS NOT NULL
     AND v_active NOT IN ('frame_free_1', 'frame_free_2')
     AND NOT EXISTS (
       SELECT 1
       FROM public.reward_inventory AS inventory
       JOIN public.reward_store_items AS item ON item.id = inventory.item_id
       WHERE inventory.user_id = v_user_id
         AND inventory.item_id = v_active
         AND inventory.is_active = true
         AND item.is_active = true
         AND item.item_type = 'frame'
         AND (inventory.expires_at IS NULL OR inventory.expires_at > now())
     ) THEN
    PERFORM set_config('app.quizspace_allow_frame_update', 'true', true);
    UPDATE public.users
    SET active_frame_id = NULL, updated_at = now()
    WHERE uid = v_user_id;
    v_cleared := true;
  END IF;

  RETURN jsonb_build_object(
    'active_frame_id', CASE WHEN v_cleared THEN NULL ELSE v_active END,
    'cleared', v_cleared
  );
END;
$$;

REVOKE ALL ON FUNCTION public.sync_my_frame_entitlements() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.sync_my_frame_entitlements() TO authenticated;

-- 5. Granting a frame prize. p_days null or 0 means permanent. A second win of
--    a frame the player already holds can only ever lengthen the entitlement:
--    permanent beats any rental, and two rentals keep the later date. Without
--    this, re-winning a frame would shorten what the player already had.
CREATE OR REPLACE FUNCTION public.grant_frame_reward(
  p_user_id TEXT,
  p_item_id TEXT,
  p_days INTEGER DEFAULT NULL,
  p_source TEXT DEFAULT 'daily_gift'
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_user_id TEXT := nullif(btrim(coalesce(p_user_id, '')), '');
  v_item_id TEXT := nullif(btrim(coalesce(p_item_id, '')), '');
  v_days INTEGER := nullif(coalesce(p_days, 0), 0);
  v_expires TIMESTAMPTZ;
  v_final TIMESTAMPTZ;
BEGIN
  IF v_user_id IS NULL OR v_item_id IS NULL THEN
    RAISE EXCEPTION 'invalid_grant' USING ERRCODE = '22023';
  END IF;

  IF v_days IS NOT NULL AND v_days < 0 THEN
    RAISE EXCEPTION 'invalid_duration' USING ERRCODE = '22023';
  END IF;

  IF NOT EXISTS (
    SELECT 1 FROM public.reward_store_items
    WHERE id = v_item_id AND item_type = 'frame' AND is_active = true
  ) THEN
    RAISE EXCEPTION 'invalid_item' USING ERRCODE = '22023';
  END IF;

  v_expires := CASE WHEN v_days IS NULL THEN NULL ELSE now() + make_interval(days => v_days) END;

  INSERT INTO public.reward_inventory (user_id, item_id, quantity, source, is_active, purchased_at, expires_at)
  VALUES (v_user_id, v_item_id, 1, coalesce(nullif(btrim(coalesce(p_source, '')), ''), 'daily_gift'), true, now(), v_expires)
  ON CONFLICT (user_id, item_id) DO UPDATE
  SET
    is_active = true,
    quantity = greatest(public.reward_inventory.quantity, 1),
    expires_at = CASE
      WHEN public.reward_inventory.expires_at IS NULL THEN NULL
      WHEN excluded.expires_at IS NULL THEN NULL
      ELSE greatest(public.reward_inventory.expires_at, excluded.expires_at)
    END
  RETURNING expires_at INTO v_final;

  RETURN jsonb_build_object(
    'granted', true,
    'item_id', v_item_id,
    'expires_at', v_final,
    'permanent', v_final IS NULL
  );
END;
$$;

REVOKE ALL ON FUNCTION public.grant_frame_reward(TEXT, TEXT, INTEGER, TEXT) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.grant_frame_reward(TEXT, TEXT, INTEGER, TEXT) TO service_role;

-- 6. The claim record remembers what it drew. daily_gift_claims already carries
--    UNIQUE (user_id, claim_date), so the once-a-day rule stays a database rule
--    and not a client one. The checks are added separately so each statement is
--    idempotent.
ALTER TABLE public.daily_gift_claims
  ADD COLUMN IF NOT EXISTS rarity TEXT,
  ADD COLUMN IF NOT EXISTS item_id TEXT,
  ADD COLUMN IF NOT EXISTS item_duration_days INTEGER,
  ADD COLUMN IF NOT EXISTS rolls INTEGER NOT NULL DEFAULT 1;

DO $$
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM pg_constraint WHERE conname = 'daily_gift_claims_rarity_check'
  ) THEN
    ALTER TABLE public.daily_gift_claims
      ADD CONSTRAINT daily_gift_claims_rarity_check
      CHECK (rarity IS NULL OR rarity IN ('ordinary', 'gold', 'diamond'));
  END IF;

  IF NOT EXISTS (
    SELECT 1 FROM pg_constraint WHERE conname = 'daily_gift_claims_duration_check'
  ) THEN
    ALTER TABLE public.daily_gift_claims
      ADD CONSTRAINT daily_gift_claims_duration_check
      CHECK (item_duration_days IS NULL OR item_duration_days > 0);
  END IF;

  IF NOT EXISTS (
    SELECT 1 FROM pg_constraint WHERE conname = 'daily_gift_claims_rolls_check'
  ) THEN
    ALTER TABLE public.daily_gift_claims
      ADD CONSTRAINT daily_gift_claims_rolls_check
      CHECK (rolls >= 1);
  END IF;
END;
$$;

COMMENT ON COLUMN public.daily_gift_claims.rarity IS
  'ordinary, gold or diamond. Null on claims made before the draw existed.';
COMMENT ON COLUMN public.daily_gift_claims.item_id IS
  'The frame a claim granted, if it granted one.';
COMMENT ON COLUMN public.daily_gift_claims.item_duration_days IS
  'Rental length of the granted frame. Null with a frame means permanent.';
COMMENT ON COLUMN public.daily_gift_claims.rolls IS
  'How many rolls the streak earned. The seventh consecutive day rolls at least gold.';
