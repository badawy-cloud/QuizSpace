#!/usr/bin/env bash
# Apply the answers cutover (Youssef authorized 31 Dec: half-hour fixes
# + full manager/developer; rollback plan in
# docs/answers-cutover-rollback.md). Verify live, then prove behaviour
# as member/guest/admin in a rolled-back transaction. No secret values
# are ever printed; no member names or answer values either.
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

echo "########## 1. apply 20270101023000 answers cutover"
sqlq "apply" supabase/migrations/20270101023000_answers_cutover.sql 1

echo "########## 2. verify live"
sqlq "verify" "select jsonb_build_object(
 'auth_no_questions_select', not has_column_privilege('authenticated','public.quizzes','questions','select'),
 'anon_no_questions_select', not has_column_privilege('anon','public.quizzes','questions','select'),
 'auth_catalog_select', has_column_privilege('authenticated','public.quizzes','title','select')
   and has_column_privilege('authenticated','public.quizzes','visibility','select')
   and has_column_privilege('authenticated','public.quizzes','cover_url','select'),
 'anon_catalog_select', has_column_privilege('anon','public.quizzes','title','select')
   and has_column_privilege('anon','public.quizzes','visibility','select')
   and has_column_privilege('anon','public.quizzes','cover_url','select'),
 'auth_insert_kept', has_column_privilege('authenticated','public.quizzes','questions','insert'),
 'auth_update_kept', has_column_privilege('authenticated','public.quizzes','questions','update'),
 'cutover_marker', to_regclass('private.quiz_answer_key_cutover') is not null,
 'stored_answer_fields', (select count(*) from public.quizzes q, jsonb_array_elements(q.questions) e
   where e.value ?| array['correctIndex','correct_index','correctAnswer','correct_answer','explanation','answerExplanation','answer_explanation']),
 'questions_total', (select count(*) from public.quizzes q, jsonb_array_elements(q.questions) e),
 'private_keys', (select count(*) from private.quiz_answer_keys),
 'entry_fn', to_regprocedure('public.get_quiz_entry(text)') is not null,
 'mock_subjects_fn', to_regprocedure('public.mock_exam_subjects()') is not null,
 'mock_start_fn', to_regprocedure('public.mock_exam_start(text,integer)') is not null,
 'mock_score_fn', to_regprocedure('public.mock_exam_score(uuid,jsonb)') is not null,
 'read_policy_scoped', exists(select 1 from pg_policies where schemaname='public'
   and tablename='quizzes' and policyname='quizzes_read' and qual like '%quiz_row_visible%')
) as result;"
if ! jq -e '.[0].result | to_entries | all(.value == true or .key == "stored_answer_fields" and .value == 0 or .key == "questions_total" or .key == "private_keys")' /tmp/m.out > /dev/null; then
  echo "VERIFY FAILED"; fail=1
fi

echo "########## 3. behaviour (rolled back)"
sqlq "functional" "do \$\$
declare
  v_a text; v_b text; v_c text; v_admin text; v_name text;
  v_entry jsonb; v_pack jsonb; v_check jsonb; v_submit jsonb; v_review jsonb;
  v_mock jsonb; v_n int; v_public_quiz text;
  v_questions jsonb := '[{\"id\":\"tq1\",\"type\":\"mcq\",\"text\":\"q1\",\"options\":[\"a\",\"b\",\"c\"],\"correctIndex\":1,\"explanation\":\"why\"},{\"id\":\"tq2\",\"type\":\"tf\",\"text\":\"q2\",\"options\":[\"true\",\"false\"],\"correctIndex\":0},{\"id\":\"tq3\",\"type\":\"essay\",\"text\":\"q3\",\"options\":[],\"correctAnswer\":\"model\"}]'::jsonb;
begin
  begin
    select u.uid, u.name into v_a, v_name from public.users u
     where coalesce(u.is_admin,false)=false and coalesce(u.is_suspended,false)=false
       and u.name is not null and btrim(u.name)<>''
     order by u.created_at limit 1;
    select u.uid into v_b from public.users u
     where coalesce(u.is_admin,false)=false and coalesce(u.is_suspended,false)=false
       and u.uid <> v_a and u.name is not null and btrim(u.name)<>''
     order by u.created_at limit 1;
    select u.uid into v_c from public.users u
     where coalesce(u.is_admin,false)=false and coalesce(u.is_suspended,false)=false
       and u.uid not in (v_a, v_b) and u.name is not null and btrim(u.name)<>''
     order by u.created_at limit 1;
    select u.uid into v_admin from public.users u where u.is_admin limit 1;
    select q.id into v_public_quiz from public.quizzes q
     where coalesce(q.distribution_routing,'public')='public' and q.classroom_id is null
       and q.visibility='public' and jsonb_array_length(q.questions) > 0
     order by q.created_at limit 1;
    if v_a is null or v_b is null or v_c is null or v_admin is null or v_public_quiz is null then
      raise exception 'no fixtures';
    end if;

    -- Member A creates a quiz through the direct member path.
    perform set_config('request.jwt.claim.sub', v_a, true);
    perform set_config('request.jwt.claims', json_build_object('sub',v_a,'role','authenticated')::text, true);
    execute 'set local role authenticated';
    insert into public.quizzes(id,title,creator_id,creator_name,questions,distribution_routing)
    values ('test-answers-quiz','t',v_a,v_name,v_questions,'public');
    execute 'reset role';

    -- Stored payload is keyless; the key is private.
    select count(*) into v_n from public.quizzes q, jsonb_array_elements(q.questions) e
     where q.id='test-answers-quiz'
       and e.value ?| array['correctIndex','correctAnswer','explanation'];
    if v_n <> 0 then raise exception 'stored_payload_has_answers %', v_n; end if;
    select count(*) into v_n from private.quiz_answer_keys k
     where k.quiz_id='test-answers-quiz' and k.correct_index is not null;
    if v_n <> 2 then raise exception 'private_keys_missing %', v_n; end if;

    -- Private = a classroom quiz B is not a student of (the only
    -- non-public shape the routing check constraint allows; the guard
    -- trigger rewrites a classroom routing without a classroom back to
    -- public), plus B's own classroom quiz. Server-side inserts.
    insert into public.classrooms(id,name,code,created_by,creator_name)
    values ('test-answers-class2','t','TSTANS2',v_a,v_name);
    insert into public.quizzes(id,title,creator_id,creator_name,questions,distribution_routing,classroom_id)
    values ('test-answers-private','t',v_a,v_name,v_questions,'classroom','test-answers-class2');
    insert into public.classrooms(id,name,code,created_by,creator_name)
    values ('test-answers-class','t','TSTANS1',v_a,v_name);
    insert into public.classroom_students(id,class_id,student_id,student_name)
    values ('test-answers-student','test-answers-class',v_b,'student');
    insert into public.quizzes(id,title,creator_id,creator_name,questions,distribution_routing,classroom_id)
    values ('test-answers-classquiz','t',v_a,v_name,v_questions,'classroom','test-answers-class');

    -- Member B: bulk read refused, catalog read kept.
    perform set_config('request.jwt.claim.sub', v_b, true);
    perform set_config('request.jwt.claims', json_build_object('sub',v_b,'role','authenticated')::text, true);
    execute 'set local role authenticated';
    begin
      perform questions from public.quizzes limit 1;
      raise exception 'bulk_questions_read_accepted';
    exception when insufficient_privilege then null;
    end;
    begin
      perform * from public.quizzes limit 1;
      raise exception 'bulk_star_read_accepted';
    exception when insufficient_privilege then null;
    end;
    select count(*) into v_n from public.quizzes
     where id in ('test-answers-private','test-answers-classquiz');
    if v_n <> 1 then raise exception 'row_visibility_wrong_for_student %', v_n; end if;

    -- Entry keyless, pack keyed (answers once at entry), essay model in pack.
    v_entry := public.get_quiz_entry('test-answers-quiz');
    if v_entry is null or exists(
      select 1 from jsonb_array_elements(v_entry->'questions') e
       where e.value ?| array['correctIndex','correctAnswer','explanation']) then
      raise exception 'entry_not_keyless';
    end if;
    v_pack := public.get_quiz_offline_pack('test-answers-quiz');
    if (v_pack->'questions'->0->>'correctIndex')::int <> 1
       or (v_pack->'questions'->1->>'correctIndex')::int <> 0
       or v_pack->'questions'->2->>'correctAnswer' <> 'model' then
      raise exception 'pack_key_wrong';
    end if;

    -- Private quiz: no entry, no pack for B. Classroom quiz: B is a
    -- student, so entry keyless and pack keyed.
    if public.get_quiz_entry('test-answers-private') is not null
       or public.get_quiz_offline_pack('test-answers-private') is not null then
      raise exception 'private_quiz_leaked';
    end if;
    v_entry := public.get_quiz_entry('test-answers-classquiz');
    if v_entry is null or exists(
      select 1 from jsonb_array_elements(v_entry->'questions') e
       where e.value ? 'correctIndex') then
      raise exception 'classroom_entry_wrong';
    end if;
    v_pack := public.get_quiz_offline_pack('test-answers-classquiz');
    if (v_pack->'questions'->0->>'correctIndex')::int <> 1 then
      raise exception 'classroom_pack_wrong';
    end if;

    -- Real public quiz: entry keyless, pack keyed.
    v_entry := public.get_quiz_entry(v_public_quiz);
    if v_entry is null or exists(
      select 1 from jsonb_array_elements(v_entry->'questions') e
       where e.value ?| array['correctIndex','correctAnswer','explanation']) then
      raise exception 'public_entry_not_keyless';
    end if;
    v_pack := public.get_quiz_offline_pack(v_public_quiz);
    if v_pack is null then raise exception 'public_pack_missing'; end if;

    -- Wrong then right check verdicts with reveal.
    v_check := public.check_quiz_answer('test-answers-quiz', 0, 0, null);
    if (v_check->>'correct')::boolean or (v_check->>'correct_index')::int <> 1 then
      raise exception 'wrong_check_wrong %', v_check;
    end if;
    v_check := public.check_quiz_answer('test-answers-quiz', 0, 1, null);
    if not (v_check->>'correct')::boolean then
      raise exception 'right_check_wrong %', v_check;
    end if;
    v_check := public.check_quiz_answer('test-answers-quiz', 1, 1, null);
    if (v_check->>'correct')::boolean or (v_check->>'correct_index')::int <> 0 then
      raise exception 'tf_check_wrong %', v_check;
    end if;

    -- Submit MCQ+TF+essay; server re-grades.
    v_submit := public.submit_quiz_attempt_v2(
      p_quiz_id := 'test-answers-quiz',
      p_taker_id := v_b,
      p_taker_name := 'student',
      p_answers := '[1,0,null]'::jsonb,
      p_rating := null,
      p_feedback := '',
      p_essay_answers := '{\"2\":\"my essay\"}'::jsonb,
      p_client_attempt_key := 'test-answers-attempt-1');
    if (v_submit->>'score')::int <> 2 then
      raise exception 'submit_score_wrong %', v_submit;
    end if;
    v_review := public.get_quiz_answer_review('test-answers-quiz', v_submit->>'id');
    if jsonb_array_length(coalesce(v_review->'answers','[]'::jsonb)) = 0 then
      raise exception 'review_empty %', v_review;
    end if;

    -- Mock exam server-dealt: subjects, keyless deal, scored review.
    v_mock := public.mock_exam_subjects();
    if (v_mock->>'all_question_count')::int <= 0 then
      raise exception 'mock_subjects_empty';
    end if;
    v_mock := public.mock_exam_start('__all__', 5);
    if jsonb_array_length(v_mock->'questions') <> 5
       or exists(select 1 from jsonb_array_elements(v_mock->'questions') e
                  where e.value ?| array['correctIndex','correct_index','correctAnswer','explanation']) then
      raise exception 'mock_deal_wrong';
    end if;
    v_mock := public.mock_exam_score((v_mock->>'session_id')::uuid, '[null,null,null,null,null]'::jsonb);
    if (v_mock->>'total')::int <> 5
       or (v_mock->'review'->0->>'correct_index') is null then
      raise exception 'mock_score_wrong %', v_mock;
    end if;
    execute 'reset role';

    -- Member C: not a student, classroom quiz invisible and unenterable.
    perform set_config('request.jwt.claim.sub', v_c, true);
    perform set_config('request.jwt.claims', json_build_object('sub',v_c,'role','authenticated')::text, true);
    execute 'set local role authenticated';
    select count(*) into v_n from public.quizzes
     where id in ('test-answers-private','test-answers-classquiz');
    if v_n <> 0 then raise exception 'row_visibility_wrong_for_outsider %', v_n; end if;
    if public.get_quiz_entry('test-answers-classquiz') is not null
       or public.get_quiz_offline_pack('test-answers-classquiz') is not null then
      raise exception 'classroom_quiz_leaked';
    end if;
    execute 'reset role';

    -- Owner edit: change the key, pack follows, stored stays keyless.
    perform set_config('request.jwt.claim.sub', v_a, true);
    perform set_config('request.jwt.claims', json_build_object('sub',v_a,'role','authenticated')::text, true);
    execute 'set local role authenticated';
    update public.quizzes
       set questions = jsonb_set(v_questions, '{0,correctIndex}', '2'::jsonb)
     where id = 'test-answers-quiz';
    v_pack := public.get_quiz_offline_pack('test-answers-quiz');
    if (v_pack->'questions'->0->>'correctIndex')::int <> 2 then
      raise exception 'owner_edit_key_not_followed';
    end if;
    v_entry := public.get_quiz_entry('test-answers-private');
    if (v_entry->'questions'->0->>'correctIndex')::int <> 1 then
      raise exception 'owner_private_entry_wrong';
    end if;
    execute 'reset role';
    select count(*) into v_n from public.quizzes q, jsonb_array_elements(q.questions) e
     where q.id='test-answers-quiz' and e.value ? 'correctIndex';
    if v_n <> 0 then raise exception 'stored_payload_has_answers_after_edit'; end if;

    -- Admin: private quiz entry and owned RPC carry the key.
    perform set_config('request.jwt.claim.sub', v_admin, true);
    perform set_config('request.jwt.claims', json_build_object('sub',v_admin,'role','authenticated')::text, true);
    execute 'set local role authenticated';
    v_entry := public.get_quiz_entry('test-answers-private');
    if (v_entry->'questions'->0->>'correctIndex')::int <> 1 then
      raise exception 'admin_entry_wrong';
    end if;
    v_entry := public.get_owned_quiz_with_answers('test-answers-private');
    if (v_entry->'questions'->0->>'correctIndex')::int <> 1 then
      raise exception 'admin_owned_wrong';
    end if;
    select count(*) into v_n from public.quizzes where id='test-answers-private';
    if v_n <> 1 then raise exception 'admin_row_visibility_wrong'; end if;
    execute 'reset role';

    -- Guest: public entry keyless, classroom/private refused, column refused.
    perform set_config('request.jwt.claim.sub', '', true);
    perform set_config('request.jwt.claims', json_build_object('role','anon')::text, true);
    execute 'set local role anon';
    v_entry := public.get_quiz_entry(v_public_quiz);
    if v_entry is null or exists(
      select 1 from jsonb_array_elements(v_entry->'questions') e
       where e.value ?| array['correctIndex','correctAnswer','explanation']) then
      raise exception 'guest_entry_wrong';
    end if;
    if public.get_quiz_entry('test-answers-classquiz') is not null
       or public.get_quiz_entry('test-answers-private') is not null then
      raise exception 'guest_leaked';
    end if;
    begin
      perform questions from public.quizzes limit 1;
      raise exception 'guest_bulk_read_accepted';
    exception when insufficient_privilege then null;
    end;
    select count(*) into v_n from public.quizzes where visibility='public';
    if v_n = 0 then raise exception 'guest_catalog_empty'; end if;
    execute 'reset role';

    raise exception 'answers_cutover_test_rollback';
  exception when others then
    if sqlerrm <> 'answers_cutover_test_rollback' then raise; end if;
  end;
end
\$\$;"

echo "fail=${fail}"
exit $fail
