-- الإدارة من الهاتف (Parity: Admin-on-phone)
-- =====================================================
-- التطبيق لا يملك جلسة Supabase: يدخل بـ Firebase، ودالة الحافة
-- (mobile-firebase-session-v2) تحلّ معرّف العضو من الرمز الموثّق ثم تنادي
-- هذه الدوال بدور الخدمة. لذلك كل دالة هنا تستقبل المشرف صراحة في
-- p_actor_uid بدل قراءته من auth.uid() كما تفعل نسخ الموقع، وتتحقق بنفسها
-- أن هذا العضو مشرف (users.is_admin أو حساب السوبر أدمن) قبل أي تنفيذ —
-- لا ثقة أبدًا بما يرسله العميل عن نفسه.
--
-- القواعد منسوخة من أحدث تعريف متتبَّع لكل دالة موقع:
--   grade_quiz_essay_attempt        20261030100000 (مع حارس: المعلّقة فقط،
--                                   حتى لا تُرصد الدرجة ونقاطها مرتين)
--   approve_premium_request         20261204120000 (تجربة/مدفوع/كوبون ذرّيًا)
--   admin_review_reward_order       خط الأساس الموحّد 20260728
--   broadcast_platform_notification خط الأساس الموحّد 20260728
--                                   (لكل الأعضاء عدا المرسل؛ لا استهداف آخر
--                                   في عقد الموقع، فلا نخترع استهدافًا هنا)
--   update_platform_settings        خط الأساس الموحّد 20260728
-- رفض طلب الاشتراك على الموقع تحديث مباشر على الجدول؛ هنا دالة بنفس
-- الأثر (الحالة + السبب) زائد إشعار للعضو بالسبب وتوثيق المراجِع.
-- بلاغات المحتوى (content_reports من حزمة المجتمع 20261214000000) لم يكن
-- لها أي مسار مراجعة؛ دالة الحسم هنا تغلق البلاغ وتحذف المنشور/الرسالة
-- اختياريًا في معاملة واحدة. حذف منشور المشرف متاح أصلًا عبر
-- delete_community_post_for؛ حذف رسالة غيره لم يكن متاحًا (المرسل فقط).
--
-- دالة تستقبل العضو وقابلة للنداء من anon/authenticated هي ثغرة انتحال،
-- فكل ما هنا لدور الخدمة فقط.
--
-- تطبيق يدوي من المالك مثل باقي ملفات 20261213*/20261214*. قبل تطبيقه:
-- قوائم الانتظار والقراءات تعمل من الجداول مباشرة عبر الحافة، وكل كتابة
-- هنا تجيب not_available فيعرض التطبيق السبب بصدق ولا يدّعي نجاحًا.
-- الملف آمن لإعادة التشغيل (idempotent).

-- ---------------------------------------------------------------------------
-- 0) توثيق المراجعة + سجل إجراءات المشرف (audit)
-- ---------------------------------------------------------------------------
ALTER TABLE public.premium_requests
  ADD COLUMN IF NOT EXISTS reviewed_by TEXT,
  ADD COLUMN IF NOT EXISTS reviewed_at TIMESTAMPTZ;

-- content_reports يأتي من حزمة المجتمع؛ إن لم تُطبَّق بعد فلا نكسر هذا
-- الملف — أعمدة الحسم تُضاف فقط إن وُجد الجدول، ودالة الحسم أدناه تتحقق
-- من وجوده وقت النداء.
DO $$
BEGIN
  IF to_regclass('public.content_reports') IS NOT NULL THEN
    ALTER TABLE public.content_reports
      ADD COLUMN IF NOT EXISTS resolved_by TEXT,
      ADD COLUMN IF NOT EXISTS resolved_at TIMESTAMPTZ,
      ADD COLUMN IF NOT EXISTS resolution_note TEXT NOT NULL DEFAULT '';
  END IF;
END $$;

CREATE TABLE IF NOT EXISTS public.admin_action_log (
  id TEXT PRIMARY KEY,
  actor_uid TEXT NOT NULL,
  action TEXT NOT NULL,
  target_type TEXT NOT NULL DEFAULT '',
  target_id TEXT NOT NULL DEFAULT '',
  details JSONB NOT NULL DEFAULT '{}'::jsonb,
  created_at TIMESTAMPTZ NOT NULL DEFAULT now()
);

CREATE INDEX IF NOT EXISTS idx_admin_action_log_created
  ON public.admin_action_log (created_at DESC);

ALTER TABLE public.admin_action_log ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.admin_action_log FROM PUBLIC, anon, authenticated;

-- فحص المشرف الموحّد لهذه الحزمة: نفس تعريف admin_quiz_actor_is_admin
-- (20261210180000) و community_actor_is_admin (20261214000000).
CREATE OR REPLACE FUNCTION public.admin_actor_is_admin(p_actor_uid TEXT)
RETURNS BOOLEAN
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
  SELECT p_actor_uid IS NOT NULL AND (
    p_actor_uid = '00000000-0000-4000-8000-000000000001'
    OR EXISTS (
      SELECT 1 FROM public.users
      WHERE uid = p_actor_uid AND is_admin = true
    )
  );
$$;

-- ---------------------------------------------------------------------------
-- 1) تصحيح مقالي: توأم grade_quiz_essay_attempt للمشرف فقط من التطبيق.
--    (على الموقع المنشئ أو المشرف؛ مسار الهاتف إداري فقط بقرار الحزمة.)
-- ---------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.grade_quiz_essay_attempt_for(
  p_actor_uid TEXT,
  p_completion_id TEXT,
  p_is_guest BOOLEAN,
  p_awarded_score INTEGER,
  p_feedback TEXT DEFAULT ''
)
RETURNS BOOLEAN
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_quiz_id TEXT;
  v_quiz_title TEXT;
  v_taker_id TEXT;
  v_total_questions INTEGER;
  v_old_score INTEGER;
  v_review_status TEXT;
  v_new_xp INTEGER := 0;
BEGIN
  IF NOT public.admin_actor_is_admin(p_actor_uid) THEN
    RAISE EXCEPTION 'not_admin' USING ERRCODE = '42501';
  END IF;
  IF p_completion_id IS NULL OR char_length(trim(p_completion_id)) = 0
     OR char_length(p_completion_id) > 256 THEN
    RAISE EXCEPTION 'validation' USING ERRCODE = '22023';
  END IF;
  IF char_length(COALESCE(p_feedback, '')) > 2000 THEN
    RAISE EXCEPTION 'validation' USING ERRCODE = '22023';
  END IF;

  IF p_is_guest THEN
    SELECT g.quiz_id, q.title, g.guest_id, g.total_questions, g.score,
           g.review_status
      INTO v_quiz_id, v_quiz_title, v_taker_id, v_total_questions,
           v_old_score, v_review_status
      FROM public.guest_quiz_attempts g
      JOIN public.quizzes q ON q.id = g.quiz_id
     WHERE g.id = p_completion_id
     FOR UPDATE;
  ELSE
    SELECT c.quiz_id, q.title, c.taker_id, c.total_questions, c.score,
           c.review_status
      INTO v_quiz_id, v_quiz_title, v_taker_id, v_total_questions,
           v_old_score, v_review_status
      FROM public.completions c
      JOIN public.quizzes q ON q.id = c.quiz_id
     WHERE c.id = p_completion_id
     FOR UPDATE;
  END IF;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'not_found' USING ERRCODE = 'P0002';
  END IF;
  -- المعلّقة فقط: رصد ثانٍ كان سيضيف فرق النقاط من جديد.
  IF v_review_status IS DISTINCT FROM 'pending_creator_review' THEN
    RAISE EXCEPTION 'already_reviewed' USING ERRCODE = 'P0001';
  END IF;
  IF p_awarded_score IS NULL OR p_awarded_score < 0
     OR p_awarded_score > v_total_questions THEN
    RAISE EXCEPTION 'validation' USING ERRCODE = '22023';
  END IF;

  IF p_is_guest THEN
    UPDATE public.guest_quiz_attempts
       SET score = p_awarded_score,
           review_status = 'completed',
           creator_feedback = COALESCE(p_feedback, ''),
           reviewed_at = now(),
           reviewed_by = p_actor_uid
     WHERE id = p_completion_id;

    UPDATE public.guest_quiz_attempts SET is_best = false
     WHERE quiz_id = v_quiz_id AND guest_id = v_taker_id;
    UPDATE public.guest_quiz_attempts SET is_best = true
     WHERE id = (
       SELECT id FROM public.guest_quiz_attempts
        WHERE quiz_id = v_quiz_id AND guest_id = v_taker_id
        ORDER BY score DESC, created_at ASC LIMIT 1
     );
  ELSE
    PERFORM set_config('quizspace.internal_completion_write', 'on', true);
    UPDATE public.completions
       SET score = p_awarded_score,
           review_status = 'completed',
           creator_feedback = COALESCE(p_feedback, ''),
           reviewed_at = now(),
           reviewed_by = p_actor_uid
     WHERE id = p_completion_id;

    UPDATE public.completions SET is_best = false
     WHERE quiz_id = v_quiz_id AND taker_id = v_taker_id;
    UPDATE public.completions SET is_best = true
     WHERE id = (
       SELECT id FROM public.completions
        WHERE quiz_id = v_quiz_id AND taker_id = v_taker_id
        ORDER BY score DESC, created_at ASC LIMIT 1
     );

    IF p_awarded_score > v_old_score THEN
      v_new_xp := (p_awarded_score - v_old_score) * 10;
      UPDATE public.users SET xp = COALESCE(xp, 0) + v_new_xp,
             updated_at = now()
       WHERE uid = v_taker_id;
    END IF;
    PERFORM set_config('quizspace.internal_completion_write', 'off', true);

    BEGIN
      INSERT INTO public.notifications (user_id, title, body, link, type)
      VALUES (
        v_taker_id,
        'تم تصحيح إجابتك المقالية',
        'راجعت الإدارة إجابتك المقالية في «' || v_quiz_title ||
          '» ورصدت درجتك النهائية: ' || p_awarded_score ||
          ' من ' || v_total_questions,
        '/quiz/' || v_quiz_id,
        'quiz'
      );
    EXCEPTION WHEN OTHERS THEN
      NULL;
    END;
  END IF;

  RETURN true;
EXCEPTION WHEN OTHERS THEN
  PERFORM set_config('quizspace.internal_completion_write', 'off', true);
  RAISE;
END;
$$;

-- ---------------------------------------------------------------------------
-- 2) قبول طلب اشتراك: توأم approve_premium_request (20261204120000).
--    العضو يُشتق من صف الطلب نفسه، لا من العميل.
-- ---------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.approve_premium_request_for(
  p_actor_uid TEXT,
  p_request_id TEXT
)
RETURNS VOID
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_user_id TEXT;
  v_plan_name TEXT;
  v_payment_screenshot TEXT;
  v_status TEXT;
  v_coupon_id TEXT;
  v_trial_duration SMALLINT;
  v_user_plan_id TEXT;
  v_plan_id TEXT;
BEGIN
  IF NOT public.admin_actor_is_admin(p_actor_uid) THEN
    RAISE EXCEPTION 'not_admin' USING ERRCODE = '42501';
  END IF;
  IF p_request_id IS NULL OR char_length(trim(p_request_id)) = 0
     OR char_length(p_request_id) > 256 THEN
    RAISE EXCEPTION 'validation' USING ERRCODE = '22023';
  END IF;

  SELECT user_id, plan_name, payment_screenshot, status, coupon_id
    INTO v_user_id, v_plan_name, v_payment_screenshot, v_status, v_coupon_id
  FROM public.premium_requests
  WHERE id = p_request_id
  FOR UPDATE;

  IF v_user_id IS NULL THEN
    RAISE EXCEPTION 'not_found' USING ERRCODE = 'P0002';
  END IF;
  IF lower(COALESCE(v_status, '')) <> 'pending' THEN
    RAISE EXCEPTION 'already_reviewed' USING ERRCODE = 'P0001';
  END IF;

  IF v_payment_screenshot ~ '^TRIAL_OFFER_(7|14|30)_DAYS$' THEN
    v_trial_duration :=
      (regexp_match(v_payment_screenshot, '^TRIAL_OFFER_(7|14|30)_DAYS$'))[1]::smallint;
  END IF;

  SELECT plan_id INTO v_user_plan_id
  FROM public.users
  WHERE uid = v_user_id
  FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'not_found' USING ERRCODE = 'P0002';
  END IF;

  IF v_trial_duration IS NOT NULL
     AND public.user_has_live_paid_plan(v_user_id) THEN
    RAISE EXCEPTION 'trial_cannot_replace_paid' USING ERRCODE = 'P0001';
  END IF;
  IF v_trial_duration IS NOT NULL
     AND public.user_has_used_trial(v_user_id) THEN
    RAISE EXCEPTION 'trial_already_used' USING ERRCODE = 'P0001';
  END IF;

  PERFORM set_config('app.allow_subscription_update', 'on', true);

  UPDATE public.premium_requests
  SET status = 'approved',
      reject_reason = NULL,
      reviewed_by = p_actor_uid,
      reviewed_at = now(),
      updated_at = now()
  WHERE id = p_request_id;

  IF v_trial_duration IS NOT NULL THEN
    UPDATE public.users
    SET is_premium = true,
        plan_name = v_plan_name,
        plan_id = format('trial_%sd', v_trial_duration),
        is_lifetime = false,
        is_founder = false,
        renewal_date = now() + make_interval(days => v_trial_duration),
        updated_at = now()
    WHERE uid = v_user_id;
  ELSE
    v_plan_id := CASE
      WHEN v_plan_name ILIKE '%diamond%' OR v_plan_name ILIKE '%ماسي%'
        THEN 'diamond'
      WHEN v_plan_name ILIKE '%gold%' OR v_plan_name ILIKE '%ذهبي%'
        THEN 'gold'
      WHEN v_plan_name ILIKE '%silver%' OR v_plan_name ILIKE '%فضي%'
        THEN 'silver'
      ELSE coalesce(v_user_plan_id, 'gold')
    END;

    UPDATE public.users
    SET is_premium = true,
        plan_name = v_plan_name,
        plan_id = v_plan_id,
        is_lifetime = false,
        is_founder = v_plan_id = 'diamond',
        renewal_date = now() + interval '30 days',
        updated_at = now()
    WHERE uid = v_user_id;
  END IF;

  IF v_coupon_id IS NOT NULL THEN
    PERFORM public.record_coupon_usage_admin(
      v_coupon_id,
      v_user_id,
      coalesce(v_plan_id, v_plan_name),
      p_request_id
    );
  END IF;
END;
$$;

-- رفض طلب اشتراك: أثر الموقع نفسه + سبب موثّق + إشعار للعضو.
CREATE OR REPLACE FUNCTION public.reject_premium_request_for(
  p_actor_uid TEXT,
  p_request_id TEXT,
  p_reason TEXT
)
RETURNS VOID
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_user_id TEXT;
  v_status TEXT;
  v_plan_name TEXT;
  v_reason TEXT := trim(COALESCE(p_reason, ''));
BEGIN
  IF NOT public.admin_actor_is_admin(p_actor_uid) THEN
    RAISE EXCEPTION 'not_admin' USING ERRCODE = '42501';
  END IF;
  IF p_request_id IS NULL OR char_length(trim(p_request_id)) = 0
     OR char_length(p_request_id) > 256
     OR char_length(v_reason) NOT BETWEEN 1 AND 500 THEN
    RAISE EXCEPTION 'validation' USING ERRCODE = '22023';
  END IF;

  SELECT user_id, status, plan_name
    INTO v_user_id, v_status, v_plan_name
  FROM public.premium_requests
  WHERE id = p_request_id
  FOR UPDATE;

  IF v_user_id IS NULL THEN
    RAISE EXCEPTION 'not_found' USING ERRCODE = 'P0002';
  END IF;
  IF lower(COALESCE(v_status, '')) NOT IN ('pending', 'needs_info') THEN
    RAISE EXCEPTION 'already_reviewed' USING ERRCODE = 'P0001';
  END IF;

  UPDATE public.premium_requests
  SET status = 'rejected',
      reject_reason = v_reason,
      reviewed_by = p_actor_uid,
      reviewed_at = now(),
      updated_at = now()
  WHERE id = p_request_id;

  BEGIN
    INSERT INTO public.notifications (user_id, title, body, link, type)
    VALUES (
      v_user_id,
      'طلب الاشتراك لم يُقبل',
      'راجعت الإدارة طلبك لباقة «' || COALESCE(v_plan_name, '') ||
        '» ولم تقبله: ' || v_reason,
      '/billing',
      'subscription'
    );
  EXCEPTION WHEN OTHERS THEN
    NULL;
  END;
END;
$$;

-- ---------------------------------------------------------------------------
-- 3) مراجعة طلب متجر نقدي: توأم admin_review_reward_order.
--    المعلّق فقط يراجَع؛ غيره already_reviewed بدل success=false الصامتة.
-- ---------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.admin_review_reward_order_for(
  p_actor_uid TEXT,
  p_order_id UUID,
  p_status TEXT,
  p_note TEXT DEFAULT ''
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_order public.reward_store_orders%ROWTYPE;
  v_item public.reward_store_items%ROWTYPE;
  v_new_balance INTEGER;
  v_approved_by TEXT;
BEGIN
  IF NOT public.admin_actor_is_admin(p_actor_uid) THEN
    RAISE EXCEPTION 'not_admin' USING ERRCODE = '42501';
  END IF;
  IF p_order_id IS NULL OR p_status NOT IN ('approved', 'rejected')
     OR char_length(COALESCE(p_note, '')) > 500 THEN
    RAISE EXCEPTION 'validation' USING ERRCODE = '22023';
  END IF;

  SELECT * INTO v_order FROM public.reward_store_orders
  WHERE id = p_order_id FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'not_found' USING ERRCODE = 'P0002';
  END IF;
  IF v_order.status <> 'pending' THEN
    RAISE EXCEPTION 'already_reviewed' USING ERRCODE = 'P0001';
  END IF;

  -- approved_by مفتاح خارجي على users؛ حساب السوبر أدمن قد لا يكون صفًا.
  SELECT uid INTO v_approved_by FROM public.users WHERE uid = p_actor_uid;

  UPDATE public.reward_store_orders
  SET status = p_status,
      notes = NULLIF(trim(COALESCE(p_note, '')), ''),
      approved_by = v_approved_by,
      updated_at = now()
  WHERE id = p_order_id;

  IF p_status = 'rejected' THEN
    RETURN jsonb_build_object('success', true, 'status', 'rejected');
  END IF;

  SELECT * INTO v_item FROM public.reward_store_items
  WHERE id = v_order.item_id;
  INSERT INTO public.reward_points_ledger
    (user_id, points, event_type, event_key, reference_id, metadata)
  VALUES (v_order.user_id, v_item.reward_points, 'points_purchase',
          'reward_order:' || v_order.id::text, v_order.id::text,
          jsonb_build_object('item_id', v_item.id,
                             'payment_method', v_order.payment_method,
                             'amount_egp', v_order.amount_egp,
                             'reviewed_by', p_actor_uid))
  ON CONFLICT (user_id, event_key) DO NOTHING;
  INSERT INTO public.user_reward_balances (user_id, points, level)
  VALUES (v_order.user_id, v_item.reward_points,
          public.reward_level_for_points(v_item.reward_points))
  ON CONFLICT (user_id) DO UPDATE
    SET points = public.user_reward_balances.points + v_item.reward_points,
        level = public.reward_level_for_points(
          public.user_reward_balances.points + v_item.reward_points),
        updated_at = now()
  RETURNING points INTO v_new_balance;

  RETURN jsonb_build_object('success', true, 'status', 'approved',
                            'points_added', v_item.reward_points,
                            'total_points', v_new_balance);
END;
$$;

-- ---------------------------------------------------------------------------
-- 4) حسم بلاغ محتوى: إغلاق + حذف الهدف اختياريًا، في معاملة واحدة.
--    هدف «user» لا يُحذف من هنا (إيقاف الحسابات يبقى على الموقع).
-- ---------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.admin_resolve_content_report_for(
  p_actor_uid TEXT,
  p_report_id TEXT,
  p_resolution TEXT,
  p_delete_target BOOLEAN DEFAULT false,
  p_note TEXT DEFAULT ''
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_report RECORD;
  v_deleted BOOLEAN := false;
BEGIN
  IF NOT public.admin_actor_is_admin(p_actor_uid) THEN
    RAISE EXCEPTION 'not_admin' USING ERRCODE = '42501';
  END IF;
  IF to_regclass('public.content_reports') IS NULL THEN
    RAISE EXCEPTION 'not_available' USING ERRCODE = 'P0001';
  END IF;
  IF p_report_id IS NULL OR char_length(trim(p_report_id)) = 0
     OR char_length(p_report_id) > 256
     OR p_resolution NOT IN ('reviewed', 'dismissed')
     OR char_length(COALESCE(p_note, '')) > 500 THEN
    RAISE EXCEPTION 'validation' USING ERRCODE = '22023';
  END IF;

  SELECT id, target_type, target_id, status INTO v_report
  FROM public.content_reports
  WHERE id = p_report_id
  FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'not_found' USING ERRCODE = 'P0002';
  END IF;
  IF v_report.status <> 'open' THEN
    RAISE EXCEPTION 'already_reviewed' USING ERRCODE = 'P0001';
  END IF;
  IF COALESCE(p_delete_target, false) AND v_report.target_type = 'user' THEN
    RAISE EXCEPTION 'validation' USING ERRCODE = '22023';
  END IF;

  IF COALESCE(p_delete_target, false) THEN
    IF v_report.target_type = 'post' THEN
      DELETE FROM public.community_posts WHERE id = v_report.target_id;
      v_deleted := FOUND;
    ELSIF v_report.target_type = 'message' THEN
      DELETE FROM public.direct_messages WHERE id = v_report.target_id;
      v_deleted := FOUND;
    END IF;
  END IF;

  UPDATE public.content_reports
  SET status = p_resolution,
      resolved_by = p_actor_uid,
      resolved_at = now(),
      resolution_note = trim(COALESCE(p_note, ''))
  WHERE id = p_report_id;

  RETURN jsonb_build_object('success', true, 'status', p_resolution,
                            'target_deleted', v_deleted);
END;
$$;

-- ---------------------------------------------------------------------------
-- 5) بث إشعار لكل الأعضاء: توأم broadcast_platform_notification.
--    عقد الموقع لا يعرف استهدافًا آخر، فلا استهداف هنا.
-- ---------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.broadcast_platform_notification_for(
  p_actor_uid TEXT,
  p_title TEXT,
  p_body TEXT
)
RETURNS INTEGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_count INTEGER := 0;
BEGIN
  IF NOT public.admin_actor_is_admin(p_actor_uid) THEN
    RAISE EXCEPTION 'not_admin' USING ERRCODE = '42501';
  END IF;
  IF p_title IS NULL OR char_length(trim(p_title)) NOT BETWEEN 1 AND 120 THEN
    RAISE EXCEPTION 'validation' USING ERRCODE = '22023';
  END IF;
  IF p_body IS NULL OR char_length(trim(p_body)) NOT BETWEEN 1 AND 800 THEN
    RAISE EXCEPTION 'validation' USING ERRCODE = '22023';
  END IF;

  INSERT INTO public.notifications
    (id, user_id, type, title, body, sender_name, is_read, created_at)
  SELECT
    'notif-system-' || gen_random_uuid()::text,
    user_profile.uid::text,
    'system',
    trim(p_title),
    trim(p_body),
    'QuizSpace Administration',
    false,
    now()
  FROM public.users AS user_profile
  WHERE user_profile.uid IS NOT NULL
    AND user_profile.uid::text <> p_actor_uid;

  GET DIAGNOSTICS v_count = ROW_COUNT;
  RETURN v_count;
END;
$$;

-- ---------------------------------------------------------------------------
-- 6) إعدادات المنصة: توأم update_platform_settings، مع إبقاء أي قيمة
--    NULL كما هي (الهاتف يبدّل الصيانة دون لمس بوابة التسجيل).
-- ---------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.update_platform_settings_for(
  p_actor_uid TEXT,
  p_maintenance_mode BOOLEAN,
  p_allow_registrations BOOLEAN DEFAULT NULL
)
RETURNS TABLE (
  maintenance_mode BOOLEAN,
  allow_registrations BOOLEAN,
  updated_at TIMESTAMPTZ,
  updated_by TEXT
)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
BEGIN
  IF NOT public.admin_actor_is_admin(p_actor_uid) THEN
    RAISE EXCEPTION 'not_admin' USING ERRCODE = '42501';
  END IF;
  IF p_maintenance_mode IS NULL AND p_allow_registrations IS NULL THEN
    RAISE EXCEPTION 'validation' USING ERRCODE = '22023';
  END IF;

  INSERT INTO public.platform_settings (singleton, maintenance_mode, allow_registrations)
  VALUES (true, false, true)
  ON CONFLICT (singleton) DO NOTHING;

  UPDATE public.platform_settings ps
  SET maintenance_mode = COALESCE(p_maintenance_mode, ps.maintenance_mode),
      allow_registrations =
        COALESCE(p_allow_registrations, ps.allow_registrations),
      updated_at = now(),
      updated_by = p_actor_uid
  WHERE ps.singleton = true;

  RETURN QUERY
  SELECT ps.maintenance_mode, ps.allow_registrations, ps.updated_at,
         ps.updated_by
  FROM public.platform_settings AS ps
  WHERE ps.singleton = true;
END;
$$;

REVOKE ALL ON FUNCTION public.admin_actor_is_admin(TEXT)
  FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.grade_quiz_essay_attempt_for(TEXT, TEXT, BOOLEAN, INTEGER, TEXT)
  FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.approve_premium_request_for(TEXT, TEXT)
  FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.reject_premium_request_for(TEXT, TEXT, TEXT)
  FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.admin_review_reward_order_for(TEXT, UUID, TEXT, TEXT)
  FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.admin_resolve_content_report_for(TEXT, TEXT, TEXT, BOOLEAN, TEXT)
  FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.broadcast_platform_notification_for(TEXT, TEXT, TEXT)
  FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.update_platform_settings_for(TEXT, BOOLEAN, BOOLEAN)
  FROM PUBLIC, anon, authenticated;

GRANT EXECUTE ON FUNCTION public.admin_actor_is_admin(TEXT) TO service_role;
GRANT EXECUTE ON FUNCTION public.grade_quiz_essay_attempt_for(TEXT, TEXT, BOOLEAN, INTEGER, TEXT) TO service_role;
GRANT EXECUTE ON FUNCTION public.approve_premium_request_for(TEXT, TEXT) TO service_role;
GRANT EXECUTE ON FUNCTION public.reject_premium_request_for(TEXT, TEXT, TEXT) TO service_role;
GRANT EXECUTE ON FUNCTION public.admin_review_reward_order_for(TEXT, UUID, TEXT, TEXT) TO service_role;
GRANT EXECUTE ON FUNCTION public.admin_resolve_content_report_for(TEXT, TEXT, TEXT, BOOLEAN, TEXT) TO service_role;
GRANT EXECUTE ON FUNCTION public.broadcast_platform_notification_for(TEXT, TEXT, TEXT) TO service_role;
GRANT EXECUTE ON FUNCTION public.update_platform_settings_for(TEXT, BOOLEAN, BOOLEAN) TO service_role;

NOTIFY pgrst, 'reload schema';
