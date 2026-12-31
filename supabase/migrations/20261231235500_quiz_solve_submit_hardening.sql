-- Quiz solve/submit hardening (Youssef authorized 31 Dec 2026: half-hour
-- fixes + 22:14 full manager/developer). Census run 53042151042 read the
-- LIVE definitions first; every function below is the live definition
-- verbatim plus the marked guard, because live had drifted from the repo
-- (grade_quiz_essay_attempt already carries the essay_xp_credited
-- high-water mark, and the public-completions readers already union guest
-- attempts). get_quiz_offline_pack was NOT live at all (its 20 Dec
-- migration was never applied), so the impersonation hole in it was not
-- exploitable live; it is created here in its fixed form because the web
-- and the app edge function already call it.
--
-- Guards added:
--  H1 get_quiz_offline_pack: p_actor_uid honoured only for service_role.
--  H3 grade_quiz_essay_attempt: pending-only, no self-grading (admin
--     excepted), feedback capped at 2000, null score refused.
--  H2 check_quiz_answer / prime_quiz_answers / submit_quiz_attempt_v2:
--     a member reaches a non-public or classroom quiz only as its creator
--     or a student of that classroom; guest submit mirrors the guest
--     check twin (public, non-classroom only).
--  M5 public completions readers: public quizzes only.
--  M4/H4 caps: total essay text 60000 chars (live max essay JSON is
--     36590 chars, so legitimate essays stay untouched), member submits
--     60/hour, guest submits 20/hour per guest id. Retake rewards are
--     unchanged; unlimited retakes stay.

CREATE OR REPLACE FUNCTION public.get_quiz_offline_pack(
  p_quiz_id text,
  p_actor_uid text DEFAULT NULL
)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'private', 'pg_temp'
AS $function$
declare
  v_row public.quizzes%ROWTYPE;
  v_actor text;
  v_questions jsonb := '[]'::jsonb;
  v_question jsonb;
  v_key private.quiz_answer_keys%ROWTYPE;
begin
  if p_quiz_id is null or btrim(p_quiz_id) = '' or p_quiz_id like 'daily-%' then
    return null;
  end if;

  -- The web calls with its own session; the app's edge function calls
  -- with the service role and names the verified member explicitly.
  -- Only the service role may name another actor: a signed-in member who
  -- passes somebody else's uid must not receive that member's private
  -- quiz with its answer key (same guard as check_quiz_answer).
  if coalesce(auth.role(), '') = 'service_role' then
    v_actor := coalesce(nullif(btrim(coalesce(p_actor_uid, '')), ''), auth.uid()::text);
  else
    if p_actor_uid is not null then
      raise exception 'actor_not_allowed' using errcode = '42501';
    end if;
    v_actor := auth.uid()::text;
  end if;
  if v_actor is null then
    return null;
  end if;

  select * into v_row from public.quizzes q where q.id = p_quiz_id;

  -- Missing, non-public (for anyone but the maker) and classroom-only
  -- quizzes all answer the same way on purpose, like get_quiz_play.
  if not found
     or v_row.classroom_id is not null
     or (coalesce(v_row.distribution_routing, 'public') <> 'public'
         and v_row.creator_id is distinct from v_actor) then
    return null;
  end if;

  for v_question in
    select value from jsonb_array_elements(coalesce(v_row.questions, '[]'::jsonb))
  loop
    select * into v_key
      from private.quiz_answer_keys k
     where k.quiz_id = v_row.id
       and k.question_id = nullif(btrim(v_question->>'id'), '');
    if found then
      v_question := v_question
        || jsonb_build_object(
             'correctIndex', v_key.correct_index,
             'correctAnswer', coalesce(v_key.correct_answer, ''),
             'explanation', coalesce(v_key.explanation, '')
           );
    end if;
    v_questions := v_questions || jsonb_build_array(v_question);
  end loop;

  return to_jsonb(v_row) || jsonb_build_object('questions', v_questions);
end;
$function$;

REVOKE ALL ON FUNCTION public.get_quiz_offline_pack(text, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.get_quiz_offline_pack(text, text) TO authenticated, service_role;

CREATE OR REPLACE FUNCTION public.grade_quiz_essay_attempt(p_completion_id text, p_is_guest boolean, p_awarded_score integer, p_feedback text DEFAULT ''::text)
 RETURNS boolean
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  v_quiz_id TEXT;
  v_creator_id TEXT;
  v_quiz_title TEXT;
  v_taker_id TEXT;
  v_total_questions INTEGER;
  v_old_score INTEGER;
  v_credited INTEGER := 0;
  v_review_status TEXT;
  v_new_xp INTEGER := 0;
  v_caller_id TEXT := auth.uid()::text;
  v_is_admin BOOLEAN := false;
BEGIN
  IF v_caller_id IS NULL THEN
    RAISE EXCEPTION 'Authentication required' USING ERRCODE = '42501';
  END IF;

  v_is_admin := public.current_user_is_admin();

  IF p_is_guest THEN
    SELECT g.quiz_id, q.creator_id, q.title, g.guest_id, g.total_questions, g.score,
           g.review_status
      INTO v_quiz_id, v_creator_id, v_quiz_title, v_taker_id, v_total_questions, v_old_score,
           v_review_status
      FROM public.guest_quiz_attempts g
      JOIN public.quizzes q ON q.id = g.quiz_id
     WHERE g.id = p_completion_id
     FOR UPDATE;
  ELSE
    SELECT c.quiz_id, q.creator_id, q.title, c.taker_id, c.total_questions, c.score,
           COALESCE(c.essay_xp_credited, 0), c.review_status
      INTO v_quiz_id, v_creator_id, v_quiz_title, v_taker_id, v_total_questions, v_old_score, v_credited,
           v_review_status
      FROM public.completions c
      JOIN public.quizzes q ON q.id = c.quiz_id
     WHERE c.id = p_completion_id
     FOR UPDATE;
  END IF;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Attempt not found';
  END IF;

  -- Security authorization check
  IF NOT v_is_admin AND v_creator_id <> v_caller_id THEN
    RAISE EXCEPTION 'Unauthorized: only the quiz creator or admin may grade attempts' USING ERRCODE = '42501';
  END IF;

  -- Pending only: a second grading must not move the score (or pay XP)
  -- again. The mobile _for twin already refuses this; the web door now
  -- matches. Pending status is only ever set for a manual essay with
  -- text, so this also keeps non-essay attempts out of this RPC.
  IF v_review_status IS DISTINCT FROM 'pending_creator_review' THEN
    RAISE EXCEPTION 'already_reviewed' USING ERRCODE = 'P0001';
  END IF;

  -- Nobody grades their own attempt; an admin still can.
  IF NOT v_is_admin AND v_taker_id = v_caller_id THEN
    RAISE EXCEPTION 'cannot_grade_own_attempt' USING ERRCODE = '42501';
  END IF;

  IF char_length(COALESCE(p_feedback, '')) > 2000 THEN
    RAISE EXCEPTION 'feedback_too_long' USING ERRCODE = '22023';
  END IF;

  IF p_awarded_score IS NULL OR p_awarded_score < 0 OR p_awarded_score > v_total_questions THEN
    RAISE EXCEPTION 'Invalid score: must be between 0 and total questions (%)', v_total_questions;
  END IF;

  IF p_is_guest THEN
    UPDATE public.guest_quiz_attempts
       SET score = p_awarded_score,
           review_status = 'completed',
           creator_feedback = COALESCE(p_feedback, ''),
           reviewed_at = now(),
           reviewed_by = v_caller_id
     WHERE id = p_completion_id;

    -- Update is_best
    UPDATE public.guest_quiz_attempts SET is_best = false WHERE quiz_id = v_quiz_id AND guest_id = v_taker_id;
    UPDATE public.guest_quiz_attempts SET is_best = true
     WHERE id = (
       SELECT id FROM public.guest_quiz_attempts
        WHERE quiz_id = v_quiz_id AND guest_id = v_taker_id
        ORDER BY score DESC, created_at ASC LIMIT 1
     );
  ELSE
    PERFORM set_config('quizspace.internal_completion_write', 'on', true);
    UPDATE public.completions
       SET score = p_awarded_score,
           review_status = 'completed',
           creator_feedback = COALESCE(p_feedback, ''),
           reviewed_at = now(),
           reviewed_by = v_caller_id
     WHERE id = p_completion_id;

    -- Update is_best
    UPDATE public.completions SET is_best = false WHERE quiz_id = v_quiz_id AND taker_id = v_taker_id;
    UPDATE public.completions SET is_best = true
     WHERE id = (
       SELECT id FROM public.completions
        WHERE quiz_id = v_quiz_id AND taker_id = v_taker_id
        ORDER BY score DESC, created_at ASC LIMIT 1
     );

    -- Award XP only for the part of the score that has never been credited to this
    -- attempt. essay_xp_credited is the high-water mark, so lowering a grade and raising
    -- it again mints nothing.
    IF p_awarded_score > v_credited THEN
      v_new_xp := (p_awarded_score - v_credited) * 10;
      PERFORM set_config('app.allow_progression_update', 'on', true);
      UPDATE public.users SET xp = COALESCE(xp, 0) + v_new_xp, updated_at = now()
       WHERE uid = v_taker_id;
      PERFORM set_config('app.allow_progression_update', 'off', true);
      UPDATE public.completions SET essay_xp_credited = p_awarded_score
       WHERE id = p_completion_id;
    END IF;
    PERFORM set_config('quizspace.internal_completion_write', 'off', true);

    -- Optional notification insertion
    BEGIN
      INSERT INTO public.notifications (user_id, title, body, link, type)
      VALUES (
        v_taker_id,
        'تم تصحيح إجابتك المقالية ✨',
        'قام منشئ الاختبار «' || v_quiz_title || '» بمراجعة إجابتك المقالية ورصد درجتك النهائية: ' || p_awarded_score || ' من ' || v_total_questions,
        '/quiz/' || v_quiz_id,
        'quiz'
      );
    EXCEPTION WHEN OTHERS THEN
      -- Notification failure does not abort the grading transaction
      NULL;
    END;
  END IF;

  RETURN true;
EXCEPTION WHEN OTHERS THEN
  PERFORM set_config('quizspace.internal_completion_write', 'off', true);
  PERFORM set_config('app.allow_progression_update', 'off', true);
  RAISE;
END;
$function$;

REVOKE ALL ON FUNCTION public.grade_quiz_essay_attempt(text, boolean, integer, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.grade_quiz_essay_attempt(text, boolean, integer, text) TO authenticated;

CREATE OR REPLACE FUNCTION public.check_quiz_answer(p_quiz_id text, p_question_index integer, p_selected_index integer, p_actor_uid text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'private', 'pg_temp'
AS $function$
declare
  v_service boolean := coalesce(auth.role(), '') = 'service_role';
  v_uid text;
  v_sheet jsonb;
  v_question jsonb;
  v_key integer;
  v_budget integer;
  v_used integer;
  v_window timestamptz;
  v_row public.quizzes%ROWTYPE;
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

  -- A non-public or classroom quiz is reachable only by its creator or a
  -- student of that classroom; everyone else gets the same answer as a
  -- quiz that does not exist.
  select * into v_row from public.quizzes q where q.id = p_quiz_id;
  if not found
     or ((coalesce(v_row.distribution_routing, 'public') <> 'public' or v_row.classroom_id is not null)
         and v_row.creator_id is distinct from v_uid
         and not exists (select 1 from public.classroom_students cs
                          where cs.class_id = v_row.classroom_id and cs.student_id = v_uid)) then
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
$function$;

REVOKE ALL ON FUNCTION public.check_quiz_answer(text, integer, integer, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.check_quiz_answer(text, integer, integer, text) TO authenticated, service_role;

CREATE OR REPLACE FUNCTION public.prime_quiz_answers(p_quiz_id text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'private', 'pg_temp'
AS $function$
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

  -- Only a paper the caller could open anyway gets warmed: public for a
  -- visitor, and for a member also their own or their classroom's quiz.
  -- Anything else answers like a missing quiz, so this cannot be used to
  -- probe whether a private quiz exists.
  if (coalesce(v_quiz.distribution_routing, 'public') <> 'public' or v_quiz.classroom_id is not null)
     and v_quiz.creator_id is distinct from auth.uid()::text
     and not exists (select 1 from public.classroom_students cs
                      where cs.class_id = v_quiz.classroom_id
                        and cs.student_id = auth.uid()::text) then
    raise exception 'quiz_not_found' using errcode = 'P0002';
  end if;

  v_sheet := private.quiz_answer_sheet(p_quiz_id);
  return jsonb_build_object(
    'quiz_id', p_quiz_id,
    'question_count', jsonb_array_length(v_sheet)
  );
end;
$function$;

REVOKE ALL ON FUNCTION public.prime_quiz_answers(text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.prime_quiz_answers(text) TO anon, authenticated, service_role;

CREATE OR REPLACE FUNCTION public.submit_quiz_attempt_v2(p_quiz_id text, p_taker_id text, p_taker_name text, p_answers jsonb, p_rating integer DEFAULT NULL::integer, p_feedback text DEFAULT ''::text, p_essay_answers jsonb DEFAULT NULL::jsonb, p_client_attempt_key text DEFAULT NULL::text)
 RETURNS TABLE(id text, quiz_id text, taker_id text, taker_name text, score integer, total_questions integer, rating integer, feedback text, created_at timestamp with time zone, attempt_number integer, is_best boolean, xp_awarded integer, review_status text)
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
  v_quiz_id TEXT := trim(COALESCE(p_quiz_id,''));
  v_questions JSONB;
  v_completion_id TEXT;
  v_total_questions INTEGER;
  v_attempt_number INTEGER;
  v_previous_best INTEGER;
  v_score INTEGER;
  v_xp_awarded INTEGER := 0;
  v_reward_result JSONB;
  v_is_best BOOLEAN;
  v_quiz_title TEXT;
  v_has_essay BOOLEAN := FALSE;
  v_essay_mode TEXT := 'manual';
  v_has_essay_text BOOLEAN := FALSE;
  v_review_status TEXT := 'completed';
  v_attempt_key TEXT := NULLIF(trim(COALESCE(p_client_attempt_key,'')), '');
  v_existing_id TEXT;
  v_conflict BOOLEAN := FALSE;
  v_creator_id TEXT;
  v_routing TEXT;
  v_classroom_id TEXT;
BEGIN
  IF auth.uid() IS NULL OR auth.uid()::TEXT <> p_taker_id THEN
    RAISE EXCEPTION 'Not authorized' USING ERRCODE = '42501';
  END IF;
  IF v_quiz_id = '' OR char_length(v_quiz_id) > 200 THEN RAISE EXCEPTION 'Invalid quiz'; END IF;
  IF p_taker_name IS NULL OR char_length(trim(p_taker_name)) NOT BETWEEN 1 AND 120 THEN
    RAISE EXCEPTION 'Invalid taker name';
  END IF;
  IF p_rating IS NOT NULL AND (p_rating < 1 OR p_rating > 5) THEN RAISE EXCEPTION 'Invalid rating'; END IF;
  IF char_length(COALESCE(p_feedback,'')) > 2000 THEN RAISE EXCEPTION 'Feedback is too long'; END IF;
  IF v_attempt_key IS NOT NULL AND char_length(v_attempt_key) > 120 THEN RAISE EXCEPTION 'Invalid attempt key'; END IF;
  IF COALESCE((SELECT sum(char_length(e.value)) FROM jsonb_each_text(
        CASE WHEN jsonb_typeof(p_essay_answers) = 'object' THEN p_essay_answers ELSE '{}'::jsonb END) e), 0) > 60000 THEN
    RAISE EXCEPTION 'إجاباتك المقالية طويلة جدًا، قصّرها شوية وحاول تاني' USING ERRCODE = '22023';
  END IF;

  -- Idempotency: a repeated submit of the same attempt returns the completion that
  -- already exists, so a double tap cannot award the points twice.
  IF v_attempt_key IS NOT NULL THEN
    SELECT c.id INTO v_existing_id
      FROM public.completions c
     WHERE c.taker_id = p_taker_id AND c.client_attempt_key = v_attempt_key
     LIMIT 1;
    IF v_existing_id IS NOT NULL THEN
      RETURN QUERY
      SELECT c.id,c.quiz_id,c.taker_id,c.taker_name,c.score,c.total_questions,c.rating,c.feedback,
             c.created_at,c.attempt_number,c.is_best,0,c.review_status
      FROM public.completions c WHERE c.id=v_existing_id;
      RETURN;
    END IF;
  END IF;

  SELECT q.title,q.questions,COALESCE(jsonb_array_length(q.questions),0),
         EXISTS(SELECT 1 FROM jsonb_array_elements(COALESCE(q.questions,'[]'::JSONB)) x WHERE x->>'type'='essay'),
         COALESCE(NULLIF(q.essay_grading_mode,''),'manual'),
         q.creator_id, COALESCE(q.distribution_routing,'public'), q.classroom_id
    INTO v_quiz_title,v_questions,v_total_questions,v_has_essay,v_essay_mode,
         v_creator_id,v_routing,v_classroom_id
    FROM public.quizzes q WHERE q.id=v_quiz_id FOR SHARE;
  IF NOT FOUND OR v_total_questions <= 0 THEN RAISE EXCEPTION 'Quiz not found'; END IF;

  -- A non-public or classroom quiz accepts submits only from its creator
  -- or a student of that classroom.
  IF (v_routing <> 'public' OR v_classroom_id IS NOT NULL)
     AND v_creator_id IS DISTINCT FROM p_taker_id
     AND NOT EXISTS (SELECT 1 FROM public.classroom_students cs
                      WHERE cs.class_id = v_classroom_id AND cs.student_id = p_taker_id) THEN
    RAISE EXCEPTION 'Quiz not found';
  END IF;

  -- Scripted-speed farming curb only: 60 submits an hour per member is
  -- far above human solving; retakes themselves stay unlimited.
  IF (SELECT count(*) FROM public.completions c
       WHERE c.taker_id = p_taker_id AND c.created_at > now() - interval '1 hour') >= 60 THEN
    RAISE EXCEPTION 'حلّيت اختبارات كتير في وقت قصير، استنى شوية وكمل بعدين' USING ERRCODE = '42900';
  END IF;

  v_score := public.quizspace_score_objective_answers(v_questions,p_answers);
  -- A manual-mode essay quiz is queued only when the taker actually wrote something to read.
  -- AI-graded essays are decided in the taker's own session (and nothing would ever clear a
  -- queued row), so they never queue. An empty essay has nothing for the creator to grade.
  IF v_has_essay AND v_essay_mode = 'manual' THEN
    SELECT EXISTS (
      SELECT 1
        FROM jsonb_array_elements(COALESCE(v_questions,'[]'::JSONB)) WITH ORDINALITY AS qe(question, ordinal)
       WHERE qe.question->>'type' = 'essay'
         AND char_length(btrim(COALESCE(p_essay_answers->>((qe.ordinal-1)::TEXT),''))) > 0
    ) INTO v_has_essay_text;
    IF v_has_essay_text THEN
      v_review_status := 'pending_creator_review';
    END IF;
  END IF;

  SELECT count(*)::INTEGER,COALESCE(max(c.score),0)
    INTO v_attempt_number,v_previous_best
    FROM public.completions c
   WHERE c.quiz_id=v_quiz_id AND c.taker_id=p_taker_id;
  v_attempt_number := v_attempt_number + 1;
  v_is_best := v_attempt_number=1 OR v_score>v_previous_best;

  v_completion_id := 'comp_'||extract(epoch FROM clock_timestamp())::BIGINT||'_'||substr(md5(random()::TEXT),1,10);
  PERFORM set_config('quizspace.internal_completion_write','on',TRUE);

  BEGIN
    IF v_is_best THEN
      UPDATE public.completions AS existing_completion SET is_best=FALSE
      WHERE existing_completion.quiz_id=v_quiz_id AND existing_completion.taker_id=p_taker_id;
    END IF;

    INSERT INTO public.completions(
      id,quiz_id,quiz_title,taker_id,taker_name,score,total_questions,
      rating,feedback,attempt_number,is_best,essay_answers,review_status,client_attempt_key
    ) VALUES (
      v_completion_id,v_quiz_id,v_quiz_title,p_taker_id,trim(p_taker_name),v_score,v_total_questions,
      p_rating,COALESCE(p_feedback,''),v_attempt_number,v_is_best,p_essay_answers,v_review_status,v_attempt_key
    );
  EXCEPTION WHEN unique_violation THEN
    -- A concurrent submit with the same key won the race; return its row instead.
    v_conflict := TRUE;
    SELECT c.id INTO v_existing_id
      FROM public.completions c
     WHERE c.taker_id = p_taker_id AND c.client_attempt_key = v_attempt_key
     LIMIT 1;
  END;

  PERFORM set_config('quizspace.internal_completion_write','off',TRUE);

  IF v_conflict THEN
    IF v_existing_id IS NOT NULL THEN
      RETURN QUERY
      SELECT c.id,c.quiz_id,c.taker_id,c.taker_name,c.score,c.total_questions,c.rating,c.feedback,
             c.created_at,c.attempt_number,c.is_best,0,c.review_status
      FROM public.completions c WHERE c.id=v_existing_id;
      RETURN;
    END IF;
    RAISE EXCEPTION 'Attempt conflict';
  END IF;

  -- Award points and XP exactly once through the canonical reward ledger.
  v_reward_result := public.award_quiz_completion_rewards(v_completion_id);
  v_xp_awarded := COALESCE((v_reward_result->>'points_awarded')::INTEGER,0) * 10;

  RETURN QUERY
  SELECT c.id,c.quiz_id,c.taker_id,c.taker_name,c.score,c.total_questions,c.rating,c.feedback,
         c.created_at,c.attempt_number,c.is_best,v_xp_awarded,c.review_status
  FROM public.completions c WHERE c.id=v_completion_id;
EXCEPTION WHEN OTHERS THEN
  PERFORM set_config('quizspace.internal_completion_write','off',TRUE);
  PERFORM set_config('app.allow_progression_update','off',TRUE);
  RAISE;
END;
$function$;

CREATE OR REPLACE FUNCTION public.submit_guest_quiz_attempt_v2(p_quiz_id text, p_guest_id text, p_guest_name text, p_answers jsonb, p_client_attempt_key text, p_rating integer DEFAULT NULL::integer, p_feedback text DEFAULT ''::text, p_essay_answers jsonb DEFAULT NULL::jsonb)
 RETURNS TABLE(id text, quiz_id text, taker_id text, taker_name text, score integer, total_questions integer, rating integer, feedback text, created_at timestamp with time zone, attempt_number integer, is_best boolean, review_status text)
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
  v_questions JSONB;
  v_total_questions INTEGER;
  v_score INTEGER;
  v_attempt_number INTEGER;
  v_previous_best INTEGER;
  v_id TEXT;
  v_name TEXT := trim(COALESCE(p_guest_name,''));
  v_has_essay BOOLEAN := FALSE;
  v_essay_mode TEXT := 'manual';
  v_has_essay_text BOOLEAN := FALSE;
  v_review_status TEXT := 'completed';
  v_inserted BOOLEAN := FALSE;
BEGIN
  IF auth.uid() IS NOT NULL THEN RAISE EXCEPTION 'Guest submission requires an anonymous session'; END IF;
  IF p_quiz_id IS NULL OR char_length(trim(p_quiz_id))=0 OR char_length(p_quiz_id)>200 THEN RAISE EXCEPTION 'Invalid quiz'; END IF;
  IF p_guest_id IS NULL OR p_guest_id !~ '^user-guest-[A-HJ-NP-Z2-9]{6}$' THEN RAISE EXCEPTION 'Invalid guest identity'; END IF;
  IF char_length(v_name) NOT BETWEEN 1 AND 120 THEN RAISE EXCEPTION 'Invalid guest name'; END IF;
  IF p_client_attempt_key IS NULL OR char_length(p_client_attempt_key) NOT BETWEEN 16 AND 120 THEN RAISE EXCEPTION 'Invalid attempt key'; END IF;
  IF p_rating IS NOT NULL AND (p_rating<1 OR p_rating>5) THEN RAISE EXCEPTION 'Invalid rating'; END IF;
  IF char_length(COALESCE(p_feedback,''))>2000 THEN RAISE EXCEPTION 'Feedback is too long'; END IF;
  IF COALESCE((SELECT sum(char_length(e.value)) FROM jsonb_each_text(
        CASE WHEN jsonb_typeof(p_essay_answers) = 'object' THEN p_essay_answers ELSE '{}'::jsonb END) e), 0) > 60000 THEN
    RAISE EXCEPTION 'إجاباتك المقالية طويلة جدًا، قصّرها شوية وحاول تاني' USING ERRCODE = '22023';
  END IF;

  SELECT q.questions,COALESCE(jsonb_array_length(q.questions),0),
         EXISTS(SELECT 1 FROM jsonb_array_elements(COALESCE(q.questions,'[]'::JSONB)) x WHERE x->>'type'='essay'),
         COALESCE(NULLIF(q.essay_grading_mode,''),'manual')
    INTO v_questions,v_total_questions,v_has_essay,v_essay_mode
    FROM public.quizzes q WHERE q.id=p_quiz_id
      AND COALESCE(q.distribution_routing,'public')='public' AND q.classroom_id IS NULL
    FOR SHARE;
  IF NOT FOUND OR v_total_questions<=0 THEN RAISE EXCEPTION 'Quiz not found'; END IF;

  -- Scripted-speed curb: 20 new guest submits an hour per guest id.
  -- Idempotent retries of an existing attempt are not new submits and
  -- are checked below, so they never trip this.
  IF NOT EXISTS (SELECT 1 FROM public.guest_quiz_attempts g
                  WHERE g.guest_id=p_guest_id AND g.quiz_id=p_quiz_id
                    AND g.client_attempt_key=p_client_attempt_key)
     AND (SELECT count(*) FROM public.guest_quiz_attempts g
           WHERE g.guest_id=p_guest_id AND g.created_at > now() - interval '1 hour') >= 20 THEN
    RAISE EXCEPTION 'حلّيت اختبارات كتير في وقت قصير، استنى شوية وكمل بعدين' USING ERRCODE = '42900';
  END IF;

  v_score := public.quizspace_score_objective_answers(v_questions,p_answers);
  -- Same rule as submit_quiz_attempt_v2: queue only a manual-mode essay that the guest
  -- actually wrote. AI-graded essays are decided in the guest's own session, and a blank
  -- essay has nothing for the creator to read.
  IF v_has_essay AND v_essay_mode = 'manual' THEN
    SELECT EXISTS (
      SELECT 1
        FROM jsonb_array_elements(COALESCE(v_questions,'[]'::JSONB)) WITH ORDINALITY AS qe(question, ordinal)
       WHERE qe.question->>'type' = 'essay'
         AND char_length(btrim(COALESCE(p_essay_answers->>((qe.ordinal-1)::TEXT),''))) > 0
    ) INTO v_has_essay_text;
    IF v_has_essay_text THEN
      v_review_status := 'pending_creator_review';
    END IF;
  END IF;

  PERFORM pg_advisory_xact_lock(hashtextextended(p_guest_id||':'||p_quiz_id,0));
  SELECT g.id INTO v_id FROM public.guest_quiz_attempts g
  WHERE g.guest_id=p_guest_id AND g.quiz_id=p_quiz_id AND g.client_attempt_key=p_client_attempt_key
  LIMIT 1;

  IF v_id IS NULL THEN
    SELECT count(*)::INTEGER,COALESCE(max(g.score),0)
      INTO v_attempt_number,v_previous_best
      FROM public.guest_quiz_attempts g WHERE g.quiz_id=p_quiz_id AND g.guest_id=p_guest_id;
    v_attempt_number := v_attempt_number+1;
    v_id := 'guestcomp_'||extract(epoch FROM clock_timestamp())::BIGINT||'_'||substr(md5(random()::TEXT),1,10);
    INSERT INTO public.guest_quiz_attempts(
      id,quiz_id,guest_id,guest_name,score,total_questions,rating,feedback,
      attempt_number,is_best,client_attempt_key,essay_answers,review_status
    ) VALUES (
      v_id,p_quiz_id,p_guest_id,v_name,v_score,v_total_questions,p_rating,COALESCE(p_feedback,''),
      v_attempt_number,(v_attempt_number=1 OR v_score>v_previous_best),p_client_attempt_key,p_essay_answers,v_review_status
    );
    v_inserted := TRUE;
  ELSE
    UPDATE public.guest_quiz_attempts g
    SET rating=COALESCE(p_rating,g.rating),
        feedback=CASE WHEN char_length(COALESCE(p_feedback,''))>0 THEN p_feedback ELSE g.feedback END,
        guest_name=v_name,
        essay_answers=COALESCE(p_essay_answers,g.essay_answers)
    WHERE g.id=v_id;
  END IF;

  IF v_inserted THEN
    UPDATE public.guest_quiz_attempts current_attempt SET is_best=FALSE
    WHERE current_attempt.quiz_id=p_quiz_id AND current_attempt.guest_id=p_guest_id
      AND current_attempt.id<>v_id
      AND current_attempt.score<(SELECT new_attempt.score FROM public.guest_quiz_attempts new_attempt WHERE new_attempt.id=v_id);
  END IF;

  RETURN QUERY
  SELECT g.id,g.quiz_id,g.guest_id,g.guest_name,g.score,g.total_questions,g.rating,g.feedback,
         g.created_at,g.attempt_number,g.is_best,g.review_status
  FROM public.guest_quiz_attempts g WHERE g.id=v_id;
END;
$function$;

CREATE OR REPLACE FUNCTION public.get_public_completions_by_quiz(p_quiz_id text)
 RETURNS TABLE(id text, quiz_id text, quiz_title text, taker_id text, taker_name text, score integer, total_questions integer, rating integer, created_at timestamp with time zone, attempt_number integer, is_best boolean)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
  SELECT c.id, c.quiz_id, c.quiz_title, c.taker_id, c.taker_name, c.score, c.total_questions, c.rating, c.created_at, c.attempt_number, c.is_best
    FROM public.completions c WHERE c.quiz_id = p_quiz_id AND EXISTS (SELECT 1 FROM public.quizzes q WHERE q.id = c.quiz_id AND COALESCE(q.distribution_routing,'public') = 'public' AND q.classroom_id IS NULL AND COALESCE(q.visibility,'public') = 'public')
  UNION ALL
  SELECT g.id, g.quiz_id, q.title, g.guest_id, g.guest_name, g.score, g.total_questions, g.rating, g.created_at, g.attempt_number, g.is_best
    FROM public.guest_quiz_attempts g JOIN public.quizzes q ON q.id = g.quiz_id WHERE g.quiz_id = p_quiz_id AND COALESCE(q.distribution_routing,'public') = 'public' AND q.classroom_id IS NULL AND COALESCE(q.visibility,'public') = 'public'
  ORDER BY created_at DESC LIMIT 500;
$function$;

CREATE OR REPLACE FUNCTION public.get_public_completions_by_user(p_user_id text)
 RETURNS TABLE(id text, quiz_id text, quiz_title text, taker_id text, taker_name text, score integer, total_questions integer, rating integer, created_at timestamp with time zone, attempt_number integer, is_best boolean)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
  SELECT c.id, c.quiz_id, c.quiz_title, c.taker_id, c.taker_name,
         c.score, c.total_questions, c.rating, c.created_at,
         c.attempt_number, c.is_best
    FROM public.completions c
   WHERE c.taker_id = p_user_id AND EXISTS (SELECT 1 FROM public.quizzes q WHERE q.id = c.quiz_id AND COALESCE(q.distribution_routing,'public') = 'public' AND q.classroom_id IS NULL AND COALESCE(q.visibility,'public') = 'public')
   ORDER BY c.created_at DESC
   LIMIT 500;
$function$;

CREATE OR REPLACE FUNCTION public.get_public_recent_completions(p_limit integer DEFAULT 10)
 RETURNS TABLE(id text, quiz_id text, quiz_title text, taker_id text, taker_name text, score integer, total_questions integer, rating integer, created_at timestamp with time zone, attempt_number integer, is_best boolean)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
  SELECT x.id, x.quiz_id, x.quiz_title, x.taker_id, x.taker_name, x.score, x.total_questions, x.rating, x.created_at, x.attempt_number, x.is_best
    FROM (
      SELECT c.id, c.quiz_id, c.quiz_title, c.taker_id, c.taker_name, c.score, c.total_questions, c.rating, c.created_at, c.attempt_number, c.is_best FROM public.completions c WHERE EXISTS (SELECT 1 FROM public.quizzes q WHERE q.id = c.quiz_id AND COALESCE(q.distribution_routing,'public') = 'public' AND q.classroom_id IS NULL AND COALESCE(q.visibility,'public') = 'public')
      UNION ALL
      SELECT g.id, g.quiz_id, q.title, g.guest_id, g.guest_name, g.score, g.total_questions, g.rating, g.created_at, g.attempt_number, g.is_best FROM public.guest_quiz_attempts g JOIN public.quizzes q ON q.id = g.quiz_id WHERE COALESCE(q.distribution_routing,'public') = 'public' AND q.classroom_id IS NULL AND COALESCE(q.visibility,'public') = 'public'
    ) x ORDER BY x.created_at DESC LIMIT LEAST(50, GREATEST(1, COALESCE(p_limit, 10)));
$function$;

CREATE OR REPLACE FUNCTION public.get_public_best_score(p_quiz_id text)
 RETURNS integer
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
  SELECT GREATEST(COALESCE((SELECT MAX(c.score) FROM public.completions c WHERE c.quiz_id = p_quiz_id AND EXISTS (SELECT 1 FROM public.quizzes q WHERE q.id = c.quiz_id AND COALESCE(q.distribution_routing,'public') = 'public' AND q.classroom_id IS NULL AND COALESCE(q.visibility,'public') = 'public')), 0), COALESCE((SELECT MAX(g.score) FROM public.guest_quiz_attempts g WHERE g.quiz_id = p_quiz_id AND EXISTS (SELECT 1 FROM public.quizzes q WHERE q.id = g.quiz_id AND COALESCE(q.distribution_routing,'public') = 'public' AND q.classroom_id IS NULL AND COALESCE(q.visibility,'public') = 'public')), 0))::INTEGER;
$function$;

REVOKE ALL ON FUNCTION public.get_public_completions_by_quiz(text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.get_public_completions_by_quiz(text) TO anon, authenticated;
REVOKE ALL ON FUNCTION public.get_public_completions_by_user(text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.get_public_completions_by_user(text) TO anon, authenticated;
REVOKE ALL ON FUNCTION public.get_public_recent_completions(integer) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.get_public_recent_completions(integer) TO anon, authenticated;
REVOKE ALL ON FUNCTION public.get_public_best_score(text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.get_public_best_score(text) TO anon, authenticated;

NOTIFY pgrst, 'reload schema';
