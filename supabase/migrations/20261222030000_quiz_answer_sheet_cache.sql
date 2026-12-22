-- THE ANSWER SHEET, LOADED ONCE PER PAPER AND CACHED ON THE SERVER.
--
-- The owner's report (Dec 22, 02:40): a member who answers wrong never sees the
-- right answer, and the reveal should not wait on a round trip per tap. What he
-- asked for is a server-side cache, not the browser cache: the whole answer set
-- for a paper is read once, kept on the server, and every later member who opens
-- the same paper finds it ready.
--
-- Three pieces:
--
--   1. private.quiz_answer_sheets holds one row per quiz: the key set, already
--      resolved to question position, with the option count so a check never has
--      to read public.quizzes again. public.quizzes.questions is the heavy
--      column (up to a few hundred questions with their text); reading it on
--      every single answer tap was the cost this removes.
--   2. public.prime_quiz_answers(p_quiz_id) warms that row. The player calls it
--      once when the paper opens, so the first tap is already a cache hit and
--      the second member's open is a read of one small row.
--   3. check_quiz_answer / check_guest_quiz_answer read the sheet and return the
--      verdict TOGETHER WITH the right answer and its explanation for the
--      question that was just answered. That is what makes the reveal appear the
--      moment the "wrong" label does: same request, no second load.
--
-- WHAT DID NOT CHANGE, ON PURPOSE. The key still never reaches the client as a
-- set: nothing here hands out a payload of answers, the quiz row still carries
-- no key on the wire, and the reveal is scoped to the one question the caller
-- has just answered. The per-actor check budget (one pass per six hours) is
-- unchanged and is still what stops a caller from walking the sheet.
--
-- The sheet is private, so it is rebuilt only when the quiz or its keys change:
-- triggers below drop the cached row, and the next read primes it again.

create table if not exists private.quiz_answer_sheets (
  quiz_id text primary key,
  question_count integer not null,
  sheet jsonb not null,
  primed_at timestamptz not null default now()
);

revoke all on table private.quiz_answer_sheets from public, anon, authenticated;

-- The sheet, built from the live row and the private keys. Ordered by the
-- question's position so a check is an array index, not a search.
create or replace function private.quiz_answer_sheet_build(p_quiz_id text)
returns jsonb
language sql
security definer
set search_path = public, private, pg_temp
as $$
  select coalesce(jsonb_agg(jsonb_build_object(
           'id', e.value ->> 'id',
           'type', coalesce(nullif(e.value ->> 'type', ''), 'mcq'),
           'option_count', jsonb_array_length(coalesce(e.value -> 'options', '[]'::jsonb)),
           'correct_index', k.correct_index,
           'correct_answer', k.correct_answer,
           'explanation', k.explanation
         ) order by e.ordinality), '[]'::jsonb)
    from public.quizzes q
    cross join lateral jsonb_array_elements(coalesce(q.questions, '[]'::jsonb))
      with ordinality as e(value, ordinality)
    left join private.quiz_answer_keys k
      on k.quiz_id = q.id
     and k.question_id = (e.value ->> 'id')
   where q.id = p_quiz_id;
$$;

revoke all on function private.quiz_answer_sheet_build(text) from public, anon, authenticated;

-- Read the cached sheet, priming it on the first caller. A quiz with no stored
-- keys returns an empty array; the callers turn that into answer_key_unavailable
-- rather than caching a half-built sheet.
create or replace function private.quiz_answer_sheet(p_quiz_id text)
returns jsonb
language plpgsql
volatile
security definer
set search_path = public, private, pg_temp
as $$
declare
  v_sheet jsonb;
begin
  select s.sheet into v_sheet
    from private.quiz_answer_sheets s
   where s.quiz_id = p_quiz_id;
  if v_sheet is not null then
    return v_sheet;
  end if;

  v_sheet := private.quiz_answer_sheet_build(p_quiz_id);
  if v_sheet is null or jsonb_array_length(v_sheet) = 0 then
    return '[]'::jsonb;
  end if;

  insert into private.quiz_answer_sheets (quiz_id, question_count, sheet, primed_at)
  values (p_quiz_id, jsonb_array_length(v_sheet), v_sheet, now())
  on conflict (quiz_id) do update
     set question_count = excluded.question_count,
         sheet = excluded.sheet,
         primed_at = now();
  return v_sheet;
end;
$$;

revoke all on function private.quiz_answer_sheet(text) from public, anon, authenticated;

-- Any change to a quiz or to its keys makes the cached sheet wrong. Both tables
-- get a trigger so an edit is visible on the next tap, not six hours later.
create or replace function private.drop_quiz_answer_sheet_for_quiz()
returns trigger
language plpgsql
security definer
set search_path = public, private, pg_temp
as $$
begin
  if tg_op = 'DELETE' then
    delete from private.quiz_answer_sheets where quiz_id = old.id;
    return old;
  end if;
  delete from private.quiz_answer_sheets where quiz_id = new.id;
  return new;
end;
$$;

create or replace function private.drop_quiz_answer_sheet_for_keys()
returns trigger
language plpgsql
security definer
set search_path = public, private, pg_temp
as $$
begin
  if tg_op = 'DELETE' then
    delete from private.quiz_answer_sheets where quiz_id = old.quiz_id;
    return old;
  end if;
  delete from private.quiz_answer_sheets where quiz_id = new.quiz_id;
  return new;
end;
$$;

drop trigger if exists drop_quiz_answer_sheet_on_quiz_update on public.quizzes;
create trigger drop_quiz_answer_sheet_on_quiz_update
  after update of questions on public.quizzes
  for each row execute function private.drop_quiz_answer_sheet_for_quiz();

drop trigger if exists drop_quiz_answer_sheet_on_quiz_delete on public.quizzes;
create trigger drop_quiz_answer_sheet_on_quiz_delete
  after delete on public.quizzes
  for each row execute function private.drop_quiz_answer_sheet_for_quiz();

drop trigger if exists drop_quiz_answer_sheet_on_key_change on private.quiz_answer_keys;
create trigger drop_quiz_answer_sheet_on_key_change
  after insert or update or delete on private.quiz_answer_keys
  for each row execute function private.drop_quiz_answer_sheet_for_keys();

-- The player calls this once when a paper opens. It returns the question count
-- and nothing else: it is a warm-up, not a way to read the sheet.
create or replace function public.prime_quiz_answers(p_quiz_id text)
returns jsonb
language plpgsql
volatile
security definer
set search_path = public, private, pg_temp
as $$
declare
  v_quiz public.quizzes;
  v_sheet jsonb;
begin
  if p_quiz_id is null or length(trim(p_quiz_id)) = 0 then
    raise exception 'missing_quiz_id' using errcode = '22023';
  end if;
  if p_quiz_id like 'daily-%' then
    raise exception 'daily_quiz_is_private' using errcode = '42501';
  end if;

  select * into v_quiz from public.quizzes q where q.id = p_quiz_id;
  if not found then
    raise exception 'quiz_not_found' using errcode = 'P0002';
  end if;

  -- A visitor with no session only warms a paper it could open anyway.
  if auth.uid() is null
     and (coalesce(v_quiz.distribution_routing, 'public') <> 'public' or v_quiz.classroom_id is not null) then
    raise exception 'quiz_not_found' using errcode = 'P0002';
  end if;

  v_sheet := private.quiz_answer_sheet(p_quiz_id);
  return jsonb_build_object(
    'quiz_id', p_quiz_id,
    'question_count', jsonb_array_length(v_sheet)
  );
end;
$$;

revoke all on function public.prime_quiz_answers(text) from public;
grant execute on function public.prime_quiz_answers(text) to anon, authenticated, service_role;

-- Per-answer checking, now served from the sheet and answering with the verdict
-- plus the answer for the question that was just answered.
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
  v_sheet jsonb;
  v_question jsonb;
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

  v_sheet := private.quiz_answer_sheet(p_quiz_id);
  if v_sheet is null or jsonb_typeof(v_sheet) is distinct from 'array' or jsonb_array_length(v_sheet) = 0 then
    raise exception 'quiz_not_found' using errcode = 'P0002';
  end if;

  if p_question_index is null or p_question_index < 0 or p_question_index >= jsonb_array_length(v_sheet) then
    raise exception 'question_out_of_range' using errcode = '22023';
  end if;

  v_question := v_sheet -> p_question_index;
  if coalesce(v_question ->> 'type', 'mcq') = 'essay' then
    raise exception 'essay_is_graded_after_submit' using errcode = '22023';
  end if;

  if p_selected_index is null
     or p_selected_index < 0
     or p_selected_index >= coalesce((v_question ->> 'option_count')::integer, 0) then
    raise exception 'selection_out_of_range' using errcode = '22023';
  end if;

  v_key := (v_question ->> 'correct_index')::integer;
  if v_key is null then
    raise exception 'answer_key_unavailable' using errcode = 'P0002';
  end if;

  -- One pass over a quiz, plus a little slack, per six hours.
  v_budget := private.quiz_check_budget(jsonb_array_length(v_sheet));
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

  -- The verdict and the reveal travel together: this one question's answer and
  -- explanation, for a caller who has just answered it. Nothing else from the
  -- sheet is returned, so a single tap still cannot read the paper.
  return jsonb_build_object(
    'correct', p_selected_index = v_key,
    'correct_index', v_key,
    'correct_answer', v_question ->> 'correct_answer',
    'explanation', v_question ->> 'explanation'
  );
end;
$$;

revoke all on function public.check_quiz_answer(text, integer, integer, text) from public, anon;
grant execute on function public.check_quiz_answer(text, integer, integer, text) to authenticated, service_role;

-- The guest door: same sheet, same reveal, same budget, keyed by the guest id the
-- public player carries.
create or replace function public.check_guest_quiz_answer(
  p_quiz_id text,
  p_question_index integer,
  p_selected_index integer,
  p_guest_id text
)
returns jsonb
language plpgsql
volatile
security definer
set search_path = public, private, pg_temp
as $$
declare
  v_guest text := nullif(btrim(coalesce(p_guest_id, '')), '');
  v_row public.quizzes%ROWTYPE;
  v_sheet jsonb;
  v_question jsonb;
  v_key integer;
  v_budget integer;
  v_used integer;
  v_window timestamptz;
  v_actor text;
begin
  if v_guest is null or v_guest !~ '^user-guest-[A-HJ-NP-Z2-9]{6}$' then
    raise exception 'guest_identity_required' using errcode = '42501';
  end if;

  select * into v_row from public.quizzes q where q.id = p_quiz_id;

  -- Missing, non-public and classroom-only quizzes all answer the same way on purpose.
  if not found
     or v_row.id like 'daily-%'
     or coalesce(v_row.distribution_routing, 'public') <> 'public'
     or v_row.classroom_id is not null then
    raise exception 'quiz_not_found' using errcode = 'P0002';
  end if;

  v_sheet := private.quiz_answer_sheet(p_quiz_id);
  if v_sheet is null or jsonb_typeof(v_sheet) is distinct from 'array' or jsonb_array_length(v_sheet) = 0 then
    raise exception 'quiz_not_found' using errcode = 'P0002';
  end if;

  if p_question_index is null or p_question_index < 0 or p_question_index >= jsonb_array_length(v_sheet) then
    raise exception 'question_out_of_range' using errcode = '22023';
  end if;

  v_question := v_sheet -> p_question_index;
  if coalesce(v_question ->> 'type', 'mcq') = 'essay' then
    raise exception 'essay_is_graded_after_submit' using errcode = '22023';
  end if;

  if p_selected_index is null
     or p_selected_index < 0
     or p_selected_index >= coalesce((v_question ->> 'option_count')::integer, 0) then
    raise exception 'selection_out_of_range' using errcode = '22023';
  end if;

  v_key := (v_question ->> 'correct_index')::integer;
  if v_key is null then
    raise exception 'answer_key_unavailable' using errcode = 'P0002';
  end if;

  v_actor := 'guest:' || v_guest;
  v_budget := private.quiz_check_budget(jsonb_array_length(v_sheet));
  insert into private.quiz_answer_checks (actor_uid, quiz_id, checks, window_started_at, last_check_at)
  values (v_actor, p_quiz_id, 0, now(), null)
  on conflict (actor_uid, quiz_id) do nothing;

  select c.checks, c.window_started_at into v_used, v_window
    from private.quiz_answer_checks c
   where c.actor_uid = v_actor and c.quiz_id = p_quiz_id
     for update;

  if v_window < now() - interval '6 hours' then
    v_used := 0;
    update private.quiz_answer_checks c
       set checks = 0, window_started_at = now()
     where c.actor_uid = v_actor and c.quiz_id = p_quiz_id;
  end if;

  if v_used >= v_budget then
    raise exception 'check_budget_exhausted' using errcode = '42900';
  end if;

  update private.quiz_answer_checks c
     set checks = c.checks + 1, last_check_at = now()
   where c.actor_uid = v_actor and c.quiz_id = p_quiz_id;

  return jsonb_build_object(
    'correct', p_selected_index = v_key,
    'correct_index', v_key,
    'correct_answer', v_question ->> 'correct_answer',
    'explanation', v_question ->> 'explanation'
  );
end;
$$;

revoke all on function public.check_guest_quiz_answer(text, integer, integer, text) from public;
grant execute on function public.check_guest_quiz_answer(text, integer, integer, text) to anon, authenticated, service_role;
