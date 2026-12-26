-- ACTIVATING AN INSTITUTION EXTENDS THE OWNER'S PAID TIME INSTEAD OF RESETTING IT.
--
-- activate_diamond_institution wrote renewal_date = now() + INTERVAL '30 days' for the owner. An
-- owner who already had days left - paid for, already on the clock - lost every one of them the
-- moment an admin activated or re-activated the institution, and the admin had no reason to suspect
-- it: the action is about the institution, not about the member's billing. It is the same defect
-- 20261226120500 fixed on the two paid approval paths, on a path where the person losing days may
-- never see it happen.
--
-- The only change is the date expression: greatest(coalesce(renewal_date, now()), now()) +
-- INTERVAL '30 days'. Time left is kept and 30 days are added to it; an owner with no date, or with
-- a lapsed one, still gets a full 30 days from now, because greatest() returns now() in both cases.
-- The rest of the body is verbatim from the live definition (pg_get_functiondef) at the time of the
-- change: the admin check, the institution lookup and creation, the membership and audit rows, the
-- premium/diamond/enterprise fields. Nothing else was touched, and the signature is unchanged.
--
-- Applied to production by hand at 18:49 Cairo on 26 Dec 2026, after three rolled-back proofs run
-- through the function itself with an admin session: an owner with 10 days left ended at 40 days
-- from now, an owner with no date at 30, an owner expired 5 days ago at 30.
--
-- Rollback: re-create the function with renewal_date = now() + INTERVAL '30 days' in place of the
-- greatest(...) expression; every other line is identical, so the previous body can be recovered by
-- reversing that one line.
--
-- One statement, atomic on its own - there is no transaction block to leave half-applied.
-- Idempotent: CREATE OR REPLACE, so re-running recreates the same function.

CREATE OR REPLACE FUNCTION public.activate_diamond_institution(p_owner_user_id text, p_institution_name text, p_seat_limit integer DEFAULT 15)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $$
DECLARE
    v_institution_id UUID;
    v_actor_id TEXT := auth.uid()::text;
BEGIN
    IF NOT EXISTS (SELECT 1 FROM users WHERE uid = v_actor_id AND is_admin = true) THEN
        RAISE EXCEPTION 'غير مصرح بتفعيل باقة المؤسسات';
    END IF;

    IF p_owner_user_id IS NULL OR NOT EXISTS (SELECT 1 FROM users WHERE uid = p_owner_user_id) THEN
        RAISE EXCEPTION 'حساب مالك المؤسسة غير موجود';
    END IF;

    IF char_length(trim(COALESCE(p_institution_name, ''))) NOT BETWEEN 2 AND 120 THEN
        RAISE EXCEPTION 'اسم المؤسسة يجب أن يكون بين حرفين و120 حرفاً';
    END IF;

    IF p_seat_limit NOT BETWEEN 1 AND 100 THEN
        RAISE EXCEPTION 'عدد المقاعد يجب أن يكون بين 1 و100';
    END IF;

    SELECT id INTO v_institution_id
    FROM institutions
    WHERE owner_id = p_owner_user_id AND status = 'active'
    ORDER BY created_at ASC
    LIMIT 1;

    IF v_institution_id IS NULL THEN
        INSERT INTO institutions (name, owner_id, seat_limit, status)
        VALUES (trim(p_institution_name), p_owner_user_id, p_seat_limit, 'active')
        RETURNING id INTO v_institution_id;

        INSERT INTO institution_members (institution_id, user_id, role, status, added_by)
        VALUES (v_institution_id, p_owner_user_id, 'owner', 'active', v_actor_id);

        INSERT INTO institution_audit_log (institution_id, actor_id, action, target_user_id, metadata)
        VALUES (v_institution_id, v_actor_id, 'institution_created', p_owner_user_id, jsonb_build_object('seat_limit', p_seat_limit));
    ELSE
        UPDATE institutions
        SET name = trim(p_institution_name), seat_limit = p_seat_limit, status = 'active'
        WHERE id = v_institution_id;
    END IF;

    UPDATE users
    SET is_premium = true,
        plan_id = 'diamond',
        plan_name = 'الباقة الماسية للمؤسسات (Diamond)',
        badge_tier = 'enterprise',
        renewal_date = greatest(coalesce(renewal_date, now()), now()) + INTERVAL '30 days'
    WHERE uid = p_owner_user_id;

    RETURN v_institution_id;
END;
$$;
