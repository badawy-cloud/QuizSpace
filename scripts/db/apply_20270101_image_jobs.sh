#!/usr/bin/env bash
# One-off (Youssef: manager/developer, 31 Dec 22:14): apply the Cosmo
# image-job ownership table via the Supabase Management API using the repo
# SUPABASE_ACCESS_TOKEN secret, verify live, prove behaviour in a
# rolled-back transaction. No secret values printed.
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

echo "########## 1. apply 20270101030000"
sqlq "apply" supabase/migrations/20270101030000_cosmo_image_job_ownership.sql 1

echo "########## 2. verify live"
sqlq "verify" "select jsonb_build_object(
 'table_rls', (select relrowsecurity from pg_class where oid = 'public.cosmo_image_jobs'::regclass),
 'no_policies', (select count(*) = 0 from pg_policies where schemaname = 'public' and tablename = 'cosmo_image_jobs'),
 'anon_no_select', not has_table_privilege('anon','public.cosmo_image_jobs','select'),
 'anon_no_insert', not has_table_privilege('anon','public.cosmo_image_jobs','insert'),
 'auth_no_select', not has_table_privilege('authenticated','public.cosmo_image_jobs','select'),
 'auth_no_insert', not has_table_privilege('authenticated','public.cosmo_image_jobs','insert'),
 'auth_no_update', not has_table_privilege('authenticated','public.cosmo_image_jobs','update'),
 'auth_no_delete', not has_table_privilege('authenticated','public.cosmo_image_jobs','delete'),
 'svc_select', has_table_privilege('service_role','public.cosmo_image_jobs','select'),
 'svc_insert', has_table_privilege('service_role','public.cosmo_image_jobs','insert'),
 'svc_delete', has_table_privilege('service_role','public.cosmo_image_jobs','delete')
) as result;"
if ! jq -e '.[0].result | to_entries | all(.value == true)' /tmp/m.out > /dev/null; then
  echo "VERIFY FAILED"; fail=1
fi

echo "########## 3. behaviour (rolled back)"
sqlq "functional" "begin;
do \$\$
declare
  v_owner text;
begin
  insert into public.cosmo_image_jobs (job_id, user_id, key_index)
  values ('verify-job-0001', 'verify-owner-a', 2);
  select user_id into v_owner from public.cosmo_image_jobs where job_id = 'verify-job-0001';
  if v_owner <> 'verify-owner-a' then raise exception 'owner lookup failed: %', v_owner; end if;
  begin
    insert into public.cosmo_image_jobs (job_id, user_id, key_index)
    values ('verify-job-0001', 'verify-owner-b', 1);
    raise exception 'duplicate job_id must be refused (second claimant)';
  exception when unique_violation then null;
  end;
  raise notice 'cosmo_image_jobs behaviour ok';
end
\$\$;
rollback;"

echo "fail=${fail}"
exit "${fail}"
