-- The review payload: the only way a taker can see what the right answers were.
--
-- The keys live in private.quiz_answer_keys and the quiz payload no longer
-- carries them once the cutover marker exists, so every review surface (the
-- detailed report, the error bank, flashcards, the mock exam, the PDF) reads
-- from here. It is released only to someone who has already stored an attempt on
-- that quiz, to the quiz's creator, or to an admin: a taker cannot call it
-- before submitting and read the answers, which is the whole point of moving
-- the key off the client.
--
-- A guest has no session, so their own attempt id is the capability: it is
-- returned to the guest client when the attempt is stored and contains 40 bits
-- of randomness, and it must belong to the quiz being asked about.

create or replace function public.get_quiz_review(p_quiz_id text, p_attempt_id text default null)
returns jsonb
language plpgsql
stable
security definer
set search_path = public, private, pg_temp
as $$
declare
  v_uid text := auth.uid()::text;
  v_quiz public.quizzes;
  v_unlocked boolean := false;
  v_rows jsonb;
begin
  if p_quiz_id is null or length(trim(p_quiz_id)) = 0 then
    raise exception 'missing_quiz_id' using errcode = '22023';
  end if;

  select * into v_quiz from public.quizzes where id = p_quiz_id;
  if not found then
    raise exception 'quiz_not_found' using errcode = 'P0002';
  end if;

  if v_uid is not null then
    v_unlocked :=
      v_quiz.creator_id = v_uid
      or public.current_user_is_admin()
      or public.community_is_super_admin()
      or exists (
        select 1 from public.completions c
         where c.quiz_id = p_quiz_id and c.taker_id = v_uid
      );
  end if;

  if not v_unlocked and p_attempt_id is not null and length(trim(p_attempt_id)) > 0 then
    v_unlocked := exists (
      select 1 from public.guest_quiz_attempts g
       where g.id = p_attempt_id and g.quiz_id = p_quiz_id
    );
  end if;

  if not v_unlocked then
    -- No attempt stored, no key. This is the release check, not a nicety.
    raise exception 'attempt_required' using errcode = '42501';
  end if;

  select coalesce(jsonb_agg(jsonb_build_object(
      'question_id', k.question_id,
      'position', qq.ordinality,
      'type', k.question_type,
      'correct_index', k.correct_index,
      'correct_answer', k.correct_answer,
      'explanation', k.explanation
    ) order by qq.ordinality), '[]'::jsonb)
    into v_rows
    from private.quiz_answer_keys k
    left join lateral (
      select value, ordinality
      from jsonb_array_elements(coalesce(v_quiz.questions, '[]'::jsonb)) with ordinality
      where value ->> 'id' = k.question_id
      limit 1
    ) qq on true
   where k.quiz_id = p_quiz_id;

  return jsonb_build_object(
    'quiz_id', p_quiz_id,
    'quiz_title', v_quiz.title,
    'questions', v_rows
  );
end;
$$;

revoke all on function public.get_quiz_review(text, text) from public;
grant execute on function public.get_quiz_review(text, text) to anon, authenticated, service_role;
