-- Approving a subscription request sent no notification when the user's is_premium/plan_name did not
-- change (renewal, same plan, trial) or when the activation trigger did not fire. Notify from the
-- request itself, and de-duplicate against the activation trigger (same title within 2 minutes).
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
    IF NEW.status = 'approved' THEN
      IF NOT EXISTS (SELECT 1 FROM public.notifications
                     WHERE user_id = NEW.user_id AND title = '🎉 تم تفعيل باقتك'
                       AND created_at > now() - interval '2 minutes') THEN
        PERFORM public.push_emit_notification(NEW.user_id, 'subscription', '🎉 تم تفعيل باقتك',
          'تمت الموافقة على طلبك وتفعيل باقة ' || COALESCE(NULLIF(NEW.plan_name, ''), 'Premium') || '. استمتع بكل المزايا!', '/#/profile');
      END IF;
    ELSIF NEW.status = 'rejected' THEN
      PERFORM public.push_emit_notification(NEW.user_id, 'subscription', 'تعذر قبول طلب الاشتراك',
        COALESCE(NULLIF(NEW.reject_reason, ''), 'راجع تفاصيل الطلب وحاول مرة أخرى.'), '/#/profile');
    ELSIF NEW.status = 'needs_info' THEN
      PERFORM public.push_emit_notification(NEW.user_id, 'subscription', 'طلب الاشتراك يحتاج معلومات إضافية',
        'افتح طلبك وأضف المعلومات المطلوبة.', '/#/profile');
    END IF;
  END IF;
  RETURN NEW;
END;$$;

CREATE OR REPLACE FUNCTION public.trg_notify_user_activation()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
BEGIN
  IF COALESCE(NEW.is_premium, false) AND (NOT COALESCE(OLD.is_premium, false) OR NEW.plan_name IS DISTINCT FROM OLD.plan_name) THEN
    IF NOT EXISTS (SELECT 1 FROM public.notifications
                   WHERE user_id = NEW.uid AND title = '🎉 تم تفعيل باقتك'
                     AND created_at > now() - interval '2 minutes') THEN
      PERFORM public.push_emit_notification(NEW.uid, 'subscription', '🎉 تم تفعيل باقتك',
        'تم تفعيل باقة ' || COALESCE(NULLIF(NEW.plan_name, ''), 'Premium') || ' على حسابك. استمتع بكل المزايا!', '/#/profile');
    END IF;
  END IF;
  RETURN NEW;
END;$$;
