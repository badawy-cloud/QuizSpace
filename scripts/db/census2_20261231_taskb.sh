#!/usr/bin/env bash
# One-off read-only census 2: live definitions of the quiz-frame guard that
# exists only in the live DB, plus store rows for quiz frames.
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
  echo "CENSUS2 HTTP ${code} ${label}"
  jq -r '.[]? | .def // .' /tmp/m.out 2>/dev/null || cat /tmp/m.out
  echo
  case "$code" in 2*) ;; *) fail=1 ;; esac
}

for fn in activate_reward_quiz_frame deactivate_reward_quiz_frame prevent_unverified_active_quiz_frame_update; do
  sqlq "def $fn" "select pg_get_functiondef(p.oid) as def from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='public' and p.proname='$fn';"
done

sqlq "grants quiz frame fns" "select p.proname, coalesce(array_agg(distinct acl.grantee::regrole::text), '{}') as grantees
 from pg_proc p join pg_namespace n on n.oid=p.pronamespace
 left join lateral aclexplode(p.proacl) acl on true
 where n.nspname='public' and p.proname like '%quiz_frame%'
 group by p.proname order by 1;"

sqlq "store quiz frame items" "select id, item_type, is_active, min_plan, price_coins from public.reward_store_items where id like 'quiz_frame%' order by id;"
sqlq "inventory quiz frame rows" "select item_id, is_active, (expires_at is not null and expires_at <= now()) as expired, count(*) as n from public.reward_inventory where item_id like 'quiz_frame%' group by 1,2,3;"
sqlq "reserved handle in use (public handle)" "select custom_id from public.users where lower(custom_id) in ('admin','administrator','support','quizspace','quiz_space','cosmo','system','root','null','undefined','profile','explore','settings','login','register','official','moderator','staff','help');"
sqlq "wearers entitlement detail" "select active_quiz_frame_id,
  public.effective_membership_active(is_premium,is_lifetime,is_founder,renewal_date) as premium_now,
  exists(select 1 from public.reward_inventory i where i.user_id=users.uid and i.item_id=users.active_quiz_frame_id and i.is_active and (i.expires_at is null or i.expires_at>now())) as owns_active_inventory,
  count(*) as n
 from public.users where active_quiz_frame_id is not null and active_quiz_frame_id<>''
 group by 1,2,3;"
echo "CENSUS2 fail=${fail}"
exit $fail
