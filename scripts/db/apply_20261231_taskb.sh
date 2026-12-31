#!/usr/bin/env bash
# One-off (Youssef full authority 31 Dec 22:14): apply the handle-format +
# quiz-frame-guard migration via Supabase Management API using the repo
# SUPABASE_ACCESS_TOKEN secret, then verify live objects and behaviour.
# Behaviour checks run inside one transaction that always rolls back
# (final RAISE), on real rows picked internally; no uid/handle is printed.
set -uo pipefail
ref=eqfrxrsstatryaetgerw
api="https://api.supabase.com/v1/projects/${ref}"
fail=0
sqlq() { # label src is_file expect_fail
  local label="$1" src="$2" is_file="${3:-0}" expect_fail="${4:-0}" code
  if [ "$is_file" = "1" ]; then
    jq -Rs '{query: .}' < "$src" > /tmp/body.json
  else
    printf '%s' "$src" | jq -Rs '{query: .}' > /tmp/body.json
  fi
  code=$(curl -sS -o /tmp/m.out -w '%{http_code}' -X POST "${api}/database/query" \
    -H "Authorization: Bearer ${SUPABASE_ACCESS_TOKEN}" -H 'Content-Type: application/json' \
    --data @/tmp/body.json)
  echo "TASKB HTTP ${code} ${label}"
  head -c 4000 /tmp/m.out; echo
  if [ "$expect_fail" = "1" ]; then
    grep -q 'TASKB_BEHAVIOUR' /tmp/m.out || fail=1
  else
    case "$code" in 2*) ;; *) fail=1 ;; esac
  fi
}

echo "########## 1. apply migration"
sqlq "apply 20261231230000" supabase/migrations/20261231230000_handle_format_and_quiz_frame_guard.sql 1

echo "########## 2. verify objects"
sqlq "verify" "select
 (select count(*) from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='public' and p.proname in ('activate_reward_quiz_frame','deactivate_reward_quiz_frame','activate_reward_quiz_frame_for','deactivate_reward_quiz_frame_for','prevent_unverified_active_quiz_frame_update','validate_custom_id_format')) as taskb_fns,
 (select count(*) from pg_trigger where tgrelid='public.users'::regclass and tgname in ('users_verify_active_quiz_frame','users_validate_custom_id') and not tgisinternal) as taskb_triggers,
 (select count(*) from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='public' and p.proname='activate_reward_quiz_frame' and p.prosrc like '%expires_at IS NULL OR expires_at > now()%') as quiz_frame_expiry_checked,
 (select count(*) from public.users where custom_id is not null and custom_id <> '') as handles_still_set,
 (select count(*) from public.users where active_quiz_frame_id is not null and active_quiz_frame_id <> '') as quiz_frames_still_set;"

echo "########## 3. behaviour (rolled back)"
sqlq "behaviour" "DO \$\$
DECLARE
  v_free TEXT; v_premium TEXT; v_legacy TEXT; v_msg TEXT := '';
BEGIN
  SELECT uid INTO v_free FROM public.users
   WHERE NOT public.effective_membership_active(is_premium,is_lifetime,is_founder,renewal_date)
     AND NOT coalesce(is_admin,false) LIMIT 1;
  SELECT uid INTO v_premium FROM public.users
   WHERE public.effective_membership_active(is_premium,is_lifetime,is_founder,renewal_date)
     AND NOT coalesce(is_admin,false) LIMIT 1;
  SELECT uid INTO v_legacy FROM public.users
   WHERE custom_id IS NOT NULL AND custom_id <> '' AND custom_id !~ '^[a-z0-9_]{3,24}\$' LIMIT 1;

  -- member direct update of quiz frame: refused
  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_free, 'role', 'authenticated')::text, true);
  BEGIN
    UPDATE public.users SET active_quiz_frame_id = 'quiz_frame_aurora' WHERE uid = v_free;
    v_msg := v_msg || ' direct_quiz_frame=ALLOWED(BAD)';
  EXCEPTION WHEN OTHERS THEN v_msg := v_msg || ' direct_quiz_frame=refused';
  END;

  -- free member RPC equip premium frame: refused
  BEGIN
    PERFORM public.activate_reward_quiz_frame('quiz_frame_aurora');
    v_msg := v_msg || ' free_rpc_premium=ALLOWED(BAD)';
  EXCEPTION WHEN OTHERS THEN v_msg := v_msg || ' free_rpc_premium=refused';
  END;

  -- member bad handle change: refused; reserved: refused; valid: ok
  BEGIN
    UPDATE public.users SET custom_id = 'Bad Handle!' WHERE uid = v_free;
    v_msg := v_msg || ' bad_handle=ALLOWED(BAD)';
  EXCEPTION WHEN OTHERS THEN v_msg := v_msg || ' bad_handle=refused';
  END;
  BEGIN
    UPDATE public.users SET custom_id = 'admin' WHERE uid = v_free;
    v_msg := v_msg || ' reserved_handle=ALLOWED(BAD)';
  EXCEPTION WHEN OTHERS THEN v_msg := v_msg || ' reserved_handle=refused';
  END;
  BEGIN
    UPDATE public.users SET custom_id = 'zz_taskb_check_31' WHERE uid = v_free;
    v_msg := v_msg || ' valid_handle=ok';
  EXCEPTION WHEN OTHERS THEN v_msg := v_msg || ' valid_handle=REFUSED(BAD)';
  END;

  -- legacy handle owner resends same handle + other field: ok
  IF v_legacy IS NOT NULL THEN
    PERFORM set_config('request.jwt.claims', json_build_object('sub', v_legacy, 'role', 'authenticated')::text, true);
    BEGIN
      UPDATE public.users SET custom_id = custom_id, bio = bio WHERE uid = v_legacy;
      v_msg := v_msg || ' legacy_resend=ok';
    EXCEPTION WHEN OTHERS THEN v_msg := v_msg || ' legacy_resend=REFUSED(BAD)';
    END;
  ELSE
    v_msg := v_msg || ' legacy_resend=none';
  END IF;

  -- premium member RPC equip + deactivate: ok
  IF v_premium IS NOT NULL THEN
    PERFORM set_config('request.jwt.claims', json_build_object('sub', v_premium, 'role', 'authenticated')::text, true);
    BEGIN
      PERFORM public.activate_reward_quiz_frame('quiz_frame_cyber');
      PERFORM public.deactivate_reward_quiz_frame();
      v_msg := v_msg || ' premium_rpc_equip=ok';
    EXCEPTION WHEN OTHERS THEN v_msg := v_msg || ' premium_rpc_equip=REFUSED(BAD):' || SQLERRM;
    END;
  ELSE
    v_msg := v_msg || ' premium_rpc_equip=none';
  END IF;

  RAISE EXCEPTION 'TASKB_BEHAVIOUR%', v_msg;
END
\$\$;" 0 1

echo "TASKB fail=${fail}"
exit $fail
