// @vitest-environment jsdom
import { readFileSync } from 'node:fs';
import { resolve } from 'node:path';
import React, { act } from 'react';
import { afterEach, describe, expect, it, vi } from 'vitest';
import { cleanup, fireEvent, render, screen } from '@testing-library/react';
import { CosmoMascot, MASCOT_STATES } from './CosmoMascot';

afterEach(() => {
  cleanup();
  vi.useRealTimers();
});

describe('CosmoMascot', () => {
  it('كل حالة بتترسم بوصف صوتي عربي وكلاس الحركة بتاعها', () => {
    for (const state of MASCOT_STATES) {
      const { container, unmount } = render(<CosmoMascot state={state} size={120} autoReturn={false} />);
      const mascot = container.querySelector('.qs-mascot');
      expect(mascot, state).not.toBeNull();
      expect(mascot?.getAttribute('data-mascot-state')).toBe(state);
      expect(mascot?.classList.contains(`qs-mascot--${state}`)).toBe(true);
      const video = container.querySelector('video.qs-mascot-video');
      if (video) {
        // حالة ليها فيديو أفاتار: بيشتغل مرة واحدة والصورة بوستر.
        expect(video.getAttribute('src'), state).toContain('mascot/videos/');
        expect(video.getAttribute('poster'), state).toContain(`mascot/${state}.webp`);
        expect(video.hasAttribute('loop'), state).toBe(false);
      } else {
        const img = container.querySelector('img.qs-mascot-img');
        expect(img?.getAttribute('src'), state).toContain(`mascot/${state}.webp`);
        expect(screen.getByRole('img', { name: /كوزمو/ })).toBeTruthy();
      }
      unmount();
    }
  });

  it('الشكل الافتراضي دايرة أفاتار، والكامل عند الطلب بس', () => {
    const circle = render(<CosmoMascot state="idle" size={120} />);
    const el = circle.container.querySelector('.qs-mascot') as HTMLElement;
    expect(el.classList.contains('qs-mascot--circle')).toBe(true);
    expect(el.style.width).toBe('120px');
    expect(el.style.height).toBe('120px');
    circle.unmount();
    const full = render(<CosmoMascot state="idle" size={120} circular={false} />);
    const fullEl = full.container.querySelector('.qs-mascot') as HTMLElement;
    expect(fullEl.classList.contains('qs-mascot--circle')).toBe(false);
    expect(fullEl.style.height).toBe('150px');
  });

  it('الاحتفال بيرجع هادي لوحده لما فيديو التسقيف يخلص', () => {
    const onReturned = vi.fn();
    const { container } = render(
      <CosmoMascot state="celebrate" onReturnedToIdle={onReturned} />,
    );
    expect(container.querySelector('[data-mascot-state="celebrate"]')).not.toBeNull();
    const video = container.querySelector('video.qs-mascot-video');
    expect(video?.getAttribute('src')).toContain('celebrate-clap.mp4');
    fireEvent.ended(video!);
    expect(onReturned).toHaveBeenCalledTimes(1);
    expect(container.querySelector('[data-mascot-state="idle"]')).not.toBeNull();
  });

  it('الغلط بيرجع هادي، والفوز بيضل ثابت، وautoReturn=false بيوقف الرجوع', () => {
    vi.useFakeTimers();
    const wrong = render(<CosmoMascot state="wrong" />);
    act(() => {
      vi.advanceTimersByTime(3000);
    });
    expect(wrong.container.querySelector('[data-mascot-state="idle"]')).not.toBeNull();
    wrong.unmount();

    const win = render(<CosmoMascot state="win" />);
    act(() => {
      vi.advanceTimersByTime(10000);
    });
    expect(win.container.querySelector('[data-mascot-state="win"]')).not.toBeNull();
    win.unmount();

    const held = render(<CosmoMascot state="celebrate" autoReturn={false} />);
    act(() => {
      vi.advanceTimersByTime(10000);
    });
    expect(held.container.querySelector('[data-mascot-state="celebrate"]')).not.toBeNull();
  });

  it('تغيير الحالة من بره بيبدّل الوضعية ويلغي مؤقّت الرجوع القديم', () => {
    vi.useFakeTimers();
    const { container, rerender } = render(<CosmoMascot state="celebrate" />);
    act(() => {
      vi.advanceTimersByTime(1000);
    });
    rerender(<CosmoMascot state="thinking" />);
    act(() => {
      vi.advanceTimersByTime(5000);
    });
    expect(container.querySelector('[data-mascot-state="thinking"]')).not.toBeNull();
  });

  it('الـ CSS بيحترم تقليل الحركة وبيعرف حركات الحالات الأساسية', () => {
    const css = readFileSync(resolve(__dirname, 'mascot.css'), 'utf8');
    expect(css).toContain('@media (prefers-reduced-motion: reduce)');
    expect(css).toContain('animation: none !important');
    for (const keyframe of [
      'qs-mascot-breathe',
      'qs-mascot-bounce',
      'qs-mascot-clap',
      'qs-mascot-wave',
      'qs-mascot-shake',
      'qs-mascot-sway',
      'qs-mascot-think',
      'qs-mascot-swap',
    ]) {
      expect(css, keyframe).toContain(`@keyframes ${keyframe}`);
    }
  });
});

describe('CosmoMascot animated opt-out (message rows)', () => {
  it('animated={false} renders the still circular character, no video', () => {
    const { container } = render(<CosmoMascot state="thinking" size={40} animated={false} autoReturn={false} />);
    expect(container.querySelector('video')).toBeNull();
    const img = container.querySelector('img.qs-mascot-img');
    expect(img?.getAttribute('src')).toContain('mascot/thinking.webp');
    expect(container.querySelector('.qs-mascot--circle')).not.toBeNull();
  });
});
