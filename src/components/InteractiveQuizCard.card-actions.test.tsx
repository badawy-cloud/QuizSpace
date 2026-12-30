// @vitest-environment jsdom
import React from 'react';
import { describe, expect, it, vi, afterEach } from 'vitest';

// The card pulls in GSAP through ParallaxTiltCard, and GSAP touches browser APIs jsdom does not
// implement. None of it matters to which buttons render, so both are stubbed.
vi.mock('gsap', () => {
  const chain = { to: () => chain, fromTo: () => chain, from: () => chain, set: () => chain, kill: () => chain, progress: () => chain };
  const gsap = { registerPlugin: () => {}, timeline: () => chain, to: () => chain, from: () => chain, fromTo: () => chain, set: () => chain, context: () => ({ revert: () => {} }), matchMedia: () => ({ add: () => {}, revert: () => {} }) };
  return { default: gsap, gsap };
});
vi.mock('@gsap/react', () => ({ useGSAP: (fn: () => void) => { try { fn(); } catch { /* jsdom */ } } }));
vi.mock('./ParallaxTiltCard', () => ({ default: ({ children }: { children: React.ReactNode }) => <div>{children}</div> }));
import { render, cleanup, fireEvent } from '@testing-library/react';
import { InteractiveQuizCard } from './InteractiveQuizCard';
import type { Quiz } from '../types';

const quiz = {
  id: 'quiz-1',
  title: 'أساسيات الاقتصاد البيطري',
  description: 'مراجعة',
  creatorId: 'maker-1',
  creatorName: 'Maker',
  questions: [{ id: 'q1', type: 'mcq', text: 'ما وظيفة الكبد؟', options: ['إنتاج الصفراء', 'ضخ الدم'], correctIndex: 0 }],
  totalPlays: 3,
  rating: 4.5,
  createdAt: new Date().toISOString(),
  category: 'عام',
  tags: [],
} as unknown as Quiz;

const t = { playedTimes: 'لُعب {count} مرة' } as any;

function view(identity: { currentUserId: string; isAdmin?: boolean }) {
  const onEditQuiz = vi.fn();
  const onDeleteClick = vi.fn();
  const onStartQuiz = vi.fn();
  const { container } = render(
    <InteractiveQuizCard
      quiz={quiz}
      lang="ar"
      t={t}
      currentUserId={identity.currentUserId}
      isAdmin={identity.isAdmin}
      onStartQuiz={onStartQuiz}
      onEditQuiz={onEditQuiz}
      onDeleteClick={onDeleteClick}
    />,
  );
  return { container, onEditQuiz, onDeleteClick };
}

afterEach(cleanup);

describe('who sees the card actions', () => {
  it('gives the maker edit, delete and the solver list on his own quiz', () => {
    const { container, onEditQuiz, onDeleteClick } = view({ currentUserId: 'maker-1' });
    const edit = container.querySelector('[data-card-action="edit"]');
    const del = container.querySelector('[data-card-action="delete"]');
    const attempts = container.querySelector('[data-card-action="attempts"]') as HTMLButtonElement;
    expect(edit).not.toBeNull();
    expect(del).not.toBeNull();
    expect(attempts).not.toBeNull();
    expect(attempts.disabled).toBe(false);
    fireEvent.click(edit!);
    fireEvent.click(del!);
    expect(onEditQuiz).toHaveBeenCalledTimes(1);
    expect(onDeleteClick).toHaveBeenCalledWith('quiz-1');
  });

  it('gives an admin the same three on a quiz he did not make', () => {
    const { container } = view({ currentUserId: 'admin-9', isAdmin: true });
    expect(container.querySelector('[data-card-action="edit"]')).not.toBeNull();
    expect(container.querySelector('[data-card-action="delete"]')).not.toBeNull();
    expect((container.querySelector('[data-card-action="attempts"]') as HTMLButtonElement).disabled).toBe(false);
  });

  it('opens a quiz preview, not the export setup, from Preview', () => {
    const { container } = view({ currentUserId: 'someone-else' });
    const preview = container.querySelector('[data-card-action="preview"]') as HTMLButtonElement;
    expect(preview).not.toBeNull();
    fireEvent.click(preview);
    expect(document.body.textContent).toContain('ما وظيفة الكبد؟');
    expect(document.body.textContent).toContain('إنتاج الصفراء');
    expect(document.body.textContent).not.toContain('معاينة وتجهيز التصدير');
  });

  it('gives a plain account none of them', () => {
    const { container } = view({ currentUserId: 'someone-else' });
    expect(container.querySelector('[data-card-action="edit"]')).toBeNull();
    expect(container.querySelector('[data-card-action="delete"]')).toBeNull();
    // The solver button is not rendered for an account the database would refuse.
    expect(container.querySelector('[data-card-action="attempts"]')).toBeNull();
  });
});
