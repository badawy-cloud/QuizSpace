// @vitest-environment jsdom
import React from 'react';
import { afterEach, beforeAll, describe, expect, it, vi } from 'vitest';
import { cleanup, render, screen, waitFor } from '@testing-library/react';
import { QuizCardRow } from './QuizCardRow';

beforeAll(() => {
  // jsdom has neither, and the React Bits row measures itself with the first and
  // asks for reduced motion with the second.
  if (typeof globalThis.ResizeObserver === 'undefined') {
    globalThis.ResizeObserver = class {
      observe() {}
      unobserve() {}
      disconnect() {}
    } as unknown as typeof ResizeObserver;
  }
  if (!window.matchMedia) {
    window.matchMedia = ((query: string) => ({
      matches: false,
      media: query,
      onchange: null,
      addListener() {},
      removeListener() {},
      addEventListener() {},
      removeEventListener() {},
      dispatchEvent: () => false,
    })) as unknown as typeof window.matchMedia;
  }
});

afterEach(cleanup);

const renderRow = (collapse: boolean, onCollapsed = vi.fn()) =>
  render(
    <QuizCardRow quizId="quiz-1" collapse={collapse} onCollapsed={onCollapsed}>
      <div data-testid="card">بطاقة اختبار</div>
    </QuizCardRow>,
  );

describe('QuizCardRow', () => {
  it('keeps the card inside a React Bits row with no delete action of its own', () => {
    const { container } = renderRow(false);
    expect(screen.getByTestId('card')).toBeTruthy();
    const row = container.querySelector('.swipe-row');
    expect(row).toBeTruthy();
    expect(row?.getAttribute('data-phase')).toBe('idle');
    // The delete is the card's hold button, so the row must not offer a tap
    // target that deletes.
    expect(container.querySelector('.swipe-row__action')).toBeNull();
    expect(container.querySelector('.swipe-row__toggle')).toBeNull();
  });

  it('holds the card in place while it collapses, then reports the collapse is over', async () => {
    const onCollapsed = vi.fn();
    const { container, rerender } = renderRow(false, onCollapsed);

    rerender(
      <QuizCardRow quizId="quiz-1" collapse onCollapsed={onCollapsed}>
        <div data-testid="card">بطاقة اختبار</div>
      </QuizCardRow>,
    );

    const row = container.querySelector('.swipe-row');
    expect(row?.getAttribute('data-phase')).toBe('committing');
    expect(screen.getByTestId('card')).toBeTruthy();

    await waitFor(() => expect(onCollapsed).toHaveBeenCalledWith('quiz-1'), { timeout: 3000 });
    expect(container.querySelector('.swipe-row')?.getAttribute('data-phase')).toBe('collapsing');
  });
});
