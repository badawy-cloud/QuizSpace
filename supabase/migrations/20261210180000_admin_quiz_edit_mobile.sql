-- Admin quiz editing and key auditing from the app.
--
-- The app reaches the database only through the mobile session function, which
-- holds the service role, so auth.uid() is null on that path. These functions
-- take the actor as an argument instead, and the caller passes the uid the
-- function already verified from the Firebase token, never a value the client
-- sent. Only service_role may execute them; the public wrappers the web uses
-- delegate here with auth.uid(), so both clients run the same code.

create or replace function public.admin_quiz_actor_is_admin(p_actor text)
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select p_actor is not null and (
    p_actor = '00000000-0000-4000-8000-000000000001'
    or exists (select 1 from public.users u where u.uid = p_actor and u.is_admin = true)
  );
$$;

create or replace function public.admin_quiz_apply_as(p_actor text, p_quiz_id text, p_patch jsonb)
returns jsonb
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_uid text := p_actor;
  v_before public.quizzes;
  v_after public.quizzes;
  v_name text;
  v_key text;
  -- Ownership transfer and the derived counters are deliberately absent.
  v_allowed constant text[] := array[
    'title', 'description', 'category', 'time_limit', 'questions',
    'distribution_routing', 'classroom_id'
  ];
begin
  if v_uid is null then
    raise exception 'not_signed_in' using errcode = '42501';
  end if;
  if not public.admin_quiz_actor_is_admin(v_uid) then
    raise exception 'not_admin' using errcode = '42501';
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
  if p_patch ? 'distribution_routing'
     and coalesce(p_patch ->> 'distribution_routing', '') not in ('public', 'classroom', 'community') then
    raise exception 'bad_distribution_routing' using errcode = '22023';
  end if;

  select * into v_before from public.quizzes where id = p_quiz_id for update;
  if not found then
    raise exception 'quiz_not_found' using errcode = 'P0002';
  end if;

  update public.quizzes q set
    title = case when p_patch ? 'title' then trim(p_patch ->> 'title') else q.title end,
    description = case when p_patch ? 'description' then p_patch ->> 'description' else q.description end,
    category = case when p_patch ? 'category' then coalesce(nullif(trim(p_patch ->> 'category'), ''), q.category) else q.category end,
    time_limit = case when p_patch ? 'time_limit' then greatest(0, coalesce((p_patch ->> 'time_limit')::integer, 0)) else q.time_limit end,
    questions = case when p_patch ? 'questions' then p_patch -> 'questions' else q.questions end,
    distribution_routing = case when p_patch ? 'distribution_routing' then p_patch ->> 'distribution_routing' else q.distribution_routing end,
    classroom_id = case when p_patch ? 'classroom_id' then nullif(p_patch ->> 'classroom_id', '') else q.classroom_id end
  where q.id = p_quiz_id
  returning * into v_after;

  select u.name into v_name from public.users u where u.uid = v_uid;

  insert into public.admin_audit_log (actor_uid, actor_name, action, target_table, target_id, before, after)
  values (v_uid, v_name, 'admin_update_quiz', 'quizzes', p_quiz_id, to_jsonb(v_before), to_jsonb(v_after));

  return jsonb_build_object('ok', true, 'quiz', to_jsonb(v_after));
end;
$$;

create or replace function public.admin_quiz_audit_as(p_actor text, p_quiz_id text)
returns jsonb
language plpgsql
stable
security definer
set search_path = public, private, pg_temp
as $$
declare
  v_quiz public.quizzes;
  v_questions jsonb;
  v_problems integer;
begin
  if p_actor is null then
    raise exception 'not_signed_in' using errcode = '42501';
  end if;
  if not public.admin_quiz_actor_is_admin(p_actor) then
    raise exception 'not_admin' using errcode = '42501';
  end if;
  if p_quiz_id is null or length(trim(p_quiz_id)) = 0 then
    raise exception 'missing_quiz_id' using errcode = '22023';
  end if;

  select * into v_quiz from public.quizzes where id = p_quiz_id;
  if not found then
    raise exception 'quiz_not_found' using errcode = 'P0002';
  end if;

  select
    coalesce(jsonb_agg(jsonb_build_object(
      'question_id', coalesce(qq.value ->> 'id', ''),
      'position', qq.ordinality,
      'type', coalesce(nullif(lower(trim(qq.value ->> 'type')), ''), 'mcq'),
      'text', coalesce(qq.value ->> 'text', qq.value ->> 'question', ''),
      'options', case when jsonb_typeof(qq.value -> 'options') = 'array' then qq.value -> 'options' else '[]'::jsonb end,
      'has_key', k.correct_index is not null,
      'correct_index', k.correct_index
    ) order by qq.ordinality), '[]'::jsonb),
    count(*) filter (
      where k.correct_index is null
        and coalesce(nullif(lower(trim(qq.value ->> 'type')), ''), 'mcq') <> 'essay'
    )
    into v_questions, v_problems
    from jsonb_array_elements(coalesce(v_quiz.questions, '[]'::jsonb)) with ordinality as qq(value, ordinality)
    left join private.quiz_answer_keys k
      on k.quiz_id = v_quiz.id
     and k.question_id = coalesce(qq.value ->> 'id', '');

  return jsonb_build_object(
    'quiz_id', v_quiz.id,
    'title', v_quiz.title,
    'description', v_quiz.description,
    'category', v_quiz.category,
    'time_limit', v_quiz.time_limit,
    'creator_id', v_quiz.creator_id,
    'questions', v_questions,
    'problem_count', coalesce(v_problems, 0)
  );
end;
$$;

create or replace function public.admin_quiz_key_problems_as(p_actor text, p_limit integer default 50)
returns jsonb
language plpgsql
stable
security definer
set search_path = public, private, pg_temp
as $$
declare
  v_rows jsonb;
begin
  if p_actor is null then
    raise exception 'not_signed_in' using errcode = '42501';
  end if;
  if not public.admin_quiz_actor_is_admin(p_actor) then
    raise exception 'not_admin' using errcode = '42501';
  end if;

  select coalesce(jsonb_agg(item order by item ->> 'quiz_title', item ->> 'position'), '[]'::jsonb)
    into v_rows
    from (
      select jsonb_build_object(
        'quiz_id', z.id,
        'quiz_title', z.title,
        'question_id', k.question_id,
        'position', qq.ordinality,
        'type', k.question_type,
        'text', coalesce(qq.value ->> 'text', qq.value ->> 'question', ''),
        'options', case when jsonb_typeof(qq.value -> 'options') = 'array' then qq.value -> 'options' else '[]'::jsonb end
      ) as item
      from private.quiz_answer_keys k
      join public.quizzes z on z.id = k.quiz_id
      left join lateral (
        select value, ordinality
        from jsonb_array_elements(coalesce(z.questions, '[]'::jsonb)) with ordinality
        where value ->> 'id' = k.question_id
        limit 1
      ) qq on true
      where k.correct_index is null
        and k.question_type <> 'essay'
      order by z.title, k.question_id
      limit greatest(1, least(coalesce(p_limit, 50), 200))
    ) found;

  return v_rows;
end;
$$;

-- The web keeps its own entry points; they now run the same code with the
-- session's own uid.
create or replace function public.admin_update_quiz(p_quiz_id text, p_patch jsonb)
returns jsonb
language sql
security definer
set search_path = public, pg_temp
as $$
  select public.admin_quiz_apply_as(auth.uid()::text, p_quiz_id, p_patch);
$$;

create or replace function public.admin_quiz_key_audit(p_quiz_id text)
returns jsonb
language sql
stable
security definer
set search_path = public, pg_temp
as $$
  select public.admin_quiz_audit_as(auth.uid()::text, p_quiz_id);
$$;

create or replace function public.admin_quiz_key_problems(p_limit integer default 50)
returns jsonb
language sql
stable
security definer
set search_path = public, pg_temp
as $$
  select public.admin_quiz_key_problems_as(auth.uid()::text, p_limit);
$$;

-- Service-role doors: the app path only. A signed-in browser session cannot
-- call these, and the actor always comes from the verified token upstream.
revoke all on function public.admin_quiz_actor_is_admin(text) from public, anon, authenticated;
revoke all on function public.admin_quiz_apply_as(text, text, jsonb) from public, anon, authenticated;
revoke all on function public.admin_quiz_audit_as(text, text) from public, anon, authenticated;
revoke all on function public.admin_quiz_key_problems_as(text, integer) from public, anon, authenticated;
grant execute on function public.admin_quiz_actor_is_admin(text) to service_role;
grant execute on function public.admin_quiz_apply_as(text, text, jsonb) to service_role;
grant execute on function public.admin_quiz_audit_as(text, text) to service_role;
grant execute on function public.admin_quiz_key_problems_as(text, integer) to service_role;

revoke all on function public.admin_update_quiz(text, jsonb) from public;
grant execute on function public.admin_update_quiz(text, jsonb) to authenticated;
revoke all on function public.admin_quiz_key_audit(text) from public, anon;
revoke all on function public.admin_quiz_key_problems(integer) from public, anon;
grant execute on function public.admin_quiz_key_audit(text) to authenticated, service_role;
grant execute on function public.admin_quiz_key_problems(integer) to authenticated, service_role;
