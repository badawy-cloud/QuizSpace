-- check_quiz_answer now answers with a boolean and nothing else.
--
-- The function used to return the correct option as well, which made the answer
-- key reachable through repeated calls inside the check budget. The client needs
-- right or wrong for the instant feedback; the answer itself belongs to the
-- review payload, released only once an attempt is stored.

-- Per-answer checking, so a client can colour the option the moment someone taps
-- without ever being handed the answer key.
--
-- The web can do this today because it downloads correctIndex with the quiz. That
-- is the leak: a student can read the answers for a graded exam straight from the
-- network. After the cutover the payload carries no key, and this is how a client
-- learns right or wrong for the one option that was picked.
--
-- It returns the correct index for that question, which is what the site's green
-- check needs, and nothing else: no other question, no explanation, no key dump.
-- A check budget bounds a caller to one pass over a quiz, so the endpoint cannot
-- be walked question by question to rebuild the key.

create table if not exists private.quiz_answer_checks (
  actor_uid text not null,
  quiz_id text not null,
  checks integer not null default 0,
  window_started_at timestamptz not null default now(),
  last_check_at timestamptz,
  primary key (actor_uid, quiz_id)
);

revoke all on private.quiz_answer_checks from public, anon, authenticated;

-- How long a caller's budget lasts, and how much slack over the question count a
-- retry is allowed (a reloaded page can ask again for a question it already saw).
create or replace function private.quiz_check_budget(p_questions integer)
returns integer
language sql
immutable
as $$ select greatest(4, p_questions + 3) $$;

create or replace function public.check_quiz_answer(
  p_quiz_id text,
  p_question_index integer,
  p_selected_index integer,
  p_actor_uid text default null
)
returns jsonb
language plpgsql
volatile
security definer
set search_path = public, private, pg_temp
as $$
declare
  v_service boolean := coalesce(auth.role(), '') = 'service_role';
  v_uid text;
  v_questions jsonb;
  v_question jsonb;
  v_options integer;
  v_question_id text;
  v_type text;
  v_key integer;
  v_budget integer;
  v_used integer;
  v_window timestamptz;
begin
  -- Two doors, one implementation. The site arrives with its own session; the
  -- app arrives through the mobile session function, which holds the service
  -- role and names the account it already authenticated.
  if v_service then
    v_uid := nullif(btrim(coalesce(p_actor_uid, '')), '');
    if v_uid is null then
      raise exception 'actor_required' using errcode = '42501';
    end if;
  else
    if p_actor_uid is not null then
      raise exception 'actor_not_allowed' using errcode = '42501';
    end if;
    v_uid := auth.uid()::text;
    if v_uid is null then
      raise exception 'not_signed_in' using errcode = '42501';
    end if;
  end if;

  -- The daily quiz is the one mode the site never reveals, so the server refuses
  -- it outright rather than trusting a client to remember not to ask.
  if p_quiz_id like 'daily-%' then
    raise exception 'daily_quiz_is_private' using errcode = '42501';
  end if;

  select q.questions into v_questions from public.quizzes q where q.id = p_quiz_id;
  if v_questions is null or jsonb_typeof(v_questions) is distinct from 'array' then
    raise exception 'quiz_not_found' using errcode = 'P0002';
  end if;

  v_options := jsonb_array_length(v_questions);
  if p_question_index is null or p_question_index < 0 or p_question_index >= v_options then
    raise exception 'question_out_of_range' using errcode = '22023';
  end if;

  v_question := v_questions -> p_question_index;
  v_type := coalesce(nullif(v_question ->> 'type', ''), 'mcq');
  if v_type = 'essay' then
    raise exception 'essay_is_graded_after_submit' using errcode = '22023';
  end if;

  if p_selected_index is null
     or p_selected_index < 0
     or p_selected_index >= jsonb_array_length(coalesce(v_question -> 'options', '[]'::jsonb)) then
    raise exception 'selection_out_of_range' using errcode = '22023';
  end if;

  v_question_id := v_question ->> 'id';
  select k.correct_index into v_key
    from private.quiz_answer_keys k
   where k.quiz_id = p_quiz_id
     and k.question_id = v_question_id;
  if v_key is null then
    raise exception 'answer_key_unavailable' using errcode = 'P0002';
  end if;

  -- One pass over a quiz, plus a little slack, per six hours.
  v_budget := private.quiz_check_budget(v_options);
  insert into private.quiz_answer_checks (actor_uid, quiz_id, checks, window_started_at, last_check_at)
  values (v_uid, p_quiz_id, 0, now(), null)
  on conflict (actor_uid, quiz_id) do nothing;

  select c.checks, c.window_started_at into v_used, v_window
    from private.quiz_answer_checks c
   where c.actor_uid = v_uid and c.quiz_id = p_quiz_id
     for update;

  if v_window < now() - interval '6 hours' then
    v_used := 0;
    update private.quiz_answer_checks c
       set checks = 0, window_started_at = now()
     where c.actor_uid = v_uid and c.quiz_id = p_quiz_id;
  end if;

  if v_used >= v_budget then
    raise exception 'check_budget_exhausted' using errcode = '42900';
  end if;

  update private.quiz_answer_checks c
     set checks = c.checks + 1, last_check_at = now()
   where c.actor_uid = v_uid and c.quiz_id = p_quiz_id;

  -- A boolean only: the right option is released through the review payload
  -- after the attempt is stored, not from here. With the check budget, returning
  -- the key would let a caller walk it out one question at a time.
  return jsonb_build_object(
    'correct', p_selected_index = v_key
  );
end;
$$;

revoke all on function public.check_quiz_answer(text, integer, integer, text) from public, anon;
grant execute on function public.check_quiz_answer(text, integer, integer, text) to authenticated, service_role;
