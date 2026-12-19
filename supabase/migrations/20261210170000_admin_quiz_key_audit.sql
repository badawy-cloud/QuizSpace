-- Admin quiz editor: read side.
--
-- The panel needs to show, per question, whether the server actually has an
-- answer key for it. Keys live in private.quiz_answer_keys, which no client can
-- read, so the check is a gated function that returns only the shape the editor
-- renders: the question's own text and options (already public) plus whether a
-- key resolved. An objective question with no key is a problem for a human to
-- fix, not something the client should paper over.

create or replace function public.admin_quiz_key_audit(p_quiz_id text)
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
  if auth.uid() is null then
    raise exception 'not_signed_in' using errcode = '42501';
  end if;
  if not (public.current_user_is_admin() or public.community_is_super_admin()) then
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

-- The worklist: every objective question in the bank whose key the resolver
-- could not find, with the quiz it belongs to and the question's own text.
create or replace function public.admin_quiz_key_problems(p_limit integer default 50)
returns jsonb
language plpgsql
stable
security definer
set search_path = public, private, pg_temp
as $$
declare
  v_rows jsonb;
begin
  if auth.uid() is null then
    raise exception 'not_signed_in' using errcode = '42501';
  end if;
  if not (public.current_user_is_admin() or public.community_is_super_admin()) then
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

revoke all on function public.admin_quiz_key_audit(text) from public, anon;
revoke all on function public.admin_quiz_key_problems(integer) from public, anon;
grant execute on function public.admin_quiz_key_audit(text) to authenticated, service_role;
grant execute on function public.admin_quiz_key_problems(integer) to authenticated, service_role;
