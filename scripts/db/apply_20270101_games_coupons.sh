#!/usr/bin/env bash
# One-off (Youssef authorized 31 Dec: half-hour fixes + full
# manager/developer): apply games/coupons/store holes migration via
# Supabase Management API, verify objects/grants live, prove behaviour
# in a rolled-back transaction. No secret values printed.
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

echo "########## 1. apply 20270101040000"
sqlq "apply" supabase/migrations/20270101040000_games_coupons_store_holes.sql 1

echo "########## 2. verify live objects/grants"
sqlq "verify" "select jsonb_build_object(
 'coupon_lookup_no_anon', not has_function_privilege('anon','public.get_coupon_by_code(text)','execute'),
 'coupon_lookup_auth', has_function_privilege('authenticated','public.get_coupon_by_code(text)','execute'),
 'coupon_throttle', exists(select 1 from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='public' and p.proname='get_coupon_by_code' and p.prosrc like '%coupon_lookup_rate_limited%'),
 'offers_coupon_id_hidden_anon', not has_column_privilege('anon','public.offers','coupon_id','select'),
 'offers_coupon_id_hidden_auth', not has_column_privilege('authenticated','public.offers','coupon_id','select'),
 'offers_slug_readable', has_column_privilege('anon','public.offers','slug','select'),
 'offers_expiry_gate', exists(select 1 from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='public' and p.proname='get_offer_by_slug' and p.prosrc like '%used_count < c.max_uses%'),
 'purchase_live_rank', exists(select 1 from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='public' and p.proname='purchase_reward_item' and p.prosrc like '%membership_rank%'),
 'approval_catalog_duration', exists(select 1 from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='public' and p.proname='approve_premium_request_for' and p.prosrc like '%v_duration_months%'),
 'box_gate_claim_row', (select count(*) from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='public' and p.proname like 'claim_daily_reward_box%' and p.prosrc like '%daily_gift_claims dc%') = 2,
 'stars_allowlist', (select count(*) from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='public' and p.proname in ('award_game_stars','mobile_award_game_stars') and p.prosrc like '%missing_letters%') = 2,
 'secret_clamp_1600', exists(select 1 from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='public' and p.proname='secret_word_clear_stage_for' and p.prosrc like '%least(coalesce(p_score, 0), 1600)%'),
 'legacy_spin_revoked', not has_function_privilege('authenticated','public.claim_lucky_spin()','execute'),
 'legacy_mystery_revoked', not has_function_privilege('authenticated','public.claim_mystery_box()','execute'),
 'mini_direct_insert_revoked', not has_table_privilege('authenticated','public.mini_game_plays','insert'),
 'streaks_write_revoked', not has_table_privilege('authenticated','public.user_streaks','update'),
 'pending_cap_trigger', exists(select 1 from pg_trigger where tgname='trg_cap_pending_premium_requests' and not tgisinternal),
 'coupon_usage_unique', to_regclass('public.coupon_usages_coupon_user_unique') is not null,
 'spin_day_unique', to_regclass('public.mini_game_plays_spin_wheel_day_unique') is not null
) as result;"
if ! jq -e '.[0].result | to_entries | all(.value == true)' /tmp/m.out > /dev/null; then
  echo "VERIFY FAILED"; fail=1
fi

echo "########## 3. behaviour (rolled back)"
sqlq "functional" "do \$\$
declare
  u text; admin_uid text; r jsonb; n int; i int;
  v_renewal timestamptz; v_lifetime boolean;
begin
  begin
    select uid into u from public.users
     where coalesce(is_admin,false)=false and coalesce(is_suspended,false)=false
     order by created_at limit 1;
    select uid into admin_uid from public.users where is_admin limit 1;
    if u is null or admin_uid is null then raise exception 'no fixtures'; end if;

    -- Box farm closed: a claim row today (the gift path) shuts the box
    -- before any roll/grant, repeatedly.
    insert into public.daily_gift_claims (user_id, claim_date, day_number)
    values (u, (now() at time zone 'Africa/Cairo')::date, 1)
    on conflict (user_id, claim_date) do nothing;
    select count(*) into n from public.reward_inventory where user_id = u;
    r := public.claim_daily_reward_box_for(u);
    if (r->>'claimed')::boolean then raise exception 'box claimed after gift %', r; end if;
    r := public.claim_daily_reward_box_for(u);
    if (r->>'claimed')::boolean then raise exception 'box claimed twice %', r; end if;
    if (select count(*) from public.reward_inventory where user_id = u) <> n then
      raise exception 'box granted a frame while shut';
    end if;

    -- Coupon lookup throttle: 20 lookups pass, the 21st in a minute raises.
    perform set_config('request.jwt.claim.sub', u, true);
    perform set_config('request.jwt.claims', json_build_object('sub',u,'role','authenticated')::text, true);
    delete from public.coupon_lookup_attempts where user_id = u;
    for i in 1..20 loop
      perform * from public.get_coupon_by_code('NOPE' || i);
    end loop;
    begin
      perform * from public.get_coupon_by_code('NOPE21');
      raise exception 'coupon throttle did not raise';
    exception when others then
      if sqlerrm <> 'coupon_lookup_rate_limited' then raise; end if;
    end;

    -- Stars allowlist: spin_wheel cannot mint stars.
    begin
      r := public.award_game_stars('spin_wheel', 1, 3, 'test-spin-stars');
      raise exception 'spin_wheel stars accepted %', r;
    exception when others then
      if sqlerrm <> 'Invalid game' then raise; end if;
    end;

    -- Approval: catalog duration (12 months) and lifetime preserved.
    insert into public.subscription_plans (id, name, price, duration_months, is_active, is_lifetime, priority_level)
    values ('test-annual', 'Test Annual', 100, 12, true, false, 99)
    on conflict (id) do update set duration_months = 12, is_active = true;
    perform set_config('request.jwt.claim.sub', admin_uid, true);
    perform set_config('request.jwt.claims', json_build_object('sub',admin_uid,'role','authenticated')::text, true);
    perform set_config('app.allow_subscription_update', 'on', true);
    update public.users set is_lifetime = true, is_premium = true,
      renewal_date = now() + interval '5 days' where uid = u;
    insert into public.premium_requests (id, user_id, name, email, plan_name, plan_id, status, payment_method)
    values ('test-games-req', u, 't', 't@t.t', 'Test Annual', 'test-annual', 'pending', 'instapay');
    perform public.approve_premium_request_for(admin_uid, 'test-games-req');
    select renewal_date, is_lifetime into v_renewal, v_lifetime
    from public.users where uid = u;
    if not v_lifetime then raise exception 'approval destroyed lifetime'; end if;
    update public.users set is_lifetime = false, is_founder = false,
      renewal_date = now() + interval '5 days' where uid = u;
    insert into public.premium_requests (id, user_id, name, email, plan_name, plan_id, status, payment_method)
    values ('test-games-req2', u, 't', 't@t.t', 'Test Annual', 'test-annual', 'pending', 'instapay');
    perform public.approve_premium_request_for(admin_uid, 'test-games-req2');
    select renewal_date into v_renewal from public.users where uid = u;
    if v_renewal < now() + interval '11 months' then
      raise exception 'approval ignored catalog duration %', v_renewal;
    end if;

    raise exception 'games_coupons_test_rollback';
  exception when others then
    if sqlerrm <> 'games_coupons_test_rollback' then raise; end if;
  end;
end
\$\$;"

echo "fail=${fail}"
exit $fail
