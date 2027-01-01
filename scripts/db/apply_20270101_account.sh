#!/usr/bin/env bash
# One-off (Youssef authorized 31 Dec half-hour fixes + 22:14 full
# manager/developer): apply account/notifications holes migration, verify
# live, prove behaviour in a rolled-back transaction. No secrets printed.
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
  echo "HTTP ${code}  ${label}"; head -c 3000 /tmp/m.out; echo
  case "$code" in 2*) ;; *) fail=1 ;; esac
}
echo "########## 1. apply 20270101050000"
sqlq "apply" supabase/migrations/20270101050000_account_notifications_holes.sql 1
echo "########## 2. verify live"
sqlq "verify" "select jsonb_build_object(
 'send_actor_checked', exists(select 1 from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='public' and p.proname='send_app_notification' and p.prosrc like '%notification_rate_limited%' and p.prosrc like '%service_role%'),
 'send_no_anon', not has_function_privilege('anon','public.send_app_notification(text,text,text,text,text)','execute'),
 'classroom_pinned', exists(select 1 from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='public' and p.proname='notify_classroom_members' and p.prosrc like '%internal_notification%'),
 'push_sub_bounded', exists(select 1 from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='public' and p.proname='save_push_subscription' and p.prosrc like '%2048%'),
 'attempts_locked', not has_table_privilege('authenticated','public.notification_send_attempts','select'),
 'anon_notif_revoked', not has_table_privilege('anon','public.notifications','select'),
 'anon_push_revoked', not has_table_privilege('anon','public.push_subscriptions','select'),
 'security_type_allowed', exists(select 1 from pg_constraint where conname='notifications_type_check' and pg_get_constraintdef(oid) like '%security%')
) as result;"
if ! jq -e '.[0].result | to_entries | all(.value == true)' /tmp/m.out > /dev/null; then
  echo "VERIFY FAILED"; fail=1
fi
echo "########## 3. behaviour (rolled back)"
sqlq "functional" "do \$\$
declare
  u text; v text; r jsonb;
begin
  begin
    select uid into u from public.users where coalesce(is_admin,false)=false order by created_at limit 1;
    select uid into v from public.users where coalesce(is_admin,false)=false and uid<>u order by created_at limit 1;
    if u is null or v is null then raise exception 'no fixtures'; end if;
    perform set_config('request.jwt.claim.sub', u, true);
    perform set_config('request.jwt.claims', json_build_object('sub',u,'role','authenticated')::text, true);
    -- Member cannot send security/promotion/system to another member.
    r := public.send_app_notification(v,'security','t','b','Quiz Space');
    if (r->>'success')::boolean then raise exception 'security spoof allowed %', r; end if;
    r := public.send_app_notification(v,'promotion','t','b','Quiz Space');
    if (r->>'success')::boolean then raise exception 'promotion spoof allowed %', r; end if;
    -- Quiz notice without a fresh completion is refused.
    delete from public.completions where taker_id=u;
    r := public.send_app_notification(v,'quiz','t','b','x');
    if (r->>'success')::boolean then raise exception 'quiz notice without completion %', r; end if;
    -- Service role (account-security Edge) can send the security notice.
    perform set_config('request.jwt.claims', json_build_object('role','service_role')::text, true);
    perform set_config('request.jwt.claim.sub', '', true);
    r := public.send_app_notification(v,'security','t','b','Quiz Space');
    if not (r->>'success')::boolean then raise exception 'service security refused %', r; end if;
    raise exception 'account_test_rollback';
  exception when others then
    if sqlerrm <> 'account_test_rollback' then raise; end if;
  end;
end
\$\$;"
echo "fail=${fail}"; exit $fail
