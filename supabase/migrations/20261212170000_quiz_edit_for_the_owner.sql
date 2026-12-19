-- A maker edits his own quiz from the app.
--
-- The app reaches the database only through the mobile session function, which
-- holds the service role, so auth.uid() is null on that path. These functions
-- take the actor as an argument instead, and the session function passes the uid
-- it verified from the Firebase token, never a value the client sent.
--
-- Ownership is the database's rule: a row changes only when its creator is the
-- caller. Admins keep using admin_quiz_apply_as.

-- On the web a maker edits through the row's RLS; this pair does the same job for
-- the app, with the actor the session function verified.
--
-- The answer key does not live in public.quizzes.questions: a trigger moves it to
-- private.quiz_answer_keys and strips it from the row. So the draft reads the key
-- back for the quiz's own maker, and the save hands the questions back through
-- the same trigger, which re-derives the key from the options left in place.

create or replace function public.quiz_edit_draft_as(p_actor_uid text, p_quiz_id text)
returns jsonb
language plpgsql
stable
security definer
set search_path = public, private, pg_temp
as $$
declare
  v_quiz public.quizzes;
  v_questions jsonb;
begin
  if p_actor_uid is null or p_actor_uid = '' then
    raise exception 'not_signed_in' using errcode = '42501';
  end if;
  if p_quiz_id is null or length(trim(p_quiz_id)) = 0 then
    raise exception 'missing_quiz_id' using errcode = '22023';
  end if;

  select * into v_quiz from public.quizzes where id = p_quiz_id;
  if not found then
    raise exception 'quiz_not_found' using errcode = 'P0002';
  end if;
  if v_quiz.creator_id is distinct from p_actor_uid
     and not public.admin_quiz_actor_is_admin(p_actor_uid) then
    raise exception 'not_owner' using errcode = '42501';
  end if;

  select coalesce(jsonb_agg(
           (qq.value
              - 'correctIndex' - 'correct_index'
              - 'correctAnswer' - 'correct_answer'
              - 'explanation')
           || jsonb_build_object(
                'id', coalesce(qq.value ->> 'id', ''),
                'correctIndex', to_jsonb(k.correct_index),
                'correctAnswer', to_jsonb(k.correct_answer))
           || case when k.explanation is not null
                   then jsonb_build_object('explanation', k.explanation)
                   else '{}'::jsonb end
           order by qq.ordinality), '[]'::jsonb)
    into v_questions
    from jsonb_array_elements(coalesce(v_quiz.questions, '[]'::jsonb))
         with ordinality as qq(value, ordinality)
    left join private.quiz_answer_keys k
      on k.quiz_id = v_quiz.id
     and k.question_id = coalesce(qq.value ->> 'id', '');

  return jsonb_build_object(
    'id', v_quiz.id,
    'title', v_quiz.title,
    'description', v_quiz.description,
    'category', v_quiz.category,
    'time_limit', v_quiz.time_limit,
    'creator_id', v_quiz.creator_id,
    'creator_name', v_quiz.creator_name,
    'distribution_routing', v_quiz.distribution_routing,
    'questions', v_questions
  );
end;
$$;

create or replace function public.update_owned_quiz_as(p_actor_uid text, p_quiz_id text, p_patch jsonb)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_quiz public.quizzes;
  v_after public.quizzes;
  v_key text;
  -- Ownership transfer and the derived counters are deliberately absent, the
  -- same set the admin path allows minus the classroom routing the creator
  -- screen does not offer.
  v_allowed constant text[] := array['title', 'description', 'category', 'time_limit', 'questions'];
begin
  if p_actor_uid is null or p_actor_uid = '' then
    raise exception 'not_signed_in' using errcode = '42501';
  end if;
  if p_quiz_id is null or length(trim(p_quiz_id)) = 0 then
    raise exception 'missing_quiz_id' using errcode = '22023';
  end if;
  if p_patch is null or jsonb_typeof(p_patch) <> 'object' then
    raise exception 'missing_patch' using errcode = '22023';
  end if;

  for v_key in select jsonb_object_keys(p_patch) loop
    if not (v_key = any (v_allowed)) then
      raise exception 'field_not_editable:%', v_key using errcode = '22023';
    end if;
  end loop;

  if p_patch ? 'questions' and jsonb_typeof(p_patch -> 'questions') <> 'array' then
    raise exception 'questions_must_be_array' using errcode = '22023';
  end if;
  if p_patch ? 'title' and coalesce(trim(p_patch ->> 'title'), '') = '' then
    raise exception 'title_required' using errcode = '22023';
  end if;
  if p_patch ? 'title' and length(trim(p_patch ->> 'title')) > 160 then
    raise exception 'title_too_long' using errcode = '22023';
  end if;

  select * into v_quiz from public.quizzes where id = p_quiz_id for update;
  if not found then
    raise exception 'quiz_not_found' using errcode = 'P0002';
  end if;
  if v_quiz.creator_id is distinct from p_actor_uid then
    raise exception 'not_owner' using errcode = '42501';
  end if;

  update public.quizzes q set
    title = case when p_patch ? 'title' then trim(p_patch ->> 'title') else q.title end,
    description = case when p_patch ? 'description' then p_patch ->> 'description' else q.description end,
    category = case when p_patch ? 'category' then coalesce(nullif(trim(p_patch ->> 'category'), ''), q.category) else q.category end,
    time_limit = case when p_patch ? 'time_limit' then greatest(0, coalesce((p_patch ->> 'time_limit')::integer, 0)) else q.time_limit end,
    questions = case when p_patch ? 'questions' then p_patch -> 'questions' else q.questions end
  where q.id = p_quiz_id
  returning * into v_after;

  return jsonb_build_object('ok', true, 'quiz', to_jsonb(v_after));
end;
$$;
revoke all on function public.quiz_edit_draft_as(text, text) from public, anon, authenticated;
revoke all on function public.update_owned_quiz_as(text, text, jsonb) from public, anon, authenticated;
grant execute on function public.quiz_edit_draft_as(text, text) to service_role;
grant execute on function public.update_owned_quiz_as(text, text, jsonb) to service_role;

notify pgrst, 'reload schema';
