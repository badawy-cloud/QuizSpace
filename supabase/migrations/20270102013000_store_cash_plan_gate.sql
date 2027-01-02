-- Store cash orders: min_plan gate (2 Jan 2027, half-hour audit).
--
-- create_reward_points_order / _for never checked the item's min_plan:
-- a plan-gated points bundle could be ordered for cash by a free
-- member (the app also routed gated cash rows straight to the transfer
-- sheet), while purchase_reward_item refused the same member. The
-- member transferred money against an order that should never have
-- opened. Both functions are recreated verbatim from their latest
-- definition (20270101040000) with the single membership_rank check
-- added after the item lookup — in the _for twin that is after the
-- idempotent-retry return, so a retry of an already-stored order still
-- answers deduplicated instead of raising.
--
-- Idempotent: CREATE OR REPLACE + grants only; re-running is a no-op.

CREATE OR REPLACE FUNCTION public.create_reward_points_order(
  p_item_id TEXT, p_payment_method TEXT,
  p_payment_reference TEXT DEFAULT NULL, p_receipt_url TEXT DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_user_id TEXT := auth.uid()::text;
  v_item public.reward_store_items%ROWTYPE;
  v_order public.reward_store_orders%ROWTYPE;
BEGIN
  IF v_user_id IS NULL THEN RAISE EXCEPTION 'Authentication required'; END IF;
  IF p_item_id IS NULL OR length(trim(p_item_id)) = 0 OR length(p_item_id) > 100 THEN RAISE EXCEPTION 'Invalid store item'; END IF;
  IF p_payment_method NOT IN ('vodafone_cash', 'instapay') THEN RAISE EXCEPTION 'Unsupported payment method'; END IF;
  IF p_payment_reference IS NOT NULL AND length(trim(p_payment_reference)) > 200 THEN RAISE EXCEPTION 'Payment reference is too long'; END IF;
  IF p_receipt_url IS NOT NULL AND length(p_receipt_url) > 1500000 THEN RAISE EXCEPTION 'Receipt is too large'; END IF;
  IF (SELECT count(*) FROM public.reward_store_orders
      WHERE user_id = v_user_id AND status = 'pending') >= 3 THEN
    RAISE EXCEPTION 'too_many_pending_orders' USING ERRCODE = 'P0001';
  END IF;
  SELECT * INTO v_item FROM public.reward_store_items
  WHERE id = trim(p_item_id) AND is_active = true AND item_type = 'points_bundle';
  IF NOT FOUND THEN RAISE EXCEPTION 'Points bundle not found'; END IF;
  -- Plan gate (2 Jan 2027): a cash order is a purchase like any other;
  -- min_plan binds before money moves, exactly as purchase_reward_item.
  IF public.membership_rank(v_user_id) < public.reward_plan_rank(v_item.min_plan) THEN
    RAISE EXCEPTION 'This item requires a higher membership plan';
  END IF;
  INSERT INTO public.reward_store_orders (user_id, item_id, order_type, amount_points, amount_egp, payment_method, payment_reference, receipt_url)
  VALUES (v_user_id, v_item.id, 'points_purchase', v_item.reward_points, v_item.price_egp, p_payment_method, NULLIF(trim(p_payment_reference), ''), p_receipt_url)
  RETURNING * INTO v_order;
  RETURN jsonb_build_object('success', true, 'order_id', v_order.id, 'status', v_order.status, 'amount_egp', v_order.amount_egp, 'reward_points', v_item.reward_points);
END;
$$;
REVOKE ALL ON FUNCTION public.create_reward_points_order(TEXT,TEXT,TEXT,TEXT) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.create_reward_points_order(TEXT,TEXT,TEXT,TEXT) TO authenticated;

CREATE OR REPLACE FUNCTION public.create_reward_points_order_for(
  p_actor_uid TEXT, p_item_id TEXT, p_payment_method TEXT,
  p_payment_reference TEXT DEFAULT NULL, p_receipt_url TEXT DEFAULT NULL,
  p_client_request_id TEXT DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_item public.reward_store_items%ROWTYPE;
  v_order public.reward_store_orders%ROWTYPE;
BEGIN
  IF p_actor_uid IS NULL OR trim(p_actor_uid) = '' THEN
    RAISE EXCEPTION 'Authentication required';
  END IF;
  IF NULLIF(trim(COALESCE(p_client_request_id, '')), '') IS NOT NULL THEN
    SELECT * INTO v_order FROM public.reward_store_orders
    WHERE user_id = p_actor_uid AND client_request_id = trim(p_client_request_id);
    IF FOUND THEN
      RETURN jsonb_build_object('success', true, 'order_id', v_order.id,
        'status', v_order.status, 'amount_egp', v_order.amount_egp,
        'reward_points', v_order.amount_points, 'deduplicated', true);
    END IF;
  END IF;
  IF p_item_id IS NULL OR length(trim(p_item_id)) = 0 OR length(p_item_id) > 100 THEN
    RAISE EXCEPTION 'Invalid store item';
  END IF;
  IF p_payment_method NOT IN ('vodafone_cash', 'instapay') THEN
    RAISE EXCEPTION 'Unsupported payment method';
  END IF;
  IF p_payment_reference IS NOT NULL AND length(trim(p_payment_reference)) > 200 THEN
    RAISE EXCEPTION 'Payment reference is too long';
  END IF;
  IF p_receipt_url IS NOT NULL AND length(p_receipt_url) > 1500000 THEN
    RAISE EXCEPTION 'Receipt is too large';
  END IF;
  IF (SELECT count(*) FROM public.reward_store_orders
      WHERE user_id = p_actor_uid AND status = 'pending') >= 3 THEN
    RAISE EXCEPTION 'too_many_pending_orders' USING ERRCODE = 'P0001';
  END IF;
  SELECT * INTO v_item FROM public.reward_store_items
  WHERE id = trim(p_item_id) AND is_active = true AND item_type = 'points_bundle';
  IF NOT FOUND THEN RAISE EXCEPTION 'Points bundle not found'; END IF;
  -- Plan gate (2 Jan 2027): a cash order is a purchase like any other;
  -- min_plan binds before money moves, exactly as purchase_reward_item.
  IF public.membership_rank(p_actor_uid) < public.reward_plan_rank(v_item.min_plan) THEN
    RAISE EXCEPTION 'This item requires a higher membership plan';
  END IF;
  INSERT INTO public.reward_store_orders
    (user_id, item_id, order_type, amount_points, amount_egp, payment_method,
     payment_reference, receipt_url, client_request_id)
  VALUES (p_actor_uid, v_item.id, 'points_purchase', v_item.reward_points,
          v_item.price_egp, p_payment_method,
          NULLIF(trim(p_payment_reference), ''), p_receipt_url,
          NULLIF(trim(COALESCE(p_client_request_id, '')), ''))
  RETURNING * INTO v_order;
  RETURN jsonb_build_object('success', true, 'order_id', v_order.id,
    'status', v_order.status, 'amount_egp', v_order.amount_egp,
    'reward_points', v_item.reward_points);
END;
$$;
REVOKE ALL ON FUNCTION public.create_reward_points_order_for(TEXT,TEXT,TEXT,TEXT,TEXT,TEXT)
  FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.create_reward_points_order_for(TEXT,TEXT,TEXT,TEXT,TEXT,TEXT)
  TO service_role;

NOTIFY pgrst, 'reload schema';
