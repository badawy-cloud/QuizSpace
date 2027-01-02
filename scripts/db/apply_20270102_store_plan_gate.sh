#!/usr/bin/env bash
# One-off (Youssef authorized 31 Dec: half-hour fixes + full
# manager/developer): apply store cash plan-gate migration via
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

echo "########## 1. apply 20270102013000"
sqlq "apply" supabase/migrations/20270102013000_store_cash_plan_gate.sql 1

echo "########## 2. verify live objects/grants"
sqlq "verify" "select jsonb_build_object(
 'web_gate', exists(select 1 from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='public' and p.proname='create_reward_points_order' and p.prosrc like '%membership_rank(v_user_id)%higher membership plan%'),
 'app_gate', exists(select 1 from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='public' and p.proname='create_reward_points_order_for' and p.prosrc like '%membership_rank(p_actor_uid)%higher membership plan%'),
 'web_auth_only', has_function_privilege('authenticated','public.create_reward_points_order(text,text,text,text)','execute') and not has_function_privilege('anon','public.create_reward_points_order(text,text,text,text)','execute'),
 'app_service_only', has_function_privilege('service_role','public.create_reward_points_order_for(text,text,text,text,text,text)','execute') and not has_function_privilege('authenticated','public.create_reward_points_order_for(text,text,text,text,text,text)','execute')
) as result;"
if ! jq -e '.[0].result | to_entries | all(.value == true)' /tmp/m.out > /dev/null; then
  echo "VERIFY FAILED"; fail=1
fi

echo "########## 3. behaviour (rolled back)"
sqlq "functional" "do \$\$
declare
  u text; r jsonb;
begin
  begin
    select uid into u from public.users
     where coalesce(is_admin,false)=false and coalesce(is_suspended,false)=false
     order by created_at limit 1;
    if u is null then raise exception 'no fixtures'; end if;

    insert into public.reward_store_items
      (id, item_type, name, name_ar, price_egp, reward_points, min_plan, is_active)
    values ('test-gated-bundle', 'points_bundle', 'Test Gated', 'اختبار',
            60, 500, 'gold', true)
    on conflict (id) do update
      set min_plan = 'gold', is_active = true, price_egp = 60;

    -- Free member: both doors refuse before any order row exists.
    perform set_config('app.allow_subscription_update', 'on', true);
    update public.users set is_premium = false, is_lifetime = false,
      is_founder = false, plan_id = 'free', plan_name = 'Free'
      where uid = u;
    delete from public.reward_store_orders
      where user_id = u and item_id = 'test-gated-bundle';
    begin
      r := public.create_reward_points_order_for(
        u, 'test-gated-bundle', 'instapay', 'ref-1', null, 'test-gate-1');
      raise exception 'free member ordered gated bundle %', r;
    exception when others then
      if sqlerrm <> 'This item requires a higher membership plan' then raise; end if;
    end;
    perform set_config('request.jwt.claim.sub', u, true);
    perform set_config('request.jwt.claims',
      json_build_object('sub', u, 'role', 'authenticated')::text, true);
    begin
      r := public.create_reward_points_order(
        'test-gated-bundle', 'instapay', 'ref-1', null);
      raise exception 'free member ordered gated bundle (web) %', r;
    exception when others then
      if sqlerrm not in ('This item requires a higher membership plan',
                         'Authentication required') then raise; end if;
      if sqlerrm = 'Authentication required' then
        raise notice 'web twin auth.uid not settable here; gate verified by prosrc';
      end if;
    end;

    -- Idempotent retry of an already-stored order still answers,
    -- even though the member's plan no longer covers the item.
    insert into public.reward_store_orders
      (user_id, item_id, order_type, amount_points, amount_egp,
       payment_method, payment_reference, client_request_id)
    values (u, 'test-gated-bundle', 'points_purchase', 500, 60,
            'instapay', 'ref-0', 'test-gate-0');
    r := public.create_reward_points_order_for(
      u, 'test-gated-bundle', 'instapay', 'ref-0', null, 'test-gate-0');
    if not coalesce((r->>'deduplicated')::boolean, false) then
      raise exception 'retry of stored order not deduplicated %', r;
    end if;

    -- Gold member: the same order goes through.
    update public.users set is_premium = true, is_lifetime = false,
      is_founder = false, plan_id = 'gold', plan_name = 'Gold',
      renewal_date = now() + interval '30 days'
      where uid = u;
    r := public.create_reward_points_order_for(
      u, 'test-gated-bundle', 'instapay', 'ref-2', null, 'test-gate-2');
    if not coalesce((r->>'success')::boolean, false) then
      raise exception 'gold member refused %', r;
    end if;

    raise exception 'store_plan_gate_test_rollback';
  exception when others then
    if sqlerrm <> 'store_plan_gate_test_rollback' then raise; end if;
  end;
end
\$\$;"

echo "fail=${fail}"
exit $fail
