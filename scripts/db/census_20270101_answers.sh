#!/usr/bin/env bash
# Read-only census before the answers cutover (Youssef authorized 31 Dec:
# half-hour fixes + full manager/developer). Counts and privilege flags
# only: no member names, emails, question text or answer values.
set -uo pipefail
ref=eqfrxrsstatryaetgerw
api="https://api.supabase.com/v1/projects/${ref}"
fail=0
sqlq() {
  local label="$1" src="$2" code
  printf '%s' "$src" | jq -Rs '{query: .}' > /tmp/body.json
  code=$(curl -sS -o /tmp/m.out -w '%{http_code}' -X POST "${api}/database/query" \
    -H "Authorization: Bearer ${SUPABASE_ACCESS_TOKEN}" -H 'Content-Type: application/json' \
    --data @/tmp/body.json)
  echo "CENSUS HTTP ${code}  ${label}"
  head -c 4000 /tmp/m.out; echo
  case "$code" in 2*) ;; *) fail=1 ;; esac
}

sqlq "surface" "select jsonb_build_object(
 'quizzes_total',(select count(*) from public.quizzes),
 'auth_table_select',has_table_privilege('authenticated','public.quizzes','select'),
 'auth_questions_select',has_column_privilege('authenticated','public.quizzes','questions','select'),
 'auth_questions_insert',has_column_privilege('authenticated','public.quizzes','questions','insert'),
 'auth_questions_update',has_column_privilege('authenticated','public.quizzes','questions','update'),
 'anon_table_select',has_table_privilege('anon','public.quizzes','select'),
 'anon_questions_select',has_column_privilege('anon','public.quizzes','questions','select'),
 'anon_visibility_select',has_column_privilege('anon','public.quizzes','visibility','select'),
 'anon_cover_select',has_column_privilege('anon','public.quizzes','cover_url','select'),
 'auth_visibility_select',has_column_privilege('authenticated','public.quizzes','visibility','select'),
 'auth_cover_select',has_column_privilege('authenticated','public.quizzes','cover_url','select'),
 'cutover_marker',to_regclass('private.quiz_answer_key_cutover') is not null,
 'private_keys',(select count(*) from private.quiz_answer_keys),
 'admins',(select count(*) from public.users where is_admin),
 'classrooms',(select count(*) from public.classrooms),
 'classroom_students',(select count(*) from public.classroom_students)
) as result;"

sqlq "stored answers" "select
 (select count(*) from public.quizzes q, jsonb_array_elements(q.questions) e
   where e.value ?| array['correctIndex','correct_index','correctAnswer','correct_answer','explanation','answerExplanation','answer_explanation']) as stored_answer_fields,
 (select count(distinct q.id) from public.quizzes q, jsonb_array_elements(q.questions) e
   where e.value ?| array['correctIndex','correct_index','correctAnswer','correct_answer','explanation']) as quizzes_with_stored_answers,
 (select count(*) from public.quizzes q, jsonb_array_elements(q.questions) e) as questions_total,
 (select count(*) from public.quizzes q, jsonb_array_elements(q.questions) e
   where not ((e.value) ? '_quizId')) as questions_missing_stamp;"

sqlq "routing" "select coalesce(distribution_routing,'(null)') as routing, visibility,
 (classroom_id is not null) as has_classroom, count(*) as n
 from public.quizzes group by 1,2,3 order by n desc;"

sqlq "question types and keys" "select coalesce(nullif(lower(e.value->>'type'),''),'mcq') as qtype, count(*) as n,
 count(*) filter (where k.question_id is null) as no_key_row,
 count(*) filter (where k.correct_index is null and coalesce(k.correct_answer,'')='') as key_empty
 from public.quizzes q cross join lateral jsonb_array_elements(q.questions) e(value)
 left join private.quiz_answer_keys k on k.quiz_id=q.id and k.question_id=(e.value->>'id')
 group by 1 order by n desc;"

sqlq "policies quizzes" "select policyname,cmd,roles::text as roles,qual,with_check from pg_policies
 where schemaname='public' and tablename='quizzes';"

sqlq "functions" "select p.proname, pg_get_function_identity_arguments(p.oid) as args,
 has_function_privilege('anon',p.oid,'execute') as anon_exec,
 has_function_privilege('authenticated',p.oid,'execute') as auth_exec,
 has_function_privilege('service_role',p.oid,'execute') as svc_exec
 from pg_proc p join pg_namespace n on n.oid=p.pronamespace
 where n.nspname='public' and p.proname in
 ('get_quiz_play','get_quiz_offline_pack','get_owned_quiz_with_answers','check_quiz_answer',
  'check_guest_quiz_answer','prime_quiz_answers','submit_quiz_attempt_v2','submit_guest_quiz_attempt_v2',
  'get_quiz_answer_review','get_guest_quiz_answer_review','current_user_is_admin','is_current_user_suspended',
  'get_quiz_entry','build_mock_exam','submit_mock_exam')
 order by p.proname,args;"

sqlq "answer-ish tables" "select table_schema,table_name,
 has_table_privilege('authenticated',table_schema||'.'||table_name,'select') as auth_select,
 has_table_privilege('anon',table_schema||'.'||table_name,'select') as anon_select
 from information_schema.tables
 where table_schema in ('public','private') and table_type='BASE TABLE'
   and (table_name like '%answer%' or table_name like '%question%' or table_name like '%daily%' or table_name like '%error_bank%')
 order by 1,2;"

sqlq "columns with answer in name" "select table_schema,table_name,column_name,
 has_column_privilege('authenticated',table_schema||'.'||table_name,column_name,'select') as auth_select
 from information_schema.columns
 where table_schema in ('public','private')
   and (column_name like '%correct%' or column_name like '%answer%')
 order by 1,2,3;"

sqlq "views over quizzes" "select viewname from pg_views where schemaname='public' and definition ilike '%quizzes%';"

sqlq "mock pool shape" "select coalesce(nullif(category,''),'(empty)') as category, count(*) as quizzes,
 sum(coalesce(question_count,0)) as questions
 from public.quizzes where visibility='public' and coalesce(distribution_routing,'public')='public'
   and classroom_id is null group by 1 order by quizzes desc limit 15;"

sqlq "classroom quiz membership" "select count(*) as classroom_quizzes,
 count(*) filter (where exists(select 1 from public.classroom_students s
   where s.class_id=q.classroom_id and s.student_id=q.creator_id)) as creator_is_student,
 (select count(distinct student_id) from public.classroom_students) as distinct_students
 from public.quizzes q where q.classroom_id is not null;"

sqlq "policy permissive" "select pol.polname, pol.polpermissive, pol.polcmd
 from pg_policy pol join pg_class c on c.oid=pol.polrelid
 join pg_namespace n on n.oid=c.relnamespace
 where n.nspname='public' and c.relname='quizzes';"

sqlq "misc grants" "select jsonb_build_object(
 'auth_delete',has_table_privilege('authenticated','public.quizzes','delete'),
 'auth_insert_table',has_table_privilege('authenticated','public.quizzes','insert'),
 'auth_update_table',has_table_privilege('authenticated','public.quizzes','update'),
 'private_schema_usage_auth',has_schema_privilege('authenticated','private','usage'),
 'private_schema_usage_anon',has_schema_privilege('anon','private','usage'),
 'mock_start_for',to_regprocedure('public.mock_exam_start_for(text,text,integer)') is not null,
 'mock_score_for',to_regprocedure('public.mock_exam_score_for(text,uuid,jsonb)') is not null,
 'questions_missing_id',(select count(*) from public.quizzes q,jsonb_array_elements(q.questions) e where coalesce(e.value->>'id','')=''),
 'dup_question_ids',(select count(*) from (select q.id,e.value->>'id' qid from public.quizzes q,jsonb_array_elements(q.questions) e group by 1,2 having count(*)>1) d)
) as result;"

sqlq "function stored-answer reads" "select p.proname,
 (p.prosrc like '%correctIndex%') as mentions_correct_index,
 (p.prosrc like '%quiz_answer_keys%') as uses_private_keys,
 (p.prosrc like '%answerExplanation%') as mentions_answer_explanation
 from pg_proc p join pg_namespace n on n.oid=p.pronamespace
 where n.nspname in ('public','private')
   and (p.proname like '%quiz%' or p.proname like '%mock%' or p.proname like '%essay%')
 order by p.proname;"

echo "fail=${fail}"
exit $fail
