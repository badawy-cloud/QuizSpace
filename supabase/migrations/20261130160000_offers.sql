-- Offers: admin-managed promotions shown on #/dashboard/offers and #/offer/<slug>.
-- Additive only: new table, new storage bucket, new functions. No existing table is changed.

CREATE TABLE IF NOT EXISTS public.offers (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  slug TEXT NOT NULL UNIQUE CHECK (slug ~ '^[a-z0-9][a-z0-9-]{2,59}$'),
  title_ar TEXT NOT NULL DEFAULT '',
  title_en TEXT NOT NULL DEFAULT '',
  body_ar TEXT NOT NULL DEFAULT '',
  body_en TEXT NOT NULL DEFAULT '',
  image_url TEXT,
  size TEXT NOT NULL DEFAULT 'medium' CHECK (size IN ('small', 'medium', 'large')),
  status TEXT NOT NULL DEFAULT 'draft' CHECK (status IN ('draft', 'published')),
  coupon_id TEXT REFERENCES public.coupon_codes(id) ON DELETE SET NULL,
  sort_order INTEGER NOT NULL DEFAULT 0,
  notified_at TIMESTAMPTZ,
  created_by TEXT,
  created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT now()
);

CREATE INDEX IF NOT EXISTS idx_offers_status_order ON public.offers (status, sort_order);

ALTER TABLE public.offers ENABLE ROW LEVEL SECURITY;

-- Reads: published rows for everyone (guests included), every row for admins.
-- Writes go through the admin_* functions below; there are no insert/update/delete policies.
DROP POLICY IF EXISTS offers_read_published ON public.offers;
CREATE POLICY offers_read_published ON public.offers
  FOR SELECT TO anon, authenticated
  USING (status = 'published' OR public.current_user_is_admin());

REVOKE ALL ON public.offers FROM PUBLIC, anon, authenticated;
GRANT SELECT ON public.offers TO anon, authenticated;

-- Storage bucket for offer images (public read, admin-only writes).
INSERT INTO storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
VALUES ('offers', 'offers', true, 10485760,
        ARRAY['image/jpeg', 'image/png', 'image/webp', 'image/gif', 'image/avif'])
ON CONFLICT (id) DO NOTHING;

DROP POLICY IF EXISTS offers_images_public_read ON storage.objects;
CREATE POLICY offers_images_public_read ON storage.objects
  FOR SELECT TO anon, authenticated USING (bucket_id = 'offers');

DROP POLICY IF EXISTS offers_images_admin_insert ON storage.objects;
CREATE POLICY offers_images_admin_insert ON storage.objects
  FOR INSERT TO authenticated
  WITH CHECK (bucket_id = 'offers' AND public.current_user_is_admin());

DROP POLICY IF EXISTS offers_images_admin_update ON storage.objects;
CREATE POLICY offers_images_admin_update ON storage.objects
  FOR UPDATE TO authenticated
  USING (bucket_id = 'offers' AND public.current_user_is_admin())
  WITH CHECK (bucket_id = 'offers' AND public.current_user_is_admin());

DROP POLICY IF EXISTS offers_images_admin_delete ON storage.objects;
CREATE POLICY offers_images_admin_delete ON storage.objects
  FOR DELETE TO authenticated
  USING (bucket_id = 'offers' AND public.current_user_is_admin());

-- Public list: published offers in the admin's order. Never returns the coupon code.
CREATE OR REPLACE FUNCTION public.get_published_offers()
RETURNS TABLE (
  id UUID, slug TEXT, title_ar TEXT, title_en TEXT, body_ar TEXT, body_en TEXT,
  image_url TEXT, size TEXT, sort_order INTEGER, has_coupon BOOLEAN, discount_percent INTEGER
)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public AS $$
  SELECT o.id, o.slug, o.title_ar, o.title_en, o.body_ar, o.body_en, o.image_url, o.size,
         o.sort_order, (c.id IS NOT NULL AND COALESCE(c.is_active, true)), c.discount_percent
  FROM public.offers o
  LEFT JOIN public.coupon_codes c ON c.id = o.coupon_id
  WHERE o.status = 'published'
  ORDER BY o.sort_order ASC, o.created_at DESC;
$$;

-- One published offer by slug, with the linked coupon code (this is the shareable link).
CREATE OR REPLACE FUNCTION public.get_offer_by_slug(p_slug TEXT)
RETURNS TABLE (
  id UUID, slug TEXT, title_ar TEXT, title_en TEXT, body_ar TEXT, body_en TEXT,
  image_url TEXT, size TEXT, coupon_code TEXT, discount_percent INTEGER
)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public AS $$
  SELECT o.id, o.slug, o.title_ar, o.title_en, o.body_ar, o.body_en, o.image_url, o.size,
         CASE WHEN c.id IS NOT NULL AND COALESCE(c.is_active, true) THEN c.code END,
         c.discount_percent
  FROM public.offers o
  LEFT JOIN public.coupon_codes c ON c.id = o.coupon_id
  WHERE o.status = 'published' AND o.slug = lower(trim(p_slug))
  LIMIT 1;
$$;

-- Admin: every offer, including drafts.
CREATE OR REPLACE FUNCTION public.admin_list_offers()
RETURNS SETOF public.offers
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public AS $$
BEGIN
  IF NOT public.current_user_is_admin() THEN RAISE EXCEPTION 'Admin access required'; END IF;
  RETURN QUERY SELECT * FROM public.offers ORDER BY sort_order ASC, created_at DESC;
END;$$;

-- Admin: create or update. Returns the saved row.
-- When the offer is published for the first time and p_notify is true, one notification
-- per user is inserted (type 'promotion'); the existing pg_net trigger turns each into a push.
-- notified_at guarantees this happens once per offer.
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
    v_body := COALESCE(NULLIF(left(v_row.body_ar, 160), ''), NULLIF(left(v_row.body_en, 160), ''), v_title);
    INSERT INTO public.notifications (id, user_id, type, title, body, sender_name, link, is_read, created_at)
    SELECT 'notif-offer-' || gen_random_uuid()::text, u.uid::text, 'promotion',
           '🎁 ' || v_title, v_body, 'QuizSpace', '/#/dashboard/offers', false, now()
    FROM public.users AS u
    WHERE u.uid IS NOT NULL;
  END IF;

  RETURN v_row;
END;$$;

CREATE OR REPLACE FUNCTION public.admin_delete_offer(p_id UUID)
RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
BEGIN
  IF NOT public.current_user_is_admin() THEN RAISE EXCEPTION 'Admin access required'; END IF;
  DELETE FROM public.offers WHERE id = p_id;
END;$$;

-- Admin: new order = position in the array.
CREATE OR REPLACE FUNCTION public.admin_reorder_offers(p_ids UUID[])
RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
BEGIN
  IF NOT public.current_user_is_admin() THEN RAISE EXCEPTION 'Admin access required'; END IF;
  UPDATE public.offers o SET sort_order = t.ord - 1
  FROM unnest(p_ids) WITH ORDINALITY AS t(id, ord)
  WHERE o.id = t.id;
END;$$;

REVOKE ALL ON FUNCTION public.get_published_offers() FROM PUBLIC;
REVOKE ALL ON FUNCTION public.get_offer_by_slug(TEXT) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.admin_list_offers() FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.admin_save_offer(JSONB, BOOLEAN) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.admin_delete_offer(UUID) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.admin_reorder_offers(UUID[]) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.get_published_offers() TO anon, authenticated;
GRANT EXECUTE ON FUNCTION public.get_offer_by_slug(TEXT) TO anon, authenticated;
GRANT EXECUTE ON FUNCTION public.admin_list_offers() TO authenticated;
GRANT EXECUTE ON FUNCTION public.admin_save_offer(JSONB, BOOLEAN) TO authenticated;
GRANT EXECUTE ON FUNCTION public.admin_delete_offer(UUID) TO authenticated;
GRANT EXECUTE ON FUNCTION public.admin_reorder_offers(UUID[]) TO authenticated;

NOTIFY pgrst, 'reload schema';
