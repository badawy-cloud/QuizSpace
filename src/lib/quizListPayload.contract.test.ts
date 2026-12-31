import { readFileSync } from 'node:fs';
import { describe, expect, it } from 'vitest';

const db = readFileSync(new URL('./db.ts', import.meta.url), 'utf8');
const card = readFileSync(new URL('../components/InteractiveQuizCard.tsx', import.meta.url), 'utf8');
const mockExam = readFileSync(new URL('../components/MockExamPanel.tsx', import.meta.url), 'utf8');
const migration = readFileSync(
  new URL('../../supabase/migrations/20261210083000_quizzes_question_count.sql', import.meta.url),
  'utf8',
);

describe('quiz list payload contract', () => {
  it('asks the catalog for the stored count instead of the questions array', () => {
    const listColumns = db.slice(db.indexOf('const QUIZ_LIST_COLUMNS'), db.indexOf('].join'));
    expect(listColumns).toContain("'question_count'");
    expect(listColumns).not.toContain("'questions'");
    expect(db).toContain('return fetchQuizCatalog(QUIZ_LIST_COLUMNS)');
  });

  it('keeps the generated column the count comes from', () => {
    expect(migration).toContain('generated always as (jsonb_array_length(questions)) stored');
  });

  it('loads one card\'s questions only when a panel needs them, and without the key unless the viewer owns the quiz', () => {
    // Pinned as the exact call on purpose: dropping the play flag would put a player back
    // on the column that still carries the answers, and a prefix match would pass for both
    // the right and the wrong call.
    expect(card).toContain('const viewerOwnsQuiz = !!currentUserId && quiz.creatorId === currentUserId;');
    expect(card).toContain('getQuizQuestions(quiz.id, { play: !viewerOwnsQuiz })');
    expect(card).not.toContain('getQuizQuestions(quiz.id)');
    expect(card).not.toContain('previewPanel');
  });

  it('deals the mock exam on the server instead of reading every question', () => {
    expect(mockExam).toContain('startServerMockExam(subject, effectiveCount)');
    expect(mockExam).toContain('scoreServerMockExam(');
    expect(mockExam).not.toContain('getQuizzesWithQuestions');
    expect(db).not.toContain('getQuizzesWithQuestions');
    expect(db).toContain("supabase.rpc('mock_exam_start'");
  });
});

describe('player reads the served payload, not the questions column', () => {
  it('serves a player from the owner RPC, then the keyless play payload', () => {
    const player = db.slice(db.indexOf('export async function getPlayerQuiz'), db.indexOf('export async function getQuizById'));
    expect(player).toContain("supabase.rpc('get_owned_quiz_with_answers'");
    expect(player).toContain("supabase.rpc('get_quiz_entry'");
  });

  it('never reads the questions column directly', () => {
    const questions = db.slice(db.indexOf('export async function getQuizQuestions'), db.indexOf('export async function getQuizPlay'));
    expect(questions).toContain('await getPlayerQuiz(quizId)');
    expect(db).not.toContain("from('quizzes').select('questions')");
    expect(db).not.toContain("from('quizzes').select('*')");
    expect(db).toContain("supabase.rpc('get_quiz_entry'");
  });

  it('has the resolver play through the served payload for everyone', () => {
    const resolver = readFileSync(new URL('../components/QuizResolver.tsx', import.meta.url), 'utf8');
    expect(resolver).toContain('getQuizById(quizId, { play: true })');
    expect(resolver).not.toContain('getQuizById(quizId, { play: isGuest })');
  });
});
