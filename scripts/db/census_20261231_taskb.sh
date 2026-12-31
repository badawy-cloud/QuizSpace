#!/usr/bin/env bash
# One-off read-only census (Youssef full authority 31 Dec 22:14): custom_id
# formats + active_quiz_frame_id state before enforcing either server-side.
# No writes. No secret values printed.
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

sqlq "custom_id census" "select
 (select count(*) from public.users) as users_total,
 (select count(*) from public.users where custom_id is null) as cid_null,
 (select count(*) from public.users where custom_id = '') as cid_empty,
 (select count(*) from public.users where custom_id ~ '^[a-z0-9_]{3,20}$') as cid_web_3_20,
 (select count(*) from public.users where custom_id ~ '^[a-z0-9_]{3,24}$') as cid_app_3_24,
 (select count(*) from public.users where custom_id is not null and custom_id <> '' and custom_id !~ '^[a-z0-9_]{3,24}$') as cid_outside_3_24,
 (select count(*) from public.users where custom_id ~ '[A-Z]') as cid_has_upper,
 (select count(*) from public.users where custom_id ~ '[^a-zA-Z0-9_]') as cid_has_symbol,
 (select count(*) from public.users where custom_id ~ '^[0-9]+$') as cid_all_digits,
 (select count(*) from public.users where lower(custom_id) in ('admin','administrator','support','quizspace','quiz_space','cosmo','system','root','null','undefined','profile','explore','settings','login','register','official','moderator','staff','help')) as cid_reserved_in_use,
 (select coalesce(max(length(custom_id)),0) from public.users) as cid_max_len,
 (select coalesce(min(length(custom_id)),0) from public.users where custom_id is not null and custom_id <> '') as cid_min_len;"

sqlq "custom_id outside-format shapes (no values)" "select length(custom_id) as len,
  (custom_id ~ '[A-Z]') as upper, (custom_id ~ '[^a-zA-Z0-9_]') as symbol,
  (custom_id ~ '^[0-9]+$') as digits, count(*) as n
 from public.users
 where custom_id is not null and custom_id <> '' and custom_id !~ '^[a-z0-9_]{3,24}$'
 group by 1,2,3,4 order by n desc limit 20;"

sqlq "quiz frame census" "select
 (select count(*) from public.users where active_quiz_frame_id is not null and active_quiz_frame_id <> '') as quiz_frame_set,
 (select count(*) from public.users where active_quiz_frame_id in ('quiz_frame_electric','quiz_frame_aurora','quiz_frame_cyber','quiz_frame_crystal','quiz_frame_solar')) as quiz_frame_known5,
 (select count(*) from public.users where active_quiz_frame_id is not null and active_quiz_frame_id <> '' and active_quiz_frame_id not in ('quiz_frame_electric','quiz_frame_aurora','quiz_frame_cyber','quiz_frame_crystal','quiz_frame_solar')) as quiz_frame_other,
 (select count(*) from public.users where active_quiz_frame_id in ('quiz_frame_electric','quiz_frame_aurora','quiz_frame_cyber','quiz_frame_crystal','quiz_frame_solar') and public.effective_membership_active(is_premium,is_lifetime,is_founder,renewal_date)) as quiz_frame_known5_premium_now,
 (select count(*) from public.users where active_quiz_frame_id in ('quiz_frame_electric','quiz_frame_aurora','quiz_frame_cyber','quiz_frame_crystal','quiz_frame_solar') and not public.effective_membership_active(is_premium,is_lifetime,is_founder,renewal_date)) as quiz_frame_known5_free_now,
 (select count(*) from public.reward_store_items where id like 'quiz_frame%') as store_quiz_frame_items,
 (select count(*) from public.reward_inventory where item_id like 'quiz_frame%') as inventory_quiz_frame_rows;"

sqlq "quiz frame distinct values" "select active_quiz_frame_id, count(*) as n from public.users
 where active_quiz_frame_id is not null and active_quiz_frame_id <> ''
 group by 1 order by n desc limit 20;"

sqlq "rpc existence" "select p.proname, pg_get_function_identity_arguments(p.oid) as args,
  p.prosecdef as definer, length(p.prosrc) as src_len,
  (p.prosrc like '%allow_quiz_frame%') as mentions_guard,
  (p.prosrc like '%effective_membership_active%' or p.prosrc like '%membership_entitlements%' or p.prosrc like '%is_premium%') as mentions_premium,
  (p.prosrc like '%reward_inventory%') as mentions_inventory
 from pg_proc p join pg_namespace n on n.oid=p.pronamespace
 where n.nspname='public' and p.proname in
  ('activate_reward_quiz_frame','deactivate_reward_quiz_frame','activate_reward_quiz_frame_for','deactivate_reward_quiz_frame_for','activate_reward_frame','protect_privileged_user_columns','prevent_unverified_active_frame_update')
 order by 1,2;"

sqlq "users triggers" "select tgname, pg_get_triggerdef(oid) as def from pg_trigger
 where tgrelid='public.users'::regclass and not tgisinternal order by tgname;"

sqlq "users check constraints" "select conname, pg_get_constraintdef(oid) as def from pg_constraint
 where conrelid='public.users'::regclass and contype in ('c','u') order by conname;"

echo "CENSUS fail=${fail}"
exit $fail
