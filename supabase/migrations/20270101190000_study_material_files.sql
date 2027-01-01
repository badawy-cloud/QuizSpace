-- «مذاكرتي» direct file upload (2027-01-01): a kind='file' material can now
-- carry real bytes, not only a name in source_ref. The member reserves an
-- upload through the Worker (service key), PUTs the file straight to a
-- signed upload URL on the private bucket, then finalizes; downloads are
-- short-lived signed URLs minted only after an owner+retention check.
--
-- Shape:
--   * Bucket study-material-files is private, 10 MiB per object, an explicit
--     mime allow-list, and NO anon/authenticated storage policies at all:
--     only the service key (Worker) can sign, read or delete objects.
--   * study_materials gains the ready-file columns (file_storage_path
--     UNIQUE, file_name, file_mime, file_size_bytes, file_status
--     'pending'|'ready', file_uploaded_at) plus a pending-replace slot
--     (file_pending_path/name/mime/size/at). A brand-new upload is a
--     material row with file_status='pending' and no ready file: hidden
--     from study_hub_get until finalize. Replacing a file fills only the
--     pending slot, so the old ready file keeps serving until finalize
--     swaps it atomically (the Worker then deletes the old object).
--   * study_limits gains max_file_bytes (10485760 on every plan) and
--     file_storage_bytes, the per-member storage quota:
--     free 100 MiB / silver 500 MiB / gold 2 GiB / diamond 8 GiB. Quota
--     counts retention-visible ready bytes + live (<=24h) pending bytes.
--   * Retention is the existing current-plan window from the material's
--     created_at. Download re-checks it (study_file_expired past it).
--
-- Sweep design (Worker quarter-hour cron, service_role RPCs below):
--   study_file_sweep_candidates() lists materials whose file is expired
--   under the owner's CURRENT plan, or whose pending upload is >24h old.
--   The Worker calls study_file_expire_for(material_id) FIRST: it
--   re-validates under the per-member advisory lock and atomically claims
--   the outcome (expired -> material row deleted; stale pending on a ready
--   material -> pending slot cleared; stale pending with no ready file ->
--   row deleted), returning the object paths to delete. Claiming in the DB
--   before deleting bytes means a plan upgrade landing mid-sweep can never
--   leave a live row pointing at deleted bytes; a failed object delete
--   just leaves an unreferenced object, which the orphan pass reclaims.
--   study_file_referenced_paths() returns every ready+pending path so the
--   Worker can list the bucket and delete unreferenced objects older than
--   1h (the grace covers reserve->finalize races and clock skew). That
--   orphan pass is also what reclaims bytes when a member deletes a
--   material/subject or study_prune_expired() removes old rows.
--
-- NOTE (deliberate, per the approved contract): an expired file material's
-- ROW is deleted by the sweep, unlike v2's derive-do-not-destroy metadata
-- retention. Its quiz links cascade away; explanations detach
-- (material_id SET NULL). Upgrading after the sweep does not bring the
-- file or its material back.
--
-- Security shape identical to v2/v3: all file RPCs are *_for twins,
-- service_role-only (the Worker passes the verified actor uid; a body uid
-- is never trusted), suspended members refused by
-- study_timetable_assert_actor, per-member advisory lock on writes,
-- over-plan subjects frozen. Storage paths are server-built:
-- <uid>/<material_id>/<uuid>.<ext-from-mime> — the client never names a
-- path. study_hub_get strips every file_* column and exposes only
-- file:{name,mime,size,ready} (null for legacy name-only rows).
--
-- Idempotent. Rollback: drop the study_material_file_* / study_file_*
-- functions, restore the v3 study_hub_get_for / study_material_add_for /
-- study_material_update_for / study_material_set_completed_for bodies and
-- study_limits, drop the file_* columns, delete the bucket + its objects,
-- restore the 160000 plan features.

-- ---------------------------------------------------------------------------
-- 1) Private bucket, service-key only. Any pre-existing anon/authenticated
--    policy mentioning this bucket is dropped so the contract ("no storage
--    policies") holds even if someone added one by hand.
-- ---------------------------------------------------------------------------
INSERT INTO storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
VALUES (
  'study-material-files', 'study-material-files', false, 10485760,
  ARRAY[
    'application/pdf',
    'application/msword',
    'application/vnd.openxmlformats-officedocument.wordprocessingml.document',
    'application/vnd.ms-excel',
    'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
    'application/vnd.ms-powerpoint',
    'application/vnd.openxmlformats-officedocument.presentationml.presentation',
    'text/plain',
    'text/markdown',
    'image/jpeg',
    'image/png',
    'image/webp'
  ])
ON CONFLICT (id) DO UPDATE
  SET public = false,
      file_size_limit = 10485760,
      allowed_mime_types = EXCLUDED.allowed_mime_types;

DO $$
DECLARE
  v_policy record;
BEGIN
  FOR v_policy IN
    SELECT policyname FROM pg_policies
    WHERE schemaname = 'storage' AND tablename = 'objects'
      AND (COALESCE(qual, '') LIKE '%study-material-files%'
           OR COALESCE(with_check, '') LIKE '%study-material-files%')
  LOOP
    EXECUTE format('DROP POLICY IF EXISTS %I ON storage.objects', v_policy.policyname);
  END LOOP;
END $$;

-- ---------------------------------------------------------------------------
-- 2) File columns on study_materials.
-- ---------------------------------------------------------------------------
ALTER TABLE public.study_materials
  ADD COLUMN IF NOT EXISTS file_storage_path text,
  ADD COLUMN IF NOT EXISTS file_name text,
  ADD COLUMN IF NOT EXISTS file_mime text,
  ADD COLUMN IF NOT EXISTS file_size_bytes bigint,
  ADD COLUMN IF NOT EXISTS file_status text,
  ADD COLUMN IF NOT EXISTS file_uploaded_at timestamptz,
  ADD COLUMN IF NOT EXISTS file_pending_path text,
  ADD COLUMN IF NOT EXISTS file_pending_name text,
  ADD COLUMN IF NOT EXISTS file_pending_mime text,
  ADD COLUMN IF NOT EXISTS file_pending_size_bytes bigint,
  ADD COLUMN IF NOT EXISTS file_pending_at timestamptz;

DO $$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_constraint
                 WHERE conname = 'study_materials_file_storage_path_key'
                   AND conrelid = 'public.study_materials'::regclass) THEN
    ALTER TABLE public.study_materials
      ADD CONSTRAINT study_materials_file_storage_path_key
      UNIQUE (file_storage_path);
  END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_constraint
                 WHERE conname = 'study_materials_file_pending_path_key'
                   AND conrelid = 'public.study_materials'::regclass) THEN
    ALTER TABLE public.study_materials
      ADD CONSTRAINT study_materials_file_pending_path_key
      UNIQUE (file_pending_path);
  END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_constraint
                 WHERE conname = 'study_materials_file_status_check'
                   AND conrelid = 'public.study_materials'::regclass) THEN
    ALTER TABLE public.study_materials
      ADD CONSTRAINT study_materials_file_status_check
      CHECK (file_status IS NULL OR file_status IN ('pending','ready'));
  END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_constraint
                 WHERE conname = 'study_materials_file_size_check'
                   AND conrelid = 'public.study_materials'::regclass) THEN
    ALTER TABLE public.study_materials
      ADD CONSTRAINT study_materials_file_size_check
      CHECK ((file_size_bytes IS NULL OR file_size_bytes BETWEEN 1 AND 10485760)
         AND (file_pending_size_bytes IS NULL
              OR file_pending_size_bytes BETWEEN 1 AND 10485760));
  END IF;
END $$;

-- Quota + sweep scans are per member / by pending age.
CREATE INDEX IF NOT EXISTS study_materials_user_file_idx
  ON public.study_materials (user_id)
  WHERE file_storage_path IS NOT NULL OR file_pending_path IS NOT NULL;
CREATE INDEX IF NOT EXISTS study_materials_file_pending_at_idx
  ON public.study_materials (file_pending_at)
  WHERE file_pending_path IS NOT NULL;

-- ---------------------------------------------------------------------------
-- 3) Limits: max_file_bytes + file_storage_bytes quota per plan. Every
--    other number is byte-identical to 20270101160000.
-- ---------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.study_limits(p_rank integer)
RETURNS jsonb
LANGUAGE sql IMMUTABLE
AS $$
  SELECT CASE COALESCE(p_rank, 1)
    WHEN 4 THEN jsonb_build_object(
      'tier','diamond','subjects_per_month',100,'materials_per_subject',1000,
      'explanations_per_subject',2000,'retention_days',365,
      'cosmo_per_day',300,'files_per_day',1200,'images_per_day',40,
      'max_file_bytes',10485760,'file_storage_bytes',8589934592)
    WHEN 3 THEN jsonb_build_object(
      'tier','gold','subjects_per_month',30,'materials_per_subject',200,
      'explanations_per_subject',500,'retention_days',90,
      'cosmo_per_day',150,'files_per_day',600,'images_per_day',20,
      'max_file_bytes',10485760,'file_storage_bytes',2147483648)
    WHEN 2 THEN jsonb_build_object(
      'tier','silver','subjects_per_month',10,'materials_per_subject',50,
      'explanations_per_subject',100,'retention_days',30,
      'cosmo_per_day',50,'files_per_day',50,'images_per_day',10,
      'max_file_bytes',10485760,'file_storage_bytes',524288000)
    ELSE jsonb_build_object(
      'tier','free','subjects_per_month',3,'materials_per_subject',10,
      'explanations_per_subject',20,'retention_days',7,
      'cosmo_per_day',10,'files_per_day',3,'images_per_day',5,
      'max_file_bytes',10485760,'file_storage_bytes',104857600)
  END;
$$;
REVOKE ALL ON FUNCTION public.study_limits(integer) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.study_limits(integer) TO service_role;

-- Plan descriptions: the retention line now also states the study file
-- storage quota (exact enforced numbers). All other lines byte-identical
-- to 20270101160000. Free has no subscription_plans row (100 MiB / 7 days
-- live in study_limits(1)).
UPDATE public.subscription_plans SET features = ARRAY[
  'المساعد كوزمو: 50 طلب ذكاء اصطناعي في اليوم',
  'استخراج أو توليد من ملف 50 مرة في اليوم',
  'توليد صور 10 في اليوم',
  'مذاكرتي: 10 مواد في الشهر، 50 عنصرًا و100 شرح محفوظ في المادة',
  'مذاكرتي: تخزين ملفات 500 ميجابايت (الملف لحد 10 ميجابايت)، والاحتفاظ بشروحات ومواد مذاكرتي 30 يوم',
  'كل مزايا المجانية'
]::TEXT[] WHERE id = 'silver';

UPDATE public.subscription_plans SET features = ARRAY[
  'كوزمو 150 طلب/يوم بمستوى جهد متوسط',
  'ملفات 600/يوم',
  'صور 20/يوم',
  'السبورة الذكية بالكتابة والرسم والصوت',
  'مذاكرتي: 30 مادة في الشهر، 200 عنصر و500 شرح محفوظ في المادة',
  'مذاكرتي: تخزين ملفات 2 جيجابايت (الملف لحد 10 ميجابايت)، والاحتفاظ بشروحات ومواد مذاكرتي 90 يوم',
  'كل مزايا الفضية'
]::TEXT[] WHERE id = 'gold';

UPDATE public.subscription_plans SET features = ARRAY[
  'كوزمو 300 طلب/يوم بأعلى مستوى جهد',
  'ملفات 1200/يوم',
  'صور 40/يوم',
  'السبورة الذكية',
  'مذاكرتي: 100 مادة في الشهر، 1000 عنصر و2000 شرح محفوظ في المادة',
  'مذاكرتي: تخزين ملفات 8 جيجابايت (الملف لحد 10 ميجابايت)، والاحتفاظ بشروحات ومواد مذاكرتي 365 يوم',
  'كل مزايا الذهبية'
]::TEXT[] WHERE id = 'diamond';

-- ---------------------------------------------------------------------------
-- 4) Helpers.
-- ---------------------------------------------------------------------------
-- The one mime allow-list, mirrored by the bucket. Returns the storage
-- extension for a mime, or NULL when the type is not allowed.
CREATE OR REPLACE FUNCTION public.study_file_mime_ext(p_mime text)
RETURNS text
LANGUAGE sql IMMUTABLE
AS $$
  SELECT CASE lower(trim(COALESCE(p_mime, '')))
    WHEN 'application/pdf' THEN 'pdf'
    WHEN 'application/msword' THEN 'doc'
    WHEN 'application/vnd.openxmlformats-officedocument.wordprocessingml.document' THEN 'docx'
    WHEN 'application/vnd.ms-excel' THEN 'xls'
    WHEN 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet' THEN 'xlsx'
    WHEN 'application/vnd.ms-powerpoint' THEN 'ppt'
    WHEN 'application/vnd.openxmlformats-officedocument.presentationml.presentation' THEN 'pptx'
    WHEN 'text/plain' THEN 'txt'
    WHEN 'text/markdown' THEN 'md'
    WHEN 'image/jpeg' THEN 'jpg'
    WHEN 'image/png' THEN 'png'
    WHEN 'image/webp' THEN 'webp'
    ELSE NULL
  END;
$$;
REVOKE ALL ON FUNCTION public.study_file_mime_ext(text) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.study_file_mime_ext(text) TO service_role;

-- The public shape of one material: every file_* column stripped, replaced
-- by file:{name,mime,size,ready} (null when there is no ready file — legacy
-- name-only rows included) plus visible_until. Used by study_hub_get_for
-- and the material write RPCs so a storage path never reaches a client.
CREATE OR REPLACE FUNCTION public.study_material_public_json(
  p_row public.study_materials, p_retention_days integer
)
RETURNS jsonb
LANGUAGE sql STABLE
AS $$
  SELECT (to_jsonb(p_row)
            - 'file_storage_path' - 'file_name' - 'file_mime'
            - 'file_size_bytes' - 'file_status' - 'file_uploaded_at'
            - 'file_pending_path' - 'file_pending_name'
            - 'file_pending_mime' - 'file_pending_size_bytes'
            - 'file_pending_at')
         || jsonb_build_object(
              'visible_until',
                p_row.created_at + make_interval(days => p_retention_days),
              'file_pending_replace', p_row.file_pending_path IS NOT NULL,
              'file', CASE
                WHEN p_row.file_storage_path IS NOT NULL
                     AND p_row.file_status = 'ready'
                THEN jsonb_build_object(
                       'name', p_row.file_name,
                       'mime', p_row.file_mime,
                       'size', p_row.file_size_bytes,
                       'ready', true)
                ELSE NULL
              END);
$$;
REVOKE ALL ON FUNCTION public.study_material_public_json(public.study_materials, integer)
  FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.study_material_public_json(public.study_materials, integer)
  TO service_role;

-- Bytes counting against the member's quota right now: retention-visible
-- ready files + pending uploads still inside their 24h window. The target
-- material's own pending slot can be excluded when it is being re-reserved
-- (the old pending object is replaced, not added to).
CREATE OR REPLACE FUNCTION public.study_file_used_bytes(
  p_actor_uid text, p_retention_days integer,
  p_exclude_pending_material uuid DEFAULT NULL
)
RETURNS bigint
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public
AS $$
  SELECT COALESCE(sum(
           (CASE WHEN file_storage_path IS NOT NULL AND file_status = 'ready'
                  AND created_at + make_interval(days => p_retention_days) > now()
                 THEN COALESCE(file_size_bytes, 0) ELSE 0 END)
           + (CASE WHEN file_pending_path IS NOT NULL
                    AND file_pending_at > now() - interval '24 hours'
                    AND (p_exclude_pending_material IS NULL
                         OR id <> p_exclude_pending_material)
                   THEN COALESCE(file_pending_size_bytes, 0) ELSE 0 END)
         ), 0)::bigint
  FROM public.study_materials
  WHERE user_id = p_actor_uid
    AND (file_storage_path IS NOT NULL OR file_pending_path IS NOT NULL);
$$;
REVOKE ALL ON FUNCTION public.study_file_used_bytes(text, integer, uuid)
  FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.study_file_used_bytes(text, integer, uuid)
  TO service_role;

-- ---------------------------------------------------------------------------
-- 5) Reserve an upload. New material (p_material_id NULL): creates the
--    hidden pending row under the materials cap. Existing kind='file'
--    material: fills the pending-replace slot (title/note/material_type
--    updated when provided non-null). Returns {material_id, path,
--    replaced_pending_path} — the Worker signs an upload URL for path and
--    deletes replaced_pending_path's object when present.
-- ---------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.study_material_file_reserve_for(
  p_actor_uid text,
  p_subject_id uuid,
  p_material_type text,
  p_title text,
  p_note text,
  p_file_name text,
  p_mime_type text,
  p_size_bytes bigint,
  p_material_id uuid DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public
AS $$
DECLARE
  v_limits jsonb;
  v_retention integer;
  v_ext text;
  v_material public.study_materials%ROWTYPE;
  v_material_id uuid;
  v_path text;
  v_replaced_pending text;
  v_count integer;
  v_used bigint;
BEGIN
  PERFORM public.study_timetable_assert_actor(p_actor_uid);
  PERFORM pg_advisory_xact_lock(hashtext('study:' || p_actor_uid));
  v_limits := public.study_limits(public.membership_rank(p_actor_uid));
  v_retention := (v_limits ->> 'retention_days')::integer;

  v_ext := public.study_file_mime_ext(p_mime_type);
  IF v_ext IS NULL THEN
    RAISE EXCEPTION 'study_file_type_not_allowed';
  END IF;
  IF p_size_bytes IS NULL OR p_size_bytes < 1 THEN
    RAISE EXCEPTION 'invalid_file';
  END IF;
  IF p_size_bytes > (v_limits ->> 'max_file_bytes')::bigint THEN
    RAISE EXCEPTION 'study_file_too_large';
  END IF;
  IF p_file_name IS NULL
     OR char_length(trim(p_file_name)) NOT BETWEEN 1 AND 255
     OR trim(p_file_name) ~ '[/\\]'
     OR trim(p_file_name) ~ '[[:cntrl:]]'
     OR char_length(COALESCE(p_note, '')) > 2000
     OR COALESCE(p_material_type, 'lecture') NOT IN ('lecture','section') THEN
    RAISE EXCEPTION 'invalid_file';
  END IF;

  IF p_material_id IS NULL THEN
    IF p_subject_id IS NULL
       OR p_title IS NULL OR char_length(trim(p_title)) NOT BETWEEN 1 AND 200 THEN
      RAISE EXCEPTION 'invalid_material';
    END IF;
    PERFORM public.study_assert_subject_writable(
      p_actor_uid, p_subject_id, (v_limits ->> 'subjects_per_month')::integer);
    -- Pending rows count toward the cap: reserving cannot bypass it.
    SELECT count(*) INTO v_count FROM public.study_materials
    WHERE subject_id = p_subject_id AND user_id = p_actor_uid
      AND created_at + make_interval(days => v_retention) > now();
    IF v_count >= (v_limits ->> 'materials_per_subject')::integer THEN
      RAISE EXCEPTION 'study_material_limit';
    END IF;
  ELSE
    SELECT * INTO v_material FROM public.study_materials
    WHERE id = p_material_id AND user_id = p_actor_uid;
    IF NOT FOUND OR v_material.kind <> 'file' THEN
      RAISE EXCEPTION 'not_found';
    END IF;
    IF p_subject_id IS NOT NULL AND p_subject_id <> v_material.subject_id THEN
      RAISE EXCEPTION 'invalid_material';
    END IF;
    IF p_title IS NOT NULL
       AND char_length(trim(p_title)) NOT BETWEEN 1 AND 200 THEN
      RAISE EXCEPTION 'invalid_material';
    END IF;
    IF v_material.created_at + make_interval(days => v_retention) <= now() THEN
      RAISE EXCEPTION 'study_file_expired';
    END IF;
    PERFORM public.study_assert_subject_writable(
      p_actor_uid, v_material.subject_id,
      (v_limits ->> 'subjects_per_month')::integer);
    v_replaced_pending := v_material.file_pending_path;
  END IF;

  v_used := public.study_file_used_bytes(p_actor_uid, v_retention, p_material_id);
  IF v_used + p_size_bytes > (v_limits ->> 'file_storage_bytes')::bigint THEN
    RAISE EXCEPTION 'study_file_quota_exceeded';
  END IF;

  v_material_id := COALESCE(p_material_id, gen_random_uuid());
  v_path := p_actor_uid || '/' || v_material_id::text || '/'
            || gen_random_uuid()::text || '.' || v_ext;

  IF p_material_id IS NULL THEN
    INSERT INTO public.study_materials (
      id, user_id, subject_id, kind, material_type, title, source_ref, note,
      file_status, file_pending_path, file_pending_name, file_pending_mime,
      file_pending_size_bytes, file_pending_at)
    VALUES (
      v_material_id, p_actor_uid, p_subject_id, 'file',
      COALESCE(p_material_type, 'lecture'), trim(p_title),
      trim(p_file_name),
      NULLIF(trim(COALESCE(p_note, '')), ''),
      'pending', v_path, trim(p_file_name),
      lower(trim(p_mime_type)), p_size_bytes, now());
  ELSE
    UPDATE public.study_materials
    SET title = CASE WHEN p_title IS NULL THEN title ELSE trim(p_title) END,
        note = CASE WHEN p_note IS NULL THEN note
                    ELSE NULLIF(trim(p_note), '') END,
        material_type = COALESCE(p_material_type, material_type),
        file_pending_path = v_path,
        file_pending_name = trim(p_file_name),
        file_pending_mime = lower(trim(p_mime_type)),
        file_pending_size_bytes = p_size_bytes,
        file_pending_at = now()
    WHERE id = p_material_id AND user_id = p_actor_uid;
  END IF;

  RETURN jsonb_build_object(
    'material_id', v_material_id,
    'path', v_path,
    'replaced_pending_path', v_replaced_pending);
END;
$$;
REVOKE ALL ON FUNCTION public.study_material_file_reserve_for(text, uuid, text, text, text, text, text, bigint, uuid)
  FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.study_material_file_reserve_for(text, uuid, text, text, text, text, text, bigint, uuid)
  TO service_role;

-- ---------------------------------------------------------------------------
-- 6) The pending slot, for the Worker's finalize verification. Returns
--    {material_id, path, file_name, mime_type, size_bytes} where size_bytes
--    is the declared size the actual object must not exceed.
-- ---------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.study_material_file_pending_for(
  p_actor_uid text, p_material_id uuid
)
RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public
AS $$
DECLARE
  v_material public.study_materials%ROWTYPE;
BEGIN
  PERFORM public.study_timetable_assert_actor(p_actor_uid);
  SELECT * INTO v_material FROM public.study_materials
  WHERE id = p_material_id AND user_id = p_actor_uid;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'not_found';
  END IF;
  IF v_material.file_pending_path IS NULL THEN
    RAISE EXCEPTION 'study_file_no_pending';
  END IF;
  RETURN jsonb_build_object(
    'material_id', v_material.id,
    'path', v_material.file_pending_path,
    'file_name', v_material.file_pending_name,
    'mime_type', v_material.file_pending_mime,
    'size_bytes', v_material.file_pending_size_bytes);
END;
$$;
REVOKE ALL ON FUNCTION public.study_material_file_pending_for(text, uuid)
  FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.study_material_file_pending_for(text, uuid)
  TO service_role;

-- ---------------------------------------------------------------------------
-- 7) Finalize: swap pending -> ready. The Worker has already verified the
--    object exists and measured it; actual must fit the declared size and
--    the per-file cap. Returns {material_id, old_path, file, visible_until}
--    — old_path is the replaced ready object for the Worker to delete.
-- ---------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.study_material_file_finalize_for(
  p_actor_uid text, p_material_id uuid, p_actual_size_bytes bigint
)
RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public
AS $$
DECLARE
  v_limits jsonb;
  v_retention integer;
  v_material public.study_materials%ROWTYPE;
  v_row public.study_materials%ROWTYPE;
  v_old_path text;
BEGIN
  PERFORM public.study_timetable_assert_actor(p_actor_uid);
  PERFORM pg_advisory_xact_lock(hashtext('study:' || p_actor_uid));
  v_limits := public.study_limits(public.membership_rank(p_actor_uid));
  v_retention := (v_limits ->> 'retention_days')::integer;
  SELECT * INTO v_material FROM public.study_materials
  WHERE id = p_material_id AND user_id = p_actor_uid;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'not_found';
  END IF;
  IF v_material.file_pending_path IS NULL THEN
    RAISE EXCEPTION 'study_file_no_pending';
  END IF;
  IF p_actual_size_bytes IS NULL OR p_actual_size_bytes < 1
     OR p_actual_size_bytes > v_material.file_pending_size_bytes
     OR p_actual_size_bytes > (v_limits ->> 'max_file_bytes')::bigint THEN
    RAISE EXCEPTION 'study_file_too_large';
  END IF;
  v_old_path := v_material.file_storage_path;
  UPDATE public.study_materials
  SET file_storage_path = file_pending_path,
      file_name = file_pending_name,
      file_mime = file_pending_mime,
      file_size_bytes = p_actual_size_bytes,
      file_status = 'ready',
      file_uploaded_at = now(),
      source_ref = file_pending_name,
      file_pending_path = NULL,
      file_pending_name = NULL,
      file_pending_mime = NULL,
      file_pending_size_bytes = NULL,
      file_pending_at = NULL
  WHERE id = p_material_id AND user_id = p_actor_uid
  RETURNING * INTO v_row;
  RETURN jsonb_build_object(
    'material_id', v_row.id,
    'old_path', v_old_path,
    'file', jsonb_build_object(
      'name', v_row.file_name, 'mime', v_row.file_mime,
      'size', v_row.file_size_bytes, 'ready', true),
    'visible_until', v_row.created_at + make_interval(days => v_retention));
END;
$$;
REVOKE ALL ON FUNCTION public.study_material_file_finalize_for(text, uuid, bigint)
  FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.study_material_file_finalize_for(text, uuid, bigint)
  TO service_role;

-- ---------------------------------------------------------------------------
-- 8) Download check: owner + ready file + inside the current plan's
--    retention window. Returns {path, file_name, mime_type, size_bytes,
--    visible_until} for the Worker to sign (120s).
-- ---------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.study_material_file_download_for(
  p_actor_uid text, p_material_id uuid
)
RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public
AS $$
DECLARE
  v_limits jsonb;
  v_retention integer;
  v_material public.study_materials%ROWTYPE;
  v_visible_until timestamptz;
BEGIN
  PERFORM public.study_timetable_assert_actor(p_actor_uid);
  v_limits := public.study_limits(public.membership_rank(p_actor_uid));
  v_retention := (v_limits ->> 'retention_days')::integer;
  SELECT * INTO v_material FROM public.study_materials
  WHERE id = p_material_id AND user_id = p_actor_uid;
  IF NOT FOUND
     OR v_material.file_storage_path IS NULL
     OR v_material.file_status IS DISTINCT FROM 'ready' THEN
    RAISE EXCEPTION 'not_found';
  END IF;
  v_visible_until := v_material.created_at + make_interval(days => v_retention);
  IF v_visible_until <= now() THEN
    RAISE EXCEPTION 'study_file_expired';
  END IF;
  RETURN jsonb_build_object(
    'material_id', v_material.id,
    'path', v_material.file_storage_path,
    'file_name', v_material.file_name,
    'mime_type', v_material.file_mime,
    'size_bytes', v_material.file_size_bytes,
    'visible_until', v_visible_until);
END;
$$;
REVOKE ALL ON FUNCTION public.study_material_file_download_for(text, uuid)
  FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.study_material_file_download_for(text, uuid)
  TO service_role;

-- ---------------------------------------------------------------------------
-- 9) Cancel a pending upload. A new pending material's row is deleted; an
--    existing material just loses its pending slot. Idempotent when there
--    is nothing pending. Returns {path, deleted_material} — path is the
--    pending object for the Worker to delete (null when none).
-- ---------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.study_material_file_cancel_for(
  p_actor_uid text, p_material_id uuid
)
RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public
AS $$
DECLARE
  v_material public.study_materials%ROWTYPE;
  v_path text;
  v_deleted boolean := false;
BEGIN
  PERFORM public.study_timetable_assert_actor(p_actor_uid);
  PERFORM pg_advisory_xact_lock(hashtext('study:' || p_actor_uid));
  SELECT * INTO v_material FROM public.study_materials
  WHERE id = p_material_id AND user_id = p_actor_uid;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'not_found';
  END IF;
  v_path := v_material.file_pending_path;
  IF v_path IS NULL THEN
    RETURN jsonb_build_object('path', NULL, 'deleted_material', false);
  END IF;
  IF v_material.file_storage_path IS NULL THEN
    DELETE FROM public.study_materials
    WHERE id = p_material_id AND user_id = p_actor_uid;
    v_deleted := true;
  ELSE
    UPDATE public.study_materials
    SET file_pending_path = NULL, file_pending_name = NULL,
        file_pending_mime = NULL, file_pending_size_bytes = NULL,
        file_pending_at = NULL
    WHERE id = p_material_id AND user_id = p_actor_uid;
  END IF;
  RETURN jsonb_build_object('path', v_path, 'deleted_material', v_deleted);
END;
$$;
REVOKE ALL ON FUNCTION public.study_material_file_cancel_for(text, uuid)
  FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.study_material_file_cancel_for(text, uuid)
  TO service_role;

-- ---------------------------------------------------------------------------
-- 10) Sweep: candidates, atomic claim, referenced paths. See the header
--     for the ordering rationale. Candidates are capped per run; the cron
--     runs every 15 minutes and drains any backlog.
-- ---------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.study_file_sweep_candidates()
RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public
AS $$
DECLARE
  v_result jsonb;
BEGIN
  SELECT COALESCE(jsonb_agg(candidate ORDER BY candidate ->> 'reason',
                                          candidate ->> 'material_id'), '[]'::jsonb)
  INTO v_result
  FROM (
    SELECT jsonb_build_object(
             'material_id', m.id,
             'reason', CASE
               WHEN m.created_at + make_interval(
                      days => (public.study_limits(
                                 public.membership_rank(m.user_id))
                               ->> 'retention_days')::integer) <= now()
               THEN 'expired' ELSE 'pending_stale' END,
             'paths', to_jsonb(ARRAY_REMOVE(
                        ARRAY[m.file_storage_path, m.file_pending_path], NULL))
           ) AS candidate
    FROM public.study_materials m
    WHERE (m.file_storage_path IS NOT NULL OR m.file_pending_path IS NOT NULL)
      AND (
        m.created_at + make_interval(
          days => (public.study_limits(public.membership_rank(m.user_id))
                   ->> 'retention_days')::integer) <= now()
        OR (m.file_pending_path IS NOT NULL
            AND m.file_pending_at <= now() - interval '24 hours')
      )
    ORDER BY m.created_at
    LIMIT 500
  ) candidates;
  RETURN v_result;
END;
$$;
REVOKE ALL ON FUNCTION public.study_file_sweep_candidates()
  FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.study_file_sweep_candidates() TO service_role;

-- Claims one candidate under the owner's advisory lock, re-validating the
-- expiry/staleness at claim time. Returns {action, paths}:
--   deleted_expired  — retention passed: row deleted, delete both objects
--   deleted_pending  — stale pending, no ready file: row deleted
--   cleared_pending  — stale pending on a ready material: slot cleared,
--                      delete only the pending object
--   none             — no longer eligible (e.g. plan upgraded): delete
--                      nothing, paths empty
CREATE OR REPLACE FUNCTION public.study_file_expire_for(p_material_id uuid)
RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public
AS $$
DECLARE
  v_material public.study_materials%ROWTYPE;
  v_retention integer;
BEGIN
  SELECT * INTO v_material FROM public.study_materials WHERE id = p_material_id;
  IF NOT FOUND THEN
    RETURN jsonb_build_object('action', 'none', 'paths', '[]'::jsonb);
  END IF;
  PERFORM pg_advisory_xact_lock(hashtext('study:' || v_material.user_id));
  SELECT * INTO v_material FROM public.study_materials WHERE id = p_material_id;
  IF NOT FOUND THEN
    RETURN jsonb_build_object('action', 'none', 'paths', '[]'::jsonb);
  END IF;
  v_retention := (public.study_limits(public.membership_rank(v_material.user_id))
                  ->> 'retention_days')::integer;

  IF (v_material.file_storage_path IS NOT NULL
      OR v_material.file_pending_path IS NOT NULL)
     AND v_material.created_at + make_interval(days => v_retention) <= now() THEN
    DELETE FROM public.study_materials WHERE id = p_material_id;
    RETURN jsonb_build_object(
      'action', 'deleted_expired',
      'paths', to_jsonb(ARRAY_REMOVE(
        ARRAY[v_material.file_storage_path, v_material.file_pending_path],
        NULL)));
  END IF;

  IF v_material.file_pending_path IS NOT NULL
     AND v_material.file_pending_at <= now() - interval '24 hours' THEN
    IF v_material.file_storage_path IS NULL THEN
      DELETE FROM public.study_materials WHERE id = p_material_id;
      RETURN jsonb_build_object(
        'action', 'deleted_pending',
        'paths', to_jsonb(ARRAY[v_material.file_pending_path]));
    END IF;
    UPDATE public.study_materials
    SET file_pending_path = NULL, file_pending_name = NULL,
        file_pending_mime = NULL, file_pending_size_bytes = NULL,
        file_pending_at = NULL
    WHERE id = p_material_id;
    RETURN jsonb_build_object(
      'action', 'cleared_pending',
      'paths', to_jsonb(ARRAY[v_material.file_pending_path]));
  END IF;

  RETURN jsonb_build_object('action', 'none', 'paths', '[]'::jsonb);
END;
$$;
REVOKE ALL ON FUNCTION public.study_file_expire_for(uuid)
  FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.study_file_expire_for(uuid) TO service_role;

-- Every object path a row still references (ready + pending). The Worker's
-- orphan pass deletes bucket objects outside this set once they are >1h
-- old; if this call fails the Worker must skip the orphan pass entirely.
CREATE OR REPLACE FUNCTION public.study_file_referenced_paths()
RETURNS jsonb
LANGUAGE sql SECURITY DEFINER SET search_path = public
AS $$
  SELECT COALESCE(jsonb_agg(path), '[]'::jsonb)
  FROM (
    SELECT file_storage_path AS path FROM public.study_materials
    WHERE file_storage_path IS NOT NULL
    UNION ALL
    SELECT file_pending_path FROM public.study_materials
    WHERE file_pending_path IS NOT NULL
  ) referenced;
$$;
REVOKE ALL ON FUNCTION public.study_file_referenced_paths()
  FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.study_file_referenced_paths() TO service_role;

-- ---------------------------------------------------------------------------
-- 11) study_hub_get_for: hide pending new materials, strip file_* columns,
--     expose file:{name,mime,size,ready}|null + visible_until, and report
--     file storage usage. Everything else identical to the v3 body.
-- ---------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.study_hub_get_for(
  p_actor_uid text, p_month text DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public
AS $$
DECLARE
  v_rank integer;
  v_limits jsonb;
  v_retention integer;
  v_month text := COALESCE(p_month, public.study_current_month());
  v_subjects jsonb;
  v_materials jsonb;
  v_explanations jsonb;
  v_focus jsonb;
  v_subject_count integer;
  v_quiz_link_count integer;
BEGIN
  PERFORM public.study_timetable_assert_actor(p_actor_uid);
  PERFORM public.study_assert_month(v_month);
  v_rank := public.membership_rank(p_actor_uid);
  v_limits := public.study_limits(v_rank);
  v_retention := (v_limits ->> 'retention_days')::integer;

  SELECT COALESCE(jsonb_agg(
           to_jsonb(s) || jsonb_build_object('progress', jsonb_build_object(
             'materials_total', COALESCE(p.total, 0),
             'materials_completed', COALESCE(p.done, 0),
             'lectures_total', COALESCE(p.lectures_total, 0),
             'lectures_completed', COALESCE(p.lectures_done, 0),
             'sections_total', COALESCE(p.sections_total, 0),
             'sections_completed', COALESCE(p.sections_done, 0),
             'percent', CASE WHEN COALESCE(p.total, 0) > 0
               THEN round(100.0 * p.done / p.total)::integer ELSE 0 END))
           ORDER BY s.archived, s.sort_order, s.created_at), '[]'::jsonb),
         count(*) FILTER (WHERE NOT s.archived)
  INTO v_subjects, v_subject_count
  FROM public.study_subjects s
  LEFT JOIN LATERAL (
    SELECT count(*)::integer AS total,
           count(*) FILTER (WHERE m.completed)::integer AS done,
           count(*) FILTER (WHERE m.material_type = 'lecture')::integer AS lectures_total,
           count(*) FILTER (WHERE m.material_type = 'lecture' AND m.completed)::integer AS lectures_done,
           count(*) FILTER (WHERE m.material_type = 'section')::integer AS sections_total,
           count(*) FILTER (WHERE m.material_type = 'section' AND m.completed)::integer AS sections_done
    FROM public.study_materials m
    WHERE m.subject_id = s.id AND m.user_id = p_actor_uid
      AND m.created_at + make_interval(days => v_retention) > now()
      -- A pending first upload is not a material yet: invisible until
      -- finalize (a pending replace keeps its ready file visible).
      AND NOT (COALESCE(m.file_status, '') = 'pending' AND m.file_storage_path IS NULL)
  ) p ON true
  WHERE s.user_id = p_actor_uid AND s.target_month = v_month;

  SELECT COALESCE(jsonb_agg(
           public.study_material_public_json(m, v_retention)
           || jsonb_build_object(
             'explanations', COALESCE((
               SELECT jsonb_agg(
                        to_jsonb(e) || jsonb_build_object(
                          'visible_until',
                          e.created_at + make_interval(days => v_retention))
                        ORDER BY e.created_at DESC)
               FROM public.study_explanations e
               WHERE e.material_id = m.id AND e.user_id = p_actor_uid
                 AND e.created_at + make_interval(days => v_retention) > now()
             ), '[]'::jsonb),
             'quizzes', COALESCE((
               SELECT jsonb_agg(jsonb_build_object(
                        'quiz_id', l.quiz_id,
                        'title', q.title,
                        'is_own', q.creator_id = p_actor_uid,
                        'linked_at', l.created_at)
                      ORDER BY l.created_at DESC)
               FROM public.study_material_quizzes l
               JOIN public.quizzes q ON q.id = l.quiz_id
               WHERE l.material_id = m.id AND l.user_id = p_actor_uid
                 AND (q.creator_id = p_actor_uid
                      OR COALESCE(q.distribution_routing, 'public') = 'public')
             ), '[]'::jsonb))
           ORDER BY m.created_at DESC), '[]'::jsonb)
  INTO v_materials
  FROM public.study_materials m
  JOIN public.study_subjects s ON s.id = m.subject_id
  WHERE m.user_id = p_actor_uid AND s.target_month = v_month
    AND m.created_at + make_interval(days => v_retention) > now()
    AND NOT (COALESCE(m.file_status, '') = 'pending' AND m.file_storage_path IS NULL);

  SELECT COALESCE(jsonb_agg(
           to_jsonb(e) || jsonb_build_object(
             'visible_until', e.created_at + make_interval(days => v_retention))
           ORDER BY e.created_at DESC), '[]'::jsonb)
  INTO v_explanations
  FROM public.study_explanations e
  JOIN public.study_subjects s ON s.id = e.subject_id
  WHERE e.user_id = p_actor_uid AND s.target_month = v_month
    AND e.created_at + make_interval(days => v_retention) > now();

  SELECT count(*) INTO v_quiz_link_count
  FROM public.study_material_quizzes l
  JOIN public.study_materials m ON m.id = l.material_id
  JOIN public.study_subjects s ON s.id = m.subject_id
  WHERE l.user_id = p_actor_uid AND s.target_month = v_month
    AND m.created_at + make_interval(days => v_retention) > now()
    AND NOT (COALESCE(m.file_status, '') = 'pending' AND m.file_storage_path IS NULL);

  SELECT to_jsonb(f) INTO v_focus FROM public.study_month_focus f
  WHERE f.user_id = p_actor_uid AND f.month_key = v_month;

  RETURN jsonb_build_object(
    'month', v_month,
    'rank', v_rank,
    'tier', v_limits ->> 'tier',
    'limits', v_limits,
    'retention_days', v_retention,
    'usage', jsonb_build_object(
      'subjects', COALESCE(v_subject_count, 0),
      'materials', jsonb_array_length(v_materials),
      'explanations', jsonb_array_length(v_explanations),
      'material_quizzes', COALESCE(v_quiz_link_count, 0),
      'file_storage_bytes',
        public.study_file_used_bytes(p_actor_uid, v_retention)),
    'month_focus', v_focus,
    'subjects', v_subjects,
    'materials', v_materials,
    'explanations', v_explanations);
END;
$$;
REVOKE ALL ON FUNCTION public.study_hub_get_for(text, text) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.study_hub_get_for(text, text) TO service_role;

-- ---------------------------------------------------------------------------
-- 12) Material write RPCs return the same sanitized shape (their v3 bodies
--     returned to_jsonb(row), which would now leak storage paths). Logic
--     unchanged from 20270101180000; only the RETURN shape is sanitized.
--     Note: study_material_update_for changing kind away from 'file' does
--     not delete stored bytes — the row keeps its file columns and the
--     sweep/orphan passes still reclaim them at retention expiry.
-- ---------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.study_material_add_for(
  p_actor_uid text,
  p_subject_id uuid,
  p_kind text,
  p_title text,
  p_source_ref text DEFAULT NULL,
  p_note text DEFAULT NULL,
  p_material_type text DEFAULT 'lecture'
)
RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public
AS $$
DECLARE
  v_limits jsonb;
  v_retention integer;
  v_row public.study_materials%ROWTYPE;
  v_count integer;
BEGIN
  PERFORM public.study_timetable_assert_actor(p_actor_uid);
  PERFORM pg_advisory_xact_lock(hashtext('study:' || p_actor_uid));
  v_limits := public.study_limits(public.membership_rank(p_actor_uid));
  v_retention := (v_limits ->> 'retention_days')::integer;
  PERFORM public.study_assert_subject_writable(
    p_actor_uid, p_subject_id, (v_limits ->> 'subjects_per_month')::integer);
  IF p_kind NOT IN ('file','quiz','note','link')
     OR COALESCE(p_material_type, 'lecture') NOT IN ('lecture','section')
     OR p_title IS NULL OR char_length(trim(p_title)) NOT BETWEEN 1 AND 200
     OR char_length(COALESCE(p_source_ref, '')) > 500
     OR char_length(COALESCE(p_note, '')) > 2000 THEN
    RAISE EXCEPTION 'invalid_material';
  END IF;
  IF p_kind = 'link' AND COALESCE(p_source_ref, '') !~ '^https://' THEN
    RAISE EXCEPTION 'invalid_material';
  END IF;
  IF p_kind = 'quiz' THEN
    IF NOT EXISTS (
      SELECT 1 FROM public.quizzes q
      WHERE q.id = p_source_ref
        AND (q.creator_id = p_actor_uid
             OR COALESCE(q.distribution_routing, 'public') = 'public')
    ) THEN
      RAISE EXCEPTION 'not_found';
    END IF;
  END IF;
  SELECT count(*) INTO v_count FROM public.study_materials
  WHERE subject_id = p_subject_id AND user_id = p_actor_uid
    AND created_at + make_interval(days => v_retention) > now();
  IF v_count >= (v_limits ->> 'materials_per_subject')::integer THEN
    RAISE EXCEPTION 'study_material_limit';
  END IF;
  INSERT INTO public.study_materials (
    user_id, subject_id, kind, material_type, title, source_ref, note)
  VALUES (p_actor_uid, p_subject_id, p_kind,
          COALESCE(p_material_type, 'lecture'), trim(p_title),
          NULLIF(trim(COALESCE(p_source_ref, '')), ''),
          NULLIF(trim(COALESCE(p_note, '')), ''))
  RETURNING * INTO v_row;
  RETURN public.study_material_public_json(v_row, v_retention)
         || jsonb_build_object(
              'explanations', '[]'::jsonb, 'quizzes', '[]'::jsonb);
END;
$$;
REVOKE ALL ON FUNCTION public.study_material_add_for(text, uuid, text, text, text, text, text)
  FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.study_material_add_for(text, uuid, text, text, text, text, text)
  TO service_role;

CREATE OR REPLACE FUNCTION public.study_material_set_completed_for(
  p_actor_uid text, p_material_id uuid, p_completed boolean
)
RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public
AS $$
DECLARE
  v_limits jsonb;
  v_retention integer;
  v_material public.study_materials%ROWTYPE;
  v_row public.study_materials%ROWTYPE;
BEGIN
  PERFORM public.study_timetable_assert_actor(p_actor_uid);
  PERFORM pg_advisory_xact_lock(hashtext('study:' || p_actor_uid));
  v_limits := public.study_limits(public.membership_rank(p_actor_uid));
  v_retention := (v_limits ->> 'retention_days')::integer;
  SELECT * INTO v_material FROM public.study_materials
  WHERE id = p_material_id AND user_id = p_actor_uid;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'not_found';
  END IF;
  PERFORM public.study_assert_subject_writable(
    p_actor_uid, v_material.subject_id,
    (v_limits ->> 'subjects_per_month')::integer);
  UPDATE public.study_materials
  SET completed = COALESCE(p_completed, false),
      completed_at = CASE WHEN COALESCE(p_completed, false) THEN now() ELSE NULL END
  WHERE id = p_material_id AND user_id = p_actor_uid
  RETURNING * INTO v_row;
  RETURN public.study_material_public_json(v_row, v_retention);
END;
$$;
REVOKE ALL ON FUNCTION public.study_material_set_completed_for(text, uuid, boolean)
  FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.study_material_set_completed_for(text, uuid, boolean)
  TO service_role;

CREATE OR REPLACE FUNCTION public.study_material_update_for(
  p_actor_uid text,
  p_material_id uuid,
  p_kind text,
  p_title text,
  p_source_ref text DEFAULT NULL,
  p_note text DEFAULT NULL,
  p_material_type text DEFAULT 'lecture'
)
RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public
AS $$
DECLARE
  v_limits jsonb;
  v_retention integer;
  v_material public.study_materials%ROWTYPE;
  v_row public.study_materials%ROWTYPE;
BEGIN
  PERFORM public.study_timetable_assert_actor(p_actor_uid);
  PERFORM pg_advisory_xact_lock(hashtext('study:' || p_actor_uid));
  v_limits := public.study_limits(public.membership_rank(p_actor_uid));
  v_retention := (v_limits ->> 'retention_days')::integer;
  SELECT * INTO v_material FROM public.study_materials
  WHERE id = p_material_id AND user_id = p_actor_uid;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'not_found';
  END IF;
  PERFORM public.study_assert_subject_writable(
    p_actor_uid, v_material.subject_id,
    (v_limits ->> 'subjects_per_month')::integer);
  IF p_kind NOT IN ('file','quiz','note','link')
     OR COALESCE(p_material_type, 'lecture') NOT IN ('lecture','section')
     OR p_title IS NULL OR char_length(trim(p_title)) NOT BETWEEN 1 AND 200
     OR char_length(COALESCE(p_source_ref, '')) > 500
     OR char_length(COALESCE(p_note, '')) > 2000 THEN
    RAISE EXCEPTION 'invalid_material';
  END IF;
  IF p_kind = 'link' AND COALESCE(p_source_ref, '') !~ '^https://' THEN
    RAISE EXCEPTION 'invalid_material';
  END IF;
  IF p_kind = 'quiz' AND NOT EXISTS (
    SELECT 1 FROM public.quizzes q
    WHERE q.id = p_source_ref
      AND (q.creator_id = p_actor_uid
           OR COALESCE(q.distribution_routing, 'public') = 'public')
  ) THEN
    RAISE EXCEPTION 'not_found';
  END IF;
  UPDATE public.study_materials
  SET kind = p_kind,
      material_type = COALESCE(p_material_type, 'lecture'),
      title = trim(p_title),
      source_ref = NULLIF(trim(COALESCE(p_source_ref, '')), ''),
      note = NULLIF(trim(COALESCE(p_note, '')), '')
  WHERE id = p_material_id AND user_id = p_actor_uid
  RETURNING * INTO v_row;
  RETURN public.study_material_public_json(v_row, v_retention);
END;
$$;
REVOKE ALL ON FUNCTION public.study_material_update_for(text, uuid, text, text, text, text, text)
  FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.study_material_update_for(text, uuid, text, text, text, text, text)
  TO service_role;

NOTIFY pgrst, 'reload schema';
