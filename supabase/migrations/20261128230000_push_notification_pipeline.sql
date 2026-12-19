-- Push notification pipeline (run by the project owner in the Supabase SQL editor).
-- 1) Fixes notification inserts that silently failed (missing id default, missing link
--    column, disallowed types) so more events reach the in-app history.
-- 2) Creates notification rows for wheel/points, premium activation and decisions,
--    and new premium requests (to every admin).
-- 3) Forwards every user-targeted notification row to the dispatch-notification-push
--    edge function through pg_net so it becomes an OS-level web push.
-- After running: fill the single row in public.app_push_config (see bottom of file).

CREATE EXTENSION IF NOT EXISTS pg_net WITH SCHEMA extensions;

-- (public.notifications is required; it already exists in the app's schema.)
ALTER TABLE public.notifications ALTER COLUMN id SET DEFAULT ('notif-' || gen_random_uuid()::text);
ALTER TABLE public.notifications ADD COLUMN IF NOT EXISTS link TEXT;
ALTER TABLE public.notifications DROP CONSTRAINT IF EXISTS notifications_type_check;
ALTER TABLE public.notifications ADD CONSTRAINT notifications_type_check CHECK (type IN (
  'info','community','system','promotion','lesson','weekly_task','direct_message',
  'quiz','reward','subscription','admin_alert'
)) NOT VALID;

-- Dispatch config: readable only by the service role / SECURITY DEFINER functions.
CREATE TABLE IF NOT EXISTS public.app_push_config (
  id INT PRIMARY KEY DEFAULT 1 CHECK (id = 1),
  dispatch_url TEXT,
  dispatch_secret TEXT
);
INSERT INTO public.app_push_config (id) VALUES (1) ON CONFLICT DO NOTHING;
ALTER TABLE public.app_push_config ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.app_push_config FROM PUBLIC, anon, authenticated;

CREATE OR REPLACE FUNCTION public.push_dispatch_on_notification()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, extensions
AS $$
DECLARE
  v_url TEXT;
  v_secret TEXT;
BEGIN
  IF NEW.user_id IS NULL THEN RETURN NEW; END IF;
  SELECT dispatch_url, dispatch_secret INTO v_url, v_secret FROM public.app_push_config WHERE id = 1;
  IF v_url IS NULL OR v_url = '' OR v_secret IS NULL OR v_secret = '' THEN RETURN NEW; END IF;
  BEGIN
    PERFORM net.http_post(
      url := v_url,
      headers := jsonb_build_object('Content-Type', 'application/json', 'x-push-dispatch-secret', v_secret),
      body := jsonb_build_object('notification_id', NEW.id)
    );
  EXCEPTION WHEN OTHERS THEN
    NULL; -- never block the originating transaction
  END;
  RETURN NEW;
END;
$$;
REVOKE ALL ON FUNCTION public.push_dispatch_on_notification() FROM PUBLIC, anon, authenticated;

DROP TRIGGER IF EXISTS trg_push_dispatch_on_notification ON public.notifications;
CREATE TRIGGER trg_push_dispatch_on_notification
  AFTER INSERT ON public.notifications
  FOR EACH ROW EXECUTE FUNCTION public.push_dispatch_on_notification();

-- Helper used by the event triggers below.
CREATE OR REPLACE FUNCTION public.push_emit_notification(p_user_id TEXT, p_type TEXT, p_title TEXT, p_body TEXT, p_link TEXT)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
BEGIN
  INSERT INTO public.notifications (user_id, type, title, body, sender_name, link, is_read, created_at)
  VALUES (p_user_id, p_type, p_title, p_body, 'QuizSpace', p_link, false, now());
EXCEPTION WHEN OTHERS THEN
  NULL;
END;
$$;
REVOKE ALL ON FUNCTION public.push_emit_notification(TEXT, TEXT, TEXT, TEXT, TEXT) FROM PUBLIC, anon, authenticated;

-- Points / coins added (real table: reward_points_ledger; lucky wheel = event_type 'lucky_spin').
CREATE OR REPLACE FUNCTION public.trg_notify_rewards_ledger()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE
  j JSONB := to_jsonb(NEW);
  v_points INT := COALESCE(NULLIF(j->>'points', '')::int, 0);
  v_coins INT := COALESCE(NULLIF(j->>'coins', '')::int, 0);
  v_type TEXT := COALESCE(j->>'event_type', '');
  v_title TEXT;
  v_body TEXT;
BEGIN
  IF v_points <= 0 AND v_coins <= 0 THEN RETURN NEW; END IF;
  v_title := CASE WHEN v_type = 'lucky_spin' THEN '🎡 فزت في عجلة الحظ!' ELSE '✨ تمت إضافة رصيد لحسابك' END;
  v_body := 'حصلت على ' ||
    CASE WHEN v_points > 0 THEN v_points::text || ' نقطة' ELSE '' END ||
    CASE WHEN v_points > 0 AND v_coins > 0 THEN ' و ' ELSE '' END ||
    CASE WHEN v_coins > 0 THEN v_coins::text || ' عملة' ELSE '' END;
  PERFORM public.push_emit_notification(NEW.user_id::text, 'reward', v_title, v_body, '/#/rewards');
  RETURN NEW;
END;$$;

-- Premium / package activation.
CREATE OR REPLACE FUNCTION public.trg_notify_user_activation()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
BEGIN
  IF COALESCE(NEW.is_premium, false) AND (NOT COALESCE(OLD.is_premium, false) OR NEW.plan_name IS DISTINCT FROM OLD.plan_name) THEN
    PERFORM public.push_emit_notification(NEW.uid, 'subscription', '🎉 تم تفعيل باقتك',
      'تم تفعيل باقة ' || COALESCE(NULLIF(NEW.plan_name, ''), 'Premium') || ' على حسابك. استمتع بكل المزايا!', '/#/profile');
  END IF;
  RETURN NEW;
END;$$;

-- Premium requests: alert every admin on new requests, tell the user the decision.
CREATE OR REPLACE FUNCTION public.trg_notify_premium_request()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE r RECORD;
BEGIN
  IF TG_OP = 'INSERT' THEN
    FOR r IN SELECT uid FROM public.users WHERE is_admin = true LOOP
      PERFORM public.push_emit_notification(r.uid, 'admin_alert', '🔔 طلب اشتراك جديد',
        COALESCE(NEW.name, 'مستخدم') || ' طلب باقة ' || COALESCE(NEW.plan_name, ''), '/#/admin');
    END LOOP;
  ELSIF NEW.status IS DISTINCT FROM OLD.status THEN
    IF NEW.status = 'rejected' THEN
      PERFORM public.push_emit_notification(NEW.user_id, 'subscription', 'تعذر قبول طلب الاشتراك',
        COALESCE(NULLIF(NEW.reject_reason, ''), 'راجع تفاصيل الطلب وحاول مرة أخرى.'), '/#/profile');
    ELSIF NEW.status = 'needs_info' THEN
      PERFORM public.push_emit_notification(NEW.user_id, 'subscription', 'طلب الاشتراك يحتاج معلومات إضافية',
        'افتح طلبك وأضف المعلومات المطلوبة.', '/#/profile');
    END IF;
  END IF;
  RETURN NEW;
END;$$;

-- Reward store orders (points purchase / cosmetics): admin alert on new order, user notice on decision.
CREATE OR REPLACE FUNCTION public.trg_notify_reward_store_order()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE r RECORD;
BEGIN
  IF TG_OP = 'INSERT' THEN
    IF NEW.status = 'pending' THEN
      FOR r IN SELECT uid FROM public.users WHERE is_admin = true LOOP
        PERFORM public.push_emit_notification(r.uid, 'admin_alert', '🛒 طلب جديد في متجر المكافآت',
          'هناك طلب جديد بانتظار المراجعة.', '/#/admin');
      END LOOP;
    END IF;
  ELSIF NEW.status IS DISTINCT FROM OLD.status THEN
    IF NEW.status = 'approved' THEN
      PERFORM public.push_emit_notification(NEW.user_id, 'reward', '✅ تمت الموافقة على طلبك', 'تم قبول طلبك في متجر المكافآت.', '/#/rewards');
    ELSIF NEW.status = 'rejected' THEN
      PERFORM public.push_emit_notification(NEW.user_id, 'reward', 'تعذر قبول طلبك', 'تم رفض طلبك في متجر المكافآت.', '/#/rewards');
    END IF;
  END IF;
  RETURN NEW;
END;$$;

-- Attach each trigger only if its table exists (one missing table never aborts the file).
DO $$
BEGIN
  IF to_regclass('public.notifications') IS NULL THEN
    RAISE NOTICE 'public.notifications missing: event triggers skipped';
    RETURN;
  END IF;

  IF to_regclass('public.reward_points_ledger') IS NOT NULL THEN
    DROP TRIGGER IF EXISTS trg_notify_rewards_ledger ON public.reward_points_ledger;
    CREATE TRIGGER trg_notify_rewards_ledger AFTER INSERT ON public.reward_points_ledger
      FOR EACH ROW EXECUTE FUNCTION public.trg_notify_rewards_ledger();
  ELSE RAISE NOTICE 'skipped: reward_points_ledger missing'; END IF;

  IF to_regclass('public.users') IS NOT NULL
     AND EXISTS (SELECT 1 FROM information_schema.columns WHERE table_schema='public' AND table_name='users' AND column_name='is_premium')
     AND EXISTS (SELECT 1 FROM information_schema.columns WHERE table_schema='public' AND table_name='users' AND column_name='plan_name') THEN
    DROP TRIGGER IF EXISTS trg_notify_user_activation ON public.users;
    CREATE TRIGGER trg_notify_user_activation AFTER UPDATE OF is_premium, plan_name ON public.users
      FOR EACH ROW EXECUTE FUNCTION public.trg_notify_user_activation();
  ELSE RAISE NOTICE 'skipped: users.is_premium/plan_name missing'; END IF;

  IF to_regclass('public.premium_requests') IS NOT NULL AND to_regclass('public.users') IS NOT NULL THEN
    DROP TRIGGER IF EXISTS trg_notify_premium_request ON public.premium_requests;
    CREATE TRIGGER trg_notify_premium_request AFTER INSERT OR UPDATE OF status ON public.premium_requests
      FOR EACH ROW EXECUTE FUNCTION public.trg_notify_premium_request();
  ELSE RAISE NOTICE 'skipped: premium_requests missing'; END IF;

  IF to_regclass('public.reward_store_orders') IS NOT NULL THEN
    DROP TRIGGER IF EXISTS trg_notify_reward_store_order ON public.reward_store_orders;
    CREATE TRIGGER trg_notify_reward_store_order AFTER INSERT OR UPDATE OF status ON public.reward_store_orders
      FOR EACH ROW EXECUTE FUNCTION public.trg_notify_reward_store_order();
  ELSE RAISE NOTICE 'skipped: reward_store_orders missing'; END IF;
END $$;

-- ============ OWNER STEP (run once, after deploying the edge function) ============
-- UPDATE public.app_push_config SET
--   dispatch_url = 'https://<PROJECT_REF>.supabase.co/functions/v1/dispatch-notification-push',
--   dispatch_secret = '<long random string; same value as the PUSH_DISPATCH_SECRET function secret>'
-- WHERE id = 1;
