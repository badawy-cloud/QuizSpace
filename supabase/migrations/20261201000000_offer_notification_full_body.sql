-- Offers: notifications keep the full offer text and deep-link to their own offer page.
-- The first version of admin_save_offer (20261130160000_offers.sql) cut the body at 160
-- characters and linked every offer notification to the generic offers list, so tapping the
-- notification could never show the full offer. This replaces only that function; no tables
-- change. Grants on the existing function are preserved by CREATE OR REPLACE.

CREATE OR REPLACE FUNCTION public.admin_save_offer(p_offer JSONB, p_notify BOOLEAN DEFAULT true)
RETURNS public.offers
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE
  v_id UUID;
  v_row public.offers;
  v_status TEXT := COALESCE(NULLIF(p_offer->>'status', ''), 'draft');
  v_title TEXT;
  v_body TEXT;
BEGIN
  IF NOT public.current_user_is_admin() THEN RAISE EXCEPTION 'Admin access required'; END IF;
  IF p_offer IS NULL OR COALESCE(trim(p_offer->>'slug'), '') = '' THEN
    RAISE EXCEPTION 'Offer slug is required';
  END IF;
  IF v_status NOT IN ('draft', 'published') THEN RAISE EXCEPTION 'Invalid offer status'; END IF;
  IF v_status = 'published'
     AND COALESCE(trim(p_offer->>'title_ar'), '') = '' AND COALESCE(trim(p_offer->>'title_en'), '') = '' THEN
    RAISE EXCEPTION 'A published offer needs a title';
  END IF;

  v_id := NULLIF(p_offer->>'id', '')::uuid;

  IF v_id IS NULL THEN
    INSERT INTO public.offers (slug, title_ar, title_en, body_ar, body_en, image_url, size, status,
                               coupon_id, sort_order, created_by)
    VALUES (lower(trim(p_offer->>'slug')),
            COALESCE(trim(p_offer->>'title_ar'), ''), COALESCE(trim(p_offer->>'title_en'), ''),
            COALESCE(p_offer->>'body_ar', ''), COALESCE(p_offer->>'body_en', ''),
            NULLIF(p_offer->>'image_url', ''),
            COALESCE(NULLIF(p_offer->>'size', ''), 'medium'), v_status,
            NULLIF(p_offer->>'coupon_id', ''),
            COALESCE((SELECT max(sort_order) + 1 FROM public.offers), 0),
            auth.uid()::text)
    RETURNING * INTO v_row;
  ELSE
    UPDATE public.offers SET
      slug = lower(trim(p_offer->>'slug')),
      title_ar = COALESCE(trim(p_offer->>'title_ar'), ''),
      title_en = COALESCE(trim(p_offer->>'title_en'), ''),
      body_ar = COALESCE(p_offer->>'body_ar', ''),
      body_en = COALESCE(p_offer->>'body_en', ''),
      image_url = NULLIF(p_offer->>'image_url', ''),
      size = COALESCE(NULLIF(p_offer->>'size', ''), 'medium'),
      status = v_status,
      coupon_id = NULLIF(p_offer->>'coupon_id', ''),
      updated_at = now()
    WHERE id = v_id
    RETURNING * INTO v_row;
    IF NOT FOUND THEN RAISE EXCEPTION 'Offer not found'; END IF;
  END IF;

  IF v_row.status = 'published' AND v_row.notified_at IS NULL AND COALESCE(p_notify, false) THEN
    UPDATE public.offers SET notified_at = now() WHERE id = v_row.id AND notified_at IS NULL
    RETURNING * INTO v_row;
    v_title := COALESCE(NULLIF(v_row.title_ar, ''), v_row.title_en);
    -- Full offer text (no 160-character cut) and a link to this offer's own page.
    v_body := COALESCE(NULLIF(v_row.body_ar, ''), NULLIF(v_row.body_en, ''), v_title);
    INSERT INTO public.notifications (id, user_id, type, title, body, sender_name, link, is_read, created_at)
    SELECT 'notif-offer-' || gen_random_uuid()::text, u.uid::text, 'promotion',
           '🎁 ' || v_title, v_body, 'QuizSpace', '/#/offer/' || v_row.slug, false, now()
    FROM public.users AS u
    WHERE u.uid IS NOT NULL;
  END IF;

  RETURN v_row;
END;$$;
