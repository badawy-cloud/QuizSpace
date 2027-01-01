#!/usr/bin/env bash
# One-off read-only census (Youssef authorized 31 Dec half-hour fixes +
# 22:14 full manager/developer; 1 Jan 02:24 continue on repo): account /
# security / sessions / notifications server surface. No writes.
set -uo pipefail
ref=eqfrxrsstatryaetgerw
api="https://api.supabase.com/v1/projects/${ref}"
fail=0
sqlq() {
  local label="$1" q="$2" code
  printf '%s' "$q" | jq -Rs '{query: .}' > /tmp/body.json
  code=$(curl -sS -o /tmp/m.out -w '%{http_code}' -X POST "${api}/database/query" \
    -H "Authorization: Bearer ${SUPABASE_ACCESS_TOKEN}" -H 'Content-Type: application/json' \
    --data @/tmp/body.json)
  echo "CENSUS HTTP ${code} ${label}"
  cat /tmp/m.out; echo
  case "$code" in 2*) ;; *) fail=1 ;; esac
}

sqlq "send_app_notification def" "select pg_get_functiondef(p.oid) as def,
 has_function_privilege('anon',p.oid,'execute') as anon_exec,
 has_function_privilege('authenticated',p.oid,'execute') as auth_exec,
 has_function_privilege('service_role',p.oid,'execute') as svc_exec
 from pg_proc p join pg_namespace n on n.oid=p.pronamespace
 where n.nspname='public' and p.proname='send_app_notification';"

sqlq "notif-related functions" "select p.proname, pg_get_function_identity_arguments(p.oid) as args,
 has_function_privilege('anon',p.oid,'execute') as anon_exec,
 has_function_privilege('authenticated',p.oid,'execute') as auth_exec, p.prosecdef as secdef
 from pg_proc p join pg_namespace n on n.oid=p.pronamespace
 where n.nspname='public' and (p.proname like '%notif%' or p.proname like '%session%' or p.proname like '%security%' or p.proname like '%push%' or p.proname like '%deletion%' or p.proname like '%device%')
 order by 1,2;"

sqlq "policies account tables" "select tablename, policyname, cmd, roles::text as roles,
 coalesce(qual,'') as qual, coalesce(with_check,'') as with_check
 from pg_policies where schemaname='public' and tablename in
 ('notifications','qs_account_security','qs_device_sessions','qs_login_challenges','qs_account_deletion_requests','device_tokens','push_subscriptions','user_notification_preferences','user_sessions','ai_performance_logs','admin_alerts','users')
 order by 1,3,2;"

sqlq "table grants account" "select table_name, grantee, string_agg(privilege_type,',' order by privilege_type) as privs
 from information_schema.role_table_grants
 where table_schema='public' and table_name in
 ('notifications','qs_account_security','qs_device_sessions','qs_login_challenges','qs_account_deletion_requests','device_tokens','push_subscriptions','user_notification_preferences','user_sessions','ai_performance_logs','admin_alerts')
 and grantee in ('anon','authenticated','service_role') group by 1,2 order by 1,2;"

sqlq "rls enabled" "select c.relname, c.relrowsecurity, c.relforcerowsecurity
 from pg_class c join pg_namespace n on n.oid=c.relnamespace
 where n.nspname='public' and c.relname in
 ('notifications','qs_account_security','qs_device_sessions','qs_login_challenges','qs_account_deletion_requests','device_tokens','push_subscriptions','user_notification_preferences','user_sessions','ai_performance_logs','admin_alerts','users');"

sqlq "notifications columns+types volume" "select
 (select string_agg(column_name||':'||data_type,', ' order by ordinal_position) from information_schema.columns where table_schema='public' and table_name='notifications') as cols,
 (select string_agg(distinct coalesce(type,'null'),',') from public.notifications) as types,
 (select count(*) from public.notifications) as total,
 (select count(*) from public.notifications where user_id is null) as broadcasts,
 (select coalesce(max(n),0) from (select count(*) n from public.notifications where created_at>now()-interval '1 hour' group by user_id) s) as max_per_user_hour;"

sqlq "current_user_is_admin def" "select pg_get_functiondef(p.oid) as def from pg_proc p
 join pg_namespace n on n.oid=p.pronamespace
 where n.nspname='public' and p.proname in ('current_user_is_admin','qs_revoke_auth_session','resolve_mobile_firebase_identity');"

sqlq "triggers notifications" "select t.tgname, p.proname from pg_trigger t
 join pg_class c on c.oid=t.tgrelid join pg_namespace n on n.oid=c.relnamespace
 join pg_proc p on p.oid=t.tgfoid
 where n.nspname='public' and c.relname='notifications' and not t.tgisinternal;"

echo "fail=${fail}"; exit $fail
