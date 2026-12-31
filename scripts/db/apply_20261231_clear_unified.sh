#!/usr/bin/env bash
# One-off (Youssef authorized 31 Dec 22:14, full manager/developer):
# apply the secret-word clear-stage unification migration via Supabase
# Management API using the repo SUPABASE_ACCESS_TOKEN secret, then prove
# live that the app path (service_role, no auth.uid()) clears and pays
# coins/XP/stars once under its client_event_key, that the separate
# claim/star-award paths no longer pay for كلمة السر, that the web path
# still pays and cannot double-pay across paths, and that no daily cap
# was introduced. The functional test runs inside a subtransaction that
# is rolled back, so no test rows persist.
# No secret values are ever printed.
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

echo "########## 0. pre-check: the defect in the live clear function"
sqlq "pre-check" "select p.proname,
  (p.prosrc like '%:= public.award_game_stars(%') as calls_auth_uid_award,
  (p.prosrc like '%mobile_award_game_stars(%') as calls_actor_award
from pg_proc p join pg_namespace n on n.oid=p.pronamespace
where n.nspname='public' and p.proname='secret_word_clear_stage_for';"

echo "########## 1. apply clear-stage unification migration"
sqlq "apply 20261231234500" supabase/migrations/20261231234500_secret_word_clear_stage_unified.sql 1

echo "########## 2. verify objects, grants, no cap, no auth.uid() award"
sqlq "verify objects" "select jsonb_build_object(
  'clear_calls_actor_award', exists(select 1 from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='public' and p.proname='secret_word_clear_stage_for' and p.prosrc like '%mobile_award_game_stars(%'),
  'clear_no_auth_uid_award', not exists(select 1 from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='public' and p.proname='secret_word_clear_stage_for' and p.prosrc like '%:= public.award_game_stars(%'),
  'claim_refuses_secret_word', exists(select 1 from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='public' and p.proname='mobile_claim_mini_game_play' and p.prosrc like '%secret_word_clear_stage_unified%'),
  'stars_refuses_secret_word', exists(select 1 from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='public' and p.proname='mobile_award_secret_word_stars' and p.prosrc like '%secret_word_clear_stage_unified%'),
  'no_daily_cap', not exists(select 1 from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='public' and p.proname in ('secret_word_clear_stage_for','mobile_claim_mini_game_play','mobile_award_secret_word_stars','mobile_award_game_stars') and p.prosrc like '%daily\_cap%'),
  'clear_grant_service_only', has_function_privilege('service_role', 'public.secret_word_clear_stage_for(text,integer,integer,integer,integer,text)', 'execute') and not has_function_privilege('authenticated', 'public.secret_word_clear_stage_for(text,integer,integer,integer,integer,text)', 'execute'),
  'web_clear_grant_authenticated', has_function_privilege('authenticated', 'public.secret_word_clear_stage(integer,integer,integer,integer,text)', 'execute') and not has_function_privilege('anon', 'public.secret_word_clear_stage(integer,integer,integer,integer,text)', 'execute')
) as result;"
if ! jq -e '.[0].result | to_entries | all(.value == true)' /tmp/m.out > /dev/null; then
  echo "VERIFY OBJECTS FAILED"
  fail=1
fi

echo "########## 3. live functional test (rolled back)"
sqlq "functional" "do \$\$
declare
  u text;
  base_coins integer := 0;
  base_stars integer := 0;
  base_xp integer := 0;
  r jsonb;
  bal_coins integer;
  bal_stars integer;
  bal_xp integer;
begin
  begin
    -- A real member with an untouched ladder, inside a subtransaction
    -- that rolls back: nothing below persists.
    select usr.uid::text into u from public.users usr
    where usr.uid::text ~ '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}\$'
      and not exists (select 1 from public.secret_word_stage_clears c where c.user_id = usr.uid::text)
    order by usr.created_at limit 1;
    if u is null then raise exception 'no test member available'; end if;
    select coalesce(coins, 0), coalesce(stars, 0) into base_coins, base_stars
    from public.user_reward_balances where user_id = u;
    base_coins := coalesce(base_coins, 0);
    base_stars := coalesce(base_stars, 0);
    select coalesce(xp, 0) into base_xp from public.users where uid::text = u;

    -- App path exactly as the session function calls it: service_role,
    -- no member in the JWT claims, so auth.uid() is null. This used to
    -- raise inside award_game_stars and roll the whole clear back.
    perform set_config('request.jwt.claims', json_build_object('role', 'service_role')::text, true);
    perform set_config('request.jwt.claim.sub', '', true);
    if auth.uid() is not null then raise exception 'test setup: auth.uid() not null'; end if;

    r := public.secret_word_clear_stage_for(u, 1, 400, 0, 0, 'test-unified-1');
    if not (r->>'ok')::boolean or (r->>'coins_awarded')::int <> 100
       or (r->>'xp_awarded')::int <> 160 or (r->>'stars_awarded')::int <> 3
       or (r->>'total_stars')::int <> base_stars + 3
       or (r->>'duplicate')::boolean then
      raise exception 'app clear wrong: %', r;
    end if;
    select coins, stars into bal_coins, bal_stars from public.user_reward_balances where user_id = u;
    select coalesce(xp, 0) into bal_xp from public.users where uid::text = u;
    if bal_coins <> base_coins + 100 or bal_stars <> base_stars + 3 or bal_xp <> base_xp + 160 then
      raise exception 'app clear balances wrong: coins % stars % xp %', bal_coins, bal_stars, bal_xp;
    end if;
    if not exists (select 1 from public.secret_word_stage_clears where user_id = u and stage = 1) then
      raise exception 'clear row missing';
    end if;

    -- Retry with the same client_event_key: original result, no pay.
    r := public.secret_word_clear_stage_for(u, 1, 400, 0, 0, 'test-unified-1');
    if not (r->>'duplicate')::boolean or (r->>'coins_awarded')::int <> 100
       or (r->>'stars_awarded')::int <> 3 then
      raise exception 'app clear retry wrong: %', r;
    end if;

    -- Fresh replay of the cleared stage: already_cleared, pays 0,
    -- exactly like the web.
    r := public.secret_word_clear_stage_for(u, 1, 400, 0, 0, 'test-unified-fresh');
    if (r->>'duplicate')::boolean or not (r->>'already_cleared')::boolean
       or (r->>'coins_awarded')::int <> 0 or (r->>'stars_awarded')::int <> 0 then
      raise exception 'app clear replay wrong: %', r;
    end if;

    -- The separate paths old builds still call must not pay on top.
    r := public.mobile_claim_mini_game_play(u, 'secret_word', 400, 'test-unified-claim');
    if (r->>'ok')::boolean or r->>'reason' <> 'secret_word_clear_stage_unified'
       or (r->>'coins_awarded')::int <> 0 then
      raise exception 'separate claim still pays: %', r;
    end if;
    if exists (select 1 from public.mini_game_plays where user_id::text = u and client_event_key = 'test-unified-claim') then
      raise exception 'separate claim wrote a play row';
    end if;
    r := public.mobile_award_secret_word_stars(u, 1, 3, 'test-unified-stars');
    if (r->>'stars_awarded')::int <> 0 or r->>'reason' <> 'secret_word_clear_stage_unified' then
      raise exception 'separate star award still pays: %', r;
    end if;

    select coins, stars into bal_coins, bal_stars from public.user_reward_balances where user_id = u;
    select coalesce(xp, 0) into bal_xp from public.users where uid::text = u;
    if bal_coins <> base_coins + 100 or bal_stars <> base_stars + 3 or bal_xp <> base_xp + 160 then
      raise exception 'double pay after retries/separate paths: coins % stars % xp %', bal_coins, bal_stars, bal_xp;
    end if;

    -- A locked stage is still refused without paying.
    r := public.secret_word_clear_stage_for(u, 10, 400, 0, 0, 'test-unified-locked');
    if (r->>'ok')::boolean or r->>'reason' <> 'locked' then
      raise exception 'locked stage not refused: %', r;
    end if;

    -- Other level games are untouched and uncapped: a word_hunter
    -- claim pays, and repeated fresh star awards keep paying.
    r := public.mobile_claim_mini_game_play(u, 'word_hunter', 400, 'test-unified-wh');
    if not (r->>'ok')::boolean or (r->>'coins_awarded')::int <= 0 then
      raise exception 'word_hunter claim broken: %', r;
    end if;
    r := public.mobile_award_game_stars(u, 'word_hunter', 1, 3, 'test-unified-wh-1');
    r := public.mobile_award_game_stars(u, 'word_hunter', 1, 3, 'test-unified-wh-2');
    if (r->>'duplicate')::boolean or (r->>'stars_awarded')::int <> 3 then
      raise exception 'uncapped star award broken: %', r;
    end if;

    -- Web path unchanged: stage 2 clears under the member's own
    -- claims and pays; the app path then reads it already_cleared
    -- and pays nothing across paths.
    perform set_config('request.jwt.claim.sub', u, true);
    perform set_config('request.jwt.claims', json_build_object('sub', u, 'role', 'authenticated')::text, true);
    r := public.secret_word_clear_stage(2, 400, 0, 0, 'test-unified-web');
    if not (r->>'ok')::boolean or (r->>'coins_awarded')::int <> 100
       or (r->>'stars_awarded')::int <> 3 then
      raise exception 'web clear wrong: %', r;
    end if;
    r := public.secret_word_clear_stage(2, 400, 0, 0, 'test-unified-web');
    if not (r->>'duplicate')::boolean or (r->>'coins_awarded')::int <> 100 then
      raise exception 'web clear retry wrong: %', r;
    end if;
    perform set_config('request.jwt.claims', json_build_object('role', 'service_role')::text, true);
    perform set_config('request.jwt.claim.sub', '', true);
    r := public.secret_word_clear_stage_for(u, 2, 400, 0, 0, 'test-unified-cross');
    if not (r->>'already_cleared')::boolean or (r->>'coins_awarded')::int <> 0
       or (r->>'stars_awarded')::int <> 0 then
      raise exception 'cross-path double pay: %', r;
    end if;

    raise exception 'clear_unified_test_rollback';
  exception when others then
    if sqlerrm <> 'clear_unified_test_rollback' then raise; end if;
  end;
end
\$\$;"

echo "fail=${fail}"
exit $fail
