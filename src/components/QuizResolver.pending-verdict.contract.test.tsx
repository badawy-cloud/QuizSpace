// What the solver actually renders for one option, in each of the three states
// a tap can land in: the verdict still in flight, then right, then wrong.
//
// The pending state is the one that used to lie - the pick was drawn with the
// wrong-answer styling while the line above said the answer was being checked.
// This renders the real component with the network stubbed, so the assertion is
// about the DOM the learner sees rather than about the source text.

// @vitest-environment jsdom
import React from 'react';
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import { cleanup, fireEvent, render, screen, waitFor } from '@testing-library/react';

// jsdom has neither observer; the component only uses them to notice scrolling.
class NoopObserver {
  observe() {}
  unobserve() {}
  disconnect() {}
  takeRecords() { return []; }
}
(globalThis as unknown as { IntersectionObserver: unknown }).IntersectionObserver = NoopObserver;
(globalThis as unknown as { ResizeObserver: unknown }).ResizeObserver = NoopObserver;

const rpc = vi.fn();

vi.mock('../lib/supabaseClient', () => ({
  supabase: {
    rpc: (...args: unknown[]) => rpc(...args),
    from: () => ({ select: () => ({ eq: () => ({ maybeSingle: async () => ({ data: null, error: null }) }) }) }),
    channel: () => ({ on: () => ({ subscribe: () => ({}) }) }),
    removeChannel: () => {},
    auth: { getUser: async () => ({ data: { user: null } }), getSession: async () => ({ data: { session: null } }) },
  },
}));

vi.mock('../lib/db', () => ({
  getQuizById: async () => ({
    id: 'quiz-test',
    title: 'اختبار',
    description: '',
    creatorId: 'creator',
    creatorName: 'Quiz Space',
    // Two questions on purpose: answering the last one finishes the attempt, so
    // a single-question quiz would land on the result screen instead of showing
    // the per-answer feedback this test is about.
    questions: [
      {
        id: 'q1',
        type: 'mcq',
        text: 'إيه عاصمة مصر؟',
        options: ['القاهرة', 'الإسكندرية', 'أسوان'],
        correctIndex: 0,
      },
      {
        id: 'q2',
        type: 'mcq',
        text: 'كام ضلع في المثلث؟',
        options: ['٣', '٤', '٥'],
        correctIndex: 0,
      },
    ],
    createdAt: '2026-12-10T00:00:00.000Z',
    totalPlays: 0,
    avgRating: 0,
    ratingsCount: 0,
    category: 'عام',
  }),
  getCompletionsByQuizId: async () => [],
  getBestScoreByQuizId: async () => null,
  getUserRatedQuestions: async () => [],
  getUserDailyQuizSlot: async () => null,
  submitQuizAttempt: async () => null,
  submitGuestQuizAttempt: async () => null,
  getQuizAnswerReview: async () => null,
  getGuestQuizAnswerReview: async () => null,
  updateCompletionReview: async () => {},
  updateGuestQuizAttemptReview: async () => {},
  rateQuestion: async () => {},
  planNameToDailyQuizTier: () => 'free',
  savePdfExport: async () => {},
  upsertQuizErrorBankItem: async () => {},
  createCommunityPost: async () => {},
}));

vi.mock('../context/AuthContext', () => ({
  useAuth: () => ({ user: { id: 'user-1', name: 'Tester' }, session: null, isAuthenticated: true, loading: false }),
  AuthProvider: ({ children }: { children: React.ReactNode }) => children,
}));

vi.mock('../lib/sound', () => ({ playNotificationSound: () => {} }));
vi.mock('../lib/chime', () => ({ playChimeSound: () => {} }));
vi.mock('canvas-confetti', () => ({ default: () => {} }));
vi.mock('../lib/pushNotifications', () => ({
  pushNotificationsManager: { register: async () => {}, unregister: async () => {}, isSupported: () => false },
}));
vi.mock('../lib/authFetch', () => ({ fetchWithAuth: async () => ({ ok: false, json: async () => ({}) }) }));
vi.mock('../services/openrouterService', () => ({ explainQuestionWithAI: async () => '' }));
vi.mock('../services/aiWorkerClient', () => ({ gradeEssayWithAI: async () => ({}) }));

import QuizResolver from './QuizResolver';

async function openQuiz() {
  render(
    <QuizResolver quizId="quiz-test" userId="user-1" userName="Tester" onGoHome={() => {}} lang="ar" />,
  );
  await waitFor(() => expect(screen.getAllByText('إيه عاصمة مصر؟').length).toBeGreaterThan(0));
}

// The page can show the same option text in more than one place (the solver and
// the card view); the option under test is the one inside a button.
function optionButton(label: string): HTMLButtonElement {
  const all = Array.from(document.querySelectorAll('button'));
  const buttons = all.filter((b) => (b.textContent || '').includes(label));
  if (buttons.length === 0) throw new Error(`no option button for ${label}`);
  // The solver draws options as rounded-2xl tiles; a card view can repeat the
  // same text in a plainer button, which is not the one under test.
  return buttons.find((b) => b.className.includes('rounded-2xl')) ?? buttons[0];
}

function statusText(text: string): boolean {
  return screen.queryAllByText(text).length > 0;
}

afterEach(() => {
  cleanup();
});

beforeEach(() => {
  localStorage.clear();
  rpc.mockReset();
});

describe('the solver while a verdict is in flight', () => {
  it('keeps the pick highlighted and claims nothing about it', async () => {
    let release: (value: unknown) => void = () => {};
    rpc.mockImplementation(() => new Promise((resolve) => { release = resolve; }));

    await openQuiz();
    fireEvent.click(optionButton('القاهرة'));

    const picked = optionButton('القاهرة');
    expect(picked.className).toContain('border-primary');
    expect(picked.className).not.toContain('rose');
    expect(picked.querySelector('svg.lucide-circle-x')).toBeNull();
    expect(picked.querySelector('svg.lucide-circle-check')).toBeNull();
    // The letter badge stays, so the pick is visible without a verdict mark.
    expect(picked.textContent).toContain('أ');
    expect(statusText('جارٍ التحقق من إجابتك...')).toBe(true);

    release({ data: { correct: true }, error: null });
    await waitFor(() => expect(optionButton('القاهرة').className).toContain('emerald'));
  });

  it('marks the pick right once the server says so', async () => {
    rpc.mockResolvedValue({ data: { correct: true }, error: null });

    await openQuiz();
    fireEvent.click(optionButton('القاهرة'));

    await waitFor(() => expect(statusText('الإجابة صحيحة')).toBe(true));
    const picked = optionButton('القاهرة');
    expect(picked.className).toContain('emerald');
    expect(picked.querySelector('svg.lucide-circle-check')).not.toBeNull();
    expect(picked.className).not.toContain('rose');
  });

  it('marks the pick wrong once the server says so', async () => {
    rpc.mockResolvedValue({ data: { correct: false }, error: null });

    await openQuiz();
    fireEvent.click(optionButton('الإسكندرية'));

    await waitFor(() => expect(optionButton('الإسكندرية').className).toContain('rose'));
    const picked = optionButton('الإسكندرية');
    expect(picked.querySelector('svg.lucide-circle-x')).not.toBeNull();
    expect(picked.querySelector('svg.lucide-circle-check')).toBeNull();
    expect(screen.queryAllByText(/خاطئة/).length).toBeGreaterThan(0);
  });
});
