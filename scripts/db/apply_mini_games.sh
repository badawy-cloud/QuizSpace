#!/usr/bin/env bash
# One-off: apply the mini-game plays migration and prove row isolation with a
# real second signed-in user. Prints only status codes and row counts; no key
# or token is ever echoed.
set -uo pipefail
ref=eqfrxrsstatryaetgerw
api="https://api.supabase.com/v1/projects/${ref}"
rest="https://${ref}.supabase.co"
owner=ec7d1f35-cbd2-42cd-bebd-6a0813554822
fail=0

mgmt() { # label method path [body]
  local label="$1" method="$2" path="$3" body="${4:-}" code
  if [ -n "$body" ]; then
    code=$(curl -sS -o /tmp/m.out -w '%{http_code}' -X "$method" "${api}${path}" \
      -H "Authorization: Bearer ${SUPABASE_ACCESS_TOKEN}" -H 'Content-Type: application/json' --data "$body")
  else
    code=$(curl -sS -o /tmp/m.out -w '%{http_code}' -X "$method" "${api}${path}" \
      -H "Authorization: Bearer ${SUPABASE_ACCESS_TOKEN}")
  fi
  echo "HTTP ${code}  ${label}"
  cat /tmp/m.out; echo
}

sqlq() { # label query
  local label="$1" query="$2"
  printf '%s' "$query" | jq -Rs '{query: .}' > /tmp/body.json
  mgmt "$label" POST /database/query @/tmp/body.json
}

echo "########## 1. apply migration"
sqlq "apply" "$(cat supabase/migrations/20261209220000_mini_game_plays.sql)"

echo "########## 2. schema"
sqlq "table, rls, policies, trigger, function" "select
 (select relrowsecurity from pg_class where oid='public.mini_game_plays'::regclass) as rls_on,
 (select count(*) from pg_policies where schemaname='public' and tablename='mini_game_plays') as policies,
 (select string_agg(policyname||':'||cmd, ', ') from pg_policies where schemaname='public' and tablename='mini_game_plays') as policy_list,
 (select count(*) from pg_trigger where tgrelid='public.mini_game_plays'::regclass and tgname='mini_game_plays_prepare') as trigger_on,
 (select count(*) from information_schema.routines where routine_schema='public' and routine_name='get_mini_game_allowances') as allowance_fn;"

echo "########## 3. seed one row for the owner (service side, cleaned up at the end)"
sqlq "owner seed" "insert into public.mini_game_plays (user_id, game_id, score) values ('${owner}', 'secret_word', 100) returning user_id, game_id, played_on, score, reward_coins, reward_xp;"

echo "########## 4. second user"
SERVICE=$(curl -sS "${api}/api-keys" -H "Authorization: Bearer ${SUPABASE_ACCESS_TOKEN}" | jq -r '.[] | select(.name=="service_role") | .api_key')
ANON=$(curl -sS "${api}/api-keys" -H "Authorization: Bearer ${SUPABASE_ACCESS_TOKEN}" | jq -r '.[] | select(.name=="anon") | .api_key')
[ -n "$SERVICE" ] && [ "$SERVICE" != "null" ] && echo "service key: present" || { echo "service key: MISSING"; exit 1; }
[ -n "$ANON" ] && [ "$ANON" != "null" ] && echo "anon key: present" || { echo "anon key: MISSING"; exit 1; }

QA_EMAIL="qa-isolation-$(date +%s)@quiz-space.live"
QA_PASS="Qa-$(openssl rand -hex 12)"
create=$(curl -sS -o /tmp/qa.json -w '%{http_code}' -X POST "${rest}/auth/v1/admin/users" \
  -H "apikey: ${SERVICE}" -H "Authorization: Bearer ${SERVICE}" -H 'Content-Type: application/json' \
  --data "$(jq -nc --arg e "$QA_EMAIL" --arg p "$QA_PASS" '{email:$e,password:$p,email_confirm:true}')")
QA_ID=$(jq -r '.id // empty' /tmp/qa.json)
echo "create second user: HTTP ${create} id=${QA_ID}"
cleanup_user() {
  echo "----- cleanup"
  sqlq "delete test rows" "delete from public.mini_game_plays where user_id in ('${owner}','${QA_ID}') returning user_id;" 
  if [ -n "$QA_ID" ]; then
    code=$(curl -sS -o /dev/null -w '%{http_code}' -X DELETE "${rest}/auth/v1/admin/users/${QA_ID}" \
      -H "apikey: ${SERVICE}" -H "Authorization: Bearer ${SERVICE}")
    echo "delete second user: HTTP ${code}"
  fi
  sqlq "rows left" "select count(*) as rows_total, count(*) filter (where user_id='${owner}') as owner_rows from public.mini_game_plays;"
}
[ -n "$QA_ID" ] || { echo "no second user, aborting"; exit 1; }

tok=$(curl -sS -X POST "${rest}/auth/v1/token?grant_type=password" -H "apikey: ${ANON}" \
  -H 'Content-Type: application/json' --data "$(jq -nc --arg e "$QA_EMAIL" --arg p "$QA_PASS" '{email:$e,password:$p}')" | jq -r '.access_token // empty')
[ -n "$tok" ] && echo "sign-in as second user: ok" || { echo "sign-in FAILED"; cleanup_user; exit 1; }

as_user() { # label method path [body]
  local label="$1" method="$2" path="$3" body="${4:-}" code
  if [ -n "$body" ]; then
    code=$(curl -sS -o /tmp/u.out -w '%{http_code}' -X "$method" "${rest}/rest/v1${path}" \
      -H "apikey: ${ANON}" -H "Authorization: Bearer ${tok}" -H 'Content-Type: application/json' --data "$body")
  else
    code=$(curl -sS -o /tmp/u.out -w '%{http_code}' -X "$method" "${rest}/rest/v1${path}" \
      -H "apikey: ${ANON}" -H "Authorization: Bearer ${tok}")
  fi
  echo "HTTP ${code}  ${label}"
  head -c 500 /tmp/u.out; echo
}

echo "########## 5. PROOF as second user (owner's row exists in the table)"
as_user "read all plays visible to this user (owner's row must not appear)" GET "/mini_game_plays?select=user_id,game_id,score"
as_user "read filtered on the owner's id (must be [])" GET "/mini_game_plays?select=user_id&user_id=eq.${owner}"
as_user "insert a row owned by the OWNER as this user (must be refused)" POST "/mini_game_plays" "$(jq -nc --arg u "$owner" '{user_id:$u,game_id:"secret_word",score:50}')"
as_user "insert own row, score 400, claiming a 999999 reward (reward must be recomputed)" POST "/mini_game_plays?select=user_id,game_id,score,reward_coins,reward_xp,played_on" "$(jq -nc --arg u "$QA_ID" '{user_id:$u,game_id:"secret_word",score:400,reward_coins:999999,reward_xp:999999}')"
as_user "insert own row 2 of 3" POST "/mini_game_plays?select=reward_coins" "$(jq -nc --arg u "$QA_ID" '{user_id:$u,game_id:"secret_word",score:120}')"
as_user "insert own row 3 of 3" POST "/mini_game_plays?select=reward_coins" "$(jq -nc --arg u "$QA_ID" '{user_id:$u,game_id:"secret_word",score:120}')"
as_user "insert 4th play today (must be refused by the daily limit)" POST "/mini_game_plays" "$(jq -nc --arg u "$QA_ID" '{user_id:$u,game_id:"secret_word",score:120}')"
as_user "allowance rpc" POST "/rpc/get_mini_game_allowances" '{}'
as_user "read all plays visible to this user now" GET "/mini_game_plays?select=user_id,game_id,score,reward_coins,reward_xp&order=created_at"
as_user "delete own rows (no delete policy, must remove nothing)" DELETE "/mini_game_plays?user_id=eq.${QA_ID}" 
as_user "count after delete attempt" GET "/mini_game_plays?select=user_id"

cleanup_user
echo "########## done"
