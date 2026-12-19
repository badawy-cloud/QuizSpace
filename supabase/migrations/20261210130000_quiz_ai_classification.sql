-- AI classification of quizzes: one subject category plus a few topic tags.
--
-- The category column already existed but almost every row sat on its default
-- 'عام' (67 of 87 at the time of writing) and the rest held whatever the
-- creator typed, including a channel name ('Cosmo AI'). This adds the state the
-- classifier needs, maps the legacy values onto the taxonomy, and leaves a
-- partial index for the worker's sweep to find unclassified rows cheaply.
--
-- Additive only: no column is dropped, no quiz content is touched.

alter table public.quizzes
  add column if not exists tags text[] not null default '{}',
  add column if not exists category_source text,
  add column if not exists classified_at timestamptz,
  add column if not exists classification_attempts integer not null default 0,
  add column if not exists classification_error text;

comment on column public.quizzes.category_source is
  'ai = assigned by the classifier; manual = chosen by the creator; fallback = the classifier could not tell, the quiz stays عام; null = not classified yet';
comment on column public.quizzes.tags is
  'Short topic tags from the classifier, for finding quizzes; empty when unclassified.';

-- The sweep asks for exactly this shape: filed as عام, never classified, still under the attempt cap.
create index if not exists quizzes_needs_classification_idx
  on public.quizzes (created_at desc)
  where category_source is null and category = 'عام';

-- Legacy values, in one place. 'Cosmo AI' was never a subject - it is the channel
-- that created the quiz - so those rows go back to unclassified and get a real
-- category from the sweep.
update public.quizzes
   set category = 'عام',
       category_source = null,
       classified_at = null,
       classification_attempts = 0,
       classification_error = null
 where category = 'Cosmo AI';

update public.quizzes set category = 'الحاسوب والبرمجة', category_source = 'manual' where category = 'برمجة وتقنية';
update public.quizzes set category = 'الذكاء الاصطناعي والبيانات', category_source = 'manual' where category = 'ذكاء اصطناعي';
update public.quizzes set category = 'الطب والصحة', category_source = 'manual' where category = 'Meat Control';

-- A category a person picked is theirs: remember that, and clear the AI state so a
-- later sweep never overwrites it. The classifier's own writes set category_source
-- in the same statement, which is how this trigger tells the two apart.
create or replace function public.quiz_category_source_guard()
returns trigger
language plpgsql
as $function$
begin
  if new.category is distinct from old.category
     and new.category_source is not distinct from old.category_source then
    if coalesce(btrim(new.category), '') in ('', 'عام') then
      -- Back to the placeholder: unclassified again, ready for the sweep.
      new.category_source := null;
      new.classified_at := null;
      new.classification_attempts := 0;
      new.classification_error := null;
      new.tags := '{}';
    else
      new.category_source := 'manual';
      new.classified_at := null;
    end if;
  end if;
  return new;
end;
$function$;

drop trigger if exists quiz_category_source_guard on public.quizzes;
create trigger quiz_category_source_guard
  before update on public.quizzes
  for each row
  execute function public.quiz_category_source_guard();

-- Server-side only: the sweep and the fast-path route write through the service role.
revoke all on function public.quiz_category_source_guard() from public;
