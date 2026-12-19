// @vitest-environment jsdom
import React from 'react';
import { afterEach, beforeAll, describe, expect, it, vi } from 'vitest';
import { act, cleanup, render, screen, waitFor } from '@testing-library/react';
import { QuizHoldDeleteButton } from './QuizHoldDeleteButton';

beforeAll(() => {
  if (typeof globalThis.ResizeObserver === 'undefined') {
    globalThis.ResizeObserver = class {
      observe() {}
      unobserve() {}
      disconnect() {}
    } as unknown as typeof ResizeObserver;
  }
  if (typeof (window as any).PointerEvent === 'undefined') {
    class PointerEventPolyfill extends MouseEvent {
      pointerId: number;
      pointerType: string;
      isPrimary: boolean;
      constructor(type: string, params: any = {}) {
        super(type, params);
        this.pointerId = params.pointerId ?? 1;
        this.pointerType = params.pointerType ?? 'mouse';
        this.isPrimary = params.isPrimary ?? true;
      }
    }
    (window as any).PointerEvent = PointerEventPolyfill;
  }
});

afterEach(cleanup);

const fire = (el: HTMLElement, event: Event) =>
  act(() => {
    el.dispatchEvent(event);
  });
const down = (el: HTMLElement) =>
  fire(el, new (window as any).PointerEvent('pointerdown', { bubbles: true, button: 0, pointerId: 1, isPrimary: true }));
const up = (el: HTMLElement) =>
  fire(el, new (window as any).PointerEvent('pointerup', { bubbles: true, button: 0, pointerId: 1, isPrimary: true }));

describe('QuizHoldDeleteButton', () => {
  it('reads as the delete control in both languages', () => {
    const { unmount } = render(<QuizHoldDeleteButton lang="ar" onHold={vi.fn()} />);
    expect(screen.getByRole('button').textContent).toContain('حذف');
    unmount();
    render(<QuizHoldDeleteButton lang="en" onHold={vi.fn()} />);
    expect(screen.getByRole('button').textContent).toContain('Delete');
  });

  it('asks for a two second hold, which is the confirmation', () => {
    render(<QuizHoldDeleteButton lang="ar" onHold={vi.fn()} />);
    expect(document.body.textContent).toContain('Press and hold for 2 seconds to confirm');
  });

  it('reports nothing when the hold is released early', async () => {
    const onHold = vi.fn();
    render(<QuizHoldDeleteButton lang="ar" onHold={onHold} />);
    const button = screen.getByRole('button');
    down(button);
    await new Promise((resolve) => setTimeout(resolve, 200));
    up(button);
    expect(onHold).not.toHaveBeenCalled();
    expect(button.getAttribute('data-phase')).toBe('idle');
  });

  it('cannot be held while the card is already leaving', () => {
    render(<QuizHoldDeleteButton lang="ar" disabled onHold={vi.fn()} />);
    expect(screen.getByRole('button').hasAttribute('disabled')).toBe(true);
  });

  it('reports a completed hold to the page', async () => {
    const onHold = vi.fn();
    render(<QuizHoldDeleteButton lang="ar" onHold={onHold} />);
    const button = screen.getByRole('button');
    down(button);
    await waitFor(() => expect(onHold).toHaveBeenCalledTimes(1), { timeout: 4000 });
    up(button);
    expect(onHold).toHaveBeenCalledTimes(1);
  });
});
