-- المجتمع والرسائل المباشرة في التطبيق (Parity Pack 4)
-- =====================================================
-- التطبيق لا يملك جلسة Supabase: يدخل بـ Firebase، ودالة الحافة
-- (mobile-firebase-session-v2) تحلّ معرّف العضو من الرمز ثم تنادي هذه
-- الدوال بدور الخدمة. لذلك كل دالة هنا تستقبل العضو صراحة في
-- p_actor_uid بدل قراءته من auth.uid() كما تفعل نسخ الموقع، وجسمها هو
-- جسم نسخة الموقع نفسه بلا تغيير في القواعد:
--   * تعديل/حذف المنشور: صاحبه خلال دقيقتين، والمشرف في أي وقت،
--     والمشرف العام بلا حد زمني (20261012174500).
--   * التفاعلات الستة والإعجاب: تبديل ذرّي واحد لكل عضو ومنشور
--     (20261014104629 وخط الأساس الموحّد).
--   * حذف الرسالة: مرسلها فقط.
-- دالة تستقبل العضو وقابلة للنداء من anon/authenticated هي ثغرة انتحال،
-- فكل ما هنا لدور الخدمة فقط.
--
-- الموقع لا يملك إبلاغًا ولا حظرًا أصلًا (فجوة محتوى من المستخدمين)،
-- فهذا الملف يضيف الحد الأدنى لسلامة المحتوى: جدول بلاغات يصل
-- للمشرفين، وجدول حظر يمنع الرسائل ويخفي المنشورات بين الطرفين في
-- التطبيق. الموقع لا يقرأ الجدولين بعد؛ تطبيقهما على الموقع خطوة
-- لاحقة للمالك.
--
-- تطبيق يدوي من المالك مثل باقي ملفات 20261213*. قبل تطبيقه تردّ
-- إجراءات الحافة بـ not_available للحظر والإبلاغ والتعديل والتفاعل،
-- ويعمل الخلاصة والرسائل من الجداول الموجودة أصلًا. الملف آمن
-- لإعادة التشغيل (idempotent).

-- ---------------------------------------------------------------------
-- 1) الحظر: صف واحد لكل (حاظر، محظور). الحظر في اتجاه واحد يمنع
--    الرسائل في الاتجاهين ويخفي منشورات كل طرف عن الآخر في التطبيق.
-- ---------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.user_blocks (
  blocker_id TEXT NOT NULL REFERENCES public.users(uid) ON DELETE CASCADE,
  blocked_id TEXT NOT NULL REFERENCES public.users(uid) ON DELETE CASCADE,
  created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  PRIMARY KEY (blocker_id, blocked_id),
  CHECK (blocker_id <> blocked_id)
);

CREATE INDEX IF NOT EXISTS idx_user_blocks_blocked
  ON public.user_blocks (blocked_id);

ALTER TABLE public.user_blocks ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.user_blocks FROM PUBLIC, anon, authenticated;

-- ---------------------------------------------------------------------
-- 2) البلاغات: منشور أو رسالة أو عضو. بلاغ مفتوح واحد لكل عضو وهدف،
--    حتى لا يتحول الإبلاغ المتكرر إلى إغراق للمشرفين.
-- ---------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.content_reports (
  id TEXT PRIMARY KEY,
  reporter_id TEXT NOT NULL REFERENCES public.users(uid) ON DELETE CASCADE,
  target_type TEXT NOT NULL CHECK (target_type IN ('post', 'message', 'user')),
  target_id TEXT NOT NULL,
  target_user_id TEXT REFERENCES public.users(uid) ON DELETE SET NULL,
  reason TEXT NOT NULL CHECK (reason IN (
    'spam', 'harassment', 'hate', 'sexual', 'violence', 'scam', 'other'
  )),
  details TEXT NOT NULL DEFAULT '' CHECK (char_length(details) <= 1000),
  status TEXT NOT NULL DEFAULT 'open' CHECK (status IN ('open', 'reviewed', 'dismissed')),
  created_at TIMESTAMPTZ NOT NULL DEFAULT now()
);

CREATE UNIQUE INDEX IF NOT EXISTS idx_content_reports_one_open
  ON public.content_reports (reporter_id, target_type, target_id)
  WHERE status = 'open';

CREATE INDEX IF NOT EXISTS idx_content_reports_open_created
  ON public.content_reports (created_at DESC)
  WHERE status = 'open';

ALTER TABLE public.content_reports ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.content_reports FROM PUBLIC, anon, authenticated;

-- ---------------------------------------------------------------------
-- 3) فهارس القراءة المرقّمة: الخلاصة والرسائل تُقرأ بمؤشر
--    (created_at, id) لا بتحميل الجدول كله كما يفعل الموقع.
-- ---------------------------------------------------------------------
CREATE INDEX IF NOT EXISTS idx_community_posts_feed
  ON public.community_posts (created_at DESC, id DESC);

CREATE INDEX IF NOT EXISTS idx_direct_messages_pair
  ON public.direct_messages (sender_id, receiver_id, created_at DESC, id DESC);

CREATE INDEX IF NOT EXISTS idx_direct_messages_unread
  ON public.direct_messages (receiver_id, is_read)
  WHERE is_read = false;

-- ---------------------------------------------------------------------
-- 4) توائم *_for لدوال الموقع المرتبطة بـ auth.uid().
--    فحص المشرف يقرأ users.is_admin مباشرة لأن current_user_is_admin()
--    تقرأ auth.uid() الذي لا يملكه دور الخدمة.
-- ---------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.community_actor_is_admin(p_actor_uid TEXT)
RETURNS BOOLEAN
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
  SELECT p_actor_uid = '00000000-0000-4000-8000-000000000001'
      OR EXISTS (
        SELECT 1 FROM public.users
        WHERE uid = p_actor_uid AND is_admin = true
      );
$$;

CREATE OR REPLACE FUNCTION public.update_community_post_for(
  p_actor_uid TEXT,
  p_post_id TEXT,
  p_text TEXT
)
RETURNS public.community_posts
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_post public.community_posts;
  v_admin BOOLEAN;
BEGIN
  IF p_actor_uid IS NULL OR char_length(trim(p_actor_uid)) = 0 THEN
    RAISE EXCEPTION 'Authentication required';
  END IF;
  IF p_post_id IS NULL OR char_length(trim(p_post_id)) = 0 THEN
    RAISE EXCEPTION 'Invalid post';
  END IF;
  IF p_text IS NULL OR char_length(trim(p_text)) NOT BETWEEN 1 AND 5000 THEN
    RAISE EXCEPTION 'Post text must contain between 1 and 5000 characters';
  END IF;
  v_admin := public.community_actor_is_admin(p_actor_uid);

  SELECT * INTO v_post
  FROM public.community_posts
  WHERE id = p_post_id
  FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Post not found';
  END IF;

  IF NOT v_admin AND v_post.author_id <> p_actor_uid THEN
    RAISE EXCEPTION 'Not authorized';
  END IF;
  IF NOT v_admin AND v_post.created_at < now() - interval '2 minutes' THEN
    RAISE EXCEPTION 'The edit window has expired';
  END IF;

  UPDATE public.community_posts
  SET text = trim(p_text), updated_at = now()
  WHERE id = p_post_id
  RETURNING * INTO v_post;
  RETURN v_post;
END;
$$;

CREATE OR REPLACE FUNCTION public.delete_community_post_for(
  p_actor_uid TEXT,
  p_post_id TEXT
)
RETURNS BOOLEAN
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_post public.community_posts;
  v_admin BOOLEAN;
BEGIN
  IF p_actor_uid IS NULL OR char_length(trim(p_actor_uid)) = 0 THEN
    RAISE EXCEPTION 'Authentication required';
  END IF;
  v_admin := public.community_actor_is_admin(p_actor_uid);

  SELECT * INTO v_post
  FROM public.community_posts
  WHERE id = p_post_id
  FOR UPDATE;
  IF NOT FOUND THEN
    RETURN false;
  END IF;

  IF NOT v_admin AND v_post.author_id <> p_actor_uid THEN
    RAISE EXCEPTION 'Not authorized';
  END IF;
  IF NOT v_admin AND v_post.created_at < now() - interval '2 minutes' THEN
    RAISE EXCEPTION 'The delete window has expired';
  END IF;

  DELETE FROM public.community_posts WHERE id = p_post_id;
  RETURN true;
END;
$$;

CREATE OR REPLACE FUNCTION public.toggle_post_reaction_for(
  p_actor_uid TEXT,
  p_post_id TEXT,
  p_reaction TEXT
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_previous_reaction TEXT;
  v_counts JSONB;
BEGIN
  IF p_actor_uid IS NULL OR char_length(trim(p_actor_uid)) = 0 THEN
    RAISE EXCEPTION 'Authentication required';
  END IF;
  IF p_post_id IS NULL OR char_length(trim(p_post_id)) = 0 THEN
    RAISE EXCEPTION 'Invalid post';
  END IF;
  IF p_reaction IS NULL OR p_reaction NOT IN ('like', 'love', 'laugh', 'wow', 'sad', 'fire') THEN
    RAISE EXCEPTION 'Invalid reaction';
  END IF;

  PERFORM 1 FROM public.community_posts WHERE id = p_post_id FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Post not found';
  END IF;

  SELECT reaction INTO v_previous_reaction
  FROM public.post_reactions
  WHERE post_id = p_post_id AND user_id = p_actor_uid;

  IF v_previous_reaction = p_reaction THEN
    DELETE FROM public.post_reactions
    WHERE post_id = p_post_id AND user_id = p_actor_uid;
    v_previous_reaction := NULL;
  ELSE
    INSERT INTO public.post_reactions (post_id, user_id, reaction)
    VALUES (p_post_id, p_actor_uid, p_reaction)
    ON CONFLICT (post_id, user_id) DO UPDATE
      SET reaction = EXCLUDED.reaction;
    v_previous_reaction := p_reaction;
  END IF;

  SELECT COALESCE(jsonb_object_agg(reaction, reaction_count), '{}'::jsonb)
  INTO v_counts
  FROM (
    SELECT reaction, count(*)::integer AS reaction_count
    FROM public.post_reactions
    WHERE post_id = p_post_id
    GROUP BY reaction
  ) AS counts;

  RETURN jsonb_build_object('counts', v_counts, 'myReaction', v_previous_reaction);
END;
$$;

CREATE OR REPLACE FUNCTION public.toggle_post_like_for(
  p_actor_uid TEXT,
  p_post_id TEXT
)
RETURNS TABLE(likes INTEGER, liked_by JSONB)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_post public.community_posts%ROWTYPE;
  v_liked_by JSONB;
BEGIN
  IF p_actor_uid IS NULL OR char_length(trim(p_actor_uid)) = 0 THEN
    RAISE EXCEPTION 'Authentication required';
  END IF;
  SELECT * INTO v_post
    FROM public.community_posts
   WHERE id = p_post_id
   FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Post not found';
  END IF;
  v_liked_by := CASE WHEN jsonb_typeof(v_post.liked_by) = 'array' THEN v_post.liked_by ELSE '[]'::jsonb END;
  IF v_liked_by @> jsonb_build_array(p_actor_uid) THEN
    SELECT COALESCE(jsonb_agg(value), '[]'::jsonb)
      INTO v_liked_by
      FROM jsonb_array_elements(v_liked_by)
     WHERE value <> to_jsonb(p_actor_uid);
  ELSE
    v_liked_by := v_liked_by || jsonb_build_array(p_actor_uid);
  END IF;
  UPDATE public.community_posts
     SET likes = jsonb_array_length(v_liked_by), liked_by = v_liked_by, updated_at = now()
   WHERE id = p_post_id;
  RETURN QUERY SELECT jsonb_array_length(v_liked_by), v_liked_by;
END;
$$;

CREATE OR REPLACE FUNCTION public.delete_own_direct_message_for(
  p_actor_uid TEXT,
  p_message_id TEXT
)
RETURNS BOOLEAN
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_deleted_count INTEGER := 0;
BEGIN
  IF p_actor_uid IS NULL OR char_length(trim(p_actor_uid)) = 0 THEN
    RAISE EXCEPTION 'Authentication required';
  END IF;

  DELETE FROM public.direct_messages
  WHERE id = p_message_id
    AND sender_id = p_actor_uid;

  GET DIAGNOSTICS v_deleted_count = ROW_COUNT;
  RETURN v_deleted_count > 0;
END;
$$;

REVOKE ALL ON FUNCTION public.community_actor_is_admin(TEXT) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.update_community_post_for(TEXT, TEXT, TEXT) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.delete_community_post_for(TEXT, TEXT) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.toggle_post_reaction_for(TEXT, TEXT, TEXT) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.toggle_post_like_for(TEXT, TEXT) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.delete_own_direct_message_for(TEXT, TEXT) FROM PUBLIC, anon, authenticated;

NOTIFY pgrst, 'reload schema';
