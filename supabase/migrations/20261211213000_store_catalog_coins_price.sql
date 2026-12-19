-- The store admin dialog edits a product's coins price next to its points and EGP price, but the
-- catalog RPC never carried it: every save silently dropped that field. The coins price is part of
-- the product, so the function takes it now.
--
-- Adding a parameter changes the function signature, so the old 13-argument version is dropped
-- before the new one is created, and the grants are re-issued on the new signature.
--
-- Two smaller fixes ride along, both needed for the same dialog:
--   * a product that already has an image keeps it when the caller sends none (the dialog only
--     carries the image of frames, so editing a points bundle used to fail on the image check),
--   * the image check now only applies to frames.

DROP FUNCTION IF EXISTS public.admin_upsert_reward_store_item(
  TEXT, TEXT, TEXT, TEXT, TEXT, INTEGER, NUMERIC, TEXT, TEXT, TEXT, INTEGER, BOOLEAN, BOOLEAN
);

CREATE OR REPLACE FUNCTION public.admin_upsert_reward_store_item(
  p_id TEXT,
  p_name TEXT,
  p_name_ar TEXT,
  p_description TEXT DEFAULT '',
  p_description_ar TEXT DEFAULT '',
  p_price_points INTEGER DEFAULT 0,
  p_price_coins NUMERIC DEFAULT 0,
  p_price_egp NUMERIC DEFAULT 0,
  p_image_url TEXT DEFAULT NULL,
  p_css_class TEXT DEFAULT NULL,
  p_min_plan TEXT DEFAULT 'free',
  p_sort_order INTEGER DEFAULT 0,
  p_is_featured BOOLEAN DEFAULT FALSE,
  p_is_active BOOLEAN DEFAULT FALSE
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_id TEXT := lower(trim(coalesce(p_id, '')));
  v_name TEXT := trim(coalesce(p_name, ''));
  v_name_ar TEXT := trim(coalesce(p_name_ar, ''));
  v_image_url TEXT := nullif(trim(coalesce(p_image_url, '')), '');
  v_plan TEXT := lower(trim(coalesce(p_min_plan, 'free')));
  v_is_active BOOLEAN := coalesce(p_is_active, false);
  v_existing_type TEXT;
  v_existing_image TEXT;
BEGIN
  IF auth.uid() IS NULL OR NOT EXISTS (
    SELECT 1 FROM public.users
    WHERE uid = auth.uid()::text AND is_admin = true
  ) THEN
    RAISE EXCEPTION 'Super-admin permission required' USING ERRCODE = '42501';
  END IF;

  IF v_id !~ '^[a-z0-9][a-z0-9_-]{2,96}$' OR v_name = '' OR v_name_ar = '' THEN
    RAISE EXCEPTION 'Invalid catalog item' USING ERRCODE = '22023';
  END IF;
  IF coalesce(p_price_points, 0) < 0 OR coalesce(p_price_coins, 0) < 0 OR coalesce(p_price_egp, 0) < 0 OR coalesce(p_sort_order, 0) < 0 THEN
    RAISE EXCEPTION 'Invalid catalog pricing or order' USING ERRCODE = '22023';
  END IF;
  IF v_plan NOT IN ('free', 'silver', 'gold', 'diamond') THEN
    RAISE EXCEPTION 'Invalid minimum plan' USING ERRCODE = '22023';
  END IF;

  SELECT item_type, image_url INTO v_existing_type, v_existing_image
  FROM public.reward_store_items WHERE id = v_id;

  -- A product that already has an image keeps it when the caller sends none.
  v_image_url := coalesce(v_image_url, nullif(trim(coalesce(v_existing_image, '')), ''));

  IF v_image_url IS NULL AND coalesce(v_existing_type, 'frame') = 'frame' THEN
    RAISE EXCEPTION 'Catalog item image is required' USING ERRCODE = '22023';
  END IF;
  IF v_is_active AND EXISTS (
    SELECT 1 FROM public.reward_store_items
    WHERE item_type = 'frame' AND image_url = v_image_url AND id <> v_id AND is_active = true
  ) THEN
    RAISE EXCEPTION 'An active frame already uses this image' USING ERRCODE = '23505';
  END IF;

  INSERT INTO public.reward_store_items (
    id, item_type, name, name_ar, description, description_ar,
    price_points, price_coins, price_egp, image_url, css_class, min_plan,
    sort_order, is_featured, is_active, updated_at
  ) VALUES (
    v_id, 'frame', v_name, v_name_ar, coalesce(p_description, ''), coalesce(p_description_ar, ''),
    coalesce(p_price_points, 0), coalesce(p_price_coins, 0), coalesce(p_price_egp, 0), v_image_url,
    nullif(trim(coalesce(p_css_class, '')), ''), v_plan,
    coalesce(p_sort_order, 0), coalesce(p_is_featured, false), v_is_active, now()
  ) ON CONFLICT (id) DO UPDATE SET
    name = EXCLUDED.name,
    name_ar = EXCLUDED.name_ar,
    description = EXCLUDED.description,
    description_ar = EXCLUDED.description_ar,
    price_points = EXCLUDED.price_points,
    price_coins = EXCLUDED.price_coins,
    price_egp = EXCLUDED.price_egp,
    image_url = coalesce(EXCLUDED.image_url, public.reward_store_items.image_url),
    css_class = coalesce(EXCLUDED.css_class, public.reward_store_items.css_class),
    min_plan = EXCLUDED.min_plan,
    sort_order = EXCLUDED.sort_order,
    is_featured = EXCLUDED.is_featured,
    is_active = EXCLUDED.is_active,
    updated_at = now();

  RETURN jsonb_build_object('success', true, 'id', v_id, 'is_active', v_is_active);
END;
$$;

REVOKE ALL ON FUNCTION public.admin_upsert_reward_store_item(TEXT, TEXT, TEXT, TEXT, TEXT, INTEGER, NUMERIC, NUMERIC, TEXT, TEXT, TEXT, INTEGER, BOOLEAN, BOOLEAN) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.admin_upsert_reward_store_item(TEXT, TEXT, TEXT, TEXT, TEXT, INTEGER, NUMERIC, NUMERIC, TEXT, TEXT, TEXT, INTEGER, BOOLEAN, BOOLEAN) TO authenticated;
