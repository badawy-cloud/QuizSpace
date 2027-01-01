#!/usr/bin/env bash
set -uo pipefail
ref=eqfrxrsstatryaetgerw; api="https://api.supabase.com/v1/projects/${ref}"; fail=0
sqlq() { local label="$1" q="$2" code; printf '%s' "$q" | jq -Rs '{query: .}' > /tmp/body.json
 code=$(curl -sS -o /tmp/m.out -w '%{http_code}' -X POST "${api}/database/query" -H "Authorization: Bearer ${SUPABASE_ACCESS_TOKEN}" -H 'Content-Type: application/json' --data @/tmp/body.json)
 echo "CENSUS2 HTTP ${code} ${label}"; cat /tmp/m.out; echo; case "$code" in 2*) ;; *) fail=1 ;; esac; }
sqlq "defs" "select p.proname, pg_get_functiondef(p.oid) as def from pg_proc p join pg_namespace n on n.oid=p.pronamespace
 where n.nspname='public' and p.proname in ('notify_classroom_members','get_unread_notifications_count','save_push_subscription','remove_push_subscription','broadcast_platform_notification','record_push_notification_open','dismiss_own_notification')
 order by 1;"
sqlq "push events cols" "select string_agg(column_name||':'||data_type,', ' order by ordinal_position) as cols from information_schema.columns where table_schema='public' and table_name in ('push_notification_events','community_posts') group by table_name;"
echo "fail=${fail}"; exit $fail
