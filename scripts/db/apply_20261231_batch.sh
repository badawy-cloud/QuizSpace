#!/usr/bin/env bash
# One-off (Youssef authorized 31 Dec 21:51): apply the SQL batch migration via
# Supabase Management API using the repo SUPABASE_ACCESS_TOKEN secret, verify
# live objects before/after. No secret values are ever printed.
set -uo pipefail
ref=eqfrxrsstatryaetgerw
api="https://api.supabase.com/v1/projects/${ref}"
fail=0

sqlq() { # label file-or-query is_file
  local label="$1" src="$2" is_file="${3:-0}" code
  if [ "$is_file" = "1" ]; then
    jq -Rs '{query: .}' < "$src" > /tmp/body.json
  else
    printf '%s' "$src" | jq -Rs '{query: .}' > /tmp/body.json
  fi
  code=$(curl -sS -o /tmp/m.out -w '%{http_code}' -X POST "${api}/database/query" \
    -H "Authorization: Bearer ${SUPABASE_ACCESS_TOKEN}" -H 'Content-Type: application/json' \
    --data @/tmp/body.json)
  echo "HTTP ${code}  ${label}"
  head -c 3000 /tmp/m.out; echo
  case "$code" in 2*) ;; *) fail=1 ;; esac
}

echo "########## 0. pre-check live rows (bot row, caps, price_coins type)"
sqlq "pre-check" "select
 (select count(*) from public.users where uid='00000000-0000-4000-8000-000000000001') as bot_user_rows,
 (select coalesce(bool_or(is_admin), false) from public.users where uid='00000000-0000-4000-8000-000000000001') as bot_is_admin,
 (select count(*) from auth.users where id='00000000-0000-4000-8000-000000000001') as bot_auth_rows,
 (select data_type from information_schema.columns where table_schema='public' and table_name='reward_store_items' and column_name='price_coins') as price_coins_type,
 (select count(*) from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='public' and p.proname in ('award_game_stars','mobile_award_game_stars') and p.prosrc like '%daily\_cap%') as stars_cap_fns_before,
 (select count(*) from public.classroom_students where role='co-moderator') as co_moderators_now,
 (select count(*) from public.users where verification_badge_granted_by_admin) as badge_grants_now;"

echo "########## 1. apply SQL batch"
sqlq "apply 20261231220000" supabase/migrations/20261231220000_sql_batch_stars_coins_coupon_holes.sql 1

echo "########## 2. verify objects"
sqlq "verify" "select
 (select count(*) from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='public' and p.proname in ('award_game_stars','mobile_award_game_stars') and p.prosrc like '%daily\_cap%') as stars_cap_fns_after,
 (select count(*) from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='public' and p.proname='purchase_reward_item' and p.prosrc like '%price_coins%' and p.prosrc like '%Not enough coins%') as purchase_charges_coins,
 (select count(*) from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='public' and p.proname='record_coupon_usage_admin_for') as coupon_for_fn,
 (select count(*) from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='public' and p.proname='approve_premium_request_for' and p.prosrc like '%record_coupon_usage_admin_for%') as approve_uses_for,
 (select count(*) from pg_policy where polrelid='public.classroom_students'::regclass and polcmd='a') as classroom_insert_policies,
 (select count(*) from public.users where is_admin and uid<>'00000000-0000-4000-8000-000000000001') as real_admins,
 (select count(*) from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='public' and p.proname='protect_privileged_user_columns' and p.prosrc like '%verification_badge_granted_by_admin := OLD%') as badge_freeze,
 (select count(*) from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='public' and p.proname in ('admin_actor_is_admin','admin_quiz_actor_is_admin','community_actor_is_admin','community_is_super_admin') and p.prosrc like '%00000000-0000-4000-8000-000000000001%') as bot_bypass_fns_after,
 (select coalesce(bool_or(is_admin), false) from public.users where uid='00000000-0000-4000-8000-000000000001') as bot_is_admin_after;"

echo "########## 3. stars function signatures live"
sqlq "stars sigs" "select p.proname, pg_get_function_identity_arguments(p.oid) as args, (p.prosrc like '%daily\_cap%') as has_cap, length(p.prosrc) as src_len from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='public' and p.proname like '%award%stars%' order by 1,2;"

echo "fail=${fail}"
exit $fail
