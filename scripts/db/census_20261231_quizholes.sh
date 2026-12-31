#!/usr/bin/env bash
# One-off read-only census (Youssef authorized 31 Dec: half-hour fixes +
# 22:14 full manager/developer): live definitions of the quiz solve/submit
# RPCs before hardening them, so fixes are based on live defs, not repo.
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

sqlq "fn inventory" "select p.proname, pg_get_function_identity_arguments(p.oid) as args,
  p.prosecdef as definer, length(p.prosrc) as src_len, md5(p.prosrc) as src_md5,
  has_function_privilege('anon', p.oid, 'execute') as anon_exec,
  has_function_privilege('authenticated', p.oid, 'execute') as auth_exec,
  has_function_privilege('service_role', p.oid, 'execute') as svc_exec
 from pg_proc p join pg_namespace n on n.oid=p.pronamespace
 where n.nspname='public' and p.proname in
 ('get_quiz_offline_pack','grade_quiz_essay_attempt','grade_quiz_essay_attempt_for',
  'check_quiz_answer','check_guest_quiz_answer','prime_quiz_answers',
  'submit_quiz_attempt_v2','submit_guest_quiz_attempt_v2',
  'get_public_completions_by_quiz','get_public_completions_by_user',
  'get_public_recent_completions','get_public_best_score','current_user_is_admin')
 order by 1,2;"

sqlq "quizzes columns" "select column_name, data_type from information_schema.columns
 where table_schema='public' and table_name='quizzes'
   and column_name in ('id','creator_id','visibility','distribution_routing','classroom_id','essay_grading_mode')
 order by 1;"

sqlq "quiz shape counts" "select count(*) as quizzes_total,
 count(*) filter (where coalesce(distribution_routing,'public')<>'public') as nonpublic_routing,
 count(*) filter (where classroom_id is not null) as classroom_quizzes,
 count(*) filter (where visibility='unlisted') as unlisted,
 count(*) filter (where id like 'daily-%') as daily_rows
 from public.quizzes;"

sqlq "submit volume sanity" "select
 (select coalesce(max(n),0) from (select count(*) n from public.completions where created_at>now()-interval '1 hour' group by taker_id) s) as max_member_submits_last_hour,
 (select coalesce(max(n),0) from (select count(*) n from public.guest_quiz_attempts where created_at>now()-interval '1 hour' group by guest_id) s) as max_guest_submits_last_hour,
 (select count(*) from public.completions where review_status='pending_creator_review') as pending_essay_member,
 (select count(*) from public.guest_quiz_attempts where review_status='pending_creator_review') as pending_essay_guest,
 (select coalesce(max(char_length(coalesce(essay_answers::text,''))),0) from public.completions) as max_essay_json_chars;"

for fn in get_quiz_offline_pack grade_quiz_essay_attempt check_quiz_answer prime_quiz_answers submit_quiz_attempt_v2 submit_guest_quiz_attempt_v2 get_public_completions_by_quiz get_public_completions_by_user get_public_recent_completions get_public_best_score; do
  sqlq "def ${fn}" "select pg_get_functiondef(p.oid) as def from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='public' and p.proname='${fn}';"
done

echo "fail=${fail}"
exit $fail
