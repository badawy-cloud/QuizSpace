-- تبويبات الفصل الباقية (حزمة التكافؤ ٣، الجزء الثاني): توأم استلام مكافأة
-- تحدي الفصل واستلام مكافأة الموسم التعليمي، بصيغة تأخذ العضو صراحة.
--
-- ليه الملف ده موجود أصلًا؟ التطبيق معندوش جلسة Supabase: بيدخل بـ Firebase
-- ودالة Edge (mobile-firebase-session-v2) بتحلّ رقم العضو وبتنادي الدوال دي
-- بصلاحية service_role. دالتا الويب (claim_learning_class_challenge و
-- claim_learning_season_reward) بيقروا العضو من auth.uid() فمش هيشتغلوا من
-- التطبيق، واستلام المكافأة لازم يفضل ذرّيًا جوه قاعدة البيانات (تسجيل
-- الاستلام + منح النقط/العملات/الشارة في معاملة واحدة) عشان الاستلام
-- المكرر أو المنح النصفي مستحيل. بقية تبويبات الفصل (اختبارات، تكليفات،
-- ملفات، حضور، درجات، تقويم، إحصائيات، حصص، وقراءة/إنشاء التحديات
-- والموسم) كتابات وقراءات جداول مقيدة النطاق في Edge بنفس فحص العضوية
-- والدور، فمش محتاجة migration.
--
-- الجسم تحت هو جسم دالة الويب نفسه (آخر تعريف متعقّب: خط الأساس الموحّد
-- 20260728) بتغيير واحد بس: العضو بييجي في p_actor_uid بدل ما يتقرأ من
-- auth.uid(). بوابات الإكمال والعضوية والمتطلب والمنح زي ما هي، فالويب
-- والتطبيق عمرهم ما يدفعوا بشكل مختلف.
--
-- دالة بتاخد العضو كوسيط ومتاحة لـ anon/authenticated تبقى ثغرة انتحال،
-- فالدالتين service-role بس. تطبيق يدوي من المالك زي بقية ملفات
-- 20261213*. لحد ما يتطبق، إجراءات الاستلام في Edge بترد not_available
-- والتطبيق بيقول كده بصراحة بدل ما يمثل النجاح.
-- الملف آمن لإعادة التشغيل (create or replace + revoke/grant).

CREATE OR REPLACE FUNCTION public.claim_learning_class_challenge_for(
  p_actor_uid TEXT,
  p_challenge_id UUID
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_user_id TEXT := nullif(trim(coalesce(p_actor_uid, '')), '');
  v_challenge public.learning_class_challenges%ROWTYPE;
  v_rows INTEGER := 0;
  v_reward JSONB;
BEGIN
  IF v_user_id IS NULL THEN RAISE EXCEPTION 'Authentication required'; END IF;
  SELECT * INTO v_challenge FROM public.learning_class_challenges WHERE id = p_challenge_id FOR UPDATE;
  IF NOT FOUND OR NOT public.is_learning_class_member(v_challenge.class_id, v_user_id) THEN RAISE EXCEPTION 'Not authorized for this challenge'; END IF;
  IF v_challenge.completed_at IS NULL THEN RAISE EXCEPTION 'Challenge is not complete yet'; END IF;
  INSERT INTO public.learning_class_challenge_claims(challenge_id, user_id)
  VALUES (p_challenge_id, v_user_id) ON CONFLICT DO NOTHING;
  GET DIAGNOSTICS v_rows = ROW_COUNT;
  IF v_rows = 0 THEN RETURN jsonb_build_object('claimed', false, 'message', 'Already claimed'); END IF;
  v_reward := public.grant_reward_points(v_user_id, v_challenge.reward_points, 'class_challenge', 'class_challenge:' || p_challenge_id::text, p_challenge_id::text, jsonb_build_object('class_id', v_challenge.class_id));
  RETURN jsonb_build_object('claimed', true, 'points', COALESCE((v_reward->>'points_awarded')::integer, 0));
END;
$$;

CREATE OR REPLACE FUNCTION public.claim_learning_season_reward_for(
  p_actor_uid TEXT,
  p_season_id TEXT,
  p_choice_key TEXT
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_user_id TEXT := nullif(trim(coalesce(p_actor_uid, '')), '');
  v_season public.seasons%ROWTYPE;
  v_choice public.learning_season_reward_choices%ROWTYPE;
  v_completed INTEGER := 0;
  v_reward JSONB;
  v_rows INTEGER := 0;
BEGIN
  IF v_user_id IS NULL THEN RAISE EXCEPTION 'Authentication required'; END IF;
  SELECT * INTO v_season FROM public.seasons WHERE id = p_season_id AND is_active = true AND is_archived = false AND start_date <= now() AND end_date >= now();
  IF NOT FOUND THEN RAISE EXCEPTION 'Season is not active'; END IF;
  SELECT * INTO v_choice FROM public.learning_season_reward_choices WHERE season_id = p_season_id AND choice_key = p_choice_key AND is_active = true;
  IF NOT FOUND THEN RAISE EXCEPTION 'Reward choice not found'; END IF;
  SELECT COUNT(*)::integer INTO v_completed FROM public.completions WHERE taker_id = v_user_id AND created_at >= v_season.start_date AND created_at <= v_season.end_date;
  IF v_completed < v_choice.required_quizzes THEN RAISE EXCEPTION 'Season requirement is not complete'; END IF;
  INSERT INTO public.learning_season_reward_claims(season_id, user_id, choice_key) VALUES (p_season_id, v_user_id, p_choice_key) ON CONFLICT DO NOTHING;
  GET DIAGNOSTICS v_rows = ROW_COUNT;
  IF v_rows = 0 THEN RETURN jsonb_build_object('claimed', false, 'message', 'A season reward was already selected'); END IF;
  IF v_choice.reward_type = 'points' THEN
    v_reward := public.grant_reward_points(v_user_id, v_choice.reward_amount, 'season_reward', 'season_reward:' || p_season_id, p_season_id, jsonb_build_object('choice', p_choice_key));
  ELSIF v_choice.reward_type = 'coins' THEN
    v_reward := public.grant_reward_coins(v_user_id, v_choice.reward_amount, 'season_reward', 'season_reward:' || p_season_id, p_season_id, jsonb_build_object('choice', p_choice_key));
  ELSE
    INSERT INTO public.user_reward_badges(user_id, badge_id) VALUES (v_user_id, v_choice.reward_badge_id) ON CONFLICT DO NOTHING;
    INSERT INTO public.reward_points_ledger(user_id, points, event_type, event_key, reference_id, metadata)
    VALUES (v_user_id, 0, 'season_reward', 'season_reward:' || p_season_id, p_season_id, jsonb_build_object('choice', p_choice_key, 'badge_id', v_choice.reward_badge_id)) ON CONFLICT DO NOTHING;
    v_reward := jsonb_build_object('badge_id', v_choice.reward_badge_id);
  END IF;
  RETURN jsonb_build_object('claimed', true, 'choice', p_choice_key, 'reward', v_reward);
END;
$$;

REVOKE ALL ON FUNCTION public.claim_learning_class_challenge_for(TEXT, UUID) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.claim_learning_season_reward_for(TEXT, TEXT, TEXT) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.claim_learning_class_challenge_for(TEXT, UUID) TO service_role;
GRANT EXECUTE ON FUNCTION public.claim_learning_season_reward_for(TEXT, TEXT, TEXT) TO service_role;

NOTIFY pgrst, 'reload schema';
