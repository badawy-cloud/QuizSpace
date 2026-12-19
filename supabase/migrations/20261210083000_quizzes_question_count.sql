-- quizzes.question_count.
--
-- The explore page needs one number per card (how many questions a quiz has)
-- and nothing else from the questions array, but every row carries the whole
-- array, so the list request shipped about 344 KB compressed (1.5 MB raw) to
-- draw 87 cards. A stored generated column keeps the count beside the row, so
-- a list query can ask for id, title, created_at, question_count and skip the
-- array entirely (about 12 KB raw / 4 KB compressed for the same 87 cards).
--
-- The expression is fixed to the array length, so the count can never drift
-- from the questions it describes, and no client can write it.

alter table quizzes add column question_count int generated always as (jsonb_array_length(questions)) stored;
