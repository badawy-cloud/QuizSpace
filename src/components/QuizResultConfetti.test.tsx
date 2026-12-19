// @vitest-environment jsdom
import React from 'react';
import { cleanup, render, waitFor } from '@testing-library/react';
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import QuizResultConfetti from './QuizResultConfetti';

const spies = vi.hoisted(() => ({
  fire: vi.fn(),
}));

// Stands in for the React Bits component. jsdom has no WebGL2, so the real one cannot render
// here; what this test is about is when it is asked to load, whether it is asked to fire, and
// whether it is taken off the page again.
vi.mock('./reactbits/PaperConfetti', async () => {
  const ReactModule = await import('react');
  const MockPaperConfetti = ReactModule.forwardRef(function MockPaperConfetti(
    _props: Record<string, unknown>,
    ref: React.Ref<unknown>,
  ) {
    ReactModule.useImperativeHandle(ref, () => ({
      fire: spies.fire,
      fireFrom: vi.fn(),
      cannons: vi.fn(),
      rain: vi.fn(),
      clear: vi.fn(),
    }));
    return ReactModule.createElement('canvas', { 'data-mock-paper-confetti': '' });
  });
  return { default: MockPaperConfetti };
});

const canvas = () => document.querySelector('[data-mock-paper-confetti]');

beforeEach(() => {
  window.sessionStorage.clear();
});

afterEach(() => {
  cleanup();
});

describe('the result screen confetti', () => {
  it('fires once on a passing result', async () => {
    render(<QuizResultConfetti celebrate celebrationKey="result-a" />);

    await waitFor(() => expect(canvas()).toBeTruthy());
    await waitFor(() => expect(spies.fire).toHaveBeenCalledTimes(1));
    // A burst up from the middle of the card, not a shower over the page.
    expect(spies.fire.mock.calls[0][0]).toMatchObject({ angle: -90 });
  });

  it('does not load or fire for a failed attempt', async () => {
    render(<QuizResultConfetti celebrate={false} celebrationKey="result-failed" />);

    await new Promise((resolve) => setTimeout(resolve, 60));
    // Nothing is rendered, so the layer that would have loaded the chunk never existed: a
    // failed result does not pay for the confetti at all.
    expect(canvas()).toBeNull();
    expect(document.querySelector('[data-quiz-result-confetti]')).toBeNull();
    expect(spies.fire).not.toHaveBeenCalled();
  });

  it('does not fire again for the same result after the screen mounts a second time', async () => {
    const first = render(<QuizResultConfetti celebrate celebrationKey="result-reloaded" />);
    await waitFor(() => expect(spies.fire).toHaveBeenCalledTimes(1));
    first.unmount();

    render(<QuizResultConfetti celebrate celebrationKey="result-reloaded" />);
    await new Promise((resolve) => setTimeout(resolve, 60));
    expect(spies.fire).toHaveBeenCalledTimes(1);
  });

  it('does fire for a new result in the same tab', async () => {
    const first = render(<QuizResultConfetti celebrate celebrationKey="result-one" />);
    await waitFor(() => expect(spies.fire).toHaveBeenCalledTimes(1));
    first.unmount();

    render(<QuizResultConfetti celebrate celebrationKey="result-two" />);
    await waitFor(() => expect(spies.fire).toHaveBeenCalledTimes(2));
  });

  it('does nothing at all when the reader asked for reduced motion', async () => {
    const original = window.matchMedia;
    window.matchMedia = vi.fn().mockReturnValue({
      matches: true,
      media: '(prefers-reduced-motion: reduce)',
      onchange: null,
      addListener: vi.fn(),
      removeListener: vi.fn(),
      addEventListener: vi.fn(),
      removeEventListener: vi.fn(),
      dispatchEvent: vi.fn(),
    }) as unknown as typeof window.matchMedia;

    try {
      render(<QuizResultConfetti celebrate celebrationKey="result-reduced" />);
      await new Promise((resolve) => setTimeout(resolve, 60));
      expect(canvas()).toBeNull();
      expect(spies.fire).not.toHaveBeenCalled();
    } finally {
      window.matchMedia = original;
    }
  });

  it('takes its canvas off the page when the result screen closes', async () => {
    const view = render(<QuizResultConfetti celebrate celebrationKey="result-closing" />);
    await waitFor(() => expect(canvas()).toBeTruthy());

    view.unmount();
    expect(canvas()).toBeNull();
    expect(document.querySelector('[data-quiz-result-confetti]')).toBeNull();
  });
});
