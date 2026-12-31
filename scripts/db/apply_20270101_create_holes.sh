#!/usr/bin/env bash
# One-off (Youssef authorized 31 Dec: half-hour fixes + 22:14 full
# manager/developer): apply create-holes hardening, verify live, prove
# behaviour in a rolled-back transaction. No secret values printed.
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

echo "########## 1. apply 20270101010000"
sqlq "apply" supabase/migrations/20270101010000_create_holes_hardening.sql 1

echo "########## 2. verify live"
sqlq "verify" "select jsonb_build_object(
 'auth_no_insert_jobs', not has_table_privilege('authenticated','public.extraction_jobs','insert'),
 'auth_no_update_jobs', not has_table_privilege('authenticated','public.extraction_jobs','update'),
 'auth_no_insert_chunks', not has_table_privilege('authenticated','public.extraction_job_chunks','insert'),
 'auth_no_update_chunks', not has_table_privilege('authenticated','public.extraction_job_chunks','update'),
 'auth_select_jobs_kept', has_table_privilege('authenticated','public.extraction_jobs','select'),
 'svc_insert_jobs', has_table_privilege('service_role','public.extraction_jobs','insert'),
 'job_write_policies_gone', not exists(select 1 from pg_policies where schemaname='public'
    and tablename in ('extraction_jobs','extraction_job_chunks') and cmd in ('INSERT','UPDATE')),
 'guard_insert_trigger', exists(select 1 from pg_trigger t join pg_class c on c.oid=t.tgrelid
    where c.relname='quizzes' and t.tgname='quizzes_guard_insert' and not t.tgisinternal),
 'guard_update_trigger', exists(select 1 from pg_trigger t join pg_class c on c.oid=t.tgrelid
    where c.relname='quizzes' and t.tgname='quizzes_guard_update' and not t.tgisinternal),
 'reward_cap_present', exists(select 1 from pg_proc p join pg_namespace n on n.oid=p.pronamespace
    where n.nspname='public' and p.proname='award_quiz_creator_reward'
      and p.prosrc like '%Africa/Cairo%' and p.prosrc like '%>= 10%'),
 'auth_questions_select', has_column_privilege('authenticated','public.quizzes','questions','select'),
 'anon_questions_select', has_column_privilege('anon','public.quizzes','questions','select')
) as result;"
if ! jq -e '.[0].result | to_entries | all(.value == true or .key == "anon_questions_select")' /tmp/m.out > /dev/null; then
  echo "VERIFY FAILED"; fail=1
fi

echo "########## 3. behaviour (rolled back)"
sqlq "functional" "do \$\$
declare
  v_member text; v_name text; v_other text;
  v_own_class text := 'test-create-own-class';
  v_other_class text := 'test-create-other-class';
  v_row record; v_before int; v_after int; i int;
begin
  begin
    select u.uid, u.name into v_member, v_name from public.users u
     where coalesce(u.is_admin,false)=false and coalesce(u.is_premium,false)=false
       and coalesce(u.is_suspended,false)=false and u.name is not null and btrim(u.name)<>''
     order by u.created_at limit 1;
    select u.uid into v_other from public.users u
     where u.uid <> v_member order by u.created_at limit 1;
    if v_member is null or v_other is null then raise exception 'no fixtures'; end if;

    insert into public.classrooms(id,name,code,created_by,creator_name)
    values (v_own_class,'t','TSTOWN1',v_member,v_name),
           (v_other_class,'t','TSTOTH1',v_other,'other');

    -- Direct member path (PostgREST shape): role + JWT claims.
    perform set_config('request.jwt.claim.sub', v_member, true);
    perform set_config('request.jwt.claims', json_build_object('sub',v_member,'role','authenticated')::text, true);
    execute 'set local role authenticated';

    -- Legit insert with spoofed stats/badge/name: forced to server values.
    insert into public.quizzes(id,title,creator_id,creator_name,creator_badge_tier,creator_badge_color,
      creator_name_color,total_plays,avg_rating,ratings_count,questions,distribution_routing)
    values ('test-create-legit','t',v_member,'SPOOFED NAME','diamond','gold','rainbow',9999,5,777,
      '[{\"question\":\"q\",\"options\":[\"a\",\"b\"],\"correctAnswer\":0}]'::jsonb,'public');
    select * into v_row from public.quizzes where id='test-create-legit';
    if v_row.total_plays<>0 or v_row.avg_rating<>0 or v_row.ratings_count<>0
       or v_row.creator_badge_tier<>'none' or v_row.creator_name<>v_name
       or v_row.question_count<>1 then
      raise exception 'spoof_not_forced %', row_to_json(v_row);
    end if;

    -- Other classroom refused; own classroom accepted.
    begin
      insert into public.quizzes(id,title,creator_id,questions,classroom_id,distribution_routing)
      values ('test-create-other','t',v_member,'[]'::jsonb,v_other_class,'classroom');
      raise exception 'other_classroom_accepted';
    exception when others then
      if sqlerrm <> 'classroom_not_yours' then raise; end if;
    end;
    insert into public.quizzes(id,title,creator_id,questions,classroom_id,distribution_routing)
    values ('test-create-own','t',v_member,'[]'::jsonb,v_own_class,'public');
    select * into v_row from public.quizzes where id='test-create-own';
    if v_row.distribution_routing<>'classroom' then raise exception 'own_classroom_routing %', v_row.distribution_routing; end if;

    -- Owner update cannot spoof stats/badge either.
    update public.quizzes set total_plays=4242, avg_rating=5, creator_badge_tier='diamond'
     where id='test-create-legit';
    select * into v_row from public.quizzes where id='test-create-legit';
    if v_row.total_plays<>0 or v_row.creator_badge_tier<>'none' then
      raise exception 'update_spoof_accepted %', row_to_json(v_row);
    end if;

    -- Direct extraction writes refused at the grant.
    begin
      insert into public.extraction_jobs(user_id,idempotency_key,file_storage_path,file_mime_type)
      values (v_member,'cosmo-quiz:spoof:1',v_member||'/x/y.pdf','application/pdf');
      raise exception 'direct_job_insert_accepted';
    exception when insufficient_privilege then null;
    end;
    begin
      update public.extraction_jobs set status='pending' where user_id=v_member;
      raise exception 'direct_job_update_accepted';
    exception when insufficient_privilege then null;
    end;
    begin
      insert into public.extraction_job_chunks(parent_job_id,chunk_index)
      values (gen_random_uuid(),0);
      raise exception 'direct_chunk_insert_accepted';
    exception when insufficient_privilege then null;
    end;

    execute 'reset role';

    -- Reward cap: 12 more creations today mint at most up to 10 total.
    select count(*) into v_before from public.reward_points_ledger
     where user_id=v_member and event_type='quiz_creation'
       and (created_at at time zone 'Africa/Cairo')::date=(now() at time zone 'Africa/Cairo')::date;
    for i in 1..12 loop
      insert into public.quizzes(id,title,creator_id,questions)
      values ('test-create-cap-'||i,'t',v_member,'[]'::jsonb);
    end loop;
    select count(*) into v_after from public.reward_points_ledger
     where user_id=v_member and event_type='quiz_creation'
       and (created_at at time zone 'Africa/Cairo')::date=(now() at time zone 'Africa/Cairo')::date;
    if v_after > greatest(v_before,10) then
      raise exception 'reward_cap_broken before=% after=%', v_before, v_after;
    end if;

    raise exception 'create_holes_test_rollback';
  exception when others then
    if sqlerrm <> 'create_holes_test_rollback' then raise; end if;
  end;
end
\$\$;"

echo "fail=${fail}"
exit $fail
