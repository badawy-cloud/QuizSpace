# Test rows on quiz-space: how to create a throwaway

On 2026-12-13 a lane created QA quizzes straight into `public.quizzes` and they
appeared on Explore for every member to see. The cause was in the product, not
only in the test: the catalog query read every row, so a quiz was public the
moment it existed.

## The rule now

`quizzes.visibility` is `public` or `unlisted`, and it defaults to `public`.
The two public catalogs skip anything that is not `public`:

- the web catalog, `fetchQuizCatalog` in `src/lib/db.ts`
- the app catalog, `loadPublicQuizzes` in `supabase/functions/mobile-firebase-session-v2`

Reads by id, a member's own profile listing and the admin panel are untouched,
so an unlisted quiz can still be opened, edited and deleted by its id.

## Creating a throwaway

Insert it with `visibility = 'unlisted'`:

```sql
insert into public.quizzes (id, title, description, creator_id, creator_name,
                            questions, time_limit, category, created_at, visibility)
values ('quiz-qa-<what-it-is>', 'QA <what it proves>', 'Throwaway, safe to delete.',
        '<actor uid>', '<actor name>', '[]'::jsonb, 0, 'عام', now(), 'unlisted');
```

Then, before you report:

1. `select count(*) from public.quizzes where visibility = 'public'` before and after: the number must not move.
2. Check the live Explore page text for the title, not only the table.
3. Delete the row when the proof is done, and confirm the feed again.

## Rules that came out of it

- Never use the owner's account or quizzes. For an admin-path proof, flip the QA
  test account's `is_admin` for the length of the run, record the value before
  and after, and put it back.
- A quiz must belong to a real `users` row (`quizzes.creator_id` has a foreign
  key), so "no account" is not an option; a dormant test account is.
- Anything an emulator drive deletes or edits is named by a workflow input and is
  empty by default, so an unasked-for run touches nothing.
