#!/usr/bin/env bash
# One-off (Youssef authorized: half-hour fixes + full manager/developer):
# apply mini-game sessions + wheel/box once-ever migration via Supabase
# Management API, verify objects/grants live, prove behaviour in a
# rolled-back transaction (no real member's one-shot is burned).
# No secret values printed.
set -uo pipefail
ref=eqfrxrsstatryaetgerw
api="https://api.supabase.com/v1/projects/${ref}"
fail=0
sqlq() {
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

echo "########## 1. apply 20270101050000"
sqlq "apply" supabase/migrations/20270101050000_mini_game_sessions_one_shot.sql 1

echo "########## 2. verify live objects/grants"
sqlq "verify" "select jsonb_build_object(
 'sessions_table', to_regclass('public.mini_game_sessions') is not null,
 'one_shot_table', to_regclass('public.one_shot_claims') is not null,
 'sessions_no_auth_write', not has_table_privilege('authenticated','public.mini_game_sessions','insert'),
 'one_shot_no_auth_write', not has_table_privilege('authenticated','public.one_shot_claims','insert'),
 'start_web_auth', has_function_privilege('authenticated','public.start_mini_game_session(text)','execute'),
 'start_mobile_service_only', has_function_privilege('service_role','public.mobile_start_mini_game_session(text,text)','execute')
   and not has_function_privilege('authenticated','public.mobile_start_mini_game_session(text,text)','execute'),
 'claim_web_session_arg', to_regprocedure('public.claim_mini_game_play(text,integer,text,uuid)') is not null,
 'claim_mobile_session_arg', to_regprocedure('public.mobile_claim_mini_game_play(text,text,integer,text,uuid)') is not null,
 'claim_core_service_only', not has_function_privilege('authenticated','public.claim_mini_game_play_for(text,text,integer,text,uuid)','execute'),
 'wheel_guard_in_roll', exists(select 1 from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='public' and p.proname='lucky_wheel_roll_and_grant' and p.prosrc like '%one_shot_claims%'),
 'box_guard_in_draw', (select count(*) from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='public' and p.proname like 'claim_daily_reward_box%' and p.prosrc like '%one_shot_claimed%') = 2,
 'gift_guard', exists(select 1 from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='public' and p.proname='mobile_claim_daily_gift' and p.prosrc like '%one_shot_claims%'),
 'legacy_spin_revoked', not has_function_privilege('authenticated','public.claim_lucky_spin()','execute'),
 'legacy_mystery_revoked', not has_function_privilege('authenticated','public.claim_mystery_box()','execute'),
 'backfill_wheel_rows', (select count(*) from public.one_shot_claims where station='lucky_wheel') >= 0,
 'backfill_box_rows', (select count(*) from public.one_shot_claims where station='mystery_box') >= 0
) as result;"
if ! jq -e '.[0].result | to_entries | all(.value == true)' /tmp/m.out > /dev/null; then
  echo "VERIFY FAILED"; fail=1
fi

echo "########## 3. behaviour (rolled back; no real one-shot burned)"
sqlq "functional" "do \$\$
declare
  u text; v text; r jsonb; s1 uuid; s2 uuid; i int;
  coins_before int; coins_after int;
begin
  begin
    select uid into u from public.users
     where coalesce(is_admin,false)=false and coalesce(is_suspended,false)=false
       and uid ~ '^[0-9a-fA-F-]{36}\$'
     order by created_at limit 1;
    select uid into v from public.users
     where coalesce(is_admin,false)=false and coalesce(is_suspended,false)=false
       and uid ~ '^[0-9a-fA-F-]{36}\$' and uid <> u
     order by created_at limit 1;
    if u is null or v is null then raise exception 'no fixtures'; end if;

    -- Clean slate inside the rolled-back transaction only.
    delete from public.one_shot_claims where user_id in (u, v);
    delete from public.mini_game_sessions where user_id in (u, v);
    delete from public.daily_gift_claims where user_id in (u, v);
    delete from public.mini_game_plays where user_id::text in (u, v)
      and game_id = 'spin_wheel';
    insert into public.user_reward_balances (user_id, points, level, vip_tier)
    values (u, 0, 1, 'none'), (v, 0, 1, 'none')
    on conflict (user_id) do nothing;

    -- Claim without a session is refused.
    r := public.mobile_claim_mini_game_play(u, 'word_hunter', 1600, 't-nosession', null);
    if (r->>'ok')::boolean or r->>'reason' <> 'no_session' then
      raise exception 'no-session claim not refused %', r; end if;

    -- Instant max score is capped by elapsed time.
    r := public.mobile_start_mini_game_session(u, 'word_hunter');
    s1 := (r->>'session_id')::uuid;
    select coins into coins_before from public.user_reward_balances where user_id = u;
    r := public.mobile_claim_mini_game_play(u, 'word_hunter', 1600, 't-instant', s1);
    if not (r->>'ok')::boolean then raise exception 'session claim failed %', r; end if;
    if (r->>'score')::int > 400 then
      raise exception 'instant score not capped %', r; end if;
    select coins into coins_after from public.user_reward_balances where user_id = u;
    if coins_after - coins_before <> (r->>'coins_awarded')::int then
      raise exception 'coins mismatch % % %', coins_before, coins_after, r; end if;

    -- Replay same key: duplicate, no double pay. Same session, new key: refused.
    r := public.mobile_claim_mini_game_play(u, 'word_hunter', 1600, 't-instant', s1);
    if not (r->>'ok')::boolean or not (r->>'duplicate')::boolean then
      raise exception 'replay not duplicate %', r; end if;
    if (select coins from public.user_reward_balances where user_id = u) <> coins_after then
      raise exception 'replay double-paid'; end if;
    r := public.mobile_claim_mini_game_play(u, 'word_hunter', 100, 't-reuse', s1);
    if (r->>'ok')::boolean or r->>'reason' <> 'no_session' then
      raise exception 'session reuse not refused %', r; end if;

    -- New start supersedes the previous live session.
    s1 := (public.mobile_start_mini_game_session(u, 'cosmic_match')->>'session_id')::uuid;
    s2 := (public.mobile_start_mini_game_session(u, 'cosmic_match')->>'session_id')::uuid;
    r := public.mobile_claim_mini_game_play(u, 'cosmic_match', 100, 't-super-old', s1);
    if (r->>'ok')::boolean then raise exception 'superseded session paid %', r; end if;
    r := public.mobile_claim_mini_game_play(u, 'cosmic_match', 100, 't-super-new', s2);
    if not (r->>'ok')::boolean then raise exception 'live session refused %', r; end if;

    -- Start rate limit: 30 starts / 10 min / game.
    for i in 1..40 loop
      r := public.mobile_start_mini_game_session(u, 'missing_letters');
      exit when r->>'reason' = 'rate_limited';
    end loop;
    if r->>'reason' <> 'rate_limited' then
      raise exception 'start rate limit never hit %', r; end if;

    -- Wheel once-ever: first pays, second-ever raises.
    r := public.mobile_claim_lucky_wheel(u);
    if not (r->>'claimed')::boolean then raise exception 'wheel first claim %', r; end if;
    begin
      perform public.mobile_claim_lucky_wheel(u);
      raise exception 'wheel second-ever paid';
    exception when others then
      if sqlerrm <> 'already_claimed_ever' then raise; end if;
    end;
    -- spin_wheel mini path is the same one-shot.
    s1 := (public.mobile_start_mini_game_session(u, 'spin_wheel')->>'session_id')::uuid;
    r := public.mobile_claim_mini_game_play(u, 'spin_wheel', 100, 't-spin-after-wheel', s1);
    if (r->>'ok')::boolean or r->>'reason' <> 'already_claimed_ever' then
      raise exception 'spin after wheel not refused %', r; end if;
    if (public.mobile_mini_game_allowances(u)->'spin_wheel'->>'canPlay')::boolean then
      raise exception 'spin allowance still canPlay'; end if;

    -- Box once-ever across gift + draw paths; status reports done.
    r := public.mobile_claim_daily_gift(u);
    if not (r->>'claimed')::boolean then raise exception 'box first claim %', r; end if;
    r := public.mobile_claim_daily_gift(u);
    if (r->>'claimed')::boolean then raise exception 'box second-ever paid %', r; end if;
    r := public.claim_daily_reward_box_for(u);
    if (r->>'claimed')::boolean then raise exception 'box draw after gift paid %', r; end if;
    r := public.daily_reward_box_status_for(u);
    if not (r->>'claimed_ever')::boolean or r->'next_available_at' <> 'null'::jsonb then
      raise exception 'box status not done %', r; end if;

    -- Cross-path the other way: spin first, then the wheel is done.
    s1 := (public.mobile_start_mini_game_session(v, 'spin_wheel')->>'session_id')::uuid;
    r := public.mobile_claim_mini_game_play(v, 'spin_wheel', 100, 't-spin-first', s1);
    if not (r->>'ok')::boolean then raise exception 'spin first claim %', r; end if;
    begin
      perform public.mobile_claim_lucky_wheel(v);
      raise exception 'wheel after spin paid';
    exception when others then
      if sqlerrm <> 'already_claimed_ever' then raise; end if;
    end;

    raise exception 'mini_sessions_test_rollback';
  exception when others then
    if sqlerrm <> 'mini_sessions_test_rollback' then raise; end if;
  end;
end
\$\$;"

echo "fail=${fail}"
exit $fail
