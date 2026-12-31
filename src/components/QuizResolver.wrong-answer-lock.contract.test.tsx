// A wrong answer must stay answered and locked however the learner moves
// around the quiz (Youssef, 31 Dec): answer a question wrong, open the
// question list, jump to the question before it, press Next back onto the
// wrong one — it came back unanswered and the correct option could be
// picked instead. This renders the real solver and walks that exact
// sequence, then tries to change the wrong pick.

// @vitest-environment jsdom
import React from 'react';
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import { cleanup, fireEvent, render, screen, waitFor } from '@testing-library/react';

class NoopObserver {
  observe() {}
  unobserve() {}
  disconnect() {}
  takeRecords() { return []; }
}
(globalThis as unknown as { IntersectionObserver: unknown }).IntersectionObserver = NoopObserver;
(globalThis as unknown as { ResizeObserver: unknown }).ResizeObserver = NoopObserver;
// jsdom's media element has no play(); the companion mascot calls it.
window.HTMLMediaElement.prototype.play = () => Promise.resolve();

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
    // Three questions: the wrong one sits in the middle, with a question
    // before it to jump to and one after it so answering it does not finish
    // the attempt.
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
      {
        id: 'q3',
        type: 'mcq',
        text: 'كام يوم في الأسبوع؟',
        options: ['سبعة', 'خمسة', 'ستة'],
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

function optionButton(label: string): HTMLButtonElement {
  const buttons = Array.from(document.querySelectorAll('button'))
    .filter((b) => (b.textContent || '').includes(label));
  if (buttons.length === 0) throw new Error(`no option button for ${label}`);
  return buttons.find((b) => b.className.includes('rounded-2xl')) ?? buttons[0];
}

function buttonWithText(label: string): HTMLButtonElement {
  const buttons = Array.from(document.querySelectorAll('button'))
    .filter((b) => (b.textContent || '').includes(label));
  if (buttons.length === 0) throw new Error(`no button for ${label}`);
  return buttons[0];
}

afterEach(() => {
  cleanup();
});

beforeEach(() => {
  localStorage.clear();
  rpc.mockReset();
  // Every question's key is option 0; the server verdict agrees.
  rpc.mockImplementation(async (_name: string, args: { p_selected_index: number }) => ({
    data: { correct: args.p_selected_index === 0, correct_index: 0 },
    error: null,
  }));
});

describe('a wrong answer stays locked across list navigation', () => {
  it('list jump to the previous question, then Next back, keeps the wrong verdict', async () => {
    await openQuiz();

    // Q1 answered right, advance to Q2.
    fireEvent.click(optionButton('القاهرة'));
    await waitFor(() => expect(screen.queryAllByText('الإجابة صحيحة').length).toBeGreaterThan(0));
    fireEvent.click(buttonWithText('السؤال التالي'));
    await waitFor(() => expect(screen.getAllByText('كام ضلع في المثلث؟').length).toBeGreaterThan(0));

    // Q2 answered WRONG: instant wrong verdict.
    fireEvent.click(optionButton('٤'));
    await waitFor(() => expect(optionButton('٤').className).toContain('rose'));
    expect(screen.queryAllByText('الإجابة خاطئة').length).toBeGreaterThan(0);

    // Open the question list and jump to the question before the wrong one.
    fireEvent.click(buttonWithText('السؤال 2 من 3'));
    await waitFor(() => expect(screen.queryAllByText('قائمة وتفاصيل الأسئلة').length).toBeGreaterThan(0));
    const listButtons = Array.from(document.querySelectorAll('button'))
      .filter((b) => (b.textContent || '').trim() === '1');
    expect(listButtons.length).toBeGreaterThan(0);
    fireEvent.click(listButtons[0]);
    await waitFor(() => expect(screen.getAllByText('إيه عاصمة مصر؟').length).toBeGreaterThan(0));

    // Press Next back onto the wrong question: it must return answered,
    // with the wrong pick and its verdict still showing.
    fireEvent.click(buttonWithText('السؤال التالي'));
    await waitFor(() => expect(screen.getAllByText('كام ضلع في المثلث؟').length).toBeGreaterThan(0));
    expect(screen.queryAllByText('الإجابة خاطئة').length).toBeGreaterThan(0);
    expect(screen.queryAllByText('بانتظار إجابتك').length).toBe(0);
    expect(optionButton('٤').className).toContain('rose');
    expect(optionButton('٤').querySelector('svg.lucide-circle-x')).not.toBeNull();

    // Trying to pick the correct option now changes nothing.
    fireEvent.click(optionButton('٣'));
    expect(screen.queryAllByText('الإجابة خاطئة').length).toBeGreaterThan(0);
    expect(screen.queryAllByText('الإجابة صحيحة').length).toBe(0);
    expect(optionButton('٤').className).toContain('rose');
    expect(optionButton('٤').querySelector('svg.lucide-circle-x')).not.toBeNull();
  });

  it('a session restored on the wrong question comes back locked, even if it was saved unfrozen', async () => {
    // The buggy navigation saved exactly this shape: Q2 answered wrong in
    // userAnswers, but the view state saved as unanswered. A refresh must
    // derive the lock from the answers, not trust the saved flag.
    localStorage.setItem('quiz_session_user-1_quiz-test', JSON.stringify({
      currentIdx: 1,
      userAnswers: [0, 1],
      essayAnswers: ['', '', ''],
      essayAnswerText: '',
      essayAssessed: null,
      essayAssessments: {},
      score: 0,
      isQuizCompleted: false,
      isAnswersFrozen: false,
      selectedIdx: null,
      answerVerdicts: {
        1: { correct: false, correctIndex: 0, correctAnswer: '٣', explanation: null, pending: false, failed: false },
      },
      timeLeft: 0,
    }));

    render(
      <QuizResolver quizId="quiz-test" userId="user-1" userName="Tester" onGoHome={() => {}} lang="ar" />,
    );
    await waitFor(() => expect(screen.getAllByText('كام ضلع في المثلث؟').length).toBeGreaterThan(0));

    expect(screen.queryAllByText('الإجابة خاطئة').length).toBeGreaterThan(0);
    expect(screen.queryAllByText('بانتظار إجابتك').length).toBe(0);
    expect(optionButton('٤').className).toContain('rose');
    expect(optionButton('٤').disabled).toBe(true);

    fireEvent.click(optionButton('٣'));
    expect(screen.queryAllByText('الإجابة خاطئة').length).toBeGreaterThan(0);
    expect(screen.queryAllByText('الإجابة صحيحة').length).toBe(0);
    expect(optionButton('٤').className).toContain('rose');
  });
});
