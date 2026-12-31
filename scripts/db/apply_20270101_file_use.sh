#!/usr/bin/env bash
# One-off (Youssef authorised 31 Dec: half-hour fixes + 22:14 full
# manager/developer): apply the file-use ledger, verify live, prove the
# counting in a rolled-back transaction. No secret values printed.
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

echo "########## 1. apply 20270101020000"
sqlq "apply" supabase/migrations/20270101020000_file_use_reservations.sql 1

echo "########## 2. verify live"
sqlq "verify" "select jsonb_build_object(
 'table_rls', (select relrowsecurity from pg_class where oid = 'public.file_use_reservations'::regclass),
 'anon_no_table', not has_table_privilege('anon','public.file_use_reservations','select'),
 'auth_no_table', not has_table_privilege('authenticated','public.file_use_reservations','insert'),
 'svc_table', has_table_privilege('service_role','public.file_use_reservations','insert'),
 'anon_no_reserve', not has_function_privilege('anon','public.reserve_file_use(text,text,text,integer,integer)','execute'),
 'auth_no_reserve', not has_function_privilege('authenticated','public.reserve_file_use(text,text,text,integer,integer)','execute'),
 'svc_reserve', has_function_privilege('service_role','public.reserve_file_use(text,text,text,integer,integer)','execute'),
 'svc_refund', has_function_privilege('service_role','public.refund_file_use(text,text)','execute')
) as result;"
if ! jq -e '.[0].result | to_entries | all(.value == true)' /tmp/m.out > /dev/null; then
  echo "VERIFY FAILED"; fail=1
fi

echo "########## 3. behaviour (rolled back)"
sqlq "functional" "begin;
do \$\$
declare
  v jsonb;
  v_user text := 'paywall-verify-temp-user';
begin
  delete from public.file_use_reservations where user_id = v_user;
  v := public.reserve_file_use(v_user, 'verify-key-0001', 'extraction_job', 3);
  if not (v->>'ok')::boolean or (v->>'used')::int <> 1 then raise exception 'first reserve failed: %', v; end if;
  v := public.reserve_file_use(v_user, 'verify-key-0001', 'extraction_job', 3);
  if not (v->>'ok')::boolean or not (v->>'already')::boolean or (v->>'used')::int <> 1 then
    raise exception 'same key must count once: %', v;
  end if;
  v := public.reserve_file_use(v_user, 'verify-key-0002', 'generate_file', 3);
  if not (v->>'ok')::boolean then raise exception 'second reserve failed: %', v; end if;
  v := public.reserve_file_use(v_user, 'verify-key-0003', 'generate_file', 3);
  if not (v->>'ok')::boolean or (v->>'used')::int <> 3 then raise exception 'third reserve failed: %', v; end if;
  v := public.reserve_file_use(v_user, 'verify-key-0004', 'extraction_job', 3);
  if (v->>'ok')::boolean or v->>'code' <> 'file_use_daily_limit' then
    raise exception 'fourth use must be refused at the free limit: %', v;
  end if;
  if not public.refund_file_use(v_user, 'verify-key-0003') then raise exception 'refund failed'; end if;
  v := public.reserve_file_use(v_user, 'verify-key-0004', 'extraction_job', 3);
  if not (v->>'ok')::boolean then raise exception 'reserve after refund failed: %', v; end if;
  -- Sub-steps ride the same reservation, bounded: two claims pass at max 2,
  -- the third is refused, and none of them counts a new file use.
  v := public.reserve_file_use(v_user, 'verify-key-0004', 'cosmo_ocr', 3, 2);
  if not (v->>'ok')::boolean or (v->>'used')::int <> 3 then raise exception 'substep 1 failed: %', v; end if;
  v := public.reserve_file_use(v_user, 'verify-key-0004', 'cosmo_ocr', 3, 2);
  if not (v->>'ok')::boolean then raise exception 'substep 2 failed: %', v; end if;
  v := public.reserve_file_use(v_user, 'verify-key-0004', 'cosmo_ocr', 3, 2);
  if (v->>'ok')::boolean or v->>'code' <> 'file_use_substeps_exceeded' then
    raise exception 'substep cap must refuse: %', v;
  end if;
  raise notice 'file-use ledger behaviour ok';
end
\$\$;
rollback;"

echo "fail=${fail}"
exit "${fail}"
