#!/usr/bin/env bash
# One-off (Youssef authorized 31 Dec 22:14, full manager/developer):
# apply the stars-award idempotency migration via Supabase Management API
# using the repo SUPABASE_ACCESS_TOKEN secret, then prove live that a
# retried award returns the original result without paying twice and
# that stars stay uncapped. The functional test runs inside a
# subtransaction that is rolled back, so no test rows persist.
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

echo "########## 0. pre-check live star function signatures"
sqlq "pre-check" "select p.proname, pg_get_function_identity_arguments(p.oid) as args, (p.prosrc like '%daily\_cap%') as has_cap from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='public' and (p.proname like '%award%stars%' or p.proname like 'secret_word_clear_stage%') order by 1,2;"

echo "########## 1. apply stars idempotency migration"
sqlq "apply 20261231233000" supabase/migrations/20261231233000_stars_award_idempotency.sql 1

echo "########## 2. verify signatures, grants, no cap"
sqlq "verify objects" "select jsonb_build_object(
  'award_game_stars_key', exists(select 1 from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='public' and p.proname='award_game_stars' and pg_get_function_identity_arguments(p.oid) like '%p_client_event_key%'),
  'mobile_award_game_stars_key', exists(select 1 from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='public' and p.proname='mobile_award_game_stars' and pg_get_function_identity_arguments(p.oid) like '%p_client_event_key%'),
  'award_secret_word_stars_key', exists(select 1 from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='public' and p.proname='award_secret_word_stars' and pg_get_function_identity_arguments(p.oid) like '%p_client_event_key%'),
  'mobile_award_secret_word_stars_key', exists(select 1 from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='public' and p.proname='mobile_award_secret_word_stars' and pg_get_function_identity_arguments(p.oid) like '%p_client_event_key%'),
  'clear_stage_key', exists(select 1 from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='public' and p.proname='secret_word_clear_stage' and pg_get_function_identity_arguments(p.oid) like '%p_client_event_key%'),
  'clear_stage_for_key', exists(select 1 from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='public' and p.proname='secret_word_clear_stage_for' and pg_get_function_identity_arguments(p.oid) like '%p_client_event_key%'),
  'no_daily_cap_in_star_fns', not exists(select 1 from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='public' and p.proname like '%award%stars%' and p.prosrc like '%daily\_cap%'),
  'mobile_grant_service_only', has_function_privilege('service_role', 'public.mobile_award_game_stars(text,text,integer,integer,text)', 'execute') and not has_function_privilege('authenticated', 'public.mobile_award_game_stars(text,text,integer,integer,text)', 'execute'),
  'web_grant_authenticated', has_function_privilege('authenticated', 'public.award_game_stars(text,integer,integer,text)', 'execute') and not has_function_privilege('anon', 'public.award_game_stars(text,integer,integer,text)', 'execute')
) as result;"
if ! jq -e '.[0].result | to_entries | all(.value == true)' /tmp/m.out > /dev/null; then
  echo "VERIFY OBJECTS FAILED"
  fail=1
fi

echo "########## 3. live functional test (rolled back)"
sqlq "functional" "do \$\$
declare
  u text;
  base integer := 0;
  r jsonb;
  bal integer;
  i integer;
begin
  begin
    -- A real member with an untouched ladder, inside a subtransaction
    -- that rolls back: nothing below persists.
    select usr.uid::text into u from public.users usr
    where not exists (select 1 from public.secret_word_stage_clears c where c.user_id = usr.uid::text)
    order by usr.created_at limit 1;
    if u is null then raise exception 'no test member available'; end if;
    select coalesce(stars, 0) into base from public.user_reward_balances where user_id = u;
    base := coalesce(base, 0);
    -- App path: same key twice pays once and returns the original result.
    r := public.mobile_award_game_stars(u, 'word_hunter', 1, 3, 'test-key-1');
    if (r->>'stars_awarded')::int <> 3 or (r->>'total_stars')::int <> base + 3 or (r->>'duplicate')::boolean then
      raise exception 'first award wrong: %', r;
    end if;
    r := public.mobile_award_game_stars(u, 'word_hunter', 1, 3, 'test-key-1');
    if (r->>'stars_awarded')::int <> 3 or (r->>'total_stars')::int <> base + 3 or not (r->>'duplicate')::boolean then
      raise exception 'retry award wrong: %', r;
    end if;
    select stars into bal from public.user_reward_balances where user_id = u;
    if bal <> base + 3 then raise exception 'double pay: balance %', bal; end if;

    -- No daily cap: four more fresh completions of the same level pay.
    for i in 2..5 loop
      r := public.mobile_award_game_stars(u, 'word_hunter', 1, 3, 'test-key-' || i);
      if (r->>'duplicate')::boolean then raise exception 'fresh key marked duplicate'; end if;
    end loop;
    select stars into bal from public.user_reward_balances where user_id = u;
    if bal <> base + 15 then raise exception 'cap or lost pay: balance %', bal; end if;

    -- Secret word, app path.
    r := public.mobile_award_secret_word_stars(u, 1, 3, 'test-secret-1');
    r := public.mobile_award_secret_word_stars(u, 1, 3, 'test-secret-1');
    if not (r->>'duplicate')::boolean or (r->>'stars_awarded')::int <> 3 then
      raise exception 'secret retry wrong: %', r;
    end if;
    select stars into bal from public.user_reward_balances where user_id = u;
    if bal <> base + 18 then raise exception 'secret double pay: balance %', bal; end if;

    -- Web paths under the member's own claims.
    perform set_config('request.jwt.claim.sub', u, true);
    perform set_config('request.jwt.claims', json_build_object('sub', u, 'role', 'authenticated')::text, true);
    r := public.award_game_stars('cosmic_match', 1, 3, 'test-web-1');
    r := public.award_game_stars('cosmic_match', 1, 3, 'test-web-1');
    if not (r->>'duplicate')::boolean or (r->>'total_stars')::int <> base + 21 then
      raise exception 'web retry wrong: %', r;
    end if;
    r := public.award_secret_word_stars(2, 2, 'test-secret-web');
    r := public.award_secret_word_stars(2, 2, 'test-secret-web');
    if not (r->>'duplicate')::boolean or (r->>'stars_awarded')::int <> 2 then
      raise exception 'web secret retry wrong: %', r;
    end if;

    -- Secret-word stage clear: retry with the same key returns the
    -- original coins/xp/stars; a fresh key on the cleared stage pays 0.
    r := public.secret_word_clear_stage(1, 400, 0, 0, 'test-clear-1');
    if not (r->>'ok')::boolean or (r->>'stars_awarded')::int <> 3 or (r->>'coins_awarded')::int <> 100 then
      raise exception 'clear wrong: %', r;
    end if;
    r := public.secret_word_clear_stage(1, 400, 0, 0, 'test-clear-1');
    if not (r->>'duplicate')::boolean or (r->>'stars_awarded')::int <> 3 or (r->>'coins_awarded')::int <> 100 or (r->>'xp_awarded')::int <> 160 then
      raise exception 'clear retry wrong: %', r;
    end if;
    r := public.secret_word_clear_stage(1, 400, 0, 0, 'test-clear-fresh');
    if (r->>'duplicate')::boolean or (r->>'stars_awarded')::int <> 0 or not (r->>'already_cleared')::boolean then
      raise exception 'clear fresh replay wrong: %', r;
    end if;
    select stars into bal from public.user_reward_balances where user_id = u;
    if bal <> base + 26 then raise exception 'final balance wrong: %', bal; end if;

    -- A malformed key is refused, never silently paid.
    begin
      r := public.mobile_award_game_stars(u, 'word_hunter', 1, 3, 'bad key!');
      raise exception 'malformed key accepted';
    exception when others then
      if sqlerrm <> 'invalid_client_event_key' then raise; end if;
    end;

    raise exception 'stars_idem_test_rollback';
  exception when others then
    if sqlerrm <> 'stars_idem_test_rollback' then raise; end if;
  end;
end
\$\$;"

echo "fail=${fail}"
exit $fail
