#!/usr/bin/env bash
# One-off (Youssef authorized 31 Dec: half-hour fixes + 22:14 full
# manager/developer): apply quiz solve/submit hardening migration via
# Supabase Management API, verify guards live, prove behaviour in a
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

echo "########## 1. apply 20261231235500"
sqlq "apply" supabase/migrations/20261231235500_quiz_solve_submit_hardening.sql 1

echo "########## 2. verify guards present live"
sqlq "verify objects" "select jsonb_build_object(
 'pack_exists_actor_guard', exists(select 1 from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='public' and p.proname='get_quiz_offline_pack' and p.prosrc like '%actor_not_allowed%' and p.prosrc like '%service_role%'),
 'pack_auth_exec', has_function_privilege('authenticated','public.get_quiz_offline_pack(text,text)','execute'),
 'pack_anon_no_exec', not has_function_privilege('anon','public.get_quiz_offline_pack(text,text)','execute'),
 'grade_pending_guard', exists(select 1 from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='public' and p.proname='grade_quiz_essay_attempt' and p.prosrc like '%pending_creator_review%' and p.prosrc like '%cannot_grade_own_attempt%' and p.prosrc like '%essay_xp_credited%'),
 'check_classroom_guard', exists(select 1 from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='public' and p.proname='check_quiz_answer' and p.prosrc like '%classroom_students%'),
 'prime_classroom_guard', exists(select 1 from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='public' and p.proname='prime_quiz_answers' and p.prosrc like '%classroom_students%'),
 'submit_guard_rate_cap', exists(select 1 from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='public' and p.proname='submit_quiz_attempt_v2' and p.prosrc like '%classroom_students%' and p.prosrc like '%60000%' and p.prosrc like '%>= 60%'),
 'guest_submit_guard_rate_cap', exists(select 1 from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='public' and p.proname='submit_guest_quiz_attempt_v2' and p.prosrc like '%classroom_id IS NULL%' and p.prosrc like '%60000%' and p.prosrc like '%>= 20%'),
 'by_quiz_public_only', exists(select 1 from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='public' and p.proname='get_public_completions_by_quiz' and p.prosrc like '%visibility%'),
 'by_user_public_only', exists(select 1 from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='public' and p.proname='get_public_completions_by_user' and p.prosrc like '%visibility%'),
 'recent_public_only', exists(select 1 from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='public' and p.proname='get_public_recent_completions' and p.prosrc like '%visibility%'),
 'best_public_only', exists(select 1 from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='public' and p.proname='get_public_best_score' and p.prosrc like '%visibility%')
) as result;"
if ! jq -e '.[0].result | to_entries | all(.value == true)' /tmp/m.out > /dev/null; then
  echo "VERIFY OBJECTS FAILED"; fail=1
fi

echo "########## 3. behaviour (rolled back)"
sqlq "functional" "do \$\$
declare
  v_pub text; v_pub_creator text; v_class text; v_member text; v_name text;
  r jsonb; v_id text; v_score int; v_answers jsonb;
begin
  begin
    select q.id, q.creator_id into v_pub, v_pub_creator from public.quizzes q
     where coalesce(q.distribution_routing,'public')='public' and q.classroom_id is null
       and jsonb_array_length(coalesce(q.questions,v_answers)) > 0
       and coalesce(q.questions->0->>'type','mcq') <> 'essay'
       and exists (select 1 from public.users cu where cu.uid::text = q.creator_id
                    and coalesce(cu.is_admin,false) = false)
     order by q.created_at limit 1;
    select q.id into v_class from public.quizzes q
     where q.classroom_id is not null or coalesce(q.distribution_routing,'public')<>'public'
     order by q.created_at limit 1;
    select u.uid::text, 'tester' into v_member, v_name
      from public.users u
     where u.uid::text <> v_pub_creator
       and not exists (select 1 from private.quiz_answer_checks ac
                        where ac.actor_uid = u.uid::text and ac.quiz_id = v_pub)
       and not exists (select 1 from public.classroom_students cs
                        join public.quizzes q on q.classroom_id = cs.class_id
                       where q.id = v_class and cs.student_id = u.uid::text)
     order by u.created_at limit 1;
    if v_pub is null or v_member is null then raise exception 'no test fixtures'; end if;
    select coalesce(jsonb_agg(0),v_answers) into v_answers
      from public.quizzes q, jsonb_array_elements(coalesce(q.questions,v_answers)) where q.id=v_pub;

    perform set_config('request.jwt.claim.sub', v_member, true);
    perform set_config('request.jwt.claims', json_build_object('sub', v_member, 'role', 'authenticated')::text, true);

    -- H1: impersonating the creator through the offline pack is refused.
    begin
      r := public.get_quiz_offline_pack(v_pub, v_pub_creator);
      raise exception 'pack_impersonation_accepted';
    exception when others then
      if sqlerrm <> 'actor_not_allowed' then raise; end if;
    end;
    -- Own session on a public quiz still gets the pack.
    r := public.get_quiz_offline_pack(v_pub, null);
    if r is null then raise exception 'pack_public_null'; end if;

    if v_class is not null then
      begin
        r := public.prime_quiz_answers(v_class);
        raise exception 'prime_private_accepted';
      exception when others then
        if sqlerrm <> 'quiz_not_found' then raise; end if;
      end;
      begin
        r := public.check_quiz_answer(v_class, 0, 0, null);
        raise exception 'check_private_accepted';
      exception when others then
        if sqlerrm <> 'quiz_not_found' then raise; end if;
      end;
      begin
        perform 1 from public.submit_quiz_attempt_v2(v_class, v_member, v_name, v_answers, null, '', null, 'test-hole-key-0001');
        raise exception 'submit_private_accepted';
      exception when others then
        if sqlerrm <> 'Quiz not found' then raise; end if;
      end;
    end if;

    -- Public paths still work.
    r := public.prime_quiz_answers(v_pub);
    if (r->>'question_count')::int <= 0 then raise exception 'prime_public_bad %', r; end if;
    r := public.check_quiz_answer(v_pub, 0, 0, null);
    if r->>'correct' is null then raise exception 'check_public_bad %', r; end if;

    -- Essay cap.
    begin
      perform 1 from public.submit_quiz_attempt_v2(v_pub, v_member, v_name, v_answers, null, '',
        jsonb_build_object('0', repeat('x', 60001)), 'test-hole-key-0002');
      raise exception 'essay_cap_accepted';
    exception when others then
      if sqlerrm not like '%طويلة%' then raise; end if;
    end;

    -- Member public submit still works.
    select id into v_id from public.submit_quiz_attempt_v2(v_pub, v_member, v_name, v_answers, null, '', null, 'test-hole-key-0003');
    if v_id is null then raise exception 'submit_public_null'; end if;

    -- H3: pending grade works once, second grade refused, self-grade refused.
    perform set_config('quizspace.internal_completion_write','on',true);
    insert into public.completions(id, quiz_id, quiz_title, taker_id, taker_name, score, total_questions, review_status, essay_answers)
    values ('test_hole_pending', v_pub, 't', v_member, v_name, 0, 5, 'pending_creator_review', '{\"0\":\"x\"}'::jsonb);
    insert into public.completions(id, quiz_id, quiz_title, taker_id, taker_name, score, total_questions, review_status, essay_answers)
    values ('test_hole_self', v_pub, 't', v_pub_creator, 'creator', 0, 5, 'pending_creator_review', '{\"0\":\"x\"}'::jsonb);
    perform set_config('quizspace.internal_completion_write','off',true);

    perform set_config('request.jwt.claim.sub', v_pub_creator, true);
    perform set_config('request.jwt.claims', json_build_object('sub', v_pub_creator, 'role', 'authenticated')::text, true);
    if not public.grade_quiz_essay_attempt('test_hole_pending', false, 3, 'ok') then
      raise exception 'grade_pending_failed';
    end if;
    begin
      perform public.grade_quiz_essay_attempt('test_hole_pending', false, 5, 'again');
      raise exception 'regrade_accepted';
    exception when others then
      if sqlerrm <> 'already_reviewed' then raise; end if;
    end;
    begin
      perform public.grade_quiz_essay_attempt('test_hole_self', false, 5, 'mine');
      raise exception 'self_grade_accepted';
    exception when others then
      if sqlerrm <> 'cannot_grade_own_attempt' then raise; end if;
    end;

    -- Guest door: private refused, public works, essay cap applies.
    perform set_config('request.jwt.claim.sub', '', true);
    perform set_config('request.jwt.claims', json_build_object('role', 'anon')::text, true);
    if v_class is not null then
      begin
        perform 1 from public.submit_guest_quiz_attempt_v2(v_class, 'user-guest-ABC234', 'guest', v_answers, 'test-guest-key-0001', null, '', null);
        raise exception 'guest_private_accepted';
      exception when others then
        if sqlerrm <> 'Quiz not found' then raise; end if;
      end;
    end if;
    begin
      perform 1 from public.submit_guest_quiz_attempt_v2(v_pub, 'user-guest-ABC234', 'guest', v_answers, 'test-guest-key-0002', null, '',
        jsonb_build_object('0', repeat('x', 60001)));
      raise exception 'guest_essay_cap_accepted';
    exception when others then
      if sqlerrm not like '%طويلة%' then raise; end if;
    end;
    select id into v_id from public.submit_guest_quiz_attempt_v2(v_pub, 'user-guest-ABC234', 'guest', v_answers, 'test-guest-key-0003', null, '', null);
    if v_id is null then raise exception 'guest_public_null'; end if;

    raise exception 'quizholes_test_rollback';
  exception when others then
    if sqlerrm <> 'quizholes_test_rollback' then raise; end if;
  end;
end
\$\$;"

echo "fail=${fail}"
exit $fail
