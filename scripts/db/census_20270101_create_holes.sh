#!/usr/bin/env bash
# One-off read-only census (Youssef authorized 31 Dec: half-hour fixes +
# 22:14 full manager/developer): live grants/policies/shape before closing
# create-flow holes (direct extraction_jobs writes, quiz insert spoofing).
# No writes. No secret values printed.
set -uo pipefail
ref=eqfrxrsstatryaetgerw
api="https://api.supabase.com/v1/projects/${ref}"
fail=0
sqlq() {
  local label="$1" q="$2" code
  printf '%s' "$q" | jq -Rs '{query: .}' > /tmp/body.json
  code=$(curl -sS -o /tmp/m.out -w '%{http_code}' -X POST "${api}/database/query" \
    -H "Authorization: Bearer ${SUPABASE_ACCESS_TOKEN}" -H 'Content-Type: application/json' \
    --data @/tmp/body.json)
  echo "CENSUS HTTP ${code} ${label}"
  cat /tmp/m.out; echo
  case "$code" in 2*) ;; *) fail=1 ;; esac
}

sqlq "table grants extraction+quizzes" "select table_name, grantee, privilege_type
 from information_schema.role_table_grants
 where table_schema='public' and table_name in ('extraction_jobs','extraction_job_chunks','quizzes')
   and grantee in ('anon','authenticated','service_role')
 order by 1,2,3;"

sqlq "column grants quizzes questions" "select table_name, column_name, grantee, privilege_type
 from information_schema.role_column_grants
 where table_schema='public' and table_name='quizzes' and grantee in ('anon','authenticated')
 order by 2,3,4;"

sqlq "policies" "select tablename, policyname, cmd, roles::text as roles,
  coalesce(qual,'') as qual, coalesce(with_check,'') as with_check
 from pg_policies
 where schemaname='public' and tablename in ('extraction_jobs','extraction_job_chunks','quizzes')
 order by 1,3,2;"

sqlq "quizzes columns" "select column_name, data_type, coalesce(column_default,'') as dflt, is_nullable
 from information_schema.columns
 where table_schema='public' and table_name='quizzes' order by ordinal_position;"

sqlq "users badge columns" "select column_name, data_type from information_schema.columns
 where table_schema='public' and table_name='users'
   and column_name in ('uid','name','badge_tier','badge_color','name_color','is_premium','is_admin','plan_name','verification_badge')
 order by 1;"

sqlq "classroom shape" "select table_name, column_name, data_type from information_schema.columns
 where table_schema='public' and table_name in ('classrooms','classroom_students')
 order by 1, ordinal_position;"

sqlq "quizzes triggers" "select t.tgname, p.proname, t.tgenabled
 from pg_trigger t join pg_class c on c.oid=t.tgrelid
 join pg_namespace n on n.oid=c.relnamespace
 join pg_proc p on p.oid=t.tgfoid
 where n.nspname='public' and c.relname='quizzes' and not t.tgisinternal
 order by 1;"

sqlq "creator reward def" "select pg_get_functiondef(p.oid) as def from pg_proc p
 join pg_namespace n on n.oid=p.pronamespace
 where n.nspname='public' and p.proname='award_quiz_creator_reward';"

sqlq "creation volume" "select
 (select count(*) from public.quizzes) as quizzes_total,
 (select coalesce(max(n),0) from (select count(*) n from public.quizzes group by creator_id, created_at::date) s) as max_quizzes_per_creator_day,
 (select coalesce(max(n),0) from (select count(*) n from public.reward_points_ledger where event_type='quiz_creation' group by user_id, created_at::date) s) as max_creator_rewards_per_day,
 (select count(*) from public.reward_points_ledger where event_type='quiz_creation' and created_at > now()-interval '7 days') as creator_rewards_7d,
 (select count(*) from public.quizzes where classroom_id is not null) as classroom_quizzes,
 (select count(*) from public.quizzes q where q.classroom_id is not null
   and not exists (select 1 from public.classrooms c where c.id=q.classroom_id and c.created_by=q.creator_id)
   and not exists (select 1 from public.classroom_students cs where cs.class_id=q.classroom_id and cs.student_id=q.creator_id)) as classroom_quizzes_creator_not_member,
 (select count(*) from public.quizzes where coalesce(total_plays,0)<0 or coalesce(avg_rating,0)<0 or coalesce(avg_rating,0)>5) as bad_stats_rows;"

sqlq "extraction jobs shape" "select
 (select count(*) from public.extraction_jobs) as jobs_total,
 (select count(*) from public.extraction_jobs where status='pending') as pending,
 (select count(*) from public.extraction_jobs where idempotency_key like 'cosmo-quiz:%') as cosmo_key_jobs,
 (select count(*) from public.extraction_job_chunks) as chunks_total,
 (select string_agg(distinct coalesce(origin,'null'), ',') from public.extraction_jobs) as origins;"

sqlq "answer key surface" "select
 has_table_privilege('authenticated','public.quizzes','select') as auth_table_select,
 has_column_privilege('authenticated','public.quizzes','questions','select') as auth_questions_select,
 has_column_privilege('anon','public.quizzes','questions','select') as anon_questions_select,
 (select count(*) from public.quizzes where questions is not null and jsonb_array_length(questions)>0) as quizzes_with_questions;"

echo "fail=${fail}"
exit $fail
