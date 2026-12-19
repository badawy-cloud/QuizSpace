-- Fix: "column reference \"user_id\" is ambiguous" when adding a teacher to an institution.
-- RETURNS TABLE(user_id ...) creates a PL/pgSQL variable named user_id that clashed with the
-- institution_members.user_id column. use_column resolves such names to the table column.
-- Signature unchanged, grants are kept.

CREATE OR REPLACE FUNCTION assign_institution_member(
    p_institution_id UUID,
    p_member_email TEXT,
    p_role TEXT DEFAULT 'teacher'
)
RETURNS TABLE(user_id TEXT, member_role TEXT, seat_limit INTEGER, active_seats INTEGER)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
#variable_conflict use_column
DECLARE
    v_target_user_id TEXT;
    v_seat_limit INTEGER;
    v_active_seats INTEGER;
    v_existing_role TEXT;
BEGIN
    IF NOT is_institution_manager(p_institution_id) THEN
        RAISE EXCEPTION 'غير مصرح بإدارة مقاعد المؤسسة';
    END IF;

    IF p_role NOT IN ('manager', 'teacher') THEN
        RAISE EXCEPTION 'الدور المطلوب غير صالح';
    END IF;

    SELECT u.uid INTO v_target_user_id
    FROM users u
    WHERE lower(u.email) = lower(trim(COALESCE(p_member_email, '')))
    LIMIT 1;

    IF v_target_user_id IS NULL THEN
        RAISE EXCEPTION 'هذا البريد غير مسجل في QuizSpace بعد';
    END IF;

    SELECT i.seat_limit INTO v_seat_limit
    FROM institutions i
    WHERE i.id = p_institution_id AND i.status = 'active';

    IF v_seat_limit IS NULL THEN
        RAISE EXCEPTION 'المؤسسة غير نشطة';
    END IF;

    SELECT role INTO v_existing_role
    FROM institution_members
    WHERE institution_id = p_institution_id
      AND user_id = v_target_user_id
      AND status = 'active';

    SELECT count(*)::INTEGER INTO v_active_seats
    FROM institution_members m
    WHERE m.institution_id = p_institution_id AND m.status = 'active';

    IF v_existing_role IS NOT NULL THEN
        IF v_existing_role = 'owner' THEN
            RETURN QUERY SELECT v_target_user_id, v_existing_role, v_seat_limit, v_active_seats;
            RETURN;
        END IF;

        UPDATE institution_members
        SET role = p_role, added_by = auth.uid()::text
        WHERE institution_id = p_institution_id AND user_id = v_target_user_id;

        INSERT INTO institution_audit_log (institution_id, actor_id, action, target_user_id, metadata)
        VALUES (p_institution_id, auth.uid()::text, 'member_role_changed', v_target_user_id, jsonb_build_object('role', p_role));

        RETURN QUERY SELECT v_target_user_id, p_role, v_seat_limit, v_active_seats;
        RETURN;
    END IF;

    IF v_active_seats >= v_seat_limit THEN
        RAISE EXCEPTION 'اكتمل عدد المقاعد المتاحة في المؤسسة';
    END IF;

    INSERT INTO institution_members (institution_id, user_id, role, status, added_by)
    VALUES (p_institution_id, v_target_user_id, p_role, 'active', auth.uid()::text)
    ON CONFLICT (institution_id, user_id)
    DO UPDATE SET role = EXCLUDED.role, status = 'active', added_by = EXCLUDED.added_by;

    INSERT INTO institution_audit_log (institution_id, actor_id, action, target_user_id, metadata)
    VALUES (p_institution_id, auth.uid()::text, 'seat_assigned', v_target_user_id, jsonb_build_object('role', p_role));

    RETURN QUERY SELECT v_target_user_id, p_role, v_seat_limit, v_active_seats + 1;
END;
$$;
