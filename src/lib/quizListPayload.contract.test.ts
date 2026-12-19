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

  it('gives the mock exam its own full read instead of the catalog list', () => {
    expect(mockExam).toContain('getQuizzesWithQuestions()');
  });
});

describe('player reads the served payload, not the questions column', () => {
  it('serves a player from the owner RPC, then the keyless play payload', () => {
    const player = db.slice(db.indexOf('export async function getPlayerQuiz'), db.indexOf('export async function getQuizById'));
    expect(player).toContain("supabase.rpc('get_owned_quiz_with_answers'");
    expect(player).toContain('return getQuizPlay(id);');
  });

  it('tries the served payload before it reads the column', () => {
    const questions = db.slice(db.indexOf('export async function getQuizQuestions'), db.indexOf('export async function getQuizPlay'));
    expect(questions).toContain('await getPlayerQuiz(quizId)');
    expect(questions.indexOf('await getPlayerQuiz(quizId)')).toBeLessThan(questions.indexOf("from('quizzes').select('questions')"));
  });

  it('has the resolver play through the served payload for everyone', () => {
    const resolver = readFileSync(new URL('../components/QuizResolver.tsx', import.meta.url), 'utf8');
    expect(resolver).toContain('getQuizById(quizId, { play: true })');
    expect(resolver).not.toContain('getQuizById(quizId, { play: isGuest })');
  });
});
