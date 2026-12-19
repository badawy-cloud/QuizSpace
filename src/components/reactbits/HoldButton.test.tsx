// @vitest-environment jsdom
import React from 'react';
import { afterEach, beforeAll, describe, expect, it, vi } from 'vitest';
import { act, cleanup, render, screen, waitFor } from '@testing-library/react';
import HoldButton from './HoldButton';

beforeAll(() => {
  if (typeof globalThis.ResizeObserver === 'undefined') {
    globalThis.ResizeObserver = class {
      observe() {}
      unobserve() {}
      disconnect() {}
    } as unknown as typeof ResizeObserver;
  }
  // jsdom has neither pointer capture nor PointerEvent, and the component asks
  // for both: capture is wrapped in try/catch, the event type is not.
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
    (globalThis as any).PointerEvent = PointerEventPolyfill;
  }
});

afterEach(cleanup);

const HOLD = 400;

const renderButton = (props: Partial<React.ComponentProps<typeof HoldButton>> = {}) => {
  const onHold = vi.fn();
  const onTap = vi.fn();
  const view = render(
    <HoldButton holdTime={HOLD} releaseTime={20} resetAfter={0} onHold={onHold} onTap={onTap} {...props}>
      حذف
    </HoldButton>,
  );
  return { onHold, onTap, ...view };
};

const fire = (el: HTMLElement, event: Event) =>
  act(() => {
    el.dispatchEvent(event);
  });

const down = (el: HTMLElement, pointerId = 1) =>
  fire(el, new (window as any).PointerEvent('pointerdown', { bubbles: true, button: 0, pointerId, isPrimary: true, clientX: 5, clientY: 5 }));

const up = (el: HTMLElement, pointerId = 1) =>
  fire(el, new (window as any).PointerEvent('pointerup', { bubbles: true, button: 0, pointerId, isPrimary: true }));

const move = (el: HTMLElement, clientX: number, pointerId = 1) =>
  fire(el, new (window as any).PointerEvent('pointermove', { bubbles: true, pointerId, isPrimary: true, clientX, clientY: 5 }));

describe('React Bits HoldButton', () => {
  it('reports the hold once when it is held to the end', async () => {
    const { onHold, onTap } = renderButton();
    const button = screen.getByRole('button');
    down(button);
    expect(button.getAttribute('data-phase')).toBe('holding');
    await waitFor(() => expect(onHold).toHaveBeenCalledTimes(1), { timeout: 2000 });
    expect(onTap).not.toHaveBeenCalled();
    up(button);
    expect(onHold).toHaveBeenCalledTimes(1);
  });

  it('cancels a hold released early, with nothing reported', async () => {
    const { onHold, onTap } = renderButton();
    const button = screen.getByRole('button');
    down(button);
    await new Promise((resolve) => setTimeout(resolve, 300));
    up(button);
    expect(button.getAttribute('data-phase')).toBe('idle');
    // Long enough that a hold that was not really cancelled would have landed.
    await new Promise((resolve) => setTimeout(resolve, HOLD * 2));
    expect(onHold).not.toHaveBeenCalled();
    expect(onTap).not.toHaveBeenCalled();
  });

  it('treats a quick tap as a tap, not a delete', async () => {
    const { onHold, onTap } = renderButton();
    const button = screen.getByRole('button');
    down(button);
    up(button);
    await new Promise((resolve) => setTimeout(resolve, HOLD * 2));
    expect(onHold).not.toHaveBeenCalled();
    expect(onTap).toHaveBeenCalledTimes(1);
  });

  it('cancels when the pointer drifts off the button', async () => {
    const { onHold } = renderButton();
    const button = screen.getByRole('button');
    down(button);
    move(button, 4000);
    await new Promise((resolve) => setTimeout(resolve, HOLD * 2));
    expect(onHold).not.toHaveBeenCalled();
    expect(button.getAttribute('data-phase')).toBe('idle');
  });

  it('holds from the keyboard and reports it on key up', async () => {
    const { onHold } = renderButton();
    const button = screen.getByRole('button');
    button.focus();
    fire(button, new KeyboardEvent('keydown', { key: ' ', bubbles: true }));
    await waitFor(() => expect(onHold).toHaveBeenCalledTimes(1), { timeout: 2000 });
    fire(button, new KeyboardEvent('keyup', { key: ' ', bubbles: true }));
    expect(onHold).toHaveBeenCalledTimes(1);
  });

  it('cancels a keyboard hold with Escape', async () => {
    const { onHold } = renderButton();
    const button = screen.getByRole('button');
    fire(button, new KeyboardEvent('keydown', { key: ' ', bubbles: true }));
    await new Promise((resolve) => setTimeout(resolve, HOLD / 3));
    fire(button, new KeyboardEvent('keydown', { key: 'Escape', bubbles: true }));
    await new Promise((resolve) => setTimeout(resolve, HOLD * 2));
    expect(onHold).not.toHaveBeenCalled();
    expect(button.getAttribute('data-phase')).toBe('idle');
  });

  it('does nothing while disabled', async () => {
    const { onHold, onTap } = renderButton({ disabled: true });
    const button = screen.getByRole('button');
    down(button);
    fire(button, new KeyboardEvent('keydown', { key: ' ', bubbles: true }));
    await new Promise((resolve) => setTimeout(resolve, HOLD * 2));
    expect(onHold).not.toHaveBeenCalled();
    expect(onTap).not.toHaveBeenCalled();
    expect(button.getAttribute('data-phase')).toBe('idle');
  });

  it('still completes the hold with reduced motion, where the fill only fades in', async () => {
    const previous = window.matchMedia;
    window.matchMedia = ((query: string) => ({
      matches: query.includes('prefers-reduced-motion'),
      media: query,
      onchange: null,
      addListener() {},
      removeListener() {},
      addEventListener() {},
      removeEventListener() {},
      dispatchEvent: () => false,
    })) as unknown as typeof window.matchMedia;
    try {
      const { onHold } = renderButton();
      down(screen.getByRole('button'));
      await waitFor(() => expect(onHold).toHaveBeenCalledTimes(1), { timeout: 2000 });
    } finally {
      window.matchMedia = previous;
    }
  });

  it('tells assistive tech how long the hold is', () => {
    renderButton({ holdTime: 2000 });
    expect(screen.getByRole('button').getAttribute('aria-describedby')).toBeTruthy();
    expect(document.body.textContent).toContain('Press and hold for 2 seconds to confirm');
  });
});
