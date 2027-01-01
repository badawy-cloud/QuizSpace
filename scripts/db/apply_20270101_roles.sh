#!/usr/bin/env bash
# One-off (Youssef authorized 31 Dec half-hour fixes + 22:14 full
# manager/developer): apply roles hardening migration, verify live.
# Behaviour test block is inside the migration (rolled back). No secrets printed.
set -uo pipefail
ref=eqfrxrsstatryaetgerw
api="https://api.supabase.com/v1/projects/${ref}"
fail=0
sqlq() {
  local label="$1" src="$2" is_file="${3:-0}" code
  if [ "$is_file" = "1" ]; then jq -Rs '{query: .}' < "$src" > /tmp/body.json
  else printf '%s' "$src" | jq -Rs '{query: .}' > /tmp/body.json; fi
  code=$(curl -sS -o /tmp/m.out -w '%{http_code}' -X POST "${api}/database/query" \
    -H "Authorization: Bearer ${SUPABASE_ACCESS_TOKEN}" -H 'Content-Type: application/json' \
    --data @/tmp/body.json)
  echo "HTTP ${code}  ${label}"; head -c 4000 /tmp/m.out; echo
  case "$code" in 2*) ;; *) fail=1 ;; esac
}
echo "########## 1. apply 20270101060000"
sqlq "apply" supabase/migrations/20270101060000_roles_hardening.sql 1
echo "########## 2. verify live"
sqlq "verify" "select jsonb_build_object(
 'no_permissive_users_policy', not exists(select 1 from pg_policies where schemaname='public' and tablename='users' and permissive='PERMISSIVE' and cmd in ('SELECT','UPDATE','DELETE','ALL') and (qual='true' or qual is null)),
 'anon_no_users_select', not has_table_privilege('anon','public.users','select'),
 'public_profiles_rpc', has_function_privilege('anon','public.get_public_profiles_by_ids(text[])','execute'),
 'admin_check_not_suspended', exists(select 1 from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='public' and p.proname='current_user_is_admin' and p.prosrc like '%is_suspended%'),
 'audit_table_locked', not has_table_privilege('authenticated','public.admin_user_change_audit','select'),
 'subscription_rpc_refuses_admin', exists(select 1 from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='public' and p.proname='admin_update_user_subscription' and p.prosrc like '%another admin%'),
 'classroom_sender_derived', exists(select 1 from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='public' and p.proname='notify_classroom_members' and p.prosrc like '%ignored%'),
 'community_twin_service_role', has_function_privilege('service_role','public.update_community_post_for(text,text,text)','execute'),
 'users_read_policy', exists(select 1 from pg_policies where schemaname='public' and tablename='users' and policyname='users_read_self_or_admin')
) as result;"
if ! jq -e '.[0].result | to_entries | all(.value == true)' /tmp/m.out > /dev/null; then
  echo "VERIFY FAILED"; fail=1
fi
echo "fail=${fail}"; exit $fail
