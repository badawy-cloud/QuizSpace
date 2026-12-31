#!/usr/bin/env bash
# One-off (Youssef authorized 31 Dec): apply the two 20261231 migrations via
# Supabase Management API using the repo SUPABASE_ACCESS_TOKEN secret, verify
# objects, list Edge Function secret NAMES only, list functions. No secret
# values are ever printed.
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
  head -c 2000 /tmp/m.out; echo
  case "$code" in 2*) ;; *) fail=1 ;; esac
}

echo "########## 1. apply background sync idempotency"
sqlq "apply 20261231150000" supabase/migrations/20261231150000_background_sync_idempotency.sql 1

echo "########## 2. apply trusted device approval push"
sqlq "apply 20261231153000" supabase/migrations/20261231153000_trusted_device_approval_push.sql 1

echo "########## 3. verify objects"
sqlq "verify" "select
 (select count(*) from information_schema.columns where table_schema='public' and table_name='mini_game_plays' and column_name='client_event_key') as client_event_key_col,
 (select count(*) from pg_indexes where schemaname='public' and indexname='mini_game_plays_user_client_event_key_idx') as idempotency_idx,
 (select count(*) from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='public' and p.proname='claim_mini_game_play' and pg_get_function_identity_arguments(p.oid) like '%p_client_event_key%') as claim_fn_key_arg,
 (select count(*) from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='public' and p.proname='mobile_claim_mini_game_play' and pg_get_function_identity_arguments(p.oid) like '%p_client_event_key%') as mobile_claim_fn_key_arg,
 (select count(*) from information_schema.columns where table_schema='public' and table_name='device_tokens' and column_name='security_device_id') as security_device_id_col,
 (select count(*) from pg_indexes where schemaname='public' and indexname='idx_device_tokens_user_security_device') as device_tokens_idx,
 (select relrowsecurity from pg_class where oid='public.device_tokens'::regclass) as device_tokens_rls,
 (select count(*) from public.device_tokens) as device_tokens_rows,
 (select count(*) from public.device_tokens where security_device_id is not null) as bound_tokens;"

echo "########## 4. edge function secret names (names only)"
code=$(curl -sS -o /tmp/s.out -w '%{http_code}' "${api}/secrets" -H "Authorization: Bearer ${SUPABASE_ACCESS_TOKEN}")
echo "HTTP ${code} secrets list"
jq -r '.[].name' /tmp/s.out 2>/dev/null | sort || head -c 500 /tmp/s.out
echo "FCM_SERVICE_ACCOUNT_JSON present: $(jq -r '[.[].name] | index("FCM_SERVICE_ACCOUNT_JSON") != null' /tmp/s.out 2>/dev/null)"

echo "########## 5. edge functions"
code=$(curl -sS -o /tmp/f.out -w '%{http_code}' "${api}/functions" -H "Authorization: Bearer ${SUPABASE_ACCESS_TOKEN}")
echo "HTTP ${code} functions list"
jq -r '.[] | "\(.slug) status=\(.status) version=\(.version) updated_at=\(.updated_at)"' /tmp/f.out 2>/dev/null | head -30 || head -c 500 /tmp/f.out

echo "fail=${fail}"
exit $fail
