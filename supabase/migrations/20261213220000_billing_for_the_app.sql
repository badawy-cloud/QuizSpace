-- الاشتراكات والعروض وطلبات المتجر النقدية في التطبيق (Parity: Billing/Money)
--
-- التطبيق لا يملك جلسة Supabase: يسجّل الدخول بـ Firebase، ودالة الحافة
-- mobile-firebase-session-v2 تستخرج معرّف العضو من الرمز الموثّق ثم تنادي
-- الدوال أدناه بدور الخدمة (service_role). كل دالة هنا هي توأم دالة الموقع
-- نفسها مع تغيير واحد: العضو يصل كمعامل p_actor_uid بدل قراءته من
-- auth.uid()، حتى لا تختلف قواعد التفعيل والكوبون والطلبات بين الموقع
-- والتطبيق أبدًا.
--
-- المصادر (أحدث تعريف متتبَّع لكل دالة):
--   redeem_coupon_for_user_v2     20261110212423 (+ تسجيل الاستخدام مضمّنًا
--                                 لأن record_coupon_usage تشترط auth.uid())
--   create_reward_points_order    20260728 (تقوية 20260823)
--   get_my_membership_status      20260912
--
-- أي دالة تستقبل معرّف العضو وتكون قابلة للنداء من anon/authenticated هي
-- ثغرة انتحال، لذا كل الدوال هنا لدور الخدمة فقط.
--
-- أعمدة وجهات الدفع الخاصة بالاشتراكات تُضاف فارغة عمدًا: لا تُكتب أي
-- بيانات دفع حقيقية في الكود أو الهجرة. المالك يملأ القيم مرة واحدة من
-- لوحة الإدارة/SQL (billing_instapay_handle / billing_instapay_link /
-- billing_vodafone_number في صف reward_payment_settings الافتراضي)؛ وإن
-- بقيت فارغة تعود الدالة لوجهات متجر المكافآت نفسها، وإن فرغت كلها يعرض
-- التطبيق باب الموقع بصدق بدل اختراع وجهة.
--
-- تطبيق يدوي من المالك مثل باقي ملفات 20261213*. قبل التطبيق: قراءات
-- الاشتراكات تعمل من الجداول مباشرة عبر الحافة، وتفعيل كوبون ١٠٠٪ وطلبات
-- باقات النقاط النقدية تجيب not_available فيعرض التطبيق السبب وباب الموقع،
-- ولا يدّعي نجاحًا لم يحدث. الهجرة قابلة لإعادة التشغيل (idempotent).

-- ---------------------------------------------------------------------------
-- 1) أعمدة جديدة: وجهات دفع الاشتراكات + مفتاح عدم التكرار للطلبات
-- ---------------------------------------------------------------------------

ALTER TABLE public.reward_payment_settings
  ADD COLUMN IF NOT EXISTS billing_instapay_handle TEXT NOT NULL DEFAULT '',
  ADD COLUMN IF NOT EXISTS billing_instapay_link TEXT,
  ADD COLUMN IF NOT EXISTS billing_vodafone_number TEXT NOT NULL DEFAULT '';

-- مفتاح يولّده العميل لكل محاولة إرسال: إعادة المحاولة على شبكة ضعيفة
-- تعيد الطلب المخزّن نفسه بدل كتابة طلب ثانٍ.
ALTER TABLE public.premium_requests
  ADD COLUMN IF NOT EXISTS client_request_id TEXT;

CREATE UNIQUE INDEX IF NOT EXISTS premium_requests_client_request_idx
  ON public.premium_requests (user_id, client_request_id)
  WHERE client_request_id IS NOT NULL;

ALTER TABLE public.reward_store_orders
  ADD COLUMN IF NOT EXISTS client_request_id TEXT;

CREATE UNIQUE INDEX IF NOT EXISTS reward_store_orders_client_request_idx
  ON public.reward_store_orders (user_id, client_request_id)
  WHERE client_request_id IS NOT NULL;

-- ---------------------------------------------------------------------------
-- 2) حالة العضوية لعضو بعينه (توأم get_my_membership_status)
-- ---------------------------------------------------------------------------

CREATE OR REPLACE FUNCTION public.get_my_membership_status_for(p_actor_uid TEXT)
RETURNS TABLE (
  is_premium BOOLEAN,
  plan_id TEXT,
  plan_name TEXT,
  is_lifetime BOOLEAN,
  is_founder BOOLEAN,
  renewal_date TIMESTAMPTZ,
  membership_status TEXT,
  is_expired BOOLEAN
)
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
BEGIN
  IF p_actor_uid IS NULL OR trim(p_actor_uid) = '' THEN
    RAISE EXCEPTION 'Authentication required';
  END IF;

  RETURN QUERY
  SELECT
    public.effective_membership_active(u.is_premium, u.is_lifetime, u.is_founder, u.renewal_date),
    u.plan_id,
    CASE WHEN public.effective_membership_active(u.is_premium, u.is_lifetime, u.is_founder, u.renewal_date)
      THEN u.plan_name ELSE 'Free' END,
    u.is_lifetime,
    u.is_founder,
    u.renewal_date,
    CASE
      WHEN NOT COALESCE(u.is_premium, false) THEN 'free'
      WHEN public.effective_membership_active(u.is_premium, u.is_lifetime, u.is_founder, u.renewal_date) THEN 'active'
      ELSE 'expired'
    END,
    COALESCE(u.is_premium, false) AND NOT public.effective_membership_active(u.is_premium, u.is_lifetime, u.is_founder, u.renewal_date)
  FROM public.users u
  WHERE u.uid = p_actor_uid;
END;
$$;

-- ---------------------------------------------------------------------------
-- 3) تفعيل كوبون ١٠٠٪ فورًا (توأم redeem_coupon_for_user_v2)
--    جسم الدالة الأصلية كما هو، مع تضمين تسجيل الاستخدام لأن
--    record_coupon_usage تشترط auth.uid() = p_user_id ولا جلسة هنا.
-- ---------------------------------------------------------------------------

CREATE OR REPLACE FUNCTION public.redeem_coupon_for_user_for(
  p_actor_uid TEXT,
  p_coupon_id TEXT,
  p_plan_id TEXT,
  p_order_id TEXT DEFAULT NULL
)
RETURNS TEXT
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_coupon public.coupon_codes%ROWTYPE;
  v_plan public.subscription_plans%ROWTYPE;
  v_user public.users%ROWTYPE;
  v_usage_id TEXT;
  v_start_at TIMESTAMPTZ;
  v_renewal_date TIMESTAMPTZ;
BEGIN
  IF p_actor_uid IS NULL OR trim(p_actor_uid) = '' THEN
    RAISE EXCEPTION 'Not authorized';
  END IF;

  SELECT * INTO v_coupon
  FROM public.coupon_codes
  WHERE id = trim(p_coupon_id)
  FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Coupon not found'; END IF;
  IF NOT v_coupon.is_active OR (v_coupon.expiry_date IS NOT NULL AND v_coupon.expiry_date <= now()) THEN
    RAISE EXCEPTION 'Coupon is inactive or expired';
  END IF;
  IF v_coupon.discount_percent <> 100 THEN
    RAISE EXCEPTION 'Only fully discounted coupons can activate a membership';
  END IF;
  IF v_coupon.used_count >= v_coupon.max_uses THEN RAISE EXCEPTION 'Coupon usage limit reached'; END IF;
  IF EXISTS (
    SELECT 1 FROM public.coupon_usages
    WHERE coupon_id = v_coupon.id AND user_id = p_actor_uid
  ) THEN
    RAISE EXCEPTION 'User has already used this coupon';
  END IF;

  SELECT * INTO v_plan
  FROM public.subscription_plans
  WHERE id = trim(p_plan_id) AND is_active = TRUE AND is_lifetime = FALSE
  FOR SHARE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Subscription plan is unavailable'; END IF;

  IF COALESCE(NULLIF(trim(v_coupon.applicable_plans), ''), '') <> ''
     AND NOT EXISTS (
       SELECT 1
       FROM unnest(string_to_array(lower(v_coupon.applicable_plans), ',')) AS allowed(plan)
       WHERE trim(allowed.plan) = lower(v_plan.id)
     ) THEN
    RAISE EXCEPTION 'Coupon is not valid for this plan';
  END IF;

  SELECT * INTO v_user
  FROM public.users
  WHERE uid = p_actor_uid
  FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'User profile not found'; END IF;

  IF COALESCE(v_user.is_lifetime,FALSE) OR COALESCE(v_user.is_founder,FALSE) THEN
    RAISE EXCEPTION 'Lifetime and founder memberships cannot be replaced by a coupon';
  END IF;

  IF public.effective_membership_active(
    v_user.is_premium,v_user.is_lifetime,v_user.is_founder,v_user.renewal_date
  ) AND v_user.renewal_date IS NULL THEN
    RAISE EXCEPTION 'An indefinite active membership cannot be replaced by a coupon';
  END IF;

  IF public.effective_membership_active(
    v_user.is_premium,v_user.is_lifetime,v_user.is_founder,v_user.renewal_date
  ) THEN
    v_start_at := GREATEST(now(),v_user.renewal_date);
  ELSE
    v_start_at := now();
  END IF;
  v_renewal_date := v_start_at + make_interval(months => GREATEST(1,v_plan.duration_months));

  PERFORM set_config('app.allow_subscription_update','on',TRUE);

  -- تسجيل الاستخدام (نفس فحوص record_coupon_usage، تحت قفل صف الكوبون).
  v_usage_id := 'cu_' || extract(epoch from clock_timestamp())::bigint
    || '_' || substr(md5(random()::text), 1, 8);
  INSERT INTO public.coupon_usages (id, coupon_id, user_id, discount_percent, plan_id, order_id)
  VALUES (v_usage_id, v_coupon.id, p_actor_uid, v_coupon.discount_percent, v_plan.id,
          NULLIF(trim(p_order_id),''));
  UPDATE public.coupon_codes SET used_count = used_count + 1 WHERE id = v_coupon.id;

  UPDATE public.users
  SET is_premium = TRUE,
      plan_name = v_plan.name,
      plan_id = v_plan.id,
      is_lifetime = FALSE,
      is_founder = FALSE,
      renewal_date = v_renewal_date,
      updated_at = now()
  WHERE uid = p_actor_uid;

  RETURN v_usage_id;
END;
$$;

-- ---------------------------------------------------------------------------
-- 4) طلب باقة نقاط نقدًا (توأم create_reward_points_order)
--    المبلغ والنقاط من صف العنصر في قاعدة البيانات، لا من العميل أبدًا.
-- ---------------------------------------------------------------------------

CREATE OR REPLACE FUNCTION public.create_reward_points_order_for(
  p_actor_uid TEXT,
  p_item_id TEXT,
  p_payment_method TEXT,
  p_payment_reference TEXT DEFAULT NULL,
  p_receipt_url TEXT DEFAULT NULL,
  p_client_request_id TEXT DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql AS $$
DECLARE
  v_item public.reward_store_items%ROWTYPE;
  v_order public.reward_store_orders%ROWTYPE;
BEGIN
  IF p_actor_uid IS NULL OR trim(p_actor_uid) = '' THEN
    RAISE EXCEPTION 'Authentication required';
  END IF;
  -- إعادة محاولة بنفس المفتاح تعيد الطلب المخزّن بدل طلب ثانٍ.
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
  SELECT * INTO v_item FROM public.reward_store_items
  WHERE id = trim(p_item_id) AND is_active = true AND item_type = 'points_bundle';
  IF NOT FOUND THEN RAISE EXCEPTION 'Points bundle not found'; END IF;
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
$$ LANGUAGE plpgsql SECURITY DEFINER SET search_path = public;

-- ---------------------------------------------------------------------------
-- 5) الصلاحيات: دور الخدمة فقط
-- ---------------------------------------------------------------------------

REVOKE ALL ON FUNCTION public.get_my_membership_status_for(TEXT)
  FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.redeem_coupon_for_user_for(TEXT, TEXT, TEXT, TEXT)
  FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.create_reward_points_order_for(TEXT, TEXT, TEXT, TEXT, TEXT, TEXT)
  FROM PUBLIC, anon, authenticated;

GRANT EXECUTE ON FUNCTION public.get_my_membership_status_for(TEXT) TO service_role;
GRANT EXECUTE ON FUNCTION public.redeem_coupon_for_user_for(TEXT, TEXT, TEXT, TEXT) TO service_role;
GRANT EXECUTE ON FUNCTION public.create_reward_points_order_for(TEXT, TEXT, TEXT, TEXT, TEXT, TEXT) TO service_role;

NOTIFY pgrst, 'reload schema';
