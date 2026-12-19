-- ------------------------------------------------------------- quiz visibility
--
-- Until now every row in quizzes was public the moment it existed: the catalog
-- query had no visibility filter, and RLS lets anyone read the table. A test row
-- therefore appeared on Explore for as long as it lived, which is how QA
-- throwaways ended up on a feed real students browse.
--
-- This adds the missing state, and nothing else. The default is 'public', so
-- every row that exists today keeps exactly the visibility it has now, and a
-- write that says nothing about visibility stays public, the way members expect.
-- The column is not editable from the member UI in this change; it exists so a
-- row can be created without joining the public catalog.
--
-- Reads by id are untouched: a quiz is still readable by its own id (that is how
-- a member opens their own quiz), and the profile and admin listings are
-- untouched. Only the two public catalogs filter on it.

alter table public.quizzes
  add column if not exists visibility text not null default 'public';

alter table public.quizzes drop constraint if exists quizzes_visibility_check;
alter table public.quizzes
  add constraint quizzes_visibility_check check (visibility in ('public', 'unlisted'));

comment on column public.quizzes.visibility is
  'public = listed in Explore and the app catalog; unlisted = reachable by id only. Defaults to public.';
