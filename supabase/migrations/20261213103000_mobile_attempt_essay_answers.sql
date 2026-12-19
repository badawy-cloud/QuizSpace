-- A written answer, stored with the attempt it belongs to.
--
-- The mobile attempt function scores objective answers and knows nothing about
-- essays: the site's own submit_quiz_attempt_v2 takes p_essay_answers and this
-- path never did, so an essay answered on the phone was lost. Rather than
-- rewrite the scoring function, this records the written answers on the
-- completion the attempt just created, and marks the attempt as waiting for a
-- person when there is at least one.
--
-- Service role only: the app has no PostgREST session, so the session function
-- passes the uid it verified from the Firebase token. Ownership is checked here
-- against the completion's own taker.

create or replace function public.mobile_attempt_set_essays(
  p_completion_id text,
  p_taker_id text,
  p_essay_answers jsonb
)
returns boolean
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_has_essay boolean;
begin
  if p_taker_id is null or p_taker_id = '' then
    raise exception 'not_signed_in' using errcode = '42501';
  end if;
  if p_completion_id is null or p_completion_id = '' then
    raise exception 'missing_completion' using errcode = '22023';
  end if;
  if p_essay_answers is null or jsonb_typeof(p_essay_answers) <> 'object' then
    raise exception 'missing_essay_answers' using errcode = '22023';
  end if;

  v_has_essay := exists (
    select 1
      from jsonb_each_text(p_essay_answers) as answer(key, value)
     where length(btrim(answer.value)) > 0
  );

  update public.completions c
     set essay_answers = p_essay_answers,
         review_status = case
           when v_has_essay and c.review_status = 'completed' then 'pending_review'
           else c.review_status
         end
   where c.id = p_completion_id
     and c.taker_id = p_taker_id;

  if not found then
    raise exception 'attempt_not_found' using errcode = 'P0002';
  end if;

  return true;
end;
$$;

revoke all on function public.mobile_attempt_set_essays(text, text, jsonb) from public, anon, authenticated;
grant execute on function public.mobile_attempt_set_essays(text, text, jsonb) to service_role;

notify pgrst, 'reload schema';
