-- AN ADMIN GRANTING TIME WITHOUT A DATE EXTENDS THE MEMBER'S TIME INSTEAD OF RESETTING IT.
--
-- admin_update_user_subscription computed v_renewal := CASE ... ELSE now()+interval '30 days' END. When
-- an admin switched someone to premium and left the date empty, the member's remaining paid days were
-- thrown away and replaced with 30 from the moment of the click - the same defect 20261226120500 fixed
-- on the paid approval paths, reached through the admin screen.
--
-- Only the ELSE branch changes. The three branches above it are untouched:
--   * premium off, lifetime or founder -> NULL, as before (proof 4: the date clears);
--   * an explicit p_renewal_date wins exactly as it did, including when it moves the date backwards,
--     because an admin correcting a mistake must still be able to shorten a period (proof 3).
-- The new ELSE is greatest(coalesce(<the member's current renewal_date>, now()), now()) + interval
-- '30 days': time left is kept and thirty days are added, and an empty or lapsed date still starts a
-- full thirty because greatest() returns now() in both cases. The current date is read with a
-- subquery on public.users because a bare column reference is not available in that assignment.
-- Everything else in the body is verbatim from the live definition (pg_get_functiondef) at the time of
-- the change, including premium_until = v_renewal, which follows the same value.
--
-- Applied to production by hand at 18:50 Cairo on 26 Dec 2026, after four rolled-back proofs run
-- through the function with an admin session: no date with 10 days left ended at 40 days from now, no
-- date with an expired date ended at 30, an explicit date of now()+3d moved a 10-day member back to 3,
-- and turning premium off cleared the date.
--
-- Rollback: re-create the function with ELSE now()+interval '30 days' END in place of the greatest(...)
-- expression; every other character is identical, so the previous body is recovered by reversing that
-- one branch.
--
-- One statement, atomic on its own. Idempotent: CREATE OR REPLACE, so re-running recreates the same
-- function.

CREATE OR REPLACE FUNCTION public.admin_update_user_subscription(p_user_id text, p_is_premium boolean, p_plan_name text, p_plan_id text DEFAULT NULL::text, p_is_lifetime boolean DEFAULT false, p_is_founder boolean DEFAULT false, p_renewal_date timestamp with time zone DEFAULT NULL::timestamp with time zone)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$ DECLARE v_renewal TIMESTAMPTZ; BEGIN IF NOT public.current_user_is_admin() THEN RAISE EXCEPTION 'Admin access required'; END IF; IF p_user_id IS NULL OR length(trim(p_user_id))=0 THEN RAISE EXCEPTION 'Invalid user id'; END IF; v_renewal:=CASE WHEN NOT COALESCE(p_is_premium,false) OR COALESCE(p_is_lifetime,false) OR COALESCE(p_is_founder,false) THEN NULL WHEN p_renewal_date IS NOT NULL THEN p_renewal_date ELSE greatest(coalesce((SELECT u.renewal_date FROM public.users u WHERE u.uid = p_user_id), now()), now()) + interval '30 days' END; UPDATE public.users SET is_premium=COALESCE(p_is_premium,false),plan_name=CASE WHEN COALESCE(p_is_premium,false) THEN COALESCE(NULLIF(trim(p_plan_name),''),'Premium') ELSE 'Free' END,plan_id=CASE WHEN COALESCE(p_is_premium,false) THEN NULLIF(trim(p_plan_id),'') ELSE NULL END,is_lifetime=COALESCE(p_is_lifetime,false) AND COALESCE(p_is_premium,false),is_founder=COALESCE(p_is_founder,false) AND COALESCE(p_is_premium,false),renewal_date=v_renewal,premium_until=v_renewal,updated_at=now() WHERE uid=p_user_id; IF NOT FOUND THEN RAISE EXCEPTION 'User not found'; END IF; RETURN jsonb_build_object('user_id',p_user_id,'is_premium',COALESCE(p_is_premium,false),'renewal_date',v_renewal,'is_lifetime',COALESCE(p_is_lifetime,false),'is_founder',COALESCE(p_is_founder,false)); END; $function$
;
